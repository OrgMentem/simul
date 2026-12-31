--!strict
-- What the reply field says about a send, without a line above it: a row that
-- came and went between the quick row and the field moved the card's content
-- each time. The field's arrow carries a send of its text, one mark in the
-- field carries everything else, and the mark's words show in a note that
-- floats over the card's text, above the context line, and takes no room
-- (lib/v_card.luau `reply_area`, `answer_area`).

local C = require("./contracts")
local Reply = require("./reply")
local U = require("./ui")
local require = require("./once")(function(path: string): any return (require(path)) end)

local Mark = {}

export type Mark = {
	kind: string,
	id: string, -- kind, then what tells this event from the next of its kind
	tone: string, -- "bad" | "warn" | "wait" | "info"
	face: any, -- the node in the button
	words: string,
	act: string,
	open: boolean, -- the note shows
	drop: { label: string, act: string }?,
}

-- What the field shows that the mark has to know: whether it holds text,
-- whether the quick row's chips are on screen, a held cold send's step
-- (lib/v_cold.luau `V.step`) and what a card rewind says (lib/rewind_card.luau
-- `RC.mark`).
export type Field = {
	filled: boolean,
	chips: boolean,
	step: { glyph: string, label: string, id: string }?,
	-- The step holds another message than the field's: it has the mark.
	beside_step: boolean?,
	rewind: { words: string, bad: boolean, at: number? }?,
}

local QUEUE_TITLE: { [string]: string } = {
	steer = "Queued: omp takes it at its next step",
	follow_up = "Queued: omp takes it when this turn ends",
}
Mark.QUEUE_TITLE = QUEUE_TITLE

local FAILED: { [string]: boolean } = { not_sent = true, not_delivered = true, refused = true, failed = true }

-- The kinds whose tap opens and closes the note; a tap on the others ends them.
local FLIPS: { [string]: boolean } = { wake = true, cold = true, send = true, rewinding = true, after = true, sent = true }

-- Whether the send in flight is a slash command: omp runs it beside the
-- turn, never from its queue (lib/commands.luau). A lone `c` sent to go after
-- the turn waits in omp's queue like any follow-up.
function Mark.commanding(draft: C.Draft): boolean
	return draft.sent_text ~= nil and C.is_command(draft.sent_text) and not (draft.mode == "follow_up" and C.continues(draft.sent_text))
end

-- A send the field's arrow or a chip shows by itself (user, 2026-11-04: "I'd
-- rather see a quick sending animation or something other than 'sent' text"):
-- the arrow breathes while the send is on its way (a `clock` while omp holds
-- it, a `stop` while the turn stops first) and flies off once the agent has it
-- (cards.css `is-flying`, `is-sent`). A slash command omp works on has left
-- the field (Reply.on_ack `release`), and a sent command says what the card
-- shows nowhere else (lib/commands.luau `Outcome`).
function Mark.quiet(draft: C.Draft): boolean
	if draft.stopping or draft.after_turn then
		return false
	end
	local state = draft.state
	if state == "sent" then
		return draft.detail == nil
	end
	if state == "sending" then
		return true
	end
	if state == "confirming" and Mark.commanding(draft) then
		return false
	end
	return (state == "queued" or state == "confirming") and (draft.mode == nil or draft.mode == "interrupt")
end

-- The glyph a send on its way breathes as, nil when it is not on its way.
function Mark.glyph(draft: C.Draft): string?
	if draft.stopping then
		return "stop"
	elseif draft.after_turn then
		-- A command omp refuses while it works waits for the turn to end
		-- (lib/commands.luau `check`).
		return "clock"
	elseif draft.state == "queued" or (draft.state == "confirming" and (draft.mode == "steer" or draft.mode == "follow_up") and not Mark.commanding(draft)) then
		-- omp holds it (a steer or follow-up waits for its turn).
		return "clock"
	elseif draft.state == "sending" or draft.state == "confirming" then
		return "send"
	end
	return nil
end

-- What the glyph of a send on its way says (its title and accessible name).
function Mark.label(draft: C.Draft): string
	if draft.stopping then
		return "Stopping its turn, then sending"
	elseif draft.after_switch then
		return "It goes to the model you picked, once omp is on it"
	elseif draft.after_turn then
		return if C.is_command(draft.buf.text) then "omp refuses this while it works: it goes when this turn ends"
			else "It goes when this turn ends"
	elseif Mark.glyph(draft) == "clock" then
		return if draft.mode ~= nil and QUEUE_TITLE[draft.mode] ~= nil then QUEUE_TITLE[draft.mode] else "Queued: omp has it and has not taken it yet"
	elseif draft.state == "confirming" and Mark.commanding(draft) then
		-- omp's progress words ("Handing off in the background…")
		-- go in the title only (C11).
		return draft.detail or "Sent: waiting for what omp shows"
	elseif draft.state == "confirming" then
		return "Sent: waiting for omp to confirm"
	end
	return "Sending"
end

