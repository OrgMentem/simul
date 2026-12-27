--!strict
-- Run with: luau tests/places.test.luau
-- lib/places.luau: the project of each Tern session, the memory that keeps it
-- after the session's last pane closed, and the guess for a session that never
-- showed a pane. The file checks are a fake machine.
local C = require("../lib/contracts")
local Places = require("../lib/places")
local simul = require("../lib/simul")

local T = require("./helpers/check")
local check = T.check

local HOME = "/Users/fixture"
local DEV = HOME .. "/Projects"

-- The fake machine: folders holding `.git`, folders that are gone, and every
-- `.git` check made.
local repos: { [string]: boolean } = {}
for _, dir in { DEV .. "/raven-kit", DEV .. "/orbit-maps", DEV .. "/orbit-maps-www", DEV .. "/pixel-forge", DEV .. "/courier-kit", HOME .. "/@journal", HOME .. "/.local/share/demo-config" } do
	repos[dir] = true
end
local gone: { [string]: boolean } = {}
local repo_calls: { string } = {}

local IO: Places.Io = {
	home = HOME,
	project = function(cwd: string): string
		return simul.project(cwd, function(dir: string): boolean
			return repos[dir] == true
		end)
	end,
	folder = function(dir: string): boolean
		return not gone[dir]
	end,
	repo = function(dir: string): boolean
		table.insert(repo_calls, dir)
		return repos[dir] == true and not gone[dir]
	end,
}

local function session(id: number, name: string, cwds: { string }): Places.Session
	return { id = id, name = name, cwds = cwds }
end

-- "name@session:cwd" per place, in order.
local function show(places: { C.Place }): string
	local out: { string } = {}
	for _, place in places do
		table.insert(out, string.format("%s@%d:%s", place.name, place.session, place.cwd))
	end
	return table.concat(out, ",")
end

-- Worktrees and ovnfs checkouts ------------------------------------------------------

do
	local COPY = HOME .. "/checkouts/fix"
	local io = table.clone(IO)
	local only_there = HOME .. "/wt/branch/new"
	io.project = function(cwd: string): (string, string?)
		if cwd == COPY then return "raven-kit", DEV .. "/raven-kit" end
		if cwd == only_there then return "raven-kit", DEV .. "/raven-kit/new" end
		return IO.project(cwd)
	end
	local places = Places.derive({ session(1, "raven-kit", { COPY, COPY }) }, {}, io)
	check("a shell in a checkout stands for the project's own folder", show(places) == "raven-kit@1:" .. DEV .. "/raven-kit", show(places))
	-- Remembered as its own project by an older release, with its shell still open and with none.
	local old: Places.Memory = { ["1"] = { name = "fix", project = "fix", cwd = COPY } }
	for _, cwds in { { COPY }, {} } do
		local found, kept = Places.derive({ session(1, "fix", cwds) }, old, io)
		check("a remembered checkout becomes its source's project", show(found) == "raven-kit@1:" .. DEV .. "/raven-kit"
			and (kept["1"] :: Places.Memo).project == "raven-kit", show(found))
	end
	places = Places.derive({ session(1, "raven-kit", { DEV .. "/courier-kit" }) }, { ["1"] = { name = "raven-kit", project = "fix", cwd = COPY } }, io)
	check("the memory's project is named before it is compared", show(places) == "raven-kit@1:" .. DEV .. "/raven-kit", show(places))
	gone[DEV .. "/raven-kit/new"] = true
	local _, kept = Places.derive({ session(1, "x", { only_there }) }, {}, io)
	places = Places.derive({ session(1, "x", {}) }, kept, io)
	check("a folder that only the worktree has keeps its own place", show(places) == "raven-kit@1:" .. only_there, show(places))
	gone[DEV .. "/raven-kit/new"] = nil
end

-- The project from the panes ---------------------------------------------------------

