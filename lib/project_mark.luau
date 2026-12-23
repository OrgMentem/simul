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
-- The palette's order: hue by hue (blue, sky, teal, sea, green, olive,
-- magenta, violet, indigo), then slate, grey and stone.
M.COLOUR_ORDER = { 1, 2, 6, 5, 4, 9, 8, 3, 7, 10, 11, 12 }
M.COLOUR_NAMES = { "Blue", "Sky", "Violet", "Green", "Sea", "Teal", "Indigo", "Magenta", "Olive", "Slate", "Grey", "Stone" }

local known: { [string]: boolean } = {}
for _, entry in M.icons do known[entry[1]] = true end

function M.valid_icon(value: any): boolean
	return type(value) == "string" and known[value] == true
end

function M.valid_kind(kind: any): boolean
	return kind == "auto" or kind == "sphere" or kind == "initial" or kind == "icon" or kind == "file"
end

-- With no choice of its own a project has the kind "auto": the logo in its
-- folder (lib/auto_logos.luau), else the logo of its sphere, else the
-- initial. "sphere" is the choice of the sphere's logo over its own. A
-- remembered path predates explicit kinds.
function M.kind(settings: any, name: string): string
	local kind = settings and settings.mark_kinds and settings.mark_kinds[name]
	if M.valid_kind(kind) then return kind end
	local path = settings and settings.logos and settings.logos[name]
	return if type(path) == "string" and path ~= "" then "file" else "auto"
end

-- The projects' own logo files that loaded, by project name, each path once;
-- `apart`: a project that never stands for another's path.
function M.files(ctx: any, apart: string?): { { project: string, path: string, blob: string } }
	local blobs, paths = ctx.logos, ctx.settings.logos
	local names: { string } = {}
	for project in if blobs and paths then blobs else {} do
		if paths[project] and M.kind(ctx.settings, project) == "file" then table.insert(names, project) end
	end
	table.sort(names)
	local seen, out = {}, {}
	for _, project in names do
		local path = paths[project]
		if project == apart or not seen[path] then
			if project ~= apart then seen[path] = true end
			table.insert(out, { project = project, path = path, blob = blobs[project] })
		end
	end
	return out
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
