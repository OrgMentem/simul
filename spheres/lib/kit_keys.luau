--!strict
local U = require("./view_ui")
local Keys = {}
Keys.rows = {
	{ scope = "kit", keys = { "j", "↓" }, label = "Next item", act = "kit-cursor-down" },
	{ scope = "kit", keys = { "k", "↑" }, label = "Previous item", act = "kit-cursor-up" },
	{ scope = "kit", keys = { "h", "←" }, label = "Previous sphere", act = "kit-column-step=-1" },
	{ scope = "kit", keys = { "l", "→" }, label = "Next sphere", act = "kit-column-step=1" },
	{ scope = "kit", keys = { "g" }, label = "Group by bundle or kind", act = "kit-group" },
	{ scope = "kit", keys = { "⏎" }, label = "Open item details", act = "kit-cursor-open" },
	{ scope = "kit", keys = { "x" }, label = "Deny or allow in the sphere", act = "kit-x" },
	{ scope = "kit", keys = { "o" }, label = "Choices for that sphere", act = "kit-o" },
	{ scope = "kit", keys = { "r" }, label = "Reviews: faults, new skills, all items", act = "kit-review-next" },
	{ scope = "kit", keys = { "/" }, label = "Find items (⏎ goes to the first match)", act = "kit-find" },
	{ scope = "kit", keys = { "a" }, label = "Add source or import skills", act = "kit-add" },
	{ scope = "kit", keys = { "v" }, label = "Kit display: group, Shelf, Recent changes (on a Spheres page also the folder setup)", act = "kit-display" },
	{ scope = "kit", keys = { "⇥" }, label = "Next control (⇧⇥ the one before)" },
	{ scope = "kit", keys = { "⏎", "space" }, label = "Press the ringed control" },
	{ scope = "kit", keys = { "esc" }, label = "Leave the ring, close, or clear a filter" },
	{ scope = "kit", keys = { "space" }, label = "Pick item" },
	{ scope = "kit", keys = { "m" }, label = "Move to another bundle" },
	{ scope = "kit", keys = { "↑", "↓", "⏎" }, label = "Choose in a sheet of choices" },
	{ scope = "kit", keys = { "1–9" }, label = "Take that row in a sheet of choices" },
	{ scope = "kit", keys = { "⏎" }, label = "Press the sheet's main button" },
	{ scope = "kit", keys = { "⌘", "⏎" }, label = "Press the sheet's danger button" },
	{ scope = "kit", keys = { "⌫" }, label = "Delete item or picks" },
	{ scope = "kit", keys = { "u" }, label = "Undo last change" },
} :: { {scope: string, keys: {string}, label: string, act: string?} }
local function hint(keys: { string }, label: string): any
	return U.div("ar-hint", { U.keycap({ keys = keys }), U.text("ar-hint-t", label, "label") }, label)
end

-- The foot's hints for where the keys go: the table, the open item, a sheet (of choices or not) or a field of
-- more than one line. Few and short; `?` lists all. A Kit that another host manages (`writable` false) keeps
-- the keys that change nothing. `empty`: there is no sphere yet. `selecting`: x is off beside a selection (kit_write `selection_first`).
function Keys.hints(focus: string?, writable: boolean?, selecting: boolean?, empty: boolean?): { any }
	if focus == "choices" then
		return { hint({ "1–9" }, "Take"), hint({ "↑", "↓" }, "Choose"), hint({ "esc" }, "Close") }
	elseif focus == "sheet" then
		return { hint({ "⇥" }, "Next"), hint({ "esc" }, "Close") }
	elseif focus == "choose" then
		return { hint({ "⇥" }, "Next") }
	elseif focus == "list" then
		return { hint({ "⌘", "⏎" }, "Save"), hint({ "⇥" }, "Next"), hint({ "esc" }, "Leave") }
	elseif focus == "lines" then
		return { hint({ "⏎" }, "Save"), hint({ "⇧", "⏎" }, "Line"), hint({ "⇥" }, "Next") }
	end
	local items = hint({ "j", "k" }, "Items")
	local change = if writable ~= false and not selecting and not empty then hint({ "x" }, "Deny/allow") else nil
	local out = if focus == "item" then { items, hint({ "⇥" }, "Controls"), hint({ "esc" }, "Close") }
		elseif empty then { items } else { items, hint({ "h", "l" }, "Spheres") }
	if focus == "item" then
		if change then table.insert(out, 3, change) end
	elseif writable ~= false then
		if change then table.insert(out, change) end
		table.insert(out, hint({ "space" }, "Pick"))
		table.insert(out, hint({ "m" }, "Move"))
	end
	return out
end

local aliases = { enter = "⏎", left = "←", right = "→", up = "↑", down = "↓" }
function Keys.command(key: any): { act: string, value: string? }?
	if type(key) ~= "table" or key.ctrl or key.alt or key.meta or key.shift then return nil end
	local name = (aliases :: { [string]: string })[key.name] or key.text or key.name
	for _, row in Keys.rows do
		if row.act and table.find(row.keys, name) then
			local act, value = row.act:match("^([^=]+)=(.*)$")
			return { act = act or row.act, value = value }
		end
	end
	return nil
end
return Keys