-- Whether the field's arrow shows this send: it carries the field's own text,
-- which a quick reply's send, another message beside it and a command omp
-- works on do not. A hold for a stop or a turn's end is of the field's text.
function Mark.arrow(draft: C.Draft, filled: boolean): boolean
	local beside = not (draft.stopping or draft.after_turn) and Reply.foreign(draft, draft.buf.text)
	return filled and not beside and draft.quick == nil and Mark.glyph(draft) ~= nil
		and not (draft.state == "confirming" and Mark.commanding(draft))
end

-- Ids -------------------------------------------------------------------------------

-- A new event has a new id, so a note you opened does not open for the next,
-- and a tap on a button drawn for an earlier one does nothing.
local function id_of(kind: string, stamp: string): string
	return kind .. ":" .. (string.gsub(stamp, "[^%w%.%-:_]", "-"))
end

-- The draft's send, or its last one.
local function send_of(draft: C.Draft): string
	return (draft.id or "0") .. "." .. tostring(draft.outcome_at or 0)
end

local function armed_id(draft: C.Draft): string
	return id_of("armed", tostring(draft.armed))
end

local function state_id(draft: C.Draft): string
	return id_of("state", send_of(draft) .. "." .. tostring(draft.failed_at or 0))
end

local function unsure_id(draft: C.Draft): string
	return id_of("unsure", send_of(draft))
end

local function role_id(refused: { at: number }): string
	return id_of("role", tostring(refused.at))
end

-- The mark ----------------------------------------------------------------------------

local function make(ui: C.Ui, pane: number, kind: string, id: string, tone: string, face: any, words: string, started: boolean?): Mark
	-- A failure and a warning say their words until a tap ends them; the rest
	-- start closed (but `started`) until a tap flips them.
	local open = tone == "bad" or tone == "warn"
	if not open then
		local flip = ui.mark_flip
		open = (started == true) ~= (flip ~= nil and flip[tostring(pane)] == id)
	end
	return { kind = kind, id = id, tone = tone, face = face, words = words, act = "mark=" .. pane .. ":" .. id, open = open }
end

local function failed_face(now: number, at: number?): any
	return U.fail_glyph(U.fresh(now, at), at)
end

-- The one mark the field shows, by priority: what your last press armed, a
-- wake, what failed or may have, what is under way, then what a command left
-- to say. Nil when the arrow and the chips say it all.
function Mark.of(ctx: C.ViewCtx, agent: C.Agent, draft: C.Draft, o: Field): Mark?
	local ui, pane, now = ctx.ui, agent.pane, ctx.now
	local armed = draft.armed
	if armed ~= nil then
		return make(ui, pane, "armed", armed_id(draft), "warn", U.icon("warn"), armed.said)
	end
	-- A send, a resend or a role switch to a pane Tern hibernated first waits
	-- for omp to start (lib/actions.luau `needs_wake`), longer than a glyph
	-- explains. It waits now, so it goes before an older failure.
	local step = o.step
	local resend = draft.resend
	if (agent.sleep == "asleep" and (Reply.in_flight(draft) or (resend ~= nil and resend.going ~= nil) or step ~= nil))
		or require("./role_switch").waking(pane) then
		local stamp = send_of(draft) .. "." .. (if resend ~= nil then resend.record or "" else "")
		-- Open beside your own text or omp's guess, where no placeholder can
		-- say it.
		return make(ui, pane, "wake", id_of("wake", stamp), "wait", U.busy_spinner(), "Waking the agent", o.filled or Reply.ghost(draft) ~= nil)
	end
	local state = draft.state
	-- The next send of the text already waits: the arrow says so, and × is its
	-- way out.
	local again = draft.stopping or draft.after_turn
	if FAILED[state] and not again then
		return make(ui, pane, "state", state_id(draft), "bad", failed_face(now, draft.failed_at), U.sentence(draft.detail or "Not sent"))
	end
	if state == "unconfirmed" and not draft.unsure_seen and not again then
		return make(ui, pane, "unsure", unsure_id(draft), "warn", U.icon("warn"), U.sentence(draft.detail or "Delivery not confirmed"))
	end
	local rewind = o.rewind
	if rewind ~= nil and rewind.bad then
		local mark = make(ui, pane, "rewind", id_of("rewind", tostring(rewind.at or 0)), "bad", failed_face(now, rewind.at), U.sentence(rewind.words))
		mark.act = "rwp-undo-drop=" .. pane
		return mark
	end
	local refused = ui.role_refused
	if refused ~= nil and refused.pane == pane then
		return make(ui, pane, "role", role_id(refused), "bad", failed_face(now, refused.at), U.sentence(refused.text))
	end
	-- Before what runs now: its note holds the one way to drop it.
	local after = require("./after_dialog").of(ui, pane)
	if after ~= nil then
		local label = after.label .. (if agent.state == "working" then " after the turn" else " when it can send")
		local mark = make(ui, pane, "after", id_of("after", tostring(after.at) .. "." .. after.act), "wait", U.wait_glyph("clock", label), label)
		mark.drop = { label = "Do not run it", act = "after-dialog-drop=" .. pane }
		return mark
	end
	if step ~= nil then
		-- With its own text in the field the arrow shows the step.
		if not o.filled or o.beside_step then
			return make(ui, pane, "cold", id_of("cold", step.id), "wait", U.wait_glyph(step.glyph, step.label), step.label)
		end
	else
		local glyph = Mark.glyph(draft)
		if glyph ~= nil and not Mark.arrow(draft, o.filled) and not (o.chips and draft.quick ~= nil and Mark.quiet(draft)) then
			local label = Mark.label(draft)
			-- A command's text has left the field, whose own arrow stays: a second
			-- arrow would read as another send button.
			local face = if glyph == "send" and Mark.commanding(draft) then U.busy_spinner() else U.wait_glyph(glyph, label)
			return make(ui, pane, "send", id_of("send", send_of(draft)), "wait", face, label)
		end
	end
	if rewind ~= nil then
		local RC = require("./rewind_card")
		local going, undo = RC.goings[pane], RC.undos[pane]
		local stamp = if going ~= nil then going.id elseif undo ~= nil then undo.going or "" else ""
		return make(ui, pane, "rewinding", id_of("rewinding", stamp), "wait", U.busy_spinner(), rewind.words)
	end
	local detail = draft.detail
	if state == "sent" and detail ~= nil and detail ~= "" then
		return make(ui, pane, "sent", id_of("sent", send_of(draft)), "info", U.icon("info"), detail)
	end
	return nil
