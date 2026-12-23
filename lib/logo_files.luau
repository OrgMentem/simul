--!strict
-- The images to pick a logo from, for a sphere (lib/spheres_mode.luau) and a
-- project (lib/page_appearance.luau): the logos in use, then PNG,
-- JPEG and SVG files in the projects whose names say logo, icon or mark.
local Spheres = require("./spheres")

local Files = {}

Files.CHOICES = 12 -- images offered
local TIMEOUT_MS = 5000
local MAX = 24 -- found paths kept; those that load are offered
local SCAN = 4000 -- found paths looked at
local LOADS = 4 -- files read in one render, 256 KiB at most each
local FOLDERS = 4 -- how deep in a project
local DEPTH = tostring(FOLDERS + 2) -- the project's folder in the projects folder, and the file
local NAMES = { "*logo*", "*icon*", "mark", "*-mark" }
local ENDINGS = { "png", "svg", "jpg", "jpeg" }
local SKIP = { ".?*", "*.app", "node_modules", "vendor", "target", "dist", "*-dist", "build", "DerivedData", "venv", "__pycache__" }

local function names_of(argv: { string }, test: string, names: { string })
	table.insert(argv, "(")
	for i, name in names do
		if i > 1 then table.insert(argv, "-o") end
		table.insert(argv, test)
		table.insert(argv, name)
	end
	table.insert(argv, ")")
end

-- The search of `roots` (absolute folders), its paths NUL-terminated on
-- stdout. `-mindepth` keeps a root with a skipped name.
function Files.argv(roots: { string }): { string }
	local argv = { "/usr/bin/find", "-H" }
	for _, root in roots do table.insert(argv, root) end
	for _, word in { "-mindepth", "1", "-maxdepth", DEPTH } do table.insert(argv, word) end
	names_of(argv, "-name", SKIP)
	-- At most LogoImage.BYTES, and more than a Git LFS pointer (about 130 bytes), so
	-- a pointer never hides the smaller sizes beside it. Both in bytes: macOS's
	-- find matches nothing when one search mixes size units.
	for _, word in { "-prune", "-o", "-type", "f", "-size", "-262145c", "-size", "+150c" } do table.insert(argv, word) end
	local names: { string } = {}
	for _, name in NAMES do
		for _, ending in ENDINGS do table.insert(names, name .. "." .. ending) end
	end
	names_of(argv, "-iname", names)
	table.insert(argv, "-print0")
	return argv
end