do
	local places, memory = Places.derive({
		session(1, "pixel-forge", { DEV .. "/courier-kit", DEV .. "/pixel-forge", DEV .. "/pixel-forge/web", DEV .. "/pixel-forge/web" }),
		session(2, "journal", { HOME .. "/@journal", DEV .. "/raven-kit", HOME .. "/@journal/mail" }),
		session(3, "Default", { HOME, "/", "relative/path", "" }),
		session(4, "Raven-Kit", { DEV .. "/raven-kit" }),
		session(5, "orbit-maps", { DEV .. "/orbit-maps" }),
		session(6, "orbit-maps too", { DEV .. "/orbit-maps/docs" }),
	}, {}, IO)
	check(
		"derive: the project named like the session (case aside), else the one most panes are in, at the directory most of its panes are in; one card per project",
		show(places) == table.concat({
			"pixel-forge@1:" .. DEV .. "/pixel-forge/web",
			"@journal@2:" .. HOME .. "/@journal",
			"raven-kit@4:" .. DEV .. "/raven-kit",
			"orbit-maps@5:" .. DEV .. "/orbit-maps",
		}, ","),
		show(places)
	)
	check("derive: the home folder, `/`, a relative path and nothing name no project", memory["3"] == nil)
	check(
		"derive: the memory holds each session's project, also one whose card another session has",
		memory["1"].project == "pixel-forge" and memory["2"].name == "journal" and (memory["6"] :: Places.Memo).project == "orbit-maps" and (memory["6"] :: Places.Memo).cwd == DEV .. "/orbit-maps/docs"
	)
end

-- The memory -----------------------------------------------------------------------

