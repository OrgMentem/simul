--!strict
-- The logo that a project shows when nobody chose a mark for it: the best
-- image in its folder that is surely the project's own (lib/logo_files.luau).
-- One roster looks through one project at a time, once a day, and keeps what
-- it found in a file, so the next start shows the logos at once.
local Defaults = require("./logo_defaults")
local LogoFiles = require("./logo_files")
local LogoImage = require("./logo_image")
local Mark = require("./project_mark")
local Model = require("./model")
local require = require("./once")(function(path: string): any return (require(path)) end)

local Auto = {}

Auto.FILE = "found-logos.json" -- in the plugin's data folder
local FILE_BYTES = 1048576
local FRESH_S = 86400 -- a project is searched again after this
local RETRY_S = 3600 -- after this when the search failed
local KEEP_S = 30 * 86400 -- a folder that nobody asked about since goes
local KEEP = 500 -- folders, the latest searched
local AGAIN_S = 60 -- a found file that does not load starts one new search in this time
local PICTURES = 6 -- of one project, that choose looks at
local READS = 12 -- files read for one project,
local FILES = 3 -- and for one of its pictures
-- A tile is square. A wider logo is too small in it to read.
local SQUARE = 1.3 -- the long side by the short one: taken at once
local WIDEST = 1.65 -- taken when nothing squarer is there
local LOADS = 4 -- files sent to Tern in one render, 256 KiB at most each
local COARSE = 48 -- pixels: a smaller raster is a blur

local sizes: { [string]: boolean } = {}
for key in Defaults do sizes[string.match(key, "^%d+") :: string] = true end