local function under(path: string, folder: string): boolean
	return string.sub(path, 1, #folder + 1) == folder .. "/"
end

-- The folder of `folders` that holds `path` closest.
local function holder(path: string, folders: { string }): string?
	local best: string? = nil
	for _, folder in folders do
		if under(path, folder) and (best == nil or #folder > #best) then best = folder end
	end
	return best
end

type Found = { path: string, project: string, score: number, detail: number, place: number }

-- One picture often lies in a folder in several sizes and types (icon16.png,
-- icon128.png, icon.svg). Gives its name without them, and how much detail
-- this file has: the pixels its name says, else a guess. An SVG has most: it
-- is sharp at any size, and Tern gives one drawn for a light or a dark page
-- that ground. Nil for one under 48 px, too coarse here.
local function picture(name: string): (string?, number)
	local stem, ending = string.match(name, "^(.*)%.(%w+)$")
	local size = tonumber(string.match(stem :: string, "(%d+)$")) or 0
	if size >= 16 and size <= 1024 then -- above that a year or a serial number
		if size < 48 then return nil, 0 end
		stem = string.gsub(stem :: string, "%d*x?%d+$", "")
	else
		size = 128
	end
	return string.gsub(stem :: string, "[-_ .@]+$", ""), if ending == "svg" then math.huge elseif ending == "png" then size else size - 1
end

-- The search's paths, best first: each project's best image before any
-- project's second. `projects_folder` holds one project per folder; a path
-- closer to a folder of `others` (other spheres' projects folders) is theirs.
-- `each`: the images of one project, at most.
function Files.rank(stdout: string, roots: { string }, projects_folder: string?, others: { string }, each: number): { string }
	local best: { [string]: Found } = {}
	local seen = 0
	for path in string.gmatch(stdout, "([^%z]+)%z") do
		seen += 1
		if seen > SCAN then break end
		local root = holder(path, roots)
		if root == nil then continue end
		local other = holder(path, others)
		if other ~= nil and #other > #root then continue end
		local rest = string.sub(path, #root + 2)
		local first = string.match(rest, "^([^/]+)/")
		local project = if root == projects_folder and first ~= nil then root .. "/" .. first else root
		local folder, name = string.match(path, "^(.*)/([^/]+)$")
		if folder == nil or name == nil then continue end
		name = string.lower(name)
		local stem, detail = picture(name)
		if stem == nil then continue end
		local _, depth = string.gsub(string.sub(path, #project + 2), "/", "")
		if depth > FOLDERS then continue end
		local kind = if stem == "logo" then 0 elseif string.find(stem, "logo", 1, true) then 1
			elseif string.find(stem, "favicon", 1, true) then 3 else 2
		local key = folder .. "/" .. stem
		local old = best[key]
		if old == nil or detail > old.detail or detail == old.detail and path < old.path then
			best[key] = { path = path, project = project, score = depth * 2 + kind, detail = detail, place = 0 }
		end
	end
	local list: { Found } = {}
	for _, found in best do table.insert(list, found) end
	table.sort(list, function(a, b)
		if a.score ~= b.score then return a.score < b.score end
		return a.path < b.path
	end)
	local count: { [string]: number } = {}
	local kept: { Found } = {}
	for _, found in list do
		local n = (count[found.project] or 0) + 1
		count[found.project], found.place = n, n
		if n <= each then table.insert(kept, found) end
	end
	table.sort(kept, function(a, b)
		if a.place ~= b.place then return a.place < b.place end
		if a.score ~= b.score then return a.score < b.score end
		return a.path < b.path
	end)
	local out: { string } = {}
	for i = 1, math.min(#kept, MAX) do out[i] = kept[i].path end
	return out
end

-- One search. `finding`: it runs. `cut`: it took too long. `blobs`: the
-- images read for it (false: no whole image), so a new search reads files that
-- changed since. `later` draws again once this render is over.
export type Search = {
	finding: boolean?, cut: boolean?, found: { string }, blobs: { [string]: string | false },
	loading: boolean?, later: () -> (),
}

-- Starts a search of `roots`; `changed` runs when it ends. The home folder
-- and the folders above it are never searched: macOS asks for permission to
-- look into its folders.
function Files.search(api: any, roots: { string }, projects_folder: string?, others: { string }, each: number, changed: () -> ()): Search
	local search: Search = { found = {}, blobs = {}, later = function() end }
	search.later = function()
		if search.loading then return end
		search.loading = true
		api.timer(0, function()
			search.loading = nil
			changed()
		end)
	end
	if api == nil or api.runtime.os == "ios" or api.runtime.os == "windows" then return search end
	local home = api.getenv("HOME") or ""
	local safe: { string } = {}
	for _, root in if home ~= "" then roots else {} do
		if root ~= "/" and root ~= home and not under(home, root) then table.insert(safe, root) end
	end
	if #safe == 0 then return search end
	search.finding = true
	local started = pcall(api.process.run, Files.argv(safe), { timeout_ms = TIMEOUT_MS }, function(result: any)
		search.finding, search.cut = nil, result.status == -1
		search.found = Files.rank(result.stdout, safe, projects_folder, others, each)
		changed()
	end)
	if not started then search.finding = nil end
	return search
end

-- One spelling per file. A project's logo can have a relative path, which
-- counts from the plugin's folder and stays as it is.
function Files.key(path: string?, home: string): string?
	return Spheres.norm(path, home) or path
end

export type Used = { path: string, blob: string?, label: string }
export type Choice = { path: string, blob: string, label: string } -- `path`: its Files.key

-- The images to offer, each once: `used`, then what `search` found, then the
-- saved logo (`current`) if it is neither, so a pick never moves a tile.
-- `load` gives an image file's blob id. One render reads LOADS files; `true` as the
-- second value: more follow in the next one.
function Files.choices(search: Search?, used: { Used }, current: Used?, home: string, load: ((string) -> string?)?): ({ Choice }, boolean)
	local lit = if current then Files.key(current.path, home) else nil
	local out: { Choice } = {}
	local seen: { [string]: Choice } = {}
	local function add(path: string?, blob: any, label: string)
		if not path or not blob then return end
		local same = seen[blob]
		if same then
			-- Copies of one image share a tile: the path in use names it.
			if path == lit then same.path, same.label = path, label end
		elseif not seen[path] and #out < Files.CHOICES then
			local choice = { path = path, blob = blob, label = label }
			seen[path], seen[blob] = choice, choice
			table.insert(out, choice)
		end
	end
	for _, logo in used do add(Files.key(logo.path, home), logo.blob, logo.label) end
	local left, more = LOADS, false
	for _, path in if search and load then search.found else {} do
		if #out >= Files.CHOICES then break end
		if seen[path] then continue end
		local blob = (search :: Search).blobs[path]
		if blob == nil then
			if left == 0 then more = true; break end
			left -= 1
			blob = (load :: any)(path) or false
			;(search :: Search).blobs[path] = blob
		end
		add(path, blob, Spheres.short(path, home))
	end
	if current and current.blob and not (lit and seen[lit]) then
		if #out == Files.CHOICES and not seen[current.blob] then table.remove(out) end
		add(lit, current.blob, current.label)
	end
	if more then (search :: Search).later() end
	return out, more
end

return Files
