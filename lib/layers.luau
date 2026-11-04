--!strict
-- The facts the projects view's layer chips add (user, 2026-11-04: "git in
-- the header, rumen a line under"): git (branch, changed paths, commits to
-- push, last commit), rumen (open beads, P0/P1, opened this week), forge
-- (open PRs and issues, on the same line as rumen) and repos (the git repos
-- under the roots that no card shows). The host fills the store from
-- tools/layers.sh (the fixture from canned facts); each roster says which
-- chips it has on and which folders its cards show. The roster block runs in
-- the host process (host.luau requires roster.luau), so both share this
-- module's one instance, as with lib/past.luau.

local C = require("./contracts")

local Layers = {}

Layers.NAMES = { "git", "rumen", "forge", "repos" } :: { C.LayerName }
-- The repos card shows the repos with a commit in this many seconds; the
-- others wait behind its `N more` line.
Layers.RECENT_S = 30 * 86400
-- The most repos and card folders one run reads.
Layers.MAX_REPOS = 64
Layers.MAX_DIRS = 64

local function empty(): C.Layers
	return { git = {}, rumen = {}, forge = {}, repos = {}, have = { rumen = false, forge = false } }
end

local store: C.Layers = empty()
local revision = 0
local wants: { [number]: { on: C.LayersOn, dirs: { string } } } = {}

function Layers.view(): C.Layers
	return store
end

-- Changes each time the store does, so a roster knows to render again.
function Layers.rev(): number
	return revision
end

local function count(v: any): number?
	if type(v) == "number" and v == v and v >= 0 and v < 1e9 then
		return math.floor(v)
	end
	return nil
end

local function epoch(v: any): number?
	if type(v) == "number" and v == v and v >= 0 and v < 1e11 then
		return math.floor(v)
	end
	return nil
end

local function git_of(raw: any): C.LayerGit?
	if type(raw) ~= "table" or type(raw.b) ~= "string" or raw.b == "" then
		return nil
	end
	local d, a, t = count(raw.d), count(raw.a), epoch(raw.t)
	if d == nil or a == nil or t == nil then
		return nil
	end
	return { b = raw.b, def = raw.def == true, d = d, a = a, t = t }
end

local function rumen_of(raw: any): C.LayerRumen?
	if type(raw) ~= "table" then
		return nil
	end
	local o, p0, p1, n7 = count(raw.o), count(raw.p0), count(raw.p1), count(raw.n7)
	if o == nil or p0 == nil or p1 == nil or n7 == nil then
		return nil
	end
	return { o = o, p0 = p0, p1 = p1, n7 = n7 }
end

local function forge_of(raw: any): C.LayerForge?
	if type(raw) ~= "table" then
		return nil
	end
	local pr, is = count(raw.pr), count(raw.is)
	if pr == nil or is == nil then
		return nil
	end
	return { pr = pr, is = is }
end

local function repo_of(raw: any): C.LayerRepo?
	if type(raw) ~= "table" or type(raw.n) ~= "string" or raw.n == "" or type(raw.c) ~= "string" or string.sub(raw.c, 1, 1) ~= "/" then
		return nil
	end
	local t = epoch(raw.t)
	if t == nil then
		return nil
	end
	return { n = raw.n, c = raw.c, t = t }
end

-- Whether two parts hold the same facts (tables of flat records, by key).
local function same(a: any, b: any): boolean
	for k, x in a do
		local y = b[k]
		if type(y) ~= "table" then
			return false
		end
		for f, v in x do
			if y[f] ~= v then
				return false
			end
		end
		for f in y do
			if x[f] == nil then
				return false
			end
		end
	end
	for k in b do
		if a[k] == nil then
			return false
		end
	end
	return true
end