do
	local _, first = Places.derive({
		session(1, "demo-config", { HOME .. "/.local/share/demo-config" }),
		session(2, "raven-kit", { DEV .. "/raven-kit" }),
		session(3, "journal", { HOME .. "/@journal" }),
		session(4, "old", { DEV .. "/courier-kit" }),
	}, {}, IO)
	local places, memory = Places.derive({
		session(1, "demo-config", {}),
		session(2, "raven-kit", { DEV .. "/courier-kit" }),
		session(3, "journal", { DEV .. "/courier-kit" }),
	}, first, IO)
	check(
		"memory: a session whose last pane closed keeps its project; the remembered one named like the session beats the panes' other projects, an unnamed memo does not",
		show(places) == "demo-config@1:" .. HOME .. "/.local/share/demo-config,raven-kit@2:" .. DEV .. "/raven-kit,courier-kit@3:" .. DEV .. "/courier-kit",
		show(places)
	)
	check("memory: a session that is gone leaves the memory", memory["4"] == nil and memory["1"] ~= nil)

	gone[HOME .. "/.local/share/demo-config"] = true
	local after, kept = Places.derive({ session(1, "demo-config", {}) }, memory, IO)
	gone[HOME .. "/.local/share/demo-config"] = nil
	check("memory: a remembered folder that is gone gives no card and is forgotten", #after == 0 and kept["1"] == nil)

	local renumbered = Places.derive({ session(9, "demo-config", {}) }, first, IO)
	check("memory: a session with a new id finds its project by its name", show(renumbered) == "demo-config@9:" .. HOME .. "/.local/share/demo-config", show(renumbered))
	local named = Places.derive(
		{ session(9, "simul", {}) },
		{ ["1"] = { name = "simul", project = "simul", cwd = DEV .. "/simul" } },
		IO
	)
	check("daemon restart: a renamed session with a new id finds its memo", show(named) == "simul@9:" .. DEV .. "/simul", show(named))
	check("only Tern's exact repeated default name is excluded", Places.default_named("Default")
		and not Places.default_named("default") and not Places.default_named("silver yarrow")
		and not Places.default_named("falling kestrel"))
	local twice: Places.Memory = {
		["1"] = { name = "same", project = "raven-kit", cwd = DEV .. "/raven-kit" },
		["2"] = { name = "same", project = "courier-kit", cwd = DEV .. "/courier-kit" },
	}
	local ambiguous = Places.derive({ session(9, "same", {}) }, twice, IO)
	check("memory: a name two gone sessions had finds nothing", #ambiguous == 0, show(ambiguous))
	local listed = Places.derive({ session(1, "same", { DEV .. "/raven-kit" }), session(9, "same", {}) }, { ["1"] = twice["1"] }, IO)
	check("memory: a listed session's memo is never taken by a new id", show(listed) == "raven-kit@1:" .. DEV .. "/raven-kit", show(listed))

	-- Tern 0.9.19 reuses window 2. Its new Default session has only a shell
	-- in HOME, but places_v1:2 still holds the closed window's Default.
	local _, old = Places.derive({ session(8589934593, "Default", { DEV .. "/raven-kit" }) }, {}, IO)
	local stored = Places.read_memory(Places.memory_value(old))
	local fresh, cleaned = Places.derive({ session(12884901889, "Default", { HOME }) }, stored, IO)
	check("window reuse: the new Default has no stale project card", #fresh == 0, show(fresh))
	check("window reuse: the old session leaves the stored memory", next(cleaned) == nil)
	local restored = Places.derive({ session(8589934593, "Default", {}) }, stored, IO)
	check("window reopen or plugin reload: the same session id keeps its empty project's card", show(restored) == "raven-kit@8589934593:" .. DEV .. "/raven-kit", show(restored))
end

-- The guess -----------------------------------------------------------------------------

do
	table.clear(repo_calls)
	local places = Places.derive({
		session(1, "orbit-maps", { DEV .. "/orbit-maps/app" }),
		session(2, "orbit-maps-www", {}),
		session(3, "notes", {}),
		session(4, "../etc", {}),
		session(5, "Default", {}),
	}, {}, IO)
	check(
		"guess: a session that never showed a pane takes the folder named like it beside a known project's root, when it holds .git",
		show(places) == "orbit-maps@1:" .. DEV .. "/orbit-maps/app,orbit-maps-www@2:" .. DEV .. "/orbit-maps-www",
		show(places)
	)
	local dotted = false
	for _, dir in repo_calls do
		if string.find(dir, "..", 1, true) ~= nil then
			dotted = true
		end
	end
	check("guess: a name with a slash or dots is never looked for", not dotted, table.concat(repo_calls, " "))
	local from_memory = Places.derive(
		{ session(3, "orbit-maps-www", {}), session(4, "notes", {}) },
		{ ["7"] = { name = "x", project = "raven-kit", cwd = DEV .. "/raven-kit" } },
		IO
	)
	check(
		"guess: a remembered project's folder counts as known, and a folder without .git is never taken",
		show(from_memory) == "orbit-maps-www@3:" .. DEV .. "/orbit-maps-www",
		show(from_memory)
	)
end

-- Limits ----------------------------------------------------------------------------------

do
	local many: { Places.Session } = {}
	for i = 1, C.LIMIT.places + 4 do
		local dir = DEV .. "/p" .. i
		repos[dir] = true
		table.insert(many, session(i, "p" .. i, { dir }))
	end
	local places, memory = Places.derive(many, {}, IO)
	local n = 0
	for _ in memory do
		n += 1
	end
	check("limits: at most LIMIT.places sessions are remembered and listed", #places == C.LIMIT.places and n == C.LIMIT.places, string.format("%d %d", #places, n))
	local long = DEV .. "/" .. string.rep("x", C.LIMIT.place_path)
	repos[long] = true
	local none = Places.derive({ session(1, "x", { long }) }, {}, IO)
	check("limits: a directory longer than LIMIT.place_path names no project", #none == 0)
end

-- The stored memory ------------------------------------------------------------------------

do
	local memory: Places.Memory = {
		["1"] = { name = "raven-kit", project = "raven-kit", cwd = DEV .. "/raven-kit" },
		["2"] = { name = "journal", project = "@journal", cwd = HOME .. "/@journal" },
	}
	local back = Places.read_memory(Places.memory_value(memory))
	check("stored: a memory reads back the same", Places.signature(back) == Places.signature(memory))
	local raw = { schema = C.SCHEMA, sessions = table.clone(memory) } :: any
	raw.sessions["3"] = { name = "x", project = "", cwd = "/x" }
	raw.sessions["4"] = { name = "x", project = "y" }
	raw.sessions["5"] = "junk"
	raw.sessions["6"] = { name = "x", project = "y", cwd = "/" .. string.rep("y", C.LIMIT.place_path) }
	check("stored: memos without a project or a directory, or with too long a one, are dropped", Places.signature(Places.read_memory(raw)) == Places.signature(memory))
	check("stored: another schema or no sessions reads as none", next(Places.read_memory({ schema = C.SCHEMA + 1, sessions = raw.sessions })) == nil and next(Places.read_memory({ schema = C.SCHEMA })) == nil and next(Places.read_memory(nil)) == nil)
	local swapped: Places.Memory = {}
	swapped["2"] = memory["2"]
	swapped["1"] = memory["1"]
	check("stored: the signature does not depend on the order of the memos", Places.signature(swapped) == Places.signature(memory))
	local moved = table.clone(memory)
	moved["1"] = { name = "raven-kit", project = "raven-kit", cwd = DEV .. "/raven-kit/web" }
	check("stored: the signature changes when a memo does", Places.signature(moved) ~= Places.signature(memory))
end

T.done()
