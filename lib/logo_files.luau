--!strict
-- The logo images in projects' folders: those to pick from, for a sphere
-- (lib/spheres_mode.luau) and a project (lib/page_appearance.luau), and the
-- one that Simul shows for a project on its own (lib/auto_logos.luau).
local LogoImage = require("./logo_image")
local Spheres = require("./spheres")

local Files = {}

Files.CHOICES = 12 -- images offered
Files.TIMEOUT_MS = 5000
local MAX = 24 -- found pictures kept; those that load are offered
local SCAN = 4000 -- found paths looked at
local LOADS = 4 -- files read in one render, 256 KiB at most each
local FOLDERS = 5 -- how deep in a project
local DEPTH = tostring(FOLDERS + 2) -- the project's folder in the projects folder, and the file
local NAMES = { "*logo*", "*icon*", "mark", "*-mark", "*_mark", "ic_launcher*" }
local ENDINGS = { "png", "svg", "jpg", "jpeg", "webp" }
local SKIP = { ".?*", "*.app", "*.icon", "node_modules", "vendor", "target", "dist", "*-dist", "build", "Pods", "DerivedData", "venv", "__pycache__" }
-- Hidden folders that hold a project's logo: GitHub's, for its README, and
-- JetBrains', whose icon.svg is the project's icon.
local KEEP = { ".github", ".idea" }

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
-- stdout: the images, and each repository's `.git`, which tells Files.rank
-- where another project starts. `own`: files with one of these names too.
-- `-mindepth` keeps a root with a skipped name.
function Files.argv(roots: { string }, own: { string }?): { string }
	local argv = { "/usr/bin/find", "-H" }
	local function add(...: string)
		for _, word in { ... } do table.insert(argv, word) end
	end
	add(table.unpack(roots))
	add("-mindepth", "1", "-maxdepth", DEPTH, "-name", ".git", "-prune", "-print0", "-o")
	names_of(argv, "-name", SKIP)
	add("!")
	names_of(argv, "-name", KEEP)
	-- At most LogoImage.BYTES, and more than a Git LFS pointer (about 130 bytes), so
	-- a pointer never hides the smaller sizes beside it. Both in bytes: macOS's
	-- find matches nothing when one search mixes size units.
	add("-prune", "-o", "-type", "f", "-size", "-" .. (LogoImage.BYTES + 1) .. "c", "-size", "+150c", "(", "-path", "*.appiconset/*.png", "-o")
	local names: { string } = {}
	for _, ending in ENDINGS do
		for _, name in NAMES do table.insert(names, name .. "." .. ending) end
		-- A name can hold what find reads as a pattern.
		for _, name in own or {} do table.insert(names, string.gsub(name, "[%*%?%[%]\\]", "\\%0") .. "." .. ending) end
	end
	names_of(argv, "-iname", names)
	add(")", "-print0")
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

local function set(text: string): { [string]: boolean }
	local out = {}
	for word in string.gmatch(text, "%S+") do out[word] = true end
	return out
end

-- The words of file and folder names (Files.judge). They decide which image
-- is surely the project's own; dev/notes/logos.md says how they were tested.
local KIND = set("logo logomark icon mark favicon appicon launcher")
-- A logo's file name can say these too: how it is drawn, ...
local PLAIN = set("app main default project primary final square round rounded small medium large big huge full hd retina color colour colored coloured transparent auto svg png px bg maskable any ic")
-- ... for which ground, and that it is a wide one.
local THEME = set("dark light black white mono monochrome grey gray outline outlined darkmode lightmode")
local WIDE = set("text wordmark horizontal inline type title name banner header stacked wide long")
-- Folders that hold a project's own images,
local PLACES = set("asset assets static public images image img imgs media res resource resources icon icons logo logos mark marks brand branding identity art artwork design graphics graphic pictures favicon favicons png svg doc docs documentation website www web site webui webapp ui gui frontend client app apps src source content en main misc extra data desktop electron tauri mobile ios android macos osx mac linux windows runner share github idea theme extension browser chrome primary common shared core lib kit package packages packaging crates modules installer pages html javascript js")
-- and folders whose images are of something else.
local FOREIGN = set("test tests testing testdata example examples playground playgrounds sandbox template templates extensions plugin plugins addons integration integrations provider providers sponsor sponsors partner partners user users customer customers community embed social screenshot screenshots fixture fixtures snapshot snapshots dep deps external externals contrib sample samples demo demos storybook stories benchmark benchmarks skins themes emoji emojis flags badge badges archive archived old legacy deprecated prototype prototypes research scratch e2e spec specs tutorial tutorials blog posts connectors channels services tools languages")
-- What the name of a project's folder can add to the project's name.
local SUFFIX = set("app www web website site ui gui cli desktop mobile ios android mac macos docs core server client api js ts py rs go dev main master repo next source src com org net io co ai au")

