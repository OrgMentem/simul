--!strict
-- Drafts and the reply editor, block side. One draft per agent in the roster's
-- UI state (lib/contracts.luau `Draft`), edited with lib/textedit.luau.
-- The Return key setting or send button sends typed text. A quick reply (or
-- ⌃1..⌃4) sends its own prompt at once through the same draft: the send
-- takes the draft's place in flight, and the typed text stays. A failed send
-- keeps the text.

local C = require("./contracts")
local Images = require("./images")
local OmpWords = require("./omp_words")
local Pastes = require("./pastes")
local Commands = require("./commands")
local TextEdit = require("./textedit")
local NativeEdit = require("./native_edit")
local ReturnKey = require("./return_key")
local MoveNotes = require("./move_notes")
local Rewound = require("./rewound")

local Reply = {}

type PendingMove = { record: C.Action, ready: () -> (), until_at: number }
local pending_moves: { [any]: { [string]: PendingMove } } = setmetatable({}, { __mode = "k" })

function Reply.hold_move(roster: any, record: C.Action, session: string?, ready: () -> ()): boolean
	if not session then return false end
	local ok, wanted = pcall(MoveNotes.request, tern, record.id, session)
	if not ok then pcall(MoveNotes.settle, tern, record.id, false); return false end
	if not wanted then return false end
	local pending = pending_moves[roster] or {}
	pending[record.id] = { record = record, ready = ready, until_at = tern.now() + 1000 }
	pending_moves[roster] = pending
	return true
end

function Reply.poll_moves(roster: any): boolean
	local pending = pending_moves[roster]
	if not pending then return false end
	local changed = false
	for id, item in pending do
		local ok, note = pcall(MoveNotes.decision, tern, id)
		local timeout = tern.now() >= item.until_at
		if not (ok and note ~= nil) and not timeout then continue end
		pending[id] = nil
		local payload = item.record.payload
		-- A note is a courtesy. A late or unavailable grant cannot hold
		-- back the prompt or consume the note.
		local marked, granted = false, false
		if not timeout and ok and note and note ~= "" and payload then
			marked, granted = pcall(MoveNotes.include, tern, id, note)
		end
		if marked and granted and payload then
			payload.text = note .. "\n\n" .. payload.text
		else
			pcall(MoveNotes.settle, tern, id, false)
		end
		item.ready()
		changed = true
	end
	if next(pending) == nil then pending_moves[roster] = nil end
	return changed
end

function Reply.move_wire(id: string, wire: string): string
	local ok, note = pcall(MoveNotes.included, tern, id)
	return if ok and note and note ~= "" then note .. "\n\n" .. wire else wire
end

function Reply.move_ack(id: string, status: string, detail: string?)
	local recalled = status == "done" and detail == "recalled"
	local delivered = not recalled and (status == "sent" or status == "done")
	if not delivered and not recalled and status ~= "not_sent" and status ~= "not_delivered" and status ~= "refused" and status ~= "failed" then return end
	pcall(MoveNotes.settle, tern, id, delivered)
end

-- States in which the send is in flight: the draft neither sends again nor
-- loses its id.
local IN_FLIGHT: { [string]: boolean } = { sending = true, queued = true, confirming = true }

-- States an ack can leave on a draft whose send did not go through.
local KEPT: { [string]: string } = {
	not_sent = "Not sent: the agent changed",
	unconfirmed = "Delivery not confirmed",
	refused = "Not sent: the agent changed",
	failed = "Not sent",
}

-- What a send that did not go through says, with the window's reason
-- (`detail`) when it gave one; nil for a status that is no such outcome. A
-- refusal says why (an answer's "the question changed", a reply's "the
-- agent is gone"), not the generic line (user, 2026-11-13 and 2026-11-26:
-- "not sent: the agent changed", with no way to tell which check failed).
function Reply.failure(status: string, detail: string?): string?
	if status == "not_delivered" then
		return if detail then "Not delivered: " .. detail else "Not delivered"
	elseif status == "failed" and detail then
		return detail
	elseif (status == "refused" or status == "not_sent") and detail then
		return "Not sent: " .. detail
	end
	return KEPT[status]
end

local STATES: { [string]: boolean } = { draft = true, sent = true, not_sent = true, not_delivered = true, unconfirmed = true, refused = true, failed = true, done = true }
for state in IN_FLIGHT do
	STATES[state] = true
end

-- How a working agent takes a reply (C.Mode).
local MODES: { [string]: boolean } = { steer = true, follow_up = true, interrupt = true }

local function blank(text: string): boolean
	return string.find(text, "%S") == nil
end

-- Ends a hold's wait (a stop's, or the turn's end): it sends only the text
-- you pressed Send for, as you edit it. A Send of the field, a send taken
-- back into it, emptying it or a dialog's own text there ends it.
function Reply.release(draft: C.Draft)
	draft.stopping, draft.stop_at, draft.after_turn, draft.after_switch, draft.held_source = nil, nil, nil, nil, nil
	draft.held_session, draft.held_before, draft.feed_working = nil, nil, nil
	draft.settle_at, draft.waits_at, draft.missed = nil, nil, nil
end