-- Takes a run's answer (decoded JSON): each part it was asked for replaces
-- the old one, entry by entry checked; a malformed entry is dropped, a
-- malformed part keeps the old one. Parts not asked for stay. The revision
-- moves only when a part's facts changed, so a poll that finds the same
-- facts renders no roster.
function Layers.merge(raw: any, asked: C.LayersOn)
	if type(raw) ~= "table" then
		return
	end
	local changed = false
	if asked.git and type(raw.git) == "table" then
		local git: { [string]: C.LayerGit } = {}
		for dir, entry in raw.git do
			local g = if type(dir) == "string" then git_of(entry) else nil
			if g ~= nil then
				git[dir] = g
			end
		end
		if not same(git, store.git) then
			store.git = git
			changed = true
		end
	end
	if asked.rumen and type(raw.rumen) == "table" then
		local rumen: { [string]: C.LayerRumen } = {}
		for dir, entry in raw.rumen do
			local r = if type(dir) == "string" then rumen_of(entry) else nil
			if r ~= nil then
				rumen[dir] = r
			end
		end
		if not same(rumen, store.rumen) then
			store.rumen = rumen
			changed = true
		end
	end
	if asked.forge and type(raw.forge) == "table" then
		local forge: { [string]: C.LayerForge } = {}
		for dir, entry in raw.forge do
			local f = if type(dir) == "string" then forge_of(entry) else nil
			if f ~= nil then
				forge[dir] = f
			end
		end
		if not same(forge, store.forge) then
			store.forge = forge
			changed = true
		end
	end
	if asked.repos and type(raw.repos) == "table" then
		local repos: { C.LayerRepo } = {}
		for _, entry in raw.repos do
			local repo = repo_of(entry)
			if repo ~= nil then
				table.insert(repos, repo)
			end
		end
		-- Newest first, then cut: the cap keeps the newest repos.
		table.sort(repos, function(a: C.LayerRepo, b: C.LayerRepo): boolean
			if a.t ~= b.t then
				return a.t > b.t
			end
			return a.c < b.c
		end)
		while #repos > Layers.MAX_REPOS do
			table.remove(repos)
		end
		if not same(repos, store.repos) then
			store.repos = repos
			changed = true
		end
	end
	if changed then
		revision += 1
	end
end

-- Replaces the whole store (the fixture's canned facts, tests).
function Layers.set(data: C.Layers)
	store = data
	revision += 1
end

-- Takes `layers.sh have`'s answer: which chips this machine can fill.
function Layers.set_have(raw: any)
	if type(raw) ~= "table" then
		return
	end
	local rumen, forge = raw.rumen == true, raw.forge == true
	if rumen ~= store.have.rumen or forge ~= store.have.forge then
		store.have = { rumen = rumen, forge = forge }
		revision += 1
	end
end

-- What roster `owner` shows: its chips and its cards' folders; nil forgets it.
function Layers.want(owner: number, on: C.LayersOn?, dirs: { string }?)
	if on == nil then
		wants[owner] = nil
		return
	end
	wants[owner] = { on = on, dirs = dirs or {} }
end

-- Every roster's chips (on when any roster has it on) and folders, sorted,
-- each once, at most MAX_DIRS. No folder while git, rumen and forge are off.
function Layers.wanted(): (C.LayersOn, { string })
	local on: C.LayersOn = { git = false, rumen = false, forge = false, repos = false }
	for _, want in wants do
		on.git = on.git or want.on.git
		on.rumen = on.rumen or want.on.rumen
		on.forge = on.forge or want.on.forge
		on.repos = on.repos or want.on.repos
	end
	local dirs: { string } = {}
	if not (on.git or on.rumen or on.forge) then
		return on, dirs
	end
	local seen: { [string]: boolean } = {}
	for _, want in wants do
		for _, dir in want.dirs do
			if string.sub(dir, 1, 1) == "/" and not seen[dir] then
				seen[dir] = true
				table.insert(dirs, dir)
			end
		end
	end
	table.sort(dirs)
	while #dirs > Layers.MAX_DIRS do
		table.remove(dirs)
	end
	return on, dirs
end

-- "5m", "3h", "2d", "4mo": how long ago an epoch second was.
function Layers.ago(t: number, now: number): string
	local s = math.max(now - t, 0)
	if s < 3600 then
		return tostring(math.max(math.floor(s / 60), 1)) .. "m"
	elseif s < 86400 then
		return tostring(math.floor(s / 3600)) .. "h"
	elseif s < 86400 * 60 then
		return tostring(math.floor(s / 86400)) .. "d"
	end
	return tostring(math.floor(s / (86400 * 30))) .. "mo"
end

-- Forgets the store, the revision and the wants (tests).
function Layers.reset()
	store = empty()
	revision = 0
	wants = {}
end

return Layers
