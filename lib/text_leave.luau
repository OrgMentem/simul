--!strict
-- A tap on the open card's text leaves its reply field (user, 2026-12-05:
-- "keyboard persists on scroll, and yet the card content can be tapped to
-- drop the keyboard"). The field behind the text (lib/ui.luau `keep_scroll`)
-- still takes every touch, so a drag there scrolls with the phone's keyboard
-- up and sends nothing; a hold sends only its focus, which gives the typing
-- back to the field. A tap also clicks the field's holder
-- (lib/v_card.luau `text_box`): the act `text-leave=<pane>` leaves the field
-- and asks Tern for no focus at all (NO_FOCUS), not the root, in case the
-- iPhone puts its keyboard away for that.
--
-- In Tern 0.9.43's phone shell the keyboard stays up after any focus op
-- (the root, none, or the focused field taken away): only a touch that lands
-- on no field puts it away. So until the next act or key, Simul acts as if
-- the field were still in use (the wait, `left`):
--   - the keys the phone's keyboard still sends go back into the field
--     (`key` "back"), so no letter lands on a shortcut; `esc` only ends the
--     wait, as it would have left the field;
--   - a tap on the card's header puts the keyboard away and keeps the card
--     open, and a second tap on its text does not jump to the pane
--     (roster.luau `perform`, Route.tap "leave").
-- On a Mac the same holds for a click: letters go back into the field, as
-- they did when a click on the text kept it.
local C = require("./contracts")
local Model = require("./model")

local TextLeave = {}

-- The frame's focus for "no field": roster.luau's frame flush sends JSON
-- null for it.
TextLeave.NO_FOCUS = "\0none"

-- The reply field a tap on the text left, by roster: its pane.
local left: { [any]: number } = setmetatable({}, { __mode = "k" }) :: any

function TextLeave.left(roster: any, pane: number?)
	left[roster] = pane
end

-- The pane of the field the last act left, and the end of the wait: every
-- act takes it (roster.luau `perform`).
function TextLeave.take(roster: any): number?
	local pane = left[roster]
	left[roster] = nil
	return pane
end

-- Whether `key` edits text, as a phone's keyboard sends it.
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
	local pane = TextLeave.take(roster)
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
