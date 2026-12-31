--!strict
-- Every closed omp session, for find (0.134.0; user, 2026-11-16: "can Simul
-- find tool also search closed sessions? ... with a toggle ... no new rows of
-- vertical space allowed on mobile"). The past-session look (lib/past.luau)
-- reads the 10 newest sessions of each project a roster shows; this index
-- holds every session file in omp's sessions folder, any age, any folder,
-- with its title, folder and first prompt, so find matches all of them.
--
-- The host half keeps it (host.luau, "Closed sessions"); the rosters share the
-- host VM and read it here. Two scripts:
--   STAT_SCRIPT  every `*.jsonl` one level under the sessions folder with its
--                modification time (2,844 files: 27 ms, 2026-11-16)
--   READ_SCRIPT  for the files on stdin: the first two lines (omp's title slot
--                and the session header, with `cwd`) and the first user
--                message's text (`grep -m 1`: a memory recall can put it past
--                the first 16 KB, as for 10% of the files on 2026-11-16)
-- A stat runs every STAT_S, and at once when a roster opens find and the last
-- one is older than WANT_S; new and changed files are read in batches of
-- BATCH, so the first build of a large folder spreads over several ticks.
-- The index is stored in a cache file (`file`), so a reload reads only what
-- changed since. The fixture gives its own sessions and reads nothing.

local C = require("./contracts")
local Past = require("./past")
local Probe = require("./probe")

local Archive = {}

Archive.STAT_S = 300
Archive.WANT_S = 60
Archive.BATCH = 300
Archive.PROMPT = 400 -- bytes of the first prompt read (and matched)
Archive.TIMEOUT_MS = 30000

export type Entry = C.ClosedSession

-- A failed listing exits 1, so the index keeps what it has; a file gone
-- between the listing and its stat is simply left out.
Archive.STAT_SCRIPT = [==[
PATH=/usr/bin:/bin
set -f
dir=$1; os=$2
[ -d "$dir" ] || exit 0
list=$(find "$dir" -mindepth 2 -maxdepth 2 -type f -name '*.jsonl') || exit 1
[ -n "$list" ] || exit 0
if [ "$os" = macos ]; then
  printf '%s\n' "$list" | tr '\n' '\0' | xargs -0 stat -f '%m %N' 2>/dev/null
else
  printf '%s\n' "$list" | tr '\n' '\0' | xargs -0 stat -c '%Y %n' 2>/dev/null
fi
exit 0
]==]

-- Per file: its marker, its first lines and first prompt, then `K` when the
-- reads worked; a file that could not be read has no `K` and is read again
-- after the next stat.
Archive.READ_SCRIPT = [==[
PATH=/usr/bin:/bin
LC_ALL=C
export LC_ALL
set -f
textb=$1
text='"(content|text)":"([^"\\]|\\.)*"?'
while IFS= read -r f; do
  printf '@@@ idx %s\n' "$f"
  [ -f "$f" ] && [ -r "$f" ] || continue
  head -c 4096 -- "$f" | head -n 2 | grep '^{'
  printf 'A %s\n' "$(grep -m 1 -F '"role":"user"' -- "$f" | head -c $((textb + 4096)) | grep -oE "$text" | head -n 1 | head -c "$textb")"
  [ -f "$f" ] && printf 'K\n'
done
exit 0
]==]

-- State -------------------------------------------------------------------------

local entries: { [string]: Entry } = {}
local sorted: { Entry }? = nil -- newest first; nil when it must be built again
local pending: { [string]: number } = {} -- file -> modification time to read
-- Files read with nothing to show (no title, no message), by the
-- modification time read: not read again until it changes.
local blank: { [string]: number } = {}
local live: { [string]: boolean } = {} -- base names of the files panes write
local stat_at = -math.huge
local wanted = false
local revision = 0 -- views cache on it: entries or `live` changed
local content = 0 -- the cache file stores it: entries changed

local function name_of(path: string): string
	return string.match(path, "([^/]+)/*$") or path
end

