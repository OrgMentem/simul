--!strict
-- Project marks share one icon catalog between settings and every tile.
local M = {}

M.icons = {
	{ "folder", "Folder" }, { "terminal", "Terminal" }, { "globe", "Globe" }, { "smartphone", "Phone" },
	{ "server", "Server" }, { "database", "Database" }, { "cube", "Package" }, { "book", "Book" },
	{ "pen", "Pen" }, { "wrench", "Wrench" }, { "flask", "Flask" }, { "star", "Star" },
	-- 0.237.0: twelve more, none a glyph Simul uses for anything else (C13).
	{ "bug", "Bug" }, { "rocket", "Rocket" }, { "brain", "Brain" }, { "lightbulb", "Idea" },
	{ "chart", "Chart" }, { "shield", "Shield" }, { "puzzle", "Puzzle" }, { "cpu", "Chip" },
	{ "laptop", "Laptop" }, { "camera", "Camera" }, { "mic", "Microphone" }, { "cart", "Cart" },
}

-- The tile colours a page can pick (`is-c1`..`is-c12`, base.css); a name's
-- own colour (Model.color) keeps to the first eight.
M.COLOURS = 12

local known: { [string]: boolean } = {}
for _, entry in M.icons do known[entry[1]] = true end

function M.valid_icon(value: any): boolean
	return type(value) == "string" and known[value] == true
end

-- A remembered path (or a blob supplied without settings) predates explicit kinds.
function M.kind(settings: any, name: string, blob: string?): string
	local kind = settings and settings.mark_kinds and settings.mark_kinds[name]
	if kind == "initial" or kind == "icon" or kind == "file" then return kind end
	local path = settings and settings.logos and settings.logos[name]
	return if (type(path) == "string" and path ~= "") or blob ~= nil then "file" else "initial"
end

function M.glyph(U: any, id: string?): any
	if id == "flask" then
		return U.el("span", { class = "ar-mark-glyph ar-mark-flask" }, { U.el("span", { class = "ar-mark-stroke" }) })
	elseif id == "book" then
		return U.el("span", { class = "ar-mark-glyph ar-mark-book" })
	end
	return U.icon(if M.valid_icon(id) then id else "folder")
end

return M
