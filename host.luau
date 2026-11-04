--!strict
-- Agent Radar, host half. It runs in the session daemon, so it keeps working
-- whichever windows are open or awake. Two jobs:
--
-- 1. Cache state. It finds the omp transcript of each agent pane, reads the tail
--    of the file for the last request, its measured cache lifetime and any reset
--    since (`cache.observe`), and stores the result in `tern.kv` (`cache`) for the
--    windows, which turn it into a state per agent.
-- 2. The export's watchdog. The window that holds the export lease keeps
--    `attention.json` current. When the lease goes stale and no window is left,
--    this half marks the file stale, so the SketchyBar item hides.
-- 3. omp versions. For each omp pane, `tern process` names the omp process,
--    its command line and the shell it runs in; Tern's managed omp names each
--    build's executable by its version. With the newest omp's own
--    `omp --version`, that goes to `tern.kv` (`versions`): the roster shows an
--    agent that runs an older omp, and a window restarts it from there.
-- 4. Turn facts. One bounded reader process per changed transcript
--    (`lib/transcript.luau`) gives its new candidate lines; the facts folded
--    from them (to-do progress, the last tool, handoffs between agents, an open
--    question, the finished turn) go to `tern.kv` (`turns_v2`). A finished turn
--    gets its reason from `tools/judge.sh`, else from phrase rules
--    (`lib/reasons.luau`).
-- 5. Past sessions. For the project directories the rosters show, the omp
--    sessions of each directory's folder that no pane writes, newest first
--    (`lib/past.luau`): the last line of each project card and its older ones.
--    Kept in memory for the roster (it shares this VM) and in `tern.kv`
--    (`past`), so a reload shows them at once.
--
-- Which transcript is whose. Tern knows: `tern inspect --json` lists, per pane,
-- the session file an omp agent writes (`omp_session_file`). That is the exact
-- link ("exact"). When Tern names none for an omp agent the window told this half
-- about (`omp` in `tern.kv`), the newest transcript of the pane's directory
-- counts for an agent that is alone in its directory ("cwd"); two agents in one
-- directory that Tern cannot tell apart are "ambiguous", and a window shows that
-- agent's cache as unknown.
--
-- Pane ids. `tern.pane.list`, `tern inspect` and the windows all give a pane
-- the same id, so this half keys what it stores by it.
--
-- Cost: one `tern inspect --json` every ten seconds (about 90 ms), one `sh`
-- per two seconds that runs `stat` on each linked transcript and `tail` on the
-- ones that changed, and one `sh` every fifteen seconds that runs
-- `omp --version` and `tern process` per omp pane (about 40 ms each). Nothing
-- here runs in a window.
--
-- Turn facts add one `sh` per changed transcript (2 s at most), one at a time,
-- and one judge call per finished turn. Past sessions add one `sh` when the
-- directories or the panes' session files change, and once a minute; it runs
-- `stat` and `head` on at most LIMIT.past files per directory.

-- The roster block draws what a window lists, on every platform.
require("./roster")
-- The isolated prototype starts no real backend: no inspect, no real panes, no
-- judge unless asked. Its performance scenario (`fixture.files()`) runs only
-- the turn extractor, over synthetic transcripts (end of this file).
local fixture = require("./prototype/fixture")

if tern.runtime.os == "windows" and not fixture.enabled then
	return
end

local Contracts = require("./lib/contracts")
local Reasons = require("./lib/reasons")
local Transcript = require("./lib/transcript")
local cache = require("./cache")
local Past = require("./lib/past")
local Layers = require("./lib/layers")
local publish = require("./publish")
local radar = require("./radar")

