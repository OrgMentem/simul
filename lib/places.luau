--!strict
-- The projects of Tern's own sessions (0.23.0; user, 2026-11-01: "what about
-- projects with no active agents? perhaps derive from tern's own session
-- list?"). The user names a Tern session after the project it holds, so each named
-- session gives the projects view a card, also while no agent runs in it: the
-- project's last closed session to resume and the plus for a new agent, which
-- then goes into that session.
--
-- A session's project comes from the directories of its shells and agents (not
-- its plugin blocks, the home folder or `/`), named as an agent's project is
-- (`simul.project`): first the project named like the session, then the one
-- the window remembers for the session when that one is named like it, then
-- the one most of its panes are in, then the remembered one. The window
-- remembers each session's project (`places_v1:<window>` in kv), so a session
-- whose last pane closed keeps its card. A session that never showed a pane
-- takes the folder named like it beside a known project's folder, when that
-- folder holds `.git` (`orbit-maps-www` beside `orbit-maps`). "Default" names no
-- folder, so it has no card.
--
-- Pure: the window passes in the sessions with their panes' directories and
-- the file checks.

local C = require("./contracts")

local Places = {}

local LIMIT = C.LIMIT

-- One named Tern session as the window lists it: the directories of its shells
-- and agents (panes in a tab, not plugin blocks), in tab order.
export type Session = { id: number, name: string, cwds: { string } }

-- A session's project as the window last found it, by session id. The
-- session's name is kept too, so a session whose id changed (a new daemon) is
-- found again by its name when no other session has that name.
export type Memo = { name: string, project: string, cwd: string }
export type Memory = { [string]: Memo }

export type Io = {
	home: string?, -- the home folder, which is never a project's
	-- The project a directory is in, and its place in the project's own folder
	-- when it is in a linked worktree or an ovnfs checkout (simul.repo).
	project: (cwd: string) -> (string, string?),
	folder: (dir: string) -> boolean, -- whether the directory is there
	repo: (dir: string) -> boolean, -- whether the directory holds `.git`
}

type Pick = { project: string, cwd: string }

-- A directory that can name a project: a full path that is not `/`, not the
-- home folder and not longer than LIMIT.place_path.
local function usable(cwd: string, home: string?): boolean
	return string.sub(cwd, 1, 1) == "/" and cwd ~= "/" and cwd ~= home and #cwd <= LIMIT.place_path
end

-- The project of `cwd` and its place in the project's own folder, when that is
-- there: with a worktree's or a checkout's own the project would have a second card.
local function project_at(cwd: string, io: Io): Pick
	local project, home = io.project(cwd)
	return { project = project, cwd = if home ~= nil and usable(home, io.home) and io.folder(home) then home else cwd }
end

-- A session's projects in the order first seen: how many of its panes are in
-- each, and the directory most of them are in (the first one on a tie).
type Group = { project: string, n: number, cwd: string, counts: { [string]: number } }

local function groups_of(session: Session, io: Io): { Group }
	local out: { Group } = {}
	local by: { [string]: Group } = {}
	for _, cwd in session.cwds do
		if usable(cwd, io.home) then
			local at = project_at(cwd, io)
			local project = at.project
			cwd = at.cwd
			if project ~= "" then
				local group = by[project]
				if group == nil then
					local made: Group = { project = project :: string, n = 0, cwd = cwd, counts = {} }
					group = made
					by[project] = made
					table.insert(out, made)
				end
				local found = group :: Group
				found.n += 1
				local count = (found.counts[cwd] or 0) + 1
				found.counts[cwd] = count
				if count > found.counts[found.cwd] then
					found.cwd = cwd
				end
			end
		end
	end
	return out
end

-- The folder a project's root sits in: the parent of the nearest folder up
-- from `cwd` that is named like the project. Nil for a root right under `/`.
local function parent_of_root(cwd: string, project: string): string?
	local parts = string.split(string.sub(cwd, 2), "/")
	for i = #parts, 2, -1 do
		if parts[i] == project then
			return "/" .. table.concat(parts, "/", 1, i - 1)
		end
	end
	return nil
end

-- The folder named like the session in one of `parents`, when it holds `.git`;
-- the first parent in sorted order wins.
local function guess(name: string, parents: { string }, io: Io): Pick?
	if name == "" or name == "." or name == ".." or string.find(name, "/", 1, true) ~= nil then
		return nil
	end
	for _, parent in parents do
		local dir = parent .. "/" .. name
		if usable(dir, io.home) and io.repo(dir) then
			return { project = io.project(dir), cwd = dir }
		end
	end
	return nil
end

-- Tern 0.9.20 sandbox, 2026-11-14: a fresh window starts with "Default";
-- New session produced random names ("silver yarrow", "falling kestrel").
-- Only the repeated default name can routinely match a closed window's
-- session when Tern reuses its window number. Preserve named-session recovery
-- across a daemon restart, but never adopt an old Default by name alone.
function Places.default_named(name: string): boolean
	return name == "Default"