end

-- Whether the field's first slot changed under the finger a moment ago (a
-- mark ended, × emptied the field): the second tap of a quick double tap
-- does nothing to what sits there now.
function Mark.settling(draft: C.Draft?, now_ms: number): boolean
	return draft ~= nil and draft.mark_tap ~= nil and now_ms - draft.mark_tap < Reply.GUESS_TAP_MS
end

-- A tap on the mark or its note (roster act `mark`). A warning is taken back,
-- a failure ends and the text stays; the others open or close their note.
function Mark.tap(ui: C.Ui, pane: number, id: string, now_ms: number)
	local key = tostring(pane)
	local kind = string.match(id, "^(%a+):")
	if kind == nil then return end
	local draft = ui.drafts[key]
	if FLIPS[kind] then
		local flip = ui.mark_flip or {}
		ui.mark_flip = flip
		flip[key] = if flip[key] == id then nil else id
		if draft ~= nil then draft.mark_tap = now_ms end
		return
	end
	-- The second tap of a double tap never ends the mark that took the place.
	if Mark.settling(draft, now_ms) then return end
	if kind == "role" then
		local refused = ui.role_refused
		if refused == nil or refused.pane ~= pane or role_id(refused) ~= id then return end
		ui.role_refused = nil
	elseif draft == nil then
		return
	elseif kind == "armed" and draft.armed ~= nil and armed_id(draft) == id then
		draft.armed = nil
	elseif kind == "state" and FAILED[draft.state] and state_id(draft) == id then
		draft.state, draft.detail = "draft", nil
	elseif kind == "unsure" and draft.state == "unconfirmed" and unsure_id(draft) == id then
		-- The state stays, so the next send still asks.
		draft.unsure_seen = true
	else
		return
	end
	-- ×, ⇥ or Undo comes under the finger (Mark.settling).
	if draft ~= nil then draft.mark_tap = now_ms end
end

-- Nodes -------------------------------------------------------------------------------

local function overlay(): any
	return U.tap_field("ar-tap", "tap")
end

-- A button inside the field. `typing`: its transparent field keeps the
-- keyboard up (and opens a field not in use, so a mark's takes it only while
-- the field is in use). Only a click acts: a hold or a drag can focus the
-- overlay too.
function Mark.inset(key: string, class: string, act: string, label: string, face: { any }, typing: boolean): any
	if typing then table.insert(face, overlay()) end
	return U.el("button", {
		key = key,
		class = "ar-ibtn ar-press " .. class,
		actions = { click = act },
		title = label,
		attrs = { ["aria-label"] = label },
	}, face)
end

-- The mark's words, while open, led by its glyph: a button that does what the
-- mark does, or the words beside the button that drops what waits. It covers
-- text only, never the quick replies: a gated one is tapped twice.
function Mark.note(mark: Mark, typing: boolean): any?
	if not mark.open then return nil end
	local class = "ar-reply-note-b is-" .. mark.tone
	local words = U.text("ar-reply-note-t", mark.words, "t")
	local lead = if mark.tone == "bad" then U.icon("x-circle") elseif mark.tone == "warn" then U.icon("warn") else nil
	local drop = mark.drop
	local body: any
	if drop == nil then
		local kids: { any } = if lead ~= nil then { lead, words } else { words }
		if typing then table.insert(kids, overlay()) end
		body = U.el("button", { key = "b", class = class .. " ar-press", actions = { click = mark.act } }, kids)
	else
		local button = U.button("drop", drop.label, drop.act, { class = "ar-press" })
		if typing then table.insert(button.c, overlay()) end
		body = U.el("div", { key = "b", class = class }, { words, button })
	end
	return U.el("div", { key = "note", class = "ar-reply-note", attrs = { role = "note" } }, { body })
end

return Mark
