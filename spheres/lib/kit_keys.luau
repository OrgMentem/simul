--!strict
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
}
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
