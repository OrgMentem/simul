--!strict
-- Run with: luau tests/places.test.luau
-- lib/places.luau: the project of each Tern session, the memory that keeps it
-- after the session's last pane closed, and the guess for a session that never
-- showed a pane. The file checks are a fake machine.
local C = require("../lib/contracts")
local Places = require("../lib/places")
local radar = require("../radar")

local failures = 0
local function check(name: string, ok: boolean, detail: string?)
	if ok then
		print("ok   " .. name)
	else
		failures += 1
		print("FAIL " .. name .. (if detail then ": " .. detail else ""))
	end
end

local HOME = "/Users/me"
local DEV = HOME .. "/dev"

-- The fake machine: folders holding `.git`, folders that are gone, and every
-- `.git` check made.
local repos: { [string]: boolean } = {}
for _, dir in { DEV .. "/zotio", DEV .. "/orbit-maps", DEV .. "/orbit-maps-www", DEV .. "/tern-plugins", DEV .. "/courier-kit", HOME .. "/@pim", HOME .. "/.local/share/chezmoi" } do
	repos[dir] = true
end
local gone: { [string]: boolean } = {}
local repo_calls: { string } = {}

local IO: Places.Io = {
	home = HOME,
	project = function(cwd: string): string
		return radar.project(cwd, function(dir: string): boolean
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

-- The project from the panes ---------------------------------------------------------

do
	local places, memory = Places.derive({
		session(1, "tern-plugins", { DEV .. "/courier-kit", DEV .. "/tern-plugins", DEV .. "/tern-plugins/web", DEV .. "/tern-plugins/web" }),
		session(2, "pim", { HOME .. "/@pim", DEV .. "/zotio", HOME .. "/@pim/mail" }),
		session(3, "Default", { HOME, "/", "relative/path", "" }),
		session(4, "Zotio", { DEV .. "/zotio" }),
		session(5, "orbit-maps", { DEV .. "/orbit-maps" }),
		session(6, "orbit-maps too", { DEV .. "/orbit-maps/docs" }),
	}, {}, IO)
	check(
		"derive: the project named like the session (case aside), else the one most panes are in, at the directory most of its panes are in; one card per project",
		show(places) == table.concat({
			"tern-plugins@1:" .. DEV .. "/tern-plugins/web",
			"@pim@2:" .. HOME .. "/@pim",
			"zotio@4:" .. DEV .. "/zotio",
			"orbit-maps@5:" .. DEV .. "/orbit-maps",
		}, ","),
		show(places)
	)
	check("derive: the home folder, `/`, a relative path and nothing name no project", memory["3"] == nil)
	check(
		"derive: the memory holds each session's project, also one whose card another session has",
		memory["1"].project == "tern-plugins" and memory["2"].name == "pim" and (memory["6"] :: Places.Memo).project == "orbit-maps" and (memory["6"] :: Places.Memo).cwd == DEV .. "/orbit-maps/docs"
	)
end

-- The memory -----------------------------------------------------------------------

do
	local _, first = Places.derive({
		session(1, "chezmoi", { HOME .. "/.local/share/chezmoi" }),
		session(2, "zotio", { DEV .. "/zotio" }),
		session(3, "pim", { HOME .. "/@pim" }),
		session(4, "old", { DEV .. "/courier-kit" }),
	}, {}, IO)
	local places, memory = Places.derive({
		session(1, "chezmoi", {}),
		session(2, "zotio", { DEV .. "/courier-kit" }),
		session(3, "pim", { DEV .. "/courier-kit" }),
	}, first, IO)
	check(
		"memory: a session whose last pane closed keeps its project; the remembered one named like the session beats the panes' other projects, an unnamed memo does not",
		show(places) == "chezmoi@1:" .. HOME .. "/.local/share/chezmoi,zotio@2:" .. DEV .. "/zotio,courier-kit@3:" .. DEV .. "/courier-kit",
		show(places)
	)
	check("memory: a session that is gone leaves the memory", memory["4"] == nil and memory["1"] ~= nil)

	gone[HOME .. "/.local/share/chezmoi"] = true
	local after, kept = Places.derive({ session(1, "chezmoi", {}) }, memory, IO)
	gone[HOME .. "/.local/share/chezmoi"] = nil
	check("memory: a remembered folder that is gone gives no card and is forgotten", #after == 0 and kept["1"] == nil)

	local renumbered = Places.derive({ session(9, "chezmoi", {}) }, first, IO)
	check("memory: a session with a new id finds its project by its name", show(renumbered) == "chezmoi@9:" .. HOME .. "/.local/share/chezmoi", show(renumbered))
	local named = Places.derive(
		{ session(9, "agent-radar", {}) },
		{ ["1"] = { name = "agent-radar", project = "agent-radar", cwd = DEV .. "/agent-radar" } },
		IO
	)
	check("daemon restart: a renamed session with a new id finds its memo", show(named) == "agent-radar@9:" .. DEV .. "/agent-radar", show(named))
	check("only Tern's exact repeated default name is excluded", Places.default_named("Default")
		and not Places.default_named("default") and not Places.default_named("silver yarrow")
		and not Places.default_named("falling kestrel"))
	local twice: Places.Memory = {
		["1"] = { name = "same", project = "zotio", cwd = DEV .. "/zotio" },
		["2"] = { name = "same", project = "courier-kit", cwd = DEV .. "/courier-kit" },
	}
	local ambiguous = Places.derive({ session(9, "same", {}) }, twice, IO)
	check("memory: a name two gone sessions had finds nothing", #ambiguous == 0, show(ambiguous))
	local listed = Places.derive({ session(1, "same", { DEV .. "/zotio" }), session(9, "same", {}) }, { ["1"] = twice["1"] }, IO)
	check("memory: a listed session's memo is never taken by a new id", show(listed) == "zotio@1:" .. DEV .. "/zotio", show(listed))

	-- Tern 0.9.19 reuses window 2. Its new Default session has only a shell
	-- in HOME, but places_v1:2 still holds the closed window's Default.
	local _, old = Places.derive({ session(8589934593, "Default", { DEV .. "/zotio" }) }, {}, IO)
	local stored = Places.read_memory(Places.memory_value(old))
	local fresh, cleaned = Places.derive({ session(12884901889, "Default", { HOME }) }, stored, IO)
	check("window reuse: the new Default has no stale project card", #fresh == 0, show(fresh))
	check("window reuse: the old session leaves the stored memory", next(cleaned) == nil)
	local restored = Places.derive({ session(8589934593, "Default", {}) }, stored, IO)
	check("window reopen or plugin reload: the same session id keeps its empty project's card", show(restored) == "zotio@8589934593:" .. DEV .. "/zotio", show(restored))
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
		{ ["7"] = { name = "x", project = "zotio", cwd = DEV .. "/zotio" } },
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
		["1"] = { name = "zotio", project = "zotio", cwd = DEV .. "/zotio" },
		["2"] = { name = "pim", project = "@pim", cwd = HOME .. "/@pim" },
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
	moved["1"] = { name = "zotio", project = "zotio", cwd = DEV .. "/zotio/web" }
	check("stored: the signature changes when a memo does", Places.signature(moved) ~= Places.signature(memory))
end

if failures > 0 then
	error(string.format("%d check(s) failed", failures))
end
print("all checks passed")