local function words(text: string): { string }
	text = string.gsub(text, "(%l)(%u)", "%1 %2")
	local out = {}
	for word in string.gmatch(string.lower(text), "[%w\128-\255]+") do table.insert(out, word) end
	return out
end

-- The spellings of a project's `names` in one word: "refinedgithub", and for
-- "acme-web" also "acme". Never a word that names a folder or a kind of image.
function Files.own(names: { string }): { [string]: boolean }
	local out: { [string]: boolean } = {}
	for _, name in names do
		local parts = words(name)
		for n = #parts, 1, -1 do
			local word = table.concat(parts, "", 1, n)
			if not (KIND[word] or PLAIN[word] or THEME[word] or WIDE[word] or PLACES[word] or FOREIGN[word] or SUFFIX[word]) then out[word] = true end
			if not (SUFFIX[parts[n]] or tonumber(parts[n])) then break end
		end
	end
	return out
end

local function is_size(word: string): boolean
	return string.find(word, "^%d*x?%d+x?$") ~= nil or string.find(word, "^%d+[pw]x?$") ~= nil
end

-- How well the image at `path`, from the project's folder, can stand for the
-- project: a lower score is better. `sure`: its name and folders say nothing
-- but "the logo" and the project's name. A sponsor's logo, an example's icon
-- or a part's picture is not sure.
function Files.judge(path: string, own: { [string]: boolean }): (number, boolean)
	local folders = string.split(path, "/")
	local name = table.remove(folders) :: string
	local score = #folders
	local foreign, strange, app_icon = false, false, false
	for i, folder in folders do
		local parts = words(folder)
		local whole = table.concat(parts)
		if string.find(folder, "%.appiconset$") then
			app_icon = true
		elseif own[whole] or string.find(folder, "%.xcassets$") or string.find(folder, "^mipmap%-") or string.find(folder, "^drawable") then
			continue
		elseif folder == ".idea" then
			if i == 1 and #folders == 1 then score -= 6 end
		else
			local known, named = #parts > 0, false
			for _, part in parts do
				if own[part] then named = true end
				if FOREIGN[part] then foreign = true end
				if not (PLACES[part] or is_size(part)) then known = false end
			end
			if named then
				score += 2 -- "bun-vscode" is a part of bun
			elseif not known then
				strange = true
				score += 5
			end
		end
	end
	if foreign then score += 5 end
	if app_icon then return score, not (foreign or strange) end
	local kind, rest = false, {}
	local parts = words(string.match(name, "^(.*)%.%w+$") or name)
	for i, word in parts do
		if KIND[word] then
			kind = true
			if word == "favicon" then score += 2 end
		elseif THEME[word] then
			score += 2
		elseif WIDE[word] then
			score += 4
		elseif word == "apple" and parts[i + 1] == "touch" or word == "touch" and parts[i - 1] == "apple"
			or word == "android" and parts[i + 1] == "chrome" or word == "chrome" and parts[i - 1] == "android" then
			score += 0.5
		elseif PLAIN[word] or is_size(word) then
			score += 0.25 -- the plainest name wins
		else
			-- "numpylogo", "logox128"
			local bare = string.match(word, "^(.+)logo$") or string.match(word, "^(.+)icon$") or string.match(word, "^logo(.+)$") or string.match(word, "^icon(.+)$")
			if bare then kind = true end
			if not (bare and (is_size(bare) or PLAIN[bare] or THEME[bare])) then table.insert(rest, bare or word) end
		end
	end
	if #rest == 0 then
		-- An unknown folder's icon is that folder's.
		return score, kind and not (foreign or strange)
	elseif not own[table.concat(rest)] then
		return score + 5, false
	elseif not kind then
		return score + 2, not foreign
	end
	return score, true -- the project's name and "logo": its own in any folder
