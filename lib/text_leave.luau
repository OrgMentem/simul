--!strict
-- A tap on the open card's text leaves its reply field (user, 2026-12-05:
-- "keyboard persists on scroll, and yet the card content can be tapped to
-- drop the keyboard"). The field behind the text (lib/view_ui.luau
-- `keep_scroll`) still takes every touch, so a drag there scrolls with the
-- phone's keyboard up and sends nothing; a hold sends only its focus, which
-- gives the typing back to the field. A tap also clicks the field's holder
-- (lib/v_card.luau `text_box`): the act `text-leave=<pane>` leaves the field
-- and asks Tern for no focus at all (NO_FOCUS), which puts the phone's
-- keyboard away (`tern docs elements/input`, "Ending typing on a touch
-- screen").
--
-- A Mac's keys still reach Simul after a click on the text. So until the next
-- act or key (the wait, `left`), what you type goes back into the field
-- (`key` "back"), as when a click on the text kept it: no letter lands on a
-- shortcut right after the click. `esc` only ends the wait, as it would have
-- left the field, so it does not also close the card.
local C = require("./contracts")
local Model = require("./model")
local require = require("./once")(function(path: string): any return (require(path)) end)

local TextLeave = {}

-- The frame's focus for "no field": roster.luau's frame flush sends JSON
-- null for it.
TextLeave.NO_FOCUS = "\0none"

-- The reply field a tap on the text left, by roster: its pane.
local left: { [any]: number } = setmetatable({}, { __mode = "k" }) :: any

function TextLeave.left(roster: any, pane: number?)
	left[roster] = pane
end

-- The end of the wait: every act ends it (roster.luau `perform`).
function TextLeave.stop(roster: any)
	left[roster] = nil
end

-- " is-ready" on the root while nothing takes text and the open card could:
-- the phone then takes the typing layout with its keyboard, up and down,
-- without waiting for the Mac (cards.css, "A phone width while a reply is
-- typed"). A tap on find's pill or the plus also counts until the Mac answers;
-- both take the row's place above the keyboard anyway.
function TextLeave.root_class(ui: any, list: C.List?): string
	if ui.editing ~= nil or ui.search_open or ui.sheet ~= nil or require("./pop").open_kind(ui) ~= nil then
		return ""
	end
	local agent = Model.by_pane(if list ~= nil then list.agents else nil, C.open_pane(ui))
	return if agent ~= nil and Model.takes_text(ui, agent) then " is-ready" else ""
end

-- A field that lost the keys on a phone keeps the typing layout for a moment
-- (" is-replying"): the Mac's answer that ends the typing reaches the phone a
-- few frames before iOS gives back the keyboard's room, and the layout at rest
-- in the short window threw the field 113px up, then down to its place (user's
-- recording, 2026-12-23). The CSS holds that layout in a short window alone,
-- so it ends in the pass that makes the window tall. Where the keyboard stays
-- up, it ends after CLOSE_MS. Not by the window's height alone: a small
-- iPhone with Display Zoom is that short at rest and would never show the row.
TextLeave.CLOSE_MS = 300

-- By roster: the pane whose field had the keys at the last render, and the
-- one whose typing layout still holds, until `till` (tern.now() ms).
local typed_in: { [any]: number } = setmetatable({}, { __mode = "k" }) :: any
local closing: { [any]: { pane: number, till: number } } = setmetatable({}, { __mode = "k" }) :: any

-- The root's class for it, once a render. `shown`: the roster itself is on
-- screen (no page, form or Kit). The second result: the hold began now, so
-- the caller renders again after CLOSE_MS.
function TextLeave.closing_class(roster: any, shown: boolean, now: number): (string, boolean)
	local ui = roster.ui
	local was = typed_in[roster]
	typed_in[roster] = ui.editing
	if not shown or ui.editing ~= nil or ui.search_open or ui.sheet ~= nil then
		closing[roster] = nil
		return "", false
	end
	local began = was ~= nil and ui.return_touch == true
	if began then
		closing[roster] = { pane = was, till = now + TextLeave.CLOSE_MS }
	end
	local hold = closing[roster]
	if hold == nil or now >= hold.till or C.open_pane(ui) ~= hold.pane then
		closing[roster] = nil
		return "", false
	end
	return " is-replying", began
end

-- Whether the open card's own reply field surely shows while you type: an
-- upright phone pins the card over its lane in the agents view (cards.css,
-- `position: sticky`), the field at its foot. Tern's reveal of the field
-- ignores the pin and scrolls the lane under the card, which then jumps as
-- the keyboard goes down (user, 2026-12-23). A long queue, images or the send
-- modes can push the field out of the card, so there the reveal stays.
-- `typed`: a key came in. A phone that shows its keyboard is short then; a
-- narrow Mac pane, whose lane a wheel may have moved, is not.
function TextLeave.field_shows(ui: any, pane: number, draft: any?, typed: boolean?): boolean
	if ui.view ~= "agents" or (ui.settings_cols or 999) >= 65 or (typed and (ui.settings_rows or 999) > 36)
		or ui.choosing == pane or not require("./return_key").key_touch(ui) then
		return false
	end
	local flights = if draft ~= nil then draft.flights else nil
	local images = if draft ~= nil and draft.buf ~= nil then draft.buf.images else nil
	return (flights == nil or #flights <= 2) and (images == nil or next(images) == nil)
end

-- A reply or dialog field can also close with no act of yours: the agent
-- asks or exits, or another card opens. What you were still typing must then
-- not become a card's shortcut, an answer or a sheet's ⏎. While you keep
-- typing, those keys go nowhere (the draft stays as it is). It ends at a
-- pause, `esc` or a tap.
TextLeave.PAUSE_MS = 1000

-- By roster: the last key typed into a reply or dialog field (tern.now() ms).
local typed: { [any]: { pane: number, at: number } } = setmetatable({}, { __mode = "k" }) :: any

function TextLeave.typed(roster: any, pane: number, now: number)
	typed[roster] = { pane = pane, at = now }
end

-- An act of yours: a tap, or a key that leaves the field.
function TextLeave.release(roster: any)
	typed[roster] = nil
end

-- The pane whose field closed while you typed in it, or nil.
function TextLeave.cut_off(roster: any, now: number): number?
	local last = typed[roster]
	if last == nil or now - last.at >= TextLeave.PAUSE_MS or roster.ui.editing ~= nil or roster.ui.search_open then
		return nil
	end
	return last.pane
end

-- Whether `key` goes nowhere for that reason.
function TextLeave.held(roster: any, key: any, now: number): boolean
	local pane = TextLeave.cut_off(roster, now)
	if pane == nil or type(key) ~= "table" then
		return false
	end
	local name = key.name
	if name == "escape" and not key.ctrl and not key.meta and not key.alt and not key.shift then
		TextLeave.release(roster)
		return true
	end
	-- ⌃1–⌃8 answer a question or send a quick reply from the card.
	if not (TextLeave.typing(key) or name == "enter" or name == "tab"
		or (key.ctrl and type(name) == "string" and string.match(name, "^%d$") ~= nil)) then
		return false
	end
	TextLeave.typed(roster, pane, now)
	return true
end

-- Whether `key` edits text.
function TextLeave.typing(key: any): boolean
	if type(key) ~= "table" or key.ctrl or key.meta or key.alt then
		return false
	end
	local name = key.name
	if name == "backspace" or name == "delete" or name == "enter" or name == "paste" then
		return true
	end
	return type(key.text) == "string" and key.text ~= ""
end

-- What a key does during the wait, which it ends. While no field, find or
-- sheet has the keys and the card still shows open with a field: "back"
-- with the agent whose field a typing key goes back into, "esc" for a plain
-- `esc` (the field is left already). Else nil: the key acts as usual.
function TextLeave.key(roster: any, key: any): (string?, C.Agent?)
	local pane = left[roster]
	TextLeave.stop(roster)
	local ui = roster.ui
	if pane == nil or type(key) ~= "table" or ui.editing ~= nil or ui.search_open or ui.sheet ~= nil
		or ui.page ~= nil or C.open_pane(ui) ~= pane then
		return nil, nil
	end
	if key.name == "escape" and not key.ctrl and not key.meta and not key.alt and not key.shift then
		return "esc", nil
	end
	if not TextLeave.typing(key) then
		return nil, nil
	end
	local agents: { C.Agent }? = if roster.list ~= nil then roster.list.agents else nil
	local agent = Model.by_pane(agents, pane)
	if agent == nil or not Model.takes_text(ui, agent) then
		return nil, nil
	end
	return "back", agent
end

return TextLeave
