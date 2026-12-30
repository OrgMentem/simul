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
-- omp keeps its own files there too (Subagents.RESERVED): `changes.jsonl`,
-- its journal of every edit, is no agent. omp also adds `session_exit` to an
-- agent's file 420 s after its last reply (omp 19.4.9), so a file newer than
-- its .md is no sign that the agent runs again: only its tail says.
-- So the folder, not the `task` calls, says which agents there are. The
-- roster lists the folder with one `stat` process (`Subagents.ARGV`) and
-- reads the tail of one file per look for its last tool call and whether
-- its turn ended. Pure: no `tern` here.

local C = require("./contracts")

local Subagents = {}

-- A file that changed within this many seconds counts as running even when
-- it began before the current turn (a background agent outlives the turn
-- that started it).
Subagents.RECENT_S = 180

-- A finished row stays this long after its last reply, as the feed keeps one
-- (omp/simul-feed.ts LIMIT.sub_keep_s): a row that leaves the feed does not
-- come back from the folder.
Subagents.KEEP_S = 600

-- The names omp keeps for its own entries in the session folder, which no
-- agent can take (omp 19.4.9 RESERVED_AGENT_IDS).
Subagents.RESERVED = {
	changes = true,
	["btw-history"] = true,
	["annotation-drafts"] = true,
	mcp = true,
	["url-search"] = true,
} :: { [string]: boolean }

-- Whether `path` (relative to the session folder) is an agent's file:
-- `<name>.jsonl` that is not omp's own, or `<parent>/<parent>.<name>.jsonl`.
function Subagents.agent_file(path: string): boolean
	local top = string.match(path, "^([^/]+)%.jsonl$")
	if top ~= nil then
		return not Subagents.RESERVED[top]
	end
	local parent, base = string.match(path, "^([^/]+)/([^/]+)%.jsonl$")
	return parent ~= nil and base ~= nil and string.sub(base, 1, #parent + 1) == parent .. "."
end

-- Lists the session folder's agent files that changed in the last `$2`
-- minutes, one `<mtime> <path>` line each. Use `find` to keep old files out
-- of the block and batch the matching paths to avoid a `stat` per file.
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

function Subagents.label(path: string, agent: string?): (string, string)
	local base = string.match(path, "([^/]+)%.jsonl$") or path
	if agent == "tan" then
		return "tan", base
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
			id = sub.id,
			job = sub.job,
			kind = kind,
			path = sub.path,
			state = if sub.state == "done" then "done" else "running",
			task = sub.task,
			tool = if sub.state ~= "done" then sub.tool else nil,
			started = sub.started_at or sub.spawned_at,
			ended = sub.ended_at,
		})
	end
	return rows
end

-- Whether `job` runs the subagent `sub` (a row of ours or of the feed). omp
-- lists each `task` as a job too: the job's `agent`, else its own id, is the
-- subagent's registry id, which names its file. A `/tan` job has an id of its
-- own (`bg_2`), and a row with no session yet names its job.
function Subagents.runs(job: C.Job, sub: any): boolean
	if job.kind ~= "task" then return false end
	local id = job.agent or job.id
	return sub.id == id or sub.job == job.id or (sub.id == nil and sub.job == nil and sub.name == id)
end

-- The row of the subagent that `job` runs, if the list has it.
function Subagents.of(subs: { any }?, job: C.Job): any?
	for _, sub in subs or {} do
		if Subagents.runs(job, sub) then return sub end
	end
	return nil
end