-- Whether a project template put this file there (tools/logo-defaults).
function Auto.default(bytes: string): boolean
	local size = tostring(#bytes)
	if not sizes[size] then return false end
	local crc = 0xFFFFFFFF
	for i = 1, #bytes do
		crc = bit32.bxor(crc, string.byte(bytes, i))
		for _ = 1, 8 do crc = bit32.bxor(bit32.rshift(crc, 1), if bit32.btest(crc, 1) then 0xEDB88320 else 0) end
	end
	return Defaults[size .. ":" .. bit32.bnot(crc)] == true
end

-- The file to show, of a project's `pictures` (best first).
function Auto.choose(fs: any, pictures: { LogoFiles.Picture }): string?
	local spare: string? = nil
	local reads = 0
	for _, files in pictures do
		for i = 1, math.min(#files, FILES) do
			local path = files[i]
			if reads == READS then return spare end
			reads += 1
			local bytes, mime, w, h = LogoImage.read(fs, path)
			-- Any of these goes on to the next file of this picture.
			if bytes == nil or w == nil or h == nil then continue end
			if mime ~= "image/svg+xml" and math.min(w, h) < COARSE then continue end
			local long = math.max(w, h) / math.min(w, h)
			if long > WIDEST or Auto.default(bytes) then continue end
			if long <= SQUARE then return path end
			spare = spare or path
		end
	end
	return spare
end

-- `path`: absent when the project has no logo of its own. `at`: when it was
-- searched, epoch seconds. `failed`: that search did not see the whole folder.
type Entry = { path: string?, at: number, failed: boolean? }
type Entries = { [string]: Entry } -- by project folder
export type State = {
	api: any,
	entries: Entries,
	queue: { { cwd: string, name: string } },
	queued: { [string]: boolean },
	busy: boolean,
	changed: (path: string) -> (),
	stale: { [string]: boolean }, -- pictures to read again; the old image stays until then
	folders: { list: any, repos: any, primary: any, by_name: { [string]: string } }?, -- as `folders_of` made them
}

local function read(api: any): Entries
	local entries: Entries = {}
	local ok, raw = pcall(function() return api.json.decode(api.fs.read(api.plugin.data .. "/" .. Auto.FILE, FILE_BYTES)) end)
	for cwd, entry in if ok and type(raw) == "table" then raw else {} do
		if type(cwd) == "string" and type(entry) == "table" and type(entry.at) == "number" then
			entries[cwd] = { path = if type(entry.path) == "string" then entry.path else nil, at = entry.at, failed = if entry.failed == true then true else nil }
		end
	end
	return entries
end

-- `changed` runs after a search that found an image or lost one, with its path.
function Auto.new(api: any, changed: (path: string) -> ()): State
	return { api = api, entries = read(api), queue = {}, queued = {}, busy = false, changed = changed, stale = {} }
end

-- Another window's roster writes the file too: the later search of a folder
-- counts.
local function save(state: State)
	for cwd, entry in read(state.api) do
		local mine = state.entries[cwd]
		if mine == nil or mine.at < entry.at then state.entries[cwd] = entry end
	end
	local folders: { string } = {}
	for cwd, entry in state.entries do
		if os.time() - entry.at < KEEP_S then table.insert(folders, cwd) end
	end
	table.sort(folders, function(a: string, b: string): boolean
		local x, y = state.entries[a].at, state.entries[b].at
		return if x ~= y then x > y else a < b
	end)
	local out: Entries = {}
	for i = 1, math.min(#folders, KEEP) do out[folders[i]] = state.entries[folders[i]] end
	state.entries = out
	pcall(function() state.api.fs.write(state.api.plugin.data .. "/" .. Auto.FILE, state.api.json.encode(out)) end)
end

local function run(state: State)
	local job = table.remove(state.queue, 1)
	if job == nil then
		state.busy = false
		save(state)
		return
	end
	state.busy = true
	local cwd, api = job.cwd, state.api
	local function finish(result: any)
		local old = state.entries[cwd]
		local before = if old ~= nil then old.path else nil
		state.queued[cwd] = nil
		-- First what holds if the rest fails: the old logo, a retry, the next project.
		local entry: Entry = { path = before, at = os.time(), failed = true }
		state.entries[cwd] = entry
		api.timer(0, function() run(state) end)
		if result == nil then return end
		local path = Auto.choose(api.fs, LogoFiles.rank(result.stdout, { cwd }, nil, {}, PICTURES, true, { job.name }))
		-- find also ends with 1 when it may not read one folder of many.
		if result.status == 0 or result.status ~= -1 and path ~= nil then
			entry.path, entry.failed = path, nil
		elseif before == nil or path ~= nil and LogoImage.read(api.fs, before) == nil then
			entry.path = path
		end
		local shown = entry.path or before
		if shown ~= nil then state.changed(shown) end
	end
	local names: { string } = { job.name, string.match(cwd, "([^/]+)$") or job.name }
	-- The pictures are read here: not while an ovnfs mount stands still (lib/mount_fs.luau).
	local mount = require("./mount_fs").of(api)
	-- A stall that just ended is noticed after at most MountFs.PAUSE_MAX_MS.
	local function read_when_ready(result: any, tries: number)
		-- With nothing found there is nothing to read.
		if mount == nil or result == nil or result.stdout == "" or mount.ready(cwd) then return finish(result) end
		if tries == 0 then return finish(nil) end
		api.timer(1000, function() read_when_ready(result, tries - 1) end)
	end
	if mount ~= nil then mount.ready(cwd) end
	local ok = pcall(api.process.run, LogoFiles.argv({ cwd }, names), { timeout_ms = LogoFiles.TIMEOUT_MS }, function(result: any)
		read_when_ready(result, 35)
	end)
	if not ok then finish(nil) end
end

-- Whether `entry` is older than `span`, or than RETRY_S when its search failed.
local function old_enough(entry: Entry, span: number): boolean
	return os.time() - entry.at >= (if entry.failed then RETRY_S else span)
end

-- Asks for the logo of project `name` in folder `cwd`; `again`: also when the
-- last search is fresh. Returns the path found so far.
function Auto.want(state: State, cwd: string, name: string, again: boolean?): string?
	local entry = state.entries[cwd]
	if not state.queued[cwd] and (again or entry == nil or old_enough(entry, FRESH_S)) then
		if #LogoFiles.roots(state.api, { cwd }) == 0 then
			state.entries[cwd] = { at = os.time() }
			return nil
		end
		state.queued[cwd] = true
		table.insert(state.queue, { cwd = cwd, name = name })
		if not state.busy then
			state.busy = true
			state.api.timer(0, function() run(state) end)
		end
	end
	return if entry then entry.path else nil
end

-- Looks again for the logo of project `name`.
function Auto.again(state: State?, name: string)
	local cwd = if state ~= nil and state.folders ~= nil then state.folders.by_name[name] else nil
	if cwd ~= nil then Auto.want(state :: State, cwd, name, true) end
end

-- The found file did not load: it changed or went. One new search follows.
function Auto.lost(state: State, cwd: string, name: string)
	local entry = state.entries[cwd]
	if entry ~= nil and old_enough(entry, AGAIN_S) then Auto.want(state, cwd, name, true) end
end

-- The primary folder of every project, by name.
local function folders_of(state: State, roster: any, ctx: any): { [string]: string }
	local list, repos = ctx.raw_list or ctx.list, if roster.repo_names then roster.repo_names.named else nil
	local old, primary = state.folders, ctx.settings.primary
	if old ~= nil and old.list == list and old.repos == repos and old.primary == primary then return old.by_name end
	local by_name: { [string]: string } = {}
	local whole: any = { list = list, settings = ctx.settings } -- also what a Focus hides
	for _, project in if list then Model.projects(list, ctx.now, repos) else {} do
		local cwd = if project.name ~= "" then require("./v_page").primary(whole, project) else nil
		if cwd then by_name[project.name] = cwd end
	end
	state.folders = { list = list, repos = repos, primary = primary, by_name = by_name }
	return by_name
end

-- Adds the found logos to `out`, image blob ids by project name, for the
-- projects that nobody chose a mark for. Returns the paths of those it added,
-- and the logos of the closed sessions' folders by folder: a folder can have
-- the name of another project.
function Auto.fill(roster: any, cx: any, ctx: any, out: { [string]: string }): ({ [string]: string }, { [string]: string })
	local blobs = roster.logo_blobs
	local state: State = roster.auto_logos
	if state == nil then
		state = Auto.new(tern, function(path: string)
			roster.auto_logos.stale[path] = true -- the file can be a new one
			pcall(function() roster.cx:render() end)
		end)
		roster.auto_logos = state
	end
	local left = LOADS
	-- The logo in `cwd` and its path, when project `name` has no chosen mark.
	local function logo_of(name: string, cwd: string): (string?, string?)
		if Mark.kind(ctx.settings, name) ~= "auto" then return nil, nil end
		local path = Auto.want(state, cwd, name)
		if path == nil then return nil, nil end
		if blobs[path] == nil or state.stale[path] then
			if left == 0 or not LogoImage.ready(cx, path) then return blobs[path] or nil, path end
			state.stale[path] = nil
			left -= 1
			if left == 0 then state.api.timer(0, function() pcall(function() roster.cx:render() end) end) end
			blobs[path] = LogoImage.load(cx, path) or false
		end
		if not blobs[path] then Auto.lost(state, cwd, name) end
		return blobs[path] or nil, path
	end
	local found: { [string]: string }, closed: { [string]: string } = {}, {}
	for name, cwd in folders_of(state, roster, ctx) do
		local id, path = logo_of(name, cwd)
		if id and path then out[name], found[name] = id, path end
	end
	for _, entry in if ctx.recent_closed then ctx.recent_closed.rows else {} do
		local name = string.match(entry.cwd, "([^/]+)/*$")
		local id = if name then logo_of(name, entry.cwd) else nil
		if id then closed[entry.cwd] = id end
	end
	return found, closed
end

return Auto