local function make(file: string, at: number, cwd: string, title: string, prompt: string?): Entry
	local hay = string.lower(title .. "\n" .. (prompt or "") .. "\n" .. cwd)
	return { file = file, at = at, cwd = cwd, title = title, prompt = prompt, hay = hay }
end

local function changed()
	sorted = nil
	revision += 1
	content += 1
end

-- A change count: views cache on it.
function Archive.revision(): number
	return revision
end

-- Every entry, newest first.
function Archive.list(): { Entry }
	if sorted == nil then
		local out: { Entry } = {}
		for _, entry in entries do
			table.insert(out, entry)
		end
		table.sort(out, function(a: Entry, b: Entry): boolean
			if a.at ~= b.at then return a.at > b.at end
			return a.file < b.file
		end)
		sorted = out
	end
	return sorted :: { Entry }
end

function Archive.lookup(file: string): Entry?
	return entries[file]
end

-- The folders the sessions ran in, each once (the spheres need them).
local folders_memo: { rev: number, out: { string } }? = nil
function Archive.folders(): { string }
	if folders_memo ~= nil and folders_memo.rev == revision then
		return folders_memo.out
	end
	local seen: { [string]: boolean } = {}
	local out: { string } = {}
	for _, entry in entries do
		if entry.cwd ~= "" and not seen[entry.cwd] then
			seen[entry.cwd] = true
			table.insert(out, entry.cwd)
		end
	end
	table.sort(out)
	folders_memo = { rev = revision, out = out }
	return out
end

-- The sessions of each folder, newest first, as the past look's lists hold
-- them, each with its file's base name (`live` is by name): one pass per
-- revision. An entry's session and name are made once (`made`, by entry: a
-- changed file gets a new entry).
type Indexed = { sessions: { C.PastSession }, names: { string } }
type Made = { session: C.PastSession, name: string }
local made: { [Entry]: Made } = setmetatable({}, { __mode = "k" }) :: any
local by_cwd_memo: { rev: number, out: { [string]: Indexed } }? = nil
local function by_cwd(): { [string]: Indexed }
	if by_cwd_memo ~= nil and by_cwd_memo.rev == content then
		return by_cwd_memo.out
	end
	local out: { [string]: Indexed } = {}
	for _, entry in Archive.list() do
		if entry.cwd ~= "" then
			local cwd = Probe.canon(entry.cwd)
			local folder = out[cwd]
			if folder == nil then
				folder = { sessions = {}, names = {} }
				out[cwd] = folder
			end
			local m = made[entry]
			if m == nil then
				m = { session = { file = entry.file, title = entry.title, at = entry.at }, name = name_of(entry.file) }
				made[entry] = m
			end
			table.insert(folder.sessions, m.session)
			table.insert(folder.names, m.name)
		end
	end
	by_cwd_memo = { rev = content, out = out }
	return out
end

local function newer(a: C.PastSession, b: C.PastSession): boolean
	if a.at ~= b.at then return a.at > b.at end
	return a.file < b.file
end