-- What the writer's lists leave out (omp/FEED.md §4.6, §4.7): its counts of
-- live subagents and running jobs that are no `task`, or, from a writer with
-- no count, whether a list that is full of running rows may have been cut.
function Subagents.cut(value: any): C.SubCut
	local rows = value.subagents or {}
	local maybe: boolean? = nil
	if value.subagents_live == nil and (#rows == 8 or #rows >= 16) then
		maybe = true
		for _, row in rows do
			if row.state == "done" then
				maybe = nil
			end
		end
	end
	return { live = value.subagents_live, other = value.jobs_other, maybe = maybe }
end

-- The live subagents and running jobs that the lists do not show: `agents`
-- and `jobs` of them, and `*_plus` when there may be more than that. When
-- subagents are missing, a running `task` job with no row is one of them, not
-- a job (`hide`).
export type Unlisted = { agents: number, jobs: number, agents_plus: boolean, jobs_plus: boolean, hide: boolean }
function Subagents.unlisted(subs: { C.Subagent }?, jobs: { C.Job }?, cut: C.SubCut?): Unlisted
	local out = { agents = 0, jobs = 0, agents_plus = false, jobs_plus = false, hide = false }
	if cut == nil then
		return out
	end
	local live, orphans, other, running = 0, 0, 0, 0
	for _, sub in subs or {} do
		if sub.state == "running" then
			live += 1
		end
	end
	for _, job in jobs or {} do
		if job.status ~= "running" then
			continue
		end
		running += 1
		if job.kind ~= "task" then
			other += 1
		elseif Subagents.of(subs, job) == nil then
			orphans += 1
		end
	end
	if cut.live ~= nil then
		out.agents = math.max(0, cut.live - live)
		out.hide = out.agents > 0
	elseif cut.maybe then
		out.agents, out.agents_plus, out.hide = orphans, true, true
	end
	if cut.other ~= nil then
		out.jobs = math.max(0, cut.other - other)
	else
		out.jobs_plus = running >= C.LIMIT.jobs
	end
	return out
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
	-- With every live row of this omp in the feed and no older process's turn,
	-- a folder row that says it runs has an old read: the feed dropped it done.
	local live = 0
	for _, row in out do
		if row.state == "running" then
			live += 1
		end
	end
	local whole = value.subagents_live == live and not (value.turn.started_at ~= nil and value.turn.started_at < value.bound_at)
	for _, row in rows do
		local path = row.path
		if path ~= nil and not seen[path] and files[path] ~= nil and not (whole and row.state == "running") then
			table.insert(out, row)
		end
	end
	return out
end

-- What the tails of subagent files read, by the file's full path: its last tool
-- call, whether its turn ended and when, whether a tail was read at all, and the
-- record of its last tail (the file's mtime then, and when the read began). The
-- daemon lives for days, and every subagent file of every card ever opened used
-- to leave an entry for good, so the map is bounded: past CACHE_CAP entries the
-- least recently used go first. Storing an entry and looking one up both count
-- as using it. The cap is far above any listing (the files of a card that
-- changed in the turn), so a card's own entries are used at every look and
-- never pushed out by it.
export type Entry = {
	tool: C.Tool?,
	ended: boolean?,
	end_at: number?, -- its last reply (epoch s), once its turn ended
	read: boolean?, -- a tail was read: tool, ended and end_at say what it showed
	tailed: { mtime: number, at: number }?,
	-- In the map by session folder (roster.luau look_subs), its `stat` listing:
	files: { [string]: number }?,
	listing: boolean?, -- one runs
	listed_at: number?, -- when the last one began (`tern.now()`)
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

-- The read of `path` failed: its record goes, so it is read again at the next
-- look. An entry that held only that record goes.
function Subagents.read_failed(cache: Cache, path: string)
	local held = cache.entries[path]
	if held ~= nil then
		held.tailed = nil
		if not held.read then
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
	reads: { [string]: Entry }?, -- path -> what its tail read (Subagents.lookup)
}

-- A file whose tail is due: never read (its state is not known), or changed
-- since its last read.
export type Due = { path: string, mtime: number }

-- The rows: the agents of the parent's current turn (while it works) and any
-- agent whose file changed in the last RECENT_S. Running first, then the
-- newest; all of them, as the card draws what fits. A row is done once its .md is as new as its
-- file, or its tail says its turn ended; a done row stays KEEP_S after its last
-- reply (the .md's time when the tail held no reply, else the file's). A file
-- whose state no tail has read yet shows no row: it is due, with the files
-- that changed since their read (the second result: the unread first, each
-- part newest first), so a row never shows a guess.
function Subagents.rows(look: Look): ({ C.Subagent }, { Due })
	type Pick = { row: C.Subagent, at: number, running: boolean, path: string }
	local picked: { Pick } = {}
	local unknown: { Due }, changed: { Due } = {}, {}
	for path, mtime in look.files do
		if string.sub(path, -6) ~= ".jsonl" or not Subagents.agent_file(path) then
			continue
		end
		local recent = look.now - mtime <= Subagents.RECENT_S
		local this_turn = look.working and look.started ~= nil and mtime >= look.started
		if not (this_turn or recent) then
			continue
		end
		local md = look.files[string.sub(path, 1, -7) .. ".md"]
		local by_md = md ~= nil and md >= mtime - 5
		local held = if look.reads ~= nil then look.reads[path] else nil
		local read = held ~= nil and held.read == true
		if not read and not by_md then
			table.insert(unknown, { path = path, mtime = mtime })
			continue
		end
		local tailed = if held ~= nil then held.tailed else nil
		if read and (tailed == nil or tailed.mtime ~= mtime or tailed.at <= mtime + 1) then
			table.insert(changed, { path = path, mtime = mtime })
		end
		local ended_read = read and held ~= nil and held.ended == true
		local done = by_md or ended_read
		local end_at = if ended_read and held ~= nil and held.end_at ~= nil then held.end_at elseif md ~= nil then md else mtime
		if done and (not this_turn or look.now - end_at > Subagents.KEEP_S) then
			continue
		end
		local agent = if look.tans and look.tans[path] then "tan" else nil
		local kind, name = Subagents.label(path, agent)
		local row: C.Subagent = {
			name = name,
			kind = kind,
			path = path,
			state = if done then "done" else "running",
			task = if look.tasks ~= nil and kind == "agent" then look.tasks[name] else nil,
			tool = if not done and held ~= nil then held.tool else nil,
			ended = if done then end_at else nil,
		}
		table.insert(picked, { row = row, at = if done then end_at else mtime, running = not done, path = path })
	end
	table.sort(picked, function(a: Pick, b: Pick): boolean
		if a.running ~= b.running then
			return a.running
		end
		if a.at ~= b.at then
			return a.at > b.at
		end
		return a.path < b.path
	end)
	local out: { C.Subagent } = {}
	for _, pick in picked do
		table.insert(out, pick.row)
	end
	local function newest(a: Due, b: Due): boolean
		if a.mtime ~= b.mtime then
			return a.mtime > b.mtime
		end
		return a.path < b.path
	end
	table.sort(unknown, newest)
	table.sort(changed, newest)
	table.move(changed, 1, #changed, #unknown + 1, unknown)
	return out, unknown
end

return Subagents