local TICK_MS = 2000
local INSPECT_MS = 10000
-- `tern inspect` answers in about 90 ms; one that has not answered by then is
-- stopped, so a hung call cannot hold back every later look.
local INSPECT_TIMEOUT_MS = 5000
local WATCH_EVERY = 3
-- How many relevant transcript lines are decoded per read, and how many bytes
-- of tail are read: a transcript line can be large, so a tail that holds no
-- complete turn is read again with the next size.
local KEEP = 40
local TAIL_BYTES = { 256 * 1024, 1024 * 1024, 4 * 1024 * 1024 }
local TAIL_TIMEOUT_MS = 4000
-- The most one tail callback spends applying what it read, in milliseconds.
local TAIL_BUDGET_MS = 20
local VERSIONS_MS = 15000
local VERSIONS_TIMEOUT_MS = 10000
local HOME = tern.getenv("HOME") or ""
local OMP_KEY = "omp"
local VERSIONS_KEY = "versions"
-- A window sets this to `os.time()` after a restart, for a fresh look at once.
local VERSIONS_REQUEST_KEY = "versions_request"
-- The background look (the omp agents in the sessions of closed windows) runs
-- every BACKGROUND_MS, at once when a window opens or closes, and when a
-- window asks (`background_request`, after it brought one here or closed
-- one). Tern names a closed window's key nowhere, so the look probes keys:
-- from 2 to BACKGROUND_KEYS and BACKGROUND_PAST past the highest one seen.
-- One probe is one `tern inspect` (about 13 ms on the user's Mac, 2026-11-04).
local BACKGROUND_MS = 30000
local BACKGROUND_TIMEOUT_MS = 10000
local BACKGROUND_KEYS = 12
local BACKGROUND_PAST = 4
local BACKGROUND_KEY = "background"
local BACKGROUND_REQUEST_KEY = "background_request"
-- The daemon's PATH is short: look for the CLI where the app and its link live.
local TERN_PATHS = {
	"/Applications/Tern.app/Contents/MacOS/tern",
	HOME .. "/.local/bin/tern",
	"/opt/homebrew/bin/tern",
	"/usr/local/bin/tern",
	"/usr/bin/tern",
}

-- The tail read. Arguments, per transcript: pane, path, size and mtime last read
-- ("-" when none) and how many bytes of tail to read. Prints, per transcript,
-- "@@ <pane> same" when the size and mtime did not change, "@@ <pane> gone" when
-- it cannot be read, else "@@ <pane> <size> <mtime> <bytes>", then that many
-- bytes of tail and a newline.
local TAIL_SCRIPT = [==[
PATH=/usr/bin:/bin
tmp=$(mktemp) || exit 1
trap 'rm -f "$tmp"' EXIT
os=$(uname)
while [ $# -ge 5 ]; do
  pane=$1; path=$2; seen_size=$3; seen_mtime=$4; bytes=$5; shift 5
  if [ "$os" = Darwin ]; then st=$(stat -f '%z %m' -- "$path" 2>/dev/null); else st=$(stat -c '%s %Y' -- "$path" 2>/dev/null); fi
  if [ -z "$st" ]; then printf '@@ %s gone\n' "$pane"; continue; fi
  size=${st% *}; mtime=${st#* }
  if [ "$size" = "$seen_size" ] && [ "$mtime" = "$seen_mtime" ]; then printf '@@ %s same\n' "$pane"; continue; fi
  tail -c "$bytes" -- "$path" > "$tmp" 2>/dev/null
  n=$(wc -c < "$tmp" | tr -d ' ')
  printf '@@ %s %s %s %s\n' "$pane" "$size" "$mtime" "$n"
  cat "$tmp"; printf '\n'
done
]==]

type Link = {
	-- "exact", "cwd" or "ambiguous".
	via: string,
	path: string?,
	-- Index into TAIL_BYTES.
	level: number,
	-- Size and mtime when the transcript was last read.
	size: string?,
	mtime: string?,
	obs: cache.Obs?,
	-- Epoch seconds when the host last looked at the transcript.
	checked: number?,
	-- The newest omp build stamp in the transcript's tail.
	version: string?,
	-- Epoch seconds when the transcript's newest turn was written.
	written: number?,
	-- The turn-facts reader: where it stopped, the size and mtime it last
	-- handled ("size/mtime"), when, and the facts it built.
	read: Transcript.ReadState?,
	xseen: string?,
	xat: number?,
	facts: Contracts.TurnFacts?,
}

local links: { [number]: Link } = {}
-- What `tern inspect` said at its last run: pane to session file.
local exact: { [number]: string } = {}
-- Whether a `tern inspect` has answered in this run: until then the links are
-- only directory matches.
local inspected = false
-- What the last run published, by pane (user, 2026-10-31: the needs-you order
-- jumped around). A load starts with no transcript read, and publishing only
-- what it has blanked every agent's cache and reason, then brought them back a
-- pane at a time, so the queue re-sorted at each step. Now a pane's stored entry
-- stands until this run has its own: a tail read that settled (`cache`), a
-- transcript read (`turns_v2`). A pane that closed, or that an inspect-backed
-- relink found no transcript for, drops it.
local carried_cache: { [number]: any } = {}
local carried_turns: { [number]: Contracts.TurnFacts } = {}
-- The panes the last tick listed, and the omp panes the windows reported then,
-- to notice a new one.
local listed: { [number]: boolean } = {}
local reported = ""
local inspect_at = -math.huge
local inspect_busy = false
local tail_busy = false
local published = ""
local watch_at = 0
local watching = false
local warned: { [string]: boolean } = {}
local channel = publish.channel()
-- The last look at the omp versions: the newest omp, the binary that said so
-- and each omp pane's launch; the panes it asked about, and when.
local versions: radar.Versions = { panes = {} }
local versions_at = -math.huge
local versions_busy = false
local versions_asked = ""
local versions_request = 0
local versions_published = ""
-- What `parked` in `tern.kv` holds, encoded: the omp panes in no tab.
local parked_published = ""
-- The background look (the omp agents in the sessions of closed windows):
-- the open windows of the last inspect (a set, and encoded to notice a
-- change), the highest key to probe, when it last ran, the last request a
-- window made, what `background` in `tern.kv` holds (encoded) and, by pane,
-- since when each agent is quiet or working (kept while that does not change).
local background_windows: { [string]: boolean } = {}
local background_open = ""
local background_high = 0
local background_at = -math.huge
local background_busy = false
local background_request = 0
local background_published = ""
local background_since: { [number]: { working: boolean, since: number } } = {}

-- Set below, where the turn extractor is: the tail read starts it.
local kick_extract: () -> ()

local function warn_once(key: string, ...: any)
	if not warned[key] then
		warned[key] = true
		tern.log.warn("agent-radar host:", ...)
	end
end

-- The Tern CLI: kv `tern`, else the first of TERN_PATHS that exists.
local function tern_cli(): string?
	local configured = tern.kv.get("tern")
	if type(configured) == "string" and configured ~= "" then
		return configured
	end
	for _, path in TERN_PATHS do
		if tern.fs.exists(path) then
			return path
		end
	end
	return nil
end

-- The folder omp keeps sessions in: kv `sessions_dir`, else `~/.omp/agent/sessions`.
local function sessions_dir(): string
	local configured = tern.kv.get("sessions_dir")
	if type(configured) == "string" and configured ~= "" then
		return configured
	end
	return HOME .. "/.omp/agent/sessions"
end

-- The newest transcript by modification time in each folder given: one line
-- "<folder>\t<path>" per folder that holds one. A name's date says when a
-- session began; the file written last is the live one.
local NEWEST_SCRIPT = [==[
PATH=/usr/bin:/bin
for d in "$@"; do
  f=$(ls -t -- "$d"/*.jsonl 2>/dev/null | head -n 1)
  if [ -n "$f" ]; then printf '%s\t%s\n' "$d" "$f"; fi
done
]==]

-- The folder omp names after a working directory, when it exists.
local function folder_of(cwd: string): string?
	local root = sessions_dir()
	for _, slug in cache.slugs(cwd, HOME) do
		local dir = root .. "/" .. slug
		if tern.fs.exists(dir) then
			return dir
		end
	end
	return nil
end

-- The omp panes the windows reported (pane and working directory), from kv.
local function omp_panes(): { { pane: number, cwd: string } }
	local out: { { pane: number, cwd: string } } = {}
	local raw = tern.kv.get(OMP_KEY)
	if type(raw) == "table" then
		for key, cwd in raw do
			local pane = tonumber(key)
			if pane ~= nil and type(cwd) == "string" and cwd ~= "" then
				table.insert(out, { pane = pane, cwd = cwd })
			end
		end
	end
	table.sort(out, function(a: { pane: number, cwd: string }, b: { pane: number, cwd: string }): boolean
		return a.pane < b.pane
	end)
	return out
end

local relinking = false
local relink_again = false

-- Rebuilds the links from the exact transcripts Tern named and the directory
-- match for the omp panes it did not (the newest transcript of their folder, found
-- by one `ls` spawn). A link whose transcript did not change keeps what was read
-- from it, also when it was found another way (a directory match that an
-- inspect then names exactly); the old links stand until the new ones are ready.
local function relink()
	if relinking then
		relink_again = true
		return
	end
	local panes = omp_panes()
	local folders: { [string]: string } = {}
	local list: { string } = {}
	local listed_folder: { [string]: boolean } = {}
	for _, row in panes do
		if exact[row.pane] == nil and folders[row.cwd] == nil then
			local dir = folder_of(row.cwd)
			if dir ~= nil then
				folders[row.cwd] = dir
				if not listed_folder[dir] then
					listed_folder[dir] = true
					table.insert(list, dir)
				end
			end
		end
	end
	local function finish(found: { [string]: string })
		relinking = false
		local out: { [number]: Link } = {}
		local function put(pane: number, via: string, path: string?)
			local old = links[pane]
			if old ~= nil and old.path == path and (path ~= nil or old.via == via) then
				old.via = via
				out[pane] = old
			else
				out[pane] = { via = via, path = path, level = 1 }
			end
		end
		for pane, path in exact do
			put(pane, "exact", path)
		end
		local function newest(cwd: string): string?
			local dir = folders[cwd]
			return if dir ~= nil then found[dir] else nil
		end
		for pane, match in cache.fallback(panes, exact, newest) do
			put(pane, match.via, match.path)
		end
		links = out
		local paths: { [number]: string } = {}
		for pane, link in out do
			if link.path ~= nil then
				paths[pane] = link.path
			end
		end
		Transcript.set_sessions(paths)
		if inspected then
			-- This run has looked: a pane with no transcript has nothing to carry.
			for pane in carried_cache do
				if out[pane] == nil then
					carried_cache[pane] = nil
				end
			end
			for pane in carried_turns do
				if out[pane] == nil then
					carried_turns[pane] = nil
				end
			end
		end
		if relink_again then
			relink_again = false
			relink()
		end
	end
	if #list == 0 then
		finish({})
		return
	end
	relinking = true
	local args: { string } = { "/bin/sh", "-c", NEWEST_SCRIPT, "sh" }
	for _, dir in list do
		table.insert(args, dir)
	end
	local started, err = pcall(function()
		tern.process.run(args, { timeout_ms = TAIL_TIMEOUT_MS }, function(result: ProcessResult, _cx: any)
			local found: { [string]: string } = {}
			if result.status == 0 then
				for line in string.gmatch(result.stdout, "[^\n]+") do
					local dir, path = string.match(line, "^(.-)\t(.+)$")
					if dir ~= nil and path ~= nil then
						found[dir] = path
					end
				end
			else
				warn_once("newest", "listing transcripts failed", result.status, result.stderr)
			end
			local ok, failure = pcall(finish, found)
			if not ok then
				relinking = false
				warn_once("relink", "cannot link transcripts", tostring(failure))
			end
		end)
	end)
	if not started then
		warn_once("newest-spawn", "cannot run /bin/sh", tostring(err))
		finish({})
	end
end

-- Asks Tern for the transcript of each pane; runs `done(info)` with the decoded
-- answer, or nil when it could not be had.
local function inspect(done: (info: any?) -> ())
	local cli = tern_cli()
	if cli == nil then
		warn_once("cli", "no tern binary found; only directory matches are possible")
		done(nil)
		return
	end
	local started, err = pcall(function()
		tern.process.run({ cli, "inspect", "--json" }, { timeout_ms = INSPECT_TIMEOUT_MS }, function(result: ProcessResult, _cx: any)
			if result.status ~= 0 then
				warn_once("inspect", "tern inspect failed", result.status, result.stderr)
				done(nil)
				return
			end
			local ok, info = pcall(tern.json.decode, result.stdout)
			if not ok then
				warn_once("inspect-json", "tern inspect gave no JSON")
			end
			done(if ok then info else nil)
		end)
	end)
	if not started then
		warn_once("inspect-spawn", "cannot run", cli, tostring(err))
		done(nil)
	end
end

-- Stores the omp panes in no tab (`parked`) when they changed.
local function publish_parked(info: any)
	local panes: { [string]: any } = {}
	for pane, found in radar.parked_panes(info) do
		panes[tostring(pane)] = { title = found.title, cwd = found.cwd, file = found.file }
	end
	local encoded = tern.json.encode(panes)
	if encoded ~= parked_published then
		parked_published = encoded
		tern.kv.set("parked", { panes = panes })
	end
end

-- Notes the open windows of an inspect answer: a window that opened or closed
-- asks for a background look at once, and the probe reaches past the highest
-- key seen open.
local function note_windows(info: any)
	local open = radar.open_windows(info)
	if open == nil then
		return
	end
	local keys: { string } = {}
	for key in open do
		table.insert(keys, key)
		local n = tonumber(key)
		if n ~= nil and n + BACKGROUND_PAST > background_high then
			background_high = n + BACKGROUND_PAST
		end
	end
	table.sort(keys)
	local encoded = table.concat(keys, ",")
	background_windows = open
	if encoded ~= background_open then
		background_open = encoded
		background_at = -math.huge
	end
end

local function run_inspect()
	inspect_busy = true
	inspect(function(info: any?)
		inspect_busy = false
		inspect_at = tern.now()
		-- A look that failed is no proof that a transcript changed (as for the
		-- watchdog below): the last answer stands, so no link is reset and no
		-- pane's facts blank until it is read again.
		if info ~= nil then
			exact = cache.sessions(info)
			inspected = true
		end
		local ok, failure = pcall(relink)
		if not ok then
			warn_once("relink", "cannot link transcripts", tostring(failure))
		end
		if info ~= nil then
			local ok_parked, failure_parked = pcall(publish_parked, info)
			if not ok_parked then
				warn_once("parked", "cannot store the parked panes", tostring(failure_parked))
			end
			local ok_windows, failure_windows = pcall(note_windows, info)
			if not ok_windows then
				warn_once("windows", "cannot note the open windows", tostring(failure_windows))
			end
		end
	end)
end

-- Applies one transcript's read to its link. `text` is the tail; `size` and
-- `mtime` are what `stat` said.
local function apply_tail(link: Link, size: string, mtime: string, text: string, now: number)
	local truncated = (tonumber(size) or 0) > #text
	local entries = cache.entries(text, truncated, function(line: string): any
		local ok, value = pcall(tern.json.decode, line)
		return if ok then value else nil
	end, KEEP)
	link.obs = cache.observe(entries)
	link.checked = now
	link.version = cache.runtime_version(entries)
	link.written = cache.written(entries)
	if link.obs == nil and truncated and link.level < #TAIL_BYTES then
		-- Not one complete turn fit in the tail: look again with a longer one.
		link.level += 1
		link.size, link.mtime = nil, nil
	else
		link.size, link.mtime = size, mtime
	end
end

-- Reads the tails of the linked transcripts that changed. The callback applies
-- them for at most TAIL_BUDGET_MS: a hook past 50 ms is cut off and the plugin
-- loaded again, and the first read after a load, when every tail is new, would
-- loop that way. A tail it leaves keeps its old size and time, so the next read
-- (every TICK_MS) brings it again.
local function run_tails(now: number)
	local panes: { number } = {}
	for pane, link in links do
		if link.path ~= nil and (link.via == "exact" or link.via == "cwd") then
			table.insert(panes, pane)
		end
	end
	if #panes == 0 then
		return
	end
	table.sort(panes)
	local args: { string } = { "/bin/sh", "-c", TAIL_SCRIPT, "sh" }
	for _, pane in panes do
		local link = links[pane]
		table.insert(args, tostring(pane))
		table.insert(args, link.path :: string)
		table.insert(args, link.size or "-")
		table.insert(args, link.mtime or "-")
		table.insert(args, tostring(TAIL_BYTES[link.level]))
	end
	tail_busy = true
	local started, err = pcall(function()
		tern.process.run(args, { timeout_ms = TAIL_TIMEOUT_MS }, function(result: ProcessResult, _cx: any)
			tail_busy = false
			local began = tern.now()
			if result.status ~= 0 then
				warn_once("tail", "transcript read failed", result.status, result.stderr)
				return
			end
			local out = result.stdout
			local at = 1
			while true do
				local header_start = string.find(out, "@@ ", at, true)
				if header_start == nil then
					break
				end
				local newline = string.find(out, "\n", header_start, true)
				if newline == nil then
					break
				end
				local fields = string.split(string.sub(out, header_start + 3, newline - 1), " ")
				local pane = tonumber(fields[1])
				local link = if pane ~= nil then links[pane] else nil
				at = newline + 1
				if #fields >= 4 then
					local count = tonumber(fields[4]) or 0
					local body = string.sub(out, at, at + count - 1)
					at += count + 1
					if link ~= nil and tern.now() - began < TAIL_BUDGET_MS then
						pcall(apply_tail, link, fields[2], fields[3], body, now)
						-- A read that settled (its size is kept) replaces the carried entry;
						-- one that asks for a longer tail does not yet.
						if link.size ~= nil then
							carried_cache[pane :: number] = nil
						end
					end
				elseif link ~= nil and fields[2] == "same" then
					link.checked = now
				elseif link ~= nil and fields[2] == "gone" then
					link.obs, link.checked, link.size, link.mtime = nil, now, nil, nil
					carried_cache[pane :: number] = nil
				end
			end
			kick_extract()
		end)
	end)
	if not started then
		tail_busy = false
		warn_once("tail-spawn", "cannot run /bin/sh", tostring(err))
	end
end

-- Turn facts ---------------------------------------------------------------------
--
-- For each linked transcript whose size or mtime changed (the tail read above
-- stats them; the prototype's performance scenario stats its own files), one
-- bounded reader process (lib/transcript.luau) gives the new candidate lines.
-- They are decoded, folded into `TurnFacts` and published as `turns_v2`. A
-- finished turn then gets its reason: a blocked to-do, else the judge
-- (tools/judge.sh), else phrase rules.

local FIXTURE = fixture.enabled
-- The prototype runs the judge only when asked; a real session always does.
local JUDGE = not FIXTURE or tern.getenv("AGENT_RADAR_JUDGE") == "1"

-- The prototype's synthetic transcripts, by pane.
local fx_links: { [number]: Link } = {}
local fx_active = false
local fx_stat_busy = false

local function sources(): { [number]: Link }
	return if FIXTURE then fx_links else links
end

local extracting = false
local turns_dirty = false
local turns_at = -math.huge
local turns_published = ""

-- Reasons by pane: the finished turn each was set for. `attempted` is the
-- newest turn the reasons were started for, so no turn is judged twice;
-- `pending` holds the turns waiting for the judge process.
local settled: { [number]: { turn: string, reason: Contracts.Reason } } = {}
local attempted: { [number]: string } = {}
local pending: { [number]: { turn: string, at: number } } = {}
local judge_busy = false

-- The reasons the last run stored in `turns_v2`, by pane: a reload reuses a
-- reason whose turn is still the pane's finished turn, so no turn is judged
-- twice across reloads. Each is used on the pane's first fold or never.
local stored: { [number]: { turn: string, reason: Contracts.Reason } } = {}
do
	local ok, value = pcall(tern.kv.get, Contracts.TURNS_KEY)
	if ok and type(value) == "table" and value.schema == Contracts.SCHEMA and type(value.panes) == "table" then
		for key, facts in value.panes do
			local pane = tonumber(key)
			if pane ~= nil and type(facts) == "table" and not FIXTURE then
				carried_turns[pane] = facts :: Contracts.TurnFacts
			end
			if pane ~= nil and type(facts) == "table" and type(facts.turn) == "string" and type(facts.reason) == "table" and type(facts.reason.kind) == "string" and type(facts.reason.source) == "string" then
				stored[pane] = { turn = facts.turn, reason = facts.reason :: Contracts.Reason }
			end
		end
	end
	-- The cache entries the last run stored (see `carried_cache`).
	local ok_cache, cached = pcall(tern.kv.get, "cache")
	if ok_cache and type(cached) == "table" and cached.v == 1 and type(cached.panes) == "table" and not FIXTURE then
		for key, entry in cached.panes do
			local pane = tonumber(key)
			if pane ~= nil and type(entry) == "table" then
				carried_cache[pane] = entry
			end
		end
	end
end

local kick_judge: () -> ()

-- One pane's facts as stored. `level` drops the least useful parts for the
-- size limit (see `publish_turns`); an empty option list is tagged as an array.
local function exported(facts: Contracts.TurnFacts, level: number): Contracts.TurnFacts
	local out = table.clone(facts)
	if level >= 1 then
		out.handoffs = nil
		out.text = nil
	end
	if level >= 2 then
		out.tool = nil
	end
	if level >= 3 and out.progress ~= nil then
		out.progress = { done = out.progress.done, total = out.progress.total, unavailable = out.progress.unavailable }
	end
	if out.dialog ~= nil and (level >= 4 or #out.dialog.options == 0) then
		out.dialog = { question = out.dialog.question, options = tern.json.array({}) :: { string } }
	end
	if level >= 5 and out.reason ~= nil then
		local reason = table.clone(out.reason)
		reason.need = nil
		out.reason = reason
	end
	if level >= 6 then
		out.prompt_from = nil
	end
	if level >= 7 then
		out.progress = nil
	end
	return out
end

local TRIM_LEVELS = 7

-- Stores `turns_v2` when the facts changed, at most every TICK_MS, under
-- LIMIT.turns_bytes. When the encoded value is over it, the least useful facts
-- go first, one level at a time over the panes whose transcript changed longest
-- ago: the handoff times and the turn's text (cards then show Tern's last
-- message), the last tool, the to-do detail (the counts stay), the dialog's
-- options, the reason's sentence, the prompt prefix, the progress. The turn,
-- its time, the handoff, the dialog's question and the reason's kind stay. A
-- value still over then loses whole panes, oldest first.
local function publish_turns()
	if not turns_dirty or tern.now() - turns_at < TICK_MS then
		return
	end
	turns_dirty = false
	-- Each pane's facts: this run's read, else what the last run stored.
	local facts_of: { [number]: Contracts.TurnFacts } = {}
	for pane, link in sources() do
		if link.facts ~= nil then
			facts_of[pane] = link.facts :: Contracts.TurnFacts
		end
	end
	for pane, facts in carried_turns do
		if facts_of[pane] == nil then
			facts_of[pane] = facts
		end
	end
	local order: { number } = {}
	for pane in facts_of do
		table.insert(order, pane)
	end
	local function age(pane: number): number
		local link = sources()[pane]
		return if link ~= nil then link.xat or 0 else 0
	end
	table.sort(order, function(a: number, b: number): boolean
		if age(a) ~= age(b) then
			return age(a) < age(b)
		end
		return a < b
	end)
	local levels: { [number]: number } = {}
	local dropped: { [number]: boolean } = {}
	for _, pane in order do
		levels[pane] = 0
	end
	local function build(): { [string]: Contracts.TurnFacts }
		local panes: { [string]: Contracts.TurnFacts } = {}
		for _, pane in order do
			if not dropped[pane] then
				panes[tostring(pane)] = exported(facts_of[pane], levels[pane])
			end
		end
		return panes
	end
	local now = os.time()
	local function fits(panes: { [string]: Contracts.TurnFacts }): boolean
		return #tern.json.encode({ schema = Contracts.SCHEMA, at = now, panes = panes }) <= Contracts.LIMIT.turns_bytes
	end
	local panes = build()
	for level = 1, TRIM_LEVELS do
		if fits(panes) then
			break
		end
		for _, pane in order do
			levels[pane] = level
			panes = build()
			if fits(panes) then
				break
			end
		end
	end
	for _, pane in order do
		if fits(panes) then
			break
		end
		dropped[pane] = true
		panes = build()
	end
	local signature = tern.json.encode(panes)
	if signature ~= turns_published then
		-- The signature and the time count only once the store took the value;
		-- a failed write is tried again on the next tick.
		local stored_ok, failure = pcall(tern.kv.set, Contracts.TURNS_KEY, { schema = Contracts.SCHEMA, at = now, panes = panes })
		if stored_ok then
			turns_published = signature
			turns_at = tern.now()
		else
			turns_dirty = true
			warn_once("turns-store", "cannot store turns_v2", tostring(failure))
		end
	end
end

-- Open to-dos of a finished turn, from its progress; nil when unknown.
local function open_todos(facts: Contracts.TurnFacts): number?
	local progress = facts.progress
	if progress == nil or progress.unavailable == true then
		return nil
	end
	return math.max(progress.total - progress.done, 0)
end

-- Keeps `reason` as the reason of `turn` and puts it on the pane's facts.
local function record(pane: number, turn: string, reason: Contracts.Reason, facts: Contracts.TurnFacts)
	if reason.open_todos == nil then
		reason.open_todos = open_todos(facts)
	end
	settled[pane] = { turn = turn, reason = reason }
	local link = sources()[pane]
	if link ~= nil and link.facts ~= nil and link.facts.turn == turn then
		link.facts.reason = reason
		turns_dirty = true
	end
end

-- The last non-empty line of the judge's output: it prints one JSON line.
local function last_line(text: string): string?
	local found: string? = nil
	for line in string.gmatch(text, "[^\n]+") do
		found = line
	end
	return found
end

-- Starts the judge for one finished turn. Returns whether a process runs; when
-- it could not start, the phrase rules have answered already. The final text
-- goes to the script on stdin (nothing is written to disk) and never to a log.
local function run_judge(pane: number, turn: string, facts: Contracts.TurnFacts, text: string): boolean
	local reasons_facts: Reasons.Facts = {
		open_todos = open_todos(facts),
		blocked = tern.json.array(table.clone(Transcript.blocked(pane))),
	}
	local body, sentences = Reasons.request(text, reasons_facts)
	local function answer(reason: Contracts.Reason?, via: string)
		-- No answer from the judge (nil): the phrase rules decide.
		local final: Contracts.Reason = reason or Reasons.rules(text, reasons_facts)
		if reason == nil then
			via = "rules"
		end
		warn_once("judge-" .. via, "reasons answered via", via)
		record(pane, turn, final, facts)
		publish_turns()
	end
	judge_busy = true
	local started, err = pcall(function()
		tern.process.run(
			{ "/bin/bash", tern.plugin.dir .. "/tools/judge.sh" },
			{ stdin = tern.json.encode(body), timeout_ms = Contracts.TIME.judge_total_s * 1000 },
			function(result: ProcessResult, _cx: any)
				judge_busy = false
				local reason: Contracts.Reason? = nil
				local via = "rules"
				local line = if result.status == 0 and not result.timed_out then last_line(result.stdout) else nil
				if line == nil then
					warn_once("judge-run", "judge script gave no answer", result.status, result.timed_out)
				else
					local ok, out = pcall(tern.json.decode, line)
					if not ok or type(out) ~= "table" then
						warn_once("judge-json", "judge script gave no JSON")
					elseif type(out.error) == "string" then
						warn_once("judge-error", "judge failed:", string.sub(out.error, 1, 120))
					else
						local parsed_ok, parsed = pcall(Reasons.parse, out, sentences)
						if parsed_ok and parsed ~= nil then
							reason = parsed
							via = if type(out.via) == "string" then out.via else "judge"
						end
					end
				end
				local applied, failure = pcall(answer, reason, via)
				if not applied then
					warn_once("judge-apply", "cannot apply a judged reason", tostring(failure))
				end
				kick_judge()
			end
		)
	end)
	if not started then
		judge_busy = false
		warn_once("judge-spawn", "cannot run the judge", tostring(err))
		answer(nil, "rules")
		return false
	end
	return true
end

-- Runs the judge for the newest waiting turn, one process at a time. A turn
-- that is no longer its pane's last finished one is dropped.
kick_judge = function()
	if judge_busy then
		return
	end
	while true do
		local best_pane = 0
		local best: { turn: string, at: number }? = nil
		for pane, job in pending do
			if best == nil or job.at > best.at or (job.at == best.at and pane < best_pane) then
				best_pane, best = pane, job
			end
		end
		if best == nil then
			return
		end
		pending[best_pane] = nil
		local link = sources()[best_pane]
		local facts = if link ~= nil then link.facts else nil
		local text = Transcript.final_text(best_pane)
		if facts ~= nil and facts.turn == best.turn and text ~= nil and run_judge(best_pane, best.turn, facts, text) then
			return
		end
	end
end

-- Decides how a pane's finished turn gets its reason, once per turn. Nothing
-- is judged for a turn that ended in a handoff (the partner holds the turn), in
-- an open question, in an error or an abort, or that a newer prompt already
-- replaced. A to-do blocked with a reason is a signal and needs no judge (omp's
-- todo statuses include `blocked`, with a `blocker` text).
local function settle(pane: number, facts: Contracts.TurnFacts)
	local turn = facts.turn
	if turn == nil then
		return
	end
	-- After a reload: the reason stored for this very turn is reused, so the
	-- turn is not judged again. Checked once per pane, on its first fold.
	local seed = stored[pane]
	if seed ~= nil then
		stored[pane] = nil
		if seed.turn == turn and settled[pane] == nil then
			settled[pane] = seed
			attempted[pane] = turn
		end
	end
	local known = settled[pane]
	if known ~= nil and known.turn == turn then
		facts.reason = known.reason
		return
	end
	facts.reason = nil
	local stop = Transcript.stop(pane)
	if
		attempted[pane] == turn
		or not Transcript.finished(pane)
		or facts.handoff ~= nil
		or facts.dialog ~= nil
		or (stop ~= "stop" and stop ~= "length")
	then
		return
	end
	local blocked = Transcript.blocked(pane)
	if #blocked > 0 then
		attempted[pane] = turn
		record(pane, turn, { kind = "blocked", source = "signal", need = blocked[1] }, facts)
		return
	end
	local text = Transcript.final_text(pane)
	if text == nil then
		return
	end
	attempted[pane] = turn
	if JUDGE then
		pending[pane] = { turn = turn, at = facts.turn_at or 0 }
		kick_judge()
	else
		record(pane, turn, Reasons.rules(text, { open_todos = open_todos(facts), blocked = {} }), facts)
	end
end

local function stat_key(link: Link): string?
	if link.size == nil or link.mtime == nil then
		return nil
	end
	return link.size .. "/" .. link.mtime
end

-- Applies one reader answer to its link, a slice of lines per callback: a
-- first read (up to C.TIME.progress_out_bytes of JSON lines) took more than a
-- hook's 50 ms, Tern killed the callback mid-parse and the open card lost its
-- to-do list and tool calls until the next prompt (the user's iPhone,
-- 2026-11-05: an open working card with an empty body; tern.log "await
-- exceeded 50 ms"). Each slice decodes and folds lines for at most SLICE_MS,
-- then the rest goes on in a timer. `done` runs once the last slice is in. A
-- reader that failed or timed out leaves the facts as they were; the file is
-- read again when it next changes.
local SLICE_MS = 20
local function finish_extract(pane: number, link: Link, state: Transcript.ReadState, key: string, result: ProcessResult, done: () -> ())
	local now = os.time()
	link.xseen = key
	link.xat = now
	if sources()[pane] ~= link then
		return done()
	end
	if result.status ~= 0 or result.timed_out then
		warn_once("extract", "transcript reader failed", result.status, result.timed_out, result.stderr)
		return done()
	end
	local lines, after, restart = Transcript.advance(result.stdout, tonumber(link.size) or 0, state)
	local at = 1
	local first = true
	local function slice()
		if sources()[pane] ~= link then
			return done()
		end
		local began = tern.now()
		local entries: { any } = {}
		while at <= #lines do
			local ok, value = pcall(tern.json.decode, lines[at])
			at += 1
			if ok and type(value) == "table" then
				table.insert(entries, value)
			end
			if tern.now() - began >= SLICE_MS / 2 then
				break
			end
		end
		local facts = Transcript.parse(pane, entries, if first and restart then nil else link.facts, now)
		first = false
		link.facts = facts
		if at <= #lines then
			tern.timer(0, function()
				local ok, failure = pcall(slice)
				if not ok then
					warn_once("extract-apply", "cannot apply a transcript read", tostring(failure))
					done()
				end
			end)
			return
		end
		link.read = after
		carried_turns[pane] = nil
		settle(pane, facts)
		turns_dirty = true
		done()
	end
	slice()
end

-- The link whose transcript changed since its last read, the one read longest
-- ago first.
local function next_extract(): (number?, Link?, string?)
	local best_pane: number? = nil
	local best: Link? = nil
	local best_key: string? = nil
	for pane, link in sources() do
		local key = stat_key(link)
		if link.path ~= nil and link.via ~= "ambiguous" and key ~= nil and key ~= link.xseen then
			if best == nil or best_pane == nil or (link.xat or 0) < (best.xat or 0) or ((link.xat or 0) == (best.xat or 0) and pane < best_pane) then
				best_pane, best, best_key = pane, link, key
			end
		end
	end
	return best_pane, best, best_key
end

-- Reads the next changed transcript, one process at a time; the callback starts
-- the next one, so a burst of changes drains without waiting for the tick.
kick_extract = function()
	if extracting then
		return
	end
	local found_pane, found_link, found_key = next_extract()
	if found_pane == nil or found_link == nil or found_key == nil or found_link.path == nil then
		return
	end
	local pane, link, key = found_pane, found_link, found_key
	local state = link.read or Transcript.start(found_link.path)
	extracting = true
	local started, err = pcall(function()
		tern.process.run(Transcript.reader(state), { timeout_ms = Contracts.TIME.progress_process_s * 1000 }, function(result: ProcessResult, _cx: any)
			local function done()
				extracting = false
				pcall(publish_turns)
				kick_extract()
			end
			local ok, failure = pcall(finish_extract, pane, link, state, key, result, done)
			if not ok then
				warn_once("extract-apply", "cannot apply a transcript read", tostring(failure))
				done()
			end
		end)
	end)
	if not started then
		extracting = false
		link.xseen = key
		warn_once("extract-spawn", "cannot run /bin/sh", tostring(err))
	end
end

-- Forgets what is kept for a pane that has no transcript link any more.
local function drop_pane(pane: number)
	Transcript.forget(pane)
	settled[pane] = nil
	attempted[pane] = nil
	pending[pane] = nil
	carried_cache[pane] = nil
	carried_turns[pane] = nil
	turns_dirty = true
end

-- Once per tick: forget gone panes, read what changed, publish.
local function step_turns()
	local current = sources()
	for pane in attempted do
		if current[pane] == nil then
			drop_pane(pane)
		end
	end
	kick_extract()
	turns_dirty = true
	publish_turns()
end

-- The prototype's stat look: "<pane> <size> <mtime>" or "<pane> gone" per file.
local STAT_SCRIPT = [==[
PATH=/usr/bin:/bin
os=$(uname)
while [ $# -ge 2 ]; do
  pane=$1; path=$2; shift 2
  if [ "$os" = Darwin ]; then st=$(stat -f '%z %m' -- "$path" 2>/dev/null); else st=$(stat -c '%s %Y' -- "$path" 2>/dev/null); fi
  printf '%s %s\n' "$pane" "${st:-gone}"
done
]==]

local function run_fixture_stats()
	if fx_stat_busy then
		return
	end
	local panes: { number } = {}
	for pane in fx_links do
		table.insert(panes, pane)
	end
	if #panes == 0 then
		return
	end
	table.sort(panes)
	local args: { string } = { "/bin/sh", "-c", STAT_SCRIPT, "sh" }
	for _, pane in panes do
		table.insert(args, tostring(pane))
		table.insert(args, fx_links[pane].path :: string)
	end
	fx_stat_busy = true
	local started, err = pcall(function()
		tern.process.run(args, { timeout_ms = TAIL_TIMEOUT_MS }, function(result: ProcessResult, _cx: any)
			fx_stat_busy = false
			if result.status ~= 0 then
				warn_once("fixture-stat", "stat of the synthetic transcripts failed", result.status, result.stderr)
				return
			end
			for line in string.gmatch(result.stdout, "[^\n]+") do
				local pane, size, mtime = string.match(line, "^(%d+) (%d+) (%d+)$")
				local link = if pane ~= nil then fx_links[tonumber(pane) :: number] else nil
				if link ~= nil then
					link.size, link.mtime = size, mtime
				end
			end
			kick_extract()
		end)
	end)
	if not started then
		fx_stat_busy = false
		warn_once("fixture-stat-spawn", "cannot run /bin/sh", tostring(err))
	end
end

-- The prototype's tick: only the extractor, over the files its performance
-- scenario names (pane ids from the map); no inspect, no real panes.
local function fixture_step()
	local files = fixture.files()
	if files == nil then
		if fx_active then
			fx_active = false
			for pane in fx_links do
				fx_links[pane] = nil
				drop_pane(pane)
			end
			publish_turns()
		end
		return
	end
	fx_active = true
	for pane, path in files do
		local old = fx_links[pane]
		if old == nil or old.path ~= path then
			fx_links[pane] = { via = "fixture", path = path, level = 1 }
		end
	end
	for pane in fx_links do
		if files[pane] == nil then
			fx_links[pane] = nil
			drop_pane(pane)
		end
	end
	run_fixture_stats()
	step_turns()
end

-- Stores what the windows read: per pane the match, the last request, the
-- measured lifetime, the provider and model, the reset and when it was
-- looked at. Written every tick while any transcript is linked (the windows
-- trust a read only if it is newer than the agent's last state change), and
-- once more when the last one goes. A pane this run has not read yet keeps the
-- entry the last run stored (`carried_cache`).
local function publish_cache(now: number)
	local panes: { [string]: any } = {}
	local count = 0
	for pane, link in links do
		local entry = carried_cache[pane]
		if entry == nil then
			entry = { via = link.via, checked = link.checked, written = link.written }
			local obs = link.obs
			if obs ~= nil then
				entry.at = obs.at
				entry.ttl = obs.ttl
				entry.provider = obs.provider
				entry.model = obs.model
				entry.reset = obs.reset
			end
		end
		panes[tostring(pane)] = entry
		count += 1
	end
	for pane, entry in carried_cache do
		if links[pane] == nil then
			panes[tostring(pane)] = entry
			count += 1
		end
	end
	local value = { v = 1, at = now, panes = panes }
	local signature = if count == 0 then "empty" else tern.json.encode(value)
	if signature ~= published and (count > 0 or published ~= "empty") then
		published = signature
		tern.kv.set("cache", value)
	end
end

-- Where Tern keeps its configuration, and so its managed omp: the test
-- Tern's `TERN_CONFIG_DIR`, else the platform's default folder.
local function managed_omp(): { string }
	local out: { string } = {}
	local configured = tern.getenv("TERN_CONFIG_DIR")
	if configured ~= nil and configured ~= "" then
		table.insert(out, configured .. "/omp/bin/omp")
	end
	if tern.runtime.os == "macos" then
		table.insert(out, HOME .. "/Library/Application Support/Tern/omp/bin/omp")
	else
		local xdg = tern.getenv("XDG_CONFIG_HOME")
		table.insert(out, (if xdg ~= nil and xdg ~= "" then xdg else HOME .. "/.config") .. "/tern/omp/bin/omp")
	end
	return out
end

-- The newest omp: kv `omp_bin`, else Tern's managed omp, else the first omp in
-- the usual places. Tern links `omp/bin/omp` to the build it installed last.
local function omp_binary(): string?
	local configured = tern.kv.get("omp_bin")
	if type(configured) == "string" and configured ~= "" then
		return configured
	end
	local candidates = managed_omp()
	for _, path in { HOME .. "/.local/bin/omp", HOME .. "/.bun/bin/omp", "/opt/homebrew/bin/omp", "/usr/local/bin/omp", "/usr/bin/omp" } do
		table.insert(candidates, path)
	end
	for _, path in candidates do
		if tern.fs.exists(path) then
			return path
		end
	end
	return nil
end

-- The version look. Arguments: the Tern CLI, the newest omp ("" when none),
-- then the id of each omp pane. Prints "@@ latest <what omp --version printed>",
-- then per pane "@@ <pane id> " and `tern process --json` on one line.
local VERSIONS_SCRIPT = [==[
PATH=/usr/bin:/bin
cli=$1; bin=$2; shift 2
if [ -n "$bin" ]; then printf '@@ latest %s\n' "$("$bin" --version 2>/dev/null | head -n 1)"; fi
while [ $# -ge 1 ]; do
  printf '@@ %s ' "$1"
  "$cli" process "$1" --json 2>/dev/null | tr -d '\n'
  printf '\n'
  shift
done
]==]

-- The panes to look at: those Tern links to an omp session, and the omp panes
-- the windows reported; only panes the daemon lists.
local function version_panes(): { number }
	local wanted: { [number]: boolean } = {}
	for pane in exact do
		wanted[pane] = true
	end
	for _, row in omp_panes() do
		wanted[row.pane] = true
	end
	local out: { number } = {}
	for pane in wanted do
		if listed[pane] then
			table.insert(out, pane)
		end
	end
	table.sort(out)
	return out
end

-- Stores what the version look found (`versions`) when it changed.
local function publish_versions(now: number)
	local panes: { [string]: any } = {}
	for pane, launch in versions.panes do
		panes[tostring(pane)] = {
			pid = launch.pid,
			version = launch.version,
			via = launch.via,
			argv = launch.argv,
			cwd = launch.cwd,
			shell = launch.shell,
			shell_cwd = launch.shell_cwd,
			file = launch.file,
		}
	end
	local value = { v = 1, latest = versions.latest, bin = versions.bin, panes = panes }
	local signature = tern.json.encode(value)
	if signature ~= versions_published then
		versions_published = signature
		value.at = now
		tern.kv.set(VERSIONS_KEY, value)
	end
end

-- Looks at the newest omp and at each omp pane's process: one `sh` spawn.
local function run_versions(panes: { number })
	local cli = tern_cli()
	if cli == nil then
		return
	end
	local bin = omp_binary()
	local args: { string } = { "/bin/sh", "-c", VERSIONS_SCRIPT, "sh", cli, bin or "" }
	for _, pane in panes do
		table.insert(args, tostring(pane))
	end
	versions_busy = true
	local started, err = pcall(function()
		tern.process.run(args, { timeout_ms = VERSIONS_TIMEOUT_MS }, function(result: ProcessResult, _cx: any)
			versions_busy = false
			versions_at = tern.now()
			if result.status ~= 0 then
				warn_once("versions", "version look failed", result.status, result.stderr)
				return
			end
			local found: radar.Versions = { bin = bin, panes = {} }
			for line in string.gmatch(result.stdout, "[^\n]+") do
				local key, rest = string.match(line, "^@@ (%S+) ?(.*)$")
				if key == "latest" then
					found.latest = radar.version_line(rest)
				elseif key ~= nil and rest ~= nil and rest ~= "" then
					local pane = tonumber(key)
					local ok, info = pcall(tern.json.decode, rest)
					if pane ~= nil and ok then
						local link = links[pane]
						local launch = radar.launch(info, exact[pane], if link ~= nil then link.version else nil)
						if launch ~= nil then
							found.panes[pane] = launch
						end
					end
				end
			end
			versions = found
			local ok, failure = pcall(publish_versions, os.time())
			if not ok then
				warn_once("versions-publish", "cannot store versions", tostring(failure))
			end
		end)
	end)
	if not started then
		versions_busy = false
		versions_at = tern.now()
		warn_once("versions-spawn", "cannot run /bin/sh", tostring(err))
	end
end

-- Looks at the versions every VERSIONS_MS, when the omp panes change, and when
-- a window asks after a restart.
local function check_versions()
	if versions_busy then
		return
	end
	local panes = version_panes()
	local asked = tern.json.encode(panes)
	local request = tern.kv.get(VERSIONS_REQUEST_KEY)
	-- A number from a window; anything else (including nil) asks for nothing.
	local stamp = tonumber(request)
	local requested = stamp ~= nil and stamp > versions_request
	if requested then
		versions_request = stamp :: number
	end
	if asked ~= versions_asked or requested or tern.now() - versions_at >= VERSIONS_MS then
		versions_asked = asked
		run_versions(panes)
	end
end

-- Background agents ------------------------------------------------------------------------

-- The background look. Arguments: the Tern CLI, then the window keys to probe.
-- Prints "@@ [<key>] " and `tern inspect --window <key> --json` on one line for
-- each key Tern keeps sessions under; a key with none fails and prints nothing.
local BACKGROUND_SCRIPT = [==[
PATH=/usr/bin:/bin
cli=$1; shift
for k in "$@"; do
  out=$("$cli" inspect --window "$k" --json 2>/dev/null) || continue
  printf '@@ [%s] ' "$k"
  printf '%s' "$out" | tr -d '\n'
  printf '\n'
done
]==]

-- Stores what the look found (`background`) when it changed, and after a
-- window asked (its `at` then tells the window the look is newer than its act).
-- `closed` (the keys Tern keeps sessions under for a closed window) goes with
-- it: a window drops such a window's summary from its note at once, not when
-- the summary goes stale a minute later.
local function publish_background(found: { [string]: any }, closed: { string }, now: number, asked: boolean)
	table.sort(closed)
	local encoded = tern.json.encode(found) .. "\n" .. table.concat(closed, ",")
	if encoded ~= background_published or asked then
		background_published = encoded
		tern.kv.set(BACKGROUND_KEY, { at = now, closed = tern.json.array(closed), panes = found })
	end
end

-- Reads the omp agents of the closed windows' sessions: one `sh` spawn.
local function run_background(asked: boolean)
	local cli = tern_cli()
	if cli == nil then
		return
	end
	local open = background_windows
	local args: { string } = { "/bin/sh", "-c", BACKGROUND_SCRIPT, "sh", cli }
	for _, key in radar.background_keys(open, math.max(BACKGROUND_KEYS, background_high)) do
		table.insert(args, key)
	end
	background_busy = true
	local started, err = pcall(function()
		tern.process.run(args, { timeout_ms = BACKGROUND_TIMEOUT_MS }, function(result: ProcessResult, _cx: any)
			background_busy = false
			background_at = tern.now()
			if result.status ~= 0 then
				warn_once("background", "background look failed", result.status, result.stderr)
				return
			end
			local now = os.time()
			local found: { [string]: any } = {}
			local closed: { string } = {}
			local since: { [number]: { working: boolean, since: number } } = {}
			for line in string.gmatch(result.stdout, "[^\n]+") do
				local key, rest = string.match(line, "^@@ %[([^%]]*)%] (.*)$")
				local ok, info = false, nil
				if key ~= nil and not open[key] then
					ok, info = pcall(tern.json.decode, rest)
				end
				if ok then
					table.insert(closed, key :: string)
					local n = tonumber(key)
					if n ~= nil and n + BACKGROUND_PAST > background_high then
						background_high = n + BACKGROUND_PAST
					end
					for _, row in radar.background_panes(info) do
						-- Since when it works or is quiet stays put while that holds, so
						-- the value (and the lists built on it) do not change each look.
						local held = background_since[row.pane]
						local began = if held ~= nil and held.working == row.working
							then held.since
							else now - math.floor(row.quiet_ms / 1000)
						since[row.pane] = { working = row.working, since = began }
						found[tostring(row.pane)] = {
							window = key,
							title = row.title,
							cwd = row.cwd,
							file = row.file,
							working = row.working,
							since = began,
						}
					end
				end
			end
			background_since = since
			local published, failure = pcall(publish_background, found, closed, now, asked)
			if not published then
				warn_once("background-publish", "cannot store the background agents", tostring(failure))
			end
		end)
	end)
	if not started then
		background_busy = false
		background_at = tern.now()
		warn_once("background-spawn", "cannot run /bin/sh", tostring(err))
	end
end

-- Looks every BACKGROUND_MS, at once after a window opened or closed (see
-- `note_windows`), and when a window asks. With no window open there is no
-- roster to show them, and every window would count as closed: no look.
local function check_background()
	if background_busy or not inspected or next(background_windows) == nil then
		return
	end
	local request = tern.kv.get(BACKGROUND_REQUEST_KEY)
	-- A number from a window; anything else (including nil) asks for nothing.
	local stamp = tonumber(request)
	local asked = stamp ~= nil and stamp > background_request
	if asked then
		background_request = stamp :: number
	end
	if asked or tern.now() - background_at >= BACKGROUND_MS then
		run_background(asked)
	end
end

-- Past sessions -----------------------------------------------------------------------------

local PAST_TIMEOUT_MS = 10000
local past_busy = false
local past_at = -math.huge
-- The directories and live files of the last look, to notice a change.
local past_seen = ""

-- A reload starts from the last look stored, not from blank lines.
if not fixture.enabled then
	local ok, raw = pcall(tern.kv.get, Past.KEY)
	if ok then
		Past.set(Past.read(raw))
	end
end

-- Keeps what a look found, and stores it when it changed (`Past.set` compares).
local function publish_past(by_dir: { [string]: { Contracts.PastSession } })
	if Past.set(by_dir) then
		local value = Past.value(by_dir, os.time(), function(v: any): number
			return #tern.json.encode(v)
		end)
		pcall(tern.kv.set, Past.KEY, value)
	end
end

-- Looks at the past sessions of the directories the rosters show
-- (`Past.wanted`): one `sh` (`Past.SCRIPT`) when the directories or the session
-- files the panes write change, else every TIME.past_s. A file a pane writes (as
-- `tern inspect` names it, or as the newest of its directory) is live and left
-- out, so this waits for the first inspect: before it, any file could be live.
-- With no roster open there is nothing to look at, and the last look stays.
local function run_past(now: number)
	if past_busy or not inspected then
		return
	end
	local dirs = Past.wanted()
	if #dirs == 0 then
		return
	end
	local folders: { string } = {}
	local cwd_of: { [string]: string } = {}
	for _, cwd in dirs do
		local folder = folder_of(cwd)
		if folder ~= nil and cwd_of[folder] == nil then
			cwd_of[folder] = cwd
			table.insert(folders, folder)
		end
	end
	local live: { string } = {}
	for pane, path in exact do
		if listed[pane] then
			table.insert(live, path)
		end
	end
	for pane, link in links do
		if listed[pane] and link.path ~= nil and link.via ~= "exact" then
			table.insert(live, link.path)
		end
	end
	table.sort(live)
	local key = table.concat(folders, "\n") .. "\n\n" .. table.concat(live, "\n")
	if key == past_seen and now - past_at < Contracts.TIME.past_s then
		return
	end
	past_seen, past_at = key, now
	if #folders == 0 then
		publish_past({})
		return
	end
	past_busy = true
	local started, err = pcall(function()
		tern.process.run(Past.argv(folders), { stdin = Past.stdin(live), timeout_ms = PAST_TIMEOUT_MS }, function(result: ProcessResult, _cx: any)
			past_busy = false
			if result.status ~= 0 then
				warn_once("past", "listing past sessions failed", result.status, result.stderr)
				return
			end
			local ok, failure = pcall(function()
				local by_dir: { [string]: { Contracts.PastSession } } = {}
				for folder, sessions in Past.parse(result.stdout, tern.json.decode) do
					local cwd = cwd_of[folder]
					if cwd ~= nil and #sessions > 0 then
						by_dir[cwd] = sessions
					end
				end
				publish_past(by_dir)
				-- A session being resumed that this look left out as running is
				-- out of every later look too: its claim ends.
				Past.running(live)
			end)
			if not ok then
				warn_once("past-read", "cannot read the past sessions", tostring(failure))
			end
		end)
	end)
	if not started then
		past_busy = false
		warn_once("past-spawn", "cannot run /bin/sh", tostring(err))
	end
end

-- Layer facts run in one read-only process while a roster asks for them.
-- A chip or folder change gets a fresh look; otherwise git and repos wait
-- 30 seconds, rumen three minutes and forge five (network reads with an API
-- quota). Which chips this machine can fill (`layers.sh have`) is asked at
-- start and every ten minutes. The fixture uses canned facts unless
-- AGENT_RADAR_LAYERS=real.
local LAYERS_S = 30
local RUMEN_S = 180
local FORGE_S = 300
local HAVE_S = 600
local LAYERS_TIMEOUT_MS = 30000
local LAYERS_REAL = not fixture.enabled or tern.getenv("AGENT_RADAR_LAYERS") == "real"
local layers_busy = false
local layers_at = -math.huge
local rumen_at = -math.huge
local forge_at = -math.huge
local have_at = -math.huge
local layers_seen = ""

local function layer_roots(): string
	return tern.getenv("AGENT_RADAR_ROOTS") or (HOME .. "/@dev")
end

-- Runs tools/layers.sh with `args`; `take` gets its decoded JSON object.
local function spawn_layers(args: { string }, take: (raw: any) -> ())
	local argv = { "/bin/sh", tern.plugin.dir .. "/tools/layers.sh" }
	for _, arg in args do
		table.insert(argv, arg)
	end
	layers_busy = true
	local started, err = pcall(function()
		tern.process.run(argv, { timeout_ms = LAYERS_TIMEOUT_MS }, function(result: ProcessResult, _cx: any)
			layers_busy = false
			if result.status ~= 0 or result.timed_out then
				warn_once("layers", "reading the layers failed", result.status, result.timed_out, result.stderr)
				return
			end
			local ok, failure = pcall(function()
				local raw = tern.json.decode(result.stdout)
				if type(raw) ~= "table" then
					error("layers gave no JSON object")
				end
				take(raw)
			end)
			if not ok then
				warn_once("layers-read", "cannot read the layers", tostring(failure))
			end
		end)
	end)
	if not started then
		layers_busy = false
		warn_once("layers-spawn", "cannot run tools/layers.sh", tostring(err))
	end
end

local function run_layers(now: number)
	if layers_busy or not LAYERS_REAL then
		return
	end
	if now - have_at >= HAVE_S then
		have_at = now
		spawn_layers({ "have" }, Layers.set_have)
		return
	end
	local on, dirs = Layers.wanted()
	if not (on.git or on.rumen or on.forge or on.repos) then
		layers_seen = ""
		return
	end
	local key = tostring(on.git) .. tostring(on.rumen) .. tostring(on.forge) .. tostring(on.repos) .. "\n" .. table.concat(dirs, "\n")
	local changed = key ~= layers_seen
	local due = changed or ((on.git or on.repos) and now - layers_at >= LAYERS_S)
	local view = Layers.view()
	local rumen = on.rumen and (now - rumen_at >= RUMEN_S or (changed and next(view.rumen) == nil))
	local forge = on.forge and (now - forge_at >= FORGE_S or changed)
	if not due and not rumen and not forge then
		return
	end
	layers_seen, layers_at = key, now
	if rumen then
		rumen_at = now
	end
	if forge then
		forge_at = now
	end
	local asked: Contracts.LayersOn = { git = on.git, rumen = rumen, forge = forge, repos = on.repos }
	local args = {
		if asked.git then "1" else "0",
		if asked.rumen then "1" else "0",
		if asked.forge then "1" else "0",
		if asked.repos then "1" else "0",
		layer_roots(),
	}
	for _, dir in dirs do
		table.insert(args, dir)
	end
	spawn_layers(args, function(raw: any)
		Layers.merge(raw, asked)
	end)
end

-- Whether a decoded `tern inspect` answer lists a window.
local function has_window(info: any): boolean
	if type(info) ~= "table" or type(info.clients) ~= "table" then
		return false
	end
	for _, client in info.clients do
		if type(client) == "table" and client.kind == "window" then
			return true
		end
	end
	return false
end

-- Marks `attention.json` stale when the window that wrote it is gone: its lease
-- is stale and no window is attached. A window that is merely asleep (Tern runs
-- a hidden window's timers only when something wakes it) still counts.
local function watch_export(now: number)
	if watching then
		return
	end
	local lease = radar.lease(tern.kv.get("export_lease"))
	if lease == nil or not radar.lease_stale(lease, now) then
		return
	end
	local current = publish.read(lease.dir)
	if type(current) ~= "table" or current.live ~= true then
		tern.kv.set("export_lease", nil)
		return
	end
	watching = true
	inspect(function(info: any?)
		watching = false
		-- No answer is no proof: leave the file as it is.
		if info == nil or has_window(info) then
			return
		end
		local stamp = os.time()
		local held = radar.lease(tern.kv.get("export_lease"))
		if held ~= nil and not radar.lease_stale(held, stamp) then
			return
		end
		channel.send(lease.dir, radar.attention_file({}, false, stamp))
		tern.kv.set("export_lease", nil)
	end)
end

-- Stores the Tern CLI's path (`cli`) when it changed: a window runs its restart
-- scripts with it.
local cli_published = ""
local function publish_cli()
	local cli = tern_cli()
	local path = if cli ~= nil then cli else ""
	if path ~= cli_published then
		cli_published = path
		tern.kv.set("cli", { path = if cli ~= nil then cli else tern.json.null })
	end
end

local function step()
	local now = os.time()
	local seen: { [number]: boolean } = {}
	local fresh = false
	for _, info in tern.pane.list() do
		local pane = info.pane
		seen[pane] = true
		if not listed[pane] then
			fresh = true
		end
	end
	listed = seen
	-- A new omp pane the windows reported counts as fresh, too.
	local panes = omp_panes()
	local key = tern.json.encode(panes)
	if key ~= reported then
		reported = key
		fresh = true
		local ok, failure = pcall(relink)
		if not ok then
			warn_once("relink", "cannot link transcripts", tostring(failure))
		end
	end
	for pane in links do
		if not seen[pane] then
			links[pane] = nil
			drop_pane(pane)
		end
	end
	-- A pane that closed before this run linked it carries nothing.
	for pane in carried_cache do
		if not seen[pane] then
			carried_cache[pane] = nil
		end
	end
	for pane in carried_turns do
		if not seen[pane] then
			carried_turns[pane] = nil
		end
	end
	if not inspect_busy and (fresh or tern.now() - inspect_at >= INSPECT_MS) then
		run_inspect()
	end
	if not tail_busy then
		run_tails(now)
	end
	publish_cli()
	publish_cache(now)
	step_turns()
	if now - watch_at >= WATCH_EVERY then
		watch_at = now
		watch_export(now)
	end
	check_versions()
	local ok_background, failure_background = pcall(check_background)
	if not ok_background then
		background_busy = false
		warn_once("background-step", "cannot look at the background agents", tostring(failure_background))
	end
	local ok, failure = pcall(run_past, now)
	if not ok then
		past_busy = false
		warn_once("past-step", "cannot look at the past sessions", tostring(failure))
	end
	local ok_layers, failure_layers = pcall(run_layers, now)
	if not ok_layers then
		layers_busy = false
		warn_once("layers-step", "cannot read the layers", tostring(failure_layers))
	end
end

local function tick()
	-- Armed first, so an error below never stops the loop.
	tern.timer(TICK_MS, tick)
	local ok, err = pcall(step)
	if not ok then
		warn_once("step", "tick failed", tostring(err))
	end
end

if fixture.enabled then
	-- Armed first, so an error below never stops the loop.
	local function fixture_tick()
		tern.timer(TICK_MS, fixture_tick)
		local ok, err = pcall(fixture_step)
		if not ok then
			warn_once("fixture-step", "tick failed", tostring(err))
		end
		-- The fixture's past sessions stand in for the look (no real folder is read).
		local ok_past, err_past = pcall(function()
			Past.set(fixture.past(os.time()))
		end)
		if not ok_past then
			warn_once("fixture-past", "cannot set the past sessions", tostring(err_past))
		end
		if LAYERS_REAL then
			local ok_layers, err_layers = pcall(run_layers, os.time())
			if not ok_layers then
				layers_busy = false
				warn_once("fixture-layers", "cannot read the layers", tostring(err_layers))
			end
		end
	end
	if not LAYERS_REAL then
		Layers.set(fixture.layers(os.time()))
	end
	tern.timer(0, fixture_tick)
else
	tern.timer(0, tick)
end