-- Each folder's whole history: the past look's sessions (lib/past.luau reads
-- only the LIMIT.past newest of a folder) and every other closed session the
-- index holds for that folder, newest first. Live and claimed files are left
-- out, as the look leaves them out. A project card counts its older sessions
-- from this, and the session explorer lists them all. Kept by input table
-- (weak: the host and each roster pass their own) until either store changes.
-- Both lists come newest first, so they merge in one pass; a look's list out
-- of that order is sorted with the rest, as before.
type Full = { rev: number, past_rev: number, out: { [string]: { C.PastSession } } }
local full_memo: { [any]: Full } = setmetatable({}, { __mode = "k" }) :: any
function Archive.histories(past: { [string]: { C.PastSession } }, now: number): { [string]: { C.PastSession } }
	local past_rev = Past.rev()
	local memo = full_memo[past]
	if memo ~= nil and memo.rev == revision and memo.past_rev == past_rev then
		return memo.out
	end
	local index = by_cwd()
	local out: { [string]: { C.PastSession } } = {}
	for dir, sessions in past do
		local more = index[Probe.canon(dir)]
		if more == nil then
			out[dir] = sessions
			continue
		end
		local seen: { [string]: boolean } = {}
		local ordered = true
		for i, s in sessions do
			seen[s.file] = true
			if i > 1 and newer(s, sessions[i - 1]) then ordered = false end
		end
		local list: { C.PastSession } = table.create(#sessions + #more.sessions)
		local i = 1
		for j, entry in more.sessions do
			if seen[entry.file] or live[more.names[j]] or Past.claimed(entry.file, now) then continue end
			while ordered and i <= #sessions and newer(sessions[i], entry) do
				table.insert(list, sessions[i])
				i += 1
			end
			table.insert(list, entry)
		end
		if #list == 0 then
			out[dir] = sessions
			continue
		end
		for k = i, #sessions do table.insert(list, sessions[k]) end
		if not ordered then table.sort(list, newer) end
		out[dir] = list
	end
	full_memo[past] = { rev = revision, past_rev = past_rev, out = out }
	return out
end

-- The files the panes write now (the past look's `live`): never closed. A
-- changed set is a new revision: the histories and views that left the old
-- live files out (or kept a file that is live now) are made again.
function Archive.live(paths: { string })
	local names: { [string]: boolean } = {}
	local count, same = 0, true
	for _, path in paths do
		local name = name_of(path)
		if not names[name] then
			names[name] = true
			count += 1
			if not live[name] then same = false end
		end
	end
	if same then
		for _ in live do
			count -= 1
		end
		same = count == 0
	end
	if not same then
		live = names
		Past.live(live)
		revision += 1
	end
end

function Archive.is_live(file: string): boolean
	return live[name_of(file)] == true
end

-- The search ----------------------------------------------------------------

-- Every closed session whose title, first prompt or folder holds each word,
-- newest first; `keep(cwd)` says whether the folder is in view (nil: all).
-- Live and claimed (being resumed) files are left out.
function Archive.matches(words: { string }, now: number, keep: ((string) -> boolean)?, labels: { [string]: string }?, place_key: ((string) -> string)?): { Entry }
	local out: { Entry } = {}
	if #words == 0 then
		return out
	end
	for _, entry in Archive.list() do
		local hit = true
		local label = if labels then labels[if place_key then place_key(entry.cwd) else entry.cwd] else nil
		for _, word in words do
			if not string.find(entry.hay, word, 1, true) and not (label and string.find(label, word, 1, true)) then
				hit = false
				break
			end
		end
		if hit and not Archive.is_live(entry.file) and not Past.claimed(entry.file, now)
			and (keep == nil or keep(entry.cwd)) then
			table.insert(out, entry)
		end
	end
	return out
end

-- Looks ---------------------------------------------------------------------------

-- A roster opened find: a stat soon, if the last is older than WANT_S.
function Archive.want()
	wanted = true
end

-- Whether a stat is due at `now`.
function Archive.stat_due(now: number): boolean
	return now - stat_at >= Archive.STAT_S or (wanted and now - stat_at >= Archive.WANT_S)
end

function Archive.stat_argv(dir: string, os: string): { string }
	return { "/bin/sh", "-c", Archive.STAT_SCRIPT, "sh", dir, os }
end

-- The stat script's output: files gone leave, new and changed ones wait to be
-- read. True when the index changed.
function Archive.apply_stat(out: string, now: number): boolean
	stat_at, wanted = now, false
	local seen: { [string]: boolean } = {}
	for line in string.gmatch(out, "[^\n]+") do
		local m, path = string.match(line, "^(%d+) (.+%.jsonl)$")
		local at = tonumber(m)
		if at ~= nil and path ~= nil then
			seen[path] = true
			local entry = entries[path]
			if (entry == nil or entry.at ~= at) and blank[path] ~= at then
				pending[path] = at
			end
		end
	end
	local gone = false
	for file in entries do
		if not seen[file] then
			entries[file] = nil
			gone = true
		end
	end
	for file in pending do
		if not seen[file] then pending[file] = nil end
	end
	for file in blank do
		if not seen[file] then blank[file] = nil end
	end
	if gone then changed() end
	return gone
end

-- The next files to read (at most BATCH, newest first), or nil.
function Archive.batch(): { string }?
	local files: { string } = {}
	for file in pending do
		table.insert(files, file)
	end
	if #files == 0 then
		return nil
	end
	table.sort(files, function(a: string, b: string): boolean
		if pending[a] ~= pending[b] then return pending[a] > pending[b] end
		return a < b
	end)
	if #files > Archive.BATCH then
		files = table.move(files, 1, Archive.BATCH, 1, {})
	end
	return files
end

function Archive.read_argv(): { string }
	return { "/bin/sh", "-c", Archive.READ_SCRIPT, "sh", tostring(Archive.PROMPT) }
end

-- The read script's output for `files`: their entries. A file with no title
-- and no user message (an empty session: omp's picker leaves it out too) has
-- none. A file read whole (`K`) leaves the queue; one that could not be read
-- leaves it too and keeps what the index had, so the next stat asks again.
function Archive.apply_read(out: string, files: { string }, decode: (string) -> any)
	local file: string? = nil
	local lines: { string } = {}
	local prompt: string? = nil
	local read = false
	local function flush()
		local at = if file ~= nil then pending[file] else nil
		if file ~= nil and at ~= nil and read then
			local cwd = ""
			for _, line in lines do
				local ok, value = pcall(decode, line)
				if ok and type(value) == "table" and value.type == "session" and type(value.cwd) == "string" then
					cwd = value.cwd
				end
			end
			local title = Past.title(lines, decode) or (if prompt ~= nil then Past.clean(prompt) else nil)
			if title ~= nil then
				entries[file] = make(file, at, cwd, title, prompt)
				blank[file] = nil
			else
				entries[file] = nil
				blank[file] = at
			end
		end
		file, lines, prompt, read = nil, {}, nil, false
	end
	for line in string.gmatch(out, "([^\n]*)\n?") do
		local path = string.match(line, "^@@@ idx (.+)$")
		if path ~= nil then
			flush()
			file = path
		elseif file ~= nil and line == "K" then
			read = true
		elseif file ~= nil and string.sub(line, 1, 2) == "A " then
			local body = string.match(line, '^A "content":"(.*)$') or string.match(line, '^A "text":"(.*)$')
			local text = if body ~= nil then Past.json_text(body, decode) else nil
			-- One line: the search and the rows show it whole.
			prompt = if text ~= nil then (string.gsub(text, "%s+", " ")) else nil
		elseif file ~= nil and string.sub(line, 1, 1) == "{" then
			table.insert(lines, line)
		end
	end
	flush()
	for _, f in files do
		pending[f] = nil
	end
	changed()
end

-- Whether files still wait to be read.
function Archive.reading(): boolean
	return next(pending) ~= nil
end

-- The cache file --------------------------------------------------------------------

-- The index as the cache file holds it.
function Archive.encode(encode: (any) -> string): string
	local rows: { any } = {}
	for _, entry in Archive.list() do
		table.insert(rows, { entry.file, entry.at, entry.cwd, entry.title, entry.prompt or "" })
	end
	local empty: { any } = {}
	for file, at in blank do
		table.insert(empty, { file, at })
	end
	return encode({ v = 1, rows = rows, blank = empty })
end

-- Takes a cache file's index (any other value is ignored); the next stat reads
-- only what changed since.
function Archive.decode(text: string, decode: (string) -> any)
	local ok, value = pcall(decode, text)
	if not ok or type(value) ~= "table" or value.v ~= 1 or type(value.rows) ~= "table" then
		return
	end
	for _, row in value.rows do
		if type(row) == "table" and type(row[1]) == "string" and type(row[2]) == "number"
			and type(row[3]) == "string" and type(row[4]) == "string" and row[4] ~= "" then
			local prompt = if type(row[5]) == "string" and row[5] ~= "" then row[5] else nil
			entries[row[1]] = make(row[1], row[2], row[3], row[4], prompt)
		end
	end
	for _, row in if type(value.blank) == "table" then value.blank else {} do
		if type(row) == "table" and type(row[1]) == "string" and type(row[2]) == "number" then
			blank[row[1]] = row[2]
		end
	end
	changed()
end

-- The fixture's sessions (prototype/fixture.luau `archive`), in place of a look.
function Archive.set(rows: { { file: string, at: number, cwd: string, title: string, prompt: string? } })
	entries = {}
	for _, row in rows do
		entries[row.file] = make(row.file, row.at, row.cwd, row.title, row.prompt)
	end
	changed()
end

-- The host half's driver ---------------------------------------------------------

-- The cache file: beside the plugin's kv in a Tern config folder named by
-- TERN_CONFIG_DIR (a sandbox), else the user cache folder.
function Archive.cache_path(getenv: (string) -> string?, home: string, os: string): string
	local config = getenv("TERN_CONFIG_DIR")
	if config ~= nil and config ~= "" then
		return config .. "/plugin-data/simul/closed-sessions.json"
	end
	if os == "macos" then
		return home .. "/Library/Caches/simul/closed-sessions.json"
	end
	local xdg = getenv("XDG_CACHE_HOME")
	return (if xdg ~= nil and xdg ~= "" then xdg else home .. "/.cache") .. "/simul/closed-sessions.json"
end

local busy = false
local loaded = false
local saved = -1

-- One step of the host half's tick: load the cache file once, then a stat
-- when one is due, else a batch of reads while files wait, else store the
-- cache file when the index changed since it was last stored. One process at
-- a time. `api` is the host's `tern`; `warn(key, ...)` logs once per key.
function Archive.step(api: any, dir: string, home: string, now: number, warn: (string, ...any) -> ())
	if busy then
		return
	end
	local path = Archive.cache_path(api.getenv, home, api.runtime.os)
	if not loaded then
		loaded = true
		local ok, text = pcall(api.fs.read, path, 64 * 1024 * 1024)
		if ok and type(text) == "string" then
			Archive.decode(text, api.json.decode)
			saved = content
		end
	end
	-- `fail` runs when the script fails: the next stat tries again.
	local function run(argv: { string }, stdin: string?, apply: (out: string) -> (), fail: () -> ())
		busy = true
		local started, err = pcall(api.process.run, argv, { stdin = stdin, timeout_ms = Archive.TIMEOUT_MS }, function(result: any)
			busy = false
			if result.status ~= 0 then
				fail()
				warn("archive", "cannot list the closed sessions", result.status, result.stderr)
				return
			end
			local ok, failure = pcall(apply, result.stdout)
			if not ok then
				warn("archive-read", "cannot read the closed sessions", tostring(failure))
			end
		end)
		if not started then
			busy = false
			fail()
			warn("archive-spawn", "cannot run /bin/sh", tostring(err))
		end
	end
	if Archive.stat_due(now) then
		run(Archive.stat_argv(dir, api.runtime.os), nil, function(out: string)
			Archive.apply_stat(out, now)
		end, function()
			stat_at, wanted = now, false
		end)
		return
	end
	local files = Archive.batch()
	if files ~= nil then
		run(Archive.read_argv(), table.concat(files, "\n") .. "\n", function(out: string)
			Archive.apply_read(out, files :: { string }, api.json.decode)
		end, function()
			for _, f in files :: { string } do
				pending[f] = nil
			end
		end)
		return
	end
	if saved ~= content then
		saved = content
		local ok, failure = pcall(function()
			local folder = string.match(path, "^(.*)/[^/]+$")
			if folder ~= nil then api.fs.mkdir(folder) end
			api.fs.write(path, Archive.encode(api.json.encode))
		end)
		if not ok then
			warn("archive-write", "cannot store the closed sessions", tostring(failure))
		end
	end
end

-- Tests start clean.
function Archive.reset()
	entries, sorted, pending, live, blank = {}, nil, {}, {}, {}
	Past.live(live)
	stat_at, wanted = -math.huge, false
	revision += 1
	content += 1
end

return Archive
