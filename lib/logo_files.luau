--!strict
-- The images a sphere's sheet offers for its logo: PNG files in the sphere's
-- projects whose names say logo, icon or mark (lib/spheres_mode.luau).
local Files = {}

Files.TIMEOUT_MS = 5000
Files.MAX = 24 -- paths handed to the sheet, which draws those that load
local SCAN = 4000 -- found paths looked at
local PER_PROJECT = 3
local FOLDERS = 4 -- how deep in a project
local DEPTH = tostring(FOLDERS + 2) -- the project's folder in the projects folder, and the file
local NAMES = { "*logo*.png", "*icon*.png", "mark.png", "*-mark.png" }
local SKIP = { ".?*", "node_modules", "vendor", "target", "dist", "*-dist", "build", "DerivedData", "venv", "__pycache__" }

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
	-- At most Png.BYTES, and more than a Git LFS pointer (about 130 bytes), so
	-- a pointer never hides the smaller sizes beside it. Both in bytes: macOS's
	-- find matches nothing when one search mixes size units.
	for _, word in { "-prune", "-o", "-type", "f", "-size", "-262145c", "-size", "+200c" } do table.insert(argv, word) end
	names_of(argv, "-iname", NAMES)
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

type Found = { path: string, project: string, score: number, size: number, place: number }

-- The search's paths, best first: each project's best image before any
-- project's second. `projects_folder` holds one project per folder; a path
-- closer to a folder of `others` (other spheres' projects folders) is theirs.
function Files.rank(stdout: string, roots: { string }, projects_folder: string?, others: { string }): { string }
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
		-- One picture in several sizes (icon16, icon48, icon128): the largest
		-- one; a favicon under 48 px is too coarse for a tile.
		local size = tonumber(string.match(name, "(%d+)%.png$")) or 0
		if size >= 16 and size < 48 then continue end
		local _, depth = string.gsub(string.sub(path, #project + 2), "/", "")
		if depth > FOLDERS then continue end
		local kind = if name == "logo.png" then 0 elseif string.find(name, "logo", 1, true) then 1
			elseif string.find(name, "favicon", 1, true) then 3 else 2
		local key = folder .. "/" .. (if size >= 16 then string.gsub(name, "%d*x?%d+%.png$", "") else name)
		local old = best[key]
		if old == nil or size > old.size then
			best[key] = { path = path, project = project, score = depth * 2 + kind, size = size, place = 0 }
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
		if n <= PER_PROJECT then table.insert(kept, found) end
	end
	table.sort(kept, function(a, b)
		if a.place ~= b.place then return a.place < b.place end
		if a.score ~= b.score then return a.score < b.score end
		return a.path < b.path
	end)
	local out: { string } = {}
	for i = 1, math.min(#kept, Files.MAX) do out[i] = kept[i].path end
	return out
end

return Files