-- Whether omp works on the command this draft sent and the command has left
-- the field, so what the field holds is yours.
local function working(draft: C.Draft): boolean
	local sent = draft.sent_text
	return draft.state == "confirming" and sent ~= nil and C.is_command(C.reply_text("omp", sent))
		and string.sub(draft.buf.text, 1, #sent) ~= sent
end

-- Whether the card's own Edit & resend is under way: it ends by its own rule
-- (roster.luau `send_stopped`), with its text in the field.
function Reply.resending(draft: C.Draft): boolean
	local resend = draft.resend
	return resend ~= nil and (resend.going ~= nil or resend.ready == true)
end

-- The reply an unstarted edit was put above, when the edit no longer holds
-- it: what Cancel would give back, for whoever ends the edit without Cancel.
function Reply.put_above(draft: C.Draft): any?
	local resend = draft.resend
	if resend == nil then return nil end
	local before = resend.before
	if before.predicted ~= nil or string.find(before.buf.text, "%S") == nil
		or string.find(draft.buf.text, before.buf.text, 1, true) ~= nil then
		return nil
	end
	return before.buf
end

-- Why a row waits, where no send left a warning on it.
local ASIDE = "Not sent: set aside for a question"
local SWAPPED = "Not sent: swapped for the text you took back"
local CONSOLE = "Not sent: typed for a console"
local CARRIED = "Not sent: came with the agent from its old pane"
local OVER = "Not sent: typed for a question"
local RELOADED = "Not sent: Simul reloaded while you edited a sent message"

-- Whether a field's or a row's state is a send's warning, which stays with its
-- text.
local function warns(state: string, detail: string?): boolean
	return state ~= "draft" and state ~= "sent" and state ~= "done" and not IN_FLIGHT[state]
		and detail ~= ASIDE and detail ~= SWAPPED and detail ~= CONSOLE and detail ~= CARRIED and detail ~= OVER and detail ~= RELOADED
end

-- Whether the last send of `from` (a draft, or what the pen kept of one) went
-- beside the field's `text`, as a quick reply does: its state says nothing of
-- that text.
function Reply.foreign(from: any, text: string): boolean
	return from.beside == true and from.sent_text ~= nil and from.sent_text ~= text
end

-- Whether the warning on `from` is of the field's `text`: it holds what the
-- field's own send may have delivered.
function Reply.own_warning(from: any, text: string): boolean
	return from.state == "unconfirmed" and not blank(text) and not Reply.foreign(from, text)
		and (from.sent_text == nil or string.find(text, from.sent_text, 1, true) ~= nil)
end

-- Whether a row above the field holds `text`, which may have arrived. (omp
-- takes the spaces at its ends away.)
function Reply.unsure_row(draft: C.Draft, text: string): boolean
	local words = string.match(text, "^%s*(.-)%s*$")
	for _, flight in draft.flights or {} do
		if flight.state == "unconfirmed" and string.match(flight.text, "^%s*(.-)%s*$") == words then return true end
	end
	return false
end

-- Keeps the warning on the field's text while another message goes beside it
-- (`on_ack` puts it back).
function Reply.doubt(draft: C.Draft)
	draft.doubt = { text = draft.buf.text, state = draft.state, detail = draft.detail }
end

-- The state of `text` in the draft's field: the one kept for it (`doubt`),
-- else the field's, unless it is of a send beside the text.
local function state_of(draft: C.Draft, text: string): (C.Status, string?)
	local doubt = draft.doubt
	if doubt ~= nil and doubt.text == text then return doubt.state, doubt.detail end
	if Reply.foreign(draft, text) then return "draft", nil end
	return draft.state, draft.detail
end

-- Puts `buf`'s text in a row of `draft`, bound to console `console` when it
-- was typed for one. A warning a send left on it goes with it, else the row
-- says `why`. `from` holds the state of a text the draft no longer shows.
local function set_row(draft: C.Draft, id: string, buf: any, console: string?, why: string, from: any?)
	if string.find(buf.text, "%S") == nil then return end
	local state, detail = state_of(from or draft, buf.text)
	local warned = warns(state, detail)
	local flights = draft.flights or {}
	draft.flights = flights
	table.insert(flights, { id = id, text = buf.text, images = buf.images, pastes = buf.pastes,
		console = if console ~= nil then { id = console, text = buf.text } else nil,
		state = if warned then state else "not_sent",
		detail = if warned then detail else why, at = os.time() } :: any)
end

-- Before an edit of a sent message, a quote or a marked answer takes the field:
-- text typed for a console waits in a row, with its console. Beside the new
-- text it would go to the agent.
function Reply.park_console(draft: C.Draft)
	local console = Reply.console(draft)
	if console == nil or (IN_FLIGHT[draft.state] and not working(draft)) then return end
	set_row(draft, "console:" .. #(draft.flights or {}) .. ":" .. tostring(os.time()), draft.buf, console, CONSOLE)
	TextEdit.set(draft.buf, "")
	draft.buf.images, draft.buf.pastes, draft.console = nil, nil, nil
end

-- Ends an edit of a sent message that has not started: the reply it was put
-- above, when the edit no longer holds it, waits in a row.
function Reply.end_edit(draft: C.Draft, id: string)
	if draft.resend == nil or Reply.resending(draft) then return end
	local earlier, before = Reply.put_above(draft), (draft.resend :: C.Resend).before
	draft.resend = nil
	if earlier ~= nil then set_row(draft, id, earlier, nil, ASIDE, before) end
end

-- The field's text is gone without an edit of yours: what told of that text
-- goes with it.
local function unlink(draft: C.Draft)
	draft.rewound_off = draft.rewound or draft.rewound_off
	draft.rewound, draft.rewound_fill, draft.from_rewind, draft.console, draft.armed = nil, nil, nil, nil, nil
	draft.asked = nil
end

-- What you typed for a question that ended (`from`, lib/field.luau) waits in a
-- row above the reply field, with its attachments and any warning its send
-- left; it never goes by itself. Whether there was such text.
function Reply.keep_answer(draft: C.Draft, from: C.Draft): boolean
	if blank(from.buf.text) then return false end
	set_row(draft, "answer:" .. #(draft.flights or {}) .. ":" .. tostring(from.id or os.time()), from.buf, nil, OVER, from)
	return true
end

-- Whether a row taken back must wait for the field: a send on its way may fail
-- and needs its text there, and a resend under way sends it. The window ends
-- every send it takes.
function Reply.field_waits(draft: C.Draft?): boolean
	if draft == nil then return false end
	return Reply.resending(draft) or (IN_FLIGHT[draft.state] == true and not working(draft) and string.find(draft.buf.text, "%S") ~= nil)
end

-- The field's text that is on its way: a send in flight, or an edited message
-- that waits for omp's rewind (lib/resend.luau).
local function on_way(draft: C.Draft): string?
	local resend = draft.resend
	if resend ~= nil and resend.going ~= nil then return resend.text end
	return if IN_FLIGHT[draft.state] then draft.sent_text else nil
end

-- A change of the text after a failed or finished send makes it a plain draft
-- again, and an edited prediction is your own text from then on: the guess
-- itself stays out of the field (`dropped`), so a ⌫ or ⌘⌫ that empties it
-- leaves it empty, as the × does. A rewound prompt you edit is your own text
-- too, and does not fill the field again (`rewound_off`). A gate's warning
-- (`armed`) is for the text it saw: an edit drops it, so the next send asks
-- again. A held text you edit counts as typed when it goes, a command a menu
-- queued too (lib/send_counts.luau).
-- While a send is in flight, an edit that starts in front of the end of the
-- sent text (`start`, from `edit_at`: characters, before the change; the
-- caret after it counts too, for a ⌫) or leaves it changed marks the field
-- `sent_edited`: the queued send then leaves it whole (`release`).
local function touched(draft: C.Draft, start: number?)
	Reply.keep_guess(draft)
	draft.rewound_fill = nil
	if draft.rewound ~= nil then
		draft.rewound_off = draft.rewound
	end
	draft.rewound = nil
	if blank(draft.buf.text) then
		draft.from_rewind = nil
	end
	if draft.doubt ~= nil and draft.doubt.text ~= draft.buf.text then
		draft.doubt = nil
	end
	draft.armed, draft.unsure_seen = nil, nil
	if blank(draft.buf.text) then
		Reply.release(draft)
	elseif draft.held_source ~= nil or draft.after_turn or draft.stopping then
		draft.held_source = "typed"
	end
	if not IN_FLIGHT[draft.state] and draft.state ~= "draft" then
		-- A send that went is over: its ack again finds no draft.
		if draft.state == "sent" or draft.state == "done" then draft.id = nil end
		draft.state, draft.detail = "draft", nil
	end
	local sent = on_way(draft)
	if start ~= nil and sent ~= nil and not draft.sent_edited
		and (math.min(start, draft.buf.cursor) < (utf8.len(sent) or #sent) or string.sub(draft.buf.text, 1, #sent) ~= sent) then
		draft.sent_edited = true
	end
end

-- Where an edit of the field starts (characters: the selection's start, or
-- the caret), only while `touched` needs it for a send in flight.
local function edit_at(draft: C.Draft): number?
	if draft.sent_edited or on_way(draft) == nil then
		return nil
	end
	return TextEdit.selection(draft.buf) or draft.buf.cursor
end

-- The guess in the field (`predicted`) stops being one: your edit made it your
-- text, it was sent, or a held send took it. Its guesses do not fill the field
-- again (`dropped` names them by the first, the one omp's composer shows).
function Reply.keep_guess(draft: C.Draft)
	draft.late = nil
	if draft.predicted ~= nil then
		draft.dropped = if draft.guesses ~= nil then draft.guesses[1] else draft.predicted
		draft.predicted = nil
	end
end

-- How long a resend waits for omp to give its message back after the card
-- asked it to rewind (lib/rewound.luau `ARM_S` and a list's way to the
-- block).
local REWIND_WAIT_S = 15

-- The prompt a rewind gave back to omp's composer (`agent.rewound`,
-- lib/rewound.luau) in the field (user, 2026-12-05, after omp's Edit &
-- resend in the pane: "simul picked up the rewind on the card, but did not
-- return the prompt to the composer"). It fills an empty field, or one that
-- holds only omp's guess, that is not sending, unless it is the prompt last
-- cleared, edited or sent (`rewound_off`). While unedited it follows omp's
-- composer, so the field empties when the prompt leaves omp (a send or an
-- edit in the pane); an edit makes it your own text (`touched`).
--
-- The card's own resend (lib/resend.luau) asked omp to rewind with the
-- edited text already in the field: the field keeps it, and once omp gave
-- the message back the edited text is `ready` to go in its place (roster.luau
-- `send_stopped`); a rewind that does not come in REWIND_WAIT_S fails, with
-- the edit kept.
function Reply.sync_rewound(draft: C.Draft, rewound: string?, now: number, session: string?)
	local back = if rewound ~= nil and not blank(rewound) then rewound else nil
	if back == nil then
		draft.rewound_off = nil
	end
	if draft.rewinding ~= nil and now - draft.rewinding > REWIND_WAIT_S then
		draft.rewinding = nil
	end
	local resend = draft.resend
	if resend ~= nil and resend.going ~= nil then
		if resend.ready then
			return
		elseif back ~= nil and draft.rewinding ~= nil then
			draft.from_rewind, draft.rewound_off, draft.rewinding = Rewound.key(back, session), back, nil
			resend.key = draft.from_rewind
			resend.ready = true
		elseif draft.rewinding == nil then
			resend.going, resend.record, resend.text = nil, nil, nil
			draft.state, draft.detail, draft.failed_at = "failed", "omp did not rewind: try again", now
		end
		return
	end
	if IN_FLIGHT[draft.state] or draft.stopping or draft.after_turn then
		return
	end
	if draft.rewound ~= nil and draft.buf.text ~= draft.rewound then
		draft.rewound = nil
	end
	if draft.rewound ~= nil then
		-- A rewind from the card filled the field before the window read
		-- omp's composer (Reply.fill_rewound): it holds until then.
		if back == nil and draft.rewound_hold ~= nil and now <= draft.rewound_hold then
			return
		end
		draft.rewound_hold = nil
		if back ~= draft.rewound then
			TextEdit.set(draft.buf, back or "")
			draft.rewound, draft.armed = back, nil
			if back == nil then
				draft.from_rewind = nil
			end
		end
		return
	end
	if back == nil or back == draft.rewound_off then
		return
	end
	local own = if draft.predicted ~= nil then "" else draft.buf.text
	if not blank(own) then
		return
	end
	TextEdit.set(draft.buf, back)
	draft.rewound = back
	Reply.keep_guess(draft)
	draft.armed, draft.from_rewind = nil, Rewound.key(back, session)
	if draft.state ~= "draft" then
		draft.state, draft.detail = "draft", nil
	end
end

-- The message a rewind from the card (lib/rewind_card.luau) gave back, at
-- once, in a field that is empty (or holds only omp's guess) and not
-- sending. `linked`: omp's composer holds it too, so the field
-- follows that composer as for a rewind in the pane (Reply.sync_rewound),
-- and holds it until the window reads that composer, up to Rewound.ARM_S.
-- An untouched linked copy of an earlier rewind's message counts as empty.
-- `attached`: the message held images (the extension's answer; nil when it is
-- too old to say). A message with attachment markers in its text stays in
-- omp's composer, when that holds it; otherwise the field takes the words and
-- the field's mark says the images are not kept (lib/composer_mark.luau).
-- Whether the field took it.
function Reply.fill_rewound(draft: C.Draft, text: string, session: string?, now: number, linked: boolean, attached: boolean?): boolean
	local marked = attached ~= false and OmpWords.has_marker(text)
	if marked or attached then
		-- The armed text is never sent: this warns, and gates nothing.
		draft.armed = { text = "", said = if marked and linked
			then "This message holds an attachment: send it from omp's field in the pane"
			else "Rewound without the message's images: attach them again, or Undo" }
	end
	if (marked and linked) or blank(text) then
		return false
	end
	linked = linked and not OmpWords.has_attachment(text)
	if IN_FLIGHT[draft.state] or draft.stopping or draft.after_turn then
		return false
	end
	local untouched = (draft.rewound ~= nil and draft.buf.text == draft.rewound)
		or (draft.rewound_fill ~= nil and draft.buf.text == draft.rewound_fill)
	if not untouched and not blank(if draft.predicted ~= nil then "" else draft.buf.text) then
		return false
	end
	TextEdit.set(draft.buf, text)
	draft.rewound_fill = text
	if untouched and not linked then
		draft.rewound, draft.rewound_hold, draft.from_rewind = nil, nil, nil
	end
	Reply.keep_guess(draft)
	if linked then
		draft.rewound, draft.rewound_hold, draft.from_rewind = text, now + Rewound.ARM_S, Rewound.key(text, session)
	end
	if draft.state ~= "draft" then
		draft.state, draft.detail = "draft", nil
	end
	return true
end

-- The card's Undo of its rewind put the message `text` back in the
-- conversation (and out of omp's composer):
-- the field's untouched copy (Reply.fill_rewound) leaves too, before the
-- window reads that composer again.
function Reply.unfill_rewound(draft: C.Draft, text: string)
	if draft.armed ~= nil and draft.armed.text == "" then
		draft.armed = nil
	end
	if draft.rewound_fill ~= text or draft.buf.text ~= text or IN_FLIGHT[draft.state] then
		return
	end
	TextEdit.set(draft.buf, "")
	draft.rewound_fill = nil
	if draft.rewound ~= nil then
		draft.rewound_off, draft.rewound, draft.rewound_hold, draft.from_rewind = draft.rewound, nil, nil, nil
	end
end

-- omp's prediction (`agent.prediction`, its composer's ghost text) in the
-- field (user, 2026-11-04: "I want that string pre-filled in the reply box,
-- ready to send without a tab, but styled differently"). It fills an empty
-- field that is not sending, unless it is the prediction last cleared, edited,
-- passed over or sent (`dropped`); while unedited it follows the agent's
-- prediction, and the field empties when the prediction goes (the agent works
-- again). An edit (`touched`) keeps the text as your own. A dropped guess is
-- the empty field's placeholder, and ⇥ puts it back (`Reply.ghost`; user,
-- 2026-11-15: "if i backspace the last character, it reappears"). A field you
-- are in (`typing`) gets a new guess that way too: it would land under your
-- fingers and go out with what you type. Left empty, it takes that guess
-- (`late`).
--
-- `guesses` (Agent.guesses) are all of omp's guesses, the first being
-- `prediction` (user, 2026-12-14: "places guesses only in the composer and
-- allows the user to next/previous"). The field holds or offers one of them
-- (`guess_n`); a new first guess is a new set, which starts at its first.
function Reply.sync(draft: C.Draft, prediction: string?, guesses: { string }?, typing: boolean?)
	local offered = if prediction ~= nil and not blank(prediction) then prediction else nil
	if offered == nil then
		draft.dropped, draft.late = nil, nil
	end
	if IN_FLIGHT[draft.state] or draft.stopping or draft.after_turn then
		return
	end
	local old = draft.guesses
	local before = if old ~= nil then old[1] else nil
	local list = if offered == nil then nil elseif guesses ~= nil and guesses[1] == offered then guesses else { offered }
	-- A new roster revision often carries the same choices. Keep their
	-- identity so the roster saves only a change.
	if old ~= nil and list ~= nil and old ~= list and #old == #list then
		local same = true
		for i, text in list do
			if old[i] ~= text then same = false; break end
		end
		if same then list = old end
	end
	draft.guesses = list
	if draft.predicted ~= nil and draft.buf.text ~= draft.predicted then
		draft.predicted = nil
	end
	-- Where the field's guess, or the one it offers, is in the new list: a
	-- new set starts at its first, and a guess the list no longer holds goes.
	local at: number? = nil
	local held = if draft.predicted ~= nil then draft.predicted elseif old ~= nil then old[draft.guess_n or 1] else nil
	if list ~= nil and offered == before and held ~= nil then
		at = table.find(list, held)
	end
	-- Keep an explicit step back to the first choice distinct from the
	-- default. A delayed pane move must respect that choice too.
	draft.guess_n = if at ~= nil and (at > 1 or draft.guess_n ~= nil) then at else nil
	if draft.predicted ~= nil then
		if at == nil then
			-- The new guess never swaps under the one you are about to edit.
			TextEdit.set(draft.buf, if typing then "" else offered or "")
			draft.predicted, draft.armed = if typing then nil else offered, nil
			if typing then draft.dropped, draft.late = offered, offered end
		end
	elseif offered ~= nil and (typing or draft.buf.text ~= "") then
		-- Your own text, or you in the field, passes the guess over: the
		-- empty field offers it as its placeholder, not as text.
		if draft.buf.text ~= "" then
			draft.late = nil
		elseif offered ~= draft.dropped then
			draft.late = offered
		end
		draft.dropped = offered
	elseif offered ~= nil and draft.late == offered then
		Reply.use_guess(draft, true)
		draft.late = nil
	elseif offered ~= nil and offered ~= draft.dropped then
		local choice = if at ~= nil and list ~= nil then list[at] else offered
		TextEdit.set(draft.buf, choice)
		draft.predicted, draft.armed = choice, nil
	end
end

-- The guess the empty field offers (its placeholder): of the guess an edit,
-- the × or your own text took out, the one it stepped to (`guess_n`), while
-- omp still offers them. Nil while the field has text or a send is on its way
-- or just went.
function Reply.ghost(draft: C.Draft): string?
	local free = draft.state == "draft" or (draft.late ~= nil and not IN_FLIGHT[draft.state])
	if draft.guess_hidden or draft.dropped == nil or draft.buf.text ~= "" or not free or draft.stopping or draft.after_turn then
		return nil
	end
	local list = draft.guesses
	return if list ~= nil then list[draft.guess_n or 1] or list[1] else draft.dropped
end

-- How many guesses the field steps through: 2 or more while it offers one
-- (Reply.ghost) or holds one unedited; else 0.
function Reply.guess_count(draft: C.Draft): number
	local list = draft.guesses
	if list == nil or #list < 2 or IN_FLIGHT[draft.state] or draft.stopping or draft.after_turn
		or (draft.predicted == nil and Reply.ghost(draft) == nil) then
		return 0
	end
	return #list
end

-- Which guess the field offers or holds (1-based), as Reply.guess_count counts.
function Reply.guess_at(draft: C.Draft): number
	return draft.guess_n or 1
end

-- How long after the take button, or after a tap that ended a mark, the × in
-- its place ignores a tap (ms; the second tap of a quick double tap).
Reply.GUESS_TAP_MS = 400

-- Puts the guess the empty field offers in it (⇥, the take button), styled
-- as a guess until you edit it. Returns whether it did.
function Reply.use_guess(draft: C.Draft, automatic: boolean?): boolean
	local ghost = Reply.ghost(draft)
	if ghost == nil then
		return false
	end
	TextEdit.set(draft.buf, ghost)
	if not automatic then draft.guess_n = draft.guess_n or 1 end
	draft.predicted, draft.dropped, draft.armed, draft.late = ghost, nil, nil, nil
	return true
end

-- Steps `by` guesses (1 next, -1 previous; from the last back to the first):
-- the empty field offers that one, and a field that holds a guess unedited
-- holds that one instead. Returns whether it stepped.
function Reply.step_guess(draft: C.Draft, by: number): boolean
	local count = Reply.guess_count(draft)
	if count == 0 then
		return false
	end
	local list = draft.guesses :: { string }
	local n = (Reply.guess_at(draft) - 1 + by) % count + 1
	draft.guess_n = n
	if draft.predicted ~= nil then
		TextEdit.set(draft.buf, list[n])
		draft.predicted, draft.armed = list[n], nil
	end
	return true
end

-- The field's image and paste tokens that name one of its images or pastes,
-- in order, each followed by a space, and the text without them. A token
-- whose number names none is text.
local function split_tokens(buf: any): (string, string)
	local out: { string } = {}
	local images, pastes = buf.images or {}, buf.pastes or {}
	-- A callback that returns nil keeps the match (another glyph's `#n`).
	local rest = ((string.gsub :: any)(buf.text, "(" .. utf8.charpattern .. ")#(%d+)", function(icon: string, digits: string): string?
		-- `#01` is text: the tile's × takes out only the token as written.
		local n = tonumber(digits) :: number
		if tostring(n) == digits and ((icon == Images.ICON and images[n] ~= nil) or (icon == Pastes.ICON and pastes[n] ~= nil)) then
			table.insert(out, icon .. "#" .. digits .. " ")
			return ""
		end
		return nil
	end)) :: string
	return table.concat(out), rest
end

-- Whether the field holds words, not only image and paste tokens (the ×
-- is for words).
function Reply.has_words(draft: C.Draft): boolean
	local _, rest = split_tokens(draft.buf)
	return not blank(rest)
end

-- Takes the words out of the field (the × in it); its images and long
-- pastes stay, each with its own × (user, 2026-12-16: the × on a guess took
-- the screenshots added to it, with no way back). A prediction there stays
-- out of it, and a text held for "interrupt and send" or for the turn's end
-- is not sent. The × on a guess passes it over: the empty field offers the
-- next one (user, 2026-12-14: "implicitly they've rejected the first guess").
-- The words were the rewound prompt's: the attachments left do not stand
-- for it (`from_rewind`).
function Reply.clear(draft: C.Draft)
	local passed = draft.predicted ~= nil and draft.guesses ~= nil and #draft.guesses > 1
	draft.stopping, draft.stop_at, draft.after_turn, draft.after_switch = nil, nil, nil, nil
	draft.from_rewind, draft.console, draft.asked = nil, nil, nil
	local kept = split_tokens(draft.buf)
	TextEdit.set(draft.buf, kept)
	if kept == "" then
		draft.buf.images, draft.buf.pastes = nil, nil
	end
	touched(draft, 0)
	if passed then
		Reply.step_guess(draft, 1)
	end
end

-- Puts `text` at the cursor (a pasted image's mention): an edit like typing.
function Reply.insert(draft: C.Draft, text: string)
	local start = edit_at(draft)
	TextEdit.insert(draft.buf, text)
	touched(draft, start)
end

-- Replaces the whole text (an image's mention taken out by its ×). The edit
-- starts where the old and new text first differ (characters), so taking out
-- a mention typed on after a send in flight leaves the sent text unedited.
function Reply.replace(draft: C.Draft, text: string)
	local start = edit_at(draft)
	if start ~= nil then
		local old, same = draft.buf.text, 0
		while same < #old and same < #text and string.byte(old, same + 1) == string.byte(text, same + 1) do
			same += 1
		end
		-- Back to the start of a character the difference splits.
		while same > 0 and utf8.len(string.sub(old, 1, same)) == nil do
			same -= 1
		end
		start = utf8.len(string.sub(old, 1, same)) or 0
	end
	TextEdit.set(draft.buf, text)
	touched(draft, start)
	-- Text put in whole is not typed for a console (Reply.bind_console).
	draft.console = nil
end

-- A native `edit` event for the draft's field (TextEdit.native): a change of
-- the text is an edit like typing (`touched`). Returns TextEdit.native's
-- result.
function Reply.native(draft: C.Draft, ev: any): string?
	local start = edit_at(draft)
	if start ~= nil and type(ev) == "table" and type(ev.from) == "number" then
		start = NativeEdit.u16_to_chars(draft.buf.text, math.max(0, math.floor(ev.from)))
	end
	local result = (TextEdit.native :: any)(draft.buf, ev, false)
	if result == "changed" then touched(draft, start) end
	return result
end

-- The text you typed: none while the field holds only the prediction.
function Reply.typed(draft: C.Draft): string
	return if draft.predicted ~= nil then "" else draft.buf.text
end

local function identity(agent: any): C.Identity
	return { pane = agent.pane, cwd = agent.cwd, session = agent.session, state = agent.state, since = agent.since }
end

function Reply.blank(agent: any, now: number): C.Draft
	return { pane = agent.pane, identity = identity(agent), buf = { text = "", cursor = 0 }, state = "draft", at = now }
end

-- The identity the user sees is the one the window checks at send time, so a
-- draft that is not in flight follows the agent. A send in flight keeps the
-- identity it was made with.
function Reply.follow(draft: C.Draft, agent: C.Agent)
	if not IN_FLIGHT[draft.state] then draft.identity = identity(agent) end
end

-- The field's text goes to another draft (Field.adopt_old), unless it is on its way.
function Reply.move_text(from: C.Draft, to: C.Draft)
	if IN_FLIGHT[from.state] or from.predicted ~= nil then return end
	to.buf, from.buf = from.buf, { text = "", cursor = 0 }
	unlink(from)
end

-- omp can remove its ghost without moving the conversation (compaction,
-- sleep, restart). Only a ghost we actually saw can seed the saved set.
local function sync_guesses(draft: C.Draft, agent: C.Agent, typing: boolean)
	local session, turn = agent.omp_session, agent.guess_turn
	local known = session ~= nil and not agent.guessed and turn ~= nil and turn ~= ""
	-- A live ghost can beat the host's turn ID. Show that ghost on
	-- its own, without borrowing alternatives from an older answer.
	local live = agent.prediction ~= nil and session ~= nil and not agent.guessed and turn == nil
		and (agent.exact_session == nil or agent.exact_session == session)
	if draft.guess_session ~= nil and (turn == "" or agent.rewound ~= nil
		or (agent.exact_session ~= nil and agent.exact_session ~= draft.guess_session)
		or (session ~= nil and not agent.guessed and session ~= draft.guess_session)
		or (draft.guess_turn ~= nil and ((known and turn ~= draft.guess_turn)
			or (live and draft.guesses ~= nil and agent.prediction ~= draft.guesses[1])))) then
		draft.guess_session, draft.guess_turn, draft.guess_blocked = nil, nil, nil
		draft.guesses, draft.guess_n, draft.dropped, draft.late = nil, nil, nil, nil
	end
	-- Sleep and failed reads say nothing about a draft in omp.
	if agent.guess_blocked ~= nil or agent.prediction ~= nil then
		draft.guess_blocked = if agent.guess_blocked then true else nil
	end
	if IN_FLIGHT[draft.state] or draft.stopping or draft.after_turn then return end
	local prediction, guesses = agent.prediction, agent.guesses
	draft.guess_hidden = nil
	if live then draft.guess_session, guesses = session, nil end
	-- Confirmation invalidates the cached surface. Until it is read
	-- again, remember × without turning an unconfirmed guess into text.
	local pending = draft.guess_session ~= nil and draft.guess_turn == nil and prediction == nil
	if pending and known and draft.dropped ~= nil then
		-- Bind the rejection to this answer, not to identical words
		-- offered after a later turn. No live reading, so no saved text.
		draft.guess_turn, draft.guesses, draft.guess_n = turn, nil, nil
	end
	-- A returning first ghost alone cannot confirm or replace a selected
	-- alternative. Wait for the answer before offering that choice.
	local waiting = not known and (not live or (draft.guesses ~= nil and #draft.guesses > 1))
	if pending or (draft.guess_turn ~= nil and (waiting or agent.state ~= "idle" or draft.guess_blocked
		or (draft.guesses == nil and prediction == nil))) then
		-- No trustworthy match yet, or the pane has its own draft. Hide
		-- only unedited text, keeping the choice and the user's ×.
		draft.guess_hidden = true
		if draft.predicted ~= nil then
			if draft.buf.text == draft.predicted then TextEdit.set(draft.buf, "") end
			draft.predicted, draft.armed = nil, nil
		end
		return
	end
	if known and agent.state == "idle" and not agent.guess_blocked and agent.rewound == nil then
		local old = draft.guesses
		if draft.guess_turn ~= nil and old ~= nil and guesses == nil and (prediction == nil or prediction == old[1]) then
			prediction, guesses = old[1], old
		end
		if prediction ~= nil then draft.guess_session, draft.guess_turn = session, turn end
	end
	Reply.sync(draft, prediction, guesses, typing)
end

-- The draft of the agent's reply, created on first use. A question's field has
-- its own (lib/field.luau).
function Reply.draft(ui: C.Ui, agent: C.Agent, now: number): C.Draft
	local key = tostring(agent.pane)
	local draft = ui.drafts[key]
	if not draft then
		draft = Reply.blank(agent, now)
		ui.drafts[key] = draft
	end
	Reply.follow(draft, agent)
	-- A slash command's outcome (`sent` with omp's words,
	-- lib/commands.luau) tells what that command did: a turn that starts after
	-- it takes the words away, whatever sent its prompt (this field, omp's own
	-- pane, another agent; user, 2026-11-27: "the snapcompact notice
	-- persisted, even after subsequent prompts/turns"). `outcome_at` drops the
	-- second's fraction, and a turn the command began itself (a `continue`, a
	-- text omp sent to the model) started before its outcome came, so before
	-- the next whole second.
	if draft.state == "sent" and draft.detail ~= nil and draft.outcome_at ~= nil
		and agent.turn_started ~= nil and agent.turn_started >= draft.outcome_at + 1 then
		draft.detail = nil
	end
	Reply.sync_rewound(draft, agent.rewound, now, agent.rewound_in)
	sync_guesses(draft, agent, ui.editing == agent.pane)
	return draft
end

-- The quick reply number a key asks for (⌃1..⌃4), or nil.
local function quick_number(key: any): number?
	if key.ctrl and not key.meta and not key.alt then
		local n = tonumber(key.name)
		if n and n >= 1 and n <= C.LIMIT.quick and n == math.floor(n) then return n end
	end
	return nil
end

-- An editor key. Returns "send", "leave", "quick:<n>" (⌃1..⌃4: the block
-- sends that quick reply and the draft stays), "cut" (⌘X; the second value is
-- the cut text, for the clipboard), or nil when the editor handled the key itself.
function Reply.key(draft: C.Draft, key: any, mode: string?, touch: boolean?): (string?, string?)
	local name = key.name
	if ReturnKey.submit(key, ReturnKey.sends(mode, touch)) then
		return (if blank(draft.buf.text) then nil else "send"), nil
	end
	if name == "escape" or name == "esc" then return "leave", nil end

	local n = quick_number(key)
	if n then
		return "quick:" .. n, nil
	end

	-- omp's guess is text in the field like any other: typing edits or adds
	-- to it, and the edit makes it your own text (`touched`). The × clears it
	-- (user, 2026-11-04: "the user may want to edit or append the guess and
	-- send it"), and so does an edit that empties the field; ⇥ in the empty
	-- field puts it back, as omp's composer takes its ghost text (user,
	-- 2026-11-15: "tern itself uses tab to add the hint to the input box").
	-- With more guesses, ⇥ on a guess in the field puts the next one there
	-- and ⇧⇥ the one before, as omp's ⇥ picks another; ⇧⇥ in the empty field
	-- puts the guess before the offered one there.
	if name == "tab" and not key.ctrl and not key.alt and not key.meta then
		if key.shift then
			if draft.predicted ~= nil then
				Reply.step_guess(draft, -1)
			elseif Reply.ghost(draft) ~= nil then
				Reply.step_guess(draft, -1)
				Reply.use_guess(draft)
			end
		elseif not Reply.use_guess(draft) and draft.predicted ~= nil then
			Reply.step_guess(draft, 1)
		end
		return nil, nil
	end
	if name == "enter" and not key.ctrl and not key.alt then
		local start = edit_at(draft)
		TextEdit.insert(draft.buf, "\n")
		touched(draft, start)
		return nil, nil
	end

	local before = draft.buf.text
	local start = edit_at(draft)
	-- TextEdit.key returns `"cut", text` for ⌘X; its inferred type has one value.
	local result, payload = (TextEdit.key :: any)(draft.buf, key, true)
	if draft.buf.text ~= before then touched(draft, start) end
	if result == "cut" then return "cut", payload end
	return nil, nil
end

-- The draft's text.
function Reply.text(draft: C.Draft): string
	return draft.buf.text
end

-- Whether `text` of the field sends the path of a file: an image, or a long
-- paste that goes as its file.
function Reply.pictures(draft: C.Draft, text: string?): boolean
	local words, pastes = text or draft.buf.text, draft.buf.pastes or {}
	for _, n in Pastes.tokens(words) do
		if pastes[n] ~= nil and pastes[n].mode == "file" then return true end
	end
	return Images.expand(words, draft.buf.images) ~= words
end

-- Undo only the send that Reply.action stages before the outbox write. A
-- move note can delay that write: keep the buffer and any edits made since.
function Reply.send_rollback(draft: C.Draft): () -> ()
	local id, state, detail, sent, mode = draft.id, draft.state, draft.detail, draft.sent_text, draft.mode
	local beside, quick, console = draft.beside, draft.quick, draft.sent_console
	local images, pastes, edited = draft.sent_images, draft.sent_pastes, draft.sent_edited
	local text, doubt, seen, armed = draft.buf.text, draft.doubt, draft.unsure_seen, draft.armed
	local late, dropped = draft.late, draft.dropped
	local rewound, off, from, resending = draft.rewound, draft.rewound_off, draft.from_rewind, draft.resending
	return function()
		draft.id, draft.state, draft.detail, draft.sent_text, draft.mode = id, state, detail, sent, mode
		draft.beside, draft.quick, draft.sent_console = beside, quick, console
		local unchanged = draft.buf.text == text and not (draft.sent_edited and not edited)
		draft.sent_images, draft.sent_pastes, draft.sent_edited = images, pastes, edited
		if unchanged then
			draft.doubt, draft.unsure_seen, draft.armed = doubt, seen, draft.armed or armed
			draft.late, draft.dropped = late, dropped
			draft.rewound, draft.rewound_off, draft.from_rewind, draft.resending = rewound, off, from, resending
		end
	end
end

-- The send action for the outbox (id from ui.gen and ui.counter, which it
-- advances); nil for an empty text or a draft already sending. `text` sends a
-- quick reply's prompt instead of the typed text, which stays in the editor.
-- With `answer` (the dialog's question and step as the card shows them, and
-- on a form the field it is for), the typed text is an answer of your own to
-- the agent's dialog (act `answer`).
-- `mode` is how a working agent takes it (C.Mode). A prediction sent from
-- the field does not fill it again.
-- `submitted` freezes a delayed field send and keeps its normal image handling.
function Reply.action(ui: C.Ui, draft: C.Draft, roster_pane: number, now: number, text: string?, answer: { question: string, step: string, field: number?, input: string? }?, mode: C.Mode?, submitted: string?, session: string?): (C.Action?, string?)
	-- `sent_text` is the field's own text (its image and paste tokens), which
	-- `sent` clears; the payload names the images as omp's mentions
	-- (Images.expand) and holds each long paste (Pastes.expand). A paste
	-- whose file is gone fails the send, with the text kept.
	local sent = submitted or text or draft.buf.text
	-- While the card's own Edit & resend goes (its pen breathes), nothing is
	-- sent: it would land in the conversation omp is about to leave, and a
	-- turn it starts makes omp refuse the rewind.
	-- A resend under way keeps every other send of this draft back until
	-- its own goes (`resending`).
	if blank(sent) or IN_FLIGHT[draft.state] or draft.rewinding ~= nil
		or (draft.resend ~= nil and draft.resend.going ~= nil and not draft.resending) then return nil end
	local wire: string, pictures = sent, false
	local pastes: { C.Paste }? = nil
	if text == nil then
		local pasted, missing = Pastes.expand(sent, draft.buf.pastes)
		if pasted == nil then
			draft.state, draft.failed_at = "failed", now
			draft.detail = string.format("Pasted text #%d is gone: paste it again", missing or 0)
			return nil
		end
		wire = Images.expand(pasted, draft.buf.images)
		pictures = Reply.pictures(draft, sent)
		-- What the send holds, as it is now: a queued send keeps its pastes
		-- as sent (`pin`).
		if #Pastes.tokens(sent) > 0 then
			for i, entry in draft.buf.pastes or {} do
				pastes = pastes or {}
				(pastes :: { C.Paste })[i] = table.clone(entry)
			end
		end
	end
	local id = roster_pane .. "." .. ui.gen .. "." .. ui.counter
	ui.counter += 1
	-- A quick reply beside a text that may have arrived leaves its warning;
	-- a send of the field ends the one kept.
	if text == nil then
		draft.doubt = nil
	elseif Reply.own_warning(draft, draft.buf.text) then
		Reply.doubt(draft)
	end
	draft.id, draft.state, draft.detail, draft.sent_text, draft.mode = id, "sending", nil, sent, mode
	-- A text held until now (`submitted`), and a step before it, keep the mark
	-- of an edit meanwhile.
	if sent == draft.buf.text or (text == nil and submitted == nil) then draft.sent_edited = nil end
	draft.unsure_seen = nil
	draft.beside = if text ~= nil and sent ~= draft.buf.text then true else nil
	draft.sent_console = if answer ~= nil and answer.input ~= nil then true else nil
	draft.sent_pastes = pastes
	local images = draft.buf.images
	draft.sent_images = nil
	if text == nil and images ~= nil and #Images.tokens(sent) > 0 then
		draft.sent_images = table.clone(images)
	end
	draft.quick, draft.armed, draft.late = nil, nil, nil
	if text == nil and draft.predicted ~= nil then
		draft.dropped = if draft.guesses ~= nil then draft.guesses[1] else draft.predicted
	end
	-- A send ends the link to omp's composer (lib/rewound.luau). The field's
	-- own text, when it began as the prompt, stands for it: the window takes
	-- the prompt out of omp. A quick reply leaves it as your text, and omp's.
	local stands = if text == nil and answer == nil then draft.from_rewind else nil
	if draft.rewound ~= nil then
		draft.rewound_off, draft.rewound = draft.rewound, nil
	end
	if stands ~= nil then
		draft.from_rewind = nil
	end
	local payload: { [string]: any } = { text = wire, draft = id, mode = mode, rewound = stands,
		resend = if stands ~= nil and draft.resending then true else nil, images = if pictures then true else nil }
	draft.resending = nil
	if answer ~= nil then
		payload.question, payload.step, payload.field, payload.input = answer.question, answer.step, answer.field, answer.input
	end
	return {
		id = id,
		gen = ui.gen,
		act = if answer ~= nil then "answer" else "send",
		pane = draft.pane,
		identity = draft.identity,
		payload = payload,
		at = now,
	}, if answer == nil and not C.is_command(C.reply_text("omp", wire)) then session else nil
end

-- The queued send `id` of the draft (Draft.flights) and its index, or nil.
local function flight_of(draft: C.Draft, id: string): (C.Flight?, number?)
	for i, flight in draft.flights or {} do
		if flight.id == id then
			return flight, i
		end
	end
	return nil, nil
end

-- Whether action `id` is the draft's send in flight or one of its queued sends.
function Reply.owns(draft: C.Draft, id: string): boolean
	return draft.id == id or flight_of(draft, id) ~= nil
end

-- The sent text leaves the field: it empties, unless it was typed on after
-- the send, when only the new text stays. A field edited in any other way
-- since the send (`sent_edited`, set by `touched`) stays whole, also when it
-- still begins with the sent text (`ok` typed over as `okay now`).
local function release(draft: C.Draft)
	-- A quick reply went beside your own text, which stays whole.
	if draft.beside or draft.sent_edited then return end
	local sent = draft.sent_text or draft.buf.text
	if draft.buf.text == sent then
		TextEdit.set(draft.buf, "")
		draft.buf.images, draft.buf.pastes = nil, nil
	elseif string.sub(draft.buf.text, 1, #sent) == sent then
		-- Typed on after the send: only the new text stays.
		local rest = string.gsub(string.sub(draft.buf.text, #sent + 1), "^%s+", "")
		TextEdit.set(draft.buf, rest)
	end
end

-- The draft's send leaves the field for the pinned queue once omp holds it
-- (a steer or follow-up to a working agent): the field empties, unless it
-- was edited meanwhile, and takes the next text. `free`: it left before.
local function pin(draft: C.Draft, status: C.Status, free: boolean?)
	local sent = draft.sent_text or draft.buf.text
	-- The send's images and pastes, as they were when it went, go with it,
	-- also when the field keeps text typed on after it (a recall needs them to
	-- know the text omp holds).
	local pastes, images = draft.sent_pastes, draft.sent_images
	if not free then release(draft) end
	local flights = draft.flights or {}
	table.insert(flights, { id = draft.id :: string, text = sent, images = images, pastes = pastes, mode = draft.mode, state = status, at = draft.at, pinned = os.time() })
	draft.flights = flights
	draft.id, draft.state, draft.detail, draft.sent_text, draft.mode = nil, "draft", nil, nil, nil
	draft.sent_pastes, draft.sent_images, draft.sent_edited = nil, nil, nil
end

-- An ack for a queued send: its state, gone once the transcript shows it.
local function on_flight_ack(draft: C.Draft, flight: C.Flight, index: number, ack: C.Ack)
	local status = ack.status
	if status == "done" and ack.detail == "recalled" then
		-- The recall's own ack brings the text back (Reply.take).
		return
	elseif IN_FLIGHT[status] then
		flight.state, flight.detail = status, nil
	elseif status == "sent" or status == "done" then
		table.remove(draft.flights :: { C.Flight }, index)
		draft.last_sent = flight.text
	elseif status == "not_delivered" then
		flight.state, flight.failed_at = status, os.time()
		flight.detail = Reply.failure(status, ack.detail)
	elseif KEPT[status] then
		flight.state = status
		flight.detail = Reply.failure(status, ack.detail)
		if status ~= "unconfirmed" then
			flight.failed_at = os.time()
		end
	end
	if draft.flights ~= nil and #draft.flights == 0 then
		draft.flights = nil
	end
end

-- A command that failed after its text left the field (`release`) comes back
-- to it for a retry, unless the next text is there already.
local function restore(draft: C.Draft, released: boolean)
	if released and draft.sent_text ~= nil and blank(draft.buf.text) then
		TextEdit.set(draft.buf, draft.sent_text)
		draft.buf.images, draft.buf.pastes = draft.sent_images, draft.sent_pastes
	end
end

-- A console's answer that did not go keeps no copy beside the field: the
-- field holds it for another try.
local function forget_console(draft: C.Draft)
	if draft.sent_console then
		draft.sent_text, draft.sent_console = nil, nil
	end
end

-- The mark of a console's text ends once no such text is left:
-- an empty field with no edit to undo, no row, no text that can come back to
-- it, and no send on its way. In doubt it stays.
function Reply.lapse(draft: C.Draft)
	if not draft.private or draft.buf.text ~= "" or draft.buf.undo ~= nil or draft.buf.redo ~= nil then return end
	-- No undo is left to bring one of these back.
	draft.asked = nil
	if draft.flights == nil and draft.resend == nil and draft.sent_console == nil
		and draft.doubt == nil and not IN_FLIGHT[draft.state] then
		draft.private = nil
	end
end

-- Applies an ack to its draft: sending, queued, confirming, sent (the draft
-- clears), not_sent, not_delivered, unconfirmed (the text stays; no retry).
-- A steer or follow-up that omp holds (queued, confirming) leaves the field
-- for the pinned queue. An ack for another id changes nothing.
function Reply.on_ack(draft: C.Draft, ack: C.Ack)
	local id = if ack.dispatch then ack.dispatch.draft else draft.id
	if id == nil then return end
	local flight, index = flight_of(draft, id)
	if flight ~= nil then
		on_flight_ack(draft, flight, index :: number, ack)
		return
	end
	if draft.id == nil or id ~= draft.id then return end
	local status, was = ack.status, draft.state
	-- Editing a timed-out message makes a new draft, even when you type
	-- the same words again. A passive receipt belongs to the old one.
	if ack.dispatch ~= nil and ack.dispatch.watch_until ~= nil and was == "draft" then return end
	-- A slash command never waits in omp's queue: while omp works on it the
	-- draft says what omp shows (lib/commands.luau), and the field is free
	-- for the next text (user, 2026-11-25: "when i send /handoff or
	-- /compact … i want to prepare my next msg").
	local command = ack.dispatch ~= nil and ack.dispatch.command ~= nil
	-- A remote timeout has only the draft id, not the command dispatch.
	local released = was == "confirming" and (command or draft.command_released == true)
	draft.command_released = if status == "confirming" and (command or released) then true else nil
	if (status == "queued" or status == "confirming") and draft.mode ~= nil and draft.mode ~= "interrupt" and not command then
		pin(draft, status)
	elseif IN_FLIGHT[status] then
		if command and status == "confirming" and not released then
			release(draft)
		end
		draft.state, draft.detail = status, if command then ack.detail else nil
	elseif status == "sent" or status == "done" then
		local sent = draft.sent_text or ack.text or draft.buf.text
		draft.sent_pastes, draft.sent_images = nil, nil
		-- A console's answer (a password, maybe) is not kept as the last send.
		local answered = draft.sent_console == true
		draft.sent_console = nil
		-- Text typed while the send was in flight stays, still for its console
		-- after a console's answer. (With none left, a guess with the
		-- answer's text later is a reply.) A command's text left before, and
		-- after a late or repeated ack only the same text goes.
		local console = if answered then Reply.console(draft) else nil
		local whole = draft.buf.text
		if not released and (IN_FLIGHT[was] or (whole == sent and not draft.sent_edited)) then release(draft) end
		if draft.buf.text ~= whole then
			draft.console = if console ~= nil and Reply.has_words(draft) then { id = console, text = draft.buf.text } else nil
		end
		-- The arrow's or chip's flourish plays only while the send is new
		-- (lib/v_card.luau), not each time the card's reply area is drawn again.
		-- `outcome_at` is the same moment, saved: a turn after it ends a
		-- command's outcome (Reply.draft).
		if draft.state ~= "sent" then
			draft.sent_at = os.time()
			draft.outcome_at = draft.sent_at
		end
		-- A slash command's outcome says what it did (lib/commands.luau).
		draft.last_sent, draft.state, draft.detail = if answered then nil else sent, "sent", ack.detail
		if answered then
			-- With no copy of the answer to tell it by, the draft lets go of
			-- the send: the ack again (as after a reload) finds no draft and
			-- leaves the field's new text alone.
			draft.sent_text, draft.id, draft.asked = nil, nil, nil
			Reply.lapse(draft)
		end
	elseif released and (status == "not_delivered" or status == "not_sent" or status == "unconfirmed") and draft.sent_text ~= nil
		and not blank(draft.buf.text) and (draft.sent_edited or draft.buf.text ~= draft.sent_text or draft.sent_images ~= nil or draft.sent_pastes ~= nil) then
		-- The field took your next text meanwhile, or held your own beside a
		-- quick action: the command, which may not have reached omp, waits in
		-- a row above it with its own warning. (The same words can name another
		-- image or paste.)
		pin(draft, status, true)
		on_flight_ack(draft, (draft.flights :: { C.Flight })[#(draft.flights :: { C.Flight })], #(draft.flights :: { C.Flight }), ack)
	elseif status == "not_delivered" then
		restore(draft, released)
		forget_console(draft)
		draft.state, draft.failed_at = status, os.time()
		draft.detail = Reply.failure(status, ack.detail)
	elseif KEPT[status] then
		restore(draft, released)
		forget_console(draft)
		draft.state = status
		draft.detail = Reply.failure(status, ack.detail)
		if status ~= "unconfirmed" then
			draft.failed_at = os.time()
		end
	end
	-- The field's own warning outlasts a message that went beside it; a
	-- message that failed says its own first.
	-- A cold step's own `sent` is not the message that went beside it.
	local doubt = draft.doubt
	if doubt ~= nil and doubt.text == draft.buf.text and (draft.state == "sent" or draft.state == "draft")
		and (draft.stepping == nil or draft.id ~= draft.stepping) then
		draft.state, draft.detail = doubt.state, doubt.detail
		-- The send is over: its ack again finds no draft.
		draft.id, draft.sent_text = nil, nil
	end
	-- A new state is news again (lib/composer_mark.luau `unsure`).
	if draft.state ~= was then
		draft.unsure_seen = nil
	end
end

-- Whether the draft's own send is on its way (it neither sends again nor
-- takes a new send).
function Reply.in_flight(draft: C.Draft): boolean
	return IN_FLIGHT[draft.state] == true
end

-- Whether the send in flight is a /handoff omp still works on: the field is
-- free meanwhile (`on_ack`), but a send there is refused until the handoff ends.
function Reply.handing_off(draft: C.Draft): boolean
	if not Reply.in_flight(draft) or draft.sent_text == nil then
		return false
	end
	return Commands.is_handoff(Commands.parse(draft.sent_text :: string))
end

-- Whether omp still holds a queued send (it may yet arrive).
function Reply.held(flight: C.Flight): boolean
	return IN_FLIGHT[flight.state] == true
end

-- The queued sends in omp's order: its Steering queue, then After yield (the
-- follow-ups), each oldest first (omp 18.16 `updatePendingMessagesDisplay`).
function Reply.queue_order(draft: C.Draft): { C.Flight }
	local out: { C.Flight } = {}
	for _, steer in { true, false } do
		for _, flight in draft.flights or {} do
			if (flight.mode ~= "follow_up") == steer then
				table.insert(out, flight)
			end
		end
	end
	return out
end

-- The send omp's Edit takes back: its last steer still held, else its last
-- follow-up (omp 18.16 `popLastQueuedMessage`). Nil when omp holds none.
function Reply.newest_held(draft: C.Draft): C.Flight?
	local steer: C.Flight? = nil
	local follow: C.Flight? = nil
	for _, flight in draft.flights or {} do
		if IN_FLIGHT[flight.state] then
			if flight.mode == "follow_up" then
				follow = flight
			else
				steer = flight
			end
		end
	end
	return steer or follow
end

-- Takes queued send `id` out of the queue and back into the field, before
-- any text there (as omp's own Edit does); its images come along, their
-- tokens numbered after the field's own. While a send of the field is on its
-- way it goes after that text instead, so the ack can still take the sent text
-- out (`release`). The row's warning comes back with it: one that may have
-- arrived before the field's own, another only where the field has none.
-- Returns whether it was there.
function Reply.take(draft: C.Draft, id: string): boolean
	local flight, index = flight_of(draft, id)
	if flight == nil then return false end
	table.remove(draft.flights :: { C.Flight }, index :: number)
	-- An edit not started ends first: its Cancel would undo what comes here.
	Reply.end_edit(draft, flight.id .. "-before")
	-- Text typed for a console and other text never join: the field's takes a
	-- row, and the row's takes the field. (A send on its way keeps the field;
	-- a command omp works on has left it.)
	local bound = (flight :: any).console
	local held = if bound ~= nil then bound.id else nil
	if not blank(Reply.typed(draft)) and Reply.console(draft) ~= held and (not IN_FLIGHT[draft.state] or working(draft)) then
		set_row(draft, flight.id .. "-swap", draft.buf, Reply.console(draft), SWAPPED)
		TextEdit.set(draft.buf, "")
		draft.buf.images, draft.buf.pastes = nil, nil
	end
	if draft.flights ~= nil and #(draft.flights :: { C.Flight }) == 0 then
		draft.flights = nil
	end
	local own = draft.buf.images or {}
	local own_pastes = draft.buf.pastes or {}
	local text = flight.text
	local images: { string } = table.clone(own)
	local pastes: { C.Paste } = table.clone(own_pastes)
	if flight.images ~= nil and #own > 0 then
		text = string.gsub(text, Images.ICON .. "#(%d+)", function(n: string): string
			return Images.ICON .. "#" .. tostring((tonumber(n) :: number) + #own)
		end)
	end
	if flight.pastes ~= nil then
		text = Pastes.shift(text, #own_pastes)
	end
	for _, path in flight.images or {} do
		table.insert(images, path)
	end
	for _, entry in flight.pastes or {} do
		table.insert(pastes, entry)
	end
	-- omp's guess in the field is not your text.
	local rest = Reply.typed(draft)
	local console = held or (if blank(rest) then nil else Reply.console(draft))
	local after = IN_FLIGHT[draft.state] and not blank(rest)
	local joined = if blank(rest) then text elseif after then rest .. "\n" .. text else text .. "\n" .. rest
	-- An empty field has no warning of its own (a swap emptied it, maybe).
	local state: C.Status, detail: string?, failed_at: number? = "draft", nil, nil
	if not blank(rest) then
		state, detail = state_of(draft, draft.buf.text)
		failed_at = draft.failed_at
	end
	if warns(flight.state, flight.detail) and state ~= "unconfirmed" and (flight.state == "unconfirmed" or not warns(state, detail)) then
		state, detail, failed_at = flight.state, flight.detail, flight.failed_at
	end
	Reply.release(draft)
	TextEdit.set(draft.buf, joined)
	draft.buf.cursor = utf8.len(if after then joined else text) or #text
	draft.buf.images = if #images > 0 then images else nil
	draft.buf.pastes = if #pastes > 0 then pastes else nil
	touched(draft)
	-- What the field said of a text that is gone goes too.
	if blank(rest) and not IN_FLIGHT[draft.state] then draft.state, draft.detail = "draft", nil end
	if warns(state, detail) and not IN_FLIGHT[draft.state] then
		draft.state, draft.detail, draft.failed_at = state, detail, failed_at or os.time()
		-- The warning is of this text now, not of an earlier send's.
		draft.id, draft.sent_text = nil, nil
	elseif warns(state, detail) then
		-- It comes back once what is on its way has gone.
		draft.doubt = { text = joined, state = state, detail = detail }
	end
	draft.console = if console ~= nil then { id = console, text = joined } else nil
	return true
end

-- The notice for a message that did not go, where no card can say so: why,
-- and how its text begins.
function Reply.lost(text: string, why: string, draft: C.Draft?): string
	if draft ~= nil and draft.private then text = "your text" end
	local words = string.gsub(string.match(text, "^%s*([^\n]*)") or "", "%s+$", "")
	local cut = utf8.offset(words, 41)
	if cut ~= nil and cut <= #words then words = string.sub(words, 1, cut - 1) .. "…" end
	return "Not sent, " .. why .. ": " .. words
end

-- The text you typed in the field and did not send, and whose state tells of
-- it (the draft's, or what the pen kept): none for a password, a console's
-- text, a guess, or one a notice named.
local function own_text(draft: C.Draft): (string?, any)
	local typed: string, from: any = Reply.typed(draft), draft
	-- Under the pen, a message not changed went before: only the reply it was
	-- put above is unsent (lib/resend.luau).
	local resend = draft.resend
	if resend ~= nil and resend.going == nil then
		local before = resend.before
		local own = if before.predicted == nil then before.buf.text else ""
		if typed == resend.prompt or typed == resend.prompt .. "\n" .. own then typed, from = own, before end
	end
	if blank(typed) or draft.told == typed or Reply.console(draft) ~= nil then return nil, from end
	return typed, from
end

-- The rows of `draft`, with one for the reply that an edit of a sent message
-- set aside.
local function rows_of(draft: C.Draft): { C.Flight }?
	local earlier = Reply.put_above(draft)
	if earlier == nil then return draft.flights end
	local saved: any = { flights = table.clone(draft.flights or {}) }
	-- One id at each save, and none that a row of an earlier load has.
	local n = 0
	while flight_of(draft, "edit:" .. tostring(draft.at) .. ":" .. n) ~= nil do n += 1 end
	set_row(saved, "edit:" .. tostring(draft.at) .. ":" .. n, earlier, nil, RELOADED, (draft.resend :: C.Resend).before)
	saved.flights[#saved.flights].at = draft.at
	return saved.flights
end

-- The notice for what a draft whose agent goes had not sent, or nil: the text
-- you typed, else its newest row, with the count of the others.
function Reply.unsent(draft: C.Draft, why: string): string?
	local typed, from = own_text(draft)
	-- `own_text` can give that reply itself.
	local flights = (if from ~= draft then draft.flights else rows_of(draft)) or {}
	local newest: any = flights[1]
	for _, flight in flights do
		if flight.at >= newest.at then newest = flight end
	end
	if typed == nil and newest == nil then return nil end
	local count = #flights + (if typed ~= nil then 1 else 0)
	local said: string, state: C.Status
	if typed ~= nil then
		said, state = typed, (state_of(from, typed))
	else
		-- A console's text (a password, maybe) is not repeated.
		said, state = if newest.console ~= nil then "text typed for a console" else newest.text, newest.state
	end
	local words = Reply.lost(said, why, draft)
	if state == "unconfirmed" or IN_FLIGHT[state] then words = "Delivery not confirmed" .. string.sub(words, #"Not sent" + 1) end
	return if count > 1 then words .. " (and " .. (count - 1) .. " more)" else words
end

-- Why `pane`, which `list` does not list, takes no text: its window closed and
-- the list has its row, or it left the list.
function Reply.absent(list: C.List, pane: number): string
	for _, row in list.background or {} do
		if row.pane == pane then return "the agent's window was closed" end
	end
	return "the agent left the list"
end

-- A message that did not reach omp shows on its card, and so does text typed
-- and never sent. Once that card's pane is gone for good (`gone`), no view
-- shows it: the notice for one such draft, by the field's text, else its
-- newest message. A password, a console's text and a guess are never said.
-- `seen` holds the panes this window listed with such text, so each is told of
-- once and an old draft says nothing after a reload.
function Reply.lost_rows(ui: C.Ui, seen: { [number]: boolean }, list: C.List, gone: (pane: number) -> boolean): string?
	for _, draft in ui.drafts do
		local flights, pane = draft.flights, draft.pane
		local typed = own_text(draft)
		if flights == nil and typed == nil and Reply.put_above(draft) == nil then continue end
		local listed = false
		for _, agent in list.agents do
			if agent.pane == pane then listed = true; break end
		end
		if listed then seen[pane] = true; continue end
		if not seen[pane] or not gone(pane) then continue end
		-- A send of the field, or a hold, ends first and says its own.
		local waits = typed ~= nil and (IN_FLIGHT[draft.state] == true or draft.stopping or draft.after_turn or Reply.resending(draft))
		for _, flight in flights or {} do
			-- One on its way, or that omp may hold, gets its outcome first.
			if Reply.held(flight) then waits = true end
		end
		if waits then continue end
		seen[pane] = nil
		return Reply.unsent(draft, Reply.absent(list, pane))
	end
	return nil
end

-- Ends a hold that can no longer send, with why (nothing where there is
-- none): its text stays in the field and does not read as never sent.
-- `agent`: its row, when the list still has one (it exited, or is parked);
-- else `absent` says why it has none (Reply.absent).
function Reply.unhold(draft: C.Draft, agent: C.Agent?, absent: string?)
	Reply.release(draft)
	local why = if agent == nil then absent or "the agent left the list" elseif agent.state == "parked" then "the agent is parked" else "the agent has exited"
	draft.state, draft.detail, draft.failed_at = "failed", "Not sent: " .. why, os.time()
end

-- Moves each draft whose pane left the list to the pane its agent runs in now
-- (`moves`: Moves.read of kv `moves_v1`): a restart of an omp that is its
-- pane's own program, and a folder move, give the agent a new pane. The whole
-- draft goes, with its images, folded pastes and queued sends' rows. Text
-- typed in the new card meanwhile stays, after the old text. A send on its
-- way, on either side, waits for its outcome: the next list tries again. So
-- does text that goes later by itself in the new card (held for the turn's
-- end or a stop, a resend under way, `cold`: a cold cache's hold), which
-- would take the old text with it, and while it edits a message (Cancel
-- would take it out again). The old card's own hold ends (`unhold`).
-- True when a draft moved.
function Reply.carry(ui: C.Ui, list: C.List, moves: { [number]: number }, cold: (pane: number) -> boolean): boolean
	local listed: { [number]: boolean } = {}
	for _, agent in list.agents do listed[agent.pane] = true end
	local function busy(draft: C.Draft): boolean
		local resend = draft.resend
		if IN_FLIGHT[draft.state] or (resend ~= nil and (resend.going ~= nil or resend.ready == true)) then return true end
		for _, flight in draft.flights or {} do
			if Reply.held(flight) then return true end
		end
		return false
	end
	local moved = false
	for key, draft in table.clone(ui.drafts) do
		local old, to = draft.pane, moves[draft.pane]
		if to == nil or listed[old] or not listed[to] or busy(draft) or cold(old) or cold(to) then continue end
		local name = tostring(to)
		local here = ui.drafts[name]
		if here ~= nil and (busy(here) or here.after_turn or here.stopping or here.resend ~= nil) then continue end
		if draft.after_turn or draft.stopping then Reply.unhold(draft) end
		-- A late move must not replace a selection or × made in the new
		-- pane. An untouched first guess still yields to the saved choice.
		local chose = here ~= nil and ((here.dropped ~= nil and here.late == nil) or here.guess_n ~= nil)
		if here == nil or (not chose and blank(Reply.typed(here)) and here.flights == nil) then
			if ui.editing == to and draft.predicted ~= nil and draft.buf.text == draft.predicted then
				-- Preserve the old selection as a hint, not text under the caret.
				TextEdit.set(draft.buf, "")
				Reply.keep_guess(draft)
				draft.late = draft.dropped
			end
			draft.pane, draft.identity.pane = to, to
			ui.drafts[name] = draft
		else
			local flights = here.flights or {}
			for _, flight in draft.flights or {} do table.insert(flights, flight) end
			local id = "carried:" .. key
			-- The edit does not move into another field: its earlier reply does.
			local earlier = Reply.put_above(draft)
			if earlier ~= nil then
				local before = (draft.resend :: C.Resend).before
				local state, detail = state_of(before :: any, earlier.text)
				local warned = warns(state, detail)
				table.insert(flights, { id = id .. "-before", text = earlier.text, images = earlier.images, pastes = earlier.pastes,
					state = if warned then state else "not_sent", detail = if warned then detail else CARRIED, at = draft.at } :: any)
			end
			if not blank(Reply.typed(draft)) then
				-- Only the binding that still holds for this text.
				local console = Reply.console(draft)
				local state, detail = state_of(draft, draft.buf.text)
				local warned = warns(state, detail)
				table.insert(flights, { id = id, text = draft.buf.text, images = draft.buf.images, pastes = draft.buf.pastes,
					console = if console ~= nil then { id = console, text = draft.buf.text } else nil,
					state = if warned then state else "not_sent", detail = if warned then detail else CARRIED,
					failed_at = if warned then draft.failed_at else nil, at = draft.at } :: any)
			end
			here.flights = if #flights > 0 then flights else nil
			here.private = here.private or draft.private
			-- You may have typed in the new pane before the move arrived.
			-- Carry the choices, not the old field's prediction. Keep them
			-- hidden until sync_guesses matches the new pane's session and turn.
			if not chose and here.guess_turn == nil and draft.guess_turn ~= nil then
				here.guess_session, here.guess_turn = draft.guess_session, draft.guess_turn
				here.guesses, here.guess_n = draft.guesses, draft.guess_n
				here.dropped, here.guess_hidden = draft.dropped, true
				here.guess_blocked = here.guess_blocked or draft.guess_blocked
			end
			-- Text for another console, or for none, stays a row above the new
			-- card's; the rest joins it, warning and all.
			if blank(Reply.typed(here)) or Reply.console(draft) == Reply.console(here) then
				Reply.take(here, id)
			end
		end
		moved = true
		ui.drafts[key] = nil
		if ui.open == old then ui.open = to end
		if ui.editing == old then ui.editing = to end
		if ui.choosing == old then ui.choosing = to end
		for lane, pane in ui.cursor do
			if pane == old then ui.cursor[lane] = to end
		end
		local picks = ui.crew_pick
		if picks ~= nil then
			for root, pane in table.clone(picks) do
				if pane == old then picks[root] = to end
				if root == old then picks[root], picks[to] = nil, picks[root] end
			end
		end
		local follow = ui.crew_follow
		if follow ~= nil then
			if follow.pane == old then follow.pane = to end
			if follow.root == old then follow.root = to end
		end
	end
	return moved
end

-- Drops queued send `id` (the × of one that did not go through).
function Reply.drop(draft: C.Draft, id: string)
	local _, index = flight_of(draft, id)
	if index ~= nil then
		table.remove(draft.flights :: { C.Flight }, index)
		if #(draft.flights :: { C.Flight }) == 0 then
			draft.flights = nil
		end
	end
end

local warnings = 0

-- A send gate (code that runs, a send that may have arrived): the
-- first send of `text` arms it, and the field's mark says `said`
-- (lib/composer_mark.luau) until the next send, which goes; an edit
-- disarms it (`touched`). Returns whether it armed, so this send holds.
-- `now` (tern.now() ms): a tap from before the card showed the warning does
-- not confirm it (lib/shown.luau `admit`, by the warning's `id`).
function Reply.arm(draft: C.Draft, text: string, said: string, now: number?): boolean
	if draft.armed ~= nil and draft.armed.text == text then
		return false
	end
	warnings += 1
	draft.armed = { text = text, said = said, id = warnings, at = now }
	return true
end

-- The console (C.Live.input) the field's text was typed for, or nil. The
-- bind holds only while the text is the text typed for it: a sent answer's
-- clear, a guess or a send taken back makes the text the field's own.
function Reply.console(draft: C.Draft): string?
	local bound = draft.console
	return if bound ~= nil and bound.text == draft.buf.text and draft.predicted == nil then bound.id else nil
end

-- After an edit of the text from `before`: text started in a blank field is
-- for the console that shows (`shown`, nil for none), and an edit of other
-- text keeps what it was for (`was`, Reply.console before the edit: a guess
-- or text put in whole is for none). So one key never makes a reply a console's
-- answer, nor a console's answer a reply. With the `key` that made the
-- edit, only typed text in a blank field is for the console: a guess (⇥)
-- or an undo brings back text typed for something else. A console's text that
-- an undo, or an edit of Tern's own in one step, brings back is for that
-- console again (`draft.asked`).
function Reply.bind_console(draft: C.Draft, shown: string?, before: string, was: string?, key: any?)
	local typed = key == nil or (type(key.text) == "string" and key.text ~= "" and key.ctrl ~= true and key.meta ~= true and draft.predicted == nil)
	-- A field with only attachments has no words to be for anything.
	local _, words = split_tokens({ text = before, images = draft.buf.images, pastes = draft.buf.pastes })
	local id = if blank(words) then (if typed then shown else nil) else was
	-- Each text of a console's that an edit took away, for its console: an undo
	-- gives it back (not one that was only typed on).
	local asked, text = draft.asked or {}, draft.buf.text
	if was ~= nil and string.sub(text, 1, #before) ~= before then asked[before] = was end
	if id == nil and blank(words) and not blank(text) and (if key == nil then #text > 1 else not typed) then id = asked[text] end
	draft.asked = if next(asked) ~= nil then asked else nil
	-- Attachments alone are for nothing: they go as a reply, or nowhere.
	draft.console = if id ~= nil and Reply.has_words(draft) then { id = id, text = draft.buf.text } else nil
	-- The field held or may hold a console's text: until none of it is left
	-- (`Reply.lapse`), no notice repeats this draft's words.
	if shown ~= nil or id ~= nil then draft.private = true end
end

-- Why the field's text does not go now, or nil (roster.luau `do_send`):
-- text typed for a console goes to that console only, and a console's
-- field sends only text typed for it. So a reply left in the field, or text
-- whose console closed, waits. A console takes typed text only (an
-- attachment's token would go to the program as a path), and an edit of a
-- sent message (C.Resend) would take the console's answer as its new text.
function Reply.console_refusal(draft: C.Draft?, shown: string?): string?
	local bound = if draft ~= nil then Reply.console(draft) else nil
	if (bound ~= nil or shown ~= nil) and bound ~= shown then
		return if shown == nil then "Not sent: the console closed or changed. Your text stays" else "Not sent: this text was not typed for this console"
	elseif shown == nil or draft == nil then
		return nil
	elseif draft.resend ~= nil then
		return "Not sent: cancel the message edit first"
	elseif string.find(draft.buf.text, Images.ICON .. "#", 1, true) ~= nil or #Pastes.tokens(draft.buf.text) > 0 then
		return "Not sent: a console takes text only. Remove the attachment"
	end
	return nil
end

-- A plain table for the block's `save`.
function Reply.dump(draft: C.Draft, waits: boolean?): { [string]: any }
	local id = draft.identity
	-- An edit of a sent message is not saved: the reply it was put above
	-- waits in a row after the load.
	local flights = rows_of(draft)
	return {
		pane = draft.pane,
		text = draft.buf.text,
		cursor = draft.buf.cursor,
		images = draft.buf.images,
		pastes = draft.buf.pastes,
		identity = { pane = id.pane, cwd = id.cwd, session = id.session, state = id.state, since = id.since },
		id = draft.id,
		state = draft.state,
		detail = draft.detail,
		last_sent = draft.last_sent,
		sent_text = draft.sent_text,
		sent_edited = draft.sent_edited,
		command_released = draft.command_released,
		beside = draft.beside,
		sent_console = draft.sent_console,
		sent_pastes = draft.sent_pastes,
		sent_images = draft.sent_images,
		predicted = draft.predicted,
		console = draft.console,
		private = draft.private,
		dropped = if draft.guess_session == nil or draft.guess_turn ~= nil then draft.dropped else nil,
		late = draft.late,
		guess_session = if draft.guess_turn ~= nil then draft.guess_session else nil,
		guess_blocked = draft.guess_blocked,
		guess_turn = draft.guess_turn,
		guesses = if draft.guess_turn ~= nil then draft.guesses else nil,
		guess_n = draft.guess_n,
		rewound = draft.rewound,
		rewound_off = draft.rewound_off,
		from_rewind = draft.from_rewind,
		mode = draft.mode,
		stopping = draft.stopping,
		-- The field's message waits in Simul: `restore` says that it did not go.
		waited = if draft.after_turn or waits then true else nil,
		held_session = draft.held_session,
		held_before = draft.held_before,
		flights = flights,
		doubt = if draft.doubt ~= nil and draft.doubt.text == draft.buf.text then draft.doubt else nil,
		outcome_at = draft.outcome_at,
		at = draft.at,
	}
end

-- The paths of a saved draft's images (lib/images.luau), or nil.
local function read_images(raw: any): { string }?
	if type(raw) ~= "table" then return nil end
	local out: { string } = {}
	for i, path in raw do
		if type(i) ~= "number" or type(path) ~= "string" then return nil end
		out[i] = path
	end
	return if #out > 0 then out else nil
end

-- The queued sends of a saved draft, or nil.
local function read_flights(raw: any): { C.Flight }?
	if type(raw) ~= "table" then return nil end
	local out: { C.Flight } = {}
	for _, f in raw do
		if type(f) == "table" and type(f.id) == "string" and type(f.text) == "string" and type(f.state) == "string" and STATES[f.state] and f.state ~= "draft" then
			table.insert(out, {
				id = f.id,
				text = f.text,
				images = read_images(f.images),
				pastes = Pastes.read(f.pastes),
				mode = if type(f.mode) == "string" and MODES[f.mode] then f.mode else nil,
				state = f.state,
				detail = if type(f.detail) == "string" then f.detail else nil,
				at = if type(f.at) == "number" then f.at else 0,
				console = if type(f.console) == "table" and type(f.console.id) == "string" and f.console.text == f.text
					then { id = f.console.id, text = f.text } else nil,
			} :: any)
		end
	end
	return if #out > 0 then out else nil
end

-- Validates a saved value; nil when it is not a draft. A draft saved in
-- sending, queued or confirming comes back as it was, so the block can wait
-- for its ack.
function Reply.restore(raw: any): C.Draft?
	if type(raw) ~= "table" then return nil end
	local id = raw.identity
	if type(raw.pane) ~= "number" or type(raw.text) ~= "string" or type(id) ~= "table" then return nil end
	if type(id.pane) ~= "number" or type(id.cwd) ~= "string" or type(id.state) ~= "string" or type(id.since) ~= "number" then return nil end
	if type(raw.state) ~= "string" or not STATES[raw.state] then return nil end
	if raw.id ~= nil and type(raw.id) ~= "string" then return nil end
	if IN_FLIGHT[raw.state] and raw.id == nil then return nil end
	local cursor = if type(raw.cursor) == "number" then raw.cursor else utf8.len(raw.text) or #raw.text
	-- `raw` is untyped saved data; every field was checked above.
	local restored: C.Draft = {
		pane = raw.pane,
		identity = { pane = id.pane, cwd = id.cwd, session = if type(id.session) == "number" then id.session else nil, state = id.state, since = id.since },
		buf = { text = raw.text, cursor = cursor, images = read_images(raw.images), pastes = Pastes.read(raw.pastes) },
		id = raw.id,
		state = raw.state,
		detail = if type(raw.detail) == "string" then raw.detail else nil,
		at = if type(raw.at) == "number" then raw.at else 0,
		outcome_at = if type(raw.outcome_at) == "number" then raw.outcome_at else nil,
		last_sent = if type(raw.last_sent) == "string" then raw.last_sent else nil,
		sent_text = if type(raw.sent_text) == "string" then raw.sent_text else nil,
		sent_edited = if raw.sent_edited == true then true else nil,
		command_released = if raw.state == "confirming" and raw.command_released == true then true else nil,
		beside = if raw.beside == true then true else nil,
		sent_console = if raw.sent_console == true then true else nil,
		sent_pastes = Pastes.read(raw.sent_pastes),
		-- A send in flight saved before `sent_images` has its images in
		-- the field still.
		sent_images = read_images(raw.sent_images)
			or (if IN_FLIGHT[raw.state] and type(raw.sent_text) == "string" and #Images.tokens(raw.sent_text) > 0 then read_images(raw.images) else nil),
		predicted = if type(raw.predicted) == "string" and raw.predicted == raw.text then raw.predicted else nil,
		console = if type(raw.console) == "table" and type(raw.console.id) == "string" and raw.console.text == raw.text
			then { id = raw.console.id, text = raw.text } else nil,
		private = if raw.private == true or raw.console ~= nil then true else nil,
		dropped = if type(raw.dropped) == "string" then raw.dropped else nil,
		rewound = if type(raw.rewound) == "string" and raw.rewound == raw.text then raw.rewound else nil,
		rewound_off = if type(raw.rewound_off) == "string" then raw.rewound_off else nil,
		from_rewind = if type(raw.from_rewind) == "string" and raw.text ~= "" then raw.from_rewind else nil,
		mode = if type(raw.mode) == "string" and MODES[raw.mode] then raw.mode else nil,
		stopping = if raw.stopping == true then true else nil,
		held_session = if type(raw.held_session) == "string" then raw.held_session else nil,
		held_before = if type(raw.held_before) == "string" then raw.held_before else nil,
		-- A hold for the turn's end never survives a reload: the text loads in
		-- the field, unsent. Simul 0.299.0 to 0.299.3 saved holds for a
		-- handoff's end that look like a turn's, so no saved hold can be told
		-- safe to send without another Send.
		after_turn = nil,
		flights = read_flights(raw.flights),
		doubt = if type(raw.doubt) == "table" and type(raw.doubt.text) == "string" and STATES[raw.doubt.state]
			then { text = raw.doubt.text, state = raw.doubt.state, detail = if type(raw.doubt.detail) == "string" then raw.doubt.detail else nil } else nil,
	} :: any
	local scoped = type(raw.guess_session) == "string" and type(raw.guess_turn) == "string" and raw.guess_turn ~= ""
	if scoped and raw.guesses == nil and restored.dropped ~= nil then
		restored.guess_session, restored.guess_turn, restored.guess_hidden = raw.guess_session, raw.guess_turn, true
	elseif scoped and type(raw.guesses) == "table" and #raw.guesses >= 1 and #raw.guesses <= C.LIMIT.guesses then
		local choices: { string } = {}
		for i = 1, #raw.guesses do
			local text = raw.guesses[i]
			if type(text) ~= "string" or blank(text) or (utf8.len(text) or math.huge) > C.LIMIT.prediction then break end
			table.insert(choices, text)
		end
		if #choices == #raw.guesses then
			restored.guess_session, restored.guess_turn, restored.guesses = raw.guess_session, raw.guess_turn, choices
			restored.guess_blocked = if raw.guess_blocked == true then true else nil
			if type(raw.guess_n) == "number" and choices[raw.guess_n] ~= nil then restored.guess_n = raw.guess_n end
			if raw.late == choices[1] then restored.late = raw.late end
		end
	end
	for _, flight in restored.flights or {} do
		if (flight :: any).console ~= nil then restored.private = true end
	end
	if raw.waited == true and not blank(restored.buf.text) then
		local why = "Not sent: Simul reloaded while it waited"
		if IN_FLIGHT[restored.state] then
			-- A step or a command is on its way, beside it or before it: the
			-- field says why once that ends (`on_ack`). Its own send says its own.
			if Reply.foreign(restored, restored.buf.text) or working(restored) then
				Reply.keep_guess(restored)
				restored.doubt = restored.doubt or { text = restored.buf.text, state = "failed", detail = why } :: any
			end
		elseif restored.state ~= "unconfirmed" then
			Reply.keep_guess(restored)
			restored.state, restored.detail = "failed", why
			-- A late ack of an earlier send says nothing of it.
			restored.id, restored.sent_text = nil, nil
		end
	end
	return restored
end

return Reply
