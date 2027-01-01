--!strict
-- Simul, host half. Usually in the daemon; Tern can also keep an app
-- copy alive after reattachment. A lease elects one publisher. Jobs:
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
--    build's executable by its version, and the transcript's build stamp
--    names it otherwise. With the newest omp (Tern's `omp/state.json`, or
--    `omp --version` for another binary), that goes to `tern.kv`
--    (`versions`): the roster shows an agent that runs an older omp, and a
--    window restarts it from there.
-- 4. Turn facts. One bounded reader process per changed transcript
--    (`lib/transcript.luau`) gives its new candidate lines; the facts folded
--    from them (to-do progress, the last tool, messages between agents, an open
--    question, the finished turn) go to `tern.kv` (`turns_v2`). A finished turn
--    gets its reason from the classifier's omp child (`lib/gateway.luau`), else from phrase rules
--    (`lib/reasons.luau`).
-- 5. Past sessions. For the project directories the rosters show, the omp
--    sessions of each directory's folder that no pane writes, newest first
--    (`lib/past.luau`): the last line of each project card and its older ones.
--    Kept in memory for the roster (it shares this VM) and in `tern.kv`
--    (`past`), so a reload shows them at once.
--
-- Which transcript is whose. Tern knows: `tern inspect --json` lists, per pane,
-- the session file an omp agent writes (`omp_session_file`). That is the exact
-- link ("exact"). `tern inspect` answers for one window, so the other open
-- windows' panes come from one `tern inspect --window` each (Proc.look_closed).
-- The windows' agent lists name the same file, and each reports it
-- (`omp_files_v1:<window>` in `tern.kv`): a change there only asks for an
-- inspect at once, so a new session links early. When Tern names none for an omp
-- agent a window told this half about (`omp_v1:<window>`), the newest
-- transcript of the pane's directory counts for an agent that is alone in its
-- directory ("cwd"); two
-- agents in one directory that Tern cannot tell apart are "ambiguous", and a
-- window shows that agent's cache as unknown.
--
-- Pane ids. `tern.pane.list`, `tern inspect` and the windows all give a pane
-- the same id, so this half keys what it stores by it.
--
-- Cost: one `tern inspect --json` every ten seconds (about 90 ms), and one more
-- when a pane is new or a reported session file changes. Every two
-- seconds one `stat` process for the transcripts that can have changed (a
-- working agent's, one whose state or file changed in the last ten seconds,
-- one no window has a state for; every linked one once a minute), then one
-- `tail` per transcript that did. `tern process` runs per omp pane only when
-- its process may have changed (a command started or ended in it, its
-- program exited, `tern inspect` shows another program), when a window asks,
-- every minute for an agent on an older omp and every five minutes for all.
-- Nothing here runs in a window.
--
-- Turn facts add one `sh` per changed transcript (2 s at most), one at a time,
-- and one classifier call per finished turn. Past sessions add one `sh` when the
-- directories or the panes' session files change, and every TIME.past_s; it
-- runs one `stat` per directory and `head` on at most LIMIT.past files each.

-- Before the rest loads: its hooks go to Tern through lib/step.luau, which
-- names the step when Tern stops one.
local tern = require("./lib/step").install(tern)
-- The roster block draws what a window lists, on every platform.
require("./roster")
-- The isolated prototype starts no real backend: no inspect, no real panes, no
-- classifier unless asked. Its performance scenario (`fixture.files()`) runs only
-- the turn extractor, over synthetic transcripts (end of this file). Outside it
-- the fixture's module (87 KB) is not loaded.
local fixture: any = if tern.getenv("SIMUL_FIXTURE") == "1" then require("./prototype/fixture") else { enabled = false }

if tern.runtime.os == "windows" and not fixture.enabled then
	return
end

