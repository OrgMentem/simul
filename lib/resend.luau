--!strict
-- Edit and resend your newest message from its card (0.343.0). 0.340.0's
-- pen rewound omp at once, also in the middle of a turn (user, 2026-12-05:
-- "it lacks any visual cues that tell a user what just happened. it also
-- interrupts and rewinds a working session with no warning to the user,
-- losing work"); design B of prototype/edit-cues, "edit first, rewind on
-- send", replaced it.
--
-- The pen beside your message puts it in the card's field, above any draft,
-- and nothing reaches omp yet: the message reads as being edited, the turn
-- under it dims, and a band says what the send takes out of the conversation,
-- that a working turn stops, and that the turn's file edits stay
-- (lib/v_prompt.luau). The field's ×, esc or the pen again put it back.
-- The send (the field's arrow, its tip Rewind and send or Stop, rewind and
-- send; the keys too) asks omp to rewind (act `edit-turn`); once omp gave the message
-- back (Reply.sync_rewound) the edited text goes in its place as a plain
-- reply that takes omp's copy out of its composer (roster.luau
-- `send_stopped`, Dispatch.rewound), and the new message reads "edited".

local C = require("./contracts")
local TextEdit = require("./textedit")
local Rewound = require("./rewound")
local Steps = require("./steps")
local require = require("./once")(function(path: string): any return (require(path)) end)

local Resend = {}

local function blank(text: string): boolean
	return string.find(text, "%S") == nil
end

-- What the turn under the message did: its calls (nil when not known), the
-- file edits seen among them (omp keeps those on disk when it rewinds), and
-- whether there may be others: an edit still running, one that failed (a part
-- of it, or all, may have landed), or items the stream left out that the turn's whole count (`work`) does not rule out.
function Resend.counts(stream: C.Stream, work: C.Work?): (number?, number, boolean)
	local steps: number?, edits, seen, unsure = 0, 0, 0, false
	for _, item in stream.items do
		if item.k ~= "call" then continue end
		steps = (steps :: number) + 1
		local name = string.lower(item.name or "")
		if Steps.EDITS[name] then seen += 1 end
		if item.halt == "skipped" or not Steps.edit_call({ name = name, target = item.target }) then continue end
		-- A replayed call has no times, and it ended.
		if item.failed or item.halt ~= nil or (item.started ~= nil and item.ended == nil) then
			unsure = true
		else
			-- One call can edit several files: each is a file edit.
			edits += 1 + #(item.more or {})
		end
	end
	if stream.omitted > 0 or not stream.whole then
		if work ~= nil and work.whole then
			steps = work.calls
			local calls = 0
			for _, kind in work.kinds do
				if Steps.EDITS[string.lower(kind.name)] then calls += kind.n end
			end
			unsure = unsure or calls > seen
		else
			steps, unsure = nil, true
		end
	end
	return steps, edits, unsure
end

-- The field's buffer as it stands, with copies of its attachments (each
-- paste's entry too: its way can change), so Cancel can put it back
-- whatever the edit did to it (× drops them).
local function snapshot(buf: any): any
	local copy = table.clone(buf)
	copy.images = if buf.images ~= nil then table.clone(buf.images) else nil
	if buf.pastes ~= nil then
		copy.pastes = {}
		for i, entry in buf.pastes do
			copy.pastes[i] = if type(entry) == "table" then table.clone(entry) else entry
		end
	end
	return copy
end

-- The pen: the message goes above the field's own text (a guess is no text
-- of yours: it goes). What the field held, and its link to a rewind made in
-- the pane, wait for Cancel.
function Resend.start(draft: C.Draft, prompt: string, turn: string)
	require("./reply").park_console(draft)
	local own = if draft.predicted ~= nil then "" else draft.buf.text
	draft.resend = { prompt = prompt, turn = turn, before = {
		buf = snapshot(draft.buf), rewound = draft.rewound, rewound_off = draft.rewound_off, from_rewind = draft.from_rewind,
		predicted = draft.predicted, dropped = draft.dropped,
		state = if blank(own) then "draft" else draft.state, detail = if blank(own) then nil else draft.detail,
		id = draft.id, sent_text = draft.sent_text, beside = draft.beside, doubt = draft.doubt,
	} }
	if draft.predicted ~= nil then
		require("./reply").keep_guess(draft)
		TextEdit.set(draft.buf, "")
	end
	TextEdit.set(draft.buf, if blank(own) then prompt else prompt .. "\n" .. own)
	draft.buf.cursor = utf8.len(prompt) or #prompt
	draft.armed, draft.rewound, draft.from_rewind = nil, nil, nil
	if draft.state ~= "draft" then
		draft.state, draft.detail = "draft", nil
	end
end

-- Cancel, esc or the pen again, before the send: the field gets back what
-- it held, attachments and link included.
function Resend.cancel(draft: C.Draft)
	local resend = draft.resend
	if resend == nil or resend.going ~= nil then
		return
	end
	draft.resend = nil
	local before = resend.before
	table.clear(draft.buf)
	for k, v in snapshot(before.buf) do
		draft.buf[k] = v
	end
	draft.rewound, draft.rewound_off, draft.from_rewind = before.rewound, before.rewound_off, before.from_rewind
	draft.predicted, draft.dropped = before.predicted, before.dropped
	-- With the text goes what a send said of it. A quick reply still on its
	-- way keeps the draft's state until it ends (`Reply.on_ack`).
	if not require("./reply").in_flight(draft) then
		draft.state, draft.detail = before.state, before.detail
		draft.id, draft.sent_text, draft.beside, draft.doubt = before.id, before.sent_text, before.beside, before.doubt
	elseif require("./reply").own_warning(before, draft.buf.text) then
		draft.doubt = { text = draft.buf.text, state = before.state, detail = before.detail }
	else
		draft.doubt = before.doubt
	end
end

-- The resend the open card draws: its message is the turn the card shows.
function Resend.live(draft: C.Draft?, stream: C.Stream?): C.Resend?
	local resend = if draft ~= nil then draft.resend else nil
	if resend == nil or stream == nil or string.format("%.3f", stream.started or 0) ~= resend.turn then
		return nil
	end
	return resend
end

-- The message a resend sent, by pane (not saved): the first turn the card
-- shows with it, begun after the send, reads "edited"; a later turn with the
-- same words does not.
local edited: { [number]: { text: string, at: number, turn: number? } } = {}

function Resend.sent(pane: number, text: string, now: number)
	edited[pane] = { text = text, at = now }
end

-- Whether the turn's message (`stream.prompt`) is the one a resend sent.
function Resend.edited(pane: number, stream: C.Stream): boolean
	local one = edited[pane]
	local prompt = stream.prompt
	local started = stream.started or 0
	if one == nil or type(prompt) ~= "string" then
		return false
	end
	if one.turn == nil and started >= one.at - 5 and Rewound.matches(one.text, prompt) then
		one.turn = started
	end
	return one.turn == started
end

return Resend