end

-- One picture often lies in a folder in several sizes and types (icon16.png,
-- icon128.png, icon.svg). Gives its name without them, and how well this file
-- shows it: an SVG is sharp at any size; else the smallest of 128 pixels or
-- more, which travels to a phone fast, and a size its name does not say
-- counts as enough. Nil for one under 48 pixels, too coarse here. `app_icon`:
-- from Xcode's set, where the size is anywhere in the name ("mac032pts2x").
local function picture(name: string, app_icon: boolean): (string?, number)
	local stem, ending = string.match(string.lower(name), "^(.*)%.(%w+)$")
	local scale = string.match(stem :: string, if app_icon then "(%d)x$" else "@(%d)x$")
	if app_icon then
		local largest = 0
		for number in string.gmatch(stem :: string, "%d+") do largest = math.max(largest, tonumber(number) :: number) end
		stem = tostring(largest)
	end
	stem = string.gsub(string.gsub(stem :: string, "@%dx$", ""), "(%d)[pw]x?$", "%1")
	local size = tonumber(string.match(stem :: string, "(%d+)$")) or 0
	if size >= 16 and size <= 1024 then -- above that a year or a serial number
		stem = string.gsub(stem :: string, "%d*x?%d+$", "")
		size *= tonumber(scale) or 1
		if size < 48 then return nil, 0 end
	else
		size = 0
	end
	local good = if ending == "svg" then 9000 elseif size == 0 then 4000 elseif size >= 128 then 5000 - size else size
	return string.gsub(stem :: string, "[-_ .@]+$", ""), good - (if ending == "png" then 0 else 0.5)
end

type File = { path: string, good: number }
type Found = { files: { File }, project: string, score: number, sure: boolean, place: number }

local function better(a: Found, b: Found): boolean
	if a.sure ~= b.sure then return a.sure end
	if a.score ~= b.score then return a.score < b.score end
	if a.files[1].good ~= b.files[1].good then return a.files[1].good > b.files[1].good end
	return a.files[1].path < b.files[1].path
end

-- One picture: its files, the best first, so another one can stand in for a
-- damaged file.
export type Picture = { string }