end

-- The memo of a session: by its id, else the memo of one session no longer
-- listed that had the same name.
local function memo_of(session: Session, memory: Memory, listed: { [string]: boolean }): Memo?
	local memo = memory[tostring(session.id)]
	if memo ~= nil then
		return memo
	end
	if Places.default_named(session.name) then
		return nil
	end
	local found: Memo? = nil
	for id, other in memory do
		if not listed[id] and other.name == session.name then
			if found ~= nil then
				return nil
			end
			found = other
		end
	end
	return found
end

-- Each session's project, in session order, at most one card per project name
-- (the first session's), and the memory to keep: the project of each session
-- that has one now, at most LIMIT.places of them. A remembered project whose
-- folder is gone, and the memo of a session that is gone, are dropped.
function Places.derive(sessions: { Session }, memory: Memory, io: Io): ({ C.Place }, Memory)
	local listed: { [string]: boolean } = {}
	for _, session in sessions do
		listed[tostring(session.id)] = true
	end
	local groups: { { Group } } = {}
	local parents: { string } = {}
	local known: { [string]: boolean } = {}
	local function add_parent(cwd: string, project: string)
		local parent = parent_of_root(cwd, project)
		if parent ~= nil and not known[parent] then
			known[parent] = true
			table.insert(parents, parent)
		end
	end
	for i, session in sessions do
		groups[i] = groups_of(session, io)
		for _, group in groups[i] do
			add_parent(group.cwd, group.project)
		end
	end
	for _, memo in memory do
		add_parent(memo.cwd, memo.project)
	end
	table.sort(parents)

	local out: { C.Place } = {}
	local kept: Memory = {}
	local kept_n = 0
	local taken: { [string]: boolean } = {}
	for i, session in sessions do
		local name = string.lower(session.name)
		local memo = memo_of(session, memory, listed)
		local memo_there: boolean? = nil
		local function remembered(): boolean
			if memo_there == nil then
				memo_there = memo ~= nil and usable(memo.cwd, io.home) and io.folder(memo.cwd)
				if memo_there and memo ~= nil then
					-- A checkout remembered as its own project before it was its source's.
					local at = project_at(memo.cwd, io)
					if at.cwd ~= memo.cwd then memo = { name = memo.name, project = at.project, cwd = at.cwd } end
				end
			end
			return memo_there == true
		end
		local pick: Pick? = nil
		for _, group in groups[i] do
			if string.lower(group.project) == name then
				pick = { project = group.project, cwd = group.cwd }
				break
			end
		end
		if pick == nil and memo ~= nil and remembered() and string.lower(memo.project) == name then
			pick = { project = memo.project, cwd = memo.cwd }
		end
		if pick == nil then
			local best: Group? = nil
			for _, group in groups[i] do
				if best == nil or group.n > best.n then
					best = group
				end
			end
			if best ~= nil then
				pick = { project = best.project, cwd = best.cwd }
			end
		end
		if pick == nil and memo ~= nil and remembered() then
			pick = { project = memo.project, cwd = memo.cwd }
		end
		if pick == nil then
			pick = guess(session.name, parents, io)
		end
		if pick ~= nil and pick.project ~= "" and kept_n < LIMIT.places then
			kept_n += 1
			kept[tostring(session.id)] = { name = session.name, project = pick.project, cwd = pick.cwd }
			if not taken[pick.project] then
				taken[pick.project] = true
				table.insert(out, { name = pick.project, cwd = pick.cwd, session = session.id })
			end
		end
	end
	return out, kept
end

-- The memory a kv value holds; anything else is an empty memory.
function Places.read_memory(raw: any): Memory
	local out: Memory = {}
	if type(raw) ~= "table" or raw.schema ~= C.SCHEMA or type(raw.sessions) ~= "table" then
		return out
	end
	local n = 0
	for id, memo in raw.sessions do
		if
			n < LIMIT.places
			and type(id) == "string"
			and type(memo) == "table"
			and type(memo.name) == "string"
			and type(memo.project) == "string"
			and memo.project ~= ""
			and type(memo.cwd) == "string"
			and #memo.cwd <= LIMIT.place_path
		then
			n += 1
			out[id] = { name = memo.name, project = memo.project, cwd = memo.cwd }
		end
	end
	return out
end

-- The kv value of a memory.
function Places.memory_value(memory: Memory): { schema: number, sessions: Memory }
	return { schema = C.SCHEMA, sessions = memory }
end

-- One line per memo, sorted: equal memories give equal signatures, whatever
-- order a table walk takes, so the window stores a memory only when it changed.
function Places.signature(memory: Memory): string
	local lines: { string } = {}
	for id, memo in memory do
		table.insert(lines, table.concat({ id, memo.name, memo.project, memo.cwd }, "\1"))
	end
	table.sort(lines)
	return table.concat(lines, "\n")
end

return Places
