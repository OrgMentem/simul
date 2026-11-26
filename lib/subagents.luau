--!strict
-- The open card's subagents (user, 2026-11-05: "only task subagents? what
-- about other types?"). omp 18.16 writes every agent it starts beside the
-- session file, in the folder of the same name (Transcript.sub_dir):
--   <name>.jsonl, <name>.md          a `task` subagent, or one an eval cell
--                                    started (`agent()`, `workpool`); the .md
--                                    is its result, written when it is done
--   <parent>/<parent>.<name>.jsonl   a subagent's own subagent
--   <name>.jsonl                     a named `/tan` clone (no .md); its
--                                    parent records the path at dispatch.
--                                    Older clones used Tan-<hex id>.jsonl.
-- So the folder, not the `task` calls, says which agents there are. The
-- roster lists the folder with one `stat` process (`Subagents.ARGV`) and
-- reads the tail of a running one's file for its last tool call and whether
-- its turn ended. Pure: no `tern` here.

local C = require("./contracts")

local Subagents = {}

-- A file that changed within this many seconds counts as running even when
-- it began before the current turn (a background agent outlives the turn
-- that started it).
Subagents.RECENT_S = 180

-- Lists the session folder's agent files changed in the last `$2` minutes
-- with their change times, one `<mtime> <path>` line each, in one `find`
-- and one `stat`. A stat per file took 8.8 s on a folder of 1493 agent
-- files (the user's pixel-forge session, measured 2026-11-05); this takes 0.02 s
-- there, and old files never reach the block.
Subagents.ARGV_SCRIPT = [==[
[ -d "$1" ] || exit 0
if [ "$(uname)" = Darwin ]; then
  /usr/bin/find "$1" -maxdepth 2 -type f \( -name '*.jsonl' -o -name '*.md' \) ! -name '.*' -mmin "-$2" -exec stat -f '%m %N' {} +
else
  find "$1" -maxdepth 2 -type f \( -name '*.jsonl' -o -name '*.md' \) ! -name '.*' -mmin "-$2" -exec stat -c '%Y %n' {} +
fi
exit 0
]==]

-- The `find` argv for `dir`, for the files changed since `since` (epoch s).
function Subagents.argv(dir: string, since: number, now: number): { string }
	local minutes = math.max(1, math.ceil((now - since) / 60) + 1)
	return { "/bin/sh", "-c", Subagents.ARGV_SCRIPT, "sh", dir, string.format("%d", minutes) }
end

-- How far back the listing looks: the parent's turn, or RECENT_S for the
-- agents still at work after it.
function Subagents.since(started: number?, working: boolean, now: number): number
	local recent = now - Subagents.RECENT_S
	if working and started ~= nil and started < recent then
		return started
	end
	return recent
end

export type File = { path: string, mtime: number }

-- The stat lines as files, by path relative to `dir` (find prints them
-- under it).
function Subagents.parse_stat(stdout: string, dir: string?): { [string]: number }
	local out: { [string]: number } = {}
	local prefix = if dir ~= nil then dir .. "/" else nil
	for line in string.gmatch(stdout, "[^\n]+") do
		local mtime, path = string.match(line, "^(%d+) (.+)$")
		if mtime ~= nil and path ~= nil then
			if prefix ~= nil and string.sub(path, 1, #prefix) == prefix then
				path = string.sub(path, #prefix + 1)
			end
			out[path] = tonumber(mtime) :: number
		end
	end
	return out
end

-- A named tangent keeps the allocated name. Only old rows with no explicit
-- kind use the abbreviated hex id from the legacy filename.
function Subagents.label(path: string, agent: string?): (string, string)
	local base = string.match(path, "([^/]+)%.jsonl$") or path
	if agent == "tan" then
		return "tan", base
	end
	local id = if agent == nil then string.match(base, "^Tan%-(%x+)$") else nil
	if id ~= nil then
		return "tan", "tan " .. string.sub(id, -4)
	end
	if string.find(path, "/", 1, true) ~= nil then
		return "nested", (string.gsub(base, "%.", " › "))
	end
	return "agent", base
end

-- The feed owns current-process rows, including agents with no file yet.
-- Older-process history still uses the directory reader below.
function Subagents.feed_rows(value: any): { C.Subagent }
	local rows: { C.Subagent } = {}
	for _, sub in value.subagents do
		local agent = if sub.invocation ~= nil or (sub.depth or 0) > 0 then "agent" else sub.agent
		local kind, name = Subagents.label(sub.path or sub.id or sub.name or sub.agent or "starting", agent)
		table.insert(rows, {
			name = name,
			kind = kind,
			path = sub.path,
			state = if sub.state == "done" then "done" else "running",
			task = sub.task,
			tool = if sub.state ~= "done" then sub.tool else nil,
			started = sub.started_at or sub.spawned_at,
			ended = sub.ended_at,
		})
		if #rows >= C.LIMIT.subagents then
			break
		end
	end
	return rows
end

-- A turn from before bind can still own older-process agents. Eight rows
-- can mean the size guard cut the list, so that boundary needs a listing too.
function Subagents.feed_history(value: any): boolean
	return (value.turn.started_at ~= nil and value.turn.started_at < value.bound_at)
		or #value.subagents == 8
		or #value.subagents == 16
end

-- Feed rows win by path. A historical listing supplies only missing rows.
function Subagents.merge_feed(value: any, rows: { C.Subagent }, files: { [string]: number }): { C.Subagent }
	local out = Subagents.feed_rows(value)
	local seen: { [string]: boolean } = {}
	for _, row in out do
		if row.path ~= nil then
			seen[row.path] = true
		end
	end
	for _, row in rows do
		local path = row.path
		if #out >= C.LIMIT.subagents then
			break
		end
		if path ~= nil and not seen[path] and files[path] ~= nil then
			table.insert(out, row)
		end
	end
	return out
end

-- What the tails of subagent files read, by the file's full path: its last tool
-- call, whether its turn ended, and the record of its last tail (the file's
-- mtime then, and when the read began). The daemon lives for days, and every
-- subagent file of every card ever opened used to leave an entry for good, so
-- the map is bounded: past CACHE_CAP entries the least recently used go first.
-- Storing an entry and looking one up both count as using it. The cap is far
-- above any listing (the files of a card that changed in the last minutes), so
-- a card's own entries are used at every look and never pushed out by it.
export type Entry = {
	tool: C.Tool?,
	ended: boolean?,
	tailed: { mtime: number, at: number }?,
	used: number,
}
export type Cache = { entries: { [string]: Entry }, count: number, clock: number, cap: number }

Subagents.CACHE_CAP = 2000

function Subagents.cache(cap: number?): Cache
	return { entries = {}, count = 0, clock = 0, cap = math.max(1, cap or Subagents.CACHE_CAP) }
end

-- The entry of `path`, or nil. A lookup counts as use.
function Subagents.lookup(cache: Cache, path: string): Entry?
	local entry = cache.entries[path]
	if entry ~= nil then
		cache.clock += 1
		entry.used = cache.clock
	end
	return entry
end

-- The entry of `path`, made when there is none, and counted as used. A new one
-- over the cap pushes out the least recently used entries.
function Subagents.entry(cache: Cache, path: string): Entry
	local found = Subagents.lookup(cache, path)
	if found ~= nil then
		return found
	end
	cache.clock += 1
	local made: Entry = { used = cache.clock }
	cache.entries[path] = made
	cache.count += 1
	while cache.count > cache.cap do
		local oldest: string? = nil
		local oldest_used = math.huge
		for key, held in cache.entries do
			if held.used < oldest_used then
				oldest, oldest_used = key, held.used
			end
		end
		if oldest == nil then
			break
		end
		cache.entries[oldest] = nil
		cache.count -= 1
	end
	return made
end

-- Drops the record of the tails (the card went to another folder: every file is
-- read again) and keeps what they read. An entry that held only a record goes.
function Subagents.forget_reads(cache: Cache)
	for key, held in cache.entries do
		held.tailed = nil
		if held.tool == nil and held.ended == nil then
			cache.entries[key] = nil
			cache.count -= 1
		end
	end
end

-- The read of `path` failed: its record goes, so it is read again at the next
-- look. An entry that held only that record goes.
function Subagents.read_failed(cache: Cache, path: string)
	local held = cache.entries[path]
	if held ~= nil then
		held.tailed = nil
		if held.tool == nil and held.ended == nil then
			cache.entries[path] = nil
			cache.count -= 1
		end
	end
end

export type Look = {
	files: { [string]: number }, -- path -> mtime (parse_stat)
	now: number,
	started: number?, -- the parent's current turn began (Transcript.turn_start)
	working: boolean, -- the parent works now
	tasks: { [string]: string }?, -- name -> what a `task` call asked of it
	tans: { [string]: boolean }?, -- listed paths confirmed by the parent's dispatch
	ended: { [string]: boolean }?, -- path -> its turn ended (from its tail)
	tools: { [string]: C.Tool }?, -- path -> its last tool call (from its tail)
}

-- The rows: the agents of the parent's current turn (while it works) and any
-- agent whose file changed in the last RECENT_S. Running first, then the
-- newest; at most LIMIT.subagents. A row is done once its .md is as new as
-- its file, or its own turn ended.
function Subagents.rows(look: Look): { C.Subagent }
	type Pick = { row: C.Subagent, mtime: number, running: boolean, path: string }
	local picked: { Pick } = {}
	for path, mtime in look.files do
		if string.sub(path, -6) ~= ".jsonl" then
			continue
		end
		local stem = string.sub(path, 1, -7)
		local md = look.files[stem .. ".md"]
		local done = (md ~= nil and md >= mtime - 5) or (look.ended ~= nil and look.ended[path] == true)
		local recent = look.now - mtime <= Subagents.RECENT_S
		local this_turn = look.working and look.started ~= nil and mtime >= look.started
		if not (this_turn or (recent and not done)) then
			continue
		end
		local agent = if look.tans and look.tans[path] then "tan"
			elseif look.tasks and look.tasks[stem] ~= nil then "agent" else nil
		local kind, name = Subagents.label(path, agent)
		local row: C.Subagent = {
			name = name,
			kind = kind,
			path = path,
			state = if done then "done" else "running",
			task = if look.tasks ~= nil and kind == "agent" then look.tasks[name] else nil,
			tool = if not done and look.tools ~= nil then look.tools[path] else nil,
		}
		table.insert(picked, { row = row, mtime = mtime, running = not done, path = path })
	end
	table.sort(picked, function(a: Pick, b: Pick): boolean
		if a.running ~= b.running then
			return a.running
		end
		if a.mtime ~= b.mtime then
			return a.mtime > b.mtime
		end
		return a.path < b.path
	end)
	local out: { C.Subagent } = {}
	for i = 1, math.min(#picked, C.LIMIT.subagents) do
		table.insert(out, picked[i].row)
	end
	return out
end

return Subagents