-- The pictures in the search's output, best first: each project's best before
-- any project's second. `projects_folder` holds one project per folder; a path
-- closer to a folder of `others` (other spheres' projects folders) is theirs,
-- and one in a repository inside a project is that repository's.
-- `each`: the pictures of one project, at most. `sure`: only those that are
-- surely the project's own logo. `names`: what the project is called, beside
-- its folder's name.
function Files.rank(stdout: string, roots: { string }, projects_folder: string?, others: { string }, each: number, sure: boolean?, names: { string }?): { Picture }
	local found: { [string]: Found } = {}
	local owns: { [string]: { [string]: boolean } } = {}
	local paths, repos = {}, {}
	for path in string.gmatch(stdout, "([^%z]+)%z") do
		local repo = string.match(path, "^(.*)/%.git$")
		if repo then
			table.insert(repos, repo)
		elseif #paths < SCAN then
			table.insert(paths, path)
		end
	end
	for _, path in paths do
		local root = holder(path, roots)
		if root == nil then continue end
		local other = holder(path, others)
		if other ~= nil and #other > #root then continue end
		local first = string.match(string.sub(path, #root + 2), "^([^/]+)/")
		local project = if root == projects_folder and first ~= nil then root .. "/" .. first else root
		local repo = holder(path, repos)
		if repo ~= nil and #repo > #project then continue end
		local folder, name = string.match(path, "^(.*)/([^/]+)$")
		if folder == nil or name == nil then continue end
		local icons = string.find(folder, "%.appiconset$") ~= nil
		local stem, good = picture(name, icons)
		if stem == nil then continue end
		local inside = string.sub(path, #project + 2)
		if select(2, string.gsub(inside, "/", "")) > FOLDERS then continue end
		local own = owns[project]
		if own == nil then
			local called = if names then table.clone(names) else {}
			table.insert(called, string.match(project, "([^/]+)$") or "")
			own = Files.own(called)
			owns[project] = own
		end
		local score, certain = Files.judge(inside, own)
		if sure and not certain then continue end
		-- An app icon set is one picture.
		local key = if icons then folder else folder .. "/" .. stem
		local same = found[key]
		if same == nil then
			found[key] = { files = { { path = path, good = good } }, project = project, score = score, sure = certain, place = 0 }
		else
			table.insert(same.files, { path = path, good = good })
			same.score, same.sure = math.min(same.score, score), same.sure or certain
		end
	end
	local list: { Found } = {}
	for _, one in found do
		table.sort(one.files, function(a: File, b: File): boolean
			if a.good ~= b.good then return a.good > b.good end
			return a.path < b.path
		end)
		table.insert(list, one)
	end
	table.sort(list, better)
	local count: { [string]: number } = {}
	local kept: { Found } = {}
	for _, one in list do
		local n = (count[one.project] or 0) + 1
		count[one.project], one.place = n, n
		if n <= each then table.insert(kept, one) end
	end
	table.sort(kept, function(a: Found, b: Found): boolean
		if a.place ~= b.place then return a.place < b.place end
		return better(a, b)
	end)
	local out: { Picture } = {}
	for i = 1, math.min(#kept, MAX) do
		out[i] = {}
		for n, file in kept[i].files do out[i][n] = file.path end
	end
	return out
end

-- Those of `roots` that a search may read: never the home folder and the
-- folders above it, because macOS asks for permission to look into its
-- folders. None where Simul cannot run find.
function Files.roots(api: any, roots: { string }): { string }
	local out: { string } = {}
	if api == nil or api.runtime.os == "ios" or api.runtime.os == "windows" then return out end
	local home = api.getenv("HOME") or ""
	for _, root in if home ~= "" then roots else {} do
		if root ~= "/" and root ~= home and not under(home, root) then table.insert(out, root) end
	end
	return out
end

-- One search. `finding`: it runs. `cut`: it took too long. `blobs`: the
-- images read for it (false: no whole image), so a new search reads files that
-- changed since. `later` draws again once this render is over.
export type Search = {
	finding: boolean?, cut: boolean?, found: { Picture }, blobs: { [string]: string | false },
	loading: boolean?, later: () -> (),
}

-- Starts a search of `roots`; `changed` runs when it ends.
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
	local safe = Files.roots(api, roots)
	if #safe == 0 then return search end
	search.finding = true
	local started = pcall(api.process.run, Files.argv(safe), { timeout_ms = Files.TIMEOUT_MS }, function(result: any)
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
	local left, more, waiting = LOADS, false, false
	for _, files in if search and load then search.found else {} do
		if more or #out >= Files.CHOICES then break end
		-- The saved logo stands for its picture; another file, for a damaged one.
		if lit and (current :: Used).blob and table.find(files, lit) then
			add(lit, (current :: Used).blob, Spheres.short(lit, home))
			continue
		end
		local used_here = false
		for _, path in files do used_here = used_here or seen[path] ~= nil end
		if used_here then continue end
		for _, path in files do
			local blob = (search :: Search).blobs[path]
			if blob == nil then
				if left == 0 then more = true; break end
				local made, later = (load :: any)(path)
				-- In an ovnfs checkout that does not answer now. The answer draws
				-- again, so this asks for no draw itself.
				if later then waiting = true; break end
				left -= 1
				blob = made or false
				;(search :: Search).blobs[path] = blob
			end
			if blob then add(path, blob, Spheres.short(path, home)); break end
		end
	end
	if current and current.blob and not (lit and seen[lit]) then
		if #out == Files.CHOICES and not seen[current.blob] then table.remove(out) end
		add(lit, current.blob, current.label)
	end
	if more then (search :: Search).later() end
	return out, more or waiting
end

return Files