local Contracts = require("./lib/contracts")
local Reasons = require("./lib/reasons")
local Transcript = require("./lib/transcript")
local Feed = require("./lib/feed")
local Links = require("./lib/links")
local ColdCatalog = require("./lib/cold_catalog")
local cache = require("./lib/cache")
local Past = require("./lib/past")
local Layers = require("./lib/layers")
local Layout = require("./lib/layout")
local Probe = require("./lib/probe")
local Inspect = require("./lib/inspect")
local publish = require("./lib/publish")
local simul = require("./lib/simul")
local require = require("./lib/once")(function(path: string): any return (require(path)) end)
-- Separate repair guards from the roster's writes in this VM. In particular,
-- fencing a host request acknowledgement must not fence the block's request.
local host_api = { kv = tern.kv, fs = tern.fs, json = tern.json, plugin = tern.plugin }
local primary = require("./lib/primary").new(host_api)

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
-- A transcript is looked at every tick while its agent works, for RECENT_S
-- after its agent's state or the file changed, and while no window has a state
-- for it; all of them every SWEEP_S, for anything that slipped by.
local RECENT_S = 10
local SWEEP_S = 60
-- One `stat` for many files prints "<size> <mtime> <path>" for each it can read.
local STAT_FORMAT = if tern.runtime.os == "macos" then "%z %m %N" else "%s %Y %n"
local STAT_FLAG = if tern.runtime.os == "macos" then "-f" else "-c"
-- The versions look: every omp pane's process every VERSIONS_MS; one that
-- runs an older omp than the newest every OUTDATED_MS (a restart may come for
-- it); one whose process may have changed PROCESS_SETTLE_MS after the event
-- (the new process needs a moment to be the pane's foreground). Tern's
-- `omp/state.json` names the newest managed omp; it is read every LATEST_MS.
local VERSIONS_MS = 300000
local OUTDATED_MS = 60000
local PROCESS_SETTLE_MS = 1500
local LATEST_MS = 30000
local STATE_MAX_BYTES = 65536
local VERSIONS_TIMEOUT_MS = 10000
local HOME = tern.getenv("HOME") or ""
local OMP_KEY = "omp"
local VERSIONS_KEY = Contracts.VERSIONS_KEY
-- A window sets this to `os.time()` for a fresh look at every omp pane at once
-- (after a restart); the `versions` it then stores carries an `at` from that
-- look, also when nothing changed.
local VERSIONS_REQUEST_KEY = "versions_request"
-- The background look (the omp agents in the sessions of closed windows) runs
-- every BACKGROUND_MS, at once when a window opens or closes, and when a
-- window asks (`background_request`, after it brought one here or closed
-- one). Tern names a closed window's key nowhere, so the look probes keys:
-- from 2 to BACKGROUND_KEYS and BACKGROUND_PAST past the highest one seen.
-- One probe is one `tern inspect` (about 13 ms on the user's Mac, 2026-11-04).
-- Between window changes and requests nothing moves sessions between windows,
-- so the timed look is only a backstop.
local BACKGROUND_MS = 300000
local BACKGROUND_TIMEOUT_MS = 10000
local BACKGROUND_KEYS = 12
local BACKGROUND_PAST = 4
local BACKGROUND_KEY = "background"
local BACKGROUND_REQUEST_KEY = "background_request"

type Link = {
	-- "exact", "cwd", "ambiguous", or "remote" (lib/remote_feed.luau: `path`
	-- opens nothing on this machine).
	via: string,
	path: string?,
	host: string?, -- of a "remote" one
	-- Index into TAIL_BYTES.
	level: number,
	-- Size and mtime when the transcript was last read.
	size: string?,
	mtime: string?,
	-- Epoch seconds when a look last found the size or mtime changed.
	changed: number?,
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
	xorder: number?, -- ties between several reads in the same second
	-- Reads that failed in a row, and when the file they failed on is read
	-- again (Transcript.read_timeout_ms, Transcript.retry_s).
	xfails: number?,
	xretry: number?,
	facts: Contracts.TurnFacts?,
	feed_fresh: boolean?,
	feed_detail: boolean?,
	previous_path: string?, -- an exact switch Tern saw before we read the new feed
	previous_look: number?, -- start of the inspect that named the new file
	identity: Contracts.TurnFacts?, -- the exact session before the first read
	-- The classifier wants the transcript's whole visible text for this
	-- finished turn (its id) while the feed is fresh: next_extract reads the
	-- transcript for it, out of the feed's turn. `blocks_for`: the turn it
	-- was asked for last, so each turn is asked once.
	want_blocks: string?,
	blocks_for: string?,
	feed_key: string?,
	feed_seq: number?,
	feed_value: any?,
	detail_facts: Contracts.TurnFacts?,
	read_gen: number?, -- grows when the transcript read must start over; a read in its slices stops
}

local links: { [number]: Link } = {}
local feed_reader: any = nil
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
-- The versions look. `info` is each omp pane's last `tern process --json`
-- answer (the launch is built from it with the pane's current session file and
-- build stamp, so neither needs a look); `due` is when a pane's process is
-- looked at again (`tern.now()`), after an event that may have changed it;
-- `looked` is when it last was; `program` is what `tern inspect` said each
-- pane runs. `latest` and `bin` are the newest omp and its binary; `latest_at`
-- when Tern's state file was last read, `version_at` when `omp --version` last
-- ran. `dirty` asks for `versions` to be built and compared again. `moves`
-- is each pane an agent moved out of with its pane now, `parted` what this
-- run knew of each pane that closed in the last Moves.PARTED_S: its facts and
-- its reason (lib/moves.luau).
local Proc = {
	-- The session files of every running omp pane in every window: `open`
	-- from the open windows' last complete look (Proc.look_closed), `closed`
	-- from the newest complete background look (run_background keeps it
	-- current); nil while a window's panes are unknown. `at`: the open
	-- windows' look. Probing.live_sessions reads it.
	live = nil :: { open: { string }, closed: { string }, at: number }?,
	-- The closed windows' running sessions from the last background look
	-- that every closed window's key answered, and when it started; nil after
	-- a look that failed or left a key unknown.
	background_live = nil :: { files: { string }, started: number }?,
	priority_read = {} :: { [string]: boolean }, -- the last read used the open-card priority, by lane
	read_order = 0,
	info = {} :: { [number]: any },
	due = {} :: { [number]: number },
	fed = {} :: { [number]: number }, -- by pane: the pid of the omp whose feed came last
	unanswered = {} :: { [number]: number }, -- by pane: the looks in a row that gave no answer
	looked = {} :: { [number]: number },
	program = {} :: { [number]: string },
	-- The panes whose link went and whose transcript memos are not yet
	-- forgotten: when it went (tern.now()), or true once a later look shows
	-- that no omp is there (`Proc.confirm_unlinked`).
	unlinked = {} :: { [number]: number | boolean },
	latest = nil :: string?,
	bin = nil :: string?,
	-- A window's request not yet answered by a stored look, by kind
	-- (`Proc.requested`).
	owed = {} :: { [string]: { at: number, left: number } },
	-- The session files the windows last reported (kv `omp_files`), and whether
	-- a change there still waits for a look to start.
	files = nil :: { [string]: any }?,
	look_due = false,
	-- A Return-key look can also serve a periodic pane look that falls due.
	client_look = nil :: ("pending" | "shared")?,
	-- Start of the pane look that the next Return-key look can join.
	offered_at = nil :: number?,
	-- By pane: the sessions omp left and the one its feed names since
	-- (`Proc.sessions`), for the seconds in which Tern still names the old one.
	switched = {} :: { [number]: { from: { [string]: number }, to: string, at: number, first: number?, confirmed: number? } },
	other_started = {} :: { [number]: number },
	identify_at = nil :: number?, -- tern.now() of the last identity probe
	identify = nil :: any,
	latest_at = -math.huge,
	version_at = -math.huge,
	dirty = false,
	restored = { turns = false, cache = false, past = fixture.enabled },
	restore_at = -math.huge,
	moves = {} :: { [number]: number },
	parted = {} :: { [number]: { facts: Contracts.TurnFacts?, settled: { turn: string, reason: Contracts.Reason, session: string?, forked: { string }?, cleared: boolean?, at: number? }?, at: number } },
	-- The idle lane's closed sessions (lib/recent_closed.luau), set below:
	-- `look_closed` after each inspect, `closed_busy` while the other open
	-- windows' inspect runs.
	note_closed = function(_now: number, _panes: { any }, _settled: boolean, _inspected: { [string]: boolean }) end,
	fixture_closed = function(_now: number) end,
	look_closed = function(_info: any, _started: number) end,
	keep_awake = function(_window: string, _rows: { any }, _started: number) end,
	closed_busy = false,
	silent_looks = {} :: { [string]: number }, -- by window key: the background looks in a row that it did not answer
	window_keys = function(): { string } return {} end,
	-- The panes of the other open windows' last answers, by window key.
	others = {} :: { [string]: { panes: { any }, started: number, turn: number } },
	answers = 0, -- of the other windows, counted: a later one is newer
	-- The first window's newest answer: what a late one of theirs joins.
	first = nil :: any,
	first_at = -math.huge,
	every_pane = function(info: any): any return info end,
	closed_windows = "", -- the open windows of the last look, encoded
	closed_layout_at = -math.huge, -- when they last changed (tern.now() ms)
	background_ok = -math.huge, -- when the last background look that finished well started (tern.now() ms)
	background_gen = 0, -- the background looks that finished well
	background_answered = {} :: { [string]: boolean }, -- the window keys the last of them answered for
	background_read = {} :: { [string]: number }, -- by closed window key, os.time() a look last read its sessions
	-- The mid-turn requests the classifier found that the last run stored in
	-- `turns_v2` (facts.midturn), by pane: a reload or a new primary takes
	-- each one back while its text is still the pane's newest
	-- (Classify.settle_mid), so it neither asks the classifier again nor
	-- leaves the queue for a moment.
	mid_seed = {} :: { [number]: Contracts.Reason },
	-- The omps on other hosts whose panes a window here shows
	-- (lib/remote_feed.luau), and their panes at this tick.
	remote = require("./lib/remote_feed").new(tern),
	remote_rows = {} :: { [number]: any },
	-- Until then (tern.now() ms) what the last run stored for a remote pane
	-- stands though no window named the pane yet: its host can be offline.
	carry_until = 0,
}
local versions_at = -math.huge
local versions_busy = false
local versions_request = 0
local versions_published = ""
-- The transcript look: when every linked transcript was last looked at, and
-- the `checked` time and facts of each pane's `cache` entry as last stored.
local Stat = {
	sweep_at = -math.huge,
	shown = {} :: { [number]: { checked: number, facts: string } },
}
-- Whether `turns_v2` may need storing again (see `publish_turns`).
local turns_dirty = false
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
		tern.log.warn("simul host:", ...)
	end
end

-- The Tern CLI: kv `tern`, else the first of the places the app and its link
-- live (lib/inspect.luau).
local function tern_cli(): string?
	return Inspect.cli(tern)
end

-- The folder omp keeps sessions in: kv `sessions_dir`, else the active profile.
local function sessions_dir(): string?
	local configured = tern.kv.get("sessions_dir")
	if type(configured) == "string" and configured ~= "" then
		return configured
	end
	return require("./lib/omp_agent").sessions(tern.getenv, tern.fs.exists)
end

-- The newest transcripts by modification time in each folder given, newest
-- first, at most 20: one line "<folder>\t<path>\t<cwd>" each, where <cwd> is
-- the folder the session header names (JSON-escaped; empty when none of
-- the first five lines is a record of type `session`, which omp writes
-- with `type` first). A name's date says when a session began; the
-- file written last is the live one. omp gives `/a:b`, `/a/b` and `/a-b`
-- one session folder, so the header says whose a transcript is
-- (cache.newest_for).
local NEWEST_SCRIPT = [==[
PATH=/usr/bin:/bin
for d in "$@"; do
  ls -t -- "$d"/*.jsonl 2>/dev/null | head -n 20 | D=$d awk '
    { f = $0; c = ""; n = 0
      while (n < 5 && (getline line < f) > 0) {
        n++
        if (line ~ /^[ \t]*\{[ \t]*"type"[ \t]*:[ \t]*"session"[ \t]*[,}]/) {
          if (match(line, /"cwd"[ \t]*:[ \t]*"([^"\\]|\\.)*"/)) {
            c = substr(line, RSTART, RLENGTH)
            sub(/^"cwd"[ \t]*:[ \t]*"/, "", c)
            c = substr(c, 1, length(c) - 1)
          }
          break
        }
      }
      close(f)
      print ENVIRON["D"] "\t" f "\t" c }'
done
]==]

-- The folder omp names after a working directory, when it exists.
local function folder_of(cwd: string, canon: (string) -> string): string?
	local root = sessions_dir()
	if root == nil then return nil end
	for _, slug in cache.slugs(cwd, HOME, canon) do
		local dir = root .. "/" .. slug
		if tern.fs.exists(dir) then
			return dir
		end
	end
	return nil
end

-- The window keys whose omp maps to read: the numbered ones, as far as the
-- background look probes, the quick terminal's, and any other open one.
function Proc.window_keys(): { string }
	local keys = simul.background_keys({}, math.max(#Contracts.WINDOW_NAMES, background_high))
	table.insert(keys, "quick")
	for key in background_windows do
		if not table.find(keys, key) then
			table.insert(keys, key)
		end
	end
	return keys
end

-- The omp panes the windows reported (pane and working directory), from kv:
-- each window's map, of panes Tern lists. A closed window's map is its last
-- word, so once a background look read that window, only the panes it found
-- an omp in count; that of a window it found no sessions kept for counts for
-- nothing. An open window's map wins over a closed one's, and both
-- over `omp`, which a window half of an older Simul still writes.
local function omp_panes(bg: any): { { pane: number, cwd: string } }
	local looked: { [string]: boolean } = {}
	local running: any = {}
	local gone: { [string]: boolean } = {}
	if type(bg) == "table" and type(bg.gone) == "table" then
		for _, key in bg.gone do
			gone[key] = true
		end
	end
	if type(bg) == "table" and type(bg.closed) == "table" and type(bg.panes) == "table" then
		running = bg.panes
		for _, key in bg.closed do
			looked[key] = true
		end
	end
	local cwds: { [number]: string } = {}
	local function take(key: string, closed: string?)
		local raw = tern.kv.get(key)
		if type(raw) ~= "table" then
			return
		end
		for text, cwd in raw do
			local pane = tonumber(text)
			if pane ~= nil and listed[pane] and type(cwd) == "string" and cwd ~= "" then
				local row = if closed ~= nil then running[text] else nil
				if closed == nil or (type(row) == "table" and row.window == closed) then
					cwds[pane] = cwd
				end
			end
		end
	end
	take(OMP_KEY)
	local windows = Proc.window_keys()
	for _, open_ones in { false, true } do
		for _, window in windows do
			-- Before the first inspect no window is known to be closed.
			local open = next(background_windows) == nil or background_windows[window] == true
			if open == open_ones and (open or not gone[window]) then
				take(Contracts.omp_key(window), if not open and looked[window] then window else nil)
			end
		end
	end
	local out: { { pane: number, cwd: string } } = {}
	for pane, cwd in cwds do
		table.insert(out, { pane = pane, cwd = cwd })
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
	local panes = omp_panes(tern.kv.get(BACKGROUND_KEY))
	-- Use the same local folder keys here and in cache.fallback.
	local canon = cache.session_path(tern.runtime.os)
	local folders: { [string]: string } = {}
	local list: { string } = {}
	local listed_folder: { [string]: boolean } = {}
	for _, row in panes do
		local key = canon(row.cwd)
		if exact[row.pane] == nil and folders[key] == nil then
			local dir = folder_of(row.cwd, canon)
			if dir ~= nil then
				folders[key] = dir
				if not listed_folder[dir] then
					listed_folder[dir] = true
					table.insert(list, dir)
				end
			end
		end
	end
	-- `answered`: whether the transcript listing answered (or nothing needed it).
	-- A listing that failed or timed out is no proof that a transcript changed
	-- (as for a failed look, run_inspect): each pane it was for keeps its link.
	local function finish(found: { [string]: { cache.Listed } }, answered: boolean)
		relinking = false
		local out: { [number]: Link } = {}
		local function put(pane: number, via: string, path: string?)
			-- The look or its directory listing can outlive the pane.
			-- Still reserve every exact path in cache.fallback below.
			if not listed[pane] or Proc.remote_rows[pane] ~= nil then return end
			local old = links[pane]
			if old ~= nil and old.path == path and (path ~= nil or old.via == via) then
				old.via = via
				out[pane] = old
			else
				local previous = if via == "exact" and old ~= nil and old.via == "exact" then old.path else nil
				if previous ~= nil and path ~= nil and Feed.session_id(previous) ~= Feed.session_id(path) then
					-- Even an unwritten session replaces the old card's message.
					-- Do not resurrect a pre-reload turn on a return to its file.
					carried_turns[pane], carried_cache[pane] = nil, nil
					Transcript.forget(pane)
				end
				out[pane] = {
					via = via, path = path, level = 1, previous_path = previous,
					previous_look = if previous ~= nil then Proc.other_started[pane] or Proc.first_at else nil,
				}
			end
		end
		for pane, path in exact do
			put(pane, "exact", path)
		end
		local function newest(cwd: string): string?
			local dir = folders[canon(cwd)]
			return if dir ~= nil then cache.newest_for(found[dir], cwd, canon) else nil
		end
		for pane, match in cache.fallback(panes, exact, newest, canon) do
			put(pane, match.via, match.path)
		end
		if not answered then
			-- As cache.fallback: a transcript Tern now names exactly for some
			-- pane is that pane's, never a kept directory match.
			local taken: { [string]: boolean } = {}
			for _, path in exact do
				taken[canon(path)] = true
			end
			for _, row in panes do
				local old = links[row.pane]
				if listed[row.pane] and out[row.pane] == nil and old ~= nil and exact[row.pane] == nil and folders[canon(row.cwd)] ~= nil
					and (old.path == nil or not taken[canon(old.path)]) then
					out[row.pane] = old
				end
			end
		end
		-- A link that goes keeps its facts a while; drop_pane adds its reason
		-- (lib/moves.luau).
		for pane, link in links do
			if out[pane] == nil and link.via ~= "remote" then
				Proc.unlinked[pane] = tern.now()
				if link.facts ~= nil then
					Proc.parted[pane] = { facts = link.facts, at = os.time() }
				end
			end
		end
		-- Tern's inspect sees this machine's panes only: a remote pane's link
		-- comes from the windows (`step`).
		for pane, link in links do
			if link.via == "remote" and out[pane] == nil then
				out[pane] = link
			end
		end
		for pane in out do
			Proc.unlinked[pane] = nil
		end
		links = out
		-- A link that went or came changes what `turns_v2` and `versions` hold.
		turns_dirty = true
		Proc.dirty = true
		local paths: { [number]: string } = {}
		for pane, link in out do
			if link.path ~= nil and link.via ~= "remote" then
				paths[pane] = link.path
			end
		end
		Transcript.set_sessions(paths)
		if inspected then
			-- This run has looked: a pane with no transcript has nothing to carry.
			-- It says nothing about another host's panes (`step`).
			for pane, entry in carried_cache do
				if out[pane] == nil and entry.via ~= "remote" then
					carried_cache[pane] = nil
				end
			end
			for pane, facts in carried_turns do
				if out[pane] == nil and facts.remote == nil then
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
		finish({}, true)
		return
	end
	relinking = true
	local args: { string } = { "/bin/sh", "-c", NEWEST_SCRIPT, "sh" }
	for _, dir in list do
		table.insert(args, dir)
	end
	local started, err = pcall(function()
		require("./lib/deadline").run(tern, args, { timeout_ms = TAIL_TIMEOUT_MS }, function(result: ProcessResult, _cx: any)
			local found: { [string]: { cache.Listed } } = {}
			local listed = result.status == 0 and result.timed_out ~= true
			if listed then
				found = cache.listed(result.stdout)
			else
				warn_once("newest", "listing transcripts failed", result.status, result.stderr)
			end
			local ok, failure = pcall(finish, found, listed)
			if not ok then
				relinking = false
				warn_once("relink", "cannot link transcripts", tostring(failure))
			end
		end)
	end)
	if not started then
		warn_once("newest-spawn", "cannot run /bin/sh", tostring(err))
		finish({}, false)
	end
end

-- Asks Tern for the transcript of each pane; runs `done(info)` with the decoded
-- answer, or nil when it could not be had (lib/inspect.luau; it never raises,
-- so the busy flag its callers set is always cleared).
local function inspect(done: (info: any?) -> ())
	Inspect.run(tern, INSPECT_TIMEOUT_MS, warn_once, done)
end

-- Stores the omp panes in no tab (`parked`) when they changed. One Tern does
-- not list needs you as a closed window's agent does (lib/background.luau):
-- its entry carries `since` (when it went quiet), `seen` and `needs`.
local function publish_parked(info: any)
	if not primary.owns() then return end
	local Background = require("./lib/background")
	local ok_prev, prev = pcall(tern.kv.get, "parked")
	local held: { [string]: any } = if ok_prev and type(prev) == "table" and type(prev.panes) == "table" then prev.panes else {}
	Background.merge(held, Background.PARKED)
	local now = os.time()
	local panes: { [string]: any } = {}
	local found: { [number]: boolean } = {}
	for pane, row in simul.parked_panes(info) do
		local key = tostring(pane)
		local quiet = now - math.floor(row.quiet_ms / 1000)
		local was = held[key]
		local since = if type(was) == "table" and type(was.since) == "number" and was.working == row.working
				and (row.working or math.abs(was.since - quiet) <= 2)
			then was.since
			else (if row.working then now else quiet)
		local seen, needs = Background.note(pane, now, row.working, if row.working then now else since, Background.PARKED)
		panes[key] = { title = row.title, cwd = row.cwd, file = row.file, working = row.working, since = since, seen = seen, needs = needs }
		found[pane] = true
	end
	Background.keep(found, { [Background.PARKED] = true })
	local encoded = tern.json.encode(panes)
	if encoded ~= parked_published then
		require("./lib/kv").set(host_api, "parked", { panes = panes })
		parked_published = encoded
	end
end

-- Notes the open windows of an inspect answer: a window that opened or closed
-- asks for a background look at once, and the probe reaches past the highest
-- key seen open.
local function note_windows(info: any)
	local open = simul.open_windows(info)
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

-- Notes what each pane runs by an inspect answer: a pane whose program,
-- session file or exit changed has its process looked at again (an omp that
-- is its pane's own program has no shell to report a command start or end).
-- So has one that Tern hibernated or woke: that stops its omp or starts
-- another one, and tells plugins of neither.
local function note_programs(info: any)
	if type(info) ~= "table" or type(info.panes) ~= "table" then
		return
	end
	local seen: { [number]: string } = {}
	for _, row in info.panes do
		if type(row) == "table" and type(row.pane) == "number" then
			local what = tostring(row.program) .. "\1" .. tostring(row.exited) .. "\1" .. tostring(row.omp_session_file) .. "\1" .. tostring(row.hibernated == true)
			local before = Proc.program[row.pane]
			if before ~= nil and before ~= what then
				Proc.due[row.pane] = tern.now()
			end
			seen[row.pane] = what
		end
	end
	Proc.program = seen
end

-- A link can be missing for one look. A later `tern inspect`, asked after the
-- link went, that lists the pane with no session file says the omp is gone:
-- `step_turns` then forgets its transcript. An exited or hibernated omp's card
-- still shows what it said.
function Proc.confirm_unlinked(rows: { any }, asked: number)
	for _, row in rows do
		if type(row) == "table" then
			local went = Proc.unlinked[row.pane]
			if type(went) == "number" and went < asked and (row.omp_session_file == nil or row.omp_session_file == "")
				and row.exited == nil and row.hibernated ~= true then
				Proc.unlinked[row.pane] = true
			end
		end
	end
end

-- The first window's inspect answer with the other open windows' panes: its
-- own word wins for a pane that moved to it since their answers, and between
-- two of them the newer answer does.
function Proc.every_pane(info: any): any
	table.clear(Proc.other_started)
	if next(Proc.others) == nil or type(info.panes) ~= "table" then
		return info
	end
	-- A decoded answer's table can be protected: `table.clone` refuses it.
	local rows: { any } = {}
	local first: { [any]: boolean } = {}
	for _, row in info.panes do
		table.insert(rows, row)
		if type(row) == "table" and row.pane ~= nil then
			first[row.pane] = true
		end
	end
	local holder: { [number]: any } = {}
	for _, other in Proc.others do
		for _, row in other.panes do
			if type(row) == "table" and type(row.pane) == "number" and not first[row.pane] then
				local held = holder[row.pane]
				if held == nil or other.turn > held.turn then holder[row.pane] = other end
			end
		end
	end
	for _, other in Proc.others do
		for _, row in other.panes do
			if type(row) == "table" and type(row.pane) == "number" and holder[row.pane] == other then
				if type(row.omp_session_file) == "string" and row.omp_session_file ~= "" then
					Proc.other_started[row.pane] = other.started
				end
				table.insert(rows, row)
			end
		end
	end
	return { panes = rows }
end

-- The session file of each pane as Tern names it, but the one omp's own feed
-- names while Tern is behind it (`poll_feeds`).
Proc.SWITCH_S = 30
function Proc.adopt(pane: number, previous: string, to: string, now: number, first: number?)
	-- Two switches in a row: Tern can still name the first session.
	local last = Proc.switched[pane]
	if last ~= nil and last.to == to then return end
	local from = if last ~= nil and last.to == previous then last.from else {}
	-- Repeated switches must not extend the lifetime of every older file.
	for path, left in from do
		if now - left >= Proc.SWITCH_S then from[path] = nil end
	end
	from[previous] = now
	from[to] = nil
	Proc.switched[pane] = { from = from, to = to, at = now, first = first }
end

function Proc.sessions(all: any): { [number]: string }
	local out = cache.sessions(all)
	for pane, switch in Proc.switched do
		-- A merged answer can still contain an older window's snapshot.
		-- Only a look started after agreement can report a return.
		local path = out[pane]
		local started = Proc.other_started[pane] or Proc.first_at
		local now = os.time()
		if now - switch.at >= Proc.SWITCH_S or path == nil then
			Proc.switched[pane] = nil
		elseif path == switch.to then
			-- Merging a cached row again is not a second confirmation.
			if started > (switch.confirmed or switch.first or -math.huge) then
				switch.confirmed = started
			end
		elseif switch.from[path] and now - switch.from[path] < Proc.SWITCH_S then
			-- If inspect led the feed, its first answer already counts. Until
			-- another look agrees, a still-live feed can refute a stale Tern ID.
			local agreed = switch.confirmed or switch.first
			local stale = agreed == nil or started <= agreed
			if not stale and switch.confirmed == nil then
				local current = feed_reader:read(switch.to, now)
				stale = current ~= nil and (current.pane == nil or current.pane == pane)
			end
			if stale then
				out[pane] = switch.to
			else
				Proc.switched[pane] = nil
			end
		else
			Proc.switched[pane] = nil
		end
	end
	return out
end

local function run_inspect(clients_only: boolean)
	if clients_only then
		Proc.client_look = "pending"
	else
		inspect_busy = true
		-- A new pane or a changed session needs a look that starts after
		-- the change. Only the periodic look can join an earlier one.
		if Proc.client_look == "pending" and not Proc.look_due then
			Proc.client_look = "shared"
			return
		end
		Proc.look_due = false
	end
	local started = tern.now()
	local started_s = os.time()
	if not clients_only then Proc.offered_at = started end
	inspect(function(info: any?)
		local panes = not clients_only or Proc.client_look == "shared"
		if clients_only then Proc.client_look = nil end
		if panes then
			Proc.offered_at = nil
			inspect_busy = false
			inspect_at = tern.now()
		end
		-- Whether a phone is attached: the roster's Return key (lib/return_key.luau).
		local ReturnKey = require("./lib/return_key")
		ReturnKey.note(ReturnKey.phone_attached(info), started, ReturnKey.kinds(info))
		if ReturnKey.clients.seen ~= nil then pcall(ReturnKey.clients.seen, ReturnKey.conns(info)) end
		if not panes then return end
		-- A look that failed is no proof that a transcript changed (as for the
		-- watchdog below): the last answer stands, so no link is reset and no
		-- pane's facts blank until it is read again.
		if type(info) ~= "table" or type(info.panes) ~= "table" then info = nil end
		local all = info
		if info ~= nil then
			Proc.first, Proc.first_at = info, started
			Proc.confirm_unlinked(info.panes, started)
			local open = simul.open_windows(info)
			if open ~= nil then
				for window in Proc.others do
					if not open[window] then
						Proc.others[window] = nil
					end
				end
			end
			all = Proc.every_pane(info)
			exact = Proc.sessions(all)
			inspected = true
		else
			-- No answer: the live sessions of every window are unknown.
			Proc.live = nil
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
			local ok_programs, failure_programs = pcall(note_programs, all)
			if not ok_programs then
				warn_once("programs", "cannot note the panes' programs", tostring(failure_programs))
			end
			local ok_closed, failure_closed = pcall(Proc.look_closed, info, started_s)
			if not ok_closed then
				warn_once("recent-closed", "cannot keep the closed sessions", tostring(failure_closed))
			end
		end
	end)
end

-- The roster looks at once when a key or a tap comes while its pane has a
-- phone's size (lib/return_key.luau `check`), and every 1.5 seconds while no
-- phone was found (`watch`). Every pane look already checks the clients.
-- Count a shared look once. A slow pane look cannot take the next watch
-- too, and one started before a resize cannot rule out a phone at that size.
do
	local ReturnKey = require("./lib/return_key")
	ReturnKey.clients.look = function(): boolean
		if Proc.client_look ~= nil then
			return false
		end
		local offered = Proc.offered_at
		if offered ~= nil then
			Proc.offered_at = nil
			local current = true
			for ui in ReturnKey.clients.small do
				if ui.touch_since ~= nil and ui.touch_since >= offered then
					current = false
					break
				end
			end
			if current then return true end
		end
		run_inspect(true)
		return true
	end
	local function watch()
		-- Armed first, so an error below never stops the loop.
		tern.timer(500, watch)
		ReturnKey.watch(tern.now())
	end
	tern.timer(500, watch)
end

-- Applies one transcript's read to its link. `text` is the tail, at most
-- `bytes` long; `size` and `mtime` are what `stat` said.
local function apply_tail(link: Link, size: string, mtime: string, text: string, bytes: number, now: number)
	-- The file may have grown since `stat`: a tail of the full length starts
	-- inside a line either way.
	local truncated = #text >= bytes or (tonumber(size) or 0) > #text
	local entries = cache.entries(text, truncated, function(line: string): any
		local ok, value = pcall(tern.json.decode, line)
		return if ok then value else nil
	end, KEEP)
	local obs = cache.observe(entries)
	if obs == nil and truncated and link.level < #TAIL_BYTES then
		-- Not one complete turn fit in the tail: look again with a longer one.
		-- What the last read found stands until then, so the stored entry does
		-- not blank and come back.
		link.level += 1
		link.size, link.mtime = nil, nil
		return
	end
	link.obs = obs
	link.checked = now
	local version = cache.runtime_version(entries)
	if version ~= link.version then
		link.version = version
		Proc.dirty = true
	end
	link.written = cache.written(entries)
	link.size, link.mtime = size, mtime
	if obs ~= nil then
		-- A turn that used the cache was found: the next read starts at the
		-- shortest tail again. One large tool output had kept a working agent's
		-- reads at 4 MB for good.
		link.level = 1
	end
end

-- Stats `paths` with one `stat` process. `done(found, gone)` gets the size
-- and mtime of each file it read, by path, and the paths it could not read; a
-- path in neither (the process failed or timed out) tells nothing. Returns
-- whether the process started.
local function stat_files(paths: { string }, done: (found: { [string]: { size: string, mtime: string } }, gone: { [string]: boolean }) -> ()): boolean
	local args: { string } = { "/usr/bin/stat", STAT_FLAG, STAT_FORMAT, "--" }
	for _, path in paths do
		table.insert(args, path)
	end
	local started, err = pcall(function()
		tern.process.run(args, { timeout_ms = TAIL_TIMEOUT_MS }, function(result: ProcessResult, _cx: any)
			local found: { [string]: { size: string, mtime: string } } = {}
			local gone: { [string]: boolean } = {}
			if not result.timed_out then
				for line in string.gmatch(result.stdout, "[^\n]+") do
					local size, mtime, path = string.match(line, "^(%d+) (%d+) (.+)$")
					if size ~= nil and mtime ~= nil and path ~= nil then
						found[path] = { size = size, mtime = mtime }
					end
				end
				-- `stat` names each file it cannot read on stderr and goes on.
				if result.status ~= 0 then
					for _, path in paths do
						if found[path] == nil and string.find(result.stderr, path, 1, true) ~= nil then
							gone[path] = true
						end
					end
				end
			else
				warn_once("stat", "stat of the transcripts timed out")
			end
			done(found, gone)
		end)
	end)
	if not started then
		warn_once("stat-spawn", "cannot run stat", tostring(err))
	end
	return started
end

-- Whether a pane's transcript is looked at this tick: while its agent works,
-- for RECENT_S after the agent's state or the file changed, while no window
-- has a state for it (`since` in tern.kv, the windows' own record), and until
-- a read settled. An idle agent's file does not change.
local function wanted(pane: number, link: Link, since: { [string]: any }, now: number): boolean
	if link.size == nil or (link.changed ~= nil and now - link.changed < RECENT_S) then
		return true
	end
	local spell = since[tostring(pane)]
	if type(spell) ~= "table" or type(spell.at) ~= "number" then
		return true
	end
	return spell.state == "working" or now - spell.at < RECENT_S
end

-- Reads the tails of `queue` (the transcripts whose size or mtime changed),
-- one `tail` process at a time, each applied in its own callback, so a first
-- read after a load, when every tail is new, never applies them all in one
-- call and none is dropped to be read again. Clears `tail_busy` at the end.
local function read_tails(queue: { { pane: number, link: Link, size: string, mtime: string } }, now: number)
	local i = 0
	local next_tail: () -> ()
	local function start_tail(job: { pane: number, link: Link, size: string, mtime: string }): boolean
		local link = job.link
		local bytes = TAIL_BYTES[link.level]
		local started, err = pcall(function()
			tern.process.run({ "/usr/bin/tail", "-c", tostring(bytes), "--", link.path :: string }, { timeout_ms = TAIL_TIMEOUT_MS }, function(result: ProcessResult, _cx: any)
				local ok, failure = pcall(function()
					if result.status ~= 0 or result.timed_out then
						-- Its size stays as it was, so the next look reads it again.
						warn_once("tail", "transcript read failed", result.status, result.timed_out, result.stderr)
					elseif links[job.pane] == link then
						if link.feed_fresh then
							-- Detail fallback must not replace the feed's cache or version.
							if link.feed_detail then
								link.size, link.mtime = job.size, job.mtime
							end
						else
							apply_tail(link, job.size, job.mtime, result.stdout, bytes, now)
						end
						-- A read that settled (its size is kept) replaces the carried
						-- entry; one that asks for a longer tail does not yet.
						if link.size ~= nil then
							carried_cache[job.pane] = nil
						end
					end
					kick_extract()
				end)
				if not ok then
					warn_once("tail-apply", "cannot apply a transcript read", tostring(failure))
				end
				next_tail()
			end)
		end)
		if not started then warn_once("tail-spawn", "cannot run tail", tostring(err)) end
		return started
	end
	next_tail = function()
		while i < #queue do
			i += 1
			local job = queue[i]
			local link = job.link
			if links[job.pane] ~= link or link.path == nil then continue end
			if link.feed_fresh then
				-- The feed owns the cache and version: detail only needs the stat.
				if link.feed_detail then link.size, link.mtime = job.size, job.mtime end
			elseif start_tail(job) then
				return
			end
		end
		tail_busy = false
		kick_extract()
	end
	next_tail()
end

-- Looks at the linked transcripts that can have changed (`wanted`; all of them
-- every SWEEP_S) with one `stat`, and reads the tails of those whose size or
-- mtime changed. A quiet roster costs one small `stat` a minute.
local function run_tails(now: number, since: { [string]: any })
	local sweep = now - Stat.sweep_at >= SWEEP_S
	local panes_of: { [string]: { number } } = {}
	local paths: { string } = {}
	for pane, link in links do
		local path = link.path
		if path ~= nil and (not link.feed_fresh or link.feed_detail) and (link.via == "exact" or link.via == "cwd") and (sweep or wanted(pane, link, since, now)) then
			local list = panes_of[path]
			if list == nil then
				list = {}
				panes_of[path] = list
				table.insert(paths, path)
			end
			table.insert(list, pane)
		end
	end
	if sweep then
		Stat.sweep_at = now
	end
	if #paths == 0 then
		return
	end
	table.sort(paths)
	tail_busy = true
	local started = stat_files(paths, function(found, gone)
		local queue: { { pane: number, link: Link, size: string, mtime: string } } = {}
		local ok, failure = pcall(function()
			for _, path in paths do
				for _, pane in panes_of[path] do
					local link = links[pane]
					local seen = found[path]
					if link == nil or link.path ~= path or (link.feed_fresh and not link.feed_detail) then
						continue
					elseif seen ~= nil and seen.size == link.size and seen.mtime == link.mtime then
						link.checked = now
					elseif seen ~= nil then
						-- `checked` moves only once the tail is applied: a read the
						-- windows trust must hold the file as it is now.
						link.changed = now
						table.insert(queue, { pane = pane, link = link, size = seen.size, mtime = seen.mtime })
					elseif gone[path] and not link.feed_fresh then
						-- A missing file is not evidence that the carried facts are empty.
						link.size, link.mtime = nil, nil
					end
				end
			end
			-- The transcript an open card waits for is not read before its tail
			-- (next_extract needs its size), so its tail goes first too.
			for i, job in queue do
				if i > 1 and Transcript.waited_for(job.pane) then
					table.insert(queue, 1, table.remove(queue, i) :: any)
					break
				end
			end
		end)
		if not ok then
			warn_once("stat-apply", "cannot apply a transcript look", tostring(failure))
		end
		read_tails(queue, now)
	end)
	if not started then
		tail_busy = false
	end
end

-- Turn facts ---------------------------------------------------------------------
--
-- For each linked transcript whose size or mtime changed (the tail read above
-- stats them; the prototype's performance scenario stats its own files), one
-- bounded reader process (lib/transcript.luau) gives the new candidate lines.
-- They are decoded, folded into `TurnFacts` and published as `turns_v2`. A
-- finished turn then gets its reason: a blocked to-do, else the classifier
-- (lib/gateway.luau), else phrase rules.

local FIXTURE = fixture.enabled
-- The prototype runs the classifier only when asked; a real session always does.
local CLASSIFY = not FIXTURE or tern.getenv("SIMUL_CLASSIFY") == "1"

-- The prototype's synthetic transcripts, by pane.
local fx_links: { [number]: Link } = {}
local fx_active = false
local fx_stat_busy = false

local function sources(): { [number]: Link }
	return if FIXTURE then fx_links else links
end

-- One transcript read at a time from this machine's disk, and one from each
-- other host: a slow one holds up no other's cards.
local extracting: { [string]: boolean } = {}
local function lane_of(link: Link): string
	return if link.via == "remote" then "remote:" .. (link.host or "") else "local"
end
local turns_at = -math.huge
local turns_published: string? = ""
-- The `at` of the last `turns_v2` stored: each store takes a later one, so a
-- window can tell a new value by it without encoding the value.
local turns_stamp = 0

-- Reasons by pane: the finished turn each was set for. `attempted` is the
-- newest turn the reasons were started for, so no turn is classified twice;
-- `pending` holds the turns waiting for the classifier.
-- `at` is when the turn's message was written (`turn_at`), for the requests a
-- later reminder points back to (Reasons.earlier).
local settled: { [number]: { turn: string, reason: Contracts.Reason, session: string?, forked: { string }?, cleared: boolean?, at: number? } } = {}
local attempted: { [number]: string } = {}
type PendingTurn = { turn: string, at: number, queued: number, wait: Link? }
local pending: { [number]: PendingTurn } = {}
-- The turn whose classifier input fell back to the feed's reply ends, by pane
-- (logged once per turn).
local logged_turn: { [number]: string } = {}
-- The panes whose turn the classifier reads now: one request each, at most
-- lib/gateway.luau MAX_IN_FLIGHT in all. A pane's newer turn waits for its
-- older one, so the newer can name the older's requests (Reasons.earlier).
type ClassifierCall = { link: Link, model: string, turn: string?, key: string?, cancel: (() -> ())?, resume: (() -> ())? }
local classifying: { [number]: ClassifierCall } = {}

-- The reasons the last run stored in `turns_v2`, by pane: a reload reuses a
-- reason whose turn is still the pane's finished turn, so no turn is classified
-- twice across reloads. Each is used on the pane's first fold or never.
local stored: { [number]: { turn: string, reason: Contracts.Reason, session: string?, forked: { string }?, cleared: boolean?, at: number? } } = {}
-- Retry each cold value independently. Acquisition must continue if a stored
-- file is unavailable; each publisher waits for restoration or complete new data.
local function restore_values()
	if Proc.restored.turns and Proc.restored.cache and Proc.restored.past then return end
	local now = tern.now()
	if now - Proc.restore_at < 5000 then return end
	Proc.restore_at = now
	local read_store = require("./lib/store").restore
	if not Proc.restored.turns then
		local ok, value = pcall(read_store, host_api, Contracts.TURNS_KEY)
		if ok then
			if type(value) == "table" then
				turns_stamp = math.max(turns_stamp, value.at)
				-- A nonempty store can lose its last pane before the first
				-- publication. The empty signature is then a change too.
				if next(value.panes) ~= nil then turns_published = nil end
				for key, facts in value.panes do
					local pane = tonumber(key)
					local link = if pane ~= nil then sources()[pane] else nil
					if pane ~= nil and not FIXTURE and (not inspected or listed[pane] or facts.remote ~= nil) then
						if link == nil or link.facts == nil then carried_turns[pane] = facts end
						if type(facts.turn) == "string" and type(facts.reason) == "table" and type(facts.reason.kind) == "string" and (facts.reason.source == "signal" or facts.reason.source == "classifier" or facts.reason.source == "rules") then
							stored[pane] = { turn = facts.turn, reason = facts.reason, session = facts.omp_session, forked = facts.forked_from, at = facts.turn_at }
						end
						local seed = Reasons.midturn_seed(facts.midturn)
						if seed ~= nil then
							Proc.mid_seed[pane] = seed
						end
					end
				end
			end
			Proc.restored.turns = true
			turns_dirty = true
		end
	end
	if not Proc.restored.cache then
		local ok, value = pcall(tern.kv.get, "cache")
		if ok then
			if type(value) == "table" and value.v == 1 and type(value.panes) == "table" and not FIXTURE then
				for key, entry in value.panes do
					local pane = tonumber(key)
					local link = if pane ~= nil then links[pane] else nil
					if pane ~= nil and type(entry) == "table" and (not inspected or listed[pane] or entry.via == "remote") and (link == nil or link.checked == nil) then
						carried_cache[pane] = entry
					end
				end
			end
			Proc.restored.cache = true
		end
	end
	if not Proc.restored.past then
		local ok, value = pcall(read_store, host_api, Past.KEY)
		if ok then
			Past.set(Past.read(value))
			Proc.restored.past = true
		end
	end
end

local kick_classify: () -> ()

-- Trim a copy so a size-limited export never discards the host's full facts.
-- `publish_turns` sets `at`; an empty option list keeps its array tag.
local function exported(facts: Contracts.TurnFacts, level: number): Contracts.TurnFacts
	local out: any = table.clone(facts)
	out.at = nil
	if level >= 1 then
		-- The interruption mark and the failure's words go first, also from
		-- the embedded feed: they never displace older facts. The failure
		-- itself stays (a few bytes): its card still says the turn failed.
		if out.stop ~= "error" then out.stop = nil end
		out.error = nil
		local feed = out.feed
		local last = if type(feed) == "table" and type(feed.turn) == "table" then feed.turn.last else nil
		if type(last) == "table" and (last.by_user ~= nil or last.error ~= nil) then
			local Kv = require("./lib/kv")
			local turn = Kv.shallow(feed.turn)
			local cut = Kv.shallow(last)
			cut.by_user = nil
			cut.error = nil
			turn.last = cut
			local copy = Kv.shallow(feed)
			copy.turn = turn
			out.feed = copy
		end
	end
	if level >= 2 then
		out.text = nil
	end
	if level >= 3 then
		out.tool = nil
		out.step = nil
		out.last = nil
	end
	if level >= 4 and out.progress ~= nil then
		out.progress = { done = out.progress.done, total = out.progress.total, unavailable = out.progress.unavailable }
	end
	if out.dialog ~= nil and (level >= 5 or #out.dialog.options == 0) then
		out.dialog = { question = out.dialog.question, options = tern.json.array({}) :: { string } }
	end
	if level >= 6 and out.reason ~= nil then
		local reason = require("./lib/kv").shallow(out.reason)
		reason.need = nil
		reason.earlier = nil
		out.reason = reason
	end
	if level >= 6 and out.midturn ~= nil then
		local midturn = require("./lib/kv").shallow(out.midturn)
		midturn.need = nil
		midturn.requests = nil
		out.midturn = midturn
	end
	if level >= 7 then
		out.prompt_from = nil
	end
	if level >= 8 then
		out.progress = nil
	end
	return out
end

local TRIM_LEVELS = 8

-- Stores `turns_v2` when the facts changed, at most every TICK_MS, under
-- LIMIT.turns_bytes. When the encoded value is over it, the least useful facts
-- go first, one level at a time over the panes whose transcript changed longest
-- ago: the interruption mark and a failure's words, the message times and the turn's text (cards then show Tern's last
-- message), the last tool, the to-do detail (the counts stay), the dialog's
-- options, the reason's sentence, the prompt prefix, the progress. The turn,
-- its time, the message, the dialog's question and the reason's kind stay. A
-- value still over then loses whole panes, oldest first.
--
-- Each pane is encoded once per level, and the value's size is the sum of its
-- parts. Each pane's `at` (the time of its last read) is left out of the
-- comparison: a read that found nothing new stores nothing. The value's own
-- `at` grows with every store and only then.
local function publish_turns()
	if not primary.owns() then return end
	if not Proc.restored.turns then
		if not FIXTURE and not inspected then return end
		for _, link in sources() do
			if link.facts == nil and link.via ~= "remote" then return end
		end
		if not FIXTURE then
			for pane in exact do
				if listed[pane] and links[pane] == nil then return end
			end
		end
		turns_dirty = true
	end
	if not turns_dirty or tern.now() - turns_at < TICK_MS then
		return
	end
	turns_dirty = false
	-- Each pane's facts: this run's read, else what the last run stored, with
	-- the panes agents moved out of read as their panes now.
	local moves = require("./lib/moves")
	local facts_of: { [number]: Contracts.TurnFacts } = {}
	for pane, link in sources() do
		if link.facts ~= nil then
			facts_of[pane] = moves.facts(Feed.kept(link.facts :: Contracts.TurnFacts, link.path, link.via), Proc.moves)
		elseif link.via == "exact" and link.path ~= nil then
			-- Tern can name a session before omp writes its first line. Publish
			-- the identity, not a claim that the conversation is empty. A
			-- reload still keeps the last read of this same session.
			if link.identity == nil then
				local session = Feed.session_id(link.path)
				if session ~= nil then link.identity = { at = os.time(), omp_session = session } end
			end
			local held = carried_turns[pane]
			if held == nil or (held.omp_session ~= nil and link.identity ~= nil and held.omp_session ~= link.identity.omp_session) then
				facts_of[pane] = link.identity
			end
		end
	end
	for pane, facts in carried_turns do
		if facts_of[pane] == nil then
			local link = sources()[pane]
			facts_of[pane] = moves.facts(Feed.kept(facts, if link ~= nil then link.path else nil, if link ~= nil then link.via else nil), Proc.moves)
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
	local stamp = math.max(os.time(), turns_stamp + 1)
	local levels: { [number]: number } = {}
	local outs: { [number]: Contracts.TurnFacts } = {}
	local texts: { [number]: string } = {}
	local sizes: { [number]: number } = {}
	-- What each pane's `"at":<time>,` adds to its encoded facts.
	local at_sizes: { [number]: number } = {}
	local function measure(pane: number)
		local out = exported(facts_of[pane], levels[pane])
		local text = tern.json.encode(out)
		outs[pane], texts[pane] = out, text
		-- `"<pane>":` before it, the comma after it.
		sizes[pane] = #tostring(pane) + 4 + #text + at_sizes[pane]
	end
	-- `{"schema":2,"at":<stamp>,"panes":{}}`: the value with no pane.
	local total = #tern.json.encode({ schema = Contracts.SCHEMA, at = stamp, panes = {} })
	for _, pane in order do
		levels[pane] = 0
		local at = facts_of[pane].at
		at_sizes[pane] = if type(at) == "number" then #tern.json.encode({ at = at }) - 1 else 0
		measure(pane)
		total += sizes[pane]
	end
	local limit = Contracts.LIMIT.turns_bytes
	for level = 1, TRIM_LEVELS do
		if total <= limit then
			break
		end
		for _, pane in order do
			levels[pane] = level
			-- Level 1 drops only the interruption mark and the failure's
			-- words: a pane without them keeps its encoding (no pass of its
			-- own over a big value).
			local facts = facts_of[pane]
			local feed = (facts :: any).feed
			local last = if type(feed) == "table" and type(feed.turn) == "table" then feed.turn.last else nil
			local marked = facts.stop == "aborted" or facts.error ~= nil
				or (type(last) == "table" and (last.by_user ~= nil or last.error ~= nil))
			if level ~= 1 or marked then
				total -= sizes[pane]
				measure(pane)
				total += sizes[pane]
			end
			if total <= limit then
				break
			end
		end
	end
	local dropped: { [number]: boolean } = {}
	for _, pane in order do
		if total <= limit then
			break
		end
		dropped[pane] = true
		total -= sizes[pane]
	end
	table.sort(order)
	local panes: { [string]: Contracts.TurnFacts } = {}
	local parts: { string } = {}
	for _, pane in order do
		if not dropped[pane] then
			local out = outs[pane]
			out.at = facts_of[pane].at
			panes[tostring(pane)] = out
			table.insert(parts, tostring(pane) .. "=" .. texts[pane])
		end
	end
	local signature = table.concat(parts, "\n")
	if signature ~= turns_published then
		-- The signature and the time count only once the store took the value;
		-- a failed write is tried again on the next tick.
		local stored_ok, failure = pcall(require("./lib/store").set, host_api, Contracts.TURNS_KEY, { schema = Contracts.SCHEMA, at = stamp, panes = panes })
		if stored_ok then
			turns_published = signature
			turns_at = tern.now()
			turns_stamp = stamp
			Proc.restored.turns = true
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

-- Keeps `reason` as the reason of `turn` and puts it on the pane's facts. A
-- reason that points back to an earlier message keeps the requests of the
-- pane's turn before (Reasons.earlier), unless that turn is of another
-- conversation (/new, /resume, another omp in the pane): neither session
-- continues the other, by a feed that says what it continues. The same turn
-- recorded again keeps what it had.
local function record(pane: number, turn: string, reason: Contracts.Reason, facts: Contracts.TurnFacts)
	if reason.open_todos == nil then
		reason.open_todos = open_todos(facts)
	end
	local before = settled[pane]
	if before ~= nil and before.turn == turn then
		reason.earlier = reason.earlier or before.reason.earlier
	elseif before ~= nil and not before.cleared and (before.session == nil or facts.omp_session == nil or before.session == facts.omp_session
		or table.find(facts.forked_from or {}, before.session) ~= nil or table.find(before.forked or {}, facts.omp_session) ~= nil
		or facts.feed == nil or facts.feed.forked_from == nil) then
		reason.earlier = Reasons.earlier(before.reason, before.at, reason)
	end
	settled[pane] = { turn = turn, reason = reason, session = facts.omp_session, forked = facts.forked_from, at = facts.turn_at }
	local link = sources()[pane]
	if link ~= nil and link.facts ~= nil and link.facts.turn == turn then
		link.facts.reason = reason
		turns_dirty = true
	end
end

-- The newest omp (defined with the omp version check below); the classifier
-- starts its omp child with it.
local omp_binary: () -> (string?, string?)

-- The model or role the classifier asks (the `classify_model` setting, read
-- again for each turn so a change counts at once); nil when the setting is
-- `off`: the phrase rules answer alone. A false second result means the
-- setting could not be read: neither start a call nor decide it was Off.
local function classify_model(): (string?, boolean)
	if not CLASSIFY then return nil, true end
	local ok, raw = pcall(tern.kv.get, "settings")
	if not ok then return nil, false end
	local model = Contracts.read_model(if type(raw) == "table" then raw.classify_model else nil)
	return if model == "off" then nil else model, true
end

-- The classifier's calls, finished turns and mid-turn requests alike: the
-- request (`ask`), its failure on the settings sheet (`note`) and its time
-- (`stat`). `mid` keeps the mid-turn requests (CONTEXT.md) by pane, below.
type PendingText = { key: string, at: number, queued: number, link: Link, input: Reasons.ClassifyInput }
local Classify = {
	mid = {
		-- The working agent's newest text that the classifier read (`key`:
		-- its time and words), with which model, and the request it found
		-- there (nil: none).
		-- A read that got no answer is read again at `due` (tern.now() ms),
		-- at most LIMIT.classify_tries reads in all.
		judged = {} :: { [number]: { key: string, model: string, reason: Contracts.Reason?, tries: number, due: number? } },
		-- The texts waiting for the classifier. Both kinds share `classifying`.
		pending = {} :: { [number]: PendingText },
	},
}

-- Keeps the classifier's last failure in kv `classifier_v1` for the settings
-- sheet (Contracts.ClassifierFailure; this is its only writer): what is
-- stored after each call is `Contracts.classifier_after`'s (a failure sets
-- it, an answer clears it, a skipped call, the rest after an earlier
-- failure, changes nothing). Nothing is written when it would not
-- change, nor for a call of a model the setting no longer names (calls of
-- two models can overlap since several run at once), nor, while the
-- classifier rests, for a call that did not start the rest: the failure
-- that did stays on the settings sheet, with its end, until the rest ends.
function Classify.note(model: string, kind: string?, why: string?, pause_until: number?, recheck: boolean?)
	if pause_until == nil and require("./lib/gateway").resting() then
		return
	end
	local ok, raw = pcall(tern.kv.get, Contracts.CLASSIFIER_KEY)
	local prev = if ok then Contracts.read_classifier(raw) else nil
	local value, write = Contracts.classifier_after(prev, model, kind, why, os.time(), pause_until, recheck)
	if not write then
		return
	end
	local stored, failure = pcall(require("./lib/kv").set, host_api, Contracts.CLASSIFIER_KEY, value)
	if not stored then
		warn_once("classify-kv", "cannot store the classifier's failure", tostring(failure))
	end
end

-- A kv read can raise while another VM rewrites kv.json: the binary the
-- version look found last stands in. No managed or usual omp: the first on
-- the daemon's PATH. A raise in the gateway leaves the turn to the rules.
function Classify.ask(pane: number, call: ClassifierCall, body: { [string]: any }, done: (any, number) -> ()): (() -> ())?
	local function receive(out: any)
		if classifying[pane] ~= call then return end
		if not primary.owns() then
			Classify.cancel(pane)
			return
		end
		-- Check once for the whole callback, including its note and stats.
		-- If kv is busy, keep the answer in its existing slot. The next
		-- kick checks the model and the pane again before using it.
		local at = tern.now()
		local model, known = classify_model()
		if not known then
			call.resume = function() done(out, at) end
		elseif Classify.current(pane, call, model) then
			done(out, at)
		else
			kick_classify()
		end
	end
	local Gateway = require("./lib/gateway")
	local found, bin = pcall(omp_binary)
	local path = (if found then bin else Proc.bin) or Gateway.on_path()
	local sent, cancel = pcall(Gateway.ask, body, path, Proc.latest, receive)
	if sent then return cancel end
	warn_once("classify-ask", "cannot ask the classifier", tostring(cancel))
	tern.timer(0, function()
		receive({ error = "the classifier could not start: " .. string.sub(tostring(cancel), 1, 100), kind = "transport" })
	end)
	return nil
end

-- Keeps the first request's time, output tokens and outcome in kv
-- `classifier_stats_v1` for the settings row (Contracts.ClassifyStats). A
-- call skipped during a rest after a failure never asked omp, and a call of
-- a model the setting no longer names is not counted for the new one.
function Classify.stat(model: string, ms: number, out: any, ok: boolean)
	if type(out) == "table" and out.kind == "skipped" then
		return
	end
	local usage = if type(out) == "table" and type(out.usage) == "table" then out.usage else nil
	local tokens = if usage ~= nil and type(usage.completion_tokens) == "number" then usage.completion_tokens else nil
	local got, raw = pcall(tern.kv.get, Contracts.CLASSIFY_STATS_KEY)
	local value = Contracts.classify_stats_after(if got then Contracts.read_classify_stats(raw) else nil, model, { ms = math.floor(ms), out = tokens, ok = ok })
	local stored, failure = pcall(require("./lib/kv").set, host_api, Contracts.CLASSIFY_STATS_KEY, value)
	if not stored then
		warn_once("classify-stats", "cannot store the classifier's calls", tostring(failure))
	end
end

-- The turns the classifier did not answer (a timeout, omp skipped after a
-- recent failure, an answer of the wrong shape), by pane. Each keeps the
-- phrase rules' reason until a later read answers: a reason that stayed final
-- let one omp timeout cost every turn that finished in the classifier's ten
-- minutes of rest its classifier marks for good, as the stored reason was
-- reused on each reload (user, daemon restart, 2026-11-20). `due` is when the
-- turn is read again (math.huge while it waits in `pending`); `tries` counts
-- the reads that got no answer.
local missed_turns: { [number]: { turn: string, tries: number, due: number } } = {}

-- Notes a read of `turn` that got no answer: it is read again after
-- TIME.classify_retry_s, at most LIMIT.classify_tries reads in all.
local function missed(pane: number, turn: string)
	local before = missed_turns[pane]
	local tries = (if before ~= nil and before.turn == turn then before.tries else 0) + 1
	missed_turns[pane] = if tries < Contracts.LIMIT.classify_tries
		then { turn = turn, tries = tries, due = tern.now() + Contracts.TIME.classify_retry_s * 1000 }
		else nil
end

-- Notes an answer for `turn`. omp answers again, so the other missed turns
-- need not wait out their delay.
local function answered(pane: number, turn: string)
	local before = missed_turns[pane]
	if before ~= nil and before.turn == turn then
		missed_turns[pane] = nil
	end
	local now = tern.now()
	for _, entry in missed_turns do
		if entry.due ~= math.huge then
			entry.due = math.min(entry.due, now)
		end
	end
end

-- A pane can disappear and return with the same turn while an answer waits
-- in Tern's callback queue. Only the call that owns the slot can finish it.
function Classify.cancel(pane: number)
	local call = classifying[pane]
	if call == nil then return end
	classifying[pane] = nil
	if call.cancel ~= nil then call.cancel() end
end

-- A newer turn of the same conversation can still use the older answer
-- (Reasons.earlier). A replaced link, a clear, or another model cannot.
-- Requeue an interrupted turn under the current setting, including Off.
function Classify.current(pane: number, call: ClassifierCall, model: string?): boolean
	if classifying[pane] ~= call then return false end
	local link = sources()[pane]
	local facts = if link ~= nil then link.facts else nil
	if link == call.link and facts ~= nil and call.model == model and Feed.cleared_at(facts) == nil
		and (call.key == nil or Classify.mid_key(pane) == call.key) then
		return true
	end
	Classify.cancel(pane)
	local turn = call.turn
	if turn ~= nil and attempted[pane] == turn then
		if link == call.link and facts ~= nil and facts.turn == turn then
			pending[pane] = { turn = turn, at = facts.turn_at or 0, queued = tern.now() }
		else
			attempted[pane] = nil
		end
	end
	return false
end

-- Starts the classifier for one finished turn. `input` is what it reads
-- (Transcript.classify_input); `replies` (the turn's complete replies, oldest
-- first) are for the phrase rules, which answer when it gives none. The
-- request goes to the host's omp child (lib/gateway.luau) on its stdin
-- (nothing is written to disk), and neither it nor the answer goes to a log.
-- An answer that folds a list's own questions into one pick
-- (Reasons.merged_pick) is asked again once, with a note that names the
-- items; the second answer counts when it holds more requests, else the first
-- stands. Up to Gateway.MAX_IN_FLIGHT panes run at once (`classifying`).
local function run_classify(pane: number, turn: string, facts: Contracts.TurnFacts, replies: { Contracts.Reply }, input: Reasons.ClassifyInput, model: string)
	if not primary.owns() then return end
	local reasons_facts: Reasons.Facts = { open_todos = open_todos(facts), blocked = {} }
	local function answer(reason: Contracts.Reason?, via: string)
		if not primary.owns() then return end
		-- A newer turn of the pane is settled already (it answered its lead
		-- and got the phrase rules while this read ran): this answer must not
		-- replace that reason, which settle() would never set again.
		local newer = settled[pane]
		if attempted[pane] ~= turn and newer ~= nil and newer.turn == attempted[pane] then
			return
		end
		-- No usable answer (nil): the phrase rules decide, until a later read.
		local final: Contracts.Reason = reason or Reasons.rules(replies, reasons_facts)
		if reason == nil then
			via = "rules"
			missed(pane, turn)
		else
			answered(pane, turn)
		end
		warn_once("classify-" .. via, "reasons answered via", via)
		record(pane, turn, final, facts)
		publish_turns()
	end
	local function finish(reason: Contracts.Reason?, via: string)
		classifying[pane] = nil
		local applied, failure = pcall(answer, reason, via)
		if not applied then
			warn_once("classify-apply", "cannot apply a classified reason", tostring(failure))
		end
		kick_classify()
	end
	local function note(kind: string?, why: string?, pause_until: number?, recheck: boolean?)
		Classify.note(model, kind, why, pause_until, recheck)
	end
	-- The reason in one request's Result (nil: none usable), how it came, and
	-- the model's JSON object. Why there is none goes to the log and to `note`.
	local function read(out: any, recheck: boolean?): (Contracts.Reason?, string, any)
		if type(out.error) == "string" then
			local kind, why = tostring(out.kind), string.sub(out.error, 1, 120)
			-- Keyed by the message too: a later, different cause is logged. A
			-- skipped call (the rest after an earlier failure) is neither logged
			-- nor recorded: the failure that set the rest is.
			if kind ~= "skipped" then
				warn_once("classify-" .. kind .. ":" .. why, "classifier failed:", kind, why)
			end
			note(kind, why, out.pause_until, recheck)
			return nil, "rules", nil
		end
		local parsed_ok, parsed = pcall(Reasons.classify_reason, out.answer, input)
		if not parsed_ok or parsed == nil then
			warn_once("classify-shape", "classifier answer is not the expected shape")
			note("output", "the classifier's answer is not the expected shape", nil, recheck)
			return nil, "rules", nil
		end
		note(nil, nil, nil, recheck)
		-- The model that answered goes in the log: omp may route a role or a
		-- selector to another model.
		local via = (out.via or "classifier") .. (if out.model ~= nil then " " .. string.sub(out.model, 1, 80) else "")
		return parsed, via, out.answer
	end
	local call: ClassifierCall = { link = sources()[pane], turn = turn, model = model }
	classifying[pane] = call
	local started_at = tern.now()
	call.cancel = Classify.ask(pane, call, Reasons.classify_body(input, model), function(out: any, at: number)
		local reason, via, raw = read(out)
		pcall(Classify.stat, model, at - started_at, out, reason ~= nil)
		-- Not when this VM lost the primary role meanwhile: answer drops it.
		local checked, quote, labels = pcall(Reasons.merged_pick, raw, input)
		if reason ~= nil and checked and quote ~= nil and labels ~= nil and attempted[pane] == turn and primary.owns() then
			local first = reason :: Contracts.Reason
			local encoded, json = pcall(tern.json.encode, raw)
			if encoded then
				call.cancel = Classify.ask(pane, call, Reasons.recheck_body(input, model, json, quote, labels), function(second: any)
					local better, better_via = read(second, true)
					local more = better ~= nil and #((better :: Contracts.Reason).requests or {}) > #(first.requests or {})
					warn_once("classify-recheck", "merged pick asked again; split:", more)
					if more then
						finish(better, better_via)
					else
						finish(first, via)
					end
				end)
				return
			end
		end
		finish(reason, via)
	end)
end

-- Mid-turn requests (CONTEXT.md) ------------------------------------------------

-- The newest text of `pane`'s working turn that the classifier may read for
-- a mid-turn request, as `Classify.mid.judged` keys it (its time and words);
-- nil when the turn finished, the agent wrote no text, a `needs_you` call is
-- open (that call is the request), or an `ask` is open (the chat asks).
function Classify.mid_key(pane: number): string?
	local link = sources()[pane]
	local facts = if link ~= nil then link.facts else nil
	if Transcript.finished(pane) or Transcript.needs_you(pane) ~= nil or Transcript.asking(pane) or (facts ~= nil and facts.dialog ~= nil) then
		return nil
	end
	local say, at = Transcript.say(pane), Transcript.say_at(pane)
	return if say ~= nil and at ~= nil then string.format("%.3f", at) .. "\n" .. say else nil
end

-- The working turn's open mid-turn request of `pane`, on its facts
-- (`facts.midturn`): the agent's open `needs_you` call (Transcript.needs_you,
-- source "signal") at once; else what the classifier found in its newest
-- text (Transcript.say) once the agent wrote nothing newer for
-- TIME.midturn_quiet_s, each text read once per model (Classify.mid.judged).
-- Newer text, a message to the agent and the turn's end close it: the
-- transcript then gives another text or none. With the classifier off, only
-- the call counts, and a request it found before stops showing.
function Classify.settle_mid(pane: number, facts: Contracts.TurnFacts)
	local mid = Classify.mid
	local reason: Contracts.Reason? = nil
	local asked = if Transcript.finished(pane) then nil else Transcript.needs_you(pane)
	local key = Classify.mid_key(pane)
	local call = classifying[pane]
	if call ~= nil and call.key ~= nil and call.key ~= key then Classify.cancel(pane) end
	local model: string? = nil
	if key ~= nil then
		local selected, known = classify_model()
		if not known then return end
		model = selected
	end
	-- A queued read of a text that is no longer the newest goes, and so does
	-- every one while the classifier is off.
	local job = mid.pending[pane]
	if job ~= nil and (job.key ~= key or job.link ~= sources()[pane] or model == nil) then
		mid.pending[pane] = nil
	end
	local at = Transcript.say_at(pane)
	if asked ~= nil then
		reason = { kind = "midturn", source = "signal", need = asked.action, at = asked.at }
	elseif key ~= nil and at ~= nil and model ~= nil then
		-- The request the last run found in this same text (Proc.mid_seed).
		local seed = Proc.mid_seed[pane]
		if seed ~= nil then
			Proc.mid_seed[pane] = nil
			if mid.judged[pane] == nil and seed.at ~= nil and string.format("%.3f", seed.at) == string.format("%.3f", at) then
				mid.judged[pane] = { key = key, model = model, reason = seed, tries = 1 }
			end
		end
		local known = mid.judged[pane]
		local same = known ~= nil and known.key == key and known.model == model
		if same and known ~= nil then
			reason = known.reason
		end
		local due = not same or (known ~= nil and known.due ~= nil and known.due <= tern.now())
		if due and not classifying[pane] and mid.pending[pane] == nil and os.time() - at >= Contracts.TIME.midturn_quiet_s then
			local from_agent = facts.start_irc ~= nil or facts.prompt_env ~= nil or facts.prompt_from ~= nil
			local input = Transcript.midturn_input(pane, Reasons.who(from_agent))
			if input ~= nil then
				mid.pending[pane] = { key = key, at = at, input = input, link = sources()[pane], queued = tern.now() }
			end
		end
	end
	local was = facts.midturn
	if (was == nil) ~= (reason == nil) or (was ~= nil and reason ~= nil
		and (was.source ~= reason.source or was.need ~= reason.need or was.at ~= reason.at)) then
		facts.midturn = reason
		turns_dirty = true
	end
end

-- Asks the classifier whether one working agent's newest text (`job`) asks
-- you to act (Reasons.midturn), and puts the answer on its facts at once.
-- Its calls count on the settings sheet as the finished turns' do. The
-- answer counts only while the pane is still linked, its newest text is
-- still the one read (a pane that closed or moved on meanwhile keeps
-- nothing: drop_pane's cleanup stands), and the setting still names `model`.
function Classify.run_mid(pane: number, job: PendingText, model: string)
	local mid = Classify.mid
	local call: ClassifierCall = { link = job.link, key = job.key, model = model }
	classifying[pane] = call
	local started_at = tern.now()
	call.cancel = Classify.ask(pane, call, Reasons.classify_body(job.input, model), function(out: any, at: number)
		classifying[pane] = nil
		local applied, failure = pcall(function()
			if not primary.owns() or type(out) ~= "table" then return end
			local reason: Contracts.Reason? = nil
			local usable = false
			if type(out.error) == "string" then
				local kind, why = tostring(out.kind), string.sub(out.error, 1, 120)
				-- The rest after a failure skipped it: read again once it ends.
				if kind == "skipped" then return end
				warn_once("midturn-" .. kind .. ":" .. why, "mid-turn classifier failed:", kind, why)
				Classify.note(model, kind, why, out.pause_until)
			else
				local parsed, found, shaped = pcall(Reasons.midturn, out.answer, job.input, job.at)
				usable = parsed and shaped == true
				reason = if parsed then found else nil
				if usable then
					Classify.note(model)
				else
					warn_once("midturn-shape", "mid-turn classifier answer is not the expected shape")
					Classify.note(model, "output", "the classifier's answer is not the expected shape")
				end
			end
			pcall(Classify.stat, model, at - started_at, out, usable)
			local link = sources()[pane]
			if link == nil or link.facts == nil or Classify.mid_key(pane) ~= job.key then
				return
			end
			local before = mid.judged[pane]
			local tries = (if before ~= nil and before.key == job.key and before.model == model then before.tries else 0) + 1
			mid.judged[pane] = { key = job.key, model = model, reason = reason, tries = tries,
				due = if usable or tries >= Contracts.LIMIT.classify_tries then nil else tern.now() + Contracts.TIME.midturn_retry_s * 1000 }
			Classify.settle_mid(pane, link.facts :: Contracts.TurnFacts)
			publish_turns()
		end)
		if not applied then
			warn_once("midturn-apply", "cannot apply a mid-turn reading", tostring(failure))
		end
		kick_classify()
	end)
end

-- Starts the oldest waiting mid-turn read (kick_classify runs it after the
-- finished turns, while one request of Gateway.MAX_IN_FLIGHT stays free for
-- them). A pane has at most one classifier request at a time, of
-- either kind. A job whose pane went or whose text is no longer the newest
-- goes. False when none can start: none waits, the setting is off (the
-- queue empties), or the classifier rests after a failure.
function Classify.start_mid(model: string?, before: number): boolean
	local mid = Classify.mid
	if model == nil then
		table.clear(mid.pending)
		return false
	end
	if require("./lib/gateway").resting() then
		return false
	end
	local best_pane: number? = nil
	local best: PendingText? = nil
	for pane, job in mid.pending do
		if sources()[pane] ~= job.link or Classify.mid_key(pane) ~= job.key then
			mid.pending[pane] = nil
		elseif not classifying[pane] and job.queued <= before
			and (best == nil or job.queued < best.queued or (job.queued == best.queued and pane < (best_pane :: number))) then
			best_pane, best = pane, job
		end
	end
	if best == nil or best_pane == nil then
		return false
	end
	mid.pending[best_pane] = nil
	Classify.run_mid(best_pane, best, model)
	return true
end

-- Whether the classifier should first read the pane's transcript: the feed is
-- fresh (it sends the replies' ends only) and the transcript fold has not read
-- up to the turn's last message, so `memo.blocks` does not hold the whole
-- visible text yet. Asked once per turn.
local function wants_transcript(pane: number, link: Link, turn: string): boolean
	return link.feed_fresh == true and not Transcript.blocks_ready(pane) and link.path ~= nil and link.via ~= "ambiguous" and link.blocks_for ~= turn
end

-- Runs the classifier for the newest waiting turns, up to Gateway.MAX_IN_FLIGHT at once. A
-- turn that is no longer its pane's last finished one is dropped; one with the
-- setting `off` (or no text to read) gets the phrase rules. While the feed is
-- fresh the transcript is read first, so the classifier sees every visible text
-- block (the user's study, test 10: reply ends alone missed requests the agent
-- wrote between tool calls); the turn waits for that read (`wait`) while
-- others go on. The feed's reply ends serve only when that read cannot give
-- the turn's last message: logged once per turn.
kick_classify = function()
	if not primary.owns() then return end
	if next(pending) == nil and next(classifying) == nil and next(Classify.mid.pending) == nil then return end
	local model, known = classify_model()
	for pane, call in classifying do
		-- A clear or a relink still retires the call while kv is busy.
		if Classify.current(pane, call, if known then model else call.model) and known and call.resume ~= nil then
			local resume = call.resume
			call.resume = nil
			resume()
			return -- the callback kicks the queue or starts a recheck
		end
	end
	if not known then return end
	local limit = require("./lib/gateway").MAX_IN_FLIGHT
	while true do
		local running, mid = 0, 0
		for _, call in classifying do
			running += 1
			if call.key ~= nil then mid += 1 end
		end
		if running >= limit then return end
		-- A burst favours new finished turns. After a full request timeout
		-- in the queue, take the oldest job first even under constant load.
		local overdue = tern.now() - Contracts.TIME.classify_omp_s * 1000
		local best_pane = 0
		local best: PendingTurn? = nil
		for pane, job in pending do
			local wait = job.wait
			if wait ~= nil then
				if model ~= nil and wait == sources()[pane] and wait.feed_fresh and wait.facts ~= nil and wait.facts.turn == job.turn then
					continue
				end
				if wait.want_blocks == job.turn then wait.want_blocks = nil end
				job.wait = nil
			end
			if classifying[pane] then continue end
			if best == nil or (if math.min(job.queued, best.queued) <= overdue
				then job.queued < best.queued or (job.queued == best.queued and pane < best_pane)
				else job.at > best.at or (job.at == best.at and pane < best_pane)) then
				best_pane, best = pane, job
			end
		end
		if mid < limit - 1 and next(Classify.mid.pending) ~= nil
			and Classify.start_mid(model, if best == nil then math.huge else math.min(overdue, best.queued)) then
			continue
		end
		if best == nil then return end
		local link = sources()[best_pane]
		local facts = if link ~= nil then link.facts else nil
		local replies = Transcript.turn_replies(best_pane)
		if link ~= nil and facts ~= nil and facts.turn == best.turn and replies ~= nil and model ~= nil and wants_transcript(best_pane, link, best.turn) then
			link.want_blocks, link.xseen = best.turn, nil
			best.wait = link
			kick_extract()
			if not extracting[lane_of(link)] then
				-- Nothing started (no read to wait for): go on with what is known.
				link.want_blocks, link.blocks_for = nil, best.turn
				best.wait = nil
			end
			continue
		end
		pending[best_pane] = nil
		-- A link that has no facts yet (it was replaced): `settle` queues the turn
		-- again once they are back.
		if facts == nil and attempted[best_pane] == best.turn then attempted[best_pane] = nil end
		if facts ~= nil and facts.turn == best.turn and replies ~= nil then
			local from_agent = facts.start_irc ~= nil or facts.prompt_env ~= nil or facts.prompt_from ~= nil
			local input = if model ~= nil then Transcript.classify_input(best_pane, Reasons.who(from_agent)) else nil
			if model ~= nil and input ~= nil then
				if link ~= nil and link.feed_fresh and not Transcript.blocks_ready(best_pane) and logged_turn[best_pane] ~= best.turn then
					logged_turn[best_pane] = best.turn
					tern.log.warn("simul host: classifier input is the feed's reply ends only; the transcript did not reach the turn's last message", best_pane)
				end
				run_classify(best_pane, best.turn, facts, replies, input, model)
			else
				-- Nothing for the classifier to read, or the setting is off: the
				-- phrase rules are this turn's reason, not a miss.
				missed_turns[best_pane] = nil
				record(best_pane, best.turn, Reasons.rules(replies, { open_todos = open_todos(facts), blocked = {} }), facts)
				publish_turns()
			end
		end
	end
end

-- How a finished turn that may have answered a crew lead gets its reason
-- (Links.answered_lead, with your leave or join choice for its session):
--   * "skip", the phrase rules: the reply's receipt says the lead's turn took
--     it (`delivered`, omp/FEED.md `turn.hands`; the member's own feed keeps
--     it, unlike the lead's envelope, which its next turn replaces). The
--     member's card then idles for good (place_all, `reported`).
--   * "wait": the lead may still take it, for at most Links.GRACE after the
--     reply by this machine's clock (a reply time in the future does not
--     wait), while the lead is listed (`sources`, Tern's panes) and the
--     windows report it as an omp pane in a tab (report_omp): placement
--     closes the edges of a parked or exited lead.
--   * "classify": anything else; a lead that took no reply in time, went, or
--     is another window's leaves the member to you, as before 0.256.0.
local function lead_reply(facts: Contracts.TurnFacts): string
	local choice: Contracts.Report? = nil
	if facts.omp_session ~= nil then
		choice = Contracts.choice(tern.kv.get, facts.omp_session :: string, facts.forked_from)
	end
	local hand = Links.answered_lead(facts, choice)
	if hand == nil then return "classify" end
	local link = sources()[hand.to]
	local reported = false
	for _, row in omp_panes(tern.kv.get(BACKGROUND_KEY)) do
		if row.pane == hand.to then reported = true end
	end
	if link == nil or not reported then return "classify" end
	if hand.delivered == true then return "skip" end
	local age = os.time() - hand.at
	return if age >= 0 and age < Links.GRACE then "wait" else "classify"
end

-- Decides how a finished turn gets its reason, including an explicit await.
-- Open questions, errors, aborts and replaced turns need no classifier.
-- A blocked to-do supplies its own reason.
-- todo statuses include `blocked`, with a `blocker` text).
-- A crew member's turn that answered its lead gets the phrase rules once the
-- lead took the reply (lead_reply): the member's card idles, and only its own
-- tab would show the classifier's reading.
local function settle(pane: number, facts: Contracts.TurnFacts)
	if not primary.owns() then return end
	Classify.settle_mid(pane, facts)
	local turn = facts.turn
	if turn == nil then
		-- `/clear` begins another conversation: its reminders point back to
		-- nothing before it. The turn itself can come back (/resume, Undo).
		local last = settled[pane]
		if last ~= nil and facts.cleared ~= nil and facts.forked_from == nil and facts.feed ~= nil and facts.feed.tree == nil then
			last.cleared = true
		end
		return
	end
	-- After a reload: the reason stored for this very turn is reused, so the
	-- turn is not judged again. Checked once per pane, on its first fold. The
	-- same goes for the turn of the same session in a pane that closed a moment
	-- ago: a restart started its agent again in this pane (lib/moves.luau).
	local seed = stored[pane]
	if seed == nil and settled[pane] == nil and facts.omp_session ~= nil then
		for old, gone in Proc.parted do
			if old ~= pane and gone.settled ~= nil and gone.settled.turn == turn
				and gone.facts ~= nil and gone.facts.omp_session == facts.omp_session then
				seed = gone.settled
				break
			end
		end
	end
	if seed ~= nil then
		stored[pane] = nil
		if seed.turn == turn and settled[pane] == nil then
			settled[pane] = seed
			attempted[pane] = turn
			-- A stored phrase-rules reason may be a turn the classifier missed
			-- before the reload: it is read again (retry_missed drops it while
			-- the classifier is off). A reply its lead took was never meant for it.
			if seed.reason.source == "rules" and lead_reply(facts) ~= "skip" then
				missed_turns[pane] = { turn = turn, tries = 0, due = tern.now() }
			end
		end
	end
	local known = settled[pane]
	if known ~= nil and known.turn == turn then
		facts.reason, known.cleared = known.reason, nil
		-- A fork and its original can end with the same turn.
		if facts.omp_session ~= nil then known.session, known.forked = facts.omp_session, facts.forked_from end
		return
	end
	facts.reason = nil
	local stop = Transcript.stop(pane)
	if
		attempted[pane] == turn
		or not Transcript.finished(pane)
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
	local replies = Transcript.turn_replies(pane)
	if replies == nil then
		return
	end
	local how = if CLASSIFY then lead_reply(facts) else "classify"
	if how == "wait" then
		-- The phrase rules stand in while the lead may still take the reply,
		-- so the card has a reason if placement shows it to you meanwhile (a
		-- dismissed lead closes its edges); the turn is decided later.
		facts.reason = Reasons.rules(replies, { open_todos = open_todos(facts), blocked = {} })
		return
	end
	attempted[pane] = turn
	if CLASSIFY and how == "classify" then
		pending[pane] = { turn = turn, at = facts.turn_at or 0, queued = tern.now() }
		kick_classify()
	else
		record(pane, turn, Reasons.rules(replies, { open_todos = open_todos(facts), blocked = {} }), facts)
	end
end

-- Queues each missed turn again once it is due, while it is still its pane's
-- finished turn with the phrase rules' reason and the classifier is on. The
-- card keeps that reason until the answer comes.
local function retry_missed(current: { [number]: Link })
	if next(missed_turns) == nil then
		return
	end
	local model, readable = classify_model()
	if not readable then return end
	local on = model ~= nil
	local now = tern.now()
	for pane, entry in missed_turns do
		local link = current[pane]
		local facts = if link ~= nil then link.facts else nil
		local known = settled[pane]
		if not on or facts == nil or facts.turn ~= entry.turn or known == nil or known.turn ~= entry.turn or known.reason.source ~= "rules" then
			missed_turns[pane] = nil
		elseif entry.due <= now and pending[pane] == nil then
			entry.due = math.huge
			pending[pane] = { turn = entry.turn, at = facts.turn_at or 0, queued = now }
		end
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
-- reader that failed or timed out leaves the facts as they were.
local SLICE_MS = 20
-- What a transcript read is keyed by: the file's size and mtime, or, for the
-- classifier's own read while the feed is fresh, its turn.
local function extract_key(link: Link): string?
	if link.want_blocks ~= nil then
		return "blocks:" .. link.want_blocks
	end
	return stat_key(link)
end
-- Whether a read that was started for `key` is out of date: its file changed.
-- A remote link's key is its feed's last write, which says nothing about the
-- transcript: such a read stands, and the new key asks for the next one.
local function outdated(link: Link, key: string): boolean
	if extract_key(link) == key then return false end
	if link.want_blocks ~= nil or stat_key(link) == nil or string.sub(key, 1, 7) == "blocks:" then return true end
	if link.via == "remote" then return false end
	-- A growing local transcript can change during every process. As with
	-- an append between slices, commit the bounded prefix under its old key.
	local before = tonumber(string.match(key, "^(%d+)/"))
	return link.feed_fresh == true or before == nil or (tonumber(link.size) or 0) <= before
end

function Proc.read_failed(link: Link, key: string, incomplete: boolean)
	local now = os.time()
	local fails = if incomplete and link.xseen ~= key then 1 else (link.xfails or 0) + 1
	link.xseen, link.xat = key, now
	link.xfails = fails
	-- A timeout gets a longer deadline even while the file grows.
	-- Bound retries of an unchanged file without a usable answer.
	link.xretry = if incomplete and fails > 3 then nil else now + Transcript.retry_s(fails)
end
-- `started_gen`: the link's read_gen when the read started. A read from a
-- kept offset that a new feed binding started over meanwhile is dropped,
-- even when a stat has brought back the same key: its offset belongs to the
-- old read. A read from the file's start stays good.
local function finish_extract(pane: number, link: Link, state: Transcript.ReadState, key: string, started_gen: number?, result: ProcessResult, done: () -> ())
	local now = os.time()
	if sources()[pane] ~= link or outdated(link, key) or (link.read_gen ~= started_gen and state.offset >= 0) or (link.feed_fresh and not link.feed_detail and link.want_blocks == nil) then
		-- A file that changed under its read waits behind the others again,
		-- so a file that changes during every read cannot keep the reader.
		if sources()[pane] == link then link.xat = now end
		return done()
	end
	if result.status ~= 0 or result.timed_out then
		Proc.read_failed(link, key, false)
		warn_once("extract", "transcript reader failed", result.status, result.timed_out, result.stderr)
		return done()
	end
	local gen = link.read_gen
	local lines, after, restart, complete = Transcript.advance(result.stdout, tonumber(link.size) or 0, state)
	if not complete then
		Proc.read_failed(link, key, true)
		return done()
	end
	local at = 1
	local first = true
	local snapshot = link.facts
	local function slice()
		-- Without a feed, finish this bounded answer even if the file grows.
		-- The fold has already consumed the earlier slices. Commit the facts
		-- and offset together under the old key; the new key stays due.
		if sources()[pane] ~= link or link.read_gen ~= gen or (link.feed_fresh and outdated(link, key)) then
			-- A stopped feed-detail read must restart rather than fold the
			-- same lines again from its old offset.
			if not first and link.feed_fresh and sources()[pane] == link and link.read_gen == gen then
				link.read, link.detail_facts = nil, nil
				link.read_gen = (link.read_gen or 0) + 1
				Transcript.hold(pane, link.feed_value)
			end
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
		-- A read that goes on from a kept offset goes on with the fold that read up
		-- to it, also when the feed's new revision dropped `detail_facts`: a
		-- previous of nil would start the fold again and lose the turn's earlier
		-- blocks (the classifier's input).
		local previous = if link.feed_fresh then (link.detail_facts or (if state.offset >= 0 then { at = now } :: Contracts.TurnFacts else nil)) else snapshot
		local facts = Transcript.parse(pane, entries, if first and restart then nil else previous, now,
			if link.feed_fresh then link.feed_value else nil)
		-- The session's id is in its file name; its lineage and the sessions
		-- it continues only the feed gives (the lineage entry sits before a
		-- tail read), and so does what it last ran on: a read that starts over
		-- keeps the ones the last facts of the same session had.
		local sid = if link.path ~= nil then Feed.session_id(link.path :: string) else nil
		if sid ~= nil then
			local held = link.facts or carried_turns[pane]
			if held ~= nil and held.omp_session == sid then
				if facts.lineage == nil then facts.lineage = held.lineage end
				if facts.forked_from == nil then facts.forked_from = held.forked_from end
				if facts.last == nil then facts.last = held.last end
			end
			facts.omp_session = sid
		end
		first = false
		if link.feed_fresh then
			link.detail_facts = facts
			if link.feed_value.turn.hands == nil and link.facts and facts.turn_started == link.facts.turn_started then
				link.facts.handoffs = facts.handoffs
			end
			-- A failed turn whose feed has no words takes this read's.
			require("./lib/failure").adopt(link.facts, facts)
			Transcript.adopt_feed(pane, link.feed_value, true)
		else
			snapshot = facts
		end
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
		if not link.feed_fresh then link.facts = facts end
		link.read = after
		Transcript.release(pane)
		link.xseen, link.xat = key, now
		link.xfails, link.xretry = nil, nil
		carried_turns[pane] = nil
		settle(pane, link.facts or facts)
		turns_dirty = true
		done()
	end
	slice()
end

-- The next link to read. First one whose open card waits for its message
-- (Transcript.waited_for), but give every second slot to the oldest link
-- even when several open cards change during every read. Then the link
-- that waited longest: a changed file since its last
-- read, a file whose last read failed since its retry fell due. A retry so
-- never jumps ahead of a file that changed before it fell due, and a stream
-- of changes elsewhere never starves it.
local function next_extract(lane: string): (number?, Link?, string?, boolean)
	local best_pane: number? = nil
	local best: Link? = nil
	local best_key: string? = nil
	local best_since, best_order = 0, 0
	local best_open = false
	local now = os.time()
	for pane, link in sources() do
		-- A remote transcript is read only for a fresh feed's detail.
		if lane_of(link) ~= lane or (lane ~= "local" and not link.feed_fresh) then
			continue
		end
		local key = extract_key(link)
		local retry = key == link.xseen
		local due = not retry or (link.xretry ~= nil and now >= link.xretry)
		if link.path ~= nil and (not link.feed_fresh or link.feed_detail or link.want_blocks ~= nil) and link.via ~= "ambiguous" and key ~= nil and due then
			local since = if retry then link.xretry :: number else link.xat or 0
			local open = not Proc.priority_read[lane] and Transcript.waited_for(pane)
			-- Keep the usual pane order between looks. Inside a burst,
			-- rotate equal timestamps rather than reread the lowest id.
			local order = if since == now then link.xorder or 0 else 0
			local before = best_pane == nil
			if best_pane ~= nil then
				before = if open ~= best_open then open
					elseif since ~= best_since then since < best_since
					elseif order ~= best_order then order < best_order
					else pane < best_pane
			end
			if before then
				best_pane, best, best_key, best_since, best_open, best_order = pane, link, key, since, open, order
			end
		end
	end
	return best_pane, best, best_key, best_open
end

-- Reads the next changed transcript, one process at a time; the callback starts
-- the next one, so a burst of changes drains without waiting for the tick.
local function kick_lane(lane: string)
	if extracting[lane] then
		return
	end
	local found_pane, found_link, found_key, priority = next_extract(lane)
	if found_pane == nil or found_link == nil or found_key == nil or found_link.path == nil then
		Proc.priority_read[lane] = nil
		return
	end
	local pane, link, key = found_pane, found_link, found_key
	local state = link.read or Transcript.start(found_link.path)
	local gen = link.read_gen
	local wanted = link.want_blocks
	local began = tern.now()
	extracting[lane] = true
	Proc.priority_read[lane] = priority
	Proc.read_order += 1
	link.xorder = Proc.read_order
	Transcript.sweep(tern.process.run)
	local started, err = pcall(function()
		local function run(take: (result: ProcessResult, cx: any) -> ())
			if lane ~= "local" then
				Proc.remote.run(Proc.remote_rows[pane], state, take)
			else
				require("./lib/deadline").run(tern, Transcript.reader(state), { timeout_ms = Transcript.read_timeout_ms(link.xfails or 0) }, take)
			end
		end
		run(function(result: ProcessResult, _cx: any)
			local function done()
				extracting[lane] = false
				if wanted ~= nil and link.want_blocks == wanted then
					-- The classifier's read is over, whatever it found: the turn goes on.
					link.want_blocks, link.blocks_for = nil, wanted
					local job = pending[pane]
					if job ~= nil and job.wait == link and job.turn == wanted then
						job.wait = nil
					end
					tern.log.warn("simul host: classifier read the transcript:", #result.stdout, "bytes of lines,", tern.now() - began, "ms, header", string.match(result.stdout, "^[^\n]*") or "none")
				end
				pcall(publish_turns)
				kick_extract()
				kick_classify()
			end
			local ok, failure = pcall(finish_extract, pane, link, state, key, gen, result, done)
			if not ok then
				warn_once("extract-apply", "cannot apply a transcript read", tostring(failure))
				done()
			end
		end)
	end)
	if not started then
		extracting[lane] = false
		Proc.read_failed(link, key, true)
		if wanted ~= nil and link.want_blocks == wanted then
			link.want_blocks, link.blocks_for = nil, wanted
			local job = pending[pane]
			if job ~= nil and job.wait == link and job.turn == wanted then
				job.wait = nil
			end
		end
		warn_once("extract-spawn", "cannot run /bin/sh", tostring(err))
	end
end
kick_extract = function()
	kick_lane("local")
	local asked: { [string]: boolean } = {}
	for _, row in Proc.remote_rows do
		if not asked[row.host] then
			asked[row.host] = true
			kick_lane("remote:" .. row.host)
		end
	end
end

-- Forgets what is kept for a pane that has no transcript link any more.
local function drop_pane(pane: number)
	-- Kept a while: a restart may start this pane's agent again in another
	-- pane, which takes its reason and, while the restart runs, its place in
	-- the links ledger (lib/moves.luau).
	local link = sources()[pane]
	local prior = Proc.parted[pane]
	local facts = if link ~= nil and link.facts ~= nil then link.facts
		elseif carried_turns[pane] ~= nil then carried_turns[pane]
		elseif prior ~= nil then prior.facts
		else nil
	local reason = settled[pane] or (if prior ~= nil then prior.settled else nil)
	if (facts ~= nil or reason ~= nil) and not (link ~= nil and link.via == "remote") then
		Proc.parted[pane] = { facts = facts, settled = reason, at = os.time() }
	end
	Classify.cancel(pane)
	Transcript.forget(pane)
	Proc.unlinked[pane] = nil
	stored[pane] = nil
	settled[pane] = nil
	attempted[pane] = nil
	pending[pane] = nil
	missed_turns[pane] = nil
	Classify.mid.judged[pane] = nil
	Classify.mid.pending[pane] = nil
	Proc.mid_seed[pane] = nil
	logged_turn[pane] = nil
	carried_cache[pane] = nil
	carried_turns[pane] = nil
	turns_dirty = true
end

-- Once per tick: forget gone panes, read what changed, publish what changed
-- (`turns_dirty`: a fold, a reason, a pane that went, a relink).
local function step_turns()
	local current = sources()
	for pane in attempted do
		if current[pane] == nil then
			drop_pane(pane)
		end
	end
	for pane, gone in Proc.unlinked do
		if gone == true then
			drop_pane(pane)
		end
	end
	kick_extract()
	-- A secondary still fills Transcript for its own cards. Only the primary
	-- classifies; promotion reuses the reasons in the latest stored turns.
	if primary.owns() then
		for pane, link in current do
			if link.facts ~= nil then settle(pane, link.facts) end
		end
		retry_missed(current)
		kick_classify()
	end
	publish_turns()
end

-- The prototype's stat look over its synthetic files, with the same `stat`.
local function run_fixture_stats()
	if fx_stat_busy then
		return
	end
	local paths: { string } = {}
	for _, link in fx_links do
		table.insert(paths, link.path :: string)
	end
	if #paths == 0 then
		return
	end
	table.sort(paths)
	fx_stat_busy = true
	local started = stat_files(paths, function(found, _gone)
		fx_stat_busy = false
		for _, link in fx_links do
			local seen = found[link.path :: string]
			if seen ~= nil then
				link.size, link.mtime = seen.size, seen.mtime
			end
		end
		kick_extract()
	end)
	if not started then
		fx_stat_busy = false
	end
end

-- The idle lane's closed sessions (lib/recent_closed.luau): one look at every
-- pane Tern has (`settled`: the open windows are those of the last look;
-- `inspected`: the open windows this look inspected). Only the primary keeps
-- the model and writes it; a VM that stops being primary forgets it and
-- restores from kv when it is primary again. A failed read of the stored value
-- waits for the next look rather than start empty; a failed write is written
-- again at the next look.
function Proc.note_closed(now: number, panes: { any }, settled: boolean, inspected: { [string]: boolean })
	local RecentClosed = require("./lib/recent_closed")
	if not primary.owns() then
		RecentClosed.unload()
		return
	end
	if not RecentClosed.restored() then
		local ok, raw = pcall(tern.kv.get, Contracts.RECENT_CLOSED_KEY)
		if not ok then
			return
		end
		RecentClosed.restore(raw, now)
	end
	if RecentClosed.note(panes, RecentClosed.read_marks(tern), now, settled,
		{ gen = Proc.background_gen, answered = Proc.background_answered, inspected = inspected }) then
		local ok = pcall(require("./lib/kv").set, host_api, Contracts.RECENT_CLOSED_KEY, RecentClosed.value())
		RecentClosed.stored(ok)
	end
	-- A closed window's pane missed once: look at the closed windows now.
	if RecentClosed.take_ask() then
		background_at = -math.huge
	end
end

-- The fixture's agents as Tern's panes, for Proc.note_closed.
function Proc.fixture_closed(now: number)
	local panes: { any } = {}
	for _, agent in fixture.agents(now) do
		if agent.state ~= "exited" then
			table.insert(panes, { pane = agent.pane, file = fixture.session(agent.pane), exited = false, title = agent.name, cwd = agent.cwd })
		end
	end
	Proc.note_closed(now, panes, true, {})
end

-- The prototype's tick: only the extractor, over the files its performance
-- scenario names (pane ids from the map); no inspect, no real panes.
local function fixture_step()
	restore_values()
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
-- looked at (`checked`). A window trusts a read only when it is at least
-- cache.GRACE newer than the agent's last state change (`since` in tern.kv,
-- which the windows write), so `checked` goes out when the facts change and
-- when a window needs a newer one: once per state change, not per look (a
-- `checked` that moved every tick rewrote kv.json every two seconds). The
-- value is stored when an entry changed, and once more when the last one
-- goes. A pane this run has not read yet keeps the entry the last run stored
-- (`carried_cache`).
local function publish_cache(now: number, since: { [string]: any })
	if not primary.owns() then return end
	if not Proc.restored.cache then
		if not inspected then return end
		for _, link in links do
			if link.checked == nil and link.via ~= "remote" then return end
		end
	end
	local panes: { [string]: any } = {}
	local count = 0
	for pane, link in links do
		local entry = carried_cache[pane]
		if entry == nil then
			entry = { via = link.via, written = link.written }
			if link.via == "remote" and link.path ~= nil then entry.session = Feed.session_id(link.path) end
			local obs = link.obs
			if obs ~= nil then
				entry.at = obs.at
				entry.ttl = obs.ttl
				entry.provider = obs.provider
				entry.model = obs.model
				entry.reset = obs.reset
			end
			local checked = link.checked
			local shown = Stat.shown[pane]
			if checked ~= nil then
				local facts = table.concat({
					link.via,
					tostring(entry.written),
					tostring(entry.at),
					tostring(entry.ttl),
					tostring(entry.provider),
					tostring(entry.model),
					tostring(entry.reset),
				}, "\1")
				local spell = since[tostring(pane)]
				local need = if type(spell) == "table" and type(spell.at) == "number" then spell.at + cache.GRACE else nil
				if shown == nil or shown.facts ~= facts or (need ~= nil and shown.checked < need and need <= checked) then
					shown = { checked = checked, facts = facts }
					Stat.shown[pane] = shown
				end
			end
			entry.checked = if shown ~= nil then shown.checked else nil
		end
		panes[tostring(pane)] = entry
		count += 1
	end
	for pane in Stat.shown do
		if links[pane] == nil then
			Stat.shown[pane] = nil
		end
	end
	for pane, entry in carried_cache do
		if links[pane] == nil then
			panes[tostring(pane)] = entry
			count += 1
		end
	end
	-- The value's own `at` is when it was stored, not part of the comparison.
	local signature = if count == 0 then "empty" else tern.json.encode(panes)
	if signature ~= published and (count > 0 or published ~= "empty") then
		require("./lib/kv").set(host_api, "cache", { v = 1, at = now, panes = panes })
		published = signature
		Proc.restored.cache = true
	end
end

-- The newest omp, and the state file of one that Tern manages.
omp_binary = function(): (string?, string?)
	return require("./lib/omp_binary")(tern)
end

-- The version Tern's state file names as installed, or nil when it cannot be
-- read (Tern may be writing it: the caller keeps what it had).
local function installed_version(state: string): string?
	local ok, text = pcall(tern.fs.read, state, STATE_MAX_BYTES)
	if not ok or type(text) ~= "string" then
		return nil
	end
	local decoded, value = pcall(tern.json.decode, text)
	if not decoded or type(value) ~= "table" or type(value.installed) ~= "table" then
		return nil
	end
	local version = value.installed.version
	return if type(version) == "string" and string.match(version, "^%d+%.%d+%.%d+") ~= nil then version else nil
end

-- The version look. Arguments: the Tern CLI, the omp to ask for its version
-- ("" for none), then the id of each omp pane to look at. Prints
-- "@@ latest <what omp --version printed>", then per pane "@@ <pane id> " and
-- `tern process --json` on one line.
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
local function version_panes(rows: { { pane: number, cwd: string } }): { number }
	local wanted: { [number]: boolean } = {}
	for pane in exact do
		wanted[pane] = true
	end
	for _, row in rows do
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

-- A pane's launch from its last process look, with its current session file
-- and the newest build stamp in that file.
local function launch_of(pane: number): simul.Launch?
	local info = Proc.info[pane]
	if info == nil then
		return nil
	end
	local link = links[pane]
	return simul.launch(info, exact[pane], if link ~= nil then link.version else nil)
end

-- Only these panes can contribute a process answer, including when a
-- command started or a pane went away during the look.
function Proc.version_members(panes: { number }): { [number]: boolean }
	local current: { [number]: boolean } = {}
	for _, pane in panes do current[pane] = true end
	for pane in Proc.info do
		if not current[pane] then
			Proc.info[pane] = nil
			Proc.dirty = true
		end
	end
	return current
end

-- Stores the versions (`versions`) when they changed, and after a window
-- asked (its `at` then tells the window the look is newer than its request).
local function publish_versions(now: number, asked: boolean, current: { [number]: boolean })
	if not primary.owns() then return end
	local panes: { [string]: any } = {}
	local restored, carried = pcall(require("./lib/store").restore, host_api, VERSIONS_KEY)
	if not restored then
		if not inspected then return end
		for pane in current do
			if Proc.info[pane] == nil then return end
		end
		carried = nil
	end
	if carried ~= nil and not fixture.enabled then
		-- A stored pane with no process answer here keeps its entry, unless the last
		-- `tern inspect` lists it and nothing names it an omp pane: a failed
		-- look, or one that leaves the pane out, is no proof that omp quit.
		for key, entry in carried.panes do
			local pane = tonumber(key)
			if pane ~= nil and listed[pane] and Proc.info[pane] == nil
				and (Proc.program[pane] == nil or current[pane]) then
				panes[key] = entry
			end
		end
	end
	for pane in Proc.info do
		local launch = launch_of(pane)
		if launch ~= nil then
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
	end
	local value = { v = 1, latest = Proc.latest, bin = Proc.bin, panes = panes }
	local signature = tern.json.encode(value)
	if signature ~= versions_published or asked then
		value.at = now
		require("./lib/store").set(host_api, VERSIONS_KEY, value)
		versions_published = signature
		if asked then Proc.owed.versions = nil end
	end
	Proc.dirty = false
end

-- Looks at the processes of `panes` and, with `bin`, asks that omp for its
-- version: one `sh` spawn. `asked` passes a window's request on to the store.
local function run_versions(cli: string?, panes: { number }, bin: string?, asked: boolean)
	local args: { string } = { "/bin/sh", "-c", VERSIONS_SCRIPT, "sh", cli or "", bin or "" }
	if cli ~= nil then
		for _, pane in panes do
			table.insert(args, tostring(pane))
		end
	end
	-- An event during this look may already have scheduled an earlier check.
	local function retry(pane: number)
		Proc.due[pane] = math.min(Proc.due[pane] or math.huge, tern.now() + 30000)
	end
	local function retry_all()
		for _, pane in panes do retry(pane) end
	end
	versions_busy = true
	local started, err = pcall(function()
		require("./lib/deadline").run(tern, args, { timeout_ms = VERSIONS_TIMEOUT_MS }, function(result: ProcessResult, _cx: any)
			versions_busy = false
			if not primary.owns() then return end
			if result.status ~= 0 or result.timed_out then
				-- The panes' last looks stand; these are looked at again in 30 s.
				warn_once("versions", "version look failed", result.status, result.timed_out, result.stderr)
				return retry_all()
			end
			local valid, current = pcall(function()
				return Proc.version_members(version_panes(omp_panes(tern.kv.get(BACKGROUND_KEY))))
			end)
			if not valid then
				-- Proc.looked advanced when the process started. Do not wait
				-- a full heartbeat for the next chance to validate its panes.
				warn_once("versions-list", "cannot check the current omp panes", tostring(current))
				return retry_all()
			end
			local ok, failure = pcall(function()
				local missing: { [number]: boolean } = {}
				if cli ~= nil then
					for _, pane in panes do
						if current[pane] and Proc.due[pane] == nil then missing[pane] = true end
					end
				end
				for line in string.gmatch(result.stdout, "[^\n]+") do
					local key, rest = string.match(line, "^@@ (%S+) ?(.*)$")
					if key == "latest" then
						local latest = simul.version_line(rest)
						if latest ~= nil then
							Proc.latest = latest
						end
					elseif key ~= nil then
						local pane = tonumber(key)
						if pane ~= nil and missing[pane] and rest ~= nil and rest ~= "" then
							local decoded, info = pcall(tern.json.decode, rest)
							if decoded and type(info) == "table" then
								Proc.info[pane], Proc.unanswered[pane], missing[pane] = info, nil, nil
							end
						end
					end
				end
				-- A truncated answer can omit the entire line. Like a blank
				-- one it keeps the previous launch and gets three retries.
				for pane in missing do
					local tries = (Proc.unanswered[pane] or 0) + 1
					Proc.unanswered[pane] = tries
					if tries <= 3 then retry(pane) end
				end
				publish_versions(os.time(), asked, current)
			end)
			if not ok then
				warn_once("versions-publish", "cannot store versions", tostring(failure))
			end
		end)
	end)
	if not started then
		versions_busy = false
		retry_all()
		warn_once("versions-spawn", "cannot run /bin/sh", tostring(err))
	end
end

-- Whether a window's request of `kind` asks for a look now: a `new` one does,
-- and one whose look stored nothing asks again 30 s later, three looks in all.
-- What stores the look clears `Proc.owed[kind]`.
function Proc.requested(kind: string, new: boolean, clock: number): boolean
	if new then
		Proc.owed[kind] = { at = clock, left = 3 }
	end
	local owed = Proc.owed[kind]
	if owed == nil or owed.left == 0 or clock < owed.at then
		return false
	end
	owed.at, owed.left = clock + 30000, owed.left - 1
	return true
end

-- Looks at a pane's process when it is new here, when an event may have
-- changed it (`Proc.due`), every OUTDATED_MS while it runs an older omp than
-- the newest, at every VERSIONS_MS and at once for every pane when a window
-- asks. The newest omp comes from Tern's state file (no process), or from
-- `omp --version` for a binary Tern does not manage. Stores `versions` when
-- anything in it changed (a pane's build stamp and session file come from the
-- transcript links, so they change it without a look).
local function check_versions(rows: { { pane: number, cwd: string } })
	if not primary.owns() then return end
	if versions_busy then
		return
	end
	local clock = tern.now()
	local request = tern.kv.get(VERSIONS_REQUEST_KEY)
	-- A number from a window; anything else (including nil) asks for nothing.
	local stamp = tonumber(request)
	local new = stamp ~= nil and stamp > versions_request
	if new then
		versions_request = stamp :: number
	end
	local requested = Proc.requested("versions", new, clock)
	local heartbeat = clock - versions_at >= VERSIONS_MS
	if heartbeat then
		versions_at = clock
	end
	-- The newest omp.
	local bin, state = omp_binary()
	if bin ~= Proc.bin then
		Proc.bin, Proc.latest = bin, nil
		Proc.latest_at, Proc.version_at = -math.huge, -math.huge
		Proc.dirty = true
	end
	local ask_bin: string? = nil
	if bin ~= nil and (requested or clock - Proc.latest_at >= LATEST_MS) then
		Proc.latest_at = clock
		local found = if state ~= nil then installed_version(state) else nil
		if found ~= nil then
			if found ~= Proc.latest then
				Proc.latest = found
				Proc.dirty = true
			end
		elseif Proc.latest == nil or requested or clock - Proc.version_at >= VERSIONS_MS then
			Proc.version_at = clock
			ask_bin = bin
		end
	end
	-- The panes whose process is due for a look.
	local panes = version_panes(rows)
	local current = Proc.version_members(panes)
	local ask: { number } = {}
	local latest = Proc.latest
	for _, pane in panes do
		local looked = Proc.looked[pane]
		local due = Proc.due[pane]
		local launch = if latest ~= nil and looked ~= nil then launch_of(pane) else nil
		local outdated = launch ~= nil and launch.version ~= nil and simul.version_compare(launch.version :: string, latest :: string) < 0
		if
			requested
			or heartbeat
			or looked == nil
			or (due ~= nil and due <= clock)
			or (outdated and clock - (looked :: number) >= OUTDATED_MS)
		then
			table.insert(ask, pane)
		end
	end
	-- The lookup of the CLI can raise: then these stay due.
	local cli = if #ask > 0 then tern_cli() else nil
	for _, pane in ask do
		Proc.looked[pane] = clock
		Proc.due[pane] = nil
	end
	-- A pane no longer listed as an omp pane is forgotten.
	for pane in Proc.due do
		if not current[pane] then
			Proc.due[pane] = nil
		end
	end
	for pane in Proc.unanswered do
		if not current[pane] then Proc.unanswered[pane] = nil end
	end
	for pane in Proc.looked do
		if not current[pane] then
			Proc.looked[pane], Proc.fed[pane] = nil, nil
		end
	end
	if cli ~= nil or ask_bin ~= nil then
		run_versions(cli, ask, ask_bin, requested)
	elseif Proc.dirty or requested then
		publish_versions(os.time(), requested, current)
	end
end

-- Background agents ------------------------------------------------------------------------

-- The background look. Arguments: the Tern CLI, then the window keys to probe.
-- Prints "@@ [<key>] " and `tern inspect --window <key> --json` on one line for
-- each key Tern keeps sessions under, and "@@- [<key>]" for a key Tern says no
-- window has (the closed sessions count that as an answer); any other failure
-- prints nothing.
local BACKGROUND_SCRIPT = [==[
PATH=/usr/bin:/bin
cli=$1; shift
err=$(mktemp) || exit 1
trap 'rm -f "$err"' EXIT
trap 'exit 1' HUP INT TERM
for k in "$@"; do
  if out=$("$cli" inspect --window "$k" --json 2>"$err"); then
    printf '@@ [%s] ' "$k"
    printf '%s' "$out" | tr -d '\n'
    printf '\n'
  elif grep -q 'no window has key' "$err"; then
    printf '@@- [%s]\n' "$k"
  fi
done
]==]

-- Pins one window's panes in Needs you against hibernation
-- (lib/keep_awake.luau). `rows`: the window's panes in a look that started at
-- `started`, epoch s.
function Proc.keep_awake(window: string, rows: { any }, started: number)
	local ok, why = pcall(function()
		require("./lib/keep_awake").look(tern, host_api, tern_cli(), window, rows, started, primary.owns, warn_once)
	end)
	if not ok then warn_once("keep-awake-look", "cannot keep the agents in Needs you awake", tostring(why)) end
end

-- The limit of a look at `count` windows, one `tern inspect` after another: a
-- Tern that takes a second for each still answers for all.
function Proc.look_ms(count: number): number
	return math.max(BACKGROUND_TIMEOUT_MS, 1500 * count)
end

-- The idle lane's closed sessions (lib/recent_closed.luau): every pane of an
-- inspect answer (the first window's), the closed windows' running omps (the
-- background look's `background`) and, when other windows are open, their
-- panes from one `tern inspect --window` each (BACKGROUND_SCRIPT, one `sh`).
-- An open window that gives no answer leaves its panes unknown, so the look
-- infers nothing then; its sessions stay linked as it last said. A VM that is
-- not the primary looks too, for its own links, and publishes nothing.
-- `started_s`: when the inspect started, epoch s.
function Proc.look_closed(info: any, started_s: number)
	if type(info) ~= "table" or type(info.panes) ~= "table" then
		return
	end
	local panes: { any } = {}
	local function add(rows: any, window: string, looked_at: number)
		if primary.owns() then
			local ok, why = pcall(require("./lib/hibernate").publish, host_api, window, rows, primary.owns)
			if not ok then warn_once("hibernate", "cannot store sleeping panes", tostring(why)) end
			ok, why = pcall(require("./lib/cut_off").look, tern, host_api, window, rows, primary.owns, warn_once)
			if not ok then warn_once("cut-off-look", "cannot look for turns that a restart interrupted", tostring(why)) end
			Proc.keep_awake(window, rows, looked_at)
		end
		for _, p in rows do
			if type(p) == "table" and type(p.pane) == "number" then
				local status = p.exited
				table.insert(panes, {
					pane = p.pane,
					window = window,
					file = if type(p.omp_session_file) == "string" and p.omp_session_file ~= "" then p.omp_session_file else nil,
					exited = type(status) == "number" or type(status) == "table" or status == true,
					title = if type(p.title) == "string" then p.title else "",
					cwd = if type(p.cwd) == "string" then p.cwd else "",
				})
			end
		end
	end
	add(info.panes, "", started_s)
	local ok_bg, bg = pcall(tern.kv.get, BACKGROUND_KEY)
	if ok_bg and type(bg) == "table" and type(bg.panes) == "table" then
		for key, row in bg.panes do
			local pane = tonumber(key)
			if pane ~= nil and type(row) == "table" and type(row.file) == "string" and row.file ~= "" then
				table.insert(panes, { pane = pane, file = row.file, exited = false, background = true,
					window = if type(row.window) == "string" then row.window else nil,
					title = if type(row.title) == "string" then row.title else "", cwd = if type(row.cwd) == "string" then row.cwd else "" })
			end
		end
	end
	local others: { string } = {}
	local keys: { string } = {}
	-- The base inspect answered for the first window; the others for theirs.
	local inspected: { [string]: boolean } = { [""] = true }
	for key in simul.open_windows(info) or {} do
		table.insert(keys, key)
		inspected[key] = true
		if key ~= "" then
			table.insert(others, key)
		end
	end
	table.sort(others)
	table.sort(keys)
	-- Settled: the open windows are the last look's, and a background look
	-- that started after they changed finished well (its `background` holds
	-- the closed windows' panes).
	local layout = table.concat(keys, ",")
	if layout ~= Proc.closed_windows then
		Proc.closed_windows, Proc.closed_layout_at = layout, tern.now()
		-- The last live sessions were the old windows': none known until
		-- the new ones answer.
		Proc.live = nil
	end
	local settled = Proc.background_ok >= Proc.closed_layout_at
	-- The running sessions of all windows, or none known until every open
	-- window answered and a complete look at the closed ones started after
	-- the windows last changed.
	local function note_live()
		local closed = Proc.background_live
		if closed == nil or closed.started < Proc.closed_layout_at then
			Proc.live = nil
			return
		end
		local files: { string } = {}
		for _, p in panes do
			if not p.exited and p.file ~= nil and not p.background then
				table.insert(files, p.file)
			end
		end
		Proc.live = { open = files, closed = closed.files, at = tern.now() }
	end
	if #others == 0 then
		note_live()
		Proc.note_closed(os.time(), panes, settled, inspected)
		return
	end
	local cli = tern_cli()
	if cli == nil or Proc.closed_busy then
		if cli == nil then Proc.live = nil end
		return
	end
	table.sort(others)
	local args: { string } = { "/bin/sh", "-c", BACKGROUND_SCRIPT, "sh", cli }
	for _, key in others do
		table.insert(args, key)
	end
	Proc.closed_busy = true
	local others_at, asked = os.time(), tern.now()
	local started = pcall(function()
		require("./lib/deadline").run(tern, args, { timeout_ms = Proc.look_ms(#args - 5) }, function(result: ProcessResult, _cx: any)
			Proc.closed_busy = false
			-- An answer for windows that have changed since is not this
			-- layout's: its panes count for nothing live.
			if result.status ~= 0 or result.timed_out or Proc.closed_windows ~= layout then
				Proc.live = nil
				return
			end
			local got = 0
			for line in string.gmatch(result.stdout, "[^\n]+") do
				local window, rest = string.match(line, "^@@ %[([^%]]*)%] (.*)$")
				local ok, other = false, nil
				if rest ~= nil then
					ok, other = pcall(tern.json.decode, rest)
				end
				if ok and type(other) == "table" and type(other.panes) == "table" then
					Proc.answers += 1
					Proc.others[window :: string] = { panes = other.panes, started = asked, turn = Proc.answers }
					Proc.confirm_unlinked(other.panes, asked)
					add(other.panes, window :: string, others_at)
					got += 1
				end
			end
			local all = Proc.every_pane(Proc.first)
			local sessions = Proc.sessions(all)
			local ok_programs, failure_programs = pcall(note_programs, all)
			if not ok_programs then
				warn_once("programs", "cannot note the panes' programs", tostring(failure_programs))
			end
			if not require("./lib/kv").equal(sessions, exact) then
				exact = sessions
				local ok_link, failure_link = pcall(relink)
				if not ok_link then
					warn_once("relink", "cannot link transcripts", tostring(failure_link))
				end
			end
			if got ~= #others then
				Proc.live = nil
			else
				note_live()
				local ok_note, failure = pcall(Proc.note_closed, os.time(), panes, settled, inspected)
				if not ok_note then
					warn_once("recent-closed", "cannot keep the closed sessions", tostring(failure))
				end
			end
		end)
	end)
	if not started then
		Proc.closed_busy = false
		Proc.live = nil
	end
end

-- Stores what the look found (`background`) when it changed, and after a
-- window asked (its `at` then tells the window the look is newer than its act).
-- `closed` (the keys Tern keeps sessions under for a closed window) goes with
-- it: a window drops such a window's summary from its note at once, not when
-- the summary goes stale a minute later. `gone`: the keys no window has any
-- more, whose omp pane maps count for nothing (omp_panes).
local function publish_background(found: { [string]: any }, closed: { string }, gone: { string }, now: number, asked: boolean)
	if not primary.owns() then return end
	table.sort(closed)
	table.sort(gone)
	local encoded = tern.json.encode(found) .. "\n" .. table.concat(closed, ",") .. "\n" .. table.concat(gone, ",")
	if encoded ~= background_published or asked then
		require("./lib/kv").set(host_api, BACKGROUND_KEY, { at = now, closed = tern.json.array(closed), gone = tern.json.array(gone), panes = found })
		background_published = encoded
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
	for _, key in simul.background_keys(open, math.max(BACKGROUND_KEYS, background_high)) do
		table.insert(args, key)
	end
	-- A closed window the numbers miss (quick, a key past them after a reload)
	-- while the closed sessions hold one of its sessions, which only its answer
	-- can close, or the stored look has a row of it, which only its answer can
	-- drop.
	local function probe(key: any)
		if type(key) == "string" and not open[key] and not table.find(args, key, 6) then
			table.insert(args, key)
		end
	end
	for _, key in require("./lib/recent_closed").windows() do
		probe(key)
	end
	local ok_stored, stored = pcall(tern.kv.get, BACKGROUND_KEY)
	if ok_stored and type(stored) == "table" and type(stored.panes) == "table" then
		for _, row in stored.panes do
			if type(row) == "table" then probe(row.window) end
		end
	end
	background_busy = true
	-- A window that gave no answer is asked again soon, three times in a row;
	-- then each BACKGROUND_MS until it answers. `silent`: those windows.
	local function again(silent: { [string]: boolean })
		local counts: { [string]: number } = {}
		for key in silent do
			counts[key] = (Proc.silent_looks[key] or 0) + 1
			if counts[key] <= 3 and background_at > -math.huge then
				background_at = tern.now() - BACKGROUND_MS + 30000
			end
		end
		Proc.silent_looks = counts
	end
	-- The closed sessions trust a look only for the open windows it started
	-- under: one that started before they changed leaves the next look due.
	local launched, launched_s = tern.now(), os.time()
	local started, err = pcall(function()
		require("./lib/deadline").run(tern, args, { timeout_ms = Proc.look_ms(#args - 5) }, function(result: ProcessResult, _cx: any)
			background_busy = false
			background_at = if Proc.closed_layout_at > launched then -math.huge else tern.now()
			if result.status ~= 0 or result.timed_out then
				Proc.background_live, Proc.live = nil, nil
				local silent: { [string]: boolean } = {}
				for i = 6, #args do silent[args[i]] = true end
				-- Those with a whole line before the look broke off did answer.
				for line in string.gmatch(result.stdout or "", "([^\n]*)\n") do
					local key = string.match(line, "^@@%-? %[([^%]]*)%]")
					if key ~= nil then silent[key] = nil end
				end
				again(silent)
				warn_once("background", "background look failed", result.status, result.stderr)
				return
			end
			local now = os.time()
			local found: { [string]: any } = {}
			local closed: { string } = {}
			local since: { [number]: { working: boolean, since: number } } = {}
			local Background = require("./lib/background")
			-- `seen` survives a reload and a change of primary in what the last
			-- look stored: the later time wins.
			local ok_raw, raw = pcall(tern.kv.get, BACKGROUND_KEY)
			Background.merge(if ok_raw and type(raw) == "table" then raw.panes else nil)
			local looked: { [string]: boolean } = {}
			-- The keys that answered (sessions, or none): what the closed
			-- sessions take as evidence for a closed window's pane.
			local answered: { [string]: boolean } = {}
			local gone: { string } = {}
			for line in string.gmatch(result.stdout, "[^\n]+") do
				local none = string.match(line, "^@@%- %[([^%]]*)%]$")
				if none ~= nil then
					answered[none] = true
					if not open[none] then
						table.insert(gone, none)
					end
				end
				local key, rest = string.match(line, "^@@ %[([^%]]*)%] (.*)$")
				local ok, info = false, nil
				if key ~= nil and not open[key] then
					ok, info = pcall(tern.json.decode, rest)
				end
				if ok and type(info) == "table" and type(info.panes) == "table" then
					table.insert(closed, key :: string)
					looked[key :: string] = true
					answered[key :: string] = true
					Proc.background_read[key :: string] = now
					Proc.keep_awake(key :: string, info.panes, launched_s)
					local n = tonumber(key)
					if n ~= nil and n + BACKGROUND_PAST > background_high then
						background_high = n + BACKGROUND_PAST
					end
					for _, row in simul.background_panes(info) do
						-- Since when it works or is quiet stays put while that holds, so
						-- the value (and the lists built on it) do not change each look;
						-- a quiet time that moved means a turn ran between two looks.
						local held = background_since[row.pane]
						local quiet = now - math.floor(row.quiet_ms / 1000)
						local began = if held ~= nil and held.working == row.working
								and (row.working or math.abs(held.since - quiet) <= 2)
							then held.since
							else quiet
						since[row.pane] = { working = row.working, since = began }
						-- It needs you once it went quiet after it was first seen or
						-- marked done (lib/background.luau).
						local seen, needs = Background.note(row.pane, now, row.working, if row.working then now else began, key :: string)
						found[tostring(row.pane)] = {
							window = key,
							title = row.title,
							cwd = row.cwd,
							file = row.file,
							working = row.working,
							since = began,
							seen = seen,
							needs = needs,
						}
					end
				end
			end
			-- A closed window's probe that printed no line proves nothing about
			-- its agents: their rows stay as the last look stored them, marked
			-- with when the window last answered (`stale`). A row goes once the
			-- window answers, no window has its key, the window opens again, or
			-- a window's script closed its pane (BACKGROUND_CLOSED_KEY).
			local silent: { [string]: boolean } = {}
			for i = 6, #args do
				if not answered[args[i]] then silent[args[i]] = true end
			end
			if ok_raw and type(raw) == "table" and type(raw.panes) == "table" then
				local ok_shut, shut = pcall(tern.kv.get, Contracts.BACKGROUND_CLOSED_KEY)
				for key, row in raw.panes do
					local pane = tonumber(key)
					if pane == nil or found[key] ~= nil or type(row) ~= "table" or not silent[row.window] then continue end
					-- After a reload no answer's time is known (`raw.at` is the last
					-- change, not the last answer): 0.
					local stale = row.stale or Proc.background_read[row.window] or 0
					local closed_at = if ok_shut and type(shut) == "table" then shut[key] else nil
					-- With no answer's time, a mark from before the value was written
					-- says nothing: that look still stored the row.
					local since_at = if stale > 0 then stale elseif type(raw.at) == "number" then raw.at else 0
					if type(closed_at) == "number" and closed_at >= since_at then
						require("./lib/recent_closed").shut(row.file, closed_at)
						continue
					end
					found[key] = { window = row.window, title = row.title, cwd = row.cwd, file = row.file, working = row.working,
						since = row.since, seen = row.seen, needs = row.needs, stale = stale }
					since[pane] = background_since[pane]
				end
			end
			background_since = since
			local panes: { [number]: boolean } = {}
			for pane in since do panes[pane] = true end
			Background.keep(panes, looked, open)
			Background.last = { found = found, closed = closed, gone = gone }
			-- Every closed window's key answered: its running sessions are known.
			local complete = next(silent) == nil
			again(silent)
			local files: { string } = {}
			for _, row in found do
				if type(row.file) == "string" and row.file ~= "" then
					table.insert(files, row.file)
				end
			end
			Proc.background_live = if complete then { files = files, started = launched } else nil
			-- The live sessions take the closed windows' newest answer at once,
			-- so a removal's last check sees an agent this look found.
			if Proc.live ~= nil then
				if complete and launched >= Proc.closed_layout_at then
					Proc.live.closed = files
				else
					Proc.live = nil
				end
			end
			local published, failure = pcall(publish_background, found, closed, gone, now, asked)
			if published then
				if asked then Proc.owed.background = nil end
				Proc.background_ok = math.max(Proc.background_ok, launched)
				Proc.background_gen += 1
				Proc.background_answered = answered
			end
			if not published then
				warn_once("background-publish", "cannot store the background agents", tostring(failure))
			end
		end)
	end)
	if not started then
		background_busy = false
		background_at = tern.now()
		Proc.background_live, Proc.live = nil, nil
		warn_once("background-spawn", "cannot run /bin/sh", tostring(err))
	end
end

-- Looks every BACKGROUND_MS, at once after a window opened or closed (see
-- `note_windows`), and when a window asks. With no window open there is no
-- roster to show them, and every window would count as closed: no look.
local function check_background()
	local Background = require("./lib/background")
	if not primary.owns() then
		-- Another host half looks now: this one starts clean if it is the
		-- primary again (its next look merges what that one stored).
		Background.reset()
		return
	end
	-- A roster marked a closed window's agent done (kv `background_done`, from
	-- any window): move its `seen` forward and store the last look again, so
	-- its card leaves needs you now (lib/background.luau). Inline: this file
	-- keeps its top-level locals few (Luau's register limit).
	local ok_done, done = pcall(tern.kv.get, Background.DONE_KEY)
	local last = Background.last
	if last ~= nil and ok_done and Background.apply_done(done) then
		Background.refresh(last.found, os.time())
		-- A kept row whose pane a script closed since goes first: this write
		-- moves the value's `at` past the mark, so no later look would see it.
		local ok_shut, shut = pcall(tern.kv.get, Contracts.BACKGROUND_CLOSED_KEY)
		local ok_raw, raw = pcall(tern.kv.get, BACKGROUND_KEY)
		if ok_shut and type(shut) == "table" and ok_raw and type(raw) == "table" then
			for key, row in last.found do
				local closed_at = shut[key]
				if type(closed_at) == "number" and row.stale ~= nil
					and closed_at >= (if row.stale > 0 then row.stale elseif type(raw.at) == "number" then raw.at else 0) then
					require("./lib/recent_closed").shut(row.file, closed_at)
					last.found[key] = nil
				end
			end
		end
		local stored, failure = pcall(publish_background, last.found, last.closed, last.gone, os.time(), true)
		if not stored then
			warn_once("background-publish", "cannot store the background agents", tostring(failure))
		end
	end
	if background_busy or not inspected or next(background_windows) == nil then
		return
	end
	local request = tern.kv.get(BACKGROUND_REQUEST_KEY)
	-- A number from a window; anything else (including nil) asks for nothing.
	local stamp = tonumber(request)
	local new = stamp ~= nil and stamp > background_request
	if new then
		background_request = stamp :: number
	end
	local asked = Proc.requested("background", new, tern.now())
	if asked or tern.now() - background_at >= BACKGROUND_MS then
		run_background(asked)
	end
end

-- Past sessions -----------------------------------------------------------------------------

local PAST_TIMEOUT_MS = 10000
local past_busy = false
local past_at = -math.huge
-- Only a complete publication earns the long interval. A failure defers
-- another attempt with the same inputs, not a look at a different project.
local past_seen = { current = "", failed = "", retry_at = 0, delay_s = 0 }


-- Commit the in-memory signature only after the file and pointer succeed.
local function publish_past(by_dir: { [string]: { Contracts.PastSession } })
	if primary.owns() and (not Proc.restored.past or not Past.same(by_dir)) then
		local value = Past.value(by_dir, os.time(), function(v: any): number
			return #tern.json.encode(v)
		end)
		require("./lib/store").set(host_api, Past.KEY, value)
		Proc.restored.past = true
	end
	-- Past is also the local roster's model, even in the secondary VM.
	Past.set(by_dir)
end

-- Looks at the past sessions of the directories the rosters show
-- (`Past.wanted`): one `sh` (`Past.SCRIPT`) when the directories or the session
-- files the panes write change, else every TIME.past_s (ten minutes: closing
-- a pane or switching its session changes the live files, which looks at
-- once). A file a pane writes (as `tern inspect` names it, or as the newest of
-- its directory) is live and left out, so this waits for the first inspect:
-- before it, any file could be live.
-- With no roster open there is nothing to look at, and the last look stays.
local function run_past(now: number, bg: any)
	if not inspected then return end
	-- Find needs the current live set even without cards or during a scan.
	local live: { string } = {}
	for pane, path in exact do
		if listed[pane] then
			table.insert(live, path)
		end
	end
	for pane, link in links do
		if listed[pane] and link.path ~= nil and link.via ~= "exact" and link.via ~= "remote" then
			table.insert(live, link.path)
		end
	end
	-- A closed window's omps write theirs too (the last background look).
	if type(bg) == "table" and type(bg.panes) == "table" then
		for key, row in bg.panes do
			local pane = tonumber(key)
			if pane ~= nil and listed[pane] and exact[pane] == nil and type(row) == "table" and type(row.file) == "string" and row.file ~= "" then
				table.insert(live, row.file)
			end
		end
	end
	require("./lib/archive").live(live)
	if past_busy then return end
	local dirs = Past.wanted()
	if #dirs == 0 then return end
	table.sort(live)
	-- One look per session folder; the directories that share one (omp gives
	-- `/a-b` and `/a/b` one folder) split its sessions by header (Past.assign).
	local folders: { string } = {}
	local dirs_of: { [string]: { string } } = {}
	local canon = cache.session_path(tern.runtime.os)
	local keep = Contracts.LIMIT.past
	for _, cwd in dirs do
		local folder = folder_of(cwd, canon)
		if folder ~= nil then
			if dirs_of[folder] == nil then
				dirs_of[folder] = {}
				table.insert(folders, folder)
			end
			local shared = dirs_of[folder]
			table.insert(shared, cwd)
			keep = math.max(keep, Contracts.LIMIT.past * #shared)
		end
	end
	-- The directories too: which directories share a session folder decides
	-- whose its sessions are.
	local key = table.concat(dirs, "\n") .. "\n\n" .. table.concat(folders, "\n") .. "\n\n" .. table.concat(live, "\n")
	if key == past_seen.current and now - past_at < Contracts.TIME.past_s then return end
	if key == past_seen.failed and tern.now() < past_seen.retry_at then return end
	local function retry()
		-- A permanently unreadable folder falls back to the normal cadence.
		past_seen.delay_s = if key == past_seen.failed then math.min(Contracts.TIME.past_s, past_seen.delay_s * 2) else 10
		past_seen.failed, past_seen.retry_at = key, tern.now() + past_seen.delay_s * 1000
	end
	local function finish(out: string)
		local found, cwds = Past.parse(out, tern.json.decode, keep)
		local by_dir = Past.assign(found, cwds, dirs_of, canon, HOME)
		-- A missing marker or a failed read is not an empty folder. Keep
		-- its last rows, but let the other folders publish and finish.
		local failed: { [string]: boolean } = {}
		for folder, shared in dirs_of do
			if found[folder] == nil then
				for _, dir in shared do failed[dir] = true end
			end
		end
		local partial = next(failed) ~= nil
		local covered = if partial then {} else dirs
		for _, dir in dirs do
			if failed[dir] then
				by_dir[dir] = Past.all()[dir]
			else
				-- No session folder on disk: the index can still have rows.
				by_dir[dir] = by_dir[dir] or {}
				if partial then table.insert(covered, dir) end
			end
		end
		publish_past(by_dir)
		Past.cover(covered)
		if partial then
			past_seen.current = ""
			retry()
			warn_once("past-folder", "cannot read a past session folder")
		else
			Past.running(live)
			past_seen.current, past_seen.failed, past_at = key, "", now
		end
	end
	local function accept(out: string)
		local ok, failure = pcall(finish, out)
		if not ok then
			retry()
			warn_once("past-read", "cannot read the past sessions", tostring(failure))
		end
	end
	if #folders == 0 then
		accept("")
		return
	end
	past_busy = true
	local started, err = pcall(function()
		require("./lib/deadline").run(tern, Past.argv(folders, tern.runtime.os, keep), { stdin = Past.stdin(live), timeout_ms = PAST_TIMEOUT_MS }, function(result: ProcessResult, _cx: any)
			past_busy = false
			if result.status ~= 0 or result.timed_out then
				retry()
				warn_once("past", "listing past sessions failed", result.status, result.stderr)
				return
			end
			accept(result.stdout)
		end)
	end)
	if not started then
		past_busy = false
		retry()
		warn_once("past-spawn", "cannot run /bin/sh", tostring(err))
	end
end

-- The summaries of the sessions an open session explorer lists (Past.asked):
-- one `sh` (Past.SUMMARY_SCRIPT) at a time and one file per `sh`
-- (Past.read_next), for the files not read at their modification time. A
-- file whose read fails gets `no summary`, so it is not tried again on every
-- tick; the files after it stay asked. The next explorer that lists a
-- changed file reads it.
local function run_summaries()
	Past.read_next(tern.runtime.os, tern.json.decode, function(argv: { string }, done: (result: any) -> ())
		require("./lib/deadline").run(tern, argv, { timeout_ms = PAST_TIMEOUT_MS }, done)
	end, warn_once)
end

-- An explorer that opens wakes the read at once (Past.ask), in a timer of its
-- own; the fixture's canned summaries stand in for the read.
Past.wake = function()
	tern.timer(0, function()
		local ok, failure = pcall(function()
			if fixture.enabled then
				local asked = Past.asked()
				if #asked > 0 then
					Past.put(asked, fixture.summaries(asked))
				end
			else
				run_summaries()
			end
		end)
		if not ok then
			warn_once("summary-wake", "cannot read the session summaries", tostring(failure))
		end
	end)
end

-- Each built-in reader runs in its own child, so a timeout affects only
-- that source. Git and discovery poll every 30 seconds; forge polls a
-- batch every five minutes (API quota).
-- Whether this machine can read a forge (`layers.sh have`) is asked once per
-- run (the bar offers the forge chip only where it can be filled), then
-- every ten minutes while a chip is on. The layer providers add their own
-- chips (`Providers`). The fixture uses canned facts unless
-- SIMUL_LAYERS=real.
local LAYERS_S = 30
local FORGE_S = 300
local HAVE_S = 600
local LAYERS_TIMEOUT_MS = 30000
local LAYERS_REAL = not fixture.enabled or tern.getenv("SIMUL_LAYERS") == "real"
local layer_polls = {
	git = { at = -math.huge, key = nil :: string?, busy = false, reader = Layers.git_reader() },
	context = { at = -math.huge, key = nil :: string?, busy = false, reader = Layers.git_reader() },
	repos = { at = -math.huge, key = nil :: string?, busy = false, scan = nil :: any, config = nil :: any, scope = nil :: string?, outs = nil :: { [string]: boolean }? },
	forge = { at = -math.huge, key = nil :: string?, busy = false },
}
local have_poll = { at = -math.huge, busy = false }

-- The key names only the collection inputs, not unrelated sphere edits. The
-- third value, the scope, leaves out the exclusions (`repo-out:`), which
-- come fourth as a set: a Hide keeps the scan and the cards it found.
local function discovery_input(): (string?, string?, string?, { [string]: boolean }?)
	local ok, raw = pcall(tern.kv.get, "settings")
	if not ok then return nil, nil end
	local settings = simul.settings(raw)
	local days = tonumber(settings.discovery)
	if days == nil then return nil, nil end
	local editor = require("./lib/spheres_editor")
	local RP = require("./lib/repo_projects")
	local view = editor.view({ settings = settings, roots_env = tern.getenv("SIMUL_ROOTS") } :: any)
	local poll = layer_polls.repos
	local cached = poll.config
	if cached ~= nil and cached.view == view and cached.choice == settings.discovery then
		return cached.input, sessions_dir(), cached.scope, cached.outs
	end
	local home = editor.home()
	local choices = RP.read(view.reg.tree, home, tern.runtime.os == "macos")
	local inc, out = {}, {}
	for folder in choices.inc do table.insert(inc, folder) end
	for folder in choices.out do table.insert(out, folder) end
	table.sort(inc)
	table.sort(out)
	-- An array gives the key a fixed order at every read. The sixth entry
	-- lists the projects folders whose spheres show every direct folder.
	local roots, folder_roots = editor.layer_roots(view, home)
	local input = tern.json.encode({ days, roots, inc, out, home, folder_roots })
	local scope = tern.json.encode({ days, roots, inc, home, folder_roots })
	poll.config = { view = view, choice = settings.discovery, input = input, scope = scope, outs = choices.out }
	return input, sessions_dir(), scope, choices.out
end

-- Runs tools/layers.sh with `args`; `take` gets its decoded JSON object.
local function spawn_layers(args: { string }, take: (raw: any) -> (), job: { busy: boolean }, stdin: string?, on_timeout: (() -> ())?)
	local argv = { "/bin/sh", tern.plugin.dir .. "/tools/layers.sh" }
	for _, arg in args do
		table.insert(argv, arg)
	end
	job.busy = true
	local started, err = pcall(function()
		-- `repos` is one Perl process with its own, shorter deadline.
		local opts = { stdin = stdin, timeout_ms = if args[1] == "repos" then 3000 else LAYERS_TIMEOUT_MS }
		local run = if args[1] == "repos" then tern.process.run else function(a, o, done)
			require("./lib/deadline").run(tern, a, o, done)
		end
		run(argv, opts, function(result: ProcessResult, _cx: any)
			job.busy = false
			if result.status ~= 0 or result.timed_out then
				if result.timed_out and on_timeout ~= nil then on_timeout() end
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
		job.busy = false
		warn_once("layers-spawn", "cannot run tools/layers.sh", tostring(err))
	end
end

-- The layer providers (docs/reference/layer-providers.md): executables in
-- `$XDG_CONFIG_HOME/simul/layers` (else `~/.config/simul/layers`), one chip
-- each, named by the file name before its first dot. The folder is listed
-- every LIST_S. Each provider is described (asked with no folders) when it
-- appears, again every HAVE_S, and every LIST_S while it has not answered;
-- while its chip is on it runs for the card folders: at once on a chip or
-- folder change, then every `every` seconds it asks for. Up to four run at
-- once, never two for one id. A describe and a facts run keep separate due
-- times, not snapshots of the request.
type ProviderEntry = {
	path: string, describe_at: number, retry_at: number, facts_due: number?, kicked: boolean?, at: number,
	dirs_key: string?, forge_key: string?, options_key: string?, context_seen: string, context_at: number?,
	facts_options: { [string]: string }?,
}
type ProviderLink = { id: string, path: string, invalid: boolean?, pending: boolean? }
local Providers = {
	LIST_S = 30,
	MAX_RUNNING = 4,
	running = 0,
	busy = {} :: { [string]: boolean },
	TIMEOUT_MS = 30000,
	MAX_OUT = 1024 * 1024,
	PATH = "/usr/bin:/bin:/opt/homebrew/bin:/usr/local/bin:" .. HOME .. "/.local/bin",
	listing = false,
	candidates = {} :: { [string]: { string } },
	links = {} :: { [string]: ProviderLink },
	TARGET = [[test -f "$1" && test -x "$1"]],
	targets = {} :: { [number]: ProviderLink },
	first = 1, last = 0, checking = 0,
	listed_at = -math.huge,
	known = {} :: { [string]: ProviderEntry },
}

-- The first program wins. Skip a link only after a separate child has
-- found no executable file there, never just because the program failed.
function Providers.choose(id: string, now: number, recheck: boolean?)
	local path: string? = nil
	local candidates = Providers.candidates[id]
	if candidates then
		for _, candidate in candidates do
			local link = Providers.links[candidate]
			if not link or not link.invalid then
				path = candidate
				break
			end
			if recheck then Providers.queue_target(link) end
		end
	end
	local old = Providers.known[id]
	if (if old then old.path else nil) == path then return end
	local pushed = Providers.pushed[id]
	if old or pushed then Layers.provider_drop(id) end
	if path then
		if pushed then pushed.text = nil end
		Providers.known[id] = { path = path, describe_at = now, retry_at = now, at = -math.huge, context_seen = "" }
	else
		Providers.known[id] = nil
		if pushed and not pushed.busy and not table.find(Providers.read_queue, id) then
			pushed.due_at = now
			table.insert(Providers.read_queue, id)
		end
	end
end

function Providers.queue_target(link: ProviderLink)
	if link.pending then return end
	link.pending = true
	Providers.last += 1
	Providers.targets[Providers.last] = link
end

-- A stalled target must not block the listing or probes for other ids.
-- Recheck skipped links on later listings without displacing the current
-- program or pushed file while the result is unknown.
function Providers.check_targets(now: number)
	for _ = 1, math.min(Providers.last - Providers.first + 1, Providers.MAX_RUNNING - Providers.checking) do
		local link = Providers.targets[Providers.first]
		Providers.targets[Providers.first] = nil
		Providers.first += 1
		if Providers.links[link.path] ~= link then continue end
		Providers.checking += 1
		local started = pcall(tern.process.run, { "/bin/sh", "-c", Providers.TARGET, "simul-target", link.path }, { timeout_ms = 1000 }, function(result: ProcessResult)
			Providers.checking -= 1
			link.pending = nil
			if Providers.links[link.path] ~= link or result.timed_out or (result.status ~= 0 and result.status ~= 1) then return end
			link.invalid = result.status == 1
			Providers.choose(link.id, now)
		end)
		if not started then
			Providers.checking -= 1
			link.pending = nil
		end
	end
end

function Providers.dir(): string
	local xdg = tern.getenv("XDG_CONFIG_HOME")
	return (if xdg ~= nil and xdg ~= "" then xdg else HOME .. "/.config") .. "/simul/layers"
end

-- Runs provider `id` with the request; `full`: a run for folders, which
-- replaces its facts (the describe call only takes its chip). `context`:
-- what it asked for in `wants` (Layers.context), or nil; `options`: the
-- values of the options it offers (Layers.options), or nil. Any failure of
-- a describe call removes the chip until a describe works again; a failed
-- run keeps the last facts.
function Providers.spawn(id: string, entry: ProviderEntry, dirs: { string }, forge_dirs: { string }?, full: boolean, context: { [string]: any }?, options: { [string]: string }?, draft: Layers.PromptRun?)
	local forge_list = forge_dirs or {}
	local request = {
		simul_layer = Layers.REQUEST,
		dirs = table.move(dirs, 1, #dirs, 1, tern.json.array()),
		forge = table.move(forge_list, 1, #forge_list, 1, tern.json.array()),
		context = context,
		options = options,
		act = if draft ~= nil then draft.act else nil,
	}
	local function refused(key: string, ...: any)
		warn_once("provider-" .. (if draft then "prompt-" else "") .. key .. ":" .. id, "layer provider", id, ...)
		if draft ~= nil then
			Layers.finish_prompt(id, draft, nil)
		elseif not full then
			entry.facts_options = nil
			Layers.provider_drop(id)
		end
	end
	Providers.busy[id] = true
	Providers.running += 1
	local function finish(result: ProcessResult)
		Providers.busy[id] = nil
		Providers.running -= 1
		if Providers.known[id] ~= entry then return end
		if result.status ~= 0 or result.timed_out then
			refused("run", "failed", result.status, result.timed_out, string.sub(result.stderr, 1, 400))
			local link = Providers.links[entry.path]
			if not full and link then Providers.queue_target(link) end
		elseif #result.stdout > Providers.MAX_OUT then
			refused("size", "answered more than 1 MiB")
		else
			local ok, raw = pcall(tern.json.decode, result.stdout)
			local why = if not ok then "no JSON object"
				elseif draft ~= nil then Layers.finish_prompt(id, draft, raw)
				else Layers.provider_take(id, raw, full, forge_dirs, full and #dirs > 0)
			if why ~= nil then
				refused("answer", "refused:", why)
			elseif draft == nil and full and (#dirs > 0 or type(raw.dirs) == "table") then
				entry.facts_options = options
			end
		end
	end
	local started, err = pcall(function()
		require("./lib/deadline").run(tern, { entry.path }, { stdin = tern.json.encode(request), timeout_ms = Providers.TIMEOUT_MS, env = { PATH = Providers.PATH } }, finish)
	end)
	if started and full then Layers.run_started(id, options) end
	if not started then
		Providers.busy[id] = nil
		Providers.running -= 1
		refused("spawn", "cannot run:", tostring(err))
		local link = Providers.links[entry.path]
		if not full and link then Providers.queue_target(link) end
	end
end

-- Each listing has its own pipe and completion marker. If one disk stalls,
-- the process timeout still leaves the other completed listing available.
function Providers.list(now: number)
	if Providers.listing or now - Providers.listed_at < Providers.LIST_S then return end
	Providers.listed_at, Providers.listing = now, true
	local config = Providers.dir()
	local xdg = tern.getenv("XDG_STATE_HOME")
	local state = (if xdg ~= nil and xdg ~= "" then xdg else HOME .. "/.local/state") .. "/simul/layers"
	local script = [[
export LC_ALL=C
list() (
if ! error=$(ls -d -- "$1/." 2>&1 >/dev/null); then
  case "$error" in
    *": No such file or directory"|*": Not a directory") exit 0 ;;
    *) printf '%s\n' "$error" >&2; exit 1 ;;
  esac
fi
cd -P -- "$1" || exit 1
find . -mindepth 1 -maxdepth 1 -name '[a-z0-9]*' -exec sh -c '
mode=$0
for path do
  name=${path#./}
  id=${name%%.*}
  case "$id" in *[!a-z0-9_-]*) continue ;; esac
  [ "${#id}" -le 32 ] || continue
  if [ "$mode" = pushed ]; then
    [ "$name" = "$id.json" ] || continue
  elif [ -L "$path" ]; then
    printf "@%s\0" "$path"; continue
  elif [ ! -f "$path" ] || [ ! -x "$path" ]; then
    continue
  fi
  printf "%s\0" "$path"
done' "$2" {} +
)
(list "$1" programs 2>/dev/null && printf 'OK\0') &
pid=$!
(list "$2" pushed 2>/dev/null && printf 'OK\0') >&2
wait "$pid"
]]
	local function apply(dir: string, data: string, take: (string, string, number) -> ())
		if data == "OK\0" or string.sub(data, -4) == "\0OK\0" or #data >= 16 * 1024 * 1024 then
			take(dir, data, now)
		else
			warn_once("list:" .. dir, "cannot list", dir)
		end
	end
	local ok, err = pcall(require("./lib/deadline").run, tern, { "/bin/sh", "-c", script, "simul-list", config, state }, { timeout_ms = 5000 }, function(result: ProcessResult)
		Providers.listing = false
		apply(config, result.stdout, Providers.take_programs)
		apply(state, result.stderr, Providers.take_pushed)
	end)
	if not ok then
		Providers.listing = false
		warn_once("list-spawn", "cannot list layer folders:", tostring(err))
	end
end

function Providers.take_programs(dir: string, names: string, now: number)
	local found: { [string]: { string } } = {}
	local links: { [string]: ProviderLink } = {}
	for record in string.gmatch(names, "([^%z]+)%z") do
		local name = string.match(record, "^@?%./(.+)$")
		if not name then continue end
		local id = string.match(name, "^([^.]+)")
		if id == nil or not Layers.valid_id(id) then continue end
		local path = dir .. "/" .. name
		if not found[id] then found[id] = {} end
		table.insert(found[id], path)
		if string.sub(record, 1, 1) == "@" then
			links[path] = Providers.links[path] or { id = id, path = path }
		end
	end
	Providers.candidates, Providers.links = found, links
	for id in Providers.known do
		if not found[id] then Providers.choose(id, now) end
	end
	for id, candidates in found do
		if #candidates > 1 then table.sort(candidates) end
		Providers.choose(id, now, true)
	end
end

function Providers.step(now: number, on: Contracts.LayersOn, dirs: { string }, fallback_dirs: { string })
	Providers.list(now)
	Providers.check_targets(now)
	if next(Providers.known) == nil then return end
	local by_id = {}
	for _, p in Layers.view().providers do by_id[p.id] = p end
	-- Read the stored probes only for providers that ask. Do not start
	-- background probes: one folder can occupy the work queue for 90 s.
	local probes: { [string]: any }? = nil
	local budget: number? = nil
	local missing: { string }? = nil
	local dirs_key: string?, forge_key: string? = nil, nil
	-- Check cheap conditions first. Only the dispatch pass samples context
	-- or builds a request. It reads the current folders, options and prompt.
	local function poll_facts(id: string, entry: ProviderEntry, dispatch: boolean): number?
		local p = by_id[id]
		local forge_dirs: { string }? = nil
		if p ~= nil and on.forge and p.forge then
			if missing == nil then missing = Layers.forge_missing(fallback_dirs) end
			forge_dirs = missing
		end
		local facts_dirs = if p ~= nil and on[id] then dirs else nil
		local draft = Layers.pending_prompt(id, facts_dirs ~= nil)
		-- A refresh action (lib/layer_act.luau) runs it at once; one asked
		-- while nothing is asked is dropped.
		if draft == nil and Layers.kicked(id) then entry.kicked = true end
		if draft == nil and facts_dirs == nil and (forge_dirs == nil or #forge_dirs == 0) then
			-- Nothing asked: the next ask runs at once.
			entry.dirs_key, entry.forge_key, entry.options_key = nil, nil, nil
			entry.kicked = nil
			return nil
		end
		if not dispatch and entry.facts_due ~= nil then return entry.facts_due end
		local options: { [string]: string }?, options_key = nil, ""
		if p ~= nil and p.options ~= nil then options, options_key = Layers.options(id) end
		-- POSIX paths can contain a newline, but never a NUL.
		if facts_dirs ~= nil and dirs_key == nil then dirs_key = table.concat(dirs, "\0") end
		if forge_dirs ~= nil and forge_key == nil then forge_key = table.concat(forge_dirs, "\0") end
		local facts_key = if facts_dirs ~= nil then dirs_key else nil
		local missing_key = if forge_dirs ~= nil then forge_key else nil
		local refresh_at = if entry.options_key ~= nil and p ~= nil then entry.at + p.every else now
		local due = entry.kicked or now >= refresh_at or entry.dirs_key ~= facts_key
			or entry.forge_key ~= missing_key or entry.options_key ~= options_key
		local has_probes = p ~= nil and p.wants ~= nil and table.find(p.wants, "checks") ~= nil
		-- A summary computes the page checks. Sample it at most every 30 s
		-- between runs. Providers with cheaper context keep the tick cadence.
		local since = if has_probes then entry.context_at or entry.at else entry.at
		if not due and draft == nil and (facts_dirs == nil or p == nil or p.wants == nil or now - since < Layers.EVERY_MIN) then return nil end
		if not dispatch then return math.min(now, refresh_at) end
		-- A change of context alone (an agent starts, a commit lands) runs it
		-- again, but not sooner than EVERY_MIN after the last run.
		local context: { [string]: any }?, context_key = nil, ""
		if facts_dirs ~= nil and p ~= nil and p.wants ~= nil then
			if has_probes and probes == nil then
				local ok, raw = pcall(require("./lib/packed").cached, host_api, "probes_v1")
				probes = if ok and type(raw) == "table" and raw.schema == 1 and type(raw.projects) == "table" then raw.projects else {}
				local read, settings = pcall(tern.kv.get, "settings")
				budget = Contracts.budget(if read and type(settings) == "table" then settings else {})
			end
			context, context_key = Layers.context(id, facts_dirs, function(now: number)
				return require("./lib/archive").histories(Past.view(now), now)
			end, probes, budget)
		end
		if draft ~= nil then
			Providers.spawn(id, entry, facts_dirs or {}, forge_dirs, true, context, options, draft)
			return now
		end
		entry.context_at = now
		local moved = context_key ~= entry.context_seen and now - entry.at >= Layers.EVERY_MIN
		if due or moved then
			entry.kicked = nil
			entry.dirs_key, entry.forge_key, entry.options_key = facts_key, missing_key, options_key
			entry.context_seen, entry.at = context_key, now
			Providers.spawn(id, entry, facts_dirs or {}, forge_dirs, true, context, options)
			return now
		end
		return nil
	end
	-- Each id offers its oldest job. A describe must not take the place
	-- earned by waiting facts, or clear it when the describe itself runs.
	local function next_job(id: string): (number, boolean)
		local entry = Providers.known[id]
		local describe_at = if by_id[id] == nil then entry.retry_at else entry.describe_at
		if entry.facts_due ~= nil and entry.facts_due < describe_at then
			return entry.facts_due, false
		end
		return describe_at, true
	end
	local ready = {}
	for id, entry in Providers.known do
		local link = Providers.links[entry.path]
		if not Providers.busy[id] and not (link and link.pending) then
			entry.facts_due = poll_facts(id, entry, false)
			if Providers.running < Providers.MAX_RUNNING and next_job(id) <= now then table.insert(ready, id) end
		end
	end
	table.sort(ready, function(a, b)
		local x, y = next_job(a), next_job(b)
		return if x == y then a < b else x < y
	end)
	-- Bound startup work too when several executables fail to start at once.
	local slots = Providers.MAX_RUNNING - Providers.running
	for _, id in ready do
		if slots == 0 then break end
		local entry = Providers.known[id]
		local _, describe = next_job(id)
		if describe then
			entry.describe_at, entry.retry_at = now + HAVE_S, now + Providers.LIST_S
			-- A describe updates the label but keeps the last accepted figures.
			Providers.spawn(id, entry, {}, nil, false, nil, entry.facts_options)
			slots -= 1
		else
			entry.facts_due = nil
			if poll_facts(id, entry, true) ~= nil then slots -= 1 end
		end
	end
end

-- Pushed layers (docs/reference/layer-providers.md, "Push a layer through
-- a file"): `<id>.json` files in `$XDG_STATE_HOME/simul/layers` (else
-- `~/.local/state/simul/layers`) that another program writes, each in a
-- provider's answer shape. Simul runs nothing for them: it lists the folder
-- every LIST_S and reads each file with `head` in a child process (a
-- stalled disk cannot hold the host; a symbolic link works). A file that
-- did not change is not parsed again; a refused one keeps the last facts;
-- a file that goes takes its chip with it. A program provider with the
-- same id wins.
Providers.pushed = {} :: { [string]: { path: string, busy: boolean, text: string?, due_at: number? } }
Providers.read_queue = {} :: { string }
Providers.reading = 0
function Providers.take_pushed(dir: string, names: string, now: number)
	local found: { [string]: string } = {}
	for record in string.gmatch(names, "([^%z]+)%z") do
		local name = string.match(record, "^%./(.+)$")
		if not name then continue end
		local id = string.match(name, "^([^.]+)%.json$")
		if id == nil or not Layers.valid_id(id) then
			continue
		end
		if Providers.known[id] ~= nil then
			warn_once("pushed-taken:" .. id, "layer file", name, "ignored: the layer provider", id, "has that id")
		end
		found[id] = dir .. "/" .. name
	end
	for id in Providers.pushed do
		if found[id] == nil then
			Providers.pushed[id] = nil
			local p = Layers.provider(id)
			if p ~= nil and p.pushed then Layers.provider_drop(id) end
		end
	end
	local queue = Providers.read_queue
	table.clear(queue)
	for id, path in found do
		local entry = Providers.pushed[id]
		if entry == nil then
			entry = { path = path, busy = false, text = nil, due_at = now }
			Providers.pushed[id] = entry
		end
		if not entry.busy and Providers.known[id] == nil then
			entry.due_at = entry.due_at or now
			table.insert(queue, id)
		end
	end
	-- Pop the oldest from the end. A new listing cannot displace unread files.
	table.sort(queue, function(a, b)
		local x, y = Providers.pushed[a].due_at :: number, Providers.pushed[b].due_at :: number
		return if x == y then a > b else x > y
	end)
end

function Providers.push_step(now: number)
	Providers.list(now)
	local queue = Providers.read_queue
	for _ = 1, math.min(#queue, Providers.MAX_RUNNING - Providers.reading) do
		local id = table.remove(queue) :: string
		local entry = Providers.pushed[id]
		if Providers.known[id] ~= nil then continue end
		local path = entry.path
		entry.due_at = nil
		Providers.reading += 1
		entry.busy = true
		local started, err = pcall(tern.process.run, { "/usr/bin/head", "-c", tostring(Providers.MAX_OUT + 1), path }, { timeout_ms = 5000 }, function(result: ProcessResult, _cx: any)
			Providers.reading -= 1
			entry.busy = false
			if Providers.pushed[id] ~= entry then
				return
			end
			if result.timed_out or result.status ~= 0 then
				warn_once("pushed-read:" .. id, "layer file", path, "cannot be read:", result.timed_out, string.sub(result.stderr, 1, 200))
				return
			end
			if #result.stdout > Providers.MAX_OUT then
				warn_once("pushed-size:" .. id, "layer file", path, "is larger than 1 MiB")
				return
			end
			if result.stdout == entry.text then
				return
			end
			-- A program provider with this id came since the listing: it wins.
			if Providers.known[id] ~= nil then
				return
			end
			local decoded, raw = pcall(tern.json.decode, result.stdout)
			local why = if decoded then Layers.provider_take(id, raw, true, nil, true, true) else "no JSON object"
			if why ~= nil then
				warn_once("pushed-answer:" .. id .. ":" .. why, "layer file", path, "refused:", why)
			else
				entry.text = result.stdout
			end
		end)
		if not started then
			Providers.reading -= 1
			entry.busy = false
			warn_once("pushed-spawn", "cannot run head:", tostring(err))
		end
	end
end

-- A disabled reader forgets its key so enabling it always reads at once.
local function layer_due(poll: { at: number, key: string?, busy: boolean }, key: string?, now: number, interval: number): boolean
	if key ~= nil and poll.busy then return false end
	local changed = key ~= poll.key
	poll.key = key
	if key ~= nil and (changed or now - poll.at >= interval) then
		poll.at = now
		return true
	end
	return false
end

-- The layout file (lib/layout.luau): read every Layout.EVERY_S, in the
-- fixture too, by `head` in a child process, so a stalled disk or a FIFO
-- never holds the host (the read times out) and a symbolic link works
-- (tern.fs.read with a limit refuses one). No file puts the defaults back;
-- a file that cannot be read or is refused keeps the last good settings,
-- and the log says why once per reason.
local layout_poll = { at = -math.huge, busy = false }
local function run_layout(now: number)
	if layout_poll.busy or now - layout_poll.at < Layout.EVERY_S then
		return
	end
	layout_poll.at = now
	local xdg = tern.getenv("XDG_CONFIG_HOME")
	local path = (if xdg ~= nil and xdg ~= "" then xdg else HOME .. "/.config") .. "/simul/layout.json"
	local function refused(why: string)
		warn_once("layout:" .. why, "ignored", path, "(the last good one stays):", why)
	end
	layout_poll.busy = true
	local started, err = pcall(tern.process.run, { "/usr/bin/head", "-c", tostring(Layout.MAX_BYTES + 1), path }, { timeout_ms = 5000 }, function(result: ProcessResult, _cx: any)
		layout_poll.busy = false
		if result.timed_out then
			refused("the read timed out")
		elseif result.status ~= 0 then
			if string.find(result.stderr, "No such file", 1, true) then
				Layout.take(false, nil)
			else
				refused("cannot read it: " .. string.sub(result.stderr, 1, 200))
			end
		elseif #result.stdout > Layout.MAX_BYTES then
			refused("it is larger than " .. tostring(Layout.MAX_BYTES // 1024) .. " KiB")
		else
			local decoded, raw = pcall(tern.json.decode, result.stdout)
			local why = if decoded then Layout.take(true, raw) else "it is not JSON"
			if why ~= nil then refused(why) end
		end
	end)
	if not started then
		layout_poll.busy = false
		refused("cannot run head: " .. tostring(err))
	end
end

-- The chip and providers have separate results and cursors. A late context
-- read can finish after the chip turns on without overwriting its facts.
local function run_git(now: number, dirs: { string }, shown: number, key: string?, context: boolean)
	local poll = if context then layer_polls.context else layer_polls.git
	local reader = poll.reader
	if not layer_due(poll, key, now, if #reader.halves > 0 then 0 else LAYERS_S) then return end
	local batch = Layers.git_batch(reader, dirs, shown, now)
	if #batch == 0 then return end -- only slow folders and none due
	spawn_layers({ "1", "0" }, function(raw: any)
		if context then
			Layers.set_context_git(raw, batch)
		else
			Layers.merge(raw, { git = true, repos = false, forge = false, dirs = batch })
		end
		if #batch == 1 and type(raw.git) == "table" then reader.retry_at[batch[1]] = nil end
	end, poll, table.concat(batch, "\n"), function()
		Layers.git_timeout(reader, batch, os.time())
	end)
end

local function run_layers(now: number)
	if not LAYERS_REAL then
		return
	end
	local on, dirs, provider_dirs, shown, fallback_dirs = Layers.wanted()
	local ok_providers, failure_providers = pcall(Providers.step, now, on, provider_dirs, fallback_dirs)
	if not ok_providers then
		warn_once("providers-step", "cannot run the layer providers", tostring(failure_providers))
	end
	local ok_pushed, failure_pushed = pcall(Providers.push_step, now)
	if not ok_pushed then
		warn_once("pushed-step", "cannot read the pushed layers", tostring(failure_pushed))
	end
	local context = not on.git and #dirs > 0 and Layers.wants_git(on)
	local folders = if on.git or context or on.forge then tostring(shown) .. "\n" .. table.concat(dirs, "\n") else nil
	run_git(now, dirs, shown, if on.git and #dirs > 0 then folders else nil, false)
	run_git(now, dirs, shown, if context then folders else nil, true)
	if not have_poll.busy and (have_poll.at == -math.huge or ((on.git or on.forge or on.repos) and now - have_poll.at >= HAVE_S)) then
		have_poll.at = now
		spawn_layers({ "have" }, Layers.set_have, have_poll)
	end
	if layer_due(layer_polls.forge, if on.forge then folders else nil, now, FORGE_S) then
		local batch = Layers.forge_batch(dirs, shown)
		local args = { "0", "1" }
		table.move(batch, 1, #batch, #args + 1, args)
		spawn_layers(args, function(raw: any)
			Layers.merge(raw, { git = false, forge = true, repos = false, dirs = batch })
			-- A folder whose forge read failed is named in `forge_failed` and keeps
			-- its last counts (tools/layers.sh); say how many, once.
			if type(raw.forge_failed) == "table" and #raw.forge_failed > 0 then
				warn_once("layers-forge-failed", "reading the forge failed for some folders, their last counts stay:", #raw.forge_failed)
			end
		end, layer_polls.forge)
	end
	local poll = layer_polls.repos
	local input, sessions, scope, outs
	if on.repos then input, sessions, scope, outs = discovery_input() end
	local key = if input ~= nil then input .. "\n" .. (sessions or "") else nil
	-- Off clears the cards and the scan. Another scope (period, roots,
	-- inclusions or session store) keeps both and walks again from the top:
	-- each pass checks every cached row against the scope it gets
	-- (tools/layers.sh: the period, in_root, known_session), so a card the
	-- new scope leaves out goes with that pass, and the folders both scopes
	-- hold keep their cards meanwhile (a fresh walk reads the whole session
	-- index, which can take minutes). A Show (an exclusion gone) walks again
	-- the same way, so the folder the scan skipped comes back.
	local whole = if scope ~= nil then scope .. "\n" .. (sessions or "") else nil
	if whole ~= poll.scope then
		if whole == nil or poll.scan == nil then
			poll.scan = nil
			Layers.merge({ repos = {}, repos_partial = key ~= nil }, { git = false, forge = false, repos = true })
		else
			-- nil, not {}: an empty table encodes as a JSON object.
			poll.scan.stack = nil
		end
	elseif poll.scan ~= nil and outs ~= nil then
		for path in poll.outs or {} do
			if not outs[path] then
				-- nil, not {}: an empty table encodes as a JSON object.
				poll.scan.stack = nil
				break
			end
		end
	end
	poll.scope, poll.outs = whole, outs
	local interval = if poll.scan ~= nil and poll.scan.more == true then 0 else LAYERS_S
	if layer_due(poll, key, now, interval) then
		local request = { input = tern.json.decode(input :: string), scan = poll.scan, at = now,
			checkouts = require("./lib/mount_fs").of(tern).checkouts() }
		spawn_layers({ "repos", sessions or "" }, function(raw: any)
			local current, current_sessions = discovery_input()
			if poll.key ~= key or current ~= input or current_sessions ~= sessions then return end
			poll.scan = raw.scan
			Layers.merge(raw, { git = false, forge = false, repos = true })
		end, poll, tern.json.encode(request))
	end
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
	if not primary.owns() then return end
	if watching then
		return
	end
	local lease = simul.lease(tern.kv.get("export_lease"))
	if lease == nil or not simul.lease_stale(lease, now) then
		return
	end
	local current = publish.read(lease.dir)
	if type(current) ~= "table" or current.live ~= true then
		require("./lib/kv").shared(host_api, "export_lease", nil)
		return
	end
	watching = true
	inspect(function(info: any?)
		watching = false
		if not primary.owns() then return end
		-- No answer is no proof: leave the file as it is.
		if info == nil or has_window(info) then
			return
		end
		local stamp = os.time()
		local held = simul.lease(tern.kv.get("export_lease"))
		if held ~= nil and not simul.lease_stale(held, stamp) then
			return
		end
		channel.send(lease.dir, simul.attention_file({}, false, stamp))
		require("./lib/kv").shared(host_api, "export_lease", nil)
	end)
end

-- Stores the Tern CLI's path (`cli`) when it changed: a window runs its restart
-- scripts with it.
local cli_published = ""
local function publish_cli()
	if not primary.owns() then return end
	local cli = tern_cli()
	local path = if cli ~= nil then cli else ""
	if path ~= cli_published then
		require("./lib/kv").set(host_api, "cli", { path = if cli ~= nil then cli else tern.json.null })
		cli_published = path
	end
end

-- File reads happen in the host. One batched pid check covers all due sessions,
-- at most once a minute per session; no process is started per pane per tick.
local function poll_feeds(now: number)
	if feed_reader == nil then
		feed_reader = Feed.new({
			read = tern.fs.read, list = tern.fs.list, decode = tern.json.decode, run = tern.process.run,
			dir = tern.getenv("SIMUL_FEED_DIR") or (HOME .. "/.omp/run/simul"),
			load_liveness = function()
				return tern.kv.get(Contracts.FEED_PIDS_KEY)
			end,
			save_liveness = function(value)
				if not primary.owns() then return end
				require("./lib/kv").set(host_api, Contracts.FEED_PIDS_KEY, value)
			end,
		})
	end
	-- After `/new` or `/resume` omp's feed names the new session some seconds
	-- before Tern does: the card must not show the old reply until then.
	local moved = false
	for pane, link in links do
		if link.via == "exact" and link.path ~= nil and link.feed_value ~= nil and feed_reader:read(link.path, now) == nil then
			local to = feed_reader:successor(link.path, pane, now)
			if to ~= nil then
				Proc.adopt(pane, link.path, to, now, nil)
				exact[pane] = to
				moved = true
			end
		end
	end
	if moved then relink() end
	local paths: { string } = {}
	for _, link in links do
		if link.via == "exact" and link.path ~= nil then
			table.insert(paths, link.path)
		end
	end
	feed_reader:poll(paths, now)
	Proc.remote.poll(Proc.remote_rows, now)
	for pane, link in links do
		local value, key = nil, nil
		local row = if link.via == "remote" then Proc.remote_rows[pane] else nil
		if link.via == "exact" and link.path ~= nil then
			value, key = feed_reader:read(link.path, now)
		elseif row ~= nil then
			value, key = Proc.remote.read(row, now)
		end
		-- Two panes on one session share the file: the feed of the other one is
		-- not this pane's. A `pane` that no such pane matches is a stale TERN_PANE
		-- (a terminal multiplexer), and the feed is this pane's.
		if value ~= nil and value.pane ~= nil and value.pane ~= pane then
			local other = links[value.pane]
			if other ~= nil and other.via == "exact" and other.path == link.path then value, key = nil, nil end
		end
		-- The open ask's form from its file beside the feed (FEED.md §4.10):
		-- the card's form does not wait on a transcript read. A pane with no
		-- fresh feed (a lost feed, another session) holds none.
		local ask_file = if value ~= nil and key ~= nil then value.ask_file else nil
		local ask_call = if ask_file ~= nil then ask_file.call else nil
		if Transcript.feed_ask_due(pane, ask_call, now) then
			Transcript.feed_ask(pane, ask_call, if ask_call == nil then nil
				elseif row ~= nil then Proc.remote.ask(row, ask_call)
				else feed_reader:ask(link.path :: string, ask_call), now,
				if ask_file ~= nil then ask_file.cell else nil)
		end
		if value ~= nil and key ~= nil then
			-- Another omp in the pane. A pane can sleep and wake between two
			-- looks at the panes, which then show no change.
			if row == nil and Proc.fed[pane] ~= value.pid then
				if Proc.fed[pane] ~= nil then Proc.due[pane] = tern.now() end
				Proc.fed[pane] = value.pid
			end
			if link.previous_path ~= nil then
				Proc.adopt(pane, link.previous_path, value.session_file, now, link.previous_look)
				link.previous_path, link.previous_look = nil, nil
			end
			local changed = link.feed_key ~= key
			local refresh = changed or link.feed_seq ~= value.seq or not link.feed_fresh
			link.feed_fresh = true
			link.feed_detail = Transcript.feed_needs_detail(value)
			if not link.feed_detail then
				Transcript.release(pane)
			end
			link.checked = now
			if refresh then
				local preserve = false
				if changed then
					link.changed = now
					-- A new revision of the same omp binding goes on reading from
					-- the kept offset with the fold and detail read so far: a read
					-- that started over saw only the last progress_first_bytes,
					-- and a long turn lost its start (Simul 0.185.3). A new
					-- binding (another omp, a rebind) starts over.
					local prev = link.feed_value
					-- The previous read may have passed the opener before the feed named it.
					local old_irc = if prev ~= nil and prev.turn.start_irc ~= nil then prev.turn.start_irc.id else nil
					local new_irc = if value.turn.start_irc ~= nil then value.turn.start_irc.id else nil
					local origin_changed = old_irc ~= new_irc
					local same = prev ~= nil and prev.pid == value.pid and prev.bound_at == value.bound_at and link.read ~= nil and not origin_changed
					if link.feed_detail then
						-- The open card keeps its stream until the read is done, and
						-- a new turn's card does not show the last one's (Transcript.hold).
						Transcript.hold(pane, value)
					end
					if same then
						-- Read again soon, from the kept offset; the file's stat key
						-- stays, so a read that is in its slices goes on.
						link.xseen = nil
					else
						link.detail_facts = nil
						if link.feed_detail or origin_changed then
							-- The read starts over; one in its slices stops
							-- (`read_gen`).
							link.size, link.mtime, link.xseen = nil, nil, nil
							link.read = nil
							link.read_gen = (link.read_gen or 0) + 1
						end
					end
					preserve = same
				end
				link.feed_value, link.feed_key, link.feed_seq = value, key, value.seq
				if row ~= nil then
					-- No stat of a remote file: each write of its feed asks for
					-- the transcript's new lines, when the feed needs them.
					link.size, link.mtime = tostring(value.seq), tostring(value.bound_at)
				end
				link.obs, link.written = Feed.obs(value), value.written_at
				if link.version ~= value.omp_version then
					link.version = value.omp_version
					Proc.dirty = true
				end
				local before = link.facts or carried_turns[pane]
				link.facts = Feed.facts(value, now, before)
				if row ~= nil then
					-- One difference for a whole turn: its start names it in the windows.
					-- Only a smaller one replaces it: a slow answer makes it too large.
					local skew = Proc.remote.skew(row)
					local same = before ~= nil and before.remote ~= nil and before.omp_session == link.facts.omp_session and before.turn_started == link.facts.turn_started
						and skew >= (before :: any).remote.skew
					link.facts.remote = if same then (before :: any).remote else { skew = skew }
				end
				require("./lib/failure").adopt(link.facts, link.detail_facts)
				Transcript.adopt_feed(pane, value, not changed or preserve)
				carried_cache[pane], carried_turns[pane] = nil, nil
				settle(pane, link.facts :: Contracts.TurnFacts)
				turns_dirty = true
			end
		elseif link.feed_fresh or (link.facts ~= nil and link.facts.feed ~= nil)
			or (carried_turns[pane] ~= nil and carried_turns[pane].feed ~= nil) then
			-- Keep facts and memos until a successful fallback replaces them.
			-- Removing only the feed marker prevents stale/dead data driving UI.
			link.feed_fresh, link.feed_detail = false, false
			link.feed_key, link.feed_seq, link.feed_value = nil, nil, nil
			link.size, link.mtime, link.xseen, link.read = nil, nil, nil, nil
			link.read_gen = (link.read_gen or 0) + 1
			-- The pane can run another session by now: its card must not show
			-- what the old one ran on.
			local session = if link.path ~= nil then Feed.session_id(link.path) else nil
			Transcript.hold(pane, nil)
			Transcript.clear_feed(pane)
			if link.facts ~= nil then
				link.facts = Feed.ended(link.facts, session, link.via == "remote")
				turns_dirty = true
			end
			local carried = carried_turns[pane]
			if carried ~= nil and carried.feed ~= nil then
				carried_turns[pane] = Feed.ended(carried, session, link.via == "remote")
				turns_dirty = true
			end
		end
	end
end

-- Project probes ---------------------------------------------------------------------

-- The project page and the window queue probes in kv `probe_requests`
-- (`{ [folder]: os.time }`). A message wakes the poller early. `probe_actions`
-- (`{ { cwd, op = "remove-worktree", path, at } }`) requests removal of a
-- leftover worktree. Both keys are read and cleared here. One probe
-- or removal runs at a time (tools/probe.sh, lib/probe.luau reads its output);
-- the answer goes to kv `probes_v1` and each folder's history to
-- `probe_history_v1`. In the fixture, canned probes stand in and no folder,
-- omp or worktree is touched.
local Probing = {
	REQUESTS = "probe_requests",
	ACTIONS = "probe_actions",
	PUBLISHED = "probes_v1",
	HISTORY = "probe_history_v1",
	TIMEOUT_MS = 30000,
	REMOVE_TIMEOUT_MS = 60000,
	QUEUE_MAX = 16,
	-- A folder's history is kept this long after its newest snapshot.
	HISTORY_KEEP_S = 180 * 86400,
	busy = false,
	loaded = false,
	generation = 0,
	probes = {} :: { string },
	-- When the last request taken for each folder was made. A rollback of kv,
	-- or a client's repair of its own lost write, can put a taken one back.
	taken = {} :: { [string]: number },
	removals = {} :: { { cwd: string, path: string, stamp: string? } },
	-- The folder of the probe or removal that runs now.
	running = nil :: string?,
	-- The last empty folder's start, for the probes after it (Probe.shared_baseline).
	baseline = nil :: Probe.Baseline?,
}

Probing.Move = require("./lib/folder_move")
Probing.FENCE = "folder_move_host_fence_v1"
Probing.JOB = Probing.Move.PROBE_JOBS
Probing.sealing = {}

function Probing.seal_removed_job(id: string, receipt: string)
	if Probing.sealing[id] then return end
	Probing.sealing[id] = true
	local ok = pcall(tern.process.run,
		{ "/bin/sh", "-c", [[umask 077; set -C; printf 'sealed\n' >"$1"]], "sh", receipt },
		{ timeout_ms = 3000 }, function() Probing.sealing[id] = nil end)
	if not ok then Probing.sealing[id] = nil end
end

-- Only the primary host writes pane execution records. A request can be
-- replayed after a reload. The disk file rejects old revisions and closed ids.
function Probing.pane_store(token: string?)
	if fixture.enabled or tern.runtime.os == "windows" then Probing.pane_store_loaded = true; return end
	if Probing.pane_store_busy then return end
	local move = Probing.Move
	local req = tern.kv.get(move.PANES_REQUEST)
	local reply_key = move.PANES_REPLY
	if not Probing.pane_store_loaded then
		-- Read the disk before the host starts another destructive job.
		-- Do not accept a cached reply from the previous host.
		if not req or req.op ~= "discover" then req = { op = "discover" } end
	else
		local stop = tern.kv.get(move.STOP_REQUEST)
		local acknowledged = tern.kv.get(move.STOP_REPLY)
		if stop and (not acknowledged or acknowledged.token ~= stop.token) then
			req, reply_key = stop, move.STOP_REPLY
		else
			local previous = tern.kv.get(move.PANES_REPLY)
			if not req or (previous and previous.token == req.token) then return end
		end
	end
	-- A late wake must not start a different request or bypass discovery.
	if token and req.token ~= token then return end
	local args = { req.op }
	local input: string? = nil
	if req.op ~= "discover" then
		table.insert(args, req.id)
		if req.op == "checkpoint" or req.op == "retire" then table.insert(args, tostring(req.revision)) end
		if req.record then input = tern.json.encode(req.record) end
	end
	local argv = move.bun_args(tern.plugin.dir .. "/tools/folder-move-panes.ts", args)
	local generation = Probing.generation
	local function complete(result: any)
		if Probing.generation ~= generation then return end
		Probing.pane_store_busy = false
		if not primary.owns() then return end
		local reply = { token = req.token, ok = false }
		if result.status == 0 then
			local ok, data = pcall(tern.json.decode, result.stdout)
			if ok and type(data) == "table" then
				reply.ok, reply.stale = data.stale ~= true, data.stale == true
				if type(data.record) == "table" then reply.record = data.record end
				reply.revision = data.revision
				if reply.ok then
					Probing.pane_store_loaded = true
					if req.op == "discover" or (req.op == "retry-resume" and reply.record and reply.record.id == req.id) then
						move.host_fence(reply.record, nil, host_api, "Simul")
					elseif req.op == "checkpoint" then
						move.host_fence(req.record, nil, host_api, "Simul")
					elseif req.op == "retire" then
						move.host_fence(nil, req.id, host_api, "Simul")
					end
				end
			else reply.why = "Simul cannot read its saved move record" end
		else
			reply.why = if result.timed_out then "The move record took too long to read or write"
				else string.sub(result.stderr or "", 1, 200):match("^%s*(.-)%s*$")
		end
		if req.token then
			require("./lib/kv").set(host_api, reply_key, reply)
		elseif not reply.ok then
			warn_once("move-pane-store", "cannot read the move pane record", reply.why or "")
		end
	end
	Probing.pane_store_busy = true
	local ok, why = pcall(tern.process.run, argv, { timeout_ms = 5000, stdin = input }, complete)
	if not ok then complete({ status = -1, stderr = tostring(why) }) end
	return true
end

function Probing.fence()
	local active = Probing.Move.active_fence()
	if active == nil then return end
	local fence = { id = active.id, ready = not Probing.Move.fenced(Probing.active_probe) }
	local jobs = tern.kv.get(Probing.JOB) or {}
	local changed = false
	local remove = {}
	for id, job in jobs do
		if not (Probing.Move.fenced(job.cwd) or Probing.Move.destructive(job.path)) then continue end
		local receipt = nil
		if job.receipt then
			local ok, text = pcall(tern.fs.read, job.receipt, 128)
			if ok then receipt = text end
		end
		if id ~= Probing.active_job and Probing.Move.removal_exited(job.stage, receipt) then
			if receipt == "exited\n" then table.insert(remove, job.receipt) end
			jobs[id] = nil
			changed = true
		else
			fence.ready = false
			if id ~= Probing.active_job and job.stage == "launch" and receipt == nil and job.receipt
				and os.time() - (job.at or 0) >= 5 then
				Probing.seal_removed_job(id, job.receipt)
			end
		end
	end
	local before = tern.kv.get(Probing.FENCE)
	local kv = require("./lib/kv")
	if changed then kv.set(host_api, Probing.JOB, if next(jobs) then jobs else nil) end
	for _, path in remove do pcall(tern.fs.remove, path) end
	if not kv.equal(before, fence) then kv.set(host_api, Probing.FENCE, fence) end
end

function Probing.set_job(action: any?)
	if action == nil and Probing.active_job == nil then return end
	local kv = require("./lib/kv")
	local jobs = tern.kv.get(Probing.JOB) or {}
	if action then
		local id = tern.sha256(tostring(tern.now()) .. tostring({})):sub(1, 24)
		action.stage = "launch"
		action.at = os.time()
		action.receipt = tern.plugin.data .. "/folder-job-" .. id
		jobs[id] = action
		kv.set(host_api, Probing.JOB, jobs)
		Probing.active_job = id
		return action.receipt
	end
	local job = jobs[Probing.active_job]
	jobs[Probing.active_job], Probing.active_job = nil, nil
	kv.set(host_api, Probing.JOB, if next(jobs) then jobs else nil)
	if job and job.receipt then pcall(tern.fs.remove, job.receipt) end
end

-- Drop work already consumed from kv on a change of ownership. In particular,
-- never replay a removal whose process may already have completed. Fresh kv
-- requests remain available to the next poll; old callbacks cannot continue.
function Probing.reset()
	Probing.generation += 1
	Probing.busy, Probing.loaded = false, false
	Probing.pane_store_busy, Probing.pane_store_loaded = false, false
	Probing.active_job, Probing.active_probe, Probing.running = nil, nil, nil
	table.clear(Probing.probes)
	table.clear(Probing.taken)
	table.clear(Probing.removals)
	Probing.baseline = nil
end

function Probing.read(key: string): any
	local ok, value = pcall(tern.kv.get, key)
	return if ok then value else nil
end

-- The folders of `probes_v1` or `probe_history_v1` (lib/packed.luau), {} when
-- none is stored. A fresh tree on each call, the nested lists too. Nil when the
-- key cannot be read: a write then would drop every other folder, so none is
-- made. A value that does not decode holds none, so the next write replaces it.
function Probing.stored(key: string): { [string]: any }?
	local ok, current, bad = pcall(require("./lib/packed").read, host_api, key)
	if not ok then
		warn_once("probe-read-" .. key, "cannot read", key, tostring(current))
		return nil
	end
	if bad ~= nil then warn_once("probe-value-" .. key, "starting over: cannot decode", key, bad) end
	if type(current) == "table" and current.schema == 1 and type(current.projects) == "table" then
		return current.projects
	end
	return {}
end

function Probing.write(key: string, projects: { [string]: any })
	local value = require("./lib/packed").pack(host_api, { schema = 1, projects = projects })
	require("./lib/kv").shared(host_api, key, value)
end

-- An older release stored both keys as tables. Rewrite each once, so that no
-- window keeps paying for the tree until the next probe writes it.
function Probing.pack_old()
	for _, key in { Probing.PUBLISHED, Probing.HISTORY } do
		local ok, why = pcall(function()
			local Packed = require("./lib/packed")
			local raw = Packed.raw(host_api, key)
			if type(raw) == "table" then require("./lib/kv").shared(host_api, key, Packed.pack(host_api, raw)) end
		end)
		if not ok then warn_once("probe-pack-" .. key, "cannot rewrite", key, tostring(why)) end
	end
end

-- Writes `projects` as kv `probes_v1`: a probe older than Probe.KEEP_S goes,
-- and each list is a JSON array, so an empty one stays one.
function Probing.publish(projects: { [string]: any })
	if not primary.owns() then return end
	local now = os.time()
	for cwd, value in projects do
		if type(value) ~= "table" or type(value.at) ~= "number" or now - value.at > Probe.KEEP_S then
			projects[cwd] = nil
		else
			for _, name in { "parts", "largest", "changes", "orphans" } do
				if type(value[name]) == "table" then
					value[name] = tern.json.array(value[name])
				end
			end
			if type(value.files) == "table" then
				for _, name in { "loaded", "shadowed" } do
					if type(value.files[name]) == "table" then
						value.files[name] = tern.json.array(value.files[name])
					end
				end
			end
		end
	end
	Probing.write(Probing.PUBLISHED, projects)
end

-- `busy` on or off for a folder's probe (a placeholder when it has none yet).
function Probing.mark(cwd: string, busy: boolean)
	local projects = Probing.stored(Probing.PUBLISHED)
	if projects == nil then
		-- The next poll clears the mark that stays.
		if not busy then Probing.loaded = false end
		return
	end
	local value = projects[cwd]
	if type(value) ~= "table" then
		value = { at = os.time(), ok = true }
	end
	value.busy = if busy then true else nil
	projects[cwd] = value
	Probing.publish(projects)
end

-- A reload, a primary takeover or a failed read can leave a project busy without
-- a live request. False when the probes cannot be read.
function Probing.clear_busy(): boolean
	local projects = Probing.stored(Probing.PUBLISHED)
	if projects == nil then return false end
	local any = false
	for cwd, value in projects do
		if cwd ~= Probing.running and type(value) == "table" and value.busy ~= nil then
			value.busy = nil
			any = true
		end
	end
	if any then
		Probing.publish(projects)
	end
	return true
end

-- The folder's snapshots, oldest first (entries that are not one are dropped);
-- nil when the history cannot be read.
function Probing.history(cwd: string): { Probe.Snapshot }?
	local projects = Probing.stored(Probing.HISTORY)
	if projects == nil then return nil end
	local out: { Probe.Snapshot } = {}
	if type(projects[cwd]) == "table" then
		for _, snap in projects[cwd] do
			if type(snap) == "table" and type(snap.at) == "number" and type(snap.total) == "number" and type(snap.items) == "table" then
				table.insert(out, snap)
			end
		end
	end
	return out
end

function Probing.save_history(cwd: string, list: { Probe.Snapshot })
	if not primary.owns() then return end
	local projects = Probing.stored(Probing.HISTORY)
	if projects == nil then return end
	projects[cwd] = list
	local now = os.time()
	for key, snaps in projects do
		local newest = if type(snaps) == "table" then snaps[#snaps] else nil
		if type(newest) ~= "table" or type(newest.at) ~= "number" or now - newest.at > Probing.HISTORY_KEEP_S then
			projects[key] = nil
		end
	end
	Probing.write(Probing.HISTORY, projects)
end

-- Publishes what a probe found. `parsed` nil: the probe failed (`why`), and the
-- published probe keeps its last numbers. `leftovers` nil: the worktree look
-- failed, and the last orphans stand.
function Probing.store(cwd: string, version: string?, parsed: Probe.Parsed?, why: string?, leftovers: { Probe.Leftover }?, ovnfs_why: string?)
	if Probing.Move.fenced(cwd) then return end
	local now = os.time()
	local projects = Probing.stored(Probing.PUBLISHED)
	if projects == nil then
		Probing.loaded = false
		return
	end
	local shadowed: { Probe.Shadowed }? = nil
	local config_here: boolean? = nil
	local changes: { Probe.Change }? = nil
	if parsed ~= nil then
		shadowed = Probe.shadowed(cwd, parsed.loaded, tern.fs.exists)
		config_here = Probe.config_here(cwd, tern.fs.exists)
		local history = Probing.history(cwd)
		if history == nil then
			-- The changes the page shows stay.
			changes = if type(projects[cwd]) == "table" then projects[cwd].changes else nil
		else
			local recorded, changed = Probe.record(history, Probe.snapshot(parsed, now, version))
			if changed then
				Probing.save_history(cwd, recorded)
			end
			changes = Probe.changes(recorded, cwd)
		end
	end
	projects[cwd] = Probe.make(now, version, {
		parsed = parsed,
		error = why,
		shadowed = shadowed,
		changes = changes,
		config_here = config_here,
		orphans = if leftovers ~= nil then Probe.public_orphans(leftovers) else nil,
		ovnfs_error = ovnfs_why,
	}, projects[cwd])
	Probing.publish(projects)
end

-- After a removal: the new orphans and the result, for the folder's probe.
function Probing.settle(cwd: string, leftovers: { Probe.Leftover }?, note: string?, ovnfs_why: string?)
	if Probing.Move.fenced(cwd) then return end
	local projects = Probing.stored(Probing.PUBLISHED)
	if projects == nil then
		Probing.loaded = false
		return
	end
	local value = projects[cwd]
	if type(value) ~= "table" then
		value = { at = os.time(), ok = true }
	end
	if leftovers ~= nil then
		value.orphans = Probe.public_orphans(leftovers)
		value.ovnfs_error = ovnfs_why
	end
	value.busy, value.note = nil, note
	projects[cwd] = value
	Probing.publish(projects)
end

-- Runs `tools/probe.sh MODE ARGS` in `cwd`. `done` gets the result, or nil and
-- why it did not start; an error in `done` stops the run (`fail`).
function Probing.run(mode: string, args: { string }, cwd: string, timeout_ms: number, fail: (string) -> (), done: (result: ProcessResult?, why: string?) -> ())
	if not primary.owns() then Probing.reset(); return end
	if mode ~= "remove" and Probing.Move.fenced(cwd) then return done(nil, "This folder is moving") end
	local generation = Probing.generation
	local argv: { string } = { "/bin/bash", tern.plugin.dir .. "/tools/probe.sh", mode }
	for _, arg in args do
		table.insert(argv, arg)
	end
	local registered, receipt = pcall(Probing.set_job, { cwd = cwd, mode = mode, path = if mode == "remove" then args[4] else nil })
	if not registered then return fail(tostring(receipt)) end
	local wrapped: { string } = { "/bin/bash", "-c", Probing.Move.PROBE_CARRIER, "sh", receipt }
	table.move(argv, 1, #argv, #wrapped + 1, wrapped)
	local started, err = pcall(function()
		-- A removal is left to finish: a stop part way leaves half a tree.
		local run = if mode == "remove" then tern.process.run else function(a, o, finish)
			require("./lib/deadline").run(tern, a, o, finish)
		end
		run(wrapped, { cwd = cwd, timeout_ms = timeout_ms }, function(result: ProcessResult, _cx: any)
			if generation ~= Probing.generation then return end
			if not primary.owns() then Probing.reset(); return end
			local ok, failure = pcall(function()
				if result.timed_out or result.status < 0 or result.status >= 128 then
					-- A killed wrapper is not proof that its children exited.
					Probing.active_job = nil
				else Probing.set_job(nil) end
				done(result, nil)
			end)
			if not ok then
				fail(tostring(failure))
			end
		end)
	end)
	if not started then
		local ok, failure = pcall(function()
			Probing.set_job(nil)
			done(nil, "cannot run /bin/bash: " .. tostring(err))
		end)
		if not ok then
			fail(tostring(failure))
		end
	end
end

-- Why a result is no answer: its words, or nil when it is one.
function Probing.refusal(result: ProcessResult?, why: string?, what: string): string?
	if result == nil then
		return why or (what .. " did not run")
	elseif result.timed_out then
		return what .. " took too long"
	elseif result.status ~= 0 then
		local first = string.match(result.stderr, "[^\n]+")
		return what .. " failed" .. (if first ~= nil then ": " .. first else " (status " .. tostring(result.status) .. ")")
	end
	return nil
end

-- The omp sessions that Tern's panes run in every window (open, closed or
-- background), and their session folders (where their subagents' session
-- files are). Nil until a complete look of all windows answered recently
-- (Proc.live): before that a live agent could be missing. `key` names the set.
Probing.LIVE_MAX_AGE_MS = 6 * INSPECT_MS
function Probing.live_sessions(): { ids: { [string]: boolean }, dirs: { string }, key: string }?
	local live = Proc.live
	if not inspected or live == nil or tern.now() - live.at > Probing.LIVE_MAX_AGE_MS then
		return nil
	end
	local ids: { [string]: boolean } = {}
	local dirs: { string } = {}
	local function add(path: string?)
		local id = if path ~= nil then Feed.session_id(path) else nil
		if path ~= nil and id ~= nil and not ids[id] then
			ids[id] = true
			table.insert(dirs, (string.gsub(path, "%.jsonl$", "")))
		end
	end
	for _, path in live.open do
		add(path)
	end
	for _, path in live.closed do
		add(path)
	end
	for _, path in exact do
		add(path)
	end
	for _, link in links do
		if link.via ~= "remote" then add(link.path) end
	end
	local sorted = table.clone(dirs)
	table.sort(sorted)
	return { ids = ids, dirs = dirs, key = table.concat(sorted, "\n") }
end

-- The ovnfs part of a worktree look: the checkouts ovnfs listed, and those
-- of this project that no pane's session or subagent runs and whose folder
-- lacks some of their work. `done` gets the part, why ovnfs could not be
-- read (nil when it could, or when it is not installed), and the key of the
-- live sessions it judged them by (Probing.live_sessions).
function Probing.checkouts(cwd: string, repo: Probe.Identity, porcelain: { { path: string, prunable: string? } }, answer: Probe.OvnfsAnswer, fail: (string) -> (), done: (ovnfs: Probe.Ovnfs, why: string?, live_key: string?) -> ())
	local listed: { Probe.OvnfsCheckout } = {}
	if answer.text ~= nil then
		local decoded = Probe.ovnfs_checkouts(answer.text, tern.json)
		if decoded == nil then
			return done({ listed = {}, rows = {} }, "ovnfs returned an invalid list")
		end
		listed = decoded
	end
	local live = Probing.live_sessions()
	local candidates = if live ~= nil then Probe.ovnfs_candidates(cwd, repo, porcelain, listed, live.ids) else {}
	if #candidates == 0 then
		return done({ listed = listed, rows = {} }, answer.why)
	end
	local args: { string } = table.clone((live :: any).dirs)
	table.insert(args, "--")
	for _, entry in candidates do
		table.insert(args, entry.name)
	end
	Probing.run("checkouts", args, cwd, Probing.TIMEOUT_MS, fail, function(result, why)
		local refusal = Probing.refusal(result, why, "the checkout look")
		if refusal ~= nil or result == nil then
			return done({ listed = listed, rows = {} }, refusal)
		end
		local agents, files, unread = Probe.read_checkouts(result.stdout)
		if unread ~= nil then
			-- A subagent may run any of them: none is a leftover yet.
			return done({ listed = listed, rows = {} }, "could not read the agents' session folders: " .. unread)
		end
		done({ listed = listed, rows = Probe.ovnfs_leftovers(candidates, agents, files) }, answer.why, (live :: any).key)
	end)
end

-- Git's prunable entries, omp's leftovers and ovnfs's checkouts. omp's own
-- ovnfs mounts are no Git removal; a checkout ovnfs lists is judged by
-- ovnfs's list (Probing.checkouts), not by omp's. `ovnfs_why`: why ovnfs
-- could not be read.
-- `first`: the leftover a removal is for, whose ignored files are read first.
function Probing.scan(cwd: string, bin: string, first: string?, fail: (string) -> (), done: (leftovers: { Probe.Leftover }?, why: string?, ovnfs_why: string?) -> ())
	Probing.run("worktrees", { bin }, cwd, Probing.TIMEOUT_MS, fail, function(result, why)
		local refusal = Probing.refusal(result, why, "the worktree look")
		if refusal ~= nil or result == nil then
			return done(nil, refusal)
		end
		local repo, porcelain_text, omp_text, answer = Probe.read_worktrees(result.stdout)
		local from_omp = Probe.omp_worktrees(omp_text, tern.json)
		if from_omp == nil then
			return done(nil, "omp returned an invalid worktree list")
		end
		local porcelain = Probe.porcelain(porcelain_text)
		Probing.checkouts(cwd, repo, porcelain, answer, fail, function(ovnfs, ovnfs_why, live_key)
			Probing.owners(cwd, repo, from_omp, porcelain, ovnfs, first, fail, function(leftovers, owners_why)
				-- The looks took a while: a pane may have resumed a session, or
				-- a session whose subagents they did not read may have started.
				-- Then the ovnfs rows wait for the next look: this callback is
				-- the last step before a removal or a publish, so nothing acts
				-- on them.
				local now_live = Probing.live_sessions()
				if leftovers ~= nil and live_key ~= nil and (now_live == nil or now_live.key ~= live_key) then
					local kept: { Probe.Leftover } = {}
					for _, entry in leftovers do
						if entry.how ~= "ovnfs" then
							table.insert(kept, entry)
						end
					end
					leftovers = kept
				end
				done(leftovers, owners_why, ovnfs_why)
			end)
		end)
	end)
end

-- The files that Git ignores in each Git leftover (tools/probe.sh ignored): a
-- look that fails is on the leftover, and stops nothing.
function Probing.ignored(cwd: string, leftovers: { Probe.Leftover }, first: string?, fail: (string) -> (), done: (leftovers: { Probe.Leftover }?, why: string?) -> ())
	local args = Probe.ignored_args(leftovers, first)
	if #args == 0 then
		return done(leftovers, nil)
	end
	Probing.run("ignored", args, cwd, Probing.TIMEOUT_MS, fail, function(result, why)
		Probe.read_ignored(leftovers, if result ~= nil then result.stdout else "", Probing.refusal(result, why, "Git"))
		done(leftovers, nil)
	end)
end

-- The identity look of the folders that may be Git leftovers, then the list.
function Probing.owners(cwd: string, repo: Probe.Identity, from_omp: { any }, porcelain: { { path: string, prunable: string? } }, ovnfs: Probe.Ovnfs, first: string?, fail: (string) -> (), done: (leftovers: { Probe.Leftover }?, why: string?) -> ())
	local paths: { string } = {}
	if repo.common ~= nil or repo.origin ~= nil then
		local seen: { [string]: boolean } = {}
		for _, entry in ovnfs.listed do
			seen[Probe.canon(entry.path)] = true
		end
		for _, entry in from_omp do
			if entry.kind == "ovnfs" or entry.reason == nil then
				seen[Probe.canon(entry.path)] = true
			end
		end
		for _, entry in from_omp do
			local path = Probe.canon(entry.path)
			if not seen[path] then
				seen[path] = true
				table.insert(paths, entry.path)
			end
		end
		-- A stale Git record can point to a folder a backend now owns.
		for _, entry in porcelain do
			if entry.prunable ~= nil and not seen[Probe.canon(entry.path)] and tern.fs.exists(entry.path) then
				table.insert(paths, entry.path)
			end
		end
	end
	if #paths == 0 then
		return Probing.ignored(cwd, Probe.orphans(cwd, repo, from_omp, porcelain, {}, ovnfs), first, fail, done)
	end
	Probing.run("owners", paths, cwd, Probing.TIMEOUT_MS, fail, function(owners, owners_why)
		local owners_refusal = Probing.refusal(owners, owners_why, "the owner look")
		if owners_refusal ~= nil or owners == nil then
			return done(nil, owners_refusal)
		end
		Probing.ignored(cwd, Probe.orphans(cwd, repo, from_omp, porcelain, Probe.read_owners(owners.stdout), ovnfs), first, fail, done)
	end)
end

-- The fixture's probe: canned numbers, a moment later so the page shows busy.
function Probing.fixture_probe(cwd: string, done: () -> ())
	local generation = Probing.generation
	Probing.mark(cwd, true)
	tern.timer(500, function(_cx: any)
		if generation ~= Probing.generation then return end
		if not primary.owns() then Probing.reset(); return end
		local ok, failure = pcall(function()
			local projects = Probing.stored(Probing.PUBLISHED)
			if projects == nil then return end
			local value = fixture.probe(cwd, os.time())
			value.at = os.time() -- a new probe, whatever age the seed had
			projects[cwd] = value
			Probing.publish(projects)
		end)
		if not ok then
			warn_once("probe-fixture", "cannot publish the fixture probe", tostring(failure))
		end
		done()
	end)
end

-- The probe of one folder: omp's `get_state`, then the worktree look.
function Probing.probe(cwd: string, done: () -> ())
	if fixture.enabled then
		return Probing.fixture_probe(cwd, done)
	end
	local function fail(why: string)
		warn_once("probe-run", "probe failed", cwd, why)
		local ok, failure = pcall(Probing.store, cwd, nil, nil, why, nil)
		if not ok then
			warn_once("probe-store", "cannot store a failed probe", tostring(failure))
		end
		done()
	end
	local bin = omp_binary()
	if bin == nil then
		Probing.store(cwd, nil, nil, "omp was not found", nil)
		return done()
	elseif not tern.fs.exists(cwd) then
		Probing.store(cwd, nil, nil, "the folder does not exist", nil)
		return done()
	end
	Probing.mark(cwd, true)
	local shared = Probe.shared_baseline(Probing.baseline, bin, tern.now())
	Probing.run("state", if shared ~= nil then { bin, "--no-baseline" } else { bin }, cwd, Probing.TIMEOUT_MS, fail, function(result, why)
		if Probing.Move.fenced(cwd) then Probing.mark(cwd, false); return done() end
		local version: string? = nil
		local parsed: Probe.Parsed? = nil
		local refusal = Probing.refusal(result, why, "omp")
		if refusal == nil and result ~= nil then
			version = Probe.version(string.match(result.stdout, "@@ version ([^\n]*)") or "")
			parsed, refusal = Probe.parse(result.stdout, tern.json, cwd)
		end
		local kept, again = Probe.settle_baseline(parsed, version, shared, bin, tern.now())
		Probing.baseline = kept
		if again then
			-- omp changed since the shared start: this folder again, first.
			if table.find(Probing.probes, cwd) == nil then
				table.insert(Probing.probes, 1, cwd)
			end
			return done()
		end
		Probing.scan(cwd, bin, nil, fail, function(leftovers, scan_why, ovnfs_why)
			if scan_why ~= nil then
				warn_once("probe-scan", "worktree look failed", cwd, scan_why)
			end
			Probing.store(cwd, version, parsed, refusal, leftovers, ovnfs_why)
			done()
		end)
	end)
end

-- One removal (never --force: git refuses a dirty worktree, and the script
-- keeps a task folder with changes, or with a commit or a stash that no
-- remote holds), then a new look at the leftovers.
function Probing.remove(action: { cwd: string, path: string, stamp: string? }, done: () -> ())
	local cwd, path = action.cwd, action.path
	local name = string.match(path, "([^/]+)/*$") or path
	if fixture.enabled then
		-- Nothing real: the fixture's probe loses that orphan.
		local projects = Probing.stored(Probing.PUBLISHED) or {}
		local value = projects[cwd]
		if type(value) == "table" and type(value.orphans) == "table" then
			local note: string? = name .. " is not a leftover of this repo any more"
			local kept: { any } = {}
			for _, orphan in value.orphans do
				local backend = Probe.managed_by(orphan)
				if orphan.path ~= path or backend ~= nil then
					table.insert(kept, orphan)
				end
				if orphan.path == path then
					note = if backend ~= nil then backend .. " manages this worktree; Simul cannot remove it" else nil
				end
			end
			value.orphans, value.note = kept, note
			projects[cwd] = value
			Probing.publish(projects)
		end
		return done()
	end
	local function fail(why: string)
		warn_once("probe-remove", "worktree removal failed", cwd, why)
		local ok, failure = pcall(Probing.settle, cwd, nil, "removing " .. name .. " failed: " .. why)
		if not ok then
			warn_once("probe-settle", "cannot store a removal result", tostring(failure))
		end
		done()
	end
	local bin = omp_binary()
	if bin == nil then
		Probing.settle(cwd, nil, "omp was not found")
		return done()
	end
	Probing.mark(cwd, true)
	Probing.scan(cwd, bin, path, fail, function(leftovers, why, ovnfs_why)
		if leftovers == nil then
			Probing.settle(cwd, nil, "could not list the worktrees: " .. (why or "no answer"))
			return done()
		end
		-- Probing.scan kept no ovnfs row whose sessions changed during the
		-- look, and this runs in its last callback.
		local how, refusal, extra = Probe.removal(leftovers, path, action.stamp)
		if how == nil then
			Probing.settle(cwd, leftovers, refusal :: string, ovnfs_why)
			return done()
		end
		if Probing.Move.fenced(cwd) or Probing.Move.destructive(path) then Probing.mark(cwd, false); return done() end
		local args: { string } = { how, bin, cwd, path }
		for _, arg in extra or {} do
			table.insert(args, arg)
		end
		Probing.run("remove", args, cwd, Probing.REMOVE_TIMEOUT_MS, fail, function(result, run_why)
			local note: string?
			if result ~= nil and not result.timed_out then
				note = Probe.read_removal(result.stdout, result.stderr, name)
			else
				note = run_why or ("removing " .. name .. " took too long")
			end
			Probing.scan(cwd, bin, nil, fail, function(after, scan_why, after_ovnfs_why)
				if after == nil and note == nil then
					note = "Could not refresh the worktree list: " .. (scan_why or "no answer")
				end
				Probing.settle(cwd, after or leftovers, note, if after ~= nil then after_ovnfs_why else ovnfs_why)
				done()
			end)
		end)
	end)
end

-- The ordinary poll drains both queues. A wake takes just the probe that can
-- start now, leaving the others durable until the next poll.
function Probing.take(wake: boolean?)
	if not primary.owns() then return end
	local kv = require("./lib/kv")
	local requests = Probing.read(Probing.REQUESTS)
	if type(requests) == "table" then
		local retained = {}
		for cwd, at in requests do
			if type(cwd) ~= "string" or string.sub(cwd, 1, 1) ~= "/" then continue end
			-- A time after now is from before the clock was set back.
			local last = Probing.taken[cwd]
			if last and type(at) == "number" and at <= last and last <= os.time() then continue end
			if wake and #Probing.probes > 0 then
				retained[cwd] = at
			elseif Probing.Move.fenced(cwd) then
				local active = Probing.Move.state().active
				if active and (cwd == active.to or string.sub(cwd, 1, #active.to + 1) == active.to .. "/") then retained[cwd] = at end
			else
				local queued = table.find(Probing.probes, cwd) ~= nil
				if not queued and #Probing.probes < Probing.QUEUE_MAX then
					table.insert(Probing.probes, cwd)
					queued = true
				end
				if queued and type(at) == "number" then Probing.taken[cwd] = at end
			end
		end
		if not kv.equal(requests, retained) or next(retained) == nil then
			kv.shared(host_api, Probing.REQUESTS, if next(retained) then retained else nil)
		end
	end
	if wake then return end
	local actions = Probing.read(Probing.ACTIONS)
	if type(actions) == "table" then
		for _, action in actions do
			if type(action) == "table" and action.op == "remove-worktree" and type(action.cwd) == "string" and type(action.path) == "string" and string.sub(action.cwd, 1, 1) == "/" and #Probing.removals < Probing.QUEUE_MAX then
				if Probing.Move.fenced(action.cwd) or Probing.Move.destructive(action.path) then continue end
				local again = false
				for _, queued in Probing.removals do
					again = again or (queued.cwd == action.cwd and queued.path == action.path)
				end
				if not again then
					table.insert(Probing.removals, { cwd = action.cwd, path = action.path, stamp = if type(action.stamp) == "string" then action.stamp else nil })
				end
			end
		end
		kv.shared(host_api, Probing.ACTIONS, nil)
	end
end

function Probing.pump()
	if not primary.owns() then return end
	if Probing.busy then
		return
	end
	local generation = Probing.generation
	local function idle()
		if generation ~= Probing.generation then return end
		if not primary.owns() then Probing.reset(); return end
		Probing.set_job(nil)
		Probing.active_probe, Probing.running = nil, nil
		Probing.busy = false
		Probing.pump()
	end
	while Probing.pane_store_loaded and #Probing.removals > 0 do
		local action = table.remove(Probing.removals, 1)
		if Probing.Move.fenced(action.cwd) or Probing.Move.destructive(action.path) then continue end
		Probing.busy, Probing.running = true, action.cwd
		Probing.remove(action, idle)
		return
	end
	while Probing.pane_store_loaded and #Probing.probes > 0 do
		local cwd = table.remove(Probing.probes, 1)
		if Probing.Move.fenced(cwd) then continue end
		Probing.active_probe, Probing.running = cwd, cwd
		Probing.busy = true
		Probing.probe(cwd, idle)
		return
	end
end

-- One look each tick.
function Probing.poll()
	if not primary.owns() then return end
	if not Probing.loaded then
		local cleared = Probing.clear_busy()
		if fixture.enabled then
			-- Every fixture project's probe as if earlier sessions ran them
			-- (Health and Context show each case at once).
			local projects = Probing.stored(Probing.PUBLISHED)
			if projects ~= nil then
				for cwd, value in fixture.probe_seeds(os.time()) do
					if projects[cwd] == nil then projects[cwd] = value end
				end
				Probing.publish(projects)
			end
		end
		Probing.loaded = cleared
	end
	Probing.take()
	Probing.pump()
	Probing.fence()
end

require("./lib/move_messages").install(tern, primary, Probing, require("./lib/v_page"))
-- The same Simul answers another machine's window for the omps here.
require("./lib/remote_service").install(tern, function() return simul.settings(tern.kv.get("settings")).remote_messages end)

-- Fence repairs as well as publishers, including Store's pointer and legacy
-- keys. The separate host_api leaves the roster's own shared writes alone.
primary.protect({
	"cache", "parked", "cli", require("./lib/daemon_panes").KEY, BACKGROUND_KEY, Contracts.FEED_PIDS_KEY, Contracts.RECENT_CLOSED_KEY,
	Contracts.LINKS_KEY, Contracts.CLASSIFIER_KEY, Contracts.CLASSIFY_STATS_KEY, "export_lease", Probing.REQUESTS, Probing.ACTIONS,
	Probing.PUBLISHED, Probing.HISTORY, Contracts.TURNS_KEY, VERSIONS_KEY, Past.KEY, ColdCatalog.KEY,
	Probing.JOB, Probing.FENCE, Probing.Move.PANES_REPLY, Probing.Move.STOP_REPLY, Probing.Move.PARKED,
	Contracts.store_key(Contracts.TURNS_KEY), Contracts.store_key(VERSIONS_KEY), Contracts.store_key(Past.KEY),
})
local was_primary = false
local function elect_primary()
	local owns = primary.tick()
	if was_primary and not owns then
		for pane in classifying do Classify.cancel(pane) end
		table.clear(Classify.mid.pending)
		table.clear(Classify.mid.judged)
		table.clear(Proc.mid_seed)
	end
	if owns and not was_primary then
		Probing.reset()
		Probing.pack_old()
		-- A promotion must not trust signatures or reasons from before the
		-- other VM's tenure. Keep local transcript/detail models intact.
		Proc.restored = { turns = false, cache = false, past = fixture.enabled }
		Proc.restore_at = -math.huge
		Proc.carry_until = tern.now() + require("./lib/remote_feed").WINDOW_S * 1000
		published, turns_published, parked_published, versions_published, background_published, cli_published = "", "", "", "", "", ""
		require("./lib/daemon_panes").reset()
		turns_dirty, Proc.dirty = true, true
		stored, settled, attempted, pending, missed_turns = {}, {}, {}, {}, {}
		past_at, versions_at, background_at = -math.huge, -math.huge, -math.huge
		-- The closed sessions start again from what the other tenure stored.
		require("./lib/recent_closed").unload()
		local ok_keep, why_keep = pcall(require("./lib/keep_awake").claim, host_api)
		if not ok_keep then warn_once("keep-awake-claim", "cannot take over the panes kept awake", tostring(why_keep)) end
		require("./lib/cut_off").reset()
	end
	was_primary = owns
end

local function step()
	elect_primary()
	if Proc.identify_at ~= nil and not primary.identified() and tern.now() - Proc.identify_at >= 60000 then pcall(Proc.identify) end
	-- Persist pane progress even if a later transcript or crew update fails.
	if was_primary then
		local ok, why = pcall(Probing.pane_store)
		if not ok then warn_once("move-pane-store", "cannot read the move pane record", tostring(why)) end
	end
	restore_values()
	local now = os.time()
	local seen: { [number]: boolean } = {}
	local titles: { [number]: string } = {}
	local fresh = false
	for _, info in tern.pane.list() do
		local pane = info.pane
		seen[pane] = true
		titles[pane] = info.title
		if not listed[pane] then
			fresh = true
		end
	end
	listed = seen
	if was_primary and primary.in_daemon() then
		local ok, why = pcall(require("./lib/daemon_panes").publish, host_api, seen)
		if not ok then warn_once("daemon-panes", "cannot store the daemon's panes", tostring(why)) end
	end
	-- A new omp pane the windows reported counts as fresh, too.
	local bg = tern.kv.get(BACKGROUND_KEY)
	local panes = omp_panes(bg)
	local key = tern.json.encode(panes)
	if key ~= reported then
		reported = key
		fresh = true
		local ok, failure = pcall(relink)
		if not ok then
			warn_once("relink", "cannot link transcripts", tostring(failure))
		end
	end
	-- The remote panes the windows show, each with the session its host runs.
	Proc.remote_rows = if fixture.enabled then {} else Proc.remote.panes()
	Transcript.set_remote(Proc.remote_rows)
	for pane, row in Proc.remote_rows do
		if seen[pane] then
			Proc.remote_rows[pane] = nil
			continue
		end
		local link = links[pane]
		if link == nil or link.path ~= row.path or link.host ~= row.host then
			if link ~= nil then drop_pane(pane) end
			links[pane] = { via = "remote", path = row.path, host = row.host, level = 1 }
		end
	end
	-- The closed panes first: what they leave (drop_pane) takes the facts that
	-- the last run stored for them.
	for pane, link in links do
		local row = Proc.remote_rows[pane]
		if (link.via == "remote" and row == nil) or (row == nil and not seen[pane]) then
			drop_pane(pane)
			links[pane] = nil
			if seen[pane] then fresh = true end
		end
	end
	-- Whether what the last run stored for a pane still stands for it: a number
	-- can pass from a remote pane to a local one, and back.
	local function carries(pane: number, session: any?): boolean
		local row = Proc.remote_rows[pane]
		if session == nil then return seen[pane] == true end
		if row ~= nil then return session == row.session end
		return not seen[pane] and tern.now() < Proc.carry_until
	end
	for pane, entry in carried_cache do
		if not carries(pane, if entry.via == "remote" then entry.session or "" else nil) then
			carried_cache[pane] = nil
		end
	end
	for pane, facts in carried_turns do
		if not carries(pane, if facts.remote ~= nil then facts.omp_session or "" else nil) then
			carried_turns[pane] = nil
			turns_dirty = true
		end
	end
	for pane in Proc.remote_rows do seen[pane] = true end
	-- A changed report of session files asks for a look. One already running may
	-- be older than the change, so the wish stays until a look starts. The map
	-- found at the first step needs none: the first look follows anyway.
	local map: { [string]: any } = {}
	local sound = true
	local function report(key: string)
		local ok, files = pcall(tern.kv.get, key)
		if ok and type(files) == "table" then
			map[key] = files
		elseif not ok or files ~= nil then
			sound = false
		end
	end
	report(Contracts.OMP_FILES_KEY)
	for _, window in Proc.window_keys() do
		report(Contracts.omp_files_key(window))
	end
	if sound then
		if Proc.files ~= nil and not require("./lib/kv").equal(Proc.files, map) then
			Proc.look_due = true
		end
		Proc.files = map
	end
	if fresh then Proc.look_due = true end
	if not inspect_busy and (Proc.look_due or tern.now() - inspect_at >= INSPECT_MS) then
		run_inspect(false)
	end
	-- The windows' record of when each agent's state began (read-only here).
	local ok_since, raw_since = pcall(tern.kv.get, "since")
	local since: { [string]: any } = if ok_since and type(raw_since) == "table" then raw_since else {}
	poll_feeds(now)
	local catalog_feeds: { any } = {}
	local catalog_asleep: { any } = {}
	for _, link in links do
		if link.via == "remote" then continue end
		if link.feed_fresh and link.feed_value ~= nil then
			table.insert(catalog_feeds, link.feed_value)
		elseif link.facts ~= nil and link.facts.last ~= nil then
			table.insert(catalog_asleep, link.facts.last)
		end
	end
	ColdCatalog.tick(tern, host_api, primary, now, catalog_feeds, nil, catalog_asleep)
	if not tail_busy then
		run_tails(now, since)
	end
	publish_cli()
	-- Every pane id the facts give for a pane an agent moved out of reads as
	-- its pane now (lib/moves.luau), in `turns_v2` and in the links ledger,
	-- while that pane runs the agent's session.
	local Moves = require("./lib/moves")
	local ok_moves, raw_moves = pcall(tern.kv.get, Moves.KEY)
	local moves, others = Moves.read(if ok_moves then raw_moves else nil, now, function(pane: number): (string?, { string }?)
		local link = sources()[pane]
		local facts = if link ~= nil and link.facts ~= nil then link.facts else carried_turns[pane]
		if facts == nil then return nil, nil end
		return facts.omp_session, facts.forked_from
	end)
	if not Moves.same(moves, Proc.moves) then
		Proc.moves = moves
		turns_dirty = true
	end
	for pane, gone in Proc.parted do
		if now - gone.at > Moves.PARTED_S then
			Proc.parted[pane] = nil
		end
	end
	publish_cache(now, since)
	step_turns()
	-- While a restart in a new pane runs, its old pane stays in the ledger
	-- with the facts it had, so its edges and reports are there to carry once
	-- the window records the move.
	local crew_facts: { [number]: Contracts.TurnFacts } = {}
	for pane, facts in carried_turns do
		if facts.remote == nil then crew_facts[pane] = Moves.facts(facts, Proc.moves) end
	end
	-- Marked as `turns_v2` is when only the folder matched the transcript.
	for pane, link in sources() do
		if link.facts and link.via ~= "remote" then
			crew_facts[pane] = Moves.facts(Feed.kept(link.facts, link.path, link.via), Proc.moves)
		end
	end
	local present = seen
	local function hold(pane: number, gone: any)
		if present == seen then present = table.clone(seen) end
		present[pane] = true
		crew_facts[pane] = Moves.facts(gone.facts :: Contracts.TurnFacts, Proc.moves)
	end
	-- window.luau RESTARTS_KEY: a mark not yet `done` is a restart that runs.
	local ok_restarts, raw_restarts = pcall(tern.kv.get, "restarts")
	for key, mark in simul.restarts(if ok_restarts then raw_restarts else nil) do
		local pane = tonumber(key)
		local gone = if pane ~= nil then Proc.parted[pane] else nil
		if pane ~= nil and gone ~= nil and gone.facts ~= nil and not seen[pane] and mark.done == nil
			and Proc.moves[pane] == nil and now - mark.began < Moves.PARTED_S then
			hold(pane, gone)
		end
	end
	-- A move waits for its new pane's facts (Links.publish): the old pane
	-- stays until then.
	for old, new in Proc.moves do
		local gone = Proc.parted[old]
		if gone ~= nil and gone.facts ~= nil and not seen[old] and crew_facts[new] == nil then
			hold(old, gone)
		end
	end
	Links.publish(host_api, crew_facts, since, present, now, titles, Proc.moves, others)
	if now - watch_at >= WATCH_EVERY then
		watch_at = now
		watch_export(now)
	end
	local ok_versions, failure_versions = pcall(check_versions, panes)
	if not ok_versions then
		versions_busy = false
		warn_once("versions-step", "cannot look at the omp versions", tostring(failure_versions))
	end
	local ok_background, failure_background = pcall(check_background)
	if not ok_background then
		background_busy = false
		warn_once("background-step", "cannot look at the background agents", tostring(failure_background))
	end
	local ok, failure = pcall(run_past, now, bg)
	if not ok then
		past_busy = false
		warn_once("past-step", "cannot look at the past sessions", tostring(failure))
	end
	-- Every closed session, for find (lib/archive.luau); the fixture sets its own.
	do
		local dir = sessions_dir()
		if dir ~= nil then
			local ok_archive, failure_archive = pcall(require("./lib/archive").step, tern, dir, HOME, now, warn_once)
			if not ok_archive then
				warn_once("archive-step", "cannot look at the closed sessions", tostring(failure_archive))
			end
		end
	end
	local ok_summary, failure_summary = pcall(run_summaries)
	if not ok_summary then
		warn_once("summary-step", "cannot read the session summaries", tostring(failure_summary))
	end
	local ok_layout, failure_layout = pcall(run_layout, now)
	if not ok_layout then
		warn_once("layout-step", "cannot read the layout file", tostring(failure_layout))
	end
	local ok_layers, failure_layers = pcall(run_layers, now)
	if not ok_layers then
		warn_once("layers-step", "cannot read the layers", tostring(failure_layers))
	end
	local ok_probe, failure_probe = pcall(Probing.poll)
	if not ok_probe then
		Probing.busy = false
		warn_once("probe-step", "cannot run the probes", tostring(failure_probe))
	end
end

-- Kv.check fences old host guards and reports each repaired key once per VM.
local function check_kv()
	local ok, wrote = pcall(require("./lib/kv").check, host_api)
	if ok and #wrote > 0 then
		tern.log.warn("simul host: a kv write was lost; written again", table.concat(wrote, ", "))
	end
end

local function tick()
	-- Armed first, so an error below never stops the loop.
	tern.timer(TICK_MS, tick)
	check_kv()
	local ok, err = pcall(step)
	if not ok then
		warn_once("step", "tick failed", tostring(err))
	end
end

if fixture.enabled then
	-- Armed first, so an error below never stops the loop.
	local function fixture_tick()
		tern.timer(TICK_MS, fixture_tick)
		check_kv()
		local ok, err = pcall(function()
			elect_primary()
			fixture_step()
			Proc.fixture_closed(os.time())
			local now = os.time()
			ColdCatalog.tick(tern, host_api, primary, now, fixture.cold_feeds(now), fixture.cold_catalog or false)
		end)
		if not ok then
			warn_once("fixture-step", "tick failed", tostring(err))
		end
		local ok_probe, err_probe = pcall(Probing.poll)
		if not ok_probe then
			Probing.busy = false
			warn_once("fixture-probe", "cannot run the probes", tostring(err_probe))
		end
		-- The fixture's omp layer answers for the window the rosters chose,
		-- as omp/stats-layer.sh does (prototype/fixture.luau); real providers
		-- answer for themselves.
		if not LAYERS_REAL then
			local ok_omp, err_omp = pcall(fixture.layer_tick, Layers)
			if not ok_omp then
				warn_once("fixture-omp", "the omp layer did not answer", tostring(err_omp))
			end
		end
		-- The fixture's past sessions and their canned summaries stand in for
		-- the look and the reads (no real folder or file is read).
		local ok_past, err_past = pcall(function()
			Past.set(fixture.past(os.time()))
			-- Find's closed sessions (lib/archive.luau): set once.
			if #require("./lib/archive").list() == 0 then
				require("./lib/archive").set(fixture.archive(os.time()))
			end
			Past.cover(Past.wanted())
			local asked = Past.asked()
			if #asked > 0 then
				Past.put(asked, fixture.summaries(asked))
			end
		end)
		if not ok_past then
			warn_once("fixture-past", "cannot set the past sessions", tostring(err_past))
		end
		local ok_layout, err_layout = pcall(run_layout, os.time())
		if not ok_layout then
			warn_once("fixture-layout", "cannot read the layout file", tostring(err_layout))
		end
		if LAYERS_REAL then
			local ok_layers, err_layers = pcall(run_layers, os.time())
			if not ok_layers then
				warn_once("fixture-layers", "cannot read the layers", tostring(err_layers))
			end
		end
	end
	if not LAYERS_REAL then
		Layers.set(fixture.layers(os.time()))
	end
	tern.timer(0, fixture_tick)
else
	-- A command that starts or ends in a pane, or a pane's program that exits,
	-- may change the omp it runs: its process is looked at shortly after.
	for _, name in { "command_started", "command_finished", "pane_exited" } do
		tern.on(name, function(ev: any, _cx: any)
			if type(ev) == "table" and type(ev.pane) == "number" then
				Proc.due[ev.pane] = tern.now() + PROCESS_SETTLE_MS
			end
		end)
	end
	tern.timer(0, tick)
	do
		local function refresh_kit_usage()
			tern.timer(300000, refresh_kit_usage)
			local config = tern.getenv("TERN_CONFIG_DIR")
			if not primary.owns() or config and config:find("/tmp/tern-sandbox/", 1, true) then return end
			local args = { "/usr/bin/nice", "-n", "15" }
			for _, arg in Probing.Move.bun_args(tern.plugin.dir .. "/bin/simul", { "kit", "usage-refresh", "--json" }) do
				table.insert(args, arg)
			end
			pcall(tern.process.run, args, { timeout_ms = 60_000 }, function() end)
		end
		tern.timer(15000, refresh_kit_usage)
	end
end

-- A reload or turning the plugin off ends the classifier's omp children
-- (Tern only closes their stdin, and omp waits for what it holds).
tern.on("unload", function(_cx: any)
	pcall(function()
		require("./lib/gateway").unload()
	end)
	pcall(function()
		require("./lib/keep_awake").unload(tern, host_api, tern_cli(), primary.owns)
	end)
end)

-- PPID identifies the host process across plugin reloads. Probe once, not
-- once per tick, and after a failure again each minute (`step`); until then
-- the unknown-identity election rules hold.
function Proc.identify()
	Proc.identify_at = tern.now()
	tern.process.run({ "/bin/sh", "-c", 'echo "PPID=$PPID"; ps -o pid=,args= -p $PPID' }, { timeout_ms = 5000 }, function(result: ProcessResult, _cx: any)
		if result.status ~= 0 or result.timed_out or not primary.identify(result.stdout) then return end
		pcall(function() require("./lib/move_notes").start(tern, result.stdout, primary.owns) end)
		-- Do not wait for the next timer to adopt a same-process lease.
		local ok, failure = pcall(function()
			if fixture.enabled then
				elect_primary()
				fixture_step()
			else
				step()
			end
		end)
		if not ok then warn_once("identity-step", "cannot resume the host after identifying its process", tostring(failure)) end
	end)
end
pcall(Proc.identify)
