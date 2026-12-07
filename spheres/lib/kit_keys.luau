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
	{ scope = "kit", keys = { "/" }, label = "Find items", act = "kit-find" },
	{ scope = "kit", keys = { "esc" }, label = "Close the sheet or clear the filter" },
	{ scope = "kit", keys = { "space" }, label = "Pick item" },
	{ scope = "kit", keys = { "m" }, label = "Move to another bundle" },
	{ scope = "kit", keys = { "x" }, label = "Move to the Shelf" },
	{ scope = "kit", keys = { "u" }, label = "Undo last change" },
} :: { {scope: string, keys: {string}, label: string, act: string?} }
local function hint(keys: { string }, label: string, act: string?): any
	local children = { U.keycap({ keys = keys }), U.text("", label, "label") }
	return if act then U.el("button", { key = label, class = "kit-hint", title = label, actions = { click = act } }, children)
		else U.div("kit-hint", children, label)
end

function Keys.hints(): { any }
	local rows = Keys.rows
	return {
		hint({ rows[1].keys[1], rows[2].keys[1] }, "Items"),
		hint({ rows[3].keys[1], rows[4].keys[1] }, "Spheres"),
		hint(rows[9].keys, "Pick"),
		hint(rows[10].keys, "Move"),
	}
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
