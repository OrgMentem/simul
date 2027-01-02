--!strict
-- Simul, window half. It lists the agents, publishes them and acts on
-- them; the roster block draws them (see `roster.luau`). It has these sources:
--   * Tern's `agent_finished` event: a turn that ends gets its sound at once,
--     and a poll follows;
--   * Tern's `agent_state` event: one poll runs at once, so a waiting sound,
--     the counts and the export need not wait for the next periodic poll;
--   * Tern's pane, tab, title, cwd and command events: one poll, at most one
--     a second, for a burst of them;
--   * Tern's `focus` event, and every jump as it moves the focus: the export's
--     `active` (the agent you are on, which the bar outlines) changes at once;
--   * a poll of `cx.agents:list()` every POLL_MS (3 s), for what no event
--     reports: each agent's context, prompt-cache state and transcript facts
--     (the host half reads the transcripts; see `host.luau`), the clocks and
--     the export's heartbeat.
-- A notice, from the event or the poll, sounds in one window only: the window
-- that wins the claim in `tern.kv` (see `claim`) plays it.
-- Each poll builds the list the roster shows (`lib/wmodel.luau`) and stores it
-- in `tern.kv` for each roster block whose pane this window holds (its home
-- window) when it changed, and a summary of this window (its counts, its beat
-- and the revs of those lists) for the rosters and the other windows' notes.
-- The block stores the actions the user takes in an outbox and opens an action
-- link; the home window, and no other, handles them at once from that link
-- (or from its action loop every second) and stores the acks
-- (`lib/actions.luau`).
-- Commands: "Show Simul" opens the roster, "Jump to next agent that needs
-- you" (cmd+alt+j) goes to the next agent in the queue (see `simul.attention`)
-- and cycles, "Jump to the agent that needs you most" (ctrl+cmd+alt+j, which
-- the Hammerspoon hotkey sends) goes to the head of the queue, "Jump to next
-- agent waiting for input" and "Jump to next idle agent" cycle through one
-- state, "Jump back" (cmd+alt+shift+j) returns to the pane shown before the
-- last jump, and "Simul settings" opens the settings.

-- The phone reads the host's shared roster. It must never start desktop
-- polling, inspect the phone's HOME, or launch a process (including sleep).
-- It claims Simul's own links too (lib/jump.luau).
if tern.runtime.os == "ios" then
	local Jump = require("./lib/jump")
	tern.command({
		id = "open",
		title = "Show Simul",
		description = "See the agents on your Mac in a new tab.",
		icon = "simul",
		run = function(cx: WindowCx)
			if cx:new_block(tern.plugin.id .. ".roster", nil, "tab") == nil then
				cx:toast("error", "Simul could not open")
			end
		end,
	})
	-- File previews. A jump link here is not the phone's (Jump.follow): it is
	-- claimed, and the phone stays where it is.
	tern.route.link(Jump.route(function() end))
	return
end

-- Before the rest loads: its hooks go to Tern through lib/step.luau, which
-- names the step when Tern stops one.
local tern = require("./lib/step").install(tern)
local cache = require("./lib/cache")
local publish = require("./lib/publish")
local simul = require("./lib/simul")
-- The fixture (2,300 lines) compiles only for a fixture run; the stub answers
-- `enabled`, the only field read outside one.
local fixture: typeof(require("./prototype/fixture")) = if tern.getenv("SIMUL_FIXTURE") == "1"
	then require("./prototype/fixture")
	else { enabled = false } :: any
local Contracts = require("./lib/contracts")
local WModel = require("./lib/wmodel")
local Model = require("./lib/model")
local Jump = require("./lib/jump")
local Places = require("./lib/places")
local Ask = require("./lib/ask")
local Alert = require("./lib/alert")
local Perf = require("./lib/perf")
local require = require("./lib/once")(function(path: string): any return (require(path)) end)
-- Timings of the poll's parts, the kv stores and the callbacks, logged as one
-- summary every 10 minutes (`lib/perf.luau`).
local perf = Perf.new(tern.now)
if not Perf.count_api(perf, tern) then
	tern.log.warn("simul perf", "cannot time some native calls; their time counts as Lua")
end

local TIME = Contracts.TIME

type Agent = simul.Agent

local ID = tern.plugin.id
local OPEN = "plugin." .. ID .. ".open"
local ATTENTION_COMMAND = "plugin." .. ID .. ".next-attention"
-- The roster block (`roster.luau`); how often a window looks for the actions
-- its blocks stored (the block's action link wakes it at once, so this is the
-- fallback for a link a paused hook dropped); and how often it polls when no
-- event made it poll, in milliseconds.
local ROSTER_KIND = ID .. ".roster"
local ACTION_MS = 1000
local POLL_MS = 3000
-- A command (a jump, a dismissal) polls first when the list is older than this.
local FRESH_MS = 900
-- The settings are read at most this often by a poll; `change_setting` reads
-- them right before it writes, so a slower read loses no change.
local SETTINGS_EVERY_MS = 5000
-- The other windows' summaries for the note are read at most this often.
local OTHERS_EVERY_MS = 5000
-- Events other than `agent_state` and `agent_finished` poll at most this
-- often (a title can change many times a second).
local EVENT_GAP_MS = 1000
local SINCE_KEY = "since"
local SETTINGS_KEY = "settings"
local CLAIMS_KEY = "claims"
local MOD = if tern.runtime.os == "macos" then "cmd" else "ctrl"
local ATTENTION_KEY = MOD .. "+alt+j"
local BACK_KEY = MOD .. "+alt+shift+j"
-- The chord the Hammerspoon hotkey sends to jump to the head of the queue; it
-- only exists on macOS, where that hotkey does.
local HEAD_KEY = "ctrl+cmd+alt+j"
-- The chords the kanata agent layer reaches through Hammerspoon (macOS only,
-- like HEAD_KEY). Hyper plus a key Hammerspoon does not bind itself.
local PREV_KEY = "ctrl+cmd+alt+u"
local RECENT_KEY = "ctrl+cmd+alt+h"
local DISMISS_KEY = "ctrl+cmd+alt+n"
local ROSTER_KEY = "ctrl+cmd+alt+s"
local MARKERS = 5
local function marker_key(n: number): string
	return "ctrl+cmd+alt+" .. tostring(n)
end
-- How many recently focused agents "Previous agent" remembers.
local RECENT_KEEP = 8
-- `tern.kv` keys the host half also uses.
local CACHE_KEY = "cache"
local OMP_KEY = "omp"
local LEASE_KEY = "export_lease"
local CLI_KEY = "cli"
local VERSIONS_KEY = Contracts.VERSIONS_KEY
local VERSIONS_REQUEST_KEY = "versions_request"
-- The omp panes in no tab (see `simul.parked_panes`), and how long one a
-- window brought back stays out of the roster's Parked group: the host half
-- looks again within ten seconds.
local PARKED_KEY = "parked"
local UNPARK_HIDE_S = 20
-- The omp agents in the sessions of closed windows, as the host half's look
-- stores them (`background`), and the key a window sets to `os.time()` for a
-- fresh look after it brought one here or closed one. Such a row stays out of
-- the list until a look stores after the act, or BACKGROUND_HIDE_S passes.
local BACKGROUND_KEY = "background"
local BACKGROUND_REQUEST_KEY = "background_request"
local BACKGROUND_HIDE_S = 60
-- The restarts not yet settled, by pane (see `simul.settle_restarts`): how
-- long one may take to settle, and how long after a restart reported success
-- its pane still counts as restarting, in seconds.
local RESTARTS_KEY = "restarts"
local RESTART_SETTLE_S = 120
local RESTART_GRACE_S = 10
-- How often a pane's context is read again, and the most one poll spends on
-- reading them, in milliseconds. Tern disables a hook that runs over 50 ms.
local CONTEXT_EVERY_MS = 3000
local CONTEXT_BUDGET_MS = 8
-- How long an omp may be listed with no model and no surface before it counts
-- as undrawn (`simul.undrawn`), in seconds. A fresh omp draws
-- its first frame within a second or two; a Tern window that opens again
-- lists some agents only from its second poll (0.33.1).
local UNDRAWN_GRACE_S = 30
-- The sound of a notice: macOS's Glass; on Linux the freedesktop theme's
-- message sound, through the first of pw-play and paplay that exists.
local SOUND_MACOS = "/System/Library/Sounds/Glass.aiff"
local SOUND_LINUX = "/usr/share/sounds/freedesktop/stereo/message.oga"
local LINUX_PLAYER = 'for p in pw-play paplay; do if command -v "$p" >/dev/null 2>&1; then exec "$p" "$1"; fi; done; exit 127'

-- The last poll's agents, in roster order.
local agents: { Agent } = {}
-- How many agents the last poll listed in this window's own sessions (a parked
-- pane the host half reports is not one). A window that lists none never takes
-- the export lease (`simul.lease_step`).
local listed = 0
-- The agents per roster lane as the last list counted them: the status line
-- shows these numbers, so it agrees with the roster.
local lanes = { needs = 0, working = 0, idle = 0 }
-- The settings as of the last poll (or the last change in this window).
local settings: simul.Settings = simul.settings(nil)
-- State per pane at the last poll. The first poll after a load compares with
-- the states `since` holds (`simul.stored_states`), so a wait that began during
-- a reload still sounds; a pane no window listed lately has no state there.
local prev: { [number]: string }? = nil
-- The export of the queue (see `export_step`): whether this window holds
-- the lease and has written a live file, and what it last wrote and where.
local exporting = false
local exported_key: string? = nil
local exported_dir = ""
-- When this window last wrote the file. It writes at least every
-- HEARTBEAT_S, so a reader can tell a stopped window from a quiet queue.
local exported_at = -math.huge
local HEARTBEAT_S = 60
local export_warned = false
local channel = publish.channel()
-- What this window last told the host about its omp agents (`report_omp`).
local omp_sent = { panes = "", files = "" }
-- Where the last jump left from, for "Jump back", and the recently focused
-- agents, newest first, for "Previous agent". Both live in `tern.kv`
-- (`history`) as well, so a reload keeps them; with several windows, the one
-- that stored last wins.
local HISTORY_KEY = "history"
local stored_history = (function(): simul.History
	local ok, raw = pcall(tern.kv.get, HISTORY_KEY)
	return simul.history(if ok then raw else nil, RECENT_KEEP)
end)()
local back: { pane: number, session: number? }? = stored_history.back
local recent: { number } = stored_history.recent
-- The history as last stored, encoded; written again only when it changed.
local history_sent = tern.json.encode({ recent = recent, back = back or tern.json.null })
-- Project name per working directory, and the directory's place in the main
-- checkout when it is a linked worktree (simul.repo).
local projects: { [string]: { name: string, home: string?, refresh: number? } } = {}
-- omp's context and composer per pane and when `tern.now()` they were read;
-- each is nil for a pane that reports none, which is asked again like any other.
-- `drawn` is whether the pane had a surface at that read (nil when the read
-- failed).
local contexts: { [number]: { context: simul.Context?, composer: simul.Composer?, drawn: boolean?, at: number, shown: simul.Context?,
	session: string?, turn: string?, state: string, message: string?, guess_after: number? } } = {}
-- When each listed omp was first seen bare (no model, no surface), by pane
-- (`simul.undrawn`).
local blank: { [number]: number } = {}
-- This window's name in a claim. Windows that run at the same moment still
-- differ in the milliseconds since they started and in the random part.
local OWNER = string.format("%x.%x.%x", os.time(), math.floor(tern.now() * 1000), math.random(0, 0xffffff))
-- Whether a failed sound was logged, so it logs once.
local sound_warned = false
-- What the last poll found, for the lists the rosters carry: the transcript
-- facts of this window's panes, the summaries of the other windows and the
-- newest omp.
local turns_view: Contracts.Turns? = nil
local others: { Contracts.Other } = {}
local versions_latest: string? = nil
-- The agents in the sessions of closed windows the last poll read, and when
-- this window brought one here or closed one, by pane.
local background: { Contracts.Background } = {}
local background_acted: { [number]: number } = {}
-- The ask dialogs open in the panes of the agents that wait for input, by pane,
-- as the last poll read them (lib/ask.luau): their cards answer them.
local dialogs: { [number]: Contracts.Dialog } = {}
-- The projects of this window's Tern sessions (lib/places.luau) as the last
-- look found them, and when (`os.time()`); the memory the looks keep (nil
-- until the first look reads it from kv) and its signature as stored.
local places: { Contracts.Place } = {}
local places_at = -math.huge
local place_memory: Places.Memory? = nil
local place_memory_sig = ""
local places_warned = false
-- What this window last stored: per roster pane its list's change key, its
-- rev, and when (`tern.now()` and `os.time()`); and the same for its summary.
local list_written: { [number]: { key: string, rev: number, ms: number, s: number } } = {}
local summary_written: { key: string, ms: number, s: number } = { key = "", ms = -math.huge, s = -math.huge }
-- Whether an action changed the agents, so the rosters are stored again at once.
local dirty = false
-- The status line segments, built by `poll` so the 4 ms formatter only returns
-- them, and their encoding, to refresh the status line only on a change.
local segments: { StatusSegment }? = nil
local segments_key = ""
-- The error of the last poll; nil once a poll succeeds. Commands that need a
-- fresh list stop on it.
local last_error: string? = nil
-- Whether a run of failed polls is under way (`simul.episode`): its first
-- failure toasts, the rest stay quiet until a poll succeeds.
local outage_open = false
-- tern.now() of the last poll.
local last_poll = -math.huge
-- When this window half first polled, or got its daemon back
-- (lib/daemon_panes.luau `look`): `simul.track` keeps the spells of panes not
-- listed yet for a while past it.
local watching: { since: number?, raw: any, away: boolean? } = { raw = nil }
-- The newest omp binary, as the host half last found it (`versions`).
local versions_bin: string? = nil
-- The parked panes this window brought back or closed: when.
local unparked: { [number]: number } = {}
-- The panes being restarted now: a second restart of one is refused until it ends.
local restarting: { [number]: boolean } = {}
-- A non-empty string, else nil (`cx.agents` reports unknown fields as tern.json.null).
local function str(value: any): string?
	return if type(value) == "string" and value ~= "" then value else nil
end

-- An error's message as the roster and the log show it: without the
-- "path:line: " prefix Luau puts on runtime errors, cut to 120 characters.
local function plain_error(err: any): string
	return simul.clip((string.gsub(tostring(err), "^.-:%d+: ", "")), 120)
end

-- `tern.fs`, but a stalled ovnfs mount cannot hold it (lib/mount_fs.luau).
local mount_fs = require("./lib/mount_fs").of(tern)

local function has_git(dir: string): boolean
	local ok, yes = pcall(mount_fs.exists, dir .. "/.git")
	return ok and yes == true
end

-- A pane just opened may not be listed yet: it opened on the host the
-- window shows, so that host's kind decides then. True when Tern cannot say.
local function pane_is_local(hosts: { ManagedHost }?, pane: number): boolean
	if hosts == nil then return true end
	for _, host in hosts do
		if table.find(host.panes, pane) ~= nil then
			return host.kind == "local"
		end
	end
	for _, host in hosts do
		if host.current then
			return host.kind == "local"
		end
	end
	return true
end

-- `.git` checks read this machine only, so a remote agent's project is the
-- name of its directory. The second result: `cwd` in the main checkout when
-- `cwd` is in a linked worktree (an omp `worktree.onStart` start), or in the
-- source folder when `cwd` is in an ovnfs checkout, else nil.
-- The third result: false while the files of a checkout are not read yet. The
-- checkout's name then stands in, or for a folder in no checkout its own.
local function project_of(cwd: string, is_local: boolean): (string, string?, boolean)
	local key = (if is_local then "l:" else "r:") .. cwd
	local known = projects[key]
	-- A mount behind a link is known only later (Spheres.known_mount): what was kept for a folder in it goes then.
	if known ~= nil and is_local and mount_fs.checkout(cwd) ~= nil then known = nil end
	if known ~= nil and known.refresh ~= nil and tern.now() >= known.refresh then known = nil end
	if known == nil then
		if not is_local then
			known = { name = (simul.repo(cwd)) }
			projects[key] = known
			return known.name, nil, true
		end
		local name, home, sure, lasting, refresh = mount_fs.repo(cwd, simul.repo)
		if not lasting then return name, home, sure end
		known = { name = name, home = home, refresh = refresh }
		projects[key] = known
	end
	return known.name, known.home, true
end

-- The persisted entry times, shared by every window through `tern.kv`.
local function load_since(): simul.Since
	local ok, value = pcall(tern.kv.get, SINCE_KEY)
	return simul.since(if ok then value else nil)
end

-- A writer must merge every setting from the same successful read.
local function load_shared(for_write: boolean?): any
	local ok, value = false, nil :: any
	if for_write then
		ok, value = require("./lib/kv").fresh(tern, SETTINGS_KEY)
	else
		ok, value = pcall(tern.kv.get, SETTINGS_KEY)
	end
	if not ok and for_write then error("could not read the saved settings", 0) end
	if fixture.enabled then
		value = if ok and type(value) == "table" then table.clone(value) else {}
		if for_write and value.logos == nil then value.logos = fixture.logos() end
		ok = true
	end
	settings = simul.settings(if ok then value else nil)
	return value
end

-- Roster

-- The pane id of each served roster block (`roster_blocks`, which the host
-- half keeps); with `all`, the rosters past the limit too (`excess`).
local function roster_blocks(all: boolean?): { number }
	local ok, raw = pcall(tern.kv.get, Contracts.BLOCKS_KEY)
	local out: { number } = {}
	if ok and type(raw) == "table" then
		for _, field in (if all == true then { "panes", "excess" } else { "panes" }) do
			local panes = raw[field]
			if type(panes) == "table" then
				for _, pane in panes do
					if type(pane) == "number" then
						table.insert(out, pane)
					end
				end
			end
		end
	end
	return out
end

-- The open rosters this window is home to, lowest pane first: a roster is
-- served by the window whose sessions hold its pane.
local function home_rosters(cx: WindowCx): { number }
	local out: { number } = {}
	for _, pane in roster_blocks() do
		if cx.session:pane(pane) ~= nil and not table.find(out, pane) then
			table.insert(out, pane)
		end
	end
	table.sort(out)
	return out
end

-- What a second roster in the same window shows instead of the agents.
local function extra_list(list: Contracts.List): Contracts.List
	local facts = list.facts
	return {
		schema = list.schema,
		window = list.window,
		gen = list.gen,
		rev = 0,
		at = list.at,
		agents = {},
		facts = {
			counts = { needs = 0, working = 0, idle = 0 },
			context_warm = 0,
			context_hot = 0,
			outdated = 0,
			restartable = 0,
			latest = facts.latest,
			projects = 0,
			others = facts.others,
			commands = facts.commands,
		},
		places = {},
		background = {},
	}
end

-- The rev a pane's list had before this window loaded, so a new load goes on
-- counting from it.
local function previous_rev(key: string): number
	local ok, raw = pcall(require("./lib/store").restore, tern, key)
	return if ok and type(raw) == "table" and type(raw.rev) == "number" then raw.rev else 0
end

-- Defined with the status line below; each list build refreshes it.
local refresh_segments: () -> ()

-- The other windows' agents (the `all_windows` setting) --------------------------------------------

-- The state and the functions of the other windows' agents, in one table (a
-- Luau chunk holds at most 200 locals, and this one is full); and, for the
-- same reason, the poll's pacing and this window's paused hooks.
local Cross: {
	-- The window that holds each agent of another window the last merge listed,
	-- by pane: where a jump goes.
	owner: { [number]: string },
	-- Changes a shared key, and the stored times; both raise (below).
	change: (key: string, put: (any) -> any) -> (),
	change_since: (put: (simul.Since) -> simul.Since) -> (),
	-- The times of this VM's last good read of `since`.
	since_good: simul.Since?,
	-- What this window last stored as its whole list, for the rosters of the
	-- other windows: the change key, the rev, and when (ms and s) it was written.
	written: { key: string, rev: number, ms: number, s: number }?,
	-- The rosters of other windows this window served for its agents, and
	-- when (`tern.now()`) each was first missed.
	serving: { [number]: boolean },
	gone_at: { [number]: number },
	publish: (list: Contracts.List, window: string, now: number, ms: number) -> (),
	read: (window: string, now: number) -> { Contracts.List },
	merge: (list: Contracts.List, window: string, now: number, needed: boolean) -> Contracts.List,
	merged: any?,
	parked_in_tab: boolean?, -- a listed tab also appears in the host's parked list
	jump: (cx: WindowCx, pane: number, window: string) -> (),
	-- When (`tern.now()`) a poll last read the settings and the other windows'
	-- summaries (each at most every few seconds).
	settings_at: number,
	others_at: number,
	-- The hooks of this window half that Tern has paused (`budget` events):
	-- when (`tern.now()`) each one resumes, by hook name, until its resume.
	paused: { [string]: number },
	-- The sleep loop's beat in an `await` call of its own (`sleep_loop`).
	sleep_drive: (result: nil, err: string?, cx: WindowCx?) -> (),
	hosts: (cx: WindowCx) -> { ManagedHost }?,
	-- A fresh poll for an event, or just the next slice with no gap given.
	poll_soon: (gap_ms: number?) -> (),
	-- The poll that goes on over several calls when one call cannot finish it
	-- (`lib/slice.luau`: a napped app runs Lua about four times slower).
	slice: any,
	-- `lib/slice.luau` itself, loaded once: a `require` resolves its path on
	-- every call (about 0.07 ms awake, four times that in App Nap), and the
	-- poll's safe points and drivers ask for it many times a second.
	Slice: any,
	Focus: any, -- lib/focus: each poll's spheres and Focus snapshot
	visible: () -> { Agent },
	matches: (number) -> boolean,
	folders: () -> (),
	to_session: (cx: any, pane: number, cwd: string, what: string) -> (boolean, string?),
	-- Counts the calls of `publish_rosters` and the changes to what it reads
	-- outside a poll (`background_done`): a publish that waited at a safe point
	-- stops when the count moved meanwhile, as its facts are old.
	published: number,
	-- When (`os.time()`) a script's `close_check` last refused a background
	-- pane: its row works until a look stored after that (`read_background`).
	-- `unchecked`: it could not check, which says nothing of a `stale` row.
	background_refused: { [number]: { at: number, unchecked: boolean } },
	background_works: (number, string) -> (),
	CLOSE_CHECK: string,
	close_args: (script: string, cli: string, window: string, pane: number, file: string, idle: boolean, review: Contracts.CloseReview?, place: string) -> { string },
	-- Counts the dismissals that changed `agents` in place (`dismiss_pane`):
	-- a list build that waited stops when it moved meanwhile.
	placed: number,
	acted: boolean?, -- an act of yours publishes now: its list does not wait (`act_now`)
	-- The block's action link: handles that roster's outbox at once.
	act_now: (cx: WindowCx, pane: number) -> (),
	publish_act: (result: nil, err: string?, cx: WindowCx?) -> (),
	-- Checks a roster's rewind on the card every 100 ms while it waits
	-- (lib/rewind_card.luau).
	rewind_fast: (cx: WindowCx, pane: number) -> (),
	-- New sends sharing one early receipt check per roster.
	receipt_soon: (pane: number, id: string) -> (),
	receipt_wait: { [number]: { [string]: boolean } },
	-- After an answer: reads that pane's dialog again until it changed, and
	-- stores the rosters then (`chase_dialog`). By pane, the latest chase:
	-- when (`tern.now()`) it stored a dialog, and `done` once it stopped.
	chase_dialog: (pane: number) -> (),
	chased: { [number]: { at: number, done: boolean } },
	-- By pane, the roster whose answer to it waits for omp to draw a step (a
	-- form's answers in one go, a field's text: lib/actions.luau `act_answer`),
	-- and whether it is another window's; the pane's chase hands its records on.
	waiting: { [number]: { roster: number, remote: boolean } },
	-- `act_for` for another window's roster (its records that name agents here).
	act_remote: (cx: WindowCx, pane: number) -> (),
	keep_chased: (found: { [number]: Contracts.Dialog }, read_at: number, list: { Agent }) -> { [number]: Contracts.Dialog },
	-- Tells a roster block to look at its keys now (`roster.luau` `wake`).
	wake_roster: (cx: WindowCx, pane: number) -> (),
	-- Reads the conversations of agents that another agent wrote to last.
	read_ahead: (list: Contracts.List) -> (),
	-- New-agent options share this table to avoid another top-level register.
	StartOptions: typeof(require("./lib/start_options")),
	-- When the window's one startup read of omp's roles, keys and role cycle ran.
	model_roles_at: number?,
	-- The roles, keys and role cycle last stored from a feed, encoded.
	feed_roles: string?,
	feed_keys: string?,
	feed_cycle: string?,
	overlay_ready: { [string]: boolean },
	refresh_model_roles: (now: number, view: Contracts.Turns?) -> (),
	load_model_roles: (bin: string) -> (),
	load_omp_keys: () -> (),
	read_omp_keys: (text: string?) -> (),
	no_extension: (agent: Agent) -> boolean?,
	loads_feed: (done: (loads: boolean, cx: WindowCx?) -> ()) -> (),
	start_command: (options: { worktree: boolean?, model: string?, thinking: string? }?, feed: boolean?) -> (string?, string?),
	resume_blocker: (file: string) -> string?,
	-- Tern 0.9.17's widget bar: Simul's queue widget (lib/widget.luau).
	Widget: typeof(require("./lib/widget")),
	Cold: typeof(require("./lib/cold_window")),
	Hibernate: typeof(require("./lib/hibernate")),
	Restart: any,
	restart_reader: (named: { [number]: string }) -> (cx: WindowCx, pane: number, target: Agent) -> string,
	FolderMove: any,
	MoveWindow: any,
	move_tick: (nil, string?, WindowCx?) -> (),
	-- A new agent's first message or a resumed session's message is still
	-- watched (lib/actions.luau `watch_starts`): `act_for` looks at it while
	-- its roster holds nothing, `act_step` while no roster is left.
	starting: boolean?,
	-- The resumed sessions' messages were read back from the data folder
	-- (`Cross.load_fills`); `save_fills` writes their changes there.
	fills_read: boolean?,
	load_fills: (cx: any) -> (),
	save_fills: (cx: any) -> (),
	claim_fill: (cx: any, id: string?, kept: boolean) -> boolean,
	-- Whether a poll of this window half has built `agents`. Until then the
	-- list is empty, and a record that names an agent waits for it
	-- (lib/actions.luau `handle`, `ctx.listed`).
	listed: boolean?,
	-- Hyper+A's card in Simul (lib/queue_open.luau): the command, and the
	-- request and the dismissal it sends a roster.
	queue_head: (cx: WindowCx, forwarded: string?) -> (),
	bar_step: (cx: WindowCx) -> (),
	bar_map: () -> string?,
	bar_waiting: boolean?,
	bar_seen: { [string]: number }?,
	bar_serial: number?,
	bar_take: (id: string, at: number) -> boolean,
	queue_ask: (cx: WindowCx, roster: number, pane: number) -> (),
	queue_dismiss: (cx: WindowCx, roster: number) -> (),
	-- By pane, the time of each working agent's mid-turn request the last
	-- poll saw (`simul.asking`); nil before the first poll.
	asking: { [number]: number }?,
} = { owner = {}, written = nil, serving = {}, gone_at = {}, settings_at = -math.huge, others_at = -math.huge, paused = {}, published = 0, background_refused = {}, placed = 0, chased = {}, waiting = {} } :: any
Cross.receipt_wait = {}
Cross.Restart = require("./lib/restart")
Cross.FolderMove = require("./lib/folder_move")
Cross.MoveWindow = require("./lib/folder_move_window")
Cross.MoveWindow.next = require("./lib/step").next

-- Changes a shared key (lib/kv.luau `change`); raises when it cannot be read
-- or written, as a failed write alone did: nothing is built on an empty value.
function Cross.change(key: string, put: (any) -> any)
	local stored, why = require("./lib/kv").change(tern, key, put)
	if not stored then error(why, 0) end
end

-- The same for the stored times; a `put` that changes nothing writes nothing.
function Cross.change_since(put: (simul.Since) -> simul.Since)
	Cross.change(SINCE_KEY, function(raw: any): any
		local before = simul.since(raw)
		local after = put(before)
		if after == before then return require("./lib/kv").KEEP end
		Cross.since_good = after
		return after
	end)
end

function Cross.hosts(cx: WindowCx): { ManagedHost }?
	local ok, hosts = pcall(function() return cx.hosts:list() end)
	return if ok then hosts else nil
end

-- The poll shares one snapshot with its rows and its list build. A failed
-- read treats every pane as local; the empty snapshot prevents a retry per row.
local function local_panes(cx: WindowCx): ({ [number]: boolean }?, { ManagedHost })
	local hosts = Cross.hosts(cx)
	if hosts == nil then return nil, {} end
	local out: { [number]: boolean } = {}
	for _, host in hosts do
		if host.kind == "local" then
			for _, pane in host.panes do
				out[pane] = true
			end
		end
	end
	return out, hosts
end

function Cross.visible(): { Agent }
	return Cross.Focus.visible(agents)
end

function Cross.matches(pane: number): boolean
	return Cross.Focus.matches(pane)
end

function Cross.folders()
	Cross.Focus.folders(places, background, function(cwd: string): string?
		local _, home = project_of(cwd, true)
		return home
	end)
end
-- Moves pane `pane`, whose agent runs in `cwd`, to its project's session; a failure is logged.
-- `done` gets the end, also a late one.
function Cross.to_session(cx: any, pane: number, cwd: string, what: string, done: ((ok: boolean, why: string?) -> ())?): (boolean, string?)
	-- A session can come of it, so not from an answer that is older than the agent.
	mount_fs.forget_checkout(cwd)
	return require("./lib/project_session").move_known(tern.timer, cx, pane, function(now_cx: any): string?
		local project, _, known = project_of(cwd, pane_is_local(Cross.hosts(now_cx), pane))
		return if known then project else nil
	end, cwd, tern.getenv("HOME"), function(why: string)
		tern.log.warn("simul: cannot move " .. what .. " to its project's session", tostring(pane), plain_error(why))
		if done ~= nil then done(false, plain_error(why)) end
	end, nil, if done ~= nil then function() done(true) end else nil)
end
Cross.Focus = require("./lib/focus")
Cross.Slice = require("./lib/slice")
Cross.slice = Cross.Slice.new(tern.now)
Cross.StartOptions = require("./lib/start_options")
Cross.overlay_ready = {}
Cross.Widget = require("./lib/widget")
Cross.Cold = require("./lib/cold_window")
Cross.Hibernate = require("./lib/hibernate")

-- The active omp profile's keybindings file (`keybindings.yml`, else `.json`),
-- parsed over omp's defaults into kv `omp_keys`, so the new-agent form cycles
-- the model and thinking with omp's own chords (lib/omp_keys.luau). A field
-- of Cross, not a top-level local (this file sits at Luau's local limit).
function Cross.read_omp_keys(text: string?)
	local stored, why = pcall(require("./lib/kv").shared, tern, "omp_keys", require("./lib/omp_keys").parse(text))
	if not stored then
		tern.log.warn("simul: cannot cache omp keybindings", tostring(why))
	end
end

-- omp's model roles, its Ctrl+P role cycle (`cycleOrder`) and its
-- keybindings (kv `model_roles`, `model_cycle`, `omp_keys`), for the
-- new-agent form, role switches, the cold choices' roles and the model
-- role names. They come from the freshest omp feed that carries them
-- (FEED.md §4.9): omp reloads its config files within 200 ms of a change, in
-- every running omp, and each feed writer then writes them again. With no
-- such feed (no omp runs), the window reads them once, at its start: `omp
-- config get modelRoles` and `cycleOrder` (the host's versions scan finds
-- omp; wait for it rather than spawn a second discovery) and the keybindings
-- file.
function Cross.refresh_model_roles(now: number, view: Contracts.Turns?)
	local Kv = require("./lib/kv")
	local Feed = require("./lib/feed")
	local roles, keys, cycle = Feed.machine_settings(if view ~= nil then view.panes else {}, now)
	local function store(key: string, value: any, last: string?): string?
		local encoded, text = pcall(tern.json.encode, value)
		if not encoded or text == last then return last end
		local stored, why = pcall(Kv.shared, tern, key, value)
		if not stored then
			tern.log.warn("simul: cannot cache omp " .. key, tostring(why))
			return last
		end
		return text
	end
	if roles ~= nil then Cross.feed_roles = store("model_roles", roles, Cross.feed_roles) end
	if keys ~= nil then Cross.feed_keys = store("omp_keys", keys, Cross.feed_keys) end
	if cycle ~= nil then Cross.feed_cycle = store("model_cycle", cycle, Cross.feed_cycle) end
	if not fixture.enabled and tern.runtime.os == "macos" and versions_bin ~= nil and keys == nil and Cross.feed_keys == nil then
		Cross.load_omp_keys()
	end
	if Cross.model_roles_at ~= nil then
		return
	end
	if fixture.enabled then
		if roles == nil then Kv.shared(tern, "model_roles", fixture.model_roles) end
		if cycle == nil then Kv.shared(tern, "model_cycle", fixture.model_cycle) end
		if keys == nil then Cross.read_omp_keys(fixture.omp_keybindings) end
		Cross.model_roles_at = now
		return
	end
	if roles ~= nil and keys ~= nil and cycle ~= nil then
		Cross.model_roles_at = now
		return
	end
	if tern.runtime.os ~= "macos" or versions_bin == nil then
		return
	end
	Cross.model_roles_at = now
	if roles == nil or cycle == nil then
		-- Tern starts each process on the calling thread. Keep that out of the poll.
		local bin = versions_bin
		tern.timer(0, function() Cross.load_model_roles(bin) end)
	end
end

function Cross.load_model_roles(bin: string)
	local Kv = require("./lib/kv")
	local Feed = require("./lib/feed")
	if Cross.feed_roles == nil then
		local started, err = pcall(tern.process.run, { bin, "config", "get", "modelRoles", "--json" }, { timeout_ms = 10000 }, function(result: ProcessResult)
			if result.status ~= 0 then
				tern.log.warn("simul: cannot read omp model roles", if result.timed_out then "timed out" else simul.clip(result.stderr, 160))
				return
			end
			local decoded, raw = pcall(tern.json.decode, result.stdout)
			-- `omp config get --json` wraps the setting in { key, value, ... }.
			if not decoded or type(raw) ~= "table" or raw.key ~= "modelRoles" or type(raw.value) ~= "table" then
				tern.log.warn("simul: omp model roles returned no setting record")
				return
			end
			-- A feed that arrived meanwhile is newer.
			if Cross.feed_roles ~= nil then
				return
			end
			local stored, why = pcall(Kv.shared, tern, "model_roles", Feed.roles(raw.value) or {})
			if not stored then
				tern.log.warn("simul: cannot cache omp model roles", tostring(why))
			end
		end)
		if not started then
			tern.log.warn("simul: cannot read omp model roles", tostring(err))
		end
	end
	if Cross.feed_cycle ~= nil then
		return
	end
	-- omp's Ctrl+P role order (`cycleOrder`), for role switches and the role
	-- a session runs on (lib/model_role.luau): the user's own, not omp's
	-- default.
	local cycle_started, cycle_err = pcall(tern.process.run, { bin, "config", "get", "cycleOrder", "--json" }, { timeout_ms = 10000 }, function(result: ProcessResult)
		local decoded, raw = pcall(tern.json.decode, result.stdout)
		if result.status ~= 0 or not decoded or type(raw) ~= "table" or raw.key ~= "cycleOrder" or type(raw.value) ~= "table" then
			tern.log.warn("simul: cannot read omp cycle order")
			return
		end
		-- A feed that arrived meanwhile is newer.
		if Cross.feed_cycle ~= nil then
			return
		end
		local stored, why = pcall(Kv.shared, tern, "model_cycle", require("./lib/model_role").order(raw.value))
		if not stored then
			tern.log.warn("simul: cannot cache omp cycle order", tostring(why))
		end
	end)
	if not cycle_started then
		tern.log.warn("simul: cannot read omp cycle order", tostring(cycle_err))
	end
end

-- Starts use Tern's profile. A running pane can use a different one.
-- A slow link or config never holds a hook: a process reads them. The poll
-- asks one profile at a time and keeps its last answer even on a timeout. A
-- start asks for itself, as the config can change after the last answer.
do
	type Look = { at: number, used: number, wanted: boolean, missing: boolean? }
	local profiles: { [string]: Look } = {}
	local scheduled: number? = nil
	local Fs = require("./lib/mount_fs")
	local function disabled(config: any): boolean?
		if config == nil or config.kind ~= "f" or config.size ~= #config.text then return nil end
		return Cross.StartOptions.disabled(config.text, tern.json.decode)
	end

	-- A held callback can outlive even a replacement read. Keep a complete
	-- answer, but do not start another child after the original deadline.
	local function ask(began: number, files: { string }, got: (answers: { any }, cx: WindowCx?) -> ())
		local left = math.floor(Fs.READ_MS - (tern.now() - began))
		if left <= 0 then return got({}, nil) end
		local windows = tern.runtime.os == "windows"
		local argv = { if windows then "perl" else "/usr/bin/perl", "-e", Fs.READER, "--" }
		table.move(files, 1, #files, #argv + 1, argv)
		local opts = { timeout_ms = left, cwd = if windows then nil else "/", env = { PERL5LIB = "", PERL5OPT = "", PERL_UNICODE = "0" } }
		local ok = pcall(require("./lib/deadline").run, tern, argv, opts, function(result: ProcessResult, cx: WindowCx?)
			got(if result.timed_out or result.status ~= 0 then {} else Fs.answers(result.stdout), cx)
		end)
		if not ok then got({}, nil) end
	end

	-- Startup only. A lost timer or a stalled volume gets another chance
	-- from a later poll. Never replace a feed's chords with an older read.
	local keys = { at = -math.huge, tries = 0, stamped = false, before = nil :: any }
	function Cross.load_omp_keys()
		if keys.at == math.huge or keys.tries >= 3 then return end
		local now = tern.now()
		if now - keys.at < Fs.LOST_MS or now < (Cross.paused.timer or 0) or now < (Cross.paused.process or 0) then return end
		local OmpAgent = require("./lib/omp_agent")
		local dir = OmpAgent.dir(tern.getenv)
		if dir == nil then return end
		keys.at, keys.tries = now, keys.tries + 1
		local attempt = keys.tries
		-- Another window's feed can publish while the timer or reader
		-- waits. Keep the original stamp through retries and both files.
		local Kv = require("./lib/kv")
		local stamp_key = Kv.stamp_key("omp_keys")
		if not keys.stamped then
			keys.stamped, keys.before = pcall(tern.kv.get, stamp_key)
			if not keys.stamped then return end
		end
		local function current(): boolean
			return keys.tries == attempt and Cross.feed_keys == nil and OmpAgent.dir(tern.getenv) == dir
		end
		tern.timer(0, function()
			if not current() then return end
			local began = tern.now()
			keys.at = began -- a late timer still gives the child its full turn
			local function read(ext: string)
				ask(began, { "65536:" .. dir .. "/keybindings" .. ext }, function(files)
					local file = files[1]
					if not current() or file == nil or file.kind == "?" then return end
					local text = if file.kind == "f" and file.size == #file.text then file.text else nil
					if text == nil and ext == ".yml" then return read(".json") end
					local ok, stamp = pcall(tern.kv.get, stamp_key)
					if not ok then return end
					keys.at = math.huge
					if Kv.equal(keys.before, stamp) then Cross.read_omp_keys(text) end
				end)
			end
			read(".yml")
		end)
	end

	-- `done` gets whether an omp of the profile runs without the extension;
	-- nil when that is not known within READ_MS. omp reads `config.yaml` only
	-- with no `config.yml`, so a slow one it does not use is not asked.
	local function read_profile(dir: string, done: (missing: boolean?, cx: WindowCx?) -> ())
		local began = tern.now()
		ask(began, { "0:" .. dir .. "/extensions/simul-feed.ts", "262144:" .. dir .. "/config.yml" }, function(files, cx)
			local link, config = files[1], files[2]
			if link == nil or link.kind == "?" then return done(nil, cx) end
			if link.kind ~= "f" then return done(true, cx) end
			if config == nil or config.kind ~= "-" then return done(disabled(config), cx) end
			ask(began, { "262144:" .. dir .. "/config.yaml" }, function(other, later)
				local fallback = other[1]
				done(if fallback ~= nil and fallback.kind == "-" then false else disabled(fallback), later)
			end)
		end)
	end

	-- For a start: whether an omp opened now loads the extension, read now.
	function Cross.loads_feed(done: (loads: boolean, cx: WindowCx?) -> ())
		local OmpAgent = require("./lib/omp_agent")
		local dir = OmpAgent.dir(tern.getenv)
		if dir == nil then return done(false, nil) end
		read_profile(dir, function(missing, cx)
			done(missing == false and OmpAgent.dir(tern.getenv) == dir, cx)
		end)
	end

	local function read_next()
		local now = tern.now()
		if now < (Cross.paused.process or 0) then scheduled = nil; return end
		local dir: string? = nil
		local look: Look? = nil
		for path, entry in profiles do
			if now - entry.used > Fs.KEEP_MS then
				profiles[path] = nil
			elseif entry.wanted and (look == nil or entry.at < look.at) then
				dir, look = path, entry
			end
		end
		if dir == nil or look == nil then scheduled = nil; return end
		local entry = look
		entry.at, entry.wanted, scheduled = now, false, now
		read_profile(dir, function(missing, cx)
			if scheduled ~= now then return end
			-- Several polls can ask again while Tern holds this callback.
			-- The answer serves them all; the next refresh waits its turn.
			entry.at, entry.wanted = tern.now(), false
			-- A failed spawn answers inline. Leave other profiles for the
			-- next poll rather than recurse through all of them in one hook.
			if missing == nil and cx == nil then scheduled = nil; return end
			if missing ~= nil and missing ~= entry.missing then
				entry.missing = missing
				Cross.poll_soon(0)
			end
			read_next()
		end)
	end

	function Cross.no_extension(agent: Agent): boolean?
		local dir = require("./lib/bare_omp").profile(agent, tern.getenv)
		if dir == nil then return nil end
		local now = tern.now()
		local look = profiles[dir]
		if look == nil or now - look.used > Fs.KEEP_MS then
			look = { at = -math.huge, used = now, wanted = true }
			profiles[dir] = look
		end
		look.used = now
		if now < look.at or now - look.at >= Fs.FRESH_MS then
			look.wanted = true
			if (scheduled == nil or now - scheduled >= Fs.LOST_MS) and now >= (Cross.paused.process or 0) and now >= (Cross.paused.timer or 0) then
				scheduled = now
				tern.timer(0, function() if scheduled == now then read_next() end end)
			end
		end
		return look.missing
	end
end

-- The overlay only changes onStart; omp retains the user's worktree projects folder.
-- Keep both files: another tab can still be starting, and Tern can replay its
-- command later. No choice means no overlay, not an explicit "off".
-- `feed`: this start's own look (`Cross.loads_feed`) found the extension.
function Cross.start_command(options: { worktree: boolean?, model: string?, thinking: string? }?, feed: boolean?): (string?, string?)
	local overlay: string? = nil
	if options ~= nil and options.worktree ~= nil then
		local path = tern.plugin.data .. (if options.worktree then "/new-agent-worktree.yml" else "/new-agent-worktree-off.yml")
		if not Cross.overlay_ready[path] then
			local content = "worktree:\n  onStart: " .. (if options.worktree then "create" else '"off"') .. "\n"
			local ok, err = pcall(function()
				if not tern.fs.exists(path) or tern.fs.read(path, 1024) ~= content then
					tern.fs.mkdir(tern.plugin.data)
					tern.fs.write(path, content)
				end
			end)
			if not ok then
				return nil, "cannot write worktree config: " .. plain_error(err)
			end
			Cross.overlay_ready[path] = true
		end
		overlay = path
	end
	-- Unless the extension is known to load, keep the user's choices via omp's flags.
	return Cross.StartOptions.command(options, overlay, feed ~= true), nil
end

-- With the setting on, stores this window's whole list under its own key when
-- it changed (the beat is in the summary, as for the rosters' lists); with it
-- off, removes what an earlier run stored, once. Another window's roster reads
-- it. A change held back by `TIME.write_min_ms` is stored by the next action
-- step (`dirty`).
function Cross.publish(list: Contracts.List, window: string, now: number, ms: number)
	local key = Contracts.win_list_key(window)
	local state = Cross.written
	if not settings.all_windows then
		if state == nil or state.key ~= "" then
			require("./lib/store").set(tern, key, nil)
			Cross.written = { key = "", rev = 0, ms = ms, s = now }
		end
		return
	end
	local change = WModel.key(list)
	local changed = state == nil or state.key ~= change
	if not changed then
		return
	end
	if state ~= nil and ms - state.ms < TIME.write_min_ms then
		dirty = true
		return
	end
	local rev = if state ~= nil then state.rev else previous_rev(key)
	list.rev = rev + 1
	require("./lib/store").set(tern, key, list)
	Cross.written = { key = change, rev = list.rev, ms = ms, s = now }
end

-- The lists the other windows stored that are fresh (a window whose half no
-- longer runs stops beating, and its agents leave this window's rosters after
-- `TIME.list_stale_s`; the host half's look finds those of a closed window).
-- A list is stored only on a change, so its age is the newer of its own `at`
-- and its window's summary beat (`Model.beat`). A closed window's last list and
-- summary stay fresh for a while: the host half's look names it.
-- Also when that look was.
function Cross.closed_windows(): ({ [string]: boolean }, number)
	local closed: { [string]: boolean } = {}
	local ok, raw = pcall(tern.kv.get, "background")
	if ok and type(raw) == "table" and type(raw.closed) == "table" then
		for _, key in raw.closed do
			if type(key) == "string" then
				closed[Contracts.window_name(key)] = true
			end
		end
	end
	return closed, if ok and type(raw) == "table" and type(raw.at) == "number" then raw.at else math.huge
end

function Cross.read(window: string, now: number): { Contracts.List }
	local out: { Contracts.List } = {}
	if fixture.enabled then
		for _, list in fixture.window_lists(now) do
			table.insert(out, list)
		end
	else
		local Model = require("./lib/model")
		local closed, looked = Cross.closed_windows()
		for _, name in Contracts.WINDOW_NAMES do
			if name ~= window then
				local ok, raw = pcall(require("./lib/store").get, tern, Contracts.win_list_key(name))
				local list = if ok then Model.read(raw) else nil
				if list ~= nil and list.window == name then
					local ok_beat, raw_beat = pcall(tern.kv.get, Contracts.win_key(name))
					local beat = if ok_beat then Model.beat(list, raw_beat, 0) else nil
					if beat ~= nil and beat > list.at then
						list.at = beat
					end
					-- One open again since the look beats past it.
					if now - list.at < TIME.list_stale_s and not (closed[name] and list.at <= looked) then
						table.insert(out, list)
					end
				end
			end
		end
	end
	return out
end

-- Only the lease holder builds shared merged views. Distinct windows still
-- poll their own agents and serve their own actions: those APIs are local.
-- Missing coverage, changed local input, or two missed holder beats falls
-- back to the original local merge. No shared failure may hide local agents.
function Cross.merge(list: Contracts.List, window: string, now: number, needed: boolean): Contracts.List
	window = Contracts.window_name(window)
	local M = require("./lib/merged")
	local Store = require("./lib/store")
	local held: simul.Lease? = nil
	if not fixture.enabled then
		local ok, raw = pcall(tern.kv.get, LEASE_KEY)
		if ok then held = simul.lease(raw) end
	end
	local remotes: { Contracts.List }? = nil
	local shared: Contracts.List? = nil
	if held ~= nil and held.owner == OWNER and not simul.lease_stale(held, now) then
		remotes = Cross.read(window, now)
		local inputs = { list }
		local expires = list.at + TIME.list_stale_s
		for _, other in remotes do
			table.insert(inputs, other)
			expires = math.min(expires, other.at + TIME.list_stale_s)
		end
		-- The file goes first; only a successful write can advertise a rev.
		-- A failed/oversize file leaves local merging available.
		pcall(function()
			local snapshot, changed = M.build(Cross.merged, OWNER, inputs, now, tern.kv.get(Contracts.LINKS_KEY))
			local current = simul.lease(tern.kv.get(LEASE_KEY))
			if current == nil or current.owner ~= OWNER then return end
			local published = Store.get(tern, Contracts.MERGED_KEY)
			if changed or current.rev ~= snapshot.rev or published == nil or published.owner ~= OWNER or published.rev ~= snapshot.rev then
				Store.set(tern, Contracts.MERGED_KEY, snapshot)
				Cross.merged = snapshot
			end
			-- Election has no CAS. Recheck after the file write too; readers
			-- reject a file from any owner/rev other than the current lease.
			current = simul.lease(tern.kv.get(LEASE_KEY))
			if current == nil or current.owner ~= OWNER then return end
			if current.rev ~= snapshot.rev or current.merged_at == nil or now - current.merged_at >= simul.LEASE_RENEW
				or current.merged_until == nil or now >= current.merged_until or expires < current.merged_until then
				current.rev, current.merged_at, current.merged_until = snapshot.rev, now, expires
				require("./lib/kv").shared(tern, LEASE_KEY, current)
			end
			shared = if needed then M.select(snapshot, current, list, now, tern.kv.get(Contracts.LINKS_KEY)) else nil
		end)
	elseif needed and simul.lease_merged_fresh(held, now) then
		local read_ok, snapshot = pcall(Store.get, tern, Contracts.MERGED_KEY)
		if read_ok then
			shared = M.select(snapshot, held, list, now, tern.kv.get(Contracts.LINKS_KEY))
		end
	end
	if not needed then
		Cross.owner = {}
		return list
	end
	local whole = shared or WModel.merge(list, remotes or Cross.read(window, now), now, tern.kv.get(Contracts.LINKS_KEY))
	Cross.owner = {}
	for _, agent in whole.agents do
		if agent.window ~= nil then Cross.owner[agent.pane] = agent.window end
	end
	return whole
end

-- Builds the list from the last poll and stores what changed: the list of
-- each roster this window is home to (`opened`: a roster just opened, which
-- may not be in `roster_blocks` yet, and is stored at once), then this
-- window's summary. A list is stored only when its change key (`WModel.key`)
-- is new, which raises its rev, and at most once per `TIME.write_min_ms`. The
-- summary carries the counts, the revs of those lists and the beat: it is
-- stored when either changed, or every `TIME.heartbeat_s` so a reader can tell
-- a quiet window from a stopped one (a roster takes the newer `at` of its list
-- and the summary). Each store rewrites the plugin's whole `kv.json`, which
-- every other VM then reads again, so nothing is stored without a change or a
-- beat. A change held back by `TIME.write_min_ms` sets `dirty`, so the next
-- action step (within a second) stores it.
local function publish_rosters(cx: WindowCx, opened: number?, hosts: { ManagedHost }?)
	Cross.published += 1
	local run = Cross.published
	local placed = Cross.placed
	-- Safe points (`lib/slice.luau`) between the steps: in a poll's run a call
	-- that has run Slice.MS waits there, and the next call goes on with its
	-- own cx; called from anywhere else, they pass through. True when this
	-- publish must stop: another one ran while it waited, with the same or
	-- newer facts (a bring or close took its row out of `background`).
	local function superseded(): boolean
		local waited
		cx, waited = Cross.Slice.check(Cross.slice, cx)
		if not waited then
			return false
		end
		Perf.resume(perf)
		return Cross.published ~= run or Cross.placed ~= placed
	end
	local now = os.time()
	local ms = tern.now()
	local window = cx:window_key()
	local queue = simul.attention(agents, now)
	-- The names of the window's Tern sessions, read once by the first agent.
	local tab_names: { [number]: string }? = nil
	local built = WModel.build({
		window = Contracts.window_name(window),
		gen = OWNER,
		now = now,
		-- The build can wait at its safe points, and a dismissal re-sorts
		-- `agents` in place (`dismiss_pane`): the build walks this copy.
		agents = table.clone(agents),
		queue = queue,
		turns = turns_view,
		latest = versions_latest,
		others = others,
		places = places,
		dialogs = dialogs,
		background = background,
		spheres = if Cross.Focus.current ~= nil then Cross.Focus.current.spheres else nil,
		sphere_locals = if Cross.Focus.current ~= nil then Cross.Focus.current.local_panes else nil,
		focus = if Cross.Focus.current ~= nil then Cross.Focus.current.focus else nil,
		focus_spheres_file = if Cross.Focus.current ~= nil then Cross.Focus.current.spheres_file else nil,
		focus_home = if Cross.Focus.current ~= nil then Cross.Focus.current.home else nil,
		folder_spheres = if Cross.Focus.current ~= nil then Cross.Focus.current.folder_spheres else nil,
		-- A worker's folder is gone when this machine runs its pane and the
		-- folder does not exist; the fixture names its own
		-- (prototype/fixture.luau `cwd_gone`).
		gone = if fixture.enabled then fixture.cwd_gone else function(pane: number, cwd: string): boolean
			if cwd == "" then return false end
			-- Outside a poll, take a fresh snapshot only if a path needs it.
			if hosts == nil then hosts = Cross.hosts(cx) or {} end
			if not pane_is_local(hosts, pane) then return false end
			local misses = mount_fs.misses
			local ok, found = pcall(mount_fs.exists, cwd .. "/.")
			return ok and found == false and mount_fs.misses == misses
		end,
		other_session = function(agent: Agent): string?
			if tab_names == nil then
				tab_names = {}
				local ok, rows = pcall(function() return if fixture.enabled then fixture.sessions() else cx.session:sessions() end)
				for _, info in if ok then rows else {} do tab_names[info.id] = info.name end
			end
			return require("./lib/session_move").other_session(agent.project, agent.cwd, if agent.session ~= nil then tab_names[agent.session] else nil, tern.getenv("HOME"))
		end,
		bare = if fixture.enabled then fixture.bare else require("./lib/bare_omp").look,
		no_extension = if fixture.enabled then fixture.no_extension else Cross.no_extension,
		-- A safe point after each agent: a wait takes the next call's cx, and
		-- a publish or a dismissal that came meanwhile stops this one.
		pause = superseded,
		on_held = function(agent: Agent, seconds: number)
			tern.log.warn(string.format("simul: a poll ended in the text of agent %d (last message: %d bytes); its card shows no text for %d s",
				agent.pane, #(agent.last_message or ""), seconds))
		end,
	})
	if built == nil or superseded() then
		return
	end
	local list = built :: Contracts.List
	-- The slash commands these agents' omp sessions know from extensions,
	-- skills and prompt templates: the feeds' union (lib/commands.luau), for
	-- the settings' warning about an action omp cannot run.
	list.facts.commands = require("./lib/commands").union(list.agents, turns_view)
	local summary, visible = WModel.summary(list, Cross.parked_in_tab)
	lanes = { needs = visible.needs, working = visible.working, idle = visible.idle }
	refresh_segments()
	-- The widget's view (lib/widget.luau): the queue's head and its cache clock,
	-- one entry per needs-you card (simul.cards).
	local widget_ok, widget_err = pcall(Cross.Widget.update, simul.cards(simul.attention(Cross.visible(), now), Cross.visible()), lanes, now)
	if not widget_ok then
		tern.log.warn("simul widget: " .. tostring(widget_err))
	end
	if superseded() then
		return
	end

	Cross.publish(list, window, now, ms)
	-- The panes the host keeps awake (lib/keep_awake.luau).
	local keep_ok, keep_err = pcall(require("./lib/keep_awake").publish, tern, window, list, settings.keep_awake)
	if not keep_ok then
		tern.log.warn("simul: cannot store the panes in Needs you: " .. tostring(keep_err))
	end
	if superseded() then
		return
	end

	local home = home_rosters(cx)
	if opened ~= nil and not table.find(home, opened) then
		table.insert(home, opened)
		table.sort(home)
	end
	-- The rosters show the agents of the other windows too, with the setting on.
	local whole = list
	if settings.all_windows then
		whole = Cross.merge(list, window, now, #home > 0)
	elseif next(Cross.owner) ~= nil then
		Cross.owner = {}
	end
	if superseded() then
		return
	end
	local open: { [number]: boolean } = {}
	local revs: { [string]: number } = {}
	local rev_parts: { string } = {}
	local stored = false
	-- The rosters whose list was stored: woken once the summary names it.
	local woken: { number } = {}
	for i, pane in home do
		open[pane] = true
		local shown = if i == 1 then whole else extra_list(whole)
		local state = list_written[pane]
		local key = WModel.key(shown)
		local changed = state == nil or state.key ~= key
		-- An act of yours shows at once: its list does not wait out the minimum.
		local free = state == nil or Cross.acted or ms - state.ms >= TIME.write_min_ms
		if opened == pane or (changed and free) then
			local rev = if state ~= nil then state.rev else previous_rev(Contracts.list_key(pane))
			shown.rev = if changed then rev + 1 else rev
			Perf.timed(perf, "set.list", require("./lib/store").set, tern, Contracts.list_key(pane), shown)
			list_written[pane] = { key = key, rev = shown.rev, ms = ms, s = now }
			stored = true
			table.insert(woken, pane)
		elseif changed then
			dirty = true
		end
		local held = list_written[pane]
		if held ~= nil then
			revs[tostring(pane)] = held.rev
			table.insert(rev_parts, string.format("%d=%d", pane, held.rev))
		end
		-- One safe point per roster: each store writes a whole list.
		if superseded() then
			return
		end
	end
	for pane in list_written do
		if not open[pane] then
			list_written[pane] = nil
		end
	end
	summary.lists = revs
	local summary_key = string.format("%d\t%d\t%d\t%s", summary.needs, summary.working, summary.idle, table.concat(rev_parts, ","))
	if list.focus ~= nil then
		summary_key ..= "\n" .. WModel.key(list)
	elseif summary.focus_agents ~= nil then
		-- The owner can change without changing a lane count.
		local rows = {}
		for _, row in summary.focus_agents do
			table.insert(rows, tostring(row.pane) .. ":" .. row.lane .. ":" .. tostring(row.up))
		end
		summary_key ..= "\n" .. table.concat(rows, ",")
	end
	local summary_due = summary_key ~= summary_written.key or now - summary_written.s >= TIME.heartbeat_s
	-- A list just stored is named at once, so its roster reads it.
	if summary_due and (stored or ms - summary_written.ms >= TIME.write_min_ms) then
		Perf.timed(perf, "set.summary", require("./lib/kv").set, tern, Contracts.win_key(window), summary)
		summary_written = { key = summary_key, ms = ms, s = now }
	elseif summary_due then
		dirty = true
	end
	for _, pane in woken do
		Cross.wake_roster(cx, pane)
	end
	if #home > 0 then Cross.read_ahead(list) end
end

-- The conversations of the agents whose newest turn another agent opened: such a
-- card rests at your own message, which only their session files have, so they are
-- read before you open it (lib/history.luau `warm`).
function Cross.read_ahead(list: Contracts.List)
	if fixture.enabled then return end
	local ahead: { any } = {}
	for _, agent in list.agents do
		if agent.start_irc ~= nil or agent.prompt_from ~= nil then
			table.insert(ahead, { omp_session = agent.omp_session, session_file = agent.session_file, turn_started = agent.turn_started,
				remote = agent.remote, opened_by_agent = true })
		end
	end
	local ok, err = pcall(require("./lib/history").warm, tern, ahead, { api = tern, bin = require("./lib/model_pick").omp_bin, now = os.time, changed = function() end })
	if not ok then tern.log.warn("simul: cannot read a conversation ahead", tostring(err)) end
end

-- Status line

-- Two segments: the agents that need you, then working, as the roster counts
-- them (user, 2026-11-15: "just keep needs you and working"). A click opens
-- the roster, or on a needs-you count jumps to the agent that needs you most.
-- They show while any agent is open, idle ones included.
local function status_segments(c: { needs: number, working: number, idle: number }): { StatusSegment }?
	if c.needs + c.working + c.idle == 0 then
		return nil
	end
	local out: { StatusSegment } = {
		{
			icon = "bell",
			text = string.format("%d needs you", c.needs),
			tone = if c.needs > 0 then "warn" else "muted",
			command = if c.needs > 0 then ATTENTION_COMMAND else OPEN,
		},
		{ text = string.format("%d working", c.working), tone = "muted", command = OPEN },
	}
	return out
end

-- Rebuilds the status line segments, and redraws the status line when they
-- changed.
function refresh_segments()
	local next_segments = status_segments(lanes)
	local key = tern.json.encode(next_segments or {})
	if key ~= segments_key then
		segments, segments_key = next_segments, key
		tern.chrome.refresh()
	end
end

-- Notices

-- Plays the notice sound, if this system has one. Fire and forget: the player
-- runs on its own; a failure is logged once.
local function play_sound()
	local argv: { string }
	if tern.runtime.os == "macos" then
		argv = { "afplay", SOUND_MACOS }
	elseif tern.runtime.os == "linux" then
		argv = { "sh", "-c", LINUX_PLAYER, "simul", SOUND_LINUX }
	else
		return
	end
	local function done(result: ProcessResult)
		if result.status ~= 0 and not sound_warned then
			sound_warned = true
			tern.log.warn("simul sound failed", argv[1], result.status, result.stderr)
		end
	end
	local ok, err = pcall(function()
		tern.process.run(argv, { timeout_ms = 10000 }, done)
	end)
	if not ok and not sound_warned then
		sound_warned = true
		tern.log.warn("simul sound failed", tostring(err))
	end
end

-- Claims the notice of one transition for this window, through `tern.kv`,
-- which every window shares. Every window sees a wait and a finish and would
-- toast it; the one that wins the claim does, the others stay quiet.
-- `tern.kv` has no compare-and-set, so a claim is read back after it is stored:
-- a window that another overwrote at the same moment backs off. When the store
-- cannot be read or written, the answer is yes: a repeated toast beats none.
local function claim(pane: number, kind: string, began: number): boolean
	local ok, raw = pcall(tern.kv.get, CLAIMS_KEY)
	if not ok then
		return true
	end
	local won, claims = simul.claim(simul.claims(raw), pane, kind, began, os.time(), OWNER)
	if not won then
		return false
	end
	if not pcall(require("./lib/kv").shared, tern, CLAIMS_KEY, claims) then
		return true
	end
	local ok_back, back = pcall(tern.kv.get, CLAIMS_KEY)
	return not ok_back or simul.holds(simul.claims(back), pane, kind, began, OWNER)
end

-- Announces `due` agents that share one kind of notice: claims each one's
-- transition (it began at its `since`), then plays the sound once for the
-- ones this window won, when it is on. Simul shows no toast for a wait
-- or a finished turn (0.124.0): Tern's alert covers an agent out of sight and
-- the roster's arrival banner covers a card that comes into the needs-you
-- lane. The claim does not depend on the settings, which every window shares.
local function announce(kind: string, due: { Agent })
	local mine = false
	for _, agent in due do
		-- Each mid-turn request is a transition of its own, named by its time:
		-- two requests a moment apart both sound.
		local request = if kind == "asking" then agent.midturn else nil
		local claimed = if request ~= nil and request.at ~= nil then claim(agent.pane, string.format("asking@%.3f", request.at), request.at)
			else claim(agent.pane, kind, agent.since)
		if claimed and Cross.matches(agent.pane) then
			mine = true
		end
	end
	if mine and settings.sound then
		play_sound()
	end
end

-- Context

-- Reads omp's context meter and composer of each listed pane that is due,
-- within a small time budget, and drops the panes that are gone. omp's
-- composer sits in its dock region; the nodes are found by their roles, so a
-- pane without omp's composer reads nothing and the row shows no meter. The
-- composer gives omp's guess at your next message (`simul.prediction`), which
-- the card puts in its reply field. The composer's own slot is read first
-- (`simul.COMPOSER_READ`): a few nodes, whatever omp's subagent tray above it
-- holds. The dock read follows when that finds no composer (an older omp,
-- another program, no surface), and says whether the pane has a surface at
-- all (`drawn`): Tern answers nil for a pane it draws no surface for (proven
-- in a sandbox, 2026-11-04). An agent that waits for input is read at every
-- poll, outside the budget, with the dialog read's size: the slot also holds
-- omp's selector (`read_dialogs` takes the tree, returned by pane).
local function refresh_contexts(cx: WindowCx, list: { Agent }, turns: Contracts.Turns?): { [number]: any }
	local started = tern.now()
	local live: { [number]: boolean } = {}
	local docks: { [number]: any } = {}
	local Feed = require("./lib/feed")
	local Rewound = require("./lib/rewound")
	local now = os.time()
	-- The budget reaches only some panes: waiting ones and those with a
	-- rewound prompt first, then unread ones, then the oldest read.
	local function read_at(agent: Agent): number
		local held = contexts[agent.pane]
		return if agent.state == "waiting_input" or Rewound.armed(agent.pane) or Rewound.held(agent.pane) ~= nil then -2
			elseif held == nil then -1 else held.at
	end
	local order = table.clone(list)
	table.sort(order, function(a: Agent, b: Agent): boolean
		return read_at(a) < read_at(b)
	end)
	for _, agent in order do
		if agent.state ~= "exited" and agent.state ~= "parked" then
			live[agent.pane] = true
			local held = contexts[agent.pane]
			local facts = if turns ~= nil then turns.panes[tostring(agent.pane)] else nil
			local turn = if facts ~= nil then facts.turn else nil
			-- Work can begin and end between polls. Do not pair the old
			-- ghost or answer with a finish the host has yet to read.
			if held and held.session == agent.omp_session and held.turn == turn then
				if held.message ~= nil and agent.last_message ~= nil and held.message ~= agent.last_message then
					held.guess_after, held.message, held.composer = now, agent.last_message, nil
				end
				if held.guess_after ~= nil then agent.guess_after = math.max(agent.guess_after or 0, held.guess_after) end
			end
			-- Keep the pane's undo records. Its surface returns only after wake,
			-- so its meter stays at what the card last showed.
			if agent.sleep == "asleep" then
				agent.context = if held then held.shown else nil
				continue
			end
			local feed_context = Feed.context(if facts ~= nil then facts.feed else nil, now)
			-- A cached ghost belongs to the turn we read, never to the one
			-- that replaced it while another pane had the read budget.
			if held and (held.session ~= agent.omp_session or held.turn ~= turn or held.state ~= agent.state) then
				held.composer = nil
			end
			local waiting = agent.state == "waiting_input"
			-- A poll a little early (the timer's jitter) still reads, and so
			-- does every poll while a rewind waits for its prompt.
			local due = held == nil or started - held.at >= CONTEXT_EVERY_MS - 250 or Rewound.armed(agent.pane)
			-- omp's composer text when this poll read it (lib/rewound.luau).
			local read_text: string? = nil
			if waiting or (due and tern.now() - started < CONTEXT_BUDGET_MS) then
				-- Another program (Claude Code, Codex) has no omp composer slot.
				local omp = agent.program == nil or agent.program == "omp"
				local got: boolean, slot: any = false, nil
				if omp then
					got, slot = pcall(Perf.native, perf, function()
						return cx.session:surface(agent.pane, if waiting then Ask.SLOT_READ else simul.COMPOSER_READ)
					end)
				end
				local composer = if got then simul.composer(slot) else nil
				local context = if composer ~= nil then simul.context(slot) else nil
				local drawn: boolean? = if composer ~= nil then true else nil
				if waiting and got and type(slot) == "table" then
					docks[agent.pane] = slot
				end
				if composer == nil then
					local ok, tree = pcall(Perf.native, perf, function()
						if waiting then
							return cx.session:surface(agent.pane, Ask.DOCK_READ)
						end
						return cx.session:surface(agent.pane, { as = "table", root = "dock", depth = 12, nodes = 300 })
					end)
					composer = if ok then simul.composer(tree) else nil
					context = if ok then simul.context(tree) else nil
					drawn = if ok then type(tree) == "table" else nil
					if waiting and docks[agent.pane] == nil then
						docks[agent.pane] = if ok and type(tree) == "table" then tree else false
					end
				end
				held = { context = context, composer = composer, drawn = drawn, at = started,
					session = agent.omp_session, turn = turn, state = agent.state,
					message = agent.last_message, guess_after = if held and held.turn == turn and held.session == agent.omp_session then held.guess_after else nil }
				contexts[agent.pane] = held
				read_text = if composer ~= nil then composer.text else nil
			end
			-- A feed that polls omp's usage (`context.at`, FEED.md §4.5) is the
			-- only source: it catches `/shake`, which sends no event. An older
			-- extension wrote the context only on an event or its 60 s
			-- heartbeat (probe, omp 18.20.0, 2026-11-13: omp's line at 31.7 %
			-- while the feed still said 72.3 %), so for it omp's own meter, as
			-- last read, still beats the feed.
			if feed_context ~= nil and feed_context.polled then
				agent.context = feed_context
			else
				agent.context = if held and held.context then held.context else feed_context
			end
			if held then held.shown = agent.context end
			-- The feed says whether the composer is empty (§4.14); the ghost
			-- text itself is display, read from the screen.
			local empty = Feed.composer(if facts ~= nil then facts.feed else nil, now)
			local composer = if held then held.composer else nil
			if composer ~= nil or empty ~= nil then
				agent.guess_blocked = empty == false or (composer ~= nil and composer.text ~= "")
			end
			agent.prediction = simul.prediction(composer, agent.state, empty)
			-- omp's other guesses (FEED.md §4.15), while the ghost is the first.
			agent.guesses = Feed.guesses(if facts ~= nil then facts.feed else nil, now, agent.prediction)
			agent.stops = Feed.stops(if facts ~= nil then facts.feed else nil, now, agent.pane)
			-- The prompt a rewind gave back to omp's composer, which the
			-- card's field shows too (lib/reply.luau `Reply.sync`).
			-- omp 19.5 rewinds inside its session: the feed tells the branch
			-- move (omp/FEED.md `tree`). Undo from the card shows only for a
			-- rewind that moved to a new session (omp 19.4: Rewound.from,
			-- Rewound.can_unresend).
			if agent.program == nil or agent.program == "omp" then
				local feed = if facts ~= nil then facts.feed else nil
				local fed = type(feed) == "table"
				agent.rewound, agent.rewound_in, agent.rewound_card = Rewound.observe(agent.pane, agent.omp_session, read_text, now,
					if fed then feed.tree else nil, if fed and type(feed.updated_at) == "number" then feed.updated_at else nil,
					-- nil: unknown (no feed for this session yet, or an older writer).
					if fed and feed.session_id == agent.omp_session and type(feed.forked_from) == "table" then feed.forked_from else nil,
					fed and feed.forked_copy == true)
				agent.rewound_undo = if Rewound.from(agent.pane) ~= nil then true else nil
				agent.resend_undo = if Rewound.can_unresend(agent.pane) then true else nil
			end
		end
	end
	for pane in contexts do
		if not live[pane] then
			contexts[pane] = nil
		end
	end
	Rewound.keep(live)
	return docks
end

-- Marks the listed omps that Tern no longer draws (`simul.undrawn`): a local
-- one in a tab that Tern lists with no model, and whose last surface read
-- found none, for UNDRAWN_GRACE_S. Tern may still give its last message (read
-- from the session, proven in a sandbox 2026-11-04), so that does not count.
-- Its card is then in the queue with a restart. A pane Tern draws again is
-- forgotten.
local function mark_undrawn(list: { Agent }, locals: { [number]: boolean }?, now: number)
	local bare: { [number]: boolean } = {}
	for _, agent in list do
		local held = contexts[agent.pane]
		if
			agent.program == "omp"
			and agent.state ~= "exited"
			and agent.state ~= "parked"
			and agent.parked ~= true
			and agent.sleep ~= "asleep"
			and agent.model == nil
			and (locals == nil or locals[agent.pane] == true)
			and held ~= nil
			and held.drawn == false
		then
			bare[agent.pane] = true
		end
	end
	local kept, undrawn = simul.undrawn(blank, bare, now, UNDRAWN_GRACE_S)
	blank = kept
	for _, agent in list do
		agent.undrawn = if undrawn[agent.pane] then true else nil
	end
end

-- Polling

-- This window's panes by id (`cx.session:panes()`): each one's kind, program
-- and running command line. Empty when the read fails. Also the list as Tern
-- gave it (nil when the read failed), which `session_rows` reuses.
local function pane_infos(cx: WindowCx): ({ [number]: PaneInfo }, { PaneInfo }?)
	local out: { [number]: PaneInfo } = {}
	local ok, panes = pcall(Perf.native, perf, function()
		return cx.session:panes()
	end)
	if ok and type(panes) == "table" then
		for _, info in panes do
			if type(info) == "table" and type(info.pane) == "number" then
				out[info.pane] = info
			end
		end
		return out, panes
	end
	return out, nil
end

-- The program of an agent row that names none (an omp whose surface Tern lost
-- reports no command): what its pane runs, from the command line its shell
-- started (`running`), else the pane's program. Nil when neither says.
local function pane_program(info: PaneInfo?): string?
	if info == nil then
		return nil
	end
	local running = info.running
	if type(running) == "table" and type(running.line) == "string" then
		local program = simul.program(running.line)
		if program ~= nil then
			return program
		end
	end
	return simul.program(str(info.program))
end

-- Filter `cx.agents:list()` before anything else reads it (simul.is_agent). A
-- sleeping row with an omp session file is an omp under any program name (an
-- alias, a wrapper): Tern names no model or reply for it. An awake one proves
-- nothing, as a shell keeps the file of an omp that crashed in it.
-- If a row has no command, use the pane's program when Tern calls it an
-- agent pane (`infos`, from `pane_infos`). This keeps omp panes whose surface
-- Tern lost and excludes other programs, such as full-screen dashboards.
-- An omp that only shows one of its screens over Simul is no agent of yours.
local function agent_rows(cx: WindowCx, infos: { [number]: PaneInfo }): { AgentBlock }
	local out: { AgentBlock } = {}
	for _, item in Perf.native(perf, function() return cx.agents:list() end) do
		local info = infos[item.pane]
		-- Without a command, Tern's `program` is the first word of the line the
		-- shell ran (`cd` for `cd /work && omp`): the pane's running line
		-- tells it better (pane_program).
		local program = if str(item.command) ~= nil then simul.program(str(item.command))
			else (if info ~= nil then pane_program(info) else nil) or simul.program(str((item :: any).program))
		if (simul.is_agent(str(item.model), str(item.last_message), program)
			or (str((item :: any).omp_session_file) ~= nil and Cross.Hibernate.listed_asleep(tern, cx, item.pane))) and not require("./lib/omp_card").hides(tern, item.pane) then
			table.insert(out, item)
		end
	end
	return out
end

-- The agent behind one `cx.agents:list()` row. `since` is when it entered its
-- state; `from` and `looked` are what the shared map holds for that spell. The
-- fields after `last_message` are not in the SDK types: this build reports
-- them for every pane (`focused`, `alert`, `title`, `session`).
local function make_agent(
	cx: WindowCx,
	item: AgentBlock,
	locals: { [number]: boolean }?,
	since: number,
	from: string?,
	looked: boolean?,
	hosts: { ManagedHost }?
): Agent
	local extra = item :: any
	local cwd = str(item.cwd) or ""
	local project, home = project_of(cwd, locals == nil or locals[item.pane] == true)
	local title = str(extra.title)
	if title == nil then
		local info = Perf.native(perf, function() return cx.session:pane(item.pane) end)
		title = if info then str(info.title) else nil
	end
	return {
		pane = item.pane,
		state = str(item.state) or "unknown",
		name = simul.name(title, str(item.command) or str(extra.program), project, item.pane),
		project = project,
		cwd = cwd,
		home = home,
		model = str(item.model),
		program = simul.program(str(item.command) or str((item :: any).program)),
		omp_session_file = str(extra.omp_session_file),
		remote = if locals ~= nil and not locals[item.pane] then require("./lib/remote_window").where(cx, item.pane, hosts) else nil,
		session = if type(extra.session) == "number" then extra.session else nil,
		since = since,
		from = from,
		looked = looked,
		last_message = str(item.last_message),
		focused = extra.focused == true,
		alert = extra.alert == true,
	}
end

-- The omp agents in no tab, as the host half stored them (`parked`), and the
-- set of their panes. Tern's agent list names a pane parked in the session
-- this window shows (as idle or working) but not one elsewhere: the first come
-- back here as the set, which `poll` marks parked; the others as agents of
-- their own. One this window just brought back is left out (the host half
-- looks again within seconds), and so is a listed one that this window holds
-- in a tab now (`cx.session:pane`, `simul.in_tab`): with the Mac's screen
-- locked, Tern 0.9.40's `tern inspect` listed a tab the window opened in no
-- tab (the user's Mac, 2026-12-01), so a new agent showed as parked and Bring
-- back could not move it. They are this machine's panes: the host half sees
-- only those.
-- The third result asks the summary to name panes when another window can
-- have a parked copy of an agent we show in a tab.
local function parked_agents(cx: WindowCx, rows: { AgentBlock }, times: simul.Since?, locals: { [number]: boolean }?): ({ Agent }, { [number]: boolean }, boolean)
	local out: { Agent } = {}
	local ids: { [number]: boolean } = {}
	local in_tab = false
	local ok, raw = pcall(tern.kv.get, PARKED_KEY)
	if not ok or type(raw) ~= "table" or type(raw.panes) ~= "table" then
		return out, ids, false
	end
	local listed: { [number]: boolean } = {}
	for _, item in rows do
		listed[item.pane] = true
	end
	local now = os.time()
	for pane, at in unparked do
		if now - at >= UNPARK_HIDE_S then
			unparked[pane] = nil
		end
	end
	-- One Tern does not list needs you after a turn the host half saw end
	-- (`needs`, lib/background.luau), until you mark it done.
	local Background = require("./lib/background")
	local ok_done, done = pcall(tern.kv.get, Background.DONE_KEY)
	local function held(pane: number): boolean
		local read, info = pcall(Perf.native, perf, function()
			return cx.session:pane(pane)
		end)
		return read and simul.in_tab(info)
	end
	for key, entry in raw.panes do
		local pane = tonumber(key)
		if pane == nil or type(entry) ~= "table" then continue end
		if listed[pane] and (unparked[pane] ~= nil or held(pane)) then
			if locals == nil or locals[pane] then in_tab = true end
		elseif unparked[pane] == nil then
			ids[pane] = true
			if not listed[pane] then
				local cwd = if type(entry.cwd) == "string" then entry.cwd else ""
				local project, home = project_of(cwd, true)
				local title = if type(entry.title) == "string" and entry.title ~= "" then entry.title else nil
				-- The mark's time is the dismissal's (lib/snooze.luau
				-- `dismissed_before_wake`): without it a dismissal inside the
				-- alert time returned the card at each poll (0.379.2). Its
				-- alert setting is not stored: the current one counts. A
				-- snooze keeps its own.
				local snooze = if ok_done then Background.snoozed(done, pane, entry) else nil
				local done_at = if snooze ~= nil then snooze.at
					elseif ok_done and entry.working ~= true then Background.done_at(done, pane, entry.seen, entry.since) else nil
				table.insert(out, {
					pane = pane,
					state = "parked",
					name = simul.name(title, "omp", project, pane),
					project = project,
					cwd = cwd,
					home = home,
					program = "omp",
					omp_session_file = str(entry.file),
					since = if type(entry.since) == "number" then entry.since else now,
					from = if entry.needs == true then "working" else nil,
					focused = false,
					alert = false,
					dismissed = if done_at ~= nil then true else nil,
					dismissed_at = done_at,
					dismissed_alert = if snooze ~= nil then snooze.setting else nil,
					snoozed = if snooze ~= nil then true else nil,
					snooze_alert = if snooze ~= nil then snooze.alert else nil,
					snoozed_at = if snooze ~= nil then snooze.at else nil,
					snooze_group = if snooze ~= nil then snooze.group else nil,
					snooze_panes = if snooze ~= nil then snooze.panes else nil,
					read = if ok_done and Background.was_read(done, pane, entry, if times ~= nil then times[key] else nil) then true else nil,
					parked = true,
					unlisted = true,
					parked_state = if entry.working == true then "working" else "idle",
				})
			end
		end
	end
	return out, ids, in_tab
end

-- The agents in the sessions of closed windows (Contracts.Background), from
-- what the host half's look stored (`background`, or the fixture's stand-in
-- in the same shape). A row under this window's own key is left out (this
-- window is open, so that look is old), and so is one this window brought here
-- or closed, until a look stored after that, or BACKGROUND_HIDE_S passed. A
-- row a script did not find idle works for as long (`Cross.background_works`),
-- but not a `stale` one whose pane that script could not check.
local function read_background(own: string, now: number, raw: any): { Contracts.Background }
	local out: { Contracts.Background } = {}
	if type(raw) ~= "table" or type(raw.panes) ~= "table" then
		return out
	end
	local at = if type(raw.at) == "number" then raw.at else 0
	-- A row the host kept while its window gives no answer is as old as that
	-- answer (`stale`), however new the value it is stored in.
	local function read(pane: number): number
		local entry = raw.panes[tostring(pane)]
		return if type(entry) == "table" and type(entry.stale) == "number" then entry.stale else at
	end
	for pane, acted in background_acted do
		if read(pane) > acted or now - acted >= BACKGROUND_HIDE_S then
			background_acted[pane] = nil
		end
	end
	for pane, refused in Cross.background_refused do
		if read(pane) > refused.at or now - refused.at >= BACKGROUND_HIDE_S then
			Cross.background_refused[pane] = nil
		end
	end
	for key, entry in raw.panes do
		local pane = tonumber(key)
		if
			pane ~= nil
			and type(entry) == "table"
			and background_acted[pane] == nil
			and type(entry.window) == "string"
			and entry.window ~= own
			and type(entry.file) == "string"
			and entry.file ~= ""
		then
			local cwd = if type(entry.cwd) == "string" then entry.cwd else ""
			local project = (project_of(cwd, true))
			local title = if type(entry.title) == "string" and entry.title ~= "" then entry.title else nil
			local look = Cross.background_refused[pane]
			local refused = look ~= nil and not (look.unchecked and type(entry.stale) == "number")
			table.insert(out, {
				pane = pane,
				window = entry.window,
				title = simul.name(title, "omp", project, pane),
				project = project,
				cwd = cwd,
				file = entry.file,
				working = entry.working == true or refused,
				needs = entry.working ~= true and entry.needs == true and not refused,
				since = if type(entry.since) == "number" then entry.since else now,
				stale = if type(entry.stale) == "number" then entry.stale else nil,
			})
		end
	end
	return out
end

-- The cache facts of each agent, from what the host half stored for its pane
-- and the sourced rules (`cache.facts`). Only this machine's panes and the
-- remote ones it relays (lib/remote_window.luau) are looked up. `ttl_override` in the
-- plugin's `tern.kv` replaces every lifetime, for trying Simul. The
-- transcript also corrects when an agent's state began (`simul.state_began`).
local function attach_cache(list: { Agent }, locals: { [number]: boolean }?)
	local ok, raw = pcall(tern.kv.get, CACHE_KEY)
	local links = cache.links(if ok then raw else nil)
	local ok_ttl, override = pcall(tern.kv.get, "ttl_override")
	local ttl = if ok_ttl and type(override) == "number" then override else nil
	for _, agent in list do
		if agent.state ~= "exited" then
			local link = links[agent.pane]
			if link ~= nil and locals ~= nil and not locals[agent.pane] and agent.state ~= "parked"
				and not require("./lib/remote_window").reads(agent.pane, { omp_session = link.session }) then link = nil end
			if link ~= nil then
				local began = simul.state_began(agent.since, agent.from, agent.state, link.written)
				-- A late transcript can correct the age without starting a new wait.
				if agent.state == "waiting_input" and began ~= agent.since then agent.wait_since = agent.since end
				agent.since = began
			end
			agent.cache = cache.facts({ program = agent.program, model = agent.model, since = agent.since }, link, ttl)
		end
	end
end

-- How the omp behind each local agent runs (its process, version and session
-- file) and the newest omp, from what the host half stored (`versions`). The
-- host keys a pane by this machine's window id, so remote panes are skipped.
local function attach_versions(list: { Agent }, locals: { [number]: boolean }?)
	local ok, raw = pcall(require("./lib/store").get, tern, VERSIONS_KEY)
	local found = simul.versions(if ok then raw else nil)
	versions_bin = found.bin
	versions_latest = found.latest
	for _, agent in list do
		if agent.state ~= "exited" and (locals == nil or locals[agent.pane] == true or agent.state == "parked") then
			-- The host keeps a pane's launch until its next look: a pane that
			-- runs another agent now has none.
			agent.launch = if simul.other_agent(agent.program) then nil else found.panes[agent.pane]
			agent.latest = found.latest
		end
	end
end

-- Tells the host which panes are omp agents and where, for the match by
-- directory (it cannot tell an agent from any other pane), and the session file
-- Tern lists for each, parked ones too: a change there makes the host look at
-- once. Each map is this window's, written when it changes, never per poll. The
-- first write empties the one map for all windows that an older Simul left.
local function report_omp(window: string, list: { Agent }, locals: { [number]: boolean }?)
	local omp: { [string]: string } = {}
	local files: { [string]: string } = {}
	for _, agent in list do
		if agent.program == "omp" and agent.state ~= "exited" and (locals == nil or locals[agent.pane] == true) then
			local key = tostring(agent.pane)
			if agent.state ~= "parked" and agent.cwd ~= "" then
				omp[key] = agent.cwd
			end
			files[key] = agent.omp_session_file
		end
	end
	if omp_sent.panes == "" then
		for _, key in { OMP_KEY, Contracts.OMP_FILES_KEY } do
			local ok, old = pcall(tern.kv.get, key)
			if ok and type(old) == "table" and next(old) ~= nil then
				require("./lib/kv").shared(tern, key, {})
			end
		end
	end
	local encoded = tern.json.encode(omp)
	if encoded ~= omp_sent.panes then
		require("./lib/kv").set(tern, Contracts.omp_key(window), omp)
		omp_sent.panes = encoded
	end
	encoded = tern.json.encode(files)
	if encoded ~= omp_sent.files then
		require("./lib/kv").set(tern, Contracts.omp_files_key(window), files)
		omp_sent.files = encoded
	end
end

-- The store returns the same decoded tables until its pointer revision moves.
-- Failed reads keep the last good value, including each pane's string cache.

local function read_turns(): Contracts.Turns?
	return require("./lib/store").get(tern, Contracts.TURNS_KEY)
end

-- Copies messages and prompt provenance onto each agent for crew placement,
-- and returns the facts of this window's own panes for
-- the list. A remote pane gets its facts only when they are of the session it
-- shows now (lib/remote_window.luau `facts`).
local function attach_turns(list: { Agent }, locals: { [number]: boolean }?, turns: Contracts.Turns?): Contracts.Turns?
	if turns == nil then
		return nil
	end
	local panes: { [string]: Contracts.TurnFacts } = {}
	for _, agent in list do
		local key = tostring(agent.pane)
		local facts: any = turns.panes[key]
		if not (locals == nil or locals[agent.pane] == true or agent.state == "parked" or agent.parked == true) then
			facts = require("./lib/remote_window").facts(agent.pane, facts)
		end
		if facts ~= nil then
			if type(facts) == "table" then
				panes[key] = facts
				agent.hands = if facts.turn_started ~= nil then facts.handoffs else nil
				agent.turn_started = facts.turn_started
				agent.turn_id = require("./lib/links").turn_id(facts)
				agent.from_read = if facts.feed == nil then true else nil
				agent.prompt_env = facts.prompt_env
				agent.start_irc = facts.start_irc
				agent.steers = if facts.turn_started ~= nil then facts.steers else nil
				agent.task = if facts.turn_started ~= nil then facts.task else nil
				agent.re_question = if facts.turn_started ~= nil then facts.re_question else nil
				agent.omp_session = if type(facts.omp_session) == "string" then facts.omp_session else nil
				agent.forked_from = Contracts.read_forked_from(facts.forked_from)
				agent.guessed = facts.guessed
				agent.lineage = Contracts.read_lineage(facts.lineage)
				-- Your leave or join choice (one kv key per spawned session).
				local choice: Contracts.Report? = nil
				if agent.lineage ~= nil and agent.omp_session ~= nil then
					choice = Contracts.choice(tern.kv.get, agent.omp_session :: string, agent.forked_from)
				end
				agent.reports_to, agent.cancelled = Contracts.reports_to(agent.lineage, choice)
				agent.reason_kind = if facts.reason then facts.reason.kind else nil
				agent.intent_kind = agent.reason_kind
				-- A working turn's open request to you (simul.mid_turn).
				agent.midturn = if type(facts.midturn) == "table" and facts.midturn.kind == "midturn" then facts.midturn else nil
				if type(facts.prompt_from) == "string" then
					agent.prompt_from = facts.prompt_from
				end
			end
		end
	end
	return { schema = turns.schema, at = turns.at, panes = panes, sessions = require("./lib/links").sessions(turns.panes) }
end

-- The fixture's facts by pane, kept while their content stays the same (the
-- fixture builds new tables on each call and stamps each with the time).
local fixture_facts: { [string]: { key: string, facts: Contracts.TurnFacts } } = {}

-- The fixture's transcript facts. In the perf scenario the host's extractor
-- reads synthetic files, so a working agent's `progress` and `tool` come from
-- `turns_v2`.
local function fixture_turns(now: number): Contracts.Turns
	local fresh = fixture.turns(now)
	local real = if fixture.scenario() == "perf" then read_turns() else nil
	local panes: { [string]: Contracts.TurnFacts } = {}
	for key, facts in fresh.panes do
		local host = if real ~= nil then real.panes[key] else nil
		if host ~= nil and facts.progress == nil and facts.tool == nil then
			facts.progress, facts.tool = host.progress, host.tool
		end
		local at = facts.at
		facts.at = 0
		local encoded = tern.json.encode(facts)
		facts.at = at
		local held = fixture_facts[key]
		if held == nil or held.key ~= encoded then
			held = { key = encoded, facts = facts }
			fixture_facts[key] = held
		end
		panes[key] = held.facts
	end
	for key in fixture_facts do
		if panes[key] == nil then
			fixture_facts[key] = nil
		end
	end
	return { schema = Contracts.SCHEMA, at = now, panes = panes }
end

-- The dialog a pane shows (lib/ask.luau `Ask.read_pane`), from the caller's
-- read when it has one. The fixture supplies the dialog surface directly.
local function read_dialog(cx: WindowCx, pane: number, tree: any?): (Ask.Read?, boolean?)
	if fixture.enabled then
		return Ask.read(if tree ~= nil then tree else fixture.verbs.dialog(pane)), nil
	end
	return Ask.read_pane(function(opts: { [string]: any }): any
		return Perf.native(perf, function() return cx.session:surface(pane, opts) end)
	end, tree)
end

-- Read each waiting agent's dialog at every poll. Reuse its slot or dock read
-- from refresh_contexts (false means the pane did not supply a dock).
local function read_dialogs(cx: WindowCx, list: { Agent }, docks: { [number]: any }?): { [number]: Contracts.Dialog }
	local out: { [number]: Contracts.Dialog } = {}
	for _, agent in list do
		if agent.state == "waiting_input" then
			local tree = if docks ~= nil then docks[agent.pane] else nil
			local read = if tree ~= false then read_dialog(cx, agent.pane, tree) else nil
			if read ~= nil then
				out[agent.pane] = Ask.dialog(read)
			end
		end
	end
	return out
end

-- An answer changes the dialog in its pane: omp shows the next question, or
-- a form's pick. The poll would show that only within POLL_MS, so after the
-- answer's events went the pane's dock is read again after each gap below
-- (omp redraws within a frame or two), and the rosters are stored each time
-- the dialog differs from the one the list shows (a list held back by
-- `TIME.write_min_ms` goes out as soon as that allows). The reads go on
-- after the first change: omp may draw an answer's change, or two answers
-- sent back to back, over several frames, and a list that stopped at the
-- first one held a card against an older dialog until the next poll (user,
-- 2026-11-11: "sometimes i toggle a box and it switches back"). While an
-- answer to the pane waits for omp to draw a step (a form's answers in one
-- go: `Cross.waiting`, lib/actions.luau `act_answer`), each read hands the
-- roster's records to it again, and the reads go on. A dialog that is gone
-- (the last answer sent it) is left to the poll of the agent's
-- `agent_state` event. A new answer to the pane starts a new chase, which
-- stops the old one.
function Cross.chase_dialog(pane: number)
	local held = Cross.chased[pane]
	local mine = { at = if held ~= nil then held.at else -math.huge, done = false }
	Cross.chased[pane] = mine
	-- About 2.4 s in all, inside POLL_MS; every 150 ms after that while an
	-- answer waits (it is refused after lib/actions.luau WAIT_S).
	local gaps = { 40, 80, 150, 300, 600, 1200 }
	local step = 1
	local function try(now_cx: WindowCx?)
		if Cross.chased[pane] ~= mine then
			return
		end
		local gone = false
		if now_cx ~= nil then
			local read = read_dialog(now_cx, pane)
			gone = read == nil
			local dialog = if read ~= nil then Ask.dialog(read) else nil
			local shown = dialogs[pane]
			if dialog ~= nil and (shown == nil or tern.json.encode(dialog) ~= tern.json.encode(shown)) then
				local fresh = table.clone(dialogs)
				fresh[pane] = dialog
				dialogs = fresh
				mine.at = tern.now()
				publish_rosters(now_cx)
				if dirty then
					local newest = -math.huge
					for _, written in list_written do
						newest = math.max(newest, written.ms)
					end
					tern.timer(math.max(0, TIME.write_min_ms - (tern.now() - newest)) + 5, function(late_cx: WindowCx?)
						if dirty and late_cx ~= nil then
							dirty = false
							publish_rosters(late_cx)
						end
					end)
				end
			end
			-- The roster whose answer waits for this pane: its records
			-- now (a record that goes starts a new chase of its own).
			local held = Cross.waiting[pane]
			if held ~= nil then
				Cross.waiting[pane] = nil
				pcall(if held.remote then Cross.act_remote else Cross.act_now, now_cx, held.roster)
			end
		end
		if Cross.chased[pane] ~= mine then
			return
		end
		local waiting = Cross.waiting[pane] ~= nil
		if gone and not waiting then
			mine.done = true
			return
		end
		step += 1
		local gap = gaps[step] or (if waiting then 150 else nil)
		if gap ~= nil then
			tern.timer(gap, try)
		else
			mine.done = true
		end
	end
	tern.timer(gaps[1], try)
end

-- The dialogs a poll read from docks it began reading at `read_at`
-- (`tern.now()`), with the dialog a chase stored after that kept for each
-- agent the poll's `list` still has waiting for input: the chase read the
-- dock after an answer, the poll perhaps before (or found none there).
-- Chases that stopped before `read_at` are forgotten.
function Cross.keep_chased(found: { [number]: Contracts.Dialog }, read_at: number, list: { Agent }): { [number]: Contracts.Dialog }
	for pane, held in Cross.chased do
		if held.at > read_at then
			local dialog = dialogs[pane]
			if dialog ~= nil then
				local agent = Model.by_pane(list, pane)
				if agent ~= nil and agent.state == "waiting_input" then
					found[pane] = dialog
				end
			end
		elseif held.done then
			Cross.chased[pane] = nil
		end
	end
	return found
end

-- The other windows' summaries for the note, from the window names a roster
-- probes (`Contracts.WINDOW_NAMES`, no key listing exists): those fresher than
-- `TIME.summary_stale_s`, not this window's own, and none of a window the host
-- half's background look found closed (its summary would stay a minute). `bar`
-- says the window holds the export lease, so the bar shows its queue.
local function read_others(window: string, now: number): { Contracts.Other }
	local holder: string? = nil
	local closed: { [string]: boolean } = {}
	if fixture.enabled then
		holder = fixture.lease_gen()
	else
		local ok_lease, raw_lease = pcall(tern.kv.get, LEASE_KEY)
		local held = if ok_lease then simul.lease(raw_lease) else nil
		holder = if held ~= nil then held.owner else nil
		closed = Cross.closed_windows()
	end
	local out: { Contracts.Other } = {}
	for _, name in Contracts.WINDOW_NAMES do
		if name ~= window and not closed[name] then
			local ok, raw = pcall(tern.kv.get, Contracts.win_key(name))
			if
				ok
				and type(raw) == "table"
				and raw.schema == Contracts.SCHEMA
				and type(raw.gen) == "string"
				and type(raw.at) == "number"
				and now - raw.at <= TIME.summary_stale_s
				and type(raw.needs) == "number"
				and type(raw.working) == "number"
				and type(raw.idle) == "number"
			then
				table.insert(out, {
					window = name,
					needs = raw.needs,
					working = raw.working,
					idle = raw.idle,
					focus_agents = require("./lib/model").read_focus_agents(raw.focus_agents),
					bar = holder ~= nil and raw.gen == holder,
				})
			end
		end
	end
	if fixture.enabled then
		for _, other in fixture.others(now) do
			local known = false
			for _, seen in out do
				known = known or seen.window == other.window
			end
			if not known then
				table.insert(out, other)
			end
		end
	end
	return out
end

-- Session projects

-- Every named session of this window with the directories of its shells and
-- agents: the panes in a tab (a parked one has none), only local ones when
-- Tern can say which are, in tab order. Plugin blocks are left out. `panes`
-- is the poll's `cx.session:panes()` (nil: that read failed).
local function session_rows(cx: WindowCx, locals: { [number]: boolean }?, panes: { PaneInfo }?): { Places.Session }
	if panes == nil then
		error("cannot list the panes", 0)
	end
	local by_tab: { [number]: { string } } = {}
	for _, pane in panes do
		local tab, cwd = pane.tab, pane.cwd
		if
			tab ~= nil
			and (pane.kind == "terminal" or pane.kind == "agent")
			and type(cwd) == "string"
			and cwd ~= ""
			and (locals == nil or locals[pane.pane] == true)
		then
			local cwds = by_tab[tab]
			if cwds == nil then
				cwds = {}
				by_tab[tab] = cwds
			end
			table.insert(cwds, cwd)
		end
	end
	local out: { Places.Session } = {}
	for _, info in Perf.native(perf, function() return cx.session:sessions() end) do
		local cwds: { string } = {}
		for _, tab in info.tabs do
			for _, cwd in by_tab[tab] or {} do
				table.insert(cwds, cwd)
			end
		end
		table.insert(out, { id = info.id, name = info.name, cwds = cwds })
	end
	return out
end

-- The file checks of this machine for lib/places.luau.
local PLACE_IO: Places.Io = {
	home = tern.getenv("HOME"),
	project = function(cwd: string): (string, string?)
		local project, home = project_of(cwd, true)
		return project, home
	end,
	folder = function(dir: string): boolean
		local misses = mount_fs.misses
		local ok, yes = pcall(mount_fs.exists, dir .. "/.")
		-- A remembered folder stays until it is known to be gone.
		return ok and (yes == true or mount_fs.misses ~= misses)
	end,
	repo = has_git,
}

-- Looks at the projects of this window's sessions, at most every
-- TIME.places_s, and stores the memory when it changed. A failed look keeps
-- the last places and logs once.
local function refresh_places(cx: WindowCx, locals: { [number]: boolean }?, now: number, panes: { PaneInfo }?)
	if now - places_at < TIME.places_s then
		return
	end
	if Cross.FolderMove.active_fence() then return end
	places_at = now
	local ok, rows = pcall(session_rows, cx, locals, panes)
	if not ok then
		if not places_warned then
			places_warned = true
			tern.log.warn("simul: cannot list the sessions", plain_error(rows))
		end
		return
	end
	if #rows == 0 then
		return
	end
	local key = Contracts.places_key(cx:window_key())
	local memory = place_memory
	if memory == nil then
		-- A failed read is not an empty memory: nothing is stored over it.
		local read_ok, raw = require("./lib/kv").fresh(tern, key)
		if not read_ok then return end
		local stored = Places.read_memory(raw)
		place_memory_sig = Places.signature(stored)
		memory = stored
	end
	local misses = mount_fs.misses
	local found, kept = Places.derive(rows, memory :: Places.Memory, PLACE_IO)
	places = found
	-- With a checkout whose files are not read yet, look again soon and remember nothing.
	if mount_fs.misses ~= misses then
		places_at = now - TIME.places_s + 1
		return
	end
	place_memory = kept
	local sig = Places.signature(kept)
	if sig ~= place_memory_sig then
		place_memory_sig = sig
		pcall(require("./lib/kv").set, tern, key, Places.memory_value(kept))
	end
end

-- Export

-- Hands the file to the publisher: `queue` is empty when nothing needs the
-- user. Nulls and the empty array are explicit, as the file's readers expect.
-- `window` names the window that writes it, so a marker command of another
-- window can send the jump there (`simul.drawn_marker`).
local function write_export(dir: string, window: string, queue: { simul.Entry }, now: number, active: number?, focus: Contracts.Focus?, elsewhere: number?)
	channel.send(dir, simul.attention_json(simul.attention_file(queue, true, now, active, focus, elsewhere, window), tern.json))
end

-- One step of the export, from a poll or a focus change. Only the window that
-- holds the lease (a record in `tern.kv` that it renews every few seconds)
-- writes `attention.json`, and only when the queue, a state, a deadline, what
-- the user has seen or the active agent changed: the bar computes colors from
-- the deadlines as time passes. A window lists only the agents of its own
-- sessions, so the window with the longest queue takes the lease
-- (`simul.lease_step`). `focused` is the pane this window shows, which the
-- caller reads from Tern rather than from the last poll's list (a second old
-- after a jump); the queue is the last poll's. Every renewal also compares the
-- file with what this window meant to write, which puts right a stale mark that
-- the host half wrote in the moment between two windows.
local function export_step(window: string, now: number, focused: number?)
	local held = simul.lease(tern.kv.get(LEASE_KEY))
	local dir = publish.dir()
	local snapshot = Cross.Focus.current
	local focus = if snapshot ~= nil then snapshot.focus else nil
	local queue = simul.queue_entries(Cross.visible(), now, if snapshot ~= nil then snapshot.spheres else nil)
	local elsewhere: number? = nil
	if snapshot ~= nil then
		-- Filter first: a crew's card can stand for a member in view while
		-- another of its members needs you out of it.
		local hidden = {}
		for _, agent in agents do
			if not Cross.matches(agent.pane) then table.insert(hidden, agent) end
		end
		elsewhere = #simul.cards(simul.attention(hidden, now), agents)
	end
	local step = simul.lease_step(held, OWNER, now, #queue, math.max(listed, #queue))
	if step == "yield" then
		exporting, exported_key = false, nil
		return
	end
	if step ~= "keep" then
		Perf.timed(perf, "set.lease", require("./lib/kv").shared, tern, LEASE_KEY, {
			owner = OWNER, at = now, dir = dir, n = #queue,
			rev = if held ~= nil and held.owner == OWNER then held.rev else nil,
			merged_at = if held ~= nil and held.owner == OWNER then held.merged_at else nil,
			merged_until = if held ~= nil and held.owner == OWNER then held.merged_until else nil,
		})
		if step == "take" then
			-- Read it back: another window may have taken it in the same moment.
			local again = simul.lease(tern.kv.get(LEASE_KEY))
			if again == nil or again.owner ~= OWNER then
				exporting, exported_key = false, nil
				return
			end
			exported_key = nil
		end
	end
	exporting = true
	local active = simul.active(queue, focused)
	local key = simul.queue_key(queue, active, focus, elsewhere)
	if dir ~= exported_dir then
		exported_key = nil
	elseif step ~= "keep" and exported_key == key and simul.file_key(publish.read(dir)) ~= key then
		exported_key = nil
	end
	if key ~= exported_key or now - exported_at >= HEARTBEAT_S then
		exported_key, exported_dir, exported_at = key, dir, now
		write_export(dir, window, queue, now, active, focus, elsewhere)
	end
end

-- Runs one export step. A failure is logged once and never stops the caller:
-- a poll that cannot write the file still counts, toasts and draws, and a jump
-- still moves the focus.
local function export(cx: WindowCx, now: number, focused: number?)
	if fixture.enabled and not fixture.export_ready() then return end
	local exported, failure = pcall(export_step, Contracts.window_name(cx:window_key()), now, focused)
	if not exported and not export_warned then
		export_warned = true
		tern.log.warn("simul export failed", tostring(failure))
	end
end

-- One poll of the fixture: its agents and facts go through the same publish
-- code as a real poll's. It has one safe point (`lib/slice.luau`), before the
-- publish. With `fixture_slow` on, each of its two parts takes 25 ms more, as
-- in a napped app: together over the 50 ms a call may run, each alone under.
local function poll_fixture(cx: WindowCx)
	local slow = tern.kv.get("fixture_slow") == true
	local function busy()
		local began = tern.now()
		while slow and tern.now() - began < 25 do end
	end
	busy()
	load_shared()
	local now = os.time()
	-- As a real poll: an exited agent is history (0.133.0).
	local list: { Agent } = {}
	for _, agent in fixture.agents(now) do
		if agent.state ~= "exited" then table.insert(list, agent) end
	end
	listed = #list
	turns_view = fixture_turns(now)
	Cross.refresh_model_roles(now, turns_view)
	dialogs = read_dialogs(cx, list)
	-- The machine's sessions, as a real poll keeps them, so a worker whose
	-- parent is no session reads as leaderless.
	local attached = attach_turns(list, nil, turns_view)
	if attached ~= nil and turns_view ~= nil then turns_view.sessions = attached.sessions end
	simul.place(list, now, tern.kv.get(Contracts.LINKS_KEY))
	simul.sort(list)
	-- The queue orders cold and unknown caches by the reason each card shows.
	WModel.mark_reasons(list, turns_view, dialogs)
	-- The fixture takes the experimental automatic dismissal as a real poll does.
	local auto = WModel.auto_dismissals(list, turns_view, settings.auto_dismiss)
	if #auto > 0 then
		for _, agent in auto do
			fixture.dismiss(agent.pane, true)
			agent.dismissed, agent.auto_dismissed = true, true
		end
		simul.place(list, now, tern.kv.get(Contracts.LINKS_KEY))
		WModel.mark_reasons(list, turns_view, dialogs)
	end
	Cross.Focus.poll(list, nil, nil, settings.follow_focus == false)
	agents = list
	Cross.listed = true
	-- The fixture's sessions (no real one is read) go through lib/places.luau.
	places = Places.derive(fixture.sessions(), {}, fixture.PLACE_IO)
	-- So does its stand-in for the host half's background look.
	background = read_background(cx:window_key(), now, fixture.background(now))
	Cross.folders()
	others = read_others(Contracts.window_name(cx:window_key()), now)
	cx = (Cross.Slice.check(Cross.slice, cx))
	busy()
	-- The `error` scenario fails the poll as a real one does: nothing is
	-- published, the rosters keep their last list and the toast says why.
	local failure = fixture.error()
	if failure ~= nil then
		error(failure, 0)
	end
	last_error = nil
	export(cx, now, cx.session:focused())
	publish_rosters(cx)
	if tern.kv.get("fixture_stall") == true then
		-- A stall of the app while this hook runs: Tern turns the hook off.
		require("./lib/kv").shared(tern, "fixture_stall", false)
		local stall_at = tern.now()
		while tern.now() - stall_at < 70 do end
	end
end

local function poll(cx: WindowCx)
	if fixture.enabled then
		poll_fixture(cx)
		return
	end

	-- The safe points between the poll's parts (`lib/slice.luau`): a call
	-- that has run Slice.MS ends its part at the next one, and the next call
	-- goes on with its own cx. None sits between the read of `since` and the
	-- writes that follow it, so a dismissal stored in between is never lost.
	local function part(): boolean
		local waited
		cx, waited = Cross.Slice.check(Cross.slice, cx)
		if waited then
			Perf.resume(perf)
		end
		return waited
	end
	Perf.start(perf)
	-- The settings change rarely and `change_setting` reads them before it
	-- writes, so a poll reads them at most every SETTINGS_EVERY_MS.
	local ms = tern.now()
	if ms - Cross.settings_at >= SETTINGS_EVERY_MS then
		Cross.settings_at = ms
		load_shared()
	end
	Perf.mark(perf, "load_shared")
	local infos, panes = pane_infos(cx)
	Perf.mark(perf, "pane_infos")
	local rows = agent_rows(cx, infos)
	listed = #rows
	Perf.mark(perf, "agent_rows")
	part()
	local now = os.time()
	local locals, hosts = local_panes(cx)
	local turns = read_turns()
	Perf.mark(perf, "turns")
	part()
	-- A failed read is not an empty map: the poll then goes on with this VM's
	-- last good times and writes nothing, so no dismissal or snooze is lost.
	local since_read, raw_since = require("./lib/kv").fresh(tern, SINCE_KEY)
	local stored = if since_read then simul.since(raw_since) else Cross.since_good or simul.since(nil)
	local Feed = require("./lib/feed")
	local states: { { pane: number, state: string, focused: boolean, alert: boolean, turn_at: number?, omp_session: string?, omp_session_file: string?, forked_from: { string }?, program: string?, guessed: boolean?, remote: boolean?, cleared_at: number?, unstarted: boolean?, state_since: number?, waits: { string }?, waits_at: number? } } = {}
	for i, item in rows do
		local facts = if turns ~= nil then turns.panes[tostring(item.pane)] else nil
		if locals ~= nil and not locals[item.pane] then facts = require("./lib/remote_window").facts(item.pane, facts) end
		local state = Feed.settle(item.pane, if facts ~= nil then facts.feed else nil, str(item.state), now, stored[tostring(item.pane)])
		if state ~= item.state then
			local updated: any = table.clone(item)
			updated.state = state
			item = updated
			rows[i] = item
		end
		local extra = item :: any
		local session = if facts ~= nil then facts.omp_session else nil
		-- An exact file alone can retire an older idle turn. It cannot
		-- distinguish a resume from a new session for a dismissal, or
		-- date a reply that only just named its session. Wait for the read.
		if session ~= nil and facts ~= nil and facts.feed == nil and facts.turn_at == nil
			and facts.turn_started == nil and facts.cleared == nil and not facts.guessed then
			local previous = stored[tostring(item.pane)]
			if previous ~= nil and previous.session ~= nil and previous.session ~= session
				and (previous.dismissed or previous.state ~= "idle" or previous.at >= facts.at) then
				session = nil
			end
		end
		table.insert(states, { pane = item.pane, state = str(item.state) or "unknown", focused = extra.focused == true, alert = extra.alert == true, turn_at = if facts ~= nil then facts.turn_at else nil,
			omp_session = session, omp_session_file = str(extra.omp_session_file), forked_from = if facts ~= nil then facts.forked_from else nil,
			guessed = if facts ~= nil then facts.guessed else nil,
			cleared_at = if facts ~= nil then Feed.cleared_at(facts) else nil,
			remote = locals ~= nil and not locals[item.pane],
			unstarted = if Feed.unstarted(item.pane) then true else nil,
			state_since = if facts ~= nil then Feed.state_since(facts.feed, str(item.state) or "unknown", now) else nil,
			waits = Feed.waits(facts, now), waits_at = if facts ~= nil and type(facts.feed) == "table" then facts.feed.updated_at else nil,
			program = if str(item.command) ~= nil then simul.program(str(item.command)) else pane_program(infos[item.pane]) or simul.program(str(extra.program)) })
	end
	if prev == nil and since_read then
		prev = simul.stored_states(stored)
	end
	-- `held`: the daemon's panes, whose spells stay. `away`: the same while
	-- this window shows none of them; an empty list then says nothing about
	-- its agents.
	local ok_daemon, raw_daemon = pcall(tern.kv.get, require("./lib/daemon_panes").KEY)
	local watched, away, held = require("./lib/daemon_panes").look(watching, ok_daemon, raw_daemon, infos, now)
	local times, changed = simul.track(stored, states, now, watched, held, away ~= nil)
	-- What you did on a parked card while Tern did not list its pane.
	local taken: { [number]: number } = {}
	if since_read then
		local Background = require("./lib/background")
		local ok_done, done = pcall(tern.kv.get, Background.DONE_KEY)
		local marked
		times, marked, taken = Background.take_marks(times, states, if ok_done then done else nil)
		changed = changed or marked
	end
	if since_read or Cross.since_good ~= nil then
		Cross.since_good = times
	end
	changed = changed and since_read
	local ok_restarts, raw_restarts = false, nil :: any
	if since_read then ok_restarts, raw_restarts = pcall(tern.kv.get, RESTARTS_KEY) end
	local pending_restarts = simul.restarts(if ok_restarts then raw_restarts else nil)
	if next(pending_restarts) ~= nil then
		local settled, left, moved = simul.settle_restarts(times, pending_restarts, now, RESTART_SETTLE_S, RESTART_GRACE_S)
		if moved then
			times, changed = settled, true
			Cross.since_good = times
			Perf.timed(perf, "set.restarts", require("./lib/kv").shared, tern, RESTARTS_KEY, left)
		end
	end
	if changed then
		Perf.timed(perf, "set.since", require("./lib/kv").shared, tern, SINCE_KEY, times)
	end
	-- Only once `since` holds them.
	if next(taken) ~= nil then
		local Background = require("./lib/background")
		pcall(Cross.change, Background.DONE_KEY, function(raw)
			for pane, at in taken do
				raw = Background.unmark_done(raw, pane, now, at)
			end
			return raw
		end)
	end
	Perf.mark(perf, "since")
	-- From here on the poll only reads `times`. A wait at a safe point can let
	-- a dismissal or a finished turn into the stored `since`: `waited` makes
	-- the poll read it again before it binds and stores.
	local waited = part()

	local list: { Agent } = {}
	local parked, parked_ids, parked_in_tab = parked_agents(cx, rows, times, locals)
	for i, item in rows do
		local entry = times[tostring(item.pane)]
		local agent = make_agent(cx, item, locals, entry.at, entry.from, entry.looked, hosts)
		-- A row with no command (an omp whose surface Tern lost, or one a shell
		-- line started: `cd /work && omp`) takes its pane's program.
		if str(item.command) == nil then
			agent.program = pane_program(infos[item.pane]) or agent.program
		end
		agent.read = entry.read
		agent.waits, agent.waits_at = states[i].waits, states[i].waits_at
		agent.dismissed = entry.dismissed
		agent.dismissed_at = entry.dismissed_at
		agent.dismissed_alert = entry.dismissed_alert
		agent.auto_dismissed = entry.auto
		agent.woke = entry.woke
		agent.snoozed = entry.snoozed
		agent.snooze_alert = entry.snooze_alert
		agent.snoozed_at = entry.snoozed_at
		agent.snooze_group, agent.snooze_panes, agent.woke_group = entry.snooze_group, entry.snooze_panes, entry.woke_group
		agent.request_dismissed, agent.request_read = entry.request_dismissed, entry.request_read
		agent.from_at = entry.from_at
		agent.guess_after = entry.guess_after
		agent.restarted = entry.restarted
		agent.turn = entry.turn
		agent.alerted = entry.alerted
		agent.alert = simul.spell_alert(entry, agent.alert)
		agent.result = entry.result
		-- omp works on this idle agent's /handoff (when it was sent): the
		-- working lane, real state kept.
		agent.handing_off = if agent.state == "idle" then require("./lib/handoffs").running(item.pane) else nil
		-- A listed pane in no tab: parked, unless it waits for input, which still
		-- toasts and queues (its card brings it back all the same). It sits in
		-- the lane of Tern's state (0.133.0), kept as `parked_state`, so a
		-- finished turn queues it too; no verb reaches it until it is back.
		agent.parked = if parked_ids[item.pane] then true else nil
		-- A working agent that asks you to act outside the chat (an open
		-- mid-turn request you have not dismissed, simul.mid_turn) needs you
		-- as a wait for input does: it keeps its state, marked parked.
		local turn_facts = if turns ~= nil then turns.panes[tostring(item.pane)] else nil
		local request = if type(turn_facts) == "table" and type(turn_facts.midturn) == "table" then turn_facts.midturn else nil
		local asking = agent.state == "working" and request ~= nil and request.kind == "midturn" and request.at ~= agent.request_dismissed
		if agent.parked and agent.state ~= "waiting_input" and agent.state ~= "exited" and not asking then
			agent.parked_state = agent.state
			agent.state = "parked"
		end
		-- An exited agent is history (0.133.0): Tern closes its pane, and its
		-- session shows as a past session in the projects view.
		if agent.state ~= "exited" then
			table.insert(list, agent)
		end
		-- `make_agent` may read the agent's pane: a safe point per agent.
		if part() then
			waited = true
		end
	end
	for _, agent in parked do
		table.insert(list, agent)
	end
	simul.sort(list)
	Perf.mark(perf, "agents")
	if part() then
		waited = true
	end
	-- What the views read stays local until the list is done, so a command
	-- that runs while the poll waits sees the last poll's set, all of a piece.
	local view = attach_turns(list, locals, turns)
	-- A dialog an answer's chase stores after this stays (`Cross.keep_chased`).
	local docks_at = tern.now()
	Cross.Hibernate.attach(tern, cx, list, locals)
	require("./lib/cut_off").attach(tern, cx, list)
	local docks = refresh_contexts(cx, list, view)
	mark_undrawn(list, locals, now)
	Perf.mark(perf, "contexts")
	if part() then
		waited = true
	end
	attach_cache(list, locals)
	attach_versions(list, locals)
	Cross.refresh_model_roles(os.time(), view)
	Perf.mark(perf, "cache")
	if part() then
		waited = true
	end
	local found = read_dialogs(cx, list, docks)
	Perf.mark(perf, "dialogs")
	if part() then
		waited = true
	end
	-- After a safe point, take dismissals and finished turns from fresh state.
	-- A card built before another window stored the pane's exit acts on the
	-- spell the exit holds (`simul.acted`).
	-- An unlisted agent takes a dismissal or snooze another window keeps in
	-- `since` at every poll, unless its own done mark is newer, or a turn
	-- ended after it (`needs`, with lib/background.luau's 2 s of slack).
	local current = times
	if waited then
		local ok, raw = require("./lib/kv").fresh(tern, SINCE_KEY)
		if ok then current = simul.since(raw) end
	end
	for _, agent in list do
		if waited or agent.unlisted then
			local entry = current[tostring(agent.pane)]
			if entry ~= nil and agent.state ~= "exited" then
				entry = simul.acted(entry)
			end
			if entry ~= nil and (not agent.unlisted or (entry.dismissed == true and (entry.dismissed_at or 0) >= (agent.dismissed_at or 0)
				and not (agent.from == "working" and agent.since > (entry.dismissed_at or 0) + 2))) then
				-- A parked read already checked the host's turn and session.
				if not agent.unlisted or (entry.read and entry.parked_read_turn == nil) then agent.read = entry.read end
				agent.dismissed = entry.dismissed
				agent.dismissed_at = entry.dismissed_at
				agent.dismissed_alert = entry.dismissed_alert
				agent.auto_dismissed = entry.auto
				agent.woke = entry.woke
				agent.snoozed = entry.snoozed
				agent.snooze_alert = entry.snooze_alert
				agent.snoozed_at = entry.snoozed_at
				agent.snooze_group, agent.snooze_panes, agent.woke_group = entry.snooze_group, entry.snooze_panes, entry.woke_group
				agent.request_dismissed, agent.request_read = entry.request_dismissed, entry.request_read
				agent.result = entry.result
			end
		end
	end
	simul.place(list, now, tern.kv.get(Contracts.LINKS_KEY))
	-- The transcript may have moved a start back (`simul.state_began`).
	simul.sort(list)
	if away == nil or #rows > 0 then report_omp(cx:window_key(), list, locals) end
	-- The queue orders cold and unknown caches by the reason each card shows.
	WModel.mark_reasons(list, view, found)
	-- Experimental (the `auto_dismiss` setting): a finished turn the judge reads
	-- as a report leaves the queue now, as a dismissal does, with no safe point
	-- since `current` was read above, so no other window's dismissal is lost.
	-- Only the spell the agent was built from goes: when another window stored
	-- a new one while this poll waited, `simul.dismiss` leaves it alone.
	-- Tern's own alert stays: clearing it passes the focus through the pane.
	local auto = WModel.auto_dismissals(list, view, settings.auto_dismiss)
	if #auto > 0 and since_read then
		-- The dismissal keeps the alert setting: read it fresh, as another
		-- window may have changed it since this one last read the settings.
		load_shared()
		local dismissed: { Agent } = {}
		-- A failed read or write leaves them in the queue for the next poll.
		local ok = pcall(Perf.timed, perf, "set.since", Cross.change_since, function(stored)
			for _, agent in auto do
				local built = times[tostring(agent.pane)]
				local marked = simul.dismiss(stored, agent.pane, true, built or { state = "", at = -1 }, nil, settings.snooze_alert)
				if marked ~= stored then
					stored = marked
					table.insert(dismissed, agent)
				end
			end
			return stored
		end)
		if ok and #dismissed > 0 then
			for _, agent in dismissed do
				agent.dismissed, agent.dismissed_at, agent.dismissed_alert, agent.auto_dismissed = true, os.time(), settings.snooze_alert, true
			end
			simul.place(list, now, tern.kv.get(Contracts.LINKS_KEY))
			WModel.mark_reasons(list, view, found)
		end
	end
	-- The host's parked registry names local panes, including those absent
	-- from this window's pane list. Keep their main-checkout anchors too.
	if locals ~= nil then
		for pane in parked_ids do locals[pane] = true end
	end
	Cross.Focus.poll(list, nil, locals, settings.follow_focus == false, function(agent: Agent): { string }?
		return require("./lib/remote_spheres").names(agent.pane, agent.cwd)
	end)
	agents = list
	Cross.parked_in_tab = parked_in_tab
	Cross.listed = true
	turns_view = view
	dialogs = Cross.keep_chased(found, docks_at, list)
	-- Read with no safe point before it is set: a bring or close that ends
	-- while the poll waits takes its row out of `background` (`background_done`).
	local ok_background, raw_background = pcall(tern.kv.get, BACKGROUND_KEY)
	background = read_background(cx:window_key(), now, if ok_background then raw_background else nil)
	refresh_places(cx, locals, now, panes)
	Cross.folders()
	Perf.mark(perf, "queue")
	part()

	if prev ~= nil then
		-- A finished turn is not here: its event announces it. The waits Tern
		-- already alerted are left out too: its banner and bell say them.
		local waiting = simul.newly_waiting(prev, list)
		if #waiting > 0 then
			announce("waiting", waiting)
		end
	end
	-- A working agent that newly asks you to act outside the chat sounds as
	-- a wait does: Tern raises no alert for it.
	local asking = simul.asking(list)
	if Cross.asking ~= nil then
		local due = simul.newly_asking(Cross.asking, asking, list)
		if #due > 0 then
			announce("asking", due)
		end
	end
	Cross.asking = asking
	local seen: { [number]: string } = {}
	local alive: { [number]: boolean } = {}
	local focused_agent: number? = nil
	for _, agent in list do
		seen[agent.pane] = agent.state
		if agent.state ~= "exited" then
			alive[agent.pane] = true
		end
		if agent.focused then
			focused_agent = agent.pane
		end
	end
	prev = seen
	-- A poll for which Tern lists no agent says nothing about the history: after
	-- a relaunch it polls a window before it has joined its daemon. The parked
	-- agents it adds from kv do not count. The daemon's agents stay in it while
	-- the window lists only others.
	for pane in away or {} do
		alive[pane] = true
	end
	require("./lib/bare_omp").keep(alive)
	if #rows > 0 then
		recent = simul.remember(recent, focused_agent, alive, RECENT_KEEP)
	end
	-- Jumps change `back` between polls; the next poll stores it.
	local history = tern.json.encode({ recent = recent, back = back or tern.json.null })
	if history ~= history_sent then
		history_sent = history
		pcall(Perf.timed, perf, "set.history", require("./lib/kv").shared, tern, HISTORY_KEY, { recent = recent, back = back or tern.json.null })
	end
	Perf.mark(perf, "states")
	if part() then
		now = os.time()
	end
	export(cx, now, cx.session:focused())
	Perf.mark(perf, "export")
	if part() then
		now = os.time()
	end
	-- The other windows' summaries feed only the note (stale after a minute).
	if tern.now() - Cross.others_at >= OTHERS_EVERY_MS then
		Cross.others_at = tern.now()
		others = read_others(Contracts.window_name(cx:window_key()), now)
	end
	last_error = nil
	publish_rosters(cx, nil, hosts)
	Perf.mark(perf, "publish")
end

-- The timer can serve both a continuation and a request for fresh rows.
-- Only the start of a new run consumes the shortest requested gap.
local soon: { at: number?, gen: number, gap: number? } = { at = nil, gen = 0, gap = nil }

-- Polls. A poll is a run of `lib/slice.luau`: when one call cannot finish it
-- (in App Nap a call runs about four times slower), it waits at a safe point
-- and goes on in the next call, which `Cross.poll_soon` makes at once; a
-- driver's beat or a command that comes first goes on with it instead, and no
-- new poll starts until it ends. A failure is logged and toasted once when a
-- run of failures starts (`simul.episode`); the retries are silent until a
-- poll succeeds, and a later failure toasts again. The rosters keep their last
-- good list and show no sync state: nothing is published while polls fail, so
-- the list goes stale and the roster refuses actions until a poll works again.
local function safe_poll(cx: WindowCx)
	local Slice = Cross.Slice
	local started, native = tern.now(), perf.native
	if not Slice.waiting(Cross.slice) then
		last_poll = started
		soon.gap = nil
	end
	-- `cb.step`, `cb.prefs` and `cb.runs` (with `.lua`) split a call's time.
	local status, err = Perf.call(perf, "step", Slice.step, Cross.slice, cx, poll)
	if status == "busy" then
		return
	end
	-- Tern's alert settings for Settings › Alerts (lib/tern_prefs.luau).
	Perf.call(perf, "prefs", pcall, require("./lib/tern_prefs").publish, cx, tern, os.time())
	local took = tern.now() - started
	Perf.add(perf, "poll", took)
	-- A call past 50 ms of Lua (500 ms with native calls) pauses its hook: the
	-- 10-minute summary says how close each call of a poll comes; a call of
	-- Perf.SLOW_MS or more, or with Perf.SLOW_LUA_MS of Lua, also says at once
	-- where its time went.
	local slow = Perf.slow(perf, took, took - (perf.native - native))
	if slow ~= nil then
		tern.log.warn("simul poll slow", slow)
	end
	if status == "waiting" then
		Cross.poll_soon()
		return
	end
	-- A driver or command can finish the run before its timer fires. Retire
	-- that timer, then honor any event that came after the run began.
	if soon.at ~= nil then
		soon.gen += 1
		soon.at = nil
	end
	if soon.gap ~= nil then Cross.poll_soon(soon.gap) end
	if Cross.slice.calls > 1 then
		Perf.add(perf, "poll.calls", Cross.slice.calls)
	end
	-- The runs Simul started (lib/runs.luau): their panes' states and URLs.
	local ok_runs, err_runs = Perf.call(perf, "runs", pcall, require("./lib/runs").tick, cx)
	if not ok_runs then tern.log.warn("simul runs", tostring(err_runs)) end
	local ok = status == "done"
	local open, begins = simul.episode(outage_open, not ok)
	outage_open = open
	if ok then
		return
	end
	local raw = tostring(err)
	tern.log.warn("simul poll failed", raw)
	-- Drop the "path:line: " prefix Luau puts on runtime errors.
	local message = plain_error(err)
	last_error = message
	-- Every window polls and fails alike: the one that wins the claim toasts.
	if begins and claim(0, "refresh", os.time()) then
		cx:toast("error", "Simul refresh failed", message)
	end
end

-- Three drivers of different hook kinds poll in a relay (see
-- `simul.may_poll`): the timer, then the sleep loop, then the watch loop, a
-- `sleep` child every WATCH_S seconds whose end runs a process callback. Each
-- one beats on every call, which takes no time in the UI; only the one whose
-- turn it is polls, so a stall that pauses the poller's hook leaves the
-- others on, and the next one polls as soon as Tern reports the pause
-- (`Cross.paused`). Tern's events poll in between (`Cross.poll_soon`), and a poll
-- from any source makes the drivers' next one wait POLL_MS. Commands poll
-- first when the list is older than FRESH_MS, so a jump acts on a fresh list.
local function poll_due(ms: number): boolean
	return tern.now() - last_poll >= ms
end

local function poll_if_due(cx: WindowCx?)
	if cx and poll_due(FRESH_MS) then
		safe_poll(cx)
	end
end

-- The watch loop takes over once Tern has paused the other two, or after
-- TAKEOVER_MS (2 minutes) of silence of them, so a beat a minute is enough:
-- each one is a process spawn.
local WATCH_S = 60
local WATCH_ARGV = { "/bin/sleep", tostring(WATCH_S) }
local WATCH_OPTS = { timeout_ms = (WATCH_S + 5) * 1000 }
-- The sleep loop's pace: it beats, watches the chains, flushes the timings,
-- and acts on the outboxes while the timer hook is paused.
local SLEEP_MS = 1000
-- No poll for this long: no driver polls.
local STALLED_MS = 3 * POLL_MS
local watch = { after = if tern.runtime.os == "windows" then math.huge else 0, warned = false }

local DRIVERS = { "the timer", "the sleep loop", "the watch loop" }
-- A gap this long in a driver's beats breaks its run.
local DRIVER_GAPS = { 3 * POLL_MS, 3 * SLEEP_MS, 3 * WATCH_S * 1000 }
local beats: { [number]: simul.Beat } = {}
-- The driver that polled last, for the log line when another takes over.
local poller = 1

local function drive(rank: number, cx: WindowCx?)
	local now = tern.now()
	beats[rank] = simul.beat(beats[rank], now, DRIVER_GAPS[rank])
	-- A poll that waits for its next call goes on at once, whichever driver
	-- beats (`safe_poll`).
	if cx ~= nil and Cross.Slice.waiting(Cross.slice) then
		safe_poll(cx)
		return
	end
	-- A third of POLL_MS of slack: a poll an event ran in between delays the
	-- next periodic one by at most one beat, not two.
	if cx == nil or not poll_due(POLL_MS - 1000) or not simul.may_poll(beats, rank, now, simul.TAKEOVER_MS, Cross.paused) then
		return
	end
	if rank ~= poller then
		tern.log.warn("simul polls from " .. DRIVERS[rank], "after " .. DRIVERS[poller])
		poller = rank
	end
	safe_poll(cx)
end

-- Arm each timer before doing the work. Tern holds due callbacks while
-- their hook is paused, including callbacks from the same round as a trip.
-- Older clients could lose a callback instead. The watchdog replaces a
-- silent chain; its old generation then stops at its next call.
local chain_gens: { [string]: number } = {}
local chain_beats: { [string]: number } = {}
local CHAIN_STALL_MS = 3 * POLL_MS

local function start_chain(name: string, first_ms: number, every_ms: number, step: (cx: WindowCx?) -> ())
	local gen = (chain_gens[name] or 0) + 1
	chain_gens[name] = gen
	chain_beats[name] = tern.now()
	local function loop(cx: WindowCx?)
		if chain_gens[name] ~= gen then
			return
		end
		tern.timer(every_ms, loop)
		chain_beats[name] = tern.now()
		Perf.call(perf, name, step, cx)
	end
	tern.timer(first_ms, loop)
end

-- The action pass, which the sleep loop runs while Tern has the timer hook
-- paused (`Cross.paused.timer`: a pause lasts 5 s, doubling up to 5 min, and a
-- reply must not wait it out); and the start of the chains. Both are defined
-- with the action loop below.
local act_step: (cx: WindowCx?) -> ()
local start_chains: () -> ()

-- The watchdog: a chain silent this long while the timer hook runs has
-- stopped, and the chains start again.
local function check_chains()
	if Cross.paused.timer ~= nil then
		return
	end
	local now = tern.now()
	for name, beat in chain_beats do
		if now - beat > CHAIN_STALL_MS then
			tern.log.warn("simul: a timer chain stopped; starting it again", name)
			start_chains()
			return
		end
	end
end

local function poll_step(cx: WindowCx?)
	drive(1, cx)
end

local function watch_loop(result: ProcessResult?, cx: WindowCx?)
	-- A live child owns the next beat. If it could not start, the sleep
	-- loop tries again at the normal pace, not on every one-second beat.
	watch.after = math.huge
	local started, err
	if result ~= nil and result.status ~= 0 and not result.timed_out then
		started, err = false, result.stderr
	else
		started, err = pcall(tern.process.run, WATCH_ARGV, WATCH_OPTS, watch_loop)
	end
	if not started then
		watch.after = tern.now() + WATCH_S * 1000
		if not watch.warned then
			watch.warned = true
			tern.log.warn("simul: cannot run the watch loop", tostring(err))
		end
	end
	Perf.call(perf, "watch", drive, 3, cx)
	check_chains()
end

-- While Tern has the timer hook paused, the sleep loop's beat, and the poll
-- it may run, get an `await` call of their own: a poll and the action pass in
-- one call can run past the 50 ms that each fits in alone.
function Cross.sleep_drive(_: nil, _err: string?, cx: WindowCx?)
	Perf.call(perf, "sleep", drive, 2, cx)
end

function Cross.move_tick(_: nil, _err: string?, cx: WindowCx?)
	if cx == nil then return end
	Perf.call(perf, "sleep.move", Cross.MoveWindow.tick, cx, function(_owner: WindowCx, memory: Places.Memory)
		place_memory = memory
		place_memory_sig = Places.signature(memory)
		places_at = 0
	end)
end

-- The sleep loop also starts the watch loop, at its first call: a process
-- spawn at load counts against the 500 ms a window load gets.
local function sleep_loop(_: nil, _err: string?, cx: WindowCx?)
	require("./lib/step").next(tern.sleep(SLEEP_MS), sleep_loop)
	-- The move tick gets an `await` call of its own: at p90 30 ms beside a
	-- drive of up to 48 ms, one call ran past Tern's 50 ms (tern.log,
	-- 2026-12-15 perf lines: sleep.move max 55 ms).
	if cx ~= nil then require("./lib/step").next(tern.sleep(0), Cross.move_tick) end
	if Cross.paused.timer ~= nil then
		require("./lib/step").next(tern.sleep(0), Cross.sleep_drive)
		Perf.call(perf, "sleep.act", act_step, cx)
	else
		Perf.call(perf, "sleep", drive, 2, cx)
		check_chains()
	end
	if tern.now() >= watch.after then watch_loop(nil, nil) end
	-- A kv write that the other process's write undid goes out again (lib/kv.luau).
	local ok_kv, wrote = pcall(require("./lib/kv").check, tern)
	if ok_kv and #wrote > 0 then
		tern.log.warn("simul: a kv write was lost; written again", table.concat(wrote, ", "))
	end
	local line = Perf.flush(perf)
	if line ~= nil then
		tern.log.warn("simul perf (ms p50/p90/max, 10 min)", line)
	end
end

-- A first answer from a checkout (lib/mount_fs.luau) can name a card's project.
mount_fs.news = function() Cross.poll_soon(0) end

-- Events share one poll at least `gap_ms` after the last start (0: now).
-- A continuation (nil) goes at once without asking for a new poll. On older
-- clients a lost callback must not block another event for more than 5 s.
function Cross.poll_soon(gap_ms: number?)
	if gap_ms ~= nil and (soon.gap == nil or gap_ms < soon.gap) then
		soon.gap = gap_ms
	end
	local now = tern.now()
	local at = if gap_ms == nil or Cross.Slice.waiting(Cross.slice) then now else math.max(now, last_poll + (soon.gap or 0))
	if soon.at ~= nil and soon.at <= at and now - soon.at < 5000 then
		return
	end
	soon.gen += 1
	soon.at = at
	local gen = soon.gen
	tern.timer(at - now, function(now_cx: WindowCx?)
		if soon.gen ~= gen then
			return
		end
		soon.at = nil
		if now_cx ~= nil then
			Perf.call(perf, "event", safe_poll, now_cx)
		end
	end)
end

-- Panes, tabs, titles, directories and commands change the list: a poll, at
-- most one per EVENT_GAP_MS. A registered roster whose pane closed is
-- reported to the block (lib/registry.luau): its host half may never list the
-- block's pane, so this report is how the roster leaves `roster_blocks`.
for _, name in { "pane_created", "pane_closed", "tab_created", "tab_closed", "title", "cwd", "command_started", "command_finished" } do
	tern.on(name, function(ev: any, cx: WindowCx)
		if name == "pane_closed" and cx ~= nil and type(ev) == "table" and type(ev.pane) == "number" then
			pcall(function()
				local Notes = require("./lib/notes")
				Notes.clear(cx, ev.pane)
				Notes.rewind(cx, ev.pane, nil, tern)
				if table.find(roster_blocks(true), ev.pane) ~= nil and cx.session:pane(ev.pane) == nil then
					require("./lib/registry").report(tern, cx:window_key(), ev.pane, os.time())
				end
			end)
		end
		Cross.poll_soon(EVENT_GAP_MS)
	end)
end

-- A focus change is exported at once, outside the pace above: `active` names
-- the agent you are on, and the bar would wait up to POLL_MS for the next
-- poll. The export runs on the last poll's queue, writing only when something
-- changed, and touches no UI. Only while no driver polls does the event poll
-- instead, which exports the new focus itself. Never both in one call: a poll
-- can take most of the 50 ms a hook gets. Before the first poll there is no
-- queue to export. The export names the pane focused now, not the event's:
-- a callback can move the focus several times before Tern sends the events.
tern.on("focus", function(_ev: FocusEvent, cx: WindowCx)
	local focused = cx.session:focused()
	if tern.now() - last_poll >= STALLED_MS then
		safe_poll(cx)
	elseif prev ~= nil then
		export(cx, os.time(), focused)
	end
end)

-- The agent states change in Tern as soon as an agent starts waiting or ends
-- a turn. One poll runs at once, so the sound, the counts and the export need
-- not wait for the next periodic poll. The poll's own comparison with the last
-- state still decides every sound, so the event never sounds. Events that come
-- while a poll is scheduled share it.
tern.on("agent_state", function(ev: AgentStateEvent, cx: WindowCx)
	local Notes = require("./lib/notes")
	if ev.new == "working" or ev.new == "exited" then
		Notes.clear(cx, ev.pane)
	end
	Cross.poll_soon(0)
end)

-- Shows `pane`, and remembers where it left from for "Jump back": its host, its
-- session, then the pane.
local function reveal(cx: WindowCx, pane: number, session: number?)
	if fixture.enabled then cx:toast("info", "Stub agent", "No real pane or omp process is opened."); return end
	local from = cx.session:focused()
	local from_session = cx.sessions:current().id
	if Jump.switch_to(cx, pane, session) then
		cx.layout:focus(pane)
		-- Export the move at once as well, so the bar outlines the agent you are
		-- on now. When Tern applies the focus only after this hook returns, the
		-- focus event exports it then.
		if prev ~= nil then
			export(cx, os.time(), cx.session:focused())
		end
	else
		tern.log.warn("simul: cannot switch to the agent's session", string.format("pane %d session %s", pane, tostring(session)))
		cx.layout:focus(pane)
	end
	-- Record the move at once, so "Previous agent" right after a jump goes
	-- back even before the next poll sees the new focus.
	local alive: { [number]: boolean } = {}
	for _, agent in agents do
		alive[agent.pane] = true
		if agent.pane == pane then require("./lib/notes").jump(tern, agent) end
	end
	recent = simul.remember(simul.remember(recent, from, alive, RECENT_KEEP), pane, alive, RECENT_KEEP)
	if from ~= nil and from ~= pane then
		back = { pane = from, session = from_session }
	end
end

-- Closes the canvases earlier versions of Simul opened for the roster:
-- the roster block replaces them. True when there was one.
local function close_old_canvases(cx: WindowCx): boolean
	local found = false
	local ok, list = pcall(function()
		return cx.canvas:list()
	end)
	if not ok then
		return false
	end
	for _, canvas in list do
		if canvas.owner == ID then
			found = true
			pcall(function()
				cx.layout:close(canvas.pane)
			end)
		end
	end
	return found
end

-- Opens a new roster block in a new tab of the current session. Returns its
-- pane, nil when Tern did not open it.
local function open_roster(cx: WindowCx): number?
	local from = cx.session:focused()
	local from_session = cx.sessions:current().id
	local pane = cx:new_block(ROSTER_KIND, nil, "tab")
	if pane == nil then
		cx:toast("error", "Simul could not open", "Run tern plugin list to see why.")
		return nil
	end
	pcall(publish_rosters, cx, pane)
	if from ~= nil and from ~= pane then
		back = { pane = from, session = from_session }
	end
	return pane
end

-- Brings a pane in no tab back as the last tab of the current session, and
-- shows it. It tries Tern's ways in order: move it to a new tab (a pane parked
-- in this window), deal it into the current tab and give it a tab of its own,
-- then deal it into a new tab through `arrange`. When none works it raises, the
-- roster's notice says so, and the log keeps each of Tern's answers. Seen
-- 2026-10-31: Tern listed two of the user's panes in no tab and refused to move
-- them ("unknown block/session, sole block already there, or another host"). A
-- sandbox gets that answer for a pane that another window parked, then "block
-- is not parked" from unpark and "unknown block" from arrange: no window API
-- reaches such a pane. Its close still works: it goes through `tern close`
-- (CLOSE_SCRIPT), and the notice says so.
local function bring_back(cx: WindowCx, pane: number): boolean
	-- A pane this window already holds in a tab (see `parked_agents`) only
	-- needs showing: Tern refuses to move it ("sole block already there").
	local read, info = pcall(function()
		return cx.session:pane(pane)
	end)
	if read and simul.in_tab(info) then
		reveal(cx, pane)
		return true
	end
	local session = cx.sessions:current().id
	local function worked(how: string, fn: () -> (any, any)): boolean
		local ok, result, err = pcall(fn)
		if ok and result ~= nil and result ~= false then
			return true
		end
		tern.log.warn("simul: bring back", how, tostring(pane), tostring(if ok then err else result))
		return false
	end
	local function to_tab(): boolean
		return worked("move", function()
			return cx.layout:move_to_new_tab(pane, session)
		end)
	end
	local moved = to_tab()
	if not moved and worked("unpark", function()
		return cx.layout:unpark(pane, { focus = false })
	end) then
		-- Dealt beside the focused block: it is back even if it keeps that place.
		to_tab()
		moved = true
	end
	if not moved then
		moved = worked("place in tab", function()
			return cx.layout:arrange({ session = session, tabs = { { blocks = { pane } } }, rest = "keep" })
		end)
	end
	if not moved then
		-- Short: the dock's notice gives way to the key hints on a narrow window.
		error("out of reach · x closes it", 0)
	end
	unparked[pane] = os.time()
	reveal(cx, pane)
	return true
end

-- Goes to the `i`th open roster (see `roster_blocks`), or opens a new one when
-- none is left. A parked roster (no tab, still running: closing its tab or
-- session can leave it so) comes back as the last tab of the current session;
-- one that cannot is closed and the next is tried.
local function show_roster(cx: WindowCx, open: { number }, i: number): number?
	local pane = open[i]
	if pane == nil then
		return open_roster(cx)
	end
	local info = cx.session:pane(pane)
	if info == nil then
		return show_roster(cx, open, i + 1)
	end
	if info.parked == true then
		local tab, err = cx.layout:move_to_new_tab(pane, cx.sessions:current().id)
		if tab == nil then
			tern.log.warn("simul: cannot bring back the parked roster", tostring(err))
			cx.layout:close(pane)
			return show_roster(cx, open, i + 1)
		end
	else
		-- The roster always has a tab of its own: one that shares a split moves out first.
		local layout = if info.tab then cx.session:layout(info.tab) else nil
		if layout and layout.root.pane ~= pane then
			local tab, err = cx.layout:move_to_new_tab(pane)
			if tab == nil then
				tern.log.warn("simul: cannot give the roster its own tab", tostring(err))
			end
		end
	end
	reveal(cx, pane)
	return pane
end

-- Opens a roster block, or goes to the one already open in any session.
-- Returns the roster's pane, nil when none could open.
local function show(cx: WindowCx): number?
	poll_if_due(cx)
	close_old_canvases(cx)
	return show_roster(cx, roster_blocks(), 1)
end

-- Asks every roster block to open its settings sheet. The sheet lives in the
-- block (`roster.luau`), which opens it when `settings_open.at` differs from
-- the value it saw at its start; `tern.now()` differs on each run.
local function request_settings()
	require("./lib/kv").shared(tern, "settings_open", { at = tern.now() })
end

-- Focuses the next agent in `state`, or toasts `none` when there is none.
local function jump(cx: WindowCx, state: string, none: string)
	poll_if_due(cx)
	local target = simul.next_agent(Cross.visible(), state, cx.session:focused())
	if target == nil then
		cx:toast("info", none)
		return
	end
	reveal(cx, target.pane, target.session)
end

-- Focuses the agent that needs the user next in queue order (see
-- `simul.attention`), cycling from the focused pane. Toasts "All agents clear"
-- when none does. A failed poll toasts its own error and leaves the jump
-- undone: the list is stale then, and "clear" would be a guess.
local function jump_attention(cx: WindowCx)
	poll_if_due(cx)
	if last_error then
		return
	end
	local focused = cx.session:focused()
	local target = simul.next_attention(Cross.visible(), focused, os.time())
	if target == nil then
		cx:toast("success", "All agents clear")
		return
	end
	if target.pane == focused then
		cx:toast("info", target.name .. " is the only agent that needs you")
		return
	end
	reveal(cx, target.pane, target.session)
end

-- A new Simul on its way to replace an old one (lib/omp_card.luau) is called off.
tern.on("unload", function(cx: WindowCx)
	require("./lib/omp_card").unload(tern, cx)
end)

-- The widget card's Go to button (lib/widget.luau): focuses that row's
-- pane, like the widget's click focuses the head. A pane that is gone
-- (closed since the view was built) does nothing, quietly.
tern.on("widget_action", function(ev: WidgetActionEvent, cx: WindowCx)
	-- The runs widget's buttons (lib/runs.luau).
	if require("./lib/runs").widget_action(ev :: any, cx) then
		return true
	end
	local pane = Cross.Widget.action_pane(ev :: any)
	if pane == nil then
		return
	end
	poll_if_due(cx)
	local target = Model.by_pane(agents, pane)
	if target == nil then
		return
	end
	reveal(cx, target.pane, target.session)
	return true
end)

-- Focuses the head of the queue: the agent the bar item names. The Hammerspoon
-- hotkey sends this from another app, where "the next one after the focused
-- pane" is not what the user means. Already there: nothing to do.
local function jump_head(cx: WindowCx)
	poll_if_due(cx)
	if last_error then
		return
	end
	local target = simul.head(Cross.visible(), os.time())
	if target == nil then
		cx:toast("success", "All agents clear")
		return
	end
	if target.pane ~= cx.session:focused() then
		reveal(cx, target.pane, target.session)
	end
end

-- Hyper+A (0.360.0): Simul with the head card of Needs you open, from any
-- app and any pane, Simul included (`⏎` there goes to the pane). Nothing
-- needs you: a toast, and you stay.
function Cross.queue_head(cx: WindowCx, forwarded: string?)
	poll_if_due(cx)
	if last_error then
		return
	end
	local target = simul.head(Cross.visible(), os.time())
	if target == nil then
		cx:toast("success", "All agents clear")
		return
	end
	local roster = show(cx)
	if roster ~= nil then
		if forwarded ~= nil then
			-- macOS raised a different window. Focus the roster here, not
			-- the agent: going to its pane would clear its alert.
			local ok, err = pcall(Cross.jump, cx, roster, forwarded)
			if not ok then cx:toast("error", "Simul cannot jump", plain_error(err)) end
		end
		Cross.queue_ask(cx, roster, target.pane)
	end
end

-- A rejected draw or hide leaves the previous map valid, regardless of age.
function Cross.bar_map(): string?
	if fixture.enabled then return nil end
	local path = publish.dir() .. "/" .. simul.BAR_MARKERS_FILE
	if not tern.fs.exists(path) then return nil end
	local ok, text = pcall(tern.fs.read, path, 4096)
	-- An unreadable map is invalid, not absent: do not guess from the export.
	return if ok then text else ""
end

-- A lost kv clear can put a request back even after another click. Keep
-- receipts here, outside that same store, for the lifetime of each request.
function Cross.bar_take(id: string, at: number): boolean
	local now, lifetime = os.time(), require("./lib/queue_open").STALE_S
	local seen = Cross.bar_seen or {}
	Cross.bar_seen = seen
	local count = 0
	for key, time in seen do
		if math.abs(now - time) > lifetime then seen[key] = nil else count += 1 end
	end
	if seen[id] then return false end
	if count >= 128 then
		tern.log.warn("simul: too many bar clicks; click again")
		return false
	end
	seen[id] = at
	return true
end

-- The Hammerspoon URL alone sends this chord. The hotkey, widget and
-- palette command still open the receiving window's own queue.
if tern.runtime.os == "macos" then
	tern.bind("ctrl+cmd+alt+shift+f12", function(cx: WindowCx)
		local now = os.time()
		local path = if not fixture.enabled then publish.dir() .. "/bar-click" else nil
		local window, id, at
		if path and tern.fs.exists(path) then
			-- This chord can arrive after another draw, even one that
			-- SketchyBar applied but did not acknowledge.
			local ok, text = pcall(tern.fs.read, path, 512)
			if not ok then
				tern.log.warn("simul: cannot read bar click", tostring(text))
				return
			end
			local stamp, owner, token = string.match(text, "^(%d+) ([%w_-]+) ([%d-]+)%s*$")
			at = tonumber(stamp)
			if not at or not token or owner == "-" or math.abs(now - at) > require("./lib/queue_open").STALE_S then
				tern.log.warn("simul: invalid or expired bar click; click again")
				tern.fs.remove(path)
				return
			end
			window, id = owner, token
		end
		-- Older click scripts send just the URL. Prefer the marker map,
		-- even if a marker lacks a pane. Earlier scripts had no map.
		local map = if not id then Cross.bar_map() else nil
		if map then
			window = string.match(map, "^%d+ (%S+)")
		elseif not id and not fixture.enabled then
			local file = publish.read(publish.dir())
			if type(file) == "table" and file.schema == simul.EXPORT_SCHEMA and file.live == true
				and type(file.at) == "number" and now - file.at <= 180
				and type(file.queue) == "table" and file.queue[1] ~= nil
				and type(file.window) == "string" and file.window ~= ""
			then
				window = file.window
			end
		end
		if window ~= nil and window ~= "-" and window ~= Contracts.window_name(cx:window_key()) then
			local request = id
			if not request then
				Cross.bar_serial = (Cross.bar_serial or 0) + 1
				request = string.format("%s:%s:%d", cx:window_key(), tostring(tern.now()), Cross.bar_serial)
			end
			require("./lib/kv").shared(tern, "bar_queue", {
				window = window, at = at or now, id = request, drawn = id ~= nil,
			})
			return
		end
		if path and id and at then
			tern.fs.remove(path)
			if not Cross.bar_take(id, at) then return end
		end
		Cross.queue_head(cx)
	end)
end

-- Only the exporting window can show or create its roster. Give the
-- command its own hook budget and choose the live head there, just once.
function Cross.bar_step(cx: WindowCx)
	if Cross.bar_waiting then return end
	local request = tern.kv.get("bar_queue")
	if type(request) ~= "table" then return end
	-- A closed exporter has no sleep loop to retire its own request.
	if type(request.at) ~= "number" or math.abs(os.time() - request.at) > require("./lib/queue_open").STALE_S then
		require("./lib/kv").shared(tern, "bar_queue", nil)
		tern.log.warn("simul: expired bar click; click again")
		return
	end
	if request.window ~= Contracts.window_name(cx:window_key()) then return end
	-- A timer can pause after scheduling. Keep the request until the
	-- independent sleep callback gets a window, even across a VM reload.
	require("./lib/step").next(tern.sleep(0), function(_: nil, err: string?, fresh: WindowCx?)
		Cross.bar_waiting = nil
		if not fresh or err then
			tern.log.warn("simul: bar click still pending", err or "no window")
			return
		end
		local current = tern.kv.get("bar_queue")
		if type(current) ~= "table" or current.window ~= request.window
			or current.id ~= request.id or current.at ~= request.at then return end
		if math.abs(os.time() - request.at) > require("./lib/queue_open").STALE_S then
			require("./lib/kv").shared(tern, "bar_queue", nil)
			tern.log.warn("simul: expired bar click; click again")
			return
		end
		local id = if type(request.id) == "string" then request.id else tostring(request.at)
		if request.drawn then
			-- The handoff outlives a VM reload, but not a successful take.
			-- A restored request cannot take a later draw's handoff.
			local path = publish.dir() .. "/bar-click"
			if not tern.fs.exists(path) or string.match(tern.fs.read(path, 512), " ([%d-]+)%s*$") ~= id then
				require("./lib/kv").shared(tern, "bar_queue", nil)
				return
			end
			tern.fs.remove(path)
		end
		require("./lib/kv").shared(tern, "bar_queue", nil)
		if Cross.bar_take(id, request.at) then Cross.queue_head(fresh, request.window) end
	end)
	Cross.bar_waiting = true
end

-- Asks roster pane `roster` to open `pane`'s card (lib/queue_open.luau):
-- the action can reach the block before kv reaches the daemon.
function Cross.queue_ask(cx: WindowCx, roster: number, pane: number)
	local Q = require("./lib/queue_open")
	local requests = Q.put(tern.kv.get(Q.KEY), tern.kv.get(Q.SEEN_KEY), roster, pane, os.time())
	require("./lib/kv").shared(tern, Q.KEY, requests)
	pcall(function()
		cx.session:event(roster, { ev = "action", id = "main.app", act = Q.ACT, value = requests[tostring(roster)] })
	end)
end

-- Asks roster pane `roster`, which has the focus, to dismiss its open card
-- that needs you: the block's action alone, so it takes the card open now.
function Cross.queue_dismiss(cx: WindowCx, roster: number)
	pcall(function()
		cx.session:event(roster, { ev = "action", id = "main.app", act = require("./lib/queue_open").DISMISS_ACT })
	end)
end

-- Focuses the agent that needs the user before the focused one in queue
-- order, cycling; from a pane outside the queue, the last of it.
local function jump_prev(cx: WindowCx)
	poll_if_due(cx)
	if last_error then
		return
	end
	local focused = cx.session:focused()
	local target = simul.next_attention(Cross.visible(), focused, os.time(), -1)
	if target == nil then
		cx:toast("success", "All agents clear")
	elseif target.pane ~= focused then
		reveal(cx, target.pane, target.session)
	end
end

-- Focuses the agent at marker `n` of the bar, counted from the notch (1 is the
-- head). The markers are what the bar item last drew: it writes them beside
-- attention.json (`simul.drawn_marker`) and keeps that file in step with what
-- it shows. Another window may hold the export lease, so this window's own
-- queue can differ from the bar's, and a cache that turned cold since the draw
-- would reorder even the exporting window's. An agent this window lists is
-- shown here (or in the window that holds it, when `all_windows` merged it
-- in); one it does not list is shown in the window that exported it
-- (`Cross.jump`, the Tern CLI's `focus`). With no file no bar draws markers,
-- and the window's own queue counts: the fixture, a Mac with no bar.
local function jump_marker(cx: WindowCx, n: number)
	poll_if_due(cx)
	if last_error then
		return
	end
	local marker, why = simul.drawn_marker(Cross.bar_map(), n)
	if marker == nil and why == "absent" then
		local target = simul.cards(simul.attention(Cross.visible(), os.time()), Cross.visible())[n]
		if target == nil then
			cx:toast("info", string.format("No agent at marker %d", n))
		elseif target.pane ~= cx.session:focused() then
			reveal(cx, target.pane, target.session)
		end
		return
	end
	if marker == nil then
		if why == "none" then
			cx:toast("info", string.format("No agent at marker %d", n))
		else
			cx:toast("info", string.format("Marker %d is not known: the bar's marker list cannot be read", n))
		end
		return
	end
	if marker.pane == cx.session:focused() then
		return
	end
	local target = Model.by_pane(agents, marker.pane)
	if target ~= nil then
		local owner = Cross.owner[marker.pane]
		if owner ~= nil and cx.session:pane(marker.pane) == nil then
			Cross.jump(cx, marker.pane, owner)
		else
			reveal(cx, target.pane, target.session)
		end
	elseif marker.window ~= nil and marker.window ~= Contracts.window_name(cx:window_key()) then
		local ok, err = pcall(Cross.jump, cx, marker.pane, marker.window)
		if not ok then
			cx:toast("error", "Simul cannot jump", plain_error(err))
		end
	else
		cx:toast("info", string.format("The agent at marker %d is gone", n))
	end
end

-- Focuses the agent you were on before this one, whichever way you got there:
-- pressed twice it goes back, like cmd+tab. `reveal` updates the list at once,
-- so a second press before the next poll still goes back. The list starts
-- empty when the plugin loads and fills as you visit agents.
local function jump_recent(cx: WindowCx)
	poll_if_due(cx)
	local focused = cx.session:focused()
	-- The history can hold the daemon's agents while this window is without it.
	local pane = simul.previous_agent(recent, focused, function(other: number): boolean
		return Cross.matches(other) and Model.by_pane(agents, other) ~= nil
	end)
	local target = if pane ~= nil then Model.by_pane(agents, pane) else nil
	if target == nil then
		cx:toast("info", "No previous agent yet")
		return
	end
	reveal(cx, target.pane, target.session)
end

-- Takes an agent out of the queue until its state changes: the shared times
-- keep the mark, and the agent leaves the queue and the bar's markers at once,
-- and Tern's inbox (`Alert.clear`).
-- `mode` "snooze" marks it snoozed as well (0.79.0); "wake" takes a dismissal
-- or a snooze back, so the agent is in the queue again (simul.wake); "alert"
-- sets a snoozed agent's own wake time to `alert` (0.83.0). A wake's `at`
-- is the dismissal it judged: a newer `background_done` mark stays. `card`:
-- what the card you pressed showed.
local function dismiss_pane(cx: WindowCx, agent: Agent, mode: string?, alert: string?, group: { id: string, panes: { number } }?, at: number?, card: simul.Card?)
	-- A mid-turn request's card (simul.mid_turn): you dismiss that request
	-- alone (`request_dismissed`, by its `at`), not the working spell, so
	-- its crew links stay and a later request or the turn's end shows again.
	local request = agent.midturn
	if (mode == "request" or mode == nil) and request ~= nil and request.at ~= nil and simul.mid_turn(agent) then
		if fixture.enabled then
			fixture.mark_request(agent.pane, "request_dismissed", request.at)
		else
			Cross.change_since(function(since) return simul.mark_request(since, agent.pane, "request_dismissed", request.at) end)
		end
		agent.request_dismissed = request.at
		simul.place(agents, os.time(), tern.kv.get(Contracts.LINKS_KEY))
		export(cx, os.time(), cx.session:focused())
		return
	end
	if mode == "request" then
		return
	end
	if mode == "alert" then
		if fixture.enabled then
			fixture.snooze_alert(agent.pane, alert)
		else
			Cross.change_since(function(since) return simul.snooze_alert(since, agent.pane, alert) end)
			if agent.unlisted then
				local Background = require("./lib/background")
				Cross.change(Background.DONE_KEY, function(raw)
					local snooze = Background.snooze_of(raw, agent.pane)
					if snooze == nil then return require("./lib/kv").KEEP end
					local changed = require("./lib/kv").shallow(snooze)
					changed.alert = alert
					return Background.mark_snooze(raw, agent.pane, changed, os.time())
				end)
			end
		end
		agent.snooze_alert = alert
	elseif mode == "wake" then
		if fixture.enabled then
			fixture.wake(agent.pane)
		else
			-- Tern does not list an unlisted one, so its done is a mark in kv
			-- `background_done`: the return takes it back too. Its `since`
			-- wake still runs: a window that lists the pane can have snoozed
			-- it there, and polls here copy that snooze.
			if agent.unlisted then
				local Background = require("./lib/background")
				Cross.change(Background.DONE_KEY, function(raw) return Background.unmark_done(raw, agent.pane, os.time(), at) end)
			end
			Cross.change_since(function(since) return simul.wake(since, agent.pane) end)
			-- The group's mark stops its late snoozes, also once this member
			-- began a new spell (simul.woke_mark).
			if agent.snooze_group ~= nil then
				Cross.change(Contracts.CREW_WOKE_KEY, function(raw) return simul.woke_mark(raw, agent.snooze_group, os.time()) end)
			end
		end
		agent.woke = true
		agent.woke_group = agent.snooze_group or agent.woke_group
		agent.dismissed, agent.dismissed_at, agent.dismissed_alert, agent.auto_dismissed, agent.snoozed, agent.snooze_alert, agent.snoozed_at = nil, nil, nil, nil, nil, nil, nil
		agent.snooze_group, agent.snooze_panes = nil, nil
	else
		-- The dismissal keeps the alert setting: read it fresh, as another
		-- window may have changed it since this one last read the settings.
		load_shared()
		if fixture.enabled then
			fixture.dismiss(agent.pane, nil, mode == "snooze")
			if mode == "snooze" and alert ~= nil then
				fixture.snooze_alert(agent.pane, alert)
			end
			fixture.verbs.seen(agent.pane)
		elseif agent.unlisted then
			-- Tern does not list it, so it has no `since` entry: its done goes
			-- where a closed window's agent's does (lib/background.luau).
			local Background = require("./lib/background")
			Cross.change(Background.DONE_KEY, function(raw)
				local now = os.time()
				if mode ~= "snooze" then return Background.mark_done(raw, agent.pane, now) end
				return Background.mark_snooze(raw, agent.pane, { at = now, alert = alert, setting = settings.snooze_alert,
					group = if group ~= nil then group.id else nil, panes = if group ~= nil then group.panes else nil }, now)
			end)
		else
			Cross.change_since(function(stored)
				local since = simul.dismiss(stored, agent.pane, nil, nil, mode == "snooze", settings.snooze_alert,
					if card ~= nil then card.waits else agent.waits, if card ~= nil then card.waits_at else agent.waits_at)
				if mode == "snooze" and alert ~= nil then
					since = simul.snooze_alert(since, agent.pane, alert)
				end
				if mode == "snooze" and group ~= nil then
					since = simul.snooze_group(since, agent.pane, group.id, group.panes)
				end
				return since
			end)
			Alert.clear(cx, agent.pane)
		end
		agent.dismissed = true
		agent.dismissed_at, agent.dismissed_alert = os.time(), settings.snooze_alert
		agent.snoozed = if mode == "snooze" then true else nil
		agent.snooze_alert = if mode == "snooze" then alert else nil
		agent.snoozed_at = if mode == "snooze" then os.time() else nil
		agent.snooze_group = if mode == "snooze" and group ~= nil then group.id else nil
		agent.snooze_panes = if mode == "snooze" and group ~= nil then group.panes else nil
	end
	simul.place(agents, os.time(), tern.kv.get(Contracts.LINKS_KEY))
	-- A build that waits with the agent's old row stops (`publish_rosters`),
	-- and the action loop publishes the new order within ACTION_MS.
	Cross.placed += 1
	dirty = true
	export(cx, os.time(), cx.session:focused())
end

-- Takes the queued agent you are on out of the queue until its state changes,
-- then opens Simul at the next card that needs you (`Cross.queue_head`). In
-- Simul it dismisses the open card that needs you, as `d` does there.
local function dismiss(cx: WindowCx)
	poll_if_due(cx)
	if last_error then
		return
	end
	local focused = cx.session:focused()
	if focused ~= nil and table.find(roster_blocks(), focused) ~= nil then
		Cross.queue_dismiss(cx, focused)
		return
	end
	local current = if focused ~= nil then Model.by_pane(agents, focused) else nil
	if current == nil or not simul.needs_you(current) then
		cx:toast("info", "This pane is not an agent that needs you")
		return
	end
	dismiss_pane(cx, current)
	Cross.queue_head(cx)
end

-- Restart

-- The Tern CLI's path, from `cli` in `tern.kv` (the host half finds it); nil
-- until the host half has stored it.
local function tern_cli(): string?
	local ok, raw = pcall(tern.kv.get, CLI_KEY)
	if ok and type(raw) == "table" and type(raw.path) == "string" and raw.path ~= "" then
		return raw.path
	end
	return nil
end

-- How long one Tern CLI call may take, in milliseconds.
local CLOSE_TIMEOUT_MS = 10000

-- Both scripts inspect the same window they close in. For a parked pane,
-- check membership just as simul.parked_panes does. A lost tab also needs
-- a live omp. An idle action needs no feed on older clients. A working
-- action needs the same fresh prompt; a wait or a job must be one the
-- sheet named. Tern cannot make this look and the close atomic.
Cross.CLOSE_CHECK = [==[
PATH=/usr/bin:/bin
close_check() {
  look=$("$1" inspect --window "$2" --json 2>/dev/null) || look=
  printf '%s' "$look" | /usr/bin/perl -MJSON::PP -e '
    use strict;
    my ($pane, $file, $place, $dir, $id, $fresh, $review, $mode) = @ARGV;
    sub refuse { print STDERR "$_[0]\n"; exit 6 }
    sub unknown { print STDERR "Simul cannot check whether it is still idle\n"; exit 5 }
    sub changed { refuse("Simul cannot confirm the same turn. Reopen its window.") }
    sub work { refuse("its background work changed") }
    local $/;
    my $json = JSON::PP->new->utf8;
    my $d = eval { $json->decode(<STDIN>) };
    unknown() unless ref $d eq "HASH" && ref $d->{panes} eq "ARRAY";
    my @rows = grep { ref $_ eq "HASH" && defined $_->{pane} && $_->{pane} eq $pane } @{$d->{panes}};
    unknown() unless @rows == 1;
    my $p = $rows[0];
    utf8::decode($file) or unknown();
    refuse("its session changed") unless length($file) && $p->{omp_session_file} eq $file;
    refuse("its omp has exited") if $place ne "parked" && defined $p->{exited}
      && !(JSON::PP::is_bool($p->{exited}) && !$p->{exited});
    if ($place ne "background") {
      unknown() unless ref $d->{sessions} eq "ARRAY";
      for my $s (@{$d->{sessions}}) {
        unknown() unless ref $s->{tabs} eq "ARRAY";
        for my $t (@{$s->{tabs}}) {
          unknown() unless ref $t->{blocks} eq "ARRAY";
          for my $b (@{$t->{blocks}}) {
            unknown() unless defined $b->{id};
            refuse("it is no longer parked") if $b->{id} eq $pane;
          }
        }
      }
    }
    unknown() unless JSON::PP::is_bool($p->{working});
    my $idle = $mode eq "idle";
    if ($idle && $p->{working}) { print STDERR "it started working\n"; exit 5 }
    changed() unless $idle || ($mode eq "working" && $p->{working} && $place ne "lost");
    my $r = $json->decode($review);
    my $needed = !$idle || defined $r->{pid};
    my $f;
    if (length $id && open(my $fh, "<:raw", "$dir/$id.json")) {
      my $n = read($fh, my $raw, 65537);
      unknown() unless $n && $n <= 65536;
      $f = eval { $json->decode($raw) };
      unknown() unless ref $f eq "HASH";
    }
    if (!$f || time - $f->{updated_at} >= $fresh) {
      changed() if $needed;
      exit 0;
    }
    changed() unless $f->{updated_at} <= time + 1 && $f->{schema} == 1 && $f->{writer} eq "tern-radar-feed"
      && $f->{session_id} eq $id && $f->{session_file} eq $file
      && ($f->{pane} eq $pane || (!$needed && !defined $f->{pane}))
      && (!$needed || ($r->{pid} > 0 && $f->{pid} == $r->{pid}));
    if ($f->{state} eq "waiting-for-input") {
      changed() unless defined $r->{wait} && $f->{wait}{since} == $r->{wait};
    } elsif ($idle) {
      changed() unless $f->{state} eq "idle";
    } else {
      changed() unless $f->{state} eq "working";
    }
    if (!$idle || $f->{state} eq "waiting-for-input") {
      changed() unless $r->{turn} > 0 && JSON::PP::is_bool($f->{turn}{working}) && $f->{turn}{working}
        && $f->{turn}{started_at} == $r->{turn};
    }
    # Reviewed work can finish or change order. Consume each match once.
    my @work = @{$r->{work} // []};
    my $reviewed = sub {
      my ($kind, $id, $label, $start) = @_;
      for my $i (0 .. $#work) {
        my $w = $work[$i];
        next unless $w->[0] eq $kind && $w->[1] eq $id && $w->[2] eq $label && $w->[3] == $start;
        splice @work, $i, 1;
        return;
      }
      work();
    };
    my ($jobs, $subs) = (0, 0);
    for my $j (@{$f->{jobs} // []}) {
      next unless $j->{status} eq "running";
      work() unless length($j->{id});
      $reviewed->("job", $j->{id}, $j->{label}, $j->{started} // 0);
      ++$jobs unless $j->{kind} eq "task";
    }
    for my $s (@{$f->{subagents} // []}) {
      next if $s->{state} eq "done";
      my $start = $s->{spawned_at} // $s->{started_at} // 0;
      work() unless length($s->{id}) || $start > 0;
      $reviewed->("sub", $s->{id} // "", $s->{name} // "", $start);
      ++$subs;
    }
    work() if $f->{jobs_other} > $jobs || $f->{subagents_live} > $subs;
  ' -- "$3" "$4" "$5" "$6" "$7" "$8" "$9" "${10}" || exit $?
}
]==]

function Cross.close_args(script: string, cli: string, window: string, pane: number, file: string, idle: boolean, review: Contracts.CloseReview?, place: string): { string }
	local Feed = require("./lib/feed")
	return { "/bin/sh", "-c", Cross.CLOSE_CHECK .. script, "sh", cli, window, tostring(pane), file, place,
		Feed.dir(tern), Feed.session_id(file) or "", tostring(Feed.FRESH_S), if review then tern.json.encode(review) else "{}", if idle then "idle" else "working" }
end

-- Brings a background agent here, first step: its pane in the closed window
-- (which no window call reaches) closes through the Tern CLI, and omp, which
-- that ends, has exited before omp resumes the session here (one omp writes a
-- session file). Check after `process`, not before that extra CLI round trip.
-- A failure prints why on stderr; once the pane has closed the script prints
-- `closed` on stdout, so a failure after that (omp still exiting, or the
-- timeout) is told from one before it (`simul.bring_failure`).
local BRING_SCRIPT = [==[
cli=$1; key=$2; pane=$3
info=$("$cli" process "$pane" --window "$key" --json 2>&1) || { printf 'it is gone: %s\n' "$info" >&2; exit 2; }
pid=$(printf '%s' "$info" | tr -d ' \n' | sed -n 's/.*"foreground":{"pid":\([0-9][0-9]*\).*/\1/p')
close_check "$@"
out=$("$cli" close "$pane" --window "$key" --json 2>&1) || { printf 'cannot close its pane: %s\n' "$out" >&2; exit 3; }
echo closed
[ -n "$pid" ] || exit 0
i=0
while kill -0 "$pid" 2>/dev/null; do
  i=$((i + 1))
  if [ "$i" -ge 150 ]; then echo "omp did not exit within 15 s" >&2; exit 4; fi
  sleep 0.1
done
exit 0
]==]
-- How long that may take, in milliseconds.
local BRING_TIMEOUT_MS = 25000

-- Parked panes and panes of closed windows share the same guarded close.
local CLOSE_SCRIPT = [==[
close_check "$@"
out=$("$1" close "$3" --window "$2" --json 2>&1) && exit 0
printf '%s\n' "$out" >&2
exit 1
]==]

-- A closed window as a toast names it.
local function window_label(key: string): string
	return if key == "" then "the first window" else "window " .. key
end

-- A background agent brought here or closed: its row leaves the list at once
-- and stays out until the host half's next look stores (asked for now).
local function background_done(pane: number)
	background_acted[pane] = os.time()
	for i, row in background do
		if row.pane == pane then
			table.remove(background, i)
			break
		end
	end
	dirty = true
	-- A publish that waits with the row in its list must not store it.
	Cross.published += 1
	pcall(require("./lib/kv").shared, tern, BACKGROUND_REQUEST_KEY, os.time())
	-- The proof for the rosters' closed sessions: the row's absence is none.
	pcall(Cross.change, Contracts.BACKGROUND_CLOSED_KEY, function(raw: any): any
		local now, out = os.time(), {}
		for key, at in (if type(raw) == "table" then raw else {}) do
			if type(at) == "number" and now - at < require("./lib/recent_closed").LAND_S then out[key] = at end
		end
		out[tostring(pane)] = now
		return out
	end)
end

-- A script's `close_check` did not show the pane idle: its row works until the
-- host half's next look, asked for now, says otherwise.
function Cross.background_works(pane: number, why: string)
	local unchecked = string.find(why, "cannot check", 1, true) ~= nil
	Cross.background_refused[pane] = { at = os.time(), unchecked = unchecked }
	for _, row in background do
		if row.pane == pane and not (unchecked and row.stale ~= nil) then row.working, row.needs = true, false end
	end
	dirty = true
	pcall(require("./lib/kv").shared, tern, BACKGROUND_REQUEST_KEY, os.time())
end

local function restart(cx: WindowCx, targets: { Agent }, palette: boolean?, named: { [number]: string }, ended: ((boolean, string?, any?, { number }?) -> ())?)
	local success_toast = palette == true
	if success_toast then
		local focused = cx.session:focused()
		local tab = if focused ~= nil then cx.session:tab_of(focused) else nil
		for _, pane in home_rosters(cx) do
			if tab ~= nil and cx.session:tab_of(pane) == tab then
				success_toast = false
				break
			end
		end
	end
	if fixture.enabled then
		local panes: { number } = {}
		for _, agent in targets do
			table.insert(panes, agent.pane)
		end
		local done = fixture.verbs.restart(panes)
		if success_toast then -- c11-ok: fixture palette restart with no roster in view.
			cx:toast("info", string.format("Fixture restarted %d agents", #done), "No real omp process is restarted.")
		end
		if ended ~= nil then ended(#done > 0, nil, cx, done) end
		return
	end
	Cross.Restart.normal(cx, targets, {
		api = tern, cli = tern_cli(), bin = versions_bin, locals = local_panes(cx), toast = success_toast,
		read_agent = Cross.restart_reader(named), done = ended,
		restarting = restarting, key = RESTARTS_KEY, since_key = SINCE_KEY,
		versions_key = VERSIONS_REQUEST_KEY, fence = Cross.FolderMove.fenced,
	})
end

-- The idle agents that run an older omp, restarted on the newest.
local function restart_outdated(cx: WindowCx)
	safe_poll(cx)
	local outdated, ready, held = simul.restart_plan(Cross.visible())
	if #held > 0 then
		-- c11-ok: a palette command, which has no control to say it at.
		cx:toast("info", if #held == 1 then "1 idle agent was not restarted" else string.format("%d idle agents were not restarted", #held),
			"Background jobs or subagents run there and would stop. Restart older omp in Simul lists them.")
	end
	if #ready > 0 then
		restart(cx, ready, true, {})
	elseif #held > 0 then
		return
	elseif #outdated == 0 then
		cx:toast("info", "Every omp agent runs the newest omp")
	else
		cx:toast("info", if #outdated == 1 then "1 agent runs an older omp" else string.format("%d agents run an older omp", #outdated), simul.restart_wait_hint(outdated))
	end
end

-- The focused agent, restarted on the newest omp, older or not: a restart
-- also makes it read its configuration and extensions again.
local function restart_focused(cx: WindowCx)
	safe_poll(cx)
	local agent = Model.by_pane(agents, cx.session:focused() or -1)
	if agent == nil or agent.launch == nil then
		cx:toast("info", "This pane is not a local omp agent")
		return
	end
	local blocker = simul.restart_blocker(agent)
	if blocker ~= nil then
		cx:toast("info", "Cannot restart this agent now", blocker)
		return
	end
	restart(cx, { agent }, true, {})
end

local function jump_back(cx: WindowCx)
	local to = back
	if to == nil then
		cx:toast("info", "No jump to go back from")
		return
	end
	if not Cross.matches(to.pane) then return end
	local ok = pcall(reveal, cx, to.pane, to.session)
	if not ok then
		back = nil
		cx:toast("info", "The pane you jumped from is closed")
	end
end

-- Commands

require("./lib/roster_commands").register(tern)

tern.command({
	id = "open",
	title = "Show Simul",
	description = "Open Simul in a new tab or return to its existing tab.",
	icon = "simul",
	keys = if tern.runtime.os == "macos" then { ROSTER_KEY } else {},
	run = function(cx: WindowCx)
		show(cx)
	end,
})

tern.command({
	id = "settings",
	title = "Simul settings",
	description = "Change how Simul handles alerts, replies and display options.",
	icon = "sliders",
	run = function(cx: WindowCx)
		request_settings()
		show(cx)
	end,
})

tern.command({
	id = "next-attention",
	title = "Jump to next agent that needs you",
	description = "Cycle forward through Needs you, starting at the first agent.",
	icon = "bell",
	keys = { ATTENTION_KEY },
	run = jump_attention,
})

tern.command({
	id = "attention-head",
	title = "Jump to the agent that needs you most",
	description = "Go straight to the first agent’s pane in Needs you.",
	icon = "bell",
	keys = if tern.runtime.os == "macos" then { HEAD_KEY } else {},
	run = jump_head,
})

tern.command({
	id = "queue-head",
	title = "Open Simul at the agent that needs you most",
	description = "Open the first card in Needs you without switching to the agent’s pane.",
	icon = "bell",
	keys = if tern.runtime.os == "macos" then { "ctrl+cmd+alt+i" } else {},
	run = Cross.queue_head,
})

-- Quote a chat selection or a review's picked lines into a reply: the window
-- reads them before it shows Simul, then hands them to the block in an action
-- event, not a store. Tern's git views also name the agent that changed each
-- file (lib/changed_by.luau).
do
	local ok, err = pcall(function()
		local Quote = require("./lib/quote")
		local ChangedBy = require("./lib/changed_by")
		local function list(): { any } return agents end
		ChangedBy.register(tern, {
			agents = list,
			jump = reveal,
			quote = Quote.register(tern, list, function(cx: WindowCx): number? return show(cx) end, ChangedBy.picked),
		})
	end)
	if not ok then
		tern.log.warn("simul: the quote command or the git menus did not register", tostring(err))
	end
end

tern.command({
	id = "next-idle",
	title = "Jump to next idle agent",
	description = "Cycle through idle agents, most recently idle first.",
	icon = "pause",
	run = function(cx: WindowCx)
		jump(cx, "idle", "No agent is idle")
	end,
})

tern.command({
	id = "back",
	title = "Back to the pane before the jump",
	description = "Return to the pane you left, even if it has no agent.",
	icon = "back",
	keys = { BACK_KEY },
	run = jump_back,
})

local MACOS = tern.runtime.os == "macos"

tern.command({
	id = "prev-attention",
	title = "Jump to previous agent that needs you",
	description = "Cycle backward through Needs you, starting at the last agent.",
	icon = "bell",
	keys = if MACOS then { PREV_KEY } else {},
	run = jump_prev,
})

tern.command({
	id = "previous-agent",
	title = "Jump to the agent you were on before",
	description = "Switch between the two agents you last used in this window.",
	icon = "back",
	keys = if MACOS then { RECENT_KEY } else {},
	run = jump_recent,
})

tern.command({
	id = "dismiss",
	title = "Dismiss this agent until it changes, then jump to the next",
	description = "Remove the focused agent or open card from Needs you and show the next card.",
	icon = "check",
	keys = if MACOS then { DISMISS_KEY } else {},
	run = dismiss,
})

for n = 1, MARKERS do
	tern.command({
		id = "marker-" .. tostring(n),
		title = string.format("Jump to the agent at bar marker %d", n),
		description = "Use the SketchyBar marker or, without the bar, that position in Needs you.",
		icon = "bell",
		keys = if MACOS then { marker_key(n) } else {},
		run = function(cx: WindowCx)
			jump_marker(cx, n)
		end,
	})
end

tern.command({
	id = "restart-outdated",
	title = "Restart idle agents that run an older omp",
	description = "Update eligible idle agents to the newest omp without a review.",
	icon = "app-omp",
	run = restart_outdated,
})

tern.command({
	id = "restart-agent",
	title = "Restart this omp agent on the newest omp",
	description = "Restart the focused local agent to reload omp and its extensions.",
	icon = "app-omp",
	run = restart_focused,
})

if fixture.enabled then
	for _, name in fixture.SCENARIOS do
		tern.command({
			id = "fixture-" .. name,
			title = "Fixture scenario: " .. name,
			description = "Load this set of sample agents in Simul.",
			run = function(cx: WindowCx)
				fixture.set(name)
				safe_poll(cx)
			end,
		})
	end
	for _, outcome in fixture.SENDS do
		tern.command({
			id = "fixture-send-" .. outcome,
			title = "Fixture send outcome: " .. outcome,
			description = "Set the result of a test reply without contacting an agent.",
			run = function()
				fixture.set_send(outcome)
			end,
		})
	end
	-- Images that arrive in the fixture inbox (SIMUL_INBOX_DIR, lib/inbox.luau).
	for _, n in { 1, 3 } do
		tern.command({
			id = "fixture-inbox-" .. n,
			title = if n == 1 then "Fixture: an image arrives in the inbox" else "Fixture: three images arrive in the inbox",
			description = "Add sample images to test attachments in a reply.",
			run = function()
				require("./lib/inbox").arrive(n)
			end,
		})
	end
	tern.command({
		id = "fixture-inbox-old",
		title = "Fixture: an image 31 minutes old arrives in the inbox",
		description = "Add an older sample image to test inbox expiry.",
		run = function()
			require("./lib/inbox").arrive(1, 31)
		end,
	})
	tern.command({
		id = "fixture-inbox-reset",
		title = "Fixture: empty the inbox and its trash",
		description = "Remove test images before the next inbox scenario.",
		run = function()
			require("./lib/inbox").reset()
		end,
	})
	tern.command({
		id = "fixture-stall",
		title = "Stall the next fixture poll past the hook budget",
		description = "Force a timeout to test how Simul recovers.",
		run = function()
			require("./lib/kv").shared(tern, "fixture_stall", true)
		end,
	})
	-- On, then off again: each of the fixture poll's two parts takes 25 ms more,
	-- as in a napped app (see `poll_fixture`).
	tern.command({
		id = "fixture-slow",
		title = "Make the fixture poll as slow as in App Nap, or fast again",
		description = "Toggle a delay in both parts of each test poll.",
		run = function()
			require("./lib/kv").shared(tern, "fixture_slow", tern.kv.get("fixture_slow") ~= true)
		end,
	})
	-- omp's own Edit & resend in the pane of busy3's "Update the changelog",
	-- for the card's rewind mark (lib/v_prompt.luau) in shots.
	tern.command({
		id = "fixture-pane-rewind",
		title = "Fixture: omp's Edit & resend in the pane of Update the changelog",
		description = "Replay a prompt edit to test the rewind mark on the sample card.",
		run = function(cx: WindowCx)
			for _, agent in fixture.agents(os.time()) do
				local stream = if string.find(agent.name, "Update the changelog", 1, true) ~= nil then fixture.stream(agent.pane) else nil
				if stream ~= nil and stream.prompt ~= nil then
					fixture.verbs.edit_turn(agent.pane, stream.prompt, true)
				end
			end
			safe_poll(cx)
		end,
	})
end

-- Records how a turn ended on the pane's state spell (`simul.finish`), for the
-- reason on its card, and keeps it in the shared times.
local function record_finish(pane: number, result: string)
	Cross.change_since(function(since) return simul.finish(since, pane, result, os.time()) end)
end

-- A turn that ends is announced from its event, as it happens. Only `done` and
-- `failed` are turns: `exited` and `closed` are the pane going away, which
-- Tern announces itself; the result of all four is kept. The notice follows
-- `simul.finish_kind`. Tern raises its own alert before it sends the event, so
-- the alert is already in the list here; no second look is needed.
tern.on("agent_finished", function(ev: AgentFinishedEvent, cx: WindowCx)
	-- The list changes too: a poll right after this call (shared with the
	-- `agent_state` event's).
	Cross.poll_soon(0)
	-- omp's start after a restart is not a finished turn.
	local ok_restarts, raw_restarts = pcall(tern.kv.get, RESTARTS_KEY)
	if ok_restarts and simul.restarts(raw_restarts)[tostring(ev.pane)] ~= nil then
		return
	end
	pcall(record_finish, ev.pane, ev.result)
	if ev.result ~= "done" and ev.result ~= "failed" then
		return
	end
	local held = contexts[ev.pane]
	if held then held.guess_after, held.composer = os.time(), nil end
	pcall(function()
		require("./lib/notes").clear(cx, ev.pane)
	end)
	load_shared()
	for _, item in agent_rows(cx, (pane_infos(cx))) do
		if item.pane == ev.pane then
			-- The turn ended now, unless a poll already saw the pane idle.
			local began = simul.began(load_since(), ev.pane, "idle", os.time())
			local locals, hosts = local_panes(cx)
			local agent = make_agent(cx, item, locals, began, nil, nil, hosts)
			local kind = simul.finish_kind(ev.result, agent)
			if kind then
				announce(kind, { agent })
			end
			return
		end
	end
end)

-- Actions

-- Runs one call that may raise: whether it worked, and its error if not.
local function attempt(call: () -> ()): (boolean, string?)
	local ok, err = pcall(call)
	return ok, if ok then nil else plain_error(err)
end

-- omp's composer in the pane, read fresh right before text goes into it, or
-- why it has none to show: a failed read, a read that left out the part of
-- the dock it may be in (`simul.CUT_READ`), or a pane with no omp composer.
-- The third value is the dock as read (`simul.elsewhere`).
local function read_composer(cx: any, pane: number): (simul.Composer?, string?, any)
	local ok, tree = pcall(function()
		return cx.session:surface(pane, simul.DOCK_READ)
	end)
	if not ok then
		return nil, "its pane cannot be read"
	end
	local field = simul.composer(tree)
	if field ~= nil then
		return field, nil, tree
	end
	return nil, if simul.cut(tree) then simul.CUT_READ else "its pane shows no omp composer", tree
end

-- omp's BTW sheet (a /btw answer, `simul.btw_close`) holds Tern's `ask`
-- until it closes, and it takes the keys a follow-up sends (user,
-- 2026-11-12: "if I check the actual pane the BTW window is still open and
-- blocking the message"): a send closes it first, in the same callback. The
-- answer stays on the card (lib/btw.luau).
local function close_btw(cx: any, pane: number)
	local read, layer = pcall(function()
		return cx.session:surface(pane, { as = "table", root = "layer", depth = 8, nodes = 600 })
	end)
	local close = if read and type(layer) == "table" then simul.btw_close({ layer = layer.main }) else nil
	if close ~= nil then
		cx.session:event(pane, { ev = "action", id = close, act = "close", sf = Ask.surface_id(layer) })
	end
end

-- Puts `text` in omp's composer, lets `press` send it the way omp's own key
-- would, and puts back what was typed there, in one call: the events reach
-- omp in order (probed 2026-11-04 with a draft in the field; an `edit`
-- replaces the field's whole text, its offsets in UTF-16 units). With
-- `rewound` (the prompt a rewind gave back that the card's text stands
-- for, lib/rewound.luau `Rewound.key`), that prompt does not come back.
local function through_composer(cx: any, pane: number, text: string, press: (field: simul.Composer) -> (), rewound: string?, follow_up: boolean?): (boolean, string?)
	local Rewound = require("./lib/rewound")
	if Rewound.rewinding(pane) then
		return false, Rewound.WAIT
	end
	local field, why, dock = read_composer(cx, pane)
	-- A sleeping pane's frozen dock proves nothing about where omp sends.
	local listed = Model.by_pane(agents, pane)
	local away = if listed ~= nil and listed.sleep == "asleep" then nil else simul.elsewhere(dock, if follow_up then nil else simul.submit_use(text))
	if away ~= nil then
		return false, away
	end
	if field == nil then
		return false, why
	end
	-- What omp's field holds goes back after the send as words only, and omp
	-- drops an attachment whose marker the sent text lacks: the send waits,
	-- with the text kept on the card (lib/omp_words.luau `has_attachment`).
	if require("./lib/omp_words").has_attachment(field.text) then
		return false, "an attachment waits in omp's field: send or clear it in the pane first"
	end
	-- The prompt a rewind gave back, when the card's text stands for it.
	local saved = field.text
	local consumed = Rewound.consumes(pane, saved, rewound)
	local back = if consumed then "" else saved
	-- Made before the send: it notes the receipts omp has so far.
	local watch = require("./lib/draft_back").watch(tern, pane, text, back, listed)
	local ok, err = attempt(function()
		close_btw(cx, pane)
		local saved_len = Ask.utf16_len(saved)
		cx.session:event(pane, { ev = "edit", id = field.id, from = 0, to = saved_len, text = text, cursor = Ask.utf16_len(text), len = saved_len, sf = field.sf })
		press(field)
		if back ~= "" then
			cx.session:event(pane, { ev = "edit", id = field.id, from = 0, to = 0, text = back, cursor = Ask.utf16_len(back), len = 0, sf = field.sf })
		end
	end)
	if ok and consumed then
		Rewound.forget(pane)
	end
	if ok and watch ~= nil then
		watch(function(cx: any): simul.Composer?
			local field = read_composer(cx, pane)
			return field
		end)
	end
	return ok, err
end

-- A history entry can outlive its file. Check before closing a background
-- pane and again before opening the tab, without reading a whole session.
function Cross.resume_blocker(file: string): string?
	local blocked = simul.resume_blocker(file)
	if blocked ~= nil then return blocked end
	local ok, present = pcall(tern.fs.exists, file)
	if not ok or not present then return "no such session file: " .. file end
	local checked, directory = pcall(tern.fs.exists, file .. "/.")
	if not checked or directory then return "not a session file: " .. file end
	return nil
end

-- omp at its idle prompt, with no first message, as a tab of the session
-- you are in, without moving your focus; `start` (the new-agent sheet, a
-- project card's line) then gives it the message through `ask` at once, and
-- Tern holds it until omp can take it. `cx.agents:start` takes a prompt too,
-- but it shows the new tab (probed 2026-11-01), so the roster would leave
-- the view. With `file` (a project card's past session, or a background
-- agent brought here), omp resumes that session the same way. `cwd` must be a
-- folder: Tern opens a tab whose folder is missing or not a full path in the
-- home folder instead, with no error (probed 2026-11-01), and `exists` of
-- `<dir>/.` is true only for a folder.
local function open_omp(cx: any, cwd: string, file: string?, options: { worktree: boolean?, model: string?, thinking: string? }?, feed: boolean?): (number?, string?)
	if Cross.FolderMove.fenced(cwd) then return nil, "This folder is moving" end
	local found, is_dir = pcall(tern.fs.exists, cwd .. "/.")
	if string.sub(cwd, 1, 1) ~= "/" or not found or is_dir ~= true then
		-- A session closed before its folder moved is on the project's card with its new file.
		return nil, if file ~= nil then "Its folder moved or is gone: " .. cwd .. ". If it moved, open the session from its project's card in Projects" else "no such directory: " .. cwd
	end
	local blocked = Jump.away(cx) or (if file ~= nil then Cross.resume_blocker(file) else nil)
	if blocked ~= nil then
		return nil, blocked
	end
	local command, failure
	if file ~= nil then
		command = "omp --resume " .. simul.shell_quote(file)
	else
		command, failure = Cross.start_command(options, feed)
	end
	if command == nil then
		return nil, failure
	end
	tern.log.warn("simul: open omp command", command)
	local ok, pane = pcall(function()
		return cx.layout:new_tab({ cwd = cwd, command = command }, { focus = false })
	end)
	if not ok then
		return nil, plain_error(pane)
	end
	if pane == nil then
		return nil, "Tern did not open the tab"
	end
	return pane, nil
end

-- The calls that reach agents and panes (`lib/actions.luau` Verbs): each
-- takes the callback's fresh `cx`, and none raises. lib/actions.luau loads only
-- when an outbox holds records (`act_for`), so these carry no annotation of
-- its types: `Actions.handle` checks the context that holds them.
local real_verbs = {
	-- Tern's `ask` clears omp's composer before it submits, keeping what was
	-- typed there only in omp's recall (omp 18.20.3 `custom-editor.ts`
	-- `clearDraftForRecall`): a text you began in the pane left the screen.
	-- With text there, the send goes through the composer instead, which puts
	-- that text back after the submit (`through_composer`). Not when that text
	-- holds an attachment (lib/omp_words.luau `has_attachment`): the composer
	-- path would refuse, and `ask` keeps all of it in omp's recall.
	-- Tern 1.0.2's `try_ask` submits as `ask` does and says whether it typed
	-- the text ("accepted") or only holds it for a pane that is not ready
	-- ("queued"), where it can still fail: the third value. Tern 1.0.1 has
	-- `ask` alone.
	ask = function(cx: any, pane: number, text: string, literal: boolean?, rewound: string?, resend: boolean?): (boolean, string?, boolean?)
		if Cross.MoveWindow.fenced_pane(cx, pane) then return false, "This folder is moving" end
		-- The card's own Edit & resend waits for omp (lib/rewound.luau): a
		-- send now would land in the conversation omp is about to leave.
		local Rewound = require("./lib/rewound")
		if not literal and Rewound.rewinding(pane) then
			return false, Rewound.WAIT
		end
		-- A pane Tern hibernated shows a frozen composer that drops edits and
		-- submits: only `cx.agents:ask` wakes the pane and keeps the text.
		local listed = Model.by_pane(agents, pane)
		local asleep = listed ~= nil and listed.sleep == "asleep"
		local field = nil
		if not asleep then
			local found, _, dock = read_composer(cx, pane)
			local away = simul.elsewhere(dock, simul.submit_use(text))
			if away ~= nil then
				return false, away
			end
			field = if literal then nil else found
		end
		local typed = if field ~= nil then field.text else ""
		-- The prompt a rewind gave back (lib/rewound.luau), when the card's
		-- text stands for it, is no text you began: the send takes its place,
		-- and omp keeps it in its recall.
		local consumed = Rewound.consumes(pane, typed, rewound)
		-- A resend's edit (lib/resend.luau) goes only into the conversation
		-- omp rewound to: omp's composer still holds that rewind's message,
		-- and its pane's newest message of yours is no longer it (a hook can
		-- cancel the rewind, omp's Undo can return before the send).
		if resend then
			local held = Rewound.held(pane)
			if not consumed or held == nil then
				return false, "omp has left that point in the session; your text stays"
			end
			local read, top = pcall(function()
				return cx.session:surface(pane, { as = "table", root = "main", depth = 1, nodes = 5000 })
			end)
			local left = read and Rewound.left(top, function(id: string): any
				local ok, row = pcall(function()
					return cx.session:surface(pane, { as = "table", root = id, depth = 4, nodes = 200 })
				end)
				return if ok then row else nil
			end, held)
			if not left then
				return false, "omp did not rewind; your text stays"
			end
		end
		if consumed then
			typed = ""
		end
		if string.find(typed, "%S") ~= nil and not require("./lib/omp_words").has_attachment(typed) then
			return through_composer(cx, pane, text, function(composer: simul.Composer)
				cx.session:event(pane, { ev = "action", id = composer.id, act = "submit", sf = composer.sf })
			end, rewound)
		end
		local admitted: string? = nil
		local ok, err = attempt(function()
			close_btw(cx, pane)
			local conversations: any = cx.agents
			local has, try_ask = pcall(function() return conversations.try_ask end)
			if has and try_ask ~= nil then
				admitted = conversations:try_ask(pane, text).status
			else
				conversations:ask(pane, text)
			end
		end)
		if admitted == "busy" then
			return false, "another message is pending"
		elseif admitted == "exited" then
			return false, "the agent has exited"
		end
		if ok and consumed then
			if resend then
				Rewound.resent(pane, text)
			end
			Rewound.forget(pane)
		end
		return ok, err, admitted == "queued"
	end,
	steer = function(cx: any, pane: number, text: string, rewound: string?): (boolean, string?)
		if Cross.MoveWindow.fenced_pane(cx, pane) then return false, "This folder is moving" end
		return through_composer(cx, pane, text, function(field: simul.Composer)
			cx.session:event(pane, { ev = "action", id = field.id, act = "submit", sf = field.sf })
		end, rewound)
	end,
	follow_up = function(cx: any, pane: number, text: string, rewound: string?): (boolean, string?)
		if Cross.MoveWindow.fenced_pane(cx, pane) then return false, "This folder is moving" end
		-- omp's `app.message.followUp` chord (⌃Q unless its keybindings say
		-- otherwise): another key would leave the text in omp's field.
		local OmpKeys = require("./lib/omp_keys")
		local found, record = pcall(tern.kv.get, "omp_keys")
		-- The pane's own omp names its keys in its feed; kv holds those of
		-- whichever omp wrote last.
		local listed = Model.by_pane(agents, pane)
		local session = if listed ~= nil then listed.omp_session else nil
		local feed = if session ~= nil then require("./lib/remote_window").file(tern, session, pane) else nil
		if type(feed) == "table" and (feed.pane == nil or feed.pane == pane) and type(feed.keys) == "table" then
			found, record = true, feed.keys
		end
		local _, bytes = OmpKeys.typeable(OmpKeys.read(if found then record else nil).follow_up)
		if bytes == nil then
			return false, "Simul cannot type omp's follow-up key: send the follow-up in the pane"
		end
		return through_composer(cx, pane, text, function(_field: simul.Composer)
			cx:run(pane, bytes :: string)
		end, rewound, true)
	end,
	-- omp's Edit puts its newest queued message before the composer's text
	-- (omp 19.8.14 `#restoreEntriesToEditor`: the two joined by a blank line,
	-- an empty composer left out; a follow-up into an empty composer comes as
	-- `=> text`, a builtin command or a skill as typed). One `edit` then puts
	-- back what was typed there, so the message leaves omp (the events reach
	-- omp in order, as in through_composer). omp drops an edit whose `len` is
	-- not its field's, so of the two for an empty composer one applies.
	recall = function(cx: any, pane: number, text: string): (boolean, string?)
		if Cross.MoveWindow.fenced_pane(cx, pane) then return false, "This folder is moving" end
		local ok, tree = pcall(function()
			return cx.session:surface(pane, simul.DOCK_READ)
		end)
		if not ok then
			return false, "its pane cannot be read"
		end
		-- A cut read may leave out omp's newest queued message, which its Edit
		-- gives back whichever row it is on.
		if simul.cut(tree) then
			return false, simul.CUT_READ
		end
		local away = simul.elsewhere(tree)
		if away ~= nil then
			return false, away
		end
		local field = simul.composer(tree)
		if field == nil then
			return false, "its pane shows no omp composer"
		end
		local queue = simul.queue(tree)
		local last = simul.queue_next(queue)
		-- omp trimmed the message when it took it (JavaScript's trim): its row
		-- and its Edit give it without the white space at its ends.
		local held = Contracts.composer_body(text, 1)
		if last == nil or last.edit == nil then
			return false, "omp holds no queued message"
		elseif last.text ~= require("./lib/omp_words").queue_text(held) then
			return false, "it is not omp's newest queued message"
		end
		-- Edit always pops the newest message. The row ids identify controls,
		-- not submissions, so equal rows cannot tell us which one we sent.
		for _, item in queue do
			if item ~= last and item.text == last.text then
				return false, "more than one queued message matches: check the queue in the pane"
			end
		end
		local saved = field.text
		-- Alt+Up can leave just one equal row. Check the returned block even
		-- before the feed catches up, and both claims if the draft changed.
		local function returned(prefix: string): boolean
			local len = #prefix + #held
			return (#saved == len or string.sub(saved, len + 1, len + 2) == "\n\n")
				and string.find(saved, prefix .. held, 1, true) == 1
		end
		if returned("") or returned("=> ") then
			return false, "the message is also in omp's field: check the queue in the pane"
		end
		local listed = Model.by_pane(agents, pane)
		local session = if listed ~= nil then listed.omp_session else nil
		if session ~= nil then
			local feed = require("./lib/remote_window").file(tern, session, pane)
			local receipts = require("./lib/feed").receipts(feed, session, os.time(), pane)
			if receipts ~= nil and #receipts > 1 then
				local fp = require("./lib/actions").fingerprint(held)
				local found = false
				for _, receipt in receipts do
					if receipt.state == "held" and receipt.fp == fp then
						if found then return false, "more than one send matches: check the queue in the pane" end
						found = true
					end
				end
			end
		end
		-- omp merges a follow-up with a queued draft into one numbered list.
		if not last.steer and string.match(saved, "^%s*[-=]>") ~= nil then
			return false, "omp's field holds a queued draft: send or clear it in the pane first"
		end
		return attempt(function()
			cx.session:event(pane, { ev = "action", id = last.edit, act = "queue.edit", sf = field.sf })
			local function put_back(now: string)
				local len = Ask.utf16_len(now)
				cx.session:event(pane, { ev = "edit", id = field.id, from = 0, to = len, text = saved, cursor = Ask.utf16_len(saved), len = len, sf = field.sf })
			end
			if saved ~= "" then
				put_back(held .. "\n\n" .. saved)
			else
				-- omp gives a follow-up back into an empty field as `=> text`,
				-- a command or skill as it is; only the edit with the field's
				-- own length applies.
				if not last.steer then
					put_back("=> " .. held)
				end
				put_back(held)
			end
		end)
	end,
	-- omp's Edit & resend on its newest user message, when that message is
	-- `text` as the card shows it: omp goes back to before the message (omp
	-- 19.4 in a new session, omp 19.5 on a new branch of the same one) and
	-- puts the message in its composer (an `action` event on the message's
	-- pen does what a click does; probed 2026-12-05, omp 19.4.4; 2026-12-11,
	-- omp 19.5.0). The card's field shows the prompt from the next list on
	-- (lib/rewound.luau).
	edit_turn = function(cx: any, pane: number, text: string): (boolean, string?)
		if Cross.MoveWindow.fenced_pane(cx, pane) then return false, "This folder is moving" end
		-- omp drops its queued messages when it rewinds: a send that waits
		-- there would never arrive.
		local docked, dock = pcall(function()
			return cx.session:surface(pane, simul.DOCK_READ)
		end)
		if not docked or simul.cut(dock) then
			return false, "its pane cannot be read"
		end
		local away = simul.elsewhere(dock)
		if away ~= nil then
			return false, away
		elseif #simul.queue(dock) > 0 then
			return false, "omp holds queued messages: let them go first"
		end
		local read, top = pcall(function()
			return cx.session:surface(pane, { as = "table", root = "main", depth = 1, nodes = 5000 })
		end)
		if not read then
			return false, "its pane cannot be read"
		end
		local Rewound = require("./lib/rewound")
		local pen, full, why = Rewound.target(top, function(id: string): any
			local ok, row = pcall(function()
				return cx.session:surface(pane, { as = "table", root = id, depth = 4, nodes = 200 })
			end)
			return if ok then row else nil
		end, text)
		if pen == nil then
			return false, why
		end
		local ok, err = attempt(function()
			cx.session:event(pane, { ev = "action", id = pen, act = "edit-turn", sf = Ask.surface_id(top) })
		end)
		if ok then
			Rewound.arm(pane, full, os.time())
		end
		return ok, err
	end,
	-- The rewind page (lib/rewind_page.luau): omp's own rewind page in the
	-- agent's pane, opened (`open`; nothing may wait in omp's queue, which a
	-- rewind drops) or read and stored for the roster under `key`. The third
	-- value says the open went and the read waits for omp's page
	-- (Actions `check_rewinds`).
	-- The third value: true when it opened omp's page, "read" when the page
	-- showed already (its read waits for the receipt poll either way).
	rewind_read = function(cx: any, pane: number, want: number, key: string, req: string, gen: string, open: boolean?): (boolean, string?, (boolean | string)?)
		if Cross.MoveWindow.fenced_pane(cx, pane) then return false, "This folder is moving" end
		local RewindPage = require("./lib/rewind_page")
		local function surface(opts: any): any
			return cx.session:surface(pane, opts)
		end
		if open then RewindPage.own(key, gen, pane) end
		if RewindPage.overlay(surface) == nil then
			if not open then return false, RewindPage.CLOSED end
			local docked, dock = pcall(function()
				return cx.session:surface(pane, simul.DOCK_READ)
			end)
			if not docked or simul.cut(dock) then
				return false, "its pane cannot be read"
			elseif #simul.queue(dock) > 0 then
				return false, "omp holds queued messages: let them go first"
			end
			local opened, why = RewindPage.open_overlay(surface, function(ev: any) cx.session:event(pane, ev) end)
			return opened, why, opened
		end
		-- omp's page shows: its read waits for the receipt poll, which runs
		-- it in a timer call of its own (rewind_poll), not in this step.
		return true, nil, "read"
	end,
	-- A move on omp's rewind page: a node's own act or a key (RewindPage.Op).
	-- Returns omp's pick before it, which the read waits to see change.
	rewind_do = function(cx: any, pane: number, op: any): (boolean, string?, string?)
		if Cross.MoveWindow.fenced_pane(cx, pane) then return false, "This folder is moving" end
		local RewindPage = require("./lib/rewind_page")
		local function surface(opts: any): any
			return cx.session:surface(pane, opts)
		end
		local sf = RewindPage.overlay(surface)
		if sf == nil then return false, RewindPage.CLOSED end
		local before = RewindPage.pick_of(surface)
		local ok, err = attempt(function()
			if op.kind == "act" then
				cx.session:event(pane, { ev = "action", id = op.id, act = op.act, sf = sf })
			else
				cx:run(pane, RewindPage.KEYS[op.key])
			end
		end)
		return ok, err, before
	end,
	-- Rewind here on omp's rewind page, while omp's pick and page are those
	-- the roster showed; `cancel` closes omp's page instead.
	rewind_to = function(cx: any, pane: number, key: string, pick: string?, sf: string?, cancel: boolean?, going: boolean?): (boolean, string?, string?)
		local RewindPage = require("./lib/rewind_page")
		local function surface(opts: any): any
			return cx.session:surface(pane, opts)
		end
		if cancel then
			return attempt(function()
				RewindPage.close(key, pane, function(at: number): any
					return function(opts: any): any return cx.session:surface(at, opts) end
				end, function(at: number, ev: any) cx.session:event(at, ev) end,
				function(k: string, v: any) require("./lib/store").set(tern, k, v) end, going)
			end)
		end
		if Cross.MoveWindow.fenced_pane(cx, pane) then return false, "This folder is moving" end
		local now = RewindPage.overlay(surface)
		if now == nil then return false, RewindPage.CLOSED end
		if now ~= sf or pick == nil or not RewindPage.picked(surface, pick) then
			return false, RewindPage.MOVED
		end
		-- omp's pick goes again with the rewind, in the same input stream: a
		-- move still on its way to omp cannot change the target. The third
		-- value is the feed's last branch move, which the rewind must follow.
		local before = require("./lib/rewound").move_key(pane)
		local ok, err = attempt(function()
			cx.session:event(pane, { ev = "action", id = pick, act = "rewind-pick", sf = now })
			cx.session:event(pane, { ev = "action", id = "dock/0/actions/rewind", act = "rewind", sf = now })
		end)
		return ok, err, before
	end,
	-- The rewind on the card's read (lib/rewind_card.luau): the extension's
	-- outline of omp's session, stored for the roster at once.
	card_read = function(cx: any, pane: number, key: string, req: string, gen: string, session: string?): (boolean, string?)
		if Cross.MoveWindow.fenced_pane(cx, pane) then return false, "This folder is moving" end
		local RC = require("./lib/rewind_card")
		-- A wake an earlier read of this roster still waits for writes no more.
		RC.wakes[key] = { req = req, finished = true }
		return RC.save(tern, pane, key, req, gen, session)
	end,
	card_wake = function(cx: any, pane: number, key: string, req: string): (boolean, string?)
		if Cross.MoveWindow.fenced_pane(cx, pane) then return false, "This folder is moving" end
		local cli = tern_cli()
		if cli == nil then return false, "the host half has not found the Tern CLI" end
		return attempt(function()
			local RC = require("./lib/rewind_card")
			local window = cx:window_key()
			RC.wake(tern, key, req, RC.session_of(Model.by_pane(agents, pane)), function(done: (string?) -> ())
				Cross.Hibernate.wake(tern, window, cli, pane, done)
			end)
		end)
	end,
	-- Only when Tern lists the pane there and not here: in doubt an image
	-- goes. Another host can list the same pane number.
	remote = function(cx: any, pane: number): boolean
		local ok, hosts = pcall(function() return cx.hosts:list() end)
		local away = false
		for _, host in if ok and type(hosts) == "table" then hosts else {} do
			if table.find(host.panes, pane) ~= nil then
				if host.kind == "local" then return false end
				away = true
			end
		end
		return away
	end,
	unsure = function(cx: any, pane: number, now_s: number): boolean
		local agent = Model.by_pane(agents, pane)
		return Cross.Hibernate.unsure(pane, now_s, if agent ~= nil then agent.since else nil) or read_composer(cx, pane) == nil
	end,
	wake = function(cx: any, pane: number, state: { [string]: any }, now_s: number): (string?, string?)
		if Cross.MoveWindow.fenced_pane(cx, pane) then return "failed", "This folder is moving" end
		local ok, status, why = pcall(function()
			local agent = Model.by_pane(agents, pane)
			return Cross.Hibernate.step(tern, cx:window_key(), tern_cli(), pane, require("./lib/rewind_card").session_of(agent), state, now_s, agent ~= nil and agent.sleep == "asleep")
		end)
		if not ok then return "failed", plain_error(status) end
		if status == "ready" then Cross.poll_soon(0) end
		return status, why
	end,
	-- The rewind on the card's Rewind here or Undo: a request file and the
	-- extension's shortcut (lib/rewind_card.luau `RC.ask`). The third value
	-- is the request's nonce, which the check waits for.
	card_to = function(cx: any, pane: number, ask: any, session: string?): (boolean, string?, string?)
		if Cross.MoveWindow.fenced_pane(cx, pane) then return false, "This folder is moving" end
		local nonce, why = require("./lib/rewind_card").ask(tern, session, ask, function(bytes: string) cx:run(pane, bytes) end)
		return nonce ~= nil, why, nonce
	end,
	-- One look at a rewind page's pending ack (RewindPage.Check).
	rewind_poll = function(cx: any, check: any, now_s: number, now_ms: number): (string?, string?, any?)
		local RewindPage = require("./lib/rewind_page")
		local pane = check.pane
		local function surface(opts: any): any
			return cx.session:surface(pane, opts)
		end
		local function set(k: string, v: any) require("./lib/store").set(tern, k, v) end
		if check.kind == "wake" then
			local RC = require("./lib/rewind_card")
			local status, detail = RC.poll_wake(check, now_s, function(since: number?): (boolean, string?)
				return RC.save(tern, pane, check.key, check.req, check.gen, RC.session_of(Model.by_pane(agents, pane)), since)
			end)
			if status == "done" then
				-- The host's next look is up to 10 s away: Rewind here goes now.
				Cross.Hibernate.woke(pane, now_s)
				local agent = Model.by_pane(agents, pane)
				if agent ~= nil then agent.sleep = nil end
				Cross.poll_soon(0)
			end
			return status, detail
		end
		if check.card == true then
			local status, detail, answer = require("./lib/rewind_card").poll_go(tern, check, now_s, now_ms)
			if status ~= "done" or answer == nil then return status, detail end
			-- The extension's answer goes to the block with the ack
			-- (RC.absorb_go): the request's nonce (its Undo names it), and
			-- the message omp gave back, which the card's field takes at once
			-- (Reply.fill_rewound). A long one waits in the store under the
			-- roster's rewind key (the acks hold 32 KiB in all). Unless a
			-- draft typed in the pane kept omp's composer (`kept`), omp's
			-- composer holds the message too: the window links it at the poll
			-- this asks for now (lib/rewound.luau, as for the card's Edit &
			-- resend).
			local gave = if type(answer.gave) == "string" then answer.gave else nil
			if gave ~= nil and answer.kept ~= true then require("./lib/rewound").arm(pane, gave, os.time()) end
			local long = false
			if gave ~= nil and #gave > 4000 then
				long = pcall(set, check.key, {
					schema = Contracts.SCHEMA, at = os.time(), pane = pane, req = check.req, card = true, rows = {}, earlier = 0, gave = gave,
				})
				gave = nil
			end
			Cross.poll_soon(0)
			return status, detail, {
				card = true, nonce = check.nonce, gave = gave, long = if long then true else nil,
				attached = if type(answer.attached) == "boolean" then answer.attached else nil,
				kept = if answer.kept == true then true else nil,
			}
		end
		if check.kind ~= "go" and not RewindPage.current(check.key, pane) then
			-- Its block closed the page meanwhile: omp's page goes too when it
			-- opened late; a newer page of the roster stays as it is.
			if check.kind == "open" then
				local late = RewindPage.overlay(surface)
				if late ~= nil then
					cx.session:event(pane, { ev = "action", id = "dock/0/actions/cancel", act = "cancel", sf = late })
				end
			end
			RewindPage.forget(check.req)
			return "failed", RewindPage.CLOSED
		end
		local status, detail, moved = RewindPage.poll(surface, check, now_s, now_ms, function(): (boolean?, string?)
			-- The read runs in a timer call of its own, with its own 50 ms,
			-- not inside this step beside Simul's own work.
			return RewindPage.deferred(check.req, function(done: (boolean, string?) -> ())
				tern.timer(0, function(tcx: any?)
					-- Its check ended meanwhile (past WAIT_S): no late write.
					if not RewindPage.wanted(check.req) then return end
					if tcx == nil then return done(false, "Simul could not read omp's page") end
					local function read_pane(opts: any): any return tcx.session:surface(pane, opts) end
					-- omp's page changed meanwhile: this read is not for it.
					if RewindPage.overlay(read_pane) ~= RewindPage.read_on(check.req) then return done(false, RewindPage.CLOSED) end
					local ran, ok, why = pcall(RewindPage.save, read_pane, check.key, pane, check.want, check.req, check.gen, set)
					done(ran and ok, if ran then why else "Simul could not read omp's page: " .. tostring(ok))
				end)
			end, RewindPage.overlay(surface))
		end, function(at: number): boolean
			return require("./lib/rewound").moved_after(pane, at, check.before)
		end)
		if check.kind == "open" and status == "failed" and detail ~= RewindPage.CLOSED then
			-- With nothing to show, omp's page does not stay over its pane:
			-- only the page this read began on (Try again opens it again).
			local sf, was = RewindPage.overlay(surface), RewindPage.read_on(check.req)
			if sf ~= nil and sf == was then cx.session:event(pane, { ev = "action", id = "dock/0/actions/cancel", act = "cancel", sf = sf }) end
		end
		if status ~= nil then RewindPage.forget(check.req) end
		if check.kind == "go" and status == "done" then RewindPage.settled(pane) end
		if check.kind == "go" and status == "done" and RewindPage.is(check.key, check.sf) then
			-- omp closed its page when it rewound (a receipt of an earlier
			-- page leaves a newer one alone).
			RewindPage.close(check.key, pane, function(): any return surface end, function() end, set)
		end
		return status, detail, moved
	end,
	-- The new-agent form's message for a session it resumed, after what
	-- omp's composer holds (a blank line between), unsent. False while omp
	-- shows no composer yet: it is still starting. `claim` may refuse the edit.
	fill = function(cx: any, pane: number, text: string, claim: (string) -> boolean): (boolean, string?)
		if Cross.MoveWindow.fenced_pane(cx, pane) then return false, "This folder is moving" end
		local field, why = read_composer(cx, pane)
		if field == nil then
			return false, why
		end
		local saved = field.text
		if not claim(saved) then return false, "the message was not put in" end
		local now = if string.find(saved, "%S") ~= nil then saved .. "\n\n" .. text else text
		local len = Ask.utf16_len(saved)
		return attempt(function()
			cx.session:event(pane, { ev = "edit", id = field.id, from = 0, to = len, text = now, cursor = Ask.utf16_len(now), len = len, sf = field.sf })
		end)
	end,
	-- Undo on the card's mark of a rewind made in omp's pane: omp's `/resume`
	-- of the session it left (lib/rewound.luau `Rewound.from`), through its
	-- composer, which drops the message the rewind gave back while it still
	-- holds it as given (`rewound`, its Rewound.key): omp opens the old
	-- session whole, with an empty composer (probed 2026-12-05, omp 19.4.4;
	-- omp's own Undo lives in a toast no plugin can press). With `resend`,
	-- Undo on a card resend's "edited" mark: the session that resend's rewind
	-- left, while omp is still in the one it made and its composer is empty.
	undo_rewind = function(cx: any, pane: number, rewound: string?, resend: boolean?): (boolean, string?)
		if Cross.MoveWindow.fenced_pane(cx, pane) then return false, "This folder is moving" end
		local Rewound = require("./lib/rewound")
		-- `info`: why there is no session, or the text a resend sent.
		local from: string?, info: string? = nil, nil
		if resend then
			from, info = Rewound.resent_from(pane)
		else
			from = Rewound.from(pane)
		end
		if from == nil or string.match(from, "^[%w%-]+$") == nil then
			return false, info or "omp no longer holds that message"
		end
		-- The session Simul last heard of comes late: omp's pane itself must
		-- still end with the resend's message (another session or a later
		-- message of yours there, and Undo would go back from that).
		if resend then
			local read, top = pcall(function()
				return cx.session:surface(pane, { as = "table", root = "main", depth = 1, nodes = 5000 })
			end)
			local shows = read and Rewound.newest_is(top, function(id: string): any
				local ok, row = pcall(function()
					return cx.session:surface(pane, { as = "table", root = id, depth = 4, nodes = 200 })
				end)
				return if ok then row else nil
			end, info :: string)
			if not shows then
				return false, "omp has moved on from that edit: use /resume in omp"
			end
		end
		local field, unread = read_composer(cx, pane)
		if field == nil then
			return false, unread
		elseif resend and string.find(field.text, "%S") ~= nil then
			return false, "omp's field has text: use /resume in omp"
		elseif not resend and not Rewound.consumes(pane, field.text, rewound) then
			return false, "omp's field changed: use Undo in the pane"
		end
		local ok, err = through_composer(cx, pane, "/resume " .. from, function(composer: simul.Composer)
			cx.session:event(pane, { ev = "action", id = composer.id, act = "submit", sf = composer.sf })
		end, rewound)
		if ok and resend then
			Rewound.unresend(pane)
		end
		return ok, err
	end,
	transcript = function(cx: any, pane: number, last: number): { { role: string, text: string } }?
		local ok, messages = pcall(function()
			return cx.agents:transcript(pane, { last = last })
		end)
		if not ok or type(messages) ~= "table" then
			return nil
		end
		local out: { { role: string, text: string } } = {}
		for _, message in messages do
			if type(message.role) == "string" and type(message.text) == "string" then
				table.insert(out, { role = message.role, text = message.text })
			end
		end
		return out
	end,
	-- omp's own interrupt (its esc), through its composer: a sleeping pane's
	-- frozen composer drops it, where Tern's `cx.agents:interrupt` would send
	-- omp a Ctrl-C after the wake, which clears the field. An agent with no omp
	-- composer (Claude Code, Codex) gets the Ctrl-C. After a cut read, whose
	-- composer may lie past the read's end, Tern finds the composer itself
	-- since 1.0.2 (the first with `tern.git`); before, and in a sleeping pane,
	-- nothing is sent.
	interrupt = function(cx: any, pane: number): (boolean, string?)
		if Cross.MoveWindow.fenced_pane(cx, pane) then return false, "This folder is moving" end
		local field, why, dock = read_composer(cx, pane)
		local listed = Model.by_pane(agents, pane)
		local away = if listed ~= nil and listed.sleep == "asleep" then nil else simul.elsewhere(dock, "stop")
		if away ~= nil then
			return false, away
		end
		if why == simul.CUT_READ then
			if (tern :: any).git == nil or (listed ~= nil and listed.sleep == "asleep") then
				return false, why
			end
		end
		return attempt(function()
			if field ~= nil then
				cx.session:event(pane, { ev = "action", id = field.id, act = "interrupt", sf = field.sf })
			else
				cx.agents:interrupt(pane)
			end
		end)
	end,
	stop = function(cx: any, pane: number): (boolean, string?)
		if Cross.MoveWindow.fenced_pane(cx, pane) then return false, "This folder is moving" end
		return attempt(function()
			cx.agents:stop(pane)
		end)
	end,
	-- Tern's own alert for the pane (lib/alert.luau).
	seen = function(cx: any, pane: number)
		Alert.clear(cx, pane)
	end,
	-- A listed pane belongs here. The host found unlisted ones in the first
	-- window. Never try a second window after a refusal.
	close_parked = function(cx: any, pane: number, file: string, idle: boolean, review: Contracts.CloseReview?, done: (boolean, string?, any?) -> ()): (boolean, string?)
		local cli = tern_cli()
		if cli == nil then
			return false, "the host half has not found the Tern CLI"
		end
		local known = Model.by_pane(agents, pane)
		local name = if known ~= nil then known.name else tostring(pane)
		local key = if known ~= nil and known.unlisted then "" else cx:window_key()
		local args = Cross.close_args(CLOSE_SCRIPT, cli, key, pane, file, idle, review, "parked")
		local started, err = pcall(require("./lib/deadline").run, tern, args, { timeout_ms = 2 * CLOSE_TIMEOUT_MS }, function(result: ProcessResult, now_cx: WindowCx?)
			if result.status == 0 then
				unparked[pane] = os.time()
				dirty = true
				done(true, nil, now_cx)
				return
			end
			local reason = simul.clip(result.stderr or "", 120)
			if result.timed_out then
				reason = "tern close took longer than 20 s"
			elseif reason == "" then
				reason = string.format("exit %d", result.status)
			end
			done(false, reason, now_cx)
			tern.log.warn("simul: cannot close a parked pane", tostring(pane), reason)
			if now_cx then
				now_cx:toast("error", "Simul could not close " .. name, reason)
			end
		end)
		if not started then
			return false, "cannot run /bin/sh: " .. plain_error(err)
		end
		return true, nil
	end,
	-- A background agent here (BRING_SCRIPT, started here): once its pane in
	-- the closed window has closed and its omp exited, omp resumes the session
	-- in a new tab here, moved into its project's session
	-- (lib/project_session.luau), as a resumed past session is. Each failure is a
	-- toast, and `done` gets the end.
	-- `idle`: the pane closes only while it is not working (BRING_SCRIPT);
	-- one that started working, or that Tern cannot show idle, keeps
	-- working there, and its row says it works, so the next Bring reviews it.
	bring = function(cx: any, pane: number, window: string, cwd: string, file: string, idle: boolean, review: Contracts.CloseReview?, done: (boolean, string?, any?) -> (), lost: boolean?): (boolean, string?)
		if Cross.FolderMove.fenced(cwd, pane) then return false, "This folder is moving" end
		local cli = tern_cli()
		if cli == nil then
			return false, "the host half has not found the Tern CLI"
		end
		local found, is_dir = pcall(tern.fs.exists, cwd .. "/.")
		if string.sub(cwd, 1, 1) ~= "/" or not found or is_dir ~= true then
			return false, "no such directory: " .. cwd
		end
		-- Before the pane closes: a file that cannot be resumed must not stop the agent.
		-- So must a window that shows another host (`open_omp`).
		local blocked = Jump.away(cx) or Cross.resume_blocker(file)
		if blocked ~= nil then
			return false, blocked
		end
		local args = Cross.close_args(BRING_SCRIPT, cli, window, pane, file, idle, review, if lost then "lost" else "background")
		local started, err = pcall(require("./lib/deadline").run, tern, args, { timeout_ms = BRING_TIMEOUT_MS }, function(result: ProcessResult, now_cx: WindowCx?)
			if result.status ~= 0 then
				if lost then
					unparked[pane] = nil
					dirty = true
				elseif idle and result.status == 5 and not result.timed_out then
					Cross.background_works(pane, result.stderr or "")
				end
				local label = window_label(window)
				local limit_s = BRING_TIMEOUT_MS // 1000
				local function report(closed: boolean, title: string, reason: string, at: WindowCx?)
					tern.log.warn("simul: cannot bring a background agent here", tostring(pane), reason)
					if closed then
						-- Its pane is closed and nothing resumes it: its row goes.
						background_done(pane)
					end
					if at then
						at:toast("error", title, reason)
					end
					done(false, if closed then title else reason, at)
				end
				local closed, title, reason = simul.bring_failure(result.status, result.timed_out, result.stdout or "", result.stderr or "", label, limit_s)
				if result.timed_out and not closed then
					-- The CLI may have closed the pane and then hung: look for the pane.
					local probe = { cli, "process", tostring(pane), "--window", window, "--json" }
					local probing = pcall(tern.process.run, probe, { timeout_ms = CLOSE_TIMEOUT_MS }, function(found: ProcessResult, probe_cx: WindowCx?)
						local gone, gone_title, gone_reason = simul.bring_after_timeout(found.status, found.timed_out, found.stderr or "", label, limit_s)
						report(gone, gone_title, gone_reason, probe_cx or now_cx)
					end)
					if probing then
						return
					end
					closed, title, reason = simul.bring_after_timeout(-1, true, "", label, limit_s)
				end
				report(closed, title, reason, now_cx)
				return
			end
			background_done(pane)
			if now_cx == nil then
				tern.log.warn("simul: no window to resume a background agent in", tostring(pane))
				done(false, "Simul closed it there but had no window to resume it in")
				return
			end
			local opened, why = open_omp(now_cx, cwd, file)
			if opened == nil then
				-- Its pane there is closed: its session is a past one of its project now.
				local title = "Simul closed it in " .. window_label(window) .. " but could not resume it here"
				now_cx:toast("error", title, why)
				done(false, title, now_cx)
				return
			end
			Cross.to_session(now_cx, opened, cwd, "a brought agent")
			done(true, nil, now_cx)
		end)
		if not started then
			return false, "cannot run /bin/sh: " .. plain_error(err)
		end
		return true, nil
	end,
	-- A background agent's pane closed in its closed window
	-- (CLOSE_SCRIPT, started here), or a toast says why not.
	close_background = function(_cx: any, pane: number, window: string, file: string, idle: boolean, review: Contracts.CloseReview?, done: (boolean, string?, any?) -> ()): (boolean, string?)
		local cli = tern_cli()
		if cli == nil then
			return false, "the host half has not found the Tern CLI"
		end
		local args = Cross.close_args(CLOSE_SCRIPT, cli, window, pane, file, idle, review, "background")
		local limit = 2 * CLOSE_TIMEOUT_MS
		local started, err = pcall(require("./lib/deadline").run, tern, args, { timeout_ms = limit }, function(result: ProcessResult, now_cx: WindowCx?)
			if result.status == 0 then
				background_done(pane)
				done(true, nil, now_cx)
				return
			end
			local title = "Simul could not close it in "
			if idle and result.status == 5 and not result.timed_out then
				Cross.background_works(pane, result.stderr or "")
				title = "Simul did not close it in "
			end
			local reason = simul.clip(result.stderr or "", 120)
			if result.timed_out then
				reason = string.format("Tern took longer than %d s", limit // 1000)
				-- The pane may have closed: look again.
				pcall(require("./lib/kv").shared, tern, BACKGROUND_REQUEST_KEY, os.time())
			elseif reason == "" then
				reason = string.format("exit %d", result.status)
			end
			done(false, reason, now_cx)
			tern.log.warn("simul: cannot close a background pane", tostring(pane), reason)
			if now_cx then
				now_cx:toast("error", title .. window_label(window), reason)
			end
		end)
		if not started then
			return false, "cannot run /bin/sh: " .. plain_error(err)
		end
		return true, nil
	end,
	open = open_omp,
	loads_feed = function(cx: any, _cwd: string, done: (ok: boolean, why: string?, cx: any?) -> ()): (boolean, string?)
		-- What `open_omp` would refuse in any case comes first.
		local away = Jump.away(cx)
		if away ~= nil then return false, away end
		Cross.loads_feed(function(loads, now_cx) done(loads, nil, now_cx) end)
		return true, nil
	end,
	-- The session you are in: a start in a new folder keeps its agent there
	-- while git init runs.
	current_session = function(cx: any): number?
		local ok, id = pcall(function()
			return cx.sessions:current().id
		end)
		return if ok and type(id) == "number" then id else nil
	end,
	-- A new project's folder, made before `open_omp` (it refuses a missing
	-- folder): lib/new_folder.luau. Never on the phone, which runs no window
	-- half; its start reaches the Mac's.
	make_folder = function(cx: any, cwd: string): (boolean, string?)
		-- No folder stays behind for a tab that cannot open (`open_omp`).
		local away = Jump.away(cx)
		if away ~= nil then return false, away end
		return Cross.FolderMove.project_step(cwd, function()
			if tern.runtime.os == "ios" then return false, "a folder is made on the Mac" end
			return require("./lib/new_folder").prepare(tern.fs, cwd)
		end)
	end,
	-- A temp agent's folder: a new one in this user's own temporary folder,
	-- made by a shell (lib/new_folder.luau `temp_argv`, tools/private-dir.sh);
	-- `done` gets its full path.
	make_temp = function(cx: any, stamp: string, done: (ok: boolean, why: string?, cx: any?, cwd: string?) -> ()): (boolean, string?)
		if tern.runtime.os == "ios" then
			return false, "a folder is made on the Mac"
		end
		local away = Jump.away(cx)
		if away ~= nil then return false, away end
		local Folder = require("./lib/new_folder")
		local argv = Folder.temp_argv(tern.plugin.dir .. "/tools/private-dir.sh", stamp)
		local started, err = pcall(tern.process.run, argv, { timeout_ms = 5000 }, function(result: ProcessResult, now_cx: WindowCx?)
			local made, why = Folder.temp_result(result.status, result.timed_out, result.stdout, result.stderr, stamp)
			done(made ~= nil, why, now_cx, made)
		end)
		if not started then
			return false, "cannot run /bin/sh: " .. plain_error(err)
		end
		return true, nil
	end,
	-- `git init` in it, started here; `done` gets how it ended, with the
	-- callback's fresh `cx` (lib/actions.luau `Actions.dispatch` then opens omp).
	init_repo = function(_cx: any, cwd: string, done: (ok: boolean, why: string?, cx: any?) -> ()): (boolean, string?)
		return Cross.FolderMove.project_step(cwd, function()
			local Folder = require("./lib/new_folder")
			local started, err = pcall(tern.process.run, Folder.init_argv(cwd), { timeout_ms = 15000 }, function(result: ProcessResult, now_cx: WindowCx?)
				done(result.status == 0, if result.status == 0 then nil else Folder.init_failure(result.status, result.timed_out, result.stderr), now_cx)
			end)
			if not started then return false, "cannot run /bin/sh: " .. plain_error(err) end
			return true, nil
		end)
	end,
	-- Then its own bundles, written by Kit before omp opens there and reads them.
	use_bundles = function(_cx: any, cwd: string, bundles: { use: { string }, stop: { string } }, done: (ok: boolean, why: string?, cx: any?) -> ()): (boolean, string?)
		return Cross.FolderMove.project_step(cwd, function()
			return require("./lib/kit_cli").new_project(tern, cwd, bundles, done)
		end)
	end,
	can_worktree = function(cx: any, cwd: string, done: (ok: boolean, why: string?, cx: any?) -> ()): (boolean, string?)
		-- What `open_omp` would refuse in any case comes first.
		local away = Jump.away(cx)
		if away ~= nil then return false, away end
		local Worktree = require("./lib/new_worktree")
		Worktree.ask(tern, cwd, function(code, why: string?, now_cx: WindowCx?)
			local refusal = Worktree.refusal(code, why)
			done(refusal == nil, refusal, now_cx)
		end)
		return true, nil
	end,
	-- One of omp's own screens (/extensions, /context, /model, /settings) in
	-- `cwd`, as a card over the roster in pane `home` (lib/omp_card.luau).
	omp_screen = function(cx: any, cwd: string, screen: string, home: number, renew: boolean?): (number?, string?)
		if Cross.FolderMove.fenced(cwd) then return nil, "This folder is moving" end
		local found, is_dir = pcall(tern.fs.exists, cwd .. "/.")
		if string.sub(cwd, 1, 1) ~= "/" or not found or is_dir ~= true then
			return nil, "no such directory: " .. cwd
		end
		if string.match(screen, "^[a-z]+$") == nil then
			return nil, "no such screen: " .. screen
		end
		local pane, err = require("./lib/omp_card").open(tern, cx, home, cwd, screen, renew)
		return pane, if err ~= nil then plain_error(err) else nil
	end,
	close_omp_screen = function(cx: any, home: number)
		require("./lib/omp_card").dismiss(tern, cx, home)
	end,
	-- A shell tab in `cwd`, a folder, shown (the right-click entry: you asked
	-- for the terminal, so the focus moves to it).
	shell = function(cx: any, cwd: string): (number?, string?)
		local found, is_dir = pcall(tern.fs.exists, cwd .. "/.")
		if string.sub(cwd, 1, 1) ~= "/" or not found or is_dir ~= true then
			return nil, "no such directory: " .. cwd
		end
		local away = Jump.away(cx)
		if away ~= nil then return nil, away end
		local ok, pane = pcall(function()
			return cx.layout:new_tab({ cwd = cwd })
		end)
		if not ok then
			return nil, plain_error(pane)
		end
		if pane == nil then
			return nil, "Tern did not open the tab"
		end
		return pane, nil
	end,
	-- Tern's git block for the repo that holds `cwd`. An open git block of this
	-- window whose root holds it comes forward (`cx.git:open` reuses one only
	-- in the current tab); else the agent's pane `beside`, when given, comes
	-- forward and the block opens beside it, or the block opens as a new tab.
	git = function(cx: any, cwd: string, beside: number?): (boolean, string?)
		-- Find the Git repository before moving the view. Tern's Git block
		-- refuses a folder outside a repository. Check here so the error
		-- arrives before the view jumps to the agent.
		local repo: string? = cwd
		-- You asked for it, so it looks on the disk itself.
		local function on_disk(dir: string): boolean
			local found, yes = pcall(tern.fs.exists, dir .. "/.git")
			return found and yes == true
		end
		while repo ~= nil and not on_disk(repo) do
			local up = string.match(repo, "^(.*)/[^/]+$")
			repo = if up ~= nil and up ~= "" then up else nil
		end
		if repo == nil then
			return false, "no git repository in " .. cwd
		end
		local infos = pane_infos(cx)
		local ok, err = pcall(function()
			for id, info in infos do
				local root = info.path
				-- Tern may record /tmp as /private/tmp.
				local plain = if type(root) == "string" then (string.gsub(root, "^/private/", "/")) else nil
				if info.kind == "git" and plain ~= nil and plain ~= "" and (repo == plain or string.sub(cwd, 1, #plain + 1) == plain .. "/") then
					Jump.switch_to(cx, id, nil)
					cx.layout:focus(id)
					return
				end
			end
			-- An agent of another window has no pane here: a new tab, then.
			-- So does a parked one, which Tern's focus would unpark.
			local near = if beside ~= nil and infos[beside] ~= nil and cx.session:tab_of(beside) ~= nil then beside else nil
			if near ~= nil then
				Jump.switch_to(cx, near, nil)
				cx.layout:focus(near)
			end
			require("./lib/step").next(cx.git:open(cwd, { how = if near ~= nil then "beside" else "tab" }), function(_pane: any, failure: any, now_cx: any)
				if failure ~= nil and now_cx ~= nil then
					now_cx:toast("error", "Simul could not open the git block", plain_error(failure))
				end
			end)
		end)
		if not ok then
			return false, plain_error(err)
		end
		return true, nil
	end,
	-- Tern's Files pane (the file tree) for the agent pane `pane`'s folder: the
	-- pane's session and tab come forward and it takes the focus, then the
	-- pane shows (built-in command `files`); it lists the focused block's
	-- folder, so it shows the agent's. A root the user pinned stays pinned
	-- (Tern's own rule: the pane follows the focused block only unpinned).
	files = function(cx: any, pane: number): (boolean, string?)
		local infos = pane_infos(cx)
		if infos[pane] == nil then
			return false, "no pane " .. tostring(pane) .. " in this window"
		end
		local ok, err = pcall(function()
			Jump.switch_to(cx, pane, nil)
			cx.layout:focus(pane)
			cx:command("files")
		end)
		if not ok then
			return false, plain_error(err)
		end
		return true, nil
	end,
	-- Moves the pane to a new tab of `session` without switching your view.
	move_to_new_tab = function(cx: any, pane: number, session: number?): (boolean, string?)
		local ok, tab, err = pcall(function()
			return cx.layout:move_to_new_tab(pane, session, { focus = false })
		end)
		if not ok then
			return false, plain_error(tab)
		end
		if tab == nil then
			return false, if type(err) == "string" then err else "Tern did not move it"
		end
		return true, nil
	end,
	-- Moves a pane just opened for `cwd` into its project's session, made when
	-- none is named like the project (lib/project_session.luau), without
	-- switching your view. A failure is logged; the agent runs on where it opened.
	to_project = function(cx: any, pane: number, cwd: string, done: ((ok: boolean, why: string?) -> ())?): (boolean, string?)
		return Cross.to_session(cx, pane, cwd, if done ~= nil then "an agent" else "a new agent", done)
	end,
	-- `cx.agents:get` gives only a handle (`pane`, `tocarly`; Tern 0.9.12), so
	-- the listing is the one place that carries `delivery_error`.
	delivery_error = function(cx: any, pane: number): string?
		local ok, items = pcall(function()
			return cx.agents:list()
		end)
		if ok and type(items) == "table" then
			for _, item in items do
				if item.pane == pane then
					return str(item.delivery_error)
				end
			end
		end
		return nil
	end,
	-- A pane with a prompt Tern holds reads working, and so does the turn it
	-- starts. Tern typed it once the pane is idle, or the agent itself reports
	-- work: the row's `progress` (not in the SDK types) holds only what the
	-- program says, never Tern's own pending prompt, and `paused` is also a
	-- question before the turn. Tern drops the prompt of an agent that exits.
	-- A window that lost its session daemon (or a remote host) lists the
	-- agents there as exited, with an error and no exit status, or not at
	-- all, while they run on: Tern may have typed the prompt or dropped it,
	-- and a later look cannot tell which ("lost").
	held_prompt = function(cx: any, pane: number): (string?, string?)
		local ok, items = pcall(function()
			return cx.agents:list()
		end)
		if not ok or type(items) ~= "table" then
			return nil, nil
		end
		for _, item in items do
			if item.pane == pane then
				local why = str(item.delivery_error)
				if why ~= nil then
					return "failed", why
				end
				local state = str(item.state)
				if state == "exited" and str((item :: any).error) ~= nil and type((item :: any).exited) ~= "number" then
					return "lost", nil
				end
				local progress = (item :: any).progress
				local at_work = type(progress) == "table" and (progress.state == "indeterminate" or progress.state == "set")
				return if state == "exited" then "gone" elseif state == "idle" or (state == "working" and at_work) then "typed" else "pending", nil
			end
		end
		local Daemon = require("./lib/daemon_panes")
		local read, raw = pcall(tern.kv.get, Daemon.KEY)
		if not read then
			return nil, nil
		end
		if not Daemon.holds(raw, pane) then
			return "gone", nil
		end
		-- The daemon's list is up to a poll old. A window that shows another
		-- live pane of the daemon is attached: this one closed (the next list
		-- tells) or moved to another window.
		for _, item in items do
			if type(item.pane) == "number" and str(item.state) ~= "exited" and Daemon.holds(raw, item.pane) then
				return nil, nil
			end
		end
		return "lost", nil
	end,
	-- omp's receipts from the session's feed file (FEED.md §1, §4.11), read
	-- here at once: the host's feed poll runs on its own clock.
	receipts = function(_cx: any, session: string, pane: number): { any }?
		local Feed = require("./lib/feed")
		return Feed.receipts(require("./lib/remote_window").file(tern, session, pane), session, os.time(), pane)
	end,
	-- The receipts of the omp in `pane` from the feed it writes now.
	newest_receipts = function(cx: any, pane: number): { any }?
		if require("./lib/remote_window").where(cx, pane) ~= nil then return nil end
		local now = os.time()
		local value = require("./lib/send_guard").by_pane(tern, pane, now, true)
		return if value ~= nil then require("./lib/feed").receipts(value, value.session_id, now, pane) else nil
	end,
	session_now = function(cx: any, pane: number, pid: number?): string?
		if require("./lib/remote_window").where(cx, pane) ~= nil then return nil end
		local value = require("./lib/send_guard").by_pane(tern, pane, os.time(), true, pid)
		return if value ~= nil then value.session_id else nil
	end,
	-- Says to that omp which session the text typed next is for (FEED.md §4.17).
	expect = function(cx: any, session: string, pane: number, want: any): ((() -> ())?, string?)
		if require("./lib/remote_window").where(cx, pane) ~= nil then return nil end
		return require("./lib/send_guard").expect(tern, require("./lib/feed").read_file(tern, session), pane, want)
	end,
	-- What omp did with each compaction it was asked for (FEED.md §4.12), from the same file.
	compactions = function(_cx: any, session: string, pane: number): ({ any }?, number?, boolean?)
		local Feed = require("./lib/feed")
		return Feed.compactions(require("./lib/remote_window").file(tern, session, pane), session, os.time(), pane)
	end,
	-- What omp did with each `/btw <question>` it got (FEED.md §4.13).
	side_runs = function(_cx: any, session: string, pane: number): ({ any }?, number?)
		local Feed = require("./lib/feed")
		return Feed.side_runs(require("./lib/remote_window").file(tern, session, pane), session, os.time(), pane)
	end,
	-- The prompt marker for Stop and Close must pass the same session,
	-- pane and freshness checks as the model and run start.
	live_facts = function(_cx: any, session: string, pane: number): { model: string?, run_started: number?, effort: string?, turn_started: number? }?
		local Feed = require("./lib/feed")
		local Remote = require("./lib/remote_window")
		local value = Remote.file(tern, session, pane)
		local facts: { model: string?, run_started: number?, effort: string?, turn_started: number? }? = Feed.live_facts(value, session, os.time(), pane)
		if facts ~= nil then
			facts.turn_started = Remote.turn_started(pane, value, if turns_view ~= nil then turns_view.panes[tostring(pane)] else nil)
		end
		return facts
	end,
	-- A fresh read of one agent before an unsafe verb: `cx.agents:get` raises
	-- when the pane runs no agent, and the listing gives its state and
	-- directory. A pane in no tab counts as parked unless it waits for input,
	-- as in the poll. Nil and the reason when any read fails.
	agent = function(cx: any, pane: number): ({ state: string, cwd: string, session: number?, omp_session_file: string?, pid: number?, progressing: boolean? }?, string?)
		local got, failure = pcall(function()
			cx.agents:get(pane)
		end)
		if not got then
			return nil, plain_error(failure)
		end
		local listed_ok, items = pcall(function()
			return cx.agents:list()
		end)
		if not listed_ok or type(items) ~= "table" then
			return nil, plain_error(items)
		end
		for _, item in items do
			if item.pane == pane then
				local state = str(item.state) or "unknown"
				local session: number? = if type(item.session) == "number" then item.session else nil
				local seen_ok, info = pcall(function()
					return cx.session:pane(pane)
				end)
				if not seen_ok then
					return nil, plain_error(info)
				end
				if session == nil then
					local sessions_ok, found = pcall(function()
						local tab = cx.session:tab_of(pane)
						if tab ~= nil then
							for _, one in cx.session:sessions() do
								if table.find(one.tabs, tab) then
									return one.id
								end
							end
						end
						return nil
					end)
					if sessions_ok and type(found) == "number" then
						session = found
					end
				end
				local known = Model.by_pane(agents, pane)
				local parked = (info ~= nil and info.parked == true) or (known ~= nil and known.parked == true)
				-- A parked agent that asks you to act while it works keeps its
				-- state in the list (poll), as one that waits for input does.
				local asking = state == "working" and known ~= nil and known.state == "working" and known.parked == true
				if parked and state ~= "waiting_input" and not asking then
					state = "parked"
				end
				local progress = (item :: any).progress
				return { state = state, cwd = str(item.cwd) or "", session = session, omp_session_file = str((item :: any).omp_session_file),
					pid = if type(item.pid) == "number" then item.pid else nil,
					progressing = type(progress) == "table" and (progress.state == "indeterminate" or progress.state == "set") }, nil
			end
		end
		return nil, "the agent is gone"
	end,
	-- The ask dialog open in the pane, read again right before an answer.
	dialog = function(cx: any, pane: number): (Ask.Read?, boolean?)
		return read_dialog(cx, pane)
	end,
	-- One event to the pane's surface: omp takes it as a click or an edit in
	-- its dialog (proven in a 0.9.9 sandbox with real omps, 2026-11-02).
	event = function(cx: any, pane: number, ev: Ask.Event): (boolean, string?)
		if Cross.MoveWindow.fenced_pane(cx, pane) then return false, "This folder is moving" end
		return attempt(function()
			cx.session:event(pane, ev)
		end)
	end,
	-- Keys typed into the pane's terminal: omp's open dialog reads the arrows
	-- and `n` as keys (proven in a 0.9.9 sandbox with real omps 18.15,
	-- 2026-11-02, also with the agent's tab in the background).
	keys = function(cx: any, pane: number, text: string): (boolean, string?)
		if Cross.MoveWindow.fenced_pane(cx, pane) then return false, "This folder is moving" end
		-- omp's model and thinking chords change the subagent it shows.
		local listed = Model.by_pane(agents, pane)
		if listed == nil or listed.sleep ~= "asleep" then
			local _, _, dock = read_composer(cx, pane)
			local away = simul.elsewhere(dock, "keys")
			if away ~= nil then
				return false, away
			end
		end
		return attempt(function()
			cx:run(pane, text)
		end)
	end,
	-- A read of the pane's surface: what a slash command did shows in omp's
	-- own nodes (lib/commands.luau; probed 2026-11-11, omp 18.18.8).
	surface = function(cx: any, pane: number, opts: { [string]: any }): any?
		local ok, tree = pcall(function()
			return cx.session:surface(pane, opts)
		end)
		return if ok and type(tree) == "table" then tree else nil
	end,
}

-- The same calls over the fixture's stubs, which touch no real pane.
local fixture_verbs = {
	ask = function(_cx: any, pane: number, text: string): (boolean, string?, boolean?)
		return fixture.verbs.ask(pane, text)
	end,
	follow_up = function(_cx: any, pane: number, text: string): (boolean, string?)
		return fixture.verbs.follow_up(pane, text)
	end,
	steer = function(_cx: any, pane: number, text: string): (boolean, string?)
		return fixture.verbs.steer(pane, text)
	end,
	recall = function(_cx: any, pane: number, text: string): (boolean, string?)
		return fixture.verbs.recall(pane, text)
	end,
	edit_turn = function(_cx: any, pane: number, text: string): (boolean, string?)
		return fixture.verbs.edit_turn(pane, text)
	end,
	rewind_read = function(_cx: any, pane: number, want: number, key: string, req: string, gen: string): (boolean, string?, boolean?)
		local read, why = fixture.verbs.rewind_read(pane, want)
		if read == nil then
			return false, why
		end
		read.schema, read.at, read.pane, read.req, read.gen = Contracts.SCHEMA, os.time(), pane, req, gen
		require("./lib/store").set(tern, key, read)
		return true, nil
	end,
	rewind_do = function(_cx: any, pane: number, op: any): (boolean, string?, string?)
		return fixture.verbs.rewind_do(pane, op)
	end,
	rewind_to = function(_cx: any, pane: number, key: string, pick: string?, _sf: string?, cancel: boolean?, _going: boolean?): (boolean, string?)
		if cancel then
			require("./lib/store").set(tern, key, nil)
			return true, nil
		end
		return fixture.verbs.rewind_to(pane, pick)
	end,
	card_read = function(_cx: any, pane: number, key: string, req: string, gen: string, _session: string?): (boolean, string?)
		local data, why = fixture.verbs.card_outline(pane)
		if data == nil then return false, why end
		data.schema, data.at, data.pane, data.req, data.gen = Contracts.SCHEMA, os.time(), pane, req, gen
		require("./lib/store").set(tern, key, data)
		return true, nil
	end,
	card_wake = function(_cx: any, _pane: number, _key: string, _req: string): (boolean, string?)
		return false, "no pane of the fixture sleeps"
	end,
	remote = function(_cx: any, _pane: number): boolean return false end,
	unsure = function(_cx: any, _pane: number, _now_s: number): boolean
		return false
	end,
	wake = function(_cx: any, pane: number, state: { [string]: any }, now_s: number): (string?, string?)
		return fixture.verbs.wake_omp(pane, state, now_s)
	end,
	-- The fixture rewinds at once and answers at the check (by nonce).
	card_to = function(_cx: any, pane: number, ask: any, _session: string?): (boolean, string?, string?)
		local nonce = "fx-" .. tostring(tern.now())
		fixture.card_answers[nonce] = fixture.verbs.card_rewind(pane, ask.target, ask.undo == true)
		return true, nil, nonce
	end,
	-- The fixture answers at once: a move reads again, a rewind is done.
	rewind_poll = function(_cx: any, check: any, _now_s: number, _now_ms: number): (string?, string?, any?)
		if check.card == true then
			local answer = fixture.card_answers[check.nonce] or {}
			fixture.card_answers[check.nonce] = nil
			if answer.ok ~= true then return "failed", answer.why or "no answer" end
			return "done", nil, { card = true, gave = answer.gave, nonce = check.nonce }
		end
		if check.kind == "go" then
			require("./lib/store").set(tern, check.key, nil)
			return "done", nil
		end
		local read, why = fixture.verbs.rewind_read(check.pane, check.want)
		if read == nil then return "failed", why end
		read.schema, read.at, read.pane, read.req, read.gen = Contracts.SCHEMA, os.time(), check.pane, check.req, check.gen
		require("./lib/store").set(tern, check.key, read)
		return "done", nil
	end,
	fill = function(_cx: any, pane: number, text: string, claim: (string) -> boolean): (boolean, string?)
		if not claim("") then return false, "the message was not put in" end
		return fixture.verbs.fill(pane, text)
	end,
	undo_rewind = function(_cx: any, pane: number, _rewound: string?, _resend: boolean?): (boolean, string?)
		return fixture.verbs.undo_rewind(pane)
	end,
	transcript = function(_cx: any, pane: number, last: number): { { role: string, text: string } }?
		return fixture.verbs.transcript(pane, { last = last })
	end,
	interrupt = function(_cx: any, pane: number): (boolean, string?)
		fixture.verbs.interrupt(pane)
		return true, nil
	end,
	stop = function(_cx: any, pane: number): (boolean, string?)
		fixture.verbs.stop(pane)
		return true, nil
	end,
	seen = function(_cx: any, pane: number)
		fixture.verbs.seen(pane)
	end,
	-- The fixture's background agents leave its scenario; one brought here
	-- comes back as an idle agent with that title.
	bring = function(_cx: any, pane: number, _window: string, cwd: string, file: string, _idle: boolean, _review: Contracts.CloseReview?, done: (boolean, string?, any?) -> ()): (boolean, string?)
		local ok, err = fixture.verbs.bring(pane, cwd, file)
		if ok then
			background_done(pane)
			done(true)
		end
		return ok, err
	end,
	close_background = function(_cx: any, pane: number, _window: string, _file: string, _idle: boolean, _review: Contracts.CloseReview?, done: (boolean, string?, any?) -> ()): (boolean, string?)
		local ok, err = fixture.verbs.close_background(pane)
		if ok then
			background_done(pane)
			done(true)
		end
		return ok, err
	end,
	-- The fixture has no `tern close`: the parked agent exits, as a stop does.
	close_parked = function(_cx: any, pane: number, _file: string, _idle: boolean, _review: Contracts.CloseReview?, done: (boolean, string?, any?) -> ()): (boolean, string?)
		fixture.verbs.stop(pane)
		done(true)
		return true, nil
	end,
	open = function(_cx: any, cwd: string, file: string?, options: { worktree: boolean?, model: string?, thinking: string? }?): (number?, string?)
		local command, failure
		if file ~= nil then
			command = "omp --resume " .. simul.shell_quote(file)
		else
			command, failure = Cross.start_command(options, not fixture.no_extension())
		end
		if command == nil then
			return nil, failure
		end
		tern.log.warn("simul: fixture open omp command", command)
		local pane, err = fixture.verbs.open({ cwd = cwd, file = file, options = options, command = command })
		if pane == nil then
			return nil, err or "the fixture cannot open more agents"
		end
		return pane, nil
	end,
	-- A sandbox makes a new project's folder under /tmp only
	-- (lib/new_folder.luau): the form's root is the fixture's own folder there.
	make_folder = function(_cx: any, cwd: string): (boolean, string?)
		if string.sub(cwd, 1, 5) ~= "/tmp/" or string.find(cwd, "..", 1, true) ~= nil then
			return false, "the fixture makes folders under /tmp only: " .. cwd
		end
		return require("./lib/new_folder").prepare(tern.fs, cwd)
	end,
	-- A temp agent's folder: a new one in the user's own temporary folder, as
	-- outside a sandbox (a throwaway folder that belongs to no project).
	make_temp = function(cx: any, stamp: string, done: (ok: boolean, why: string?, cx: any?, cwd: string?) -> ()): (boolean, string?)
		return real_verbs.make_temp(cx, stamp, done)
	end,
	-- Before a new project's folder is made, its real place (links followed,
	-- by a shell) must lie under the sandbox's new-project root: a link in
	-- /tmp to a real folder passes a check of the typed path.
	guard_folder = function(_cx: any, cwd: string, done: (ok: boolean, why: string?, cx: any?) -> ()): (boolean, string?)
		local Folder = require("./lib/new_folder")
		local roots = { tern.getenv("SIMUL_FIXTURE_NEW_ROOT") or Folder.FIXTURE_ROOT }
		local started, err = pcall(tern.process.run, Folder.canon_argv(cwd, roots), { timeout_ms = 5000 }, function(result: ProcessResult, now_cx: WindowCx?)
			local ok, why = Folder.guard_result(result.status, result.stdout, cwd)
			done(ok, why, now_cx)
		end)
		if not started then
			return false, "cannot run /bin/sh: " .. plain_error(err)
		end
		return true, nil
	end,
	init_repo = function(cx: any, cwd: string, done: (ok: boolean, why: string?, cx: any?) -> ()): (boolean, string?)
		return real_verbs.init_repo(cx, cwd, done)
	end,
	-- Only into a sandbox's own Kit home, never the user's spheres file.
	use_bundles = function(cx: any, cwd: string, bundles: { use: { string }, stop: { string } }, done: (ok: boolean, why: string?, cx: any?) -> ()): (boolean, string?)
		if require("./lib/kit_cli").env(tern) == nil then return false, "the fixture has no Kit home" end
		return real_verbs.use_bundles(cx, cwd, bundles, done)
	end,
	-- The fixture's folders are not on disk (`gone`): only a real one is refused.
	can_worktree = function(cx: any, cwd: string, done: (ok: boolean, why: string?, cx: any?) -> ()): (boolean, string?)
		return real_verbs.can_worktree(cx, cwd, done)
	end,
	omp_screen = function(cx: any, cwd: string, screen: string, home: number, renew: boolean?): (number?, string?)
		return real_verbs.omp_screen(cx, cwd, screen, home, renew) -- a real folder only: the fixture's are not on disk
	end,
	close_omp_screen = function(cx: any, home: number)
		real_verbs.close_omp_screen(cx, home)
	end,
	shell = function(_cx: any, cwd: string): (number?, string?)
		return fixture.verbs.shell(cwd)
	end,
	-- The fixture's folders are not on disk; a real one (a repos line with
	-- SIMUL_LAYERS=real) opens Tern's real git block.
	git = function(cx: any, cwd: string, beside: number?): (boolean, string?)
		local found, is_dir = pcall(tern.fs.exists, cwd .. "/.")
		if found and is_dir == true then
			return real_verbs.git(cx, cwd, nil)
		end
		return fixture.verbs.git(cwd, beside)
	end,
	move_to_new_tab = function(_cx: any, pane: number, session: number?): (boolean, string?)
		local tab, err = fixture.verbs.move_to_new_tab(pane, session, { focus = false })
		return tab ~= nil, err
	end,
	-- The fixture's Tern sessions are canned: an agent goes to the one named
	-- like its project, and none is made.
	to_project = function(_cx: any, pane: number, cwd: string, done: ((ok: boolean, why: string?) -> ())?): (boolean, string?)
		local session = require("./lib/project_session").named(fixture.sessions(), fixture.PLACE_IO.project(cwd))
		if session == nil then
			return false, "the fixture makes no sessions"
		end
		local tab, err = fixture.verbs.move_to_new_tab(pane, session, { focus = false })
		if done ~= nil then done(tab ~= nil, err) end
		return tab ~= nil, err
	end,
	delivery_error = function(_cx: any, pane: number): string?
		return fixture.delivery_error(pane)
	end,
	held_prompt = function(_cx: any, pane: number): (string?, string?)
		local why = fixture.delivery_error(pane)
		if why ~= nil then
			return "failed", why
		end
		local agent = Model.by_pane(fixture.agents(os.time()), pane)
		return if agent == nil then "gone" elseif agent.state == "idle" then "typed" else "pending", nil
	end,
	agent = function(_cx: any, pane: number): ({ state: string, cwd: string, session: number? }?, string?)
		local agent = Model.by_pane(fixture.agents(os.time()), pane)
		if agent ~= nil then
			return { state = agent.state, cwd = agent.cwd, session = agent.session }, nil
		end
		return nil, "the agent is gone"
	end,
	dialog = function(cx: any, pane: number): (Ask.Read?, boolean?)
		return read_dialog(cx, pane)
	end,
	event = function(_cx: any, pane: number, ev: Ask.Event): (boolean, string?)
		return fixture.verbs.event(pane, ev)
	end,
	keys = function(_cx: any, pane: number, text: string): (boolean, string?)
		return fixture.verbs.keys(pane, text)
	end,
	-- The fixture models native side notes and their refusals, not other command outcomes.
	surface = function(_cx: any, pane: number, opts: { [string]: any }): any?
		return fixture.btw_surface(pane, opts.root)
	end,
}

local active_verbs: any = if fixture.enabled then fixture_verbs else real_verbs

-- What the matching acts of `lib/actions.luau` call. A callback that raises
-- gives the action the status `failed` with its message.

-- Shows an agent of another window: that window's Tern CLI call focuses its
-- pane there (`tern focus <pane> --window <key>`; the windows have their own
-- sessions, so no call of this window reaches it).
function Cross.jump(cx: WindowCx, pane: number, window: string)
	if fixture.enabled then
		cx:toast("info", "Stub agent", "In window " .. window)
		return
	end
	local cli = tern_cli()
	if cli == nil then
		error("the host half has not found the Tern CLI", 0)
	end
	local id = Jump.cli_pane(pane)
	if id == nil then
		cx:toast("error", "Simul cannot jump", "The agent is on another host")
		return
	end
	local key = Contracts.window_arg(window)
	local args = { cli, "focus", id, "--window", key }
	local started, err = pcall(tern.process.run, args, { timeout_ms = 5000 }, function(result: ProcessResult, now_cx: WindowCx?)
		if result.status == 0 then
			Jump.clear_reveal(tern, id, key)
		elseif now_cx ~= nil then
			now_cx:toast("error", "Simul cannot jump", plain_error(result.stderr))
		end
	end)
	if not started then
		error("cannot run the Tern CLI: " .. plain_error(err), 0)
	end
end

local function jump_agent(cx: WindowCx, pane: number, session: number?)
	local owner = Cross.owner[pane]
	if owner ~= nil and cx.session:pane(pane) == nil then
		Cross.jump(cx, pane, owner)
		return
	end
	local agent = Model.by_pane(agents, pane)
	reveal(cx, pane, session or (if agent ~= nil then agent.session else nil))
end

-- A hint for an agent of another window goes through that window's
-- All windows and roster checks, just like the regular action loop.
tern.route.link(Jump.route(jump_agent, function(cx: WindowCx, roster: number, remote: boolean)
	Perf.call(perf, "link", if remote then Cross.act_remote else Cross.act_now, cx, roster)
end))
tern.route.link(require("./lib/notes").route(function(): { any } return agents end, tern))
tern.route.link(function(link, cx)
	if string.sub(link.url, 1, #"tern-simul-move://") == "tern-simul-move://" then
		return require("./lib/v_move").simul_route(link, cx)
	end
	if string.sub(link.url, 1, #"tern-simul-tern://") == "tern-simul-tern://" then
		return require("./lib/tern_prefs").route(link, cx)
	end
	return require("./lib/own_tab").link(link, cx)
end)
tern.route.open(function(req, cx) return require("./lib/own_tab").file(req, cx) end)

-- `mode`: nil (dismiss), "snooze", "wake" (an agent that is dismissed or
-- snoozed goes back into the queue), "alert" (a snoozed agent's own wake
-- time, `alert`), or "crew-snooze" (a snooze of one of `group`'s members).
local function dismiss_agent(cx: WindowCx, pane: number, mode: string?, alert: string?, group: { id: string, panes: { number } }?, at: number?, card: simul.Card?)
	local agent = Model.by_pane(agents, pane)
	-- A press on a card that the pane has moved past does nothing: the card
	-- comes back with what it shows now.
	if card ~= nil and agent ~= nil and simul.card_late(if fixture.enabled then {} else load_since(), agent, card) then
		return
	end
	-- A crew's snooze sends one per member (lib/snooze.luau). One that lands
	-- after a member of its group woke is dropped: the group is back. One
	-- that left the queue because another member's snooze closed its message
	-- is snoozed with them while it idles, so it wakes with them; a card of
	-- its own that left the queue is not snoozed.
	local crew = mode == "crew-snooze"
	if crew then
		mode = "snooze"
		if group ~= nil and not fixture.enabled then
			if simul.woke(tern.kv.get(Contracts.CREW_WOKE_KEY), group.id) then
				return
			end
			local since = load_since()
			for _, member in group.panes do
				local entry = since[tostring(member)]
				if entry ~= nil and simul.acted(entry).woke_group == group.id then
					return
				end
			end
		end
	end
	-- A dismissal sent from a mid-turn request's card (lib/actions.luau):
	-- only that request, still open (`at`); a later request or a finished
	-- turn the card did not show stays in the queue.
	if mode == "request" then
		if agent ~= nil and agent.midturn ~= nil and agent.midturn.at == at and simul.mid_turn(agent) then
			dismiss_pane(cx, agent, mode, nil, nil, at)
			dirty = true
		end
		return
	end
	-- No snooze of a card that waits in the middle of its turn: nothing would
	-- bring it back (Snooze.targets does not offer it; the request can be newer).
	if mode == "snooze" and agent ~= nil and simul.mid_turn(agent) then
		return
	end
	if crew and agent ~= nil and not simul.needs_you(agent) then
		if agent.state == "idle" and agent.dismissed ~= true then
			dismiss_pane(cx, agent, mode, alert, group, nil, card)
			dirty = true
		end
		return
	end
	if mode == "alert" then
		if agent == nil or agent.snoozed ~= true then
			error("this agent is not snoozed", 0)
		end
	elseif mode == "wake" then
		if agent == nil or agent.dismissed ~= true then
			error("this agent is not snoozed", 0)
		end
		-- A late wake of an earlier snooze leaves a newer one alone: each wake
		-- names the snooze group it wakes ("" for a snooze without one).
		if group ~= nil and (agent.snooze_group or "") ~= group.id then
			return
		end
		-- A wake judged on an earlier dismissal (`at`) leaves a newer one
		-- alone: the card was dismissed again, maybe in another window, after
		-- the roster sent the wake. The stored dismissal is read fresh from
		-- the store that holds it: `since`, else an unlisted card's
		-- `background_done` mark. A lost write of this window goes back
		-- before the check, not between it and the wake's own write.
		if at ~= nil and not fixture.enabled then
			local read, times = require("./lib/kv").fresh(tern, SINCE_KEY)
			local entry = simul.since(if read then times else nil)[tostring(pane)]
			local stored: number? = if entry ~= nil then simul.acted(entry).dismissed_at else nil
			if stored == nil and agent.unlisted then
				local Background = require("./lib/background")
				local ok, raw = pcall(tern.kv.get, Background.DONE_KEY)
				local snooze = if ok then Background.snooze_of(raw, pane) else nil
				stored = if snooze ~= nil then snooze.at elseif ok then Background.done_at(raw, pane, nil) else nil
			end
			if stored ~= nil and stored > at then
				return
			end
		end
	elseif agent == nil or not simul.needs_you(agent) then
		error("this agent is not in the queue", 0)
	end
	dismiss_pane(cx, agent :: Agent, mode, alert, group, at, card)
	dirty = true
end

-- Restarts the targets the restart sheet froze when it opened (each with the
-- identity the block saw). The list may be a second old, so one more poll runs
-- first; then each target is read fresh and left out when its state, directory
-- or session changed, or when it can no longer restart. A feed update and an
-- agent Tern no longer draws can restart even on the newest omp. A feed
-- update requires an idle agent, even when Tern no longer draws it. So does
-- `idle` (one tap's restart of an agent the roster saw idle): both read the
-- agent once more just before omp stops (lib/restart.luau `run_feed`), so a
-- turn that started meanwhile is never stopped. A target whose background work
-- is not what the review named (`stops`; none for one tap) is left alone too.
function Cross.restart_reader(named: { [number]: string })
	return function(cx: WindowCx, pane: number, target: Agent): string
		if Cross.FolderMove.fenced(target.cwd, pane) then return "changed" end
		return Cross.Restart.check(tern, target, active_verbs.agent(cx, pane), named[pane], Model.by_pane(agents, pane))
	end
end
local function restart_agents(cx: WindowCx, targets: { { pane: number, identity: Contracts.Identity, stops: string? } }, restart_reason: "feed"?, idle: boolean?, done: (boolean, string?, any?, { number }?) -> ())
	local idle_only = restart_reason == "feed" or idle == true
	local named: { [number]: string } = {}
	safe_poll(cx)
	if last_error ~= nil then
		error("cannot restart from a stale roster: " .. last_error, 0)
	end
	local ready: { Agent } = {}
	local first_reason: string? = nil
	for _, target in targets do
		local fresh, failure = active_verbs.agent(cx, target.pane)
		local agent = Model.by_pane(agents, target.pane)
		local reason: string? = nil
		if fresh == nil then
			reason = failure or "the agent is gone"
		elseif fresh.state ~= target.identity.state then
			reason = "its state changed"
		elseif idle_only and fresh.state ~= "idle" then
			reason = "it is busy"
		elseif fresh.cwd ~= target.identity.cwd then
			reason = "its directory changed"
		elseif fresh.session ~= target.identity.session then
			reason = "its session changed"
		elseif agent == nil then
			reason = "the agent is gone"
		elseif agent.state ~= target.identity.state or agent.since ~= target.identity.since
			or agent.cwd ~= target.identity.cwd or agent.session ~= target.identity.session then
			reason = "its agent changed"
		elseif agent.launch ~= nil and target.identity.restart_pid ~= nil and agent.launch.pid ~= target.identity.restart_pid then
			reason = "its process changed"
		elseif agent.launch ~= nil and agent.launch.file ~= nil and target.identity.restart_session ~= nil
			and (require("./lib/feed").session_id(agent.launch.file) or agent.launch.file) ~= target.identity.restart_session then
			reason = "its session changed"
		elseif agent.stops ~= nil and agent.stops ~= target.stops then
			reason = "its background work changed"
		else
			reason = simul.restart_refusal(agent, restart_reason)
		end
		if target.stops ~= nil then named[target.pane] = target.stops end
		if reason == nil and agent ~= nil then
			table.insert(ready, agent)
		else
			first_reason = first_reason or reason
		end
	end
	if #ready == 0 then
		error("none of these agents can restart now" .. (if first_reason ~= nil then ": " .. first_reason else ""), 0)
	end
	restart(cx, ready, nil, named, done)
	dirty = true
end

-- Moves the idle omp of `pane`, on `session`, to another project's folder
-- (lib/session_move_window.luau). False and why when it does not start.
function Cross.session_move(cx: WindowCx, pane: number, session: string, to: string, done: (boolean, string?, any?, { number }?) -> ()): (boolean, string?)
	local agent = Model.by_pane(agents, pane)
	if agent == nil then return false, "the agent is gone" end
	local away = Jump.away(cx)
	if away ~= nil then return false, away end
	local left = agent.cwd
	local function fenced(): boolean return Cross.FolderMove.fenced(left, pane) or Cross.FolderMove.fenced(to) end
	if fenced() then return false, "This folder is moving" end
	local found, is_dir = pcall(tern.fs.exists, to .. "/.")
	if not found or is_dir ~= true then return false, "no such folder: " .. to end
	local Feed = require("./lib/feed")
	-- On the agent as the move left it: the last poll can name the old folder.
	local function check(check_cx: any, target: any): string
		if fenced() then return "changed" end
		return Cross.Restart.check(tern, target, active_verbs.agent(check_cx, target.pane), nil, target)
	end
	require("./lib/session_move_window").run(cx, pane, session, to, {
		timer = tern.timer,
		now = tern.now,
		agent = function(at: number): any? return Model.by_pane(agents, at) end,
		blocker = function(target: any): string?
			return simul.restart_blocker(target) or (if fenced() then "This folder is moving" elseif tern_cli() == nil then "the host half has not found the Tern CLI" else nil)
		end,
		check = check,
		look = function() pcall(require("./lib/kv").shared, tern, VERSIONS_REQUEST_KEY, os.time()) end,
		row = function(now_cx: any, at: number): any?
			local row = active_verbs.agent(now_cx, at)
			return if row ~= nil then { cwd = row.cwd, file = row.omp_session_file, state = row.state } else nil
		end,
		feed = function(id: string, at: number): any?
			local value = Feed.read_file(tern, id)
			if not Feed.fresh(value, os.time()) or value.session_id ~= id or value.pane ~= at or type(value.pid) ~= "number"
				or type(value.cwd) ~= "string" or type(value.session_file) ~= "string" then return nil end
			return { cwd = value.cwd, file = value.session_file, pid = value.pid, state = value.state }
		end,
		-- Through the composer: Tern lists an agent as working from an `ask` until
		-- its next turn, and these commands start none.
		ask = active_verbs.steer,
		restart = function(now_cx: any, target: any, ended: any)
			Cross.Restart.normal(now_cx, { target }, {
				api = tern, cli = tern_cli(), bin = versions_bin, locals = local_panes(now_cx), toast = false, quiet = true,
				read_agent = function(check_cx: any, _at: number, seen: any): string return check(check_cx, seen) end,
				done = ended, restarting = restarting, key = RESTARTS_KEY, since_key = SINCE_KEY,
				versions_key = VERSIONS_REQUEST_KEY, fence = Cross.FolderMove.fenced,
			})
		end,
		ready = function(now_cx: any, at: number): boolean return (read_composer(now_cx, at)) ~= nil end,
		place = function(now_cx: any, at: number, cwd: string, ended: (ok: boolean, why: string?) -> ())
			Cross.to_session(now_cx, at, cwd, "a moved agent", ended)
		end,
	}, done)
	return true, nil
end

-- Brings a parked agent back as the last tab of the current session. A
-- refusal raises, and the roster's notice says why (`bring_back`). A pane
-- that no window call reaches can still hold an omp: Tern 0.9.30 leaves a
-- pane in no tab when two layout commands race, and `tern move`, `dock`,
-- `focus`, the deck and a window restart all refuse it (sandbox,
-- 2026-11-22). Its session comes here instead: the pane closes and omp
-- resumes the session in a new tab, as a background agent is brought
-- (`real_verbs.bring`, which toasts a later failure). The host half's look
-- (kv `parked`, the first window's `tern inspect`) names the pane, its
-- session file and whether it works; the close ends a running turn, so a
-- fresh `tern inspect` of that window must still show the pane in no tab,
-- idle, on the same file just before it. That leaves the time of one
-- `tern inspect` for a turn to start; only Tern could close on a condition.
-- Only the first window does it: a pane parked in its deck is listed in no
-- tab as well, and only that window can unpark it with nothing lost, so
-- another window's refusal is no proof that the pane is out of reach.
local function unpark_agent(cx: WindowCx, pane: number, seen: string?): boolean
	local moved: boolean
	if fixture.enabled then
		moved = fixture.verbs.unpark(pane)
	else
		local ok, result = pcall(bring_back, cx, pane)
		moved = ok and result == true
		if not ok then
			local got, raw = pcall(tern.kv.get, PARKED_KEY)
			local entry = if got and type(raw) == "table" and type(raw.panes) == "table" then raw.panes[tostring(pane)] else nil
			local file = if type(entry) == "table" and type(entry.file) == "string" and entry.file ~= "" then entry.file else nil
			local cli = tern_cli()
			if file == nil or file ~= seen or type(entry.cwd) ~= "string" or cli == nil then
				error(result, 0)
			end
			local in_first, key = pcall(function() return cx:window_key() end)
			if not in_first or key ~= "" then
				error("out of reach here · b in the first window, or x closes it", 0)
			end
			if entry.working == true then
				error("out of reach while it works · b again when it is idle", 0)
			end
			-- omp writes its session file when its first turn ends: without one there is nothing to resume.
			local found, on_disk = pcall(tern.fs.exists, file)
			if not (found and on_disk == true) then
				error(result, 0)
			end
			local cwd: string = entry.cwd
			local started, err = pcall(tern.process.run, { cli, "inspect", "--window", "", "--json" }, { timeout_ms = 5000 },
				function(look: ProcessResult, now_cx: WindowCx?)
					local decoded, info = pcall(tern.json.decode, look.stdout or "")
					local live = if look.status == 0 and decoded then simul.parked_panes(info)[pane] else nil
					-- An omp that exited leaves only its pane's scrollback, which the close would lose.
					local exited = false
					if live ~= nil then
						for _, row in info.panes do
							if type(row) == "table" and row.pane == pane then
								exited = row.exited ~= nil and row.exited ~= false
							end
						end
					end
					local why = if live == nil or live.file ~= file then "it is no longer the parked agent"
						elseif exited then "its omp has exited · x closes it"
						elseif live.working then "it started working · b again when it is idle"
						elseif now_cx == nil then "no window to resume it in"
						else nil
					if why == nil then
						local brought, failure = real_verbs.bring(now_cx, pane, "", cwd, file, true, nil, function() end, true)
						why = if brought then nil else (failure or "could not restart it here")
					end
					if why ~= nil then
						tern.log.warn("simul: cannot resume a parked agent", tostring(pane), why)
						if now_cx ~= nil then
							now_cx:toast("error", "Simul could not bring it back", why)
						end
						return
					end
					-- Its row stays out while the pane closes and omp resumes.
					unparked[pane] = os.time()
					dirty = true
				end)
			if not started then
				error("cannot run tern inspect: " .. plain_error(err), 0)
			end
			moved = true
		end
	end
	if not moved then
		error("tern did not move it into a tab", 0)
	end
	dirty = true
	return true
end

-- Start every settings write from one fresh read. An appearance patch owns
-- only the fields edited in one project, even if another page edited that project too.
local function change_setting(_cx: WindowCx, name: string, value: any, base: string?, change: Contracts.ActionChange?)
	local kept = load_shared(true)
	local saved = if type(kept) == "table" then table.clone(kept) else {}
	if name == "actions" then
		if type(value) ~= "table" or #value > Contracts.LIMIT.actions then
			error(string.format("the quick actions must be a list of at most %d", Contracts.LIMIT.actions), 0)
		end
		local list: { Contracts.QuickAction } = {}
		for _, item in value do
			if type(item) ~= "table" or type(item.label) ~= "string" or type(item.prompt) ~= "string"
				or (item.when ~= nil and type(item.when) ~= "table") then
				error("each quick action must be a label, a prompt and a list of states", 0)
			end
			if (utf8.len(item.label) or #item.label) > Contracts.LIMIT.action_label or (utf8.len(item.prompt) or #item.prompt) > Contracts.LIMIT.action_prompt then
				error(string.format("a quick action holds at most %d characters of label and %d of prompt", Contracts.LIMIT.action_label, Contracts.LIMIT.action_prompt), 0)
			end
			local a = Contracts.action(item.label, item.prompt, item.when, item.mode)
			if a == nil then
				error("a quick action needs a label or a prompt", 0)
			end
			table.insert(list, a)
		end
		if not Contracts.apply_list(saved, name, list, base, change) then return end
	elseif name == "appearance" then
		local maps = {}
		Contracts.read_appearance_maps(maps, kept, value)
		local change, why = Contracts.appearance(maps, value)
		if not change then error(why or "invalid project appearance", 0) end
		if Contracts.has_appearance(maps, change) then return end
		Contracts.apply_appearance(saved, change, maps)
	elseif name == "pins" or name == "primary" then
		if type(value) ~= "table" then
			error("the " .. name .. " must be a table of project names", 0)
		end
		local read = (Contracts :: any)["read_" .. name](value)
		for project in value do
			if read[project] == nil then
				error(string.format("%s: a project name and a valid value, at most %d of them", name, Contracts.LIMIT.marks), 0)
			end
		end
		if not Contracts.apply_list(saved, name, read, base) then return end
	elseif name == "classify_model" then
		-- An omp role (`@smol`), a model selector or `off` (lib/model_pick.luau).
		if Contracts.read_model(value) ~= value then
			error("classify_model is an omp role (@name), a model (provider/id) or off", 0)
		end
		saved.classify_model = value
	elseif Contracts.CHOICES[name] ~= nil then
		if Contracts.read_choice(name, value) ~= value then
			local values: { string } = {}
			for _, option in Contracts.CHOICES[name] do
				table.insert(values, option[1])
			end
			error(name .. " must be one of " .. table.concat(values, ", "), 0)
		end
		saved[name] = value
	else
		local current = (settings :: any)[name]
		if type(current) ~= "boolean" then
			error("no such setting: " .. name, 0)
		end
		if value ~= nil and type(value) ~= "boolean" then
			error("a setting is on or off", 0)
		end
		saved[name] = if value == nil then not current else value
	end
	-- Migrate the pre-0.394 choices once. A present value this version
	-- cannot display still belongs to the version that wrote it.
	if saved.other_lanes == nil then saved.other_lanes = settings.other_lanes end
	require("./lib/kv").shared(tern, SETTINGS_KEY, saved)
	if (settings :: any)[name] ~= nil then (settings :: any)[name] = saved[name] end
	refresh_segments()
end

local function make_ctx(cx: WindowCx, pane: number, remote: boolean?)
	return {
		window = Contracts.window_name(cx:window_key()),
		gen = OWNER,
		now = os.time(),
		now_ms = tern.now(),
		roster_pane = pane,
		agents = agents,
		listed = Cross.listed == true,
		background = background,
		home = tern.getenv("HOME"),
		data = tern.plugin.data,
		read = function(path: string, max_bytes: number): string?
			local ok, text = pcall(tern.fs.read, path, max_bytes)
			return if ok and type(text) == "string" then text else nil
		end,
		verbs = active_verbs,
		dismiss = dismiss_agent,
		-- You read the agent's needs-you card in Simul (lib/read.luau): the
		-- spell that began at `at` counts as seen (`read`) at once on the bar
		-- and the roster's rail, and Tern's own alert for it goes as a
		-- dismissal's does (`Alert.clear`). A card of another spell is left
		-- alone: a late read never marks a newer one. False when this window
		-- has no such spell (the roster's pip shows the list's word again).
		mark_read = function(read_cx: WindowCx, read_pane: number, at: number, state: string?, asked: number?): boolean
			local agent = Model.by_pane(agents, read_pane)
			-- A mid-turn request's card: the read marks that request alone
			-- (simul.seen), not the working spell, and only the request the
			-- card showed (`asked`, its `at`): a late read of one that another
			-- request replaced marks neither. A read without `asked` is a
			-- finished turn's card's.
			local request = if agent ~= nil then agent.midturn else nil
			if asked ~= nil then
				if agent == nil or request == nil or request.at ~= asked or not simul.mid_turn(agent) or agent.since ~= at then
					return false
				end
			elseif agent ~= nil and simul.mid_turn(agent) then
				return false
			end
			if agent ~= nil and request ~= nil and request.at ~= nil and asked ~= nil and agent.since == at then
				if agent.request_read ~= request.at then
					if fixture.enabled then
						fixture.mark_request(read_pane, "request_read", request.at)
					else
						if not pcall(Cross.change_since, function(since) return simul.mark_request(since, read_pane, "request_read", request.at) end) then
							return false
						end
					end
					agent.request_read = request.at
					export(read_cx, os.time(), read_cx.session:focused())
					dirty = true
				end
				return true
			end
			if agent ~= nil and agent.read == true and agent.since == at then
				return true
			end
			if agent == nil or agent.since ~= at or (state ~= nil and agent.state ~= state) then
				return false
			end
			if fixture.enabled then
				fixture.read(read_pane)
			elseif agent.unlisted then
				-- No `since` spell, as for its dismissal (`dismiss_pane`).
				local Background = require("./lib/background")
				if not pcall(Cross.change, Background.DONE_KEY, function(raw) return Background.mark_read(raw, read_pane, at, os.time(), agent.omp_session_file) end) then
					return false
				end
			else
				local found, changed = false, false
				local stored = pcall(Cross.change_since, function(since)
					local marked, ok = simul.mark_read(since, read_pane, at, simul.activity(agent))
					found, changed = ok, ok and marked ~= since
					return if ok then marked else since
				end)
				if not stored or not found then
					return false
				end
				if changed then
					Alert.clear(read_cx, read_pane)
				end
			end
			agent.read = true
			export(read_cx, os.time(), read_cx.session:focused())
			dirty = true
			return true
		end,
		restart = restart_agents,
		session_move = if fixture.enabled then nil else Cross.session_move,
		unpark = unpark_agent,
		close_review = function(file: string, target: number)
			return require("./lib/actions").close_review(tern, file, target, os.time())
		end,
		settings = change_setting,
		toast = function(toast_cx: any, text: string, detail: string?)
			toast_cx:toast("error", text, detail)
		end,
		copy = function(copy_cx: any, text: string)
			copy_cx:copy(text)
		end,
		claim_fill = function(id: string?, kept: boolean): boolean
			return Cross.claim_fill(cx, id, kept)
		end,
		-- A `git init` ended: this roster's records are handled now.
		wake = function(wake_cx: any)
			pcall(Cross.act_now, wake_cx, pane)
		end,
		-- An answer went: its pane's next question shows at once.
		answered = function(_answered_cx: any, answered_pane: number)
			pcall(Cross.chase_dialog, answered_pane)
		end,
		-- An answer waits for omp to draw a step: the pane's chase
		-- hands this roster's records on to it (`Cross.chase_dialog`), also
		-- those of another window's roster (`remote`).
		waiting = function(_waiting_cx: any, waiting_pane: number)
			Cross.waiting[waiting_pane] = { roster = pane, remote = remote == true }
			local chase = Cross.chased[waiting_pane]
			if chase == nil or chase.done then
				pcall(Cross.chase_dialog, waiting_pane)
			end
		end,
	}
end

-- The outbox a block stored and the acks this window stored for it: whether
-- the read worked, and the value only as the current schema. A pass that could
-- not read either one does nothing, so an unread outbox or ack map is never
-- taken for an empty one.
local function read_outbox(pane: number): (boolean, Contracts.Outbox?)
	local ok, raw = pcall(tern.kv.get, Contracts.out_key(pane))
	if not ok then
		return false, nil
	end
	if type(raw) == "table" and raw.schema == Contracts.SCHEMA and type(raw.records) == "table" then
		return true, raw :: any
	end
	return true, nil
end

local function read_acks_at(key: string): (boolean, Contracts.Acks?)
	local ok, raw = pcall(tern.kv.get, key)
	if not ok then
		return false, nil
	end
	if type(raw) == "table" and raw.schema == Contracts.SCHEMA and type(raw.acks) == "table" then
		return true, raw :: any
	end
	return true, nil
end

-- When (`tern.now()`) each roster's receipts were last checked.
local receipt_at: { [string]: number } = {}

-- An early look neither waits for nor postpones the ordinary receipt step.
local function tick_receipts(cx: WindowCx, key: string, acks: Contracts.Acks, ctx: any, early: { [string]: boolean }?): (Contracts.Acks, boolean)
	if early == nil then
		local ms = tern.now()
		if ms - (receipt_at[key] or -math.huge) < TIME.receipt_poll_ms then return acks, false end
		receipt_at[key] = ms
	end
	local ticked, changed, visible = require("./lib/actions").tick(cx, acks, ctx, early)
	if changed then require("./lib/kv").set(tern, key, ticked) end
	return ticked, visible
end

-- The feed normally has proof before the next action step. Read the key
-- afresh: another step may already have settled or retired these sends.
function Cross.receipt_soon(pane: number, id: string)
	if Cross.paused.timer ~= nil then return end
	local waiting = Cross.receipt_wait[pane]
	if waiting ~= nil then
		waiting[id] = true
		return
	end
	local mine = { [id] = true }
	tern.timer(TIME.receipt_early_ms, function(cx: WindowCx?)
		Cross.receipt_wait[pane] = nil
		if cx == nil or cx.session:pane(pane) == nil then return end
		local key = Contracts.ack_key(pane)
		local ok, acks = read_acks_at(key)
		if not ok or acks == nil or acks.gen ~= OWNER or acks.window ~= Contracts.window_name(cx:window_key()) then return end
		for send in mine do
			local ack = acks.acks[send]
			if ack ~= nil and ack.dispatch ~= nil and (ack.status == "queued" or ack.status == "confirming") then
				local ticked, visible = tick_receipts(cx, key, acks, make_ctx(cx, pane), mine)
				require("./lib/handoffs").note(key, ticked)
				if visible then Cross.wake_roster(cx, pane) end
				return
			end
		end
	end)
	Cross.receipt_wait[pane] = mine
end

-- The resumed sessions' messages that waited for omp when the plugin last
-- stopped come back once (lib/actions.luau `restore_fills`), from a file in
-- the data folder; a read that fails is tried again at the next step.
function Cross.load_fills(cx: any)
	if Cross.fills_read then return end
	local Actions = require("./lib/actions")
	local data = tern.plugin.data
	if type(data) == "string" then
		local path = data .. "/" .. Contracts.fills_file(cx:window_key())
		local ok, saved, broken = pcall(require("./lib/whole_file").read, tern, path, 64 * Contracts.LIMIT.send_bytes)
		if not ok then return end
		if broken then tern.log.warn("simul: cannot decode the waiting messages; a copy is in " .. path .. ".broken") end
		Actions.restore_fills(saved)
	end
	Cross.fills_read = true
	Cross.starting = Cross.starting or Actions.watching()
end

-- Writes the waiting messages' changes (none left: the file goes), after
-- the read above, so an older load's messages are never written over. A
-- write that fails stays to do (`Actions.fills_kept` only after it worked).
function Cross.save_fills(cx: any)
	local Actions = require("./lib/actions")
	local saved = if Cross.fills_read then Actions.fills_saved() else nil
	local data = tern.plugin.data
	if saved == nil or type(data) ~= "string" then return end
	local path = data .. "/" .. Contracts.fills_file(cx:window_key())
	local ok = pcall(function()
		local Whole = require("./lib/whole_file")
		if next(saved) ~= nil then
			tern.fs.mkdir(data)
			Whole.write(tern, path, tern.json.encode(saved), 64 * Contracts.LIMIT.send_bytes)
		else
			Whole.remove(tern, path)
		end
	end)
	if ok then Actions.fills_kept() end
end

-- Mark the kept messages before the launch ack. For clipboard fallback
-- the file owns the retry; the ack only prevents replay from the outbox.
-- After the copy, a nil id commits the whole kept batch without another ack.
function Cross.claim_fill(cx: any, id: string?, kept: boolean): boolean
	local Actions = require("./lib/actions")
	if kept then
		Cross.save_fills(cx)
		if Actions.fills_saved() ~= nil then return false end
	end
	-- A record's id starts with its roster's pane.
	local roster = if id ~= nil then tonumber((string.match(id, "^(%d+)%."))) else nil
	if id == nil or roster == nil then return kept end
	local key = Contracts.ack_key(roster)
	local read, acks = read_acks_at(key)
	if not read then return false end
	local ack = if acks ~= nil then acks.acks[id] else nil
	local filling = if ack ~= nil then Actions.filling(ack) else nil
	if acks == nil or filling == nil then return kept end
	if filling == ack then return true end
	local Kv = require("./lib/kv")
	local marked = Kv.shallow(acks)
	marked.acks = Kv.shallow(acks.acks)
	marked.acks[id] = filling
	return (pcall(Kv.set, tern, key, marked))
end

-- One look at a roster's outbox: handles its new records and stores the acks,
-- sends what the acks say to send (the app sees the dispatch before `ask`;
-- the daemon may see only the result), and checks one pending receipt. Acks are
-- stored only when they changed. Nothing runs while the outbox and the acks
-- are both empty, nor when either could not be read.
--
-- A record that names a window (`Action.window`, an agent of another window)
-- is handled by that window only, which stores its acks under its own key
-- (`remote`: this window serves a roster of another window).
local function act_for(cx: WindowCx, pane: number, remote: boolean?)
	-- The action link can run before the first timer step: the waiting
	-- messages of the last load come back first, so a save never skips them.
	Perf.step(perf, "act read")
	Cross.load_fills(cx)
	local name = Contracts.window_name(cx:window_key())
	local key = if remote == true then Contracts.window_ack_key(pane, name) else Contracts.ack_key(pane)
	Cross.Cold.poll(tern, pane, name, agents, turns_view, fixture)
	local read_out, outbox = read_outbox(pane)
	local read_ack, held = read_acks_at(key)
	if not read_out or not read_ack then
		error(string.format("cannot read the actions of roster %d", pane), 0)
	end
	-- A rewind page whose block reloaded: omp's page closes (lib/rewind_page.luau).
	if remote ~= true and outbox ~= nil then
		local rewind_key = Contracts.rewind_key(pane)
		require("./lib/rewind_page").reap(rewind_key, outbox.gen, function(): any
			local ok, value = pcall(require("./lib/store").get, tern, rewind_key)
			return if ok then value else nil
		end, function(at: number)
			require("./lib/rewind_page").close(rewind_key, at,
				function(p: number): any return function(opts: any): any return cx.session:surface(p, opts) end end,
				function(p: number, ev: any) cx.session:event(p, ev) end,
				function(k: string, v: any) require("./lib/store").set(tern, k, v) end)
		end)
		-- omp's page shown again after a page closed mid-rewind closes too.
		require("./lib/rewind_page").linger(function(p: number): any return function(opts: any): any return cx.session:surface(p, opts) end end,
			function(p: number, ev: any) cx.session:event(p, ev) end, os.time())
	end
	if outbox ~= nil then
		local mine: { Contracts.Action } = {}
		for _, record in outbox.records do
			local target = record.window
			if (remote == true and target == name) or (remote ~= true and (target == nil or target == name)) then
				table.insert(mine, record)
			end
		end
		outbox = { schema = outbox.schema, block = outbox.block, gen = outbox.gen, records = mine }
	end
	local records = outbox ~= nil and #outbox.records > 0
	if not records and (held == nil or next(held.acks) == nil) and not require("./lib/actions").forming(pane) then
		require("./lib/handoffs").note(key, nil)
		if Cross.starting then
			local Actions = require("./lib/actions")
			Actions.watch_starts(cx, make_ctx(cx, pane, remote))
			Cross.starting = Actions.watching()
			Cross.save_fills(cx)
		end
		return
	end
	local Actions = require("./lib/actions")
	local ctx = make_ctx(cx, pane, remote)
	Perf.step(perf, "act handle")
	local acks, changed, outbox_ids = Actions.handle(cx, outbox, held, ctx)
	-- Record the launched pane before trying to save or deliver the message.
	changed = Actions.hold_fills(outbox, acks, ctx) or changed
	local wrote = changed
	if changed then
		require("./lib/kv").set(tern, key, acks)
	end
	Perf.step(perf, "act dispatch")
	local before = acks
	acks, changed = Actions.dispatch(cx, acks, ctx, outbox_ids)
	if changed then
		wrote = true
		require("./lib/kv").set(tern, key, acks)
	end
	Actions.watch_starts(cx, ctx)
	Cross.starting = Actions.watching()
	Cross.save_fills(cx)
	if Actions.finish_fills(acks, ctx) then
		wrote = true
		require("./lib/kv").set(tern, key, acks)
	end
	-- A slow receipt read can exhaust the link budget. Wake for the acks
	-- already stored before reading, then only for a new visible outcome.
	if remote ~= true and wrote then Cross.wake_roster(cx, pane) end
	Perf.step(perf, "act receipts")
	local visible
	acks, visible = tick_receipts(cx, key, acks, ctx)
	require("./lib/handoffs").note(key, acks)
	if remote ~= true and visible then Cross.wake_roster(cx, pane) end
	if remote ~= true and changed then
		for id, ack in acks.acks do
			if ack.dispatch ~= nil and (ack.status == "queued" or ack.status == "confirming") and before.acks[id].status == "sending" then
				Cross.receipt_soon(pane, id)
			end
		end
	end
	-- A rewind on the card waits: check it soon.
	if remote ~= true and require("./lib/rewind_card").pending(acks) then Cross.rewind_fast(cx, pane) end
end

-- The statuses of a send that has no final answer yet.
local PENDING: { [string]: boolean } = { sending = true, queued = true, confirming = true }

local function has_pending(acks: Contracts.Acks): boolean
	for _, ack in acks.acks do
		if PENDING[ack.status] == true or (ack.dispatch ~= nil and PENDING[ack.dispatch.state] == true) then
			return true
		end
	end
	return false
end

-- The roster panes this window served and that left the registry (or the
-- window), and when (`tern.now()`) each was first missed.
local serving: { [number]: boolean } = {}
local gone_at: { [number]: number } = {}

-- A roster that is gone still has its pending receipts checked, so a send the
-- block made right before it closed still ends in a final state. Once none is
-- pending, and `TIME.list_stale_s` have passed since the pane was first
-- missed (a block that only re-registers must not lose its keys), this window
-- stops serving it, and its list (`roster_v2:<pane>`) tells closed from moved:
-- the home window writes the list with its own gen at its first poll, and
-- again on each change.
--
-- - The list names another window (its `window` and another gen): the
--   roster is open and that window is its home now. Its block writes the
--   outbox (`Kv.set`, one writer, which a stamped delete from here would undo
--   again and again through `Kv.check`), and that window writes the acks and
--   the list: this window touches none, and keeps its memory of the records.
-- - The list is this window's (its gen, or an earlier generation of this
--   window half before a reload), or gone: no other window took the roster,
--   so it closed. The outbox, the acks and the list go: their
--   writers, the block and this window's service of it, are done. The outbox
--   goes with `Kv.set` (the block's key; never `Kv.shared`). A new home whose
--   window half did not poll for `TIME.list_stale_s` (hooks paused) loses
--   the outbox; its block writes it again at its next change. Each closed
--   roster left about 20 KB in kv.json for good before 0.49.
--
-- A roster that left this window, not only the registry, and is still in the
-- registry is reported closed (lib/registry.luau): this window got no
-- `pane_closed` for it (Tern 0.9.12 sends none for `tern close PANE`, and a
-- paused hook misses one), and its host half may never drop it. The host
-- keeps a pane that `tern.pane.list()` lists, so a moved roster stays.
--
-- A roster of another window (`remote`) that this window served for its
-- agents: only this window's acks go; the outbox and the list are its home
-- window's. A closed roster also leaves this half's memory of its records
-- (`Actions.forget`); a moved or remote one keeps it, so a final ack that
-- went before the block read it cannot make a second send.
local function wind_down(cx: WindowCx, pane: number, remote: boolean?, served: boolean?)
	local Actions = require("./lib/actions")
	local active, owner = Actions.forming(pane, os.time())
	-- A normal pass already serves this roster (or will in this step).
	-- Never send two steps against the same frame.
	if active and served then return end
	local name = Contracts.window_name(cx:window_key())
	local away = remote == true or (active and owner == name)
	local key = if away then Contracts.window_ack_key(pane, name) else Contracts.ack_key(pane)
	local read_ack, held = read_acks_at(key)
	if not read_ack then
		error(string.format("cannot read the actions of roster %d", pane), 0)
	end
	-- The agent stays here when the roster moves. Its window alone can
	-- finish the form, even with All windows off. Do not act on new records
	-- or dispatch an unrelated send from the old home.
	if active then
		local registered = table.find(roster_blocks(true), pane) ~= nil
		-- Tern can close a pane without `pane_closed`: the form cannot wait
		-- for the report below. A moved roster's list names its new window
		-- by now, and the host keeps a pane that Tern lists.
		local gone = gone_at[pane]
		if registered and remote ~= true and gone ~= nil and tern.now() - gone >= 4000 and cx.session:pane(pane) == nil then
			local ok_list, list = pcall(require("./lib/store").get, tern, Contracts.list_key(pane))
			if ok_list and (type(list) ~= "table" or list.window == nil or list.window == name) then
				pcall(require("./lib/registry").report, tern, cx:window_key(), pane, os.time())
			end
		end
		-- Older blocks only read the home ack. Keep their closed-pane
		-- behavior without writing over the new home's key.
		if not away and registered then return end
		local ok, outbox = read_outbox(pane)
		if not ok then error(string.format("cannot read the actions of roster %d", pane), 0) end
		if away then
			-- The remote wind-down removes this key after the roster has
			-- had time to take the answer, even without All windows.
			Cross.serving[pane], Cross.gone_at[pane] = true, nil
		end
		local acks, changed = Actions.handle(cx, outbox, held, make_ctx(cx, pane, away), true)
		if changed then require("./lib/kv").set(tern, key, acks) end
		return
	end
	if held ~= nil and has_pending(held) then
		local ctx = make_ctx(cx, pane)
		-- A roster closed before the save worked. The window still watches
		-- its fill; finish the launch ack so its keys can go too.
		if Actions.finish_fills(held, ctx) then
			require("./lib/kv").set(tern, key, held)
		end
		require("./lib/handoffs").note(key, tick_receipts(cx, key, held, ctx))
		return
	end
	require("./lib/handoffs").note(key, nil)
	local missed = if remote == true then Cross.gone_at else gone_at
	if tern.now() - (missed[pane] or tern.now()) < TIME.list_stale_s * 1000 then
		return
	end
	if remote ~= true then
		if cx.session:pane(pane) == nil and table.find(roster_blocks(), pane) ~= nil then
			pcall(require("./lib/registry").report, tern, cx:window_key(), pane, os.time())
		end
		local ok_list, raw_list = pcall(require("./lib/store").get, tern, Contracts.list_key(pane))
		if not ok_list then
			error(string.format("cannot read the list of roster %d", pane), 0)
		end
		-- Another window serves the roster now when its list names another
		-- window: a list of this window's earlier generation (a reload before
		-- the first list write) is this window's own.
		local list_window = if type(raw_list) == "table" then raw_list.window else nil
		local gen = if type(raw_list) == "table" then raw_list.gen else nil
		local elsewhere = type(gen) == "string" and gen ~= OWNER
			and type(list_window) == "string" and list_window ~= Contracts.window_name(cx:window_key())
		if not elsewhere then
			require("./lib/kv").set(tern, Contracts.out_key(pane), nil)
			require("./lib/kv").set(tern, key, nil)
			if type(gen) == "string" then
				require("./lib/store").set(tern, Contracts.list_key(pane), nil)
			end
			require("./lib/notes").rewind(cx, pane, nil, tern)
			-- Its rewind page (lib/rewind_page.luau), when it had one: omp's
			-- page closes and the last read goes.
			local read_rw, held_rw = pcall(require("./lib/store").get, tern, Contracts.rewind_key(pane))
			if read_rw and held_rw ~= nil then
				pcall(require("./lib/rewind_page").close, Contracts.rewind_key(pane), if type(held_rw) == "table" then held_rw.pane else nil,
					function(at: number): any return function(opts: any): any return cx.session:surface(at, opts) end end,
					function(at: number, ev: any) cx.session:event(at, ev) end,
					function(k: string, v: any) require("./lib/store").set(tern, k, v) end)
			end
			-- The roster closed: this half's memory of its records goes too.
			require("./lib/actions").forget(pane)
		end
		serving[pane] = nil
	else
		require("./lib/kv").set(tern, key, nil)
		-- A move home leaves this VM serving the same roster on its home key.
		if not served then Actions.retire_remote(pane, held) end
		Cross.serving[pane] = nil
	end
	missed[pane] = nil
	receipt_at[key] = nil
end

local action_warned = ""

-- Every ACTION_MS (`start_chains`), and from the sleep loop while the timer
-- hook is paused, in the window that holds a roster: acts on what its block
-- stored, and winds down the rosters that are gone. Another window finds no
-- such pane, so it never acts on it. A failure is logged once per message and
-- never stops the next look. The block's action link runs one roster's part
-- of it at once (`Cross.act_now`); this loop is the fallback for a link that a
-- paused hook dropped, for the receipts and for the wind-down.
function act_step(cx: WindowCx?)
	if cx == nil then
		return
	end
	local ok, err = pcall(function()
		local failure: string? = nil
		if tern.runtime.os == "macos" and not fixture.enabled then Cross.bar_step(cx) end
		Cross.load_fills(cx)
		local home = home_rosters(cx)
		for _, pane in home do
			serving[pane] = true
			gone_at[pane] = nil
			local acted, why = pcall(act_for, cx, pane)
			if not acted then
				failure = tostring(why)
			end
		end
		-- With All windows on, the regular remote pass below already
		-- advances a moved roster's forms.
		local away: { number } = {}
		if settings.all_windows then
			for _, pane in roster_blocks() do
				if not table.find(home, pane) then
					table.insert(away, pane)
				end
			end
		end
		for pane in serving do
			if not table.find(home, pane) then
				if gone_at[pane] == nil then
					gone_at[pane] = tern.now()
				end
				local wound, why = pcall(wind_down, cx, pane, false, table.find(away, pane) ~= nil)
				if not wound then
					failure = tostring(why)
				end
			end
		end
		for _, pane in away do
			Cross.serving[pane] = true
			Cross.gone_at[pane] = nil
			local acted, why = pcall(act_for, cx, pane, true)
			if not acted then
				failure = tostring(why)
			end
		end
		for pane in Cross.serving do
			if not table.find(away, pane) then
				if Cross.gone_at[pane] == nil then
					Cross.gone_at[pane] = tern.now()
				end
				local wound, why = pcall(wind_down, cx, pane, true, serving[pane])
				if not wound then
					failure = tostring(why)
				end
			end
		end
		-- A new agent's first message and a resumed session's message are
		-- watched on when no roster is left in this window (`act_for` does it
		-- otherwise): the message still reaches omp, or the clipboard.
		local Actions = require("./lib/actions")
		if #home == 0 and Cross.starting then
			Actions.watch_starts(cx, make_ctx(cx, 0))
			Cross.starting = Actions.watching()
		end
		Cross.save_fills(cx)
		if dirty then
			dirty = false
			Perf.step(perf, "act publish")
			publish_rosters(cx)
		end
		if failure ~= nil then
			error(failure, 0)
		end
	end)
	if not ok and tostring(err) ~= action_warned then
		action_warned = tostring(err)
		tern.log.warn("simul: roster action failed", action_warned)
	end
end

-- While a rewind on the card of roster `pane` waits (lib/rewind_card.luau),
-- its acks are checked every 100 ms (the receipt timer's
-- 500 ms gate lifted), not at the next one-second action step; for 25 s
-- at most. (No new top-level local here: window.luau is at Luau's limit.)
function Cross.rewind_fast(_cx: WindowCx, pane: number)
	local RC = require("./lib/rewind_card")
	local fast = RC.fast_until
	local now = tern.now()
	local chain = fast[pane]
	-- Replace a stalled chain. A held callback sees the new owner and exits.
	if chain ~= nil and now - chain.step < 400 then
		chain.ends = now + 25000
		return
	end
	local mine = { ends = now + 25000, step = now }
	fast[pane] = mine
	local function step(tcx: WindowCx?)
		if fast[pane] ~= mine then return end
		mine.step = tern.now()
		local key = Contracts.ack_key(pane)
		local ok_r, acks = read_acks_at(key)
		if tcx == nil or tern.now() > mine.ends or not ok_r or not RC.pending(acks) then
			fast[pane] = nil
			return
		end
		receipt_at[key] = nil
		local ok, err = pcall(act_for, tcx, pane)
		if not ok then tern.log.warn("simul: rewind fast check", tostring(err)) end
		tern.timer(100, step)
	end
	tern.timer(100, step)
end

-- A home hint can still name the old window after a move. Only act here
-- if the roster is still here. The action loop retries within ACTION_MS.
function Cross.act_now(cx: WindowCx, pane: number)
	if cx.session:pane(pane) == nil then
		-- A closed or moved roster's form follows omp's drawing here.
		if serving[pane] and require("./lib/actions").forming(pane) then wind_down(cx, pane) end
		return
	end
	serving[pane] = true
	gone_at[pane] = nil
	pcall(require("./lib/remote_window").nudge, tern, cx)
	local began = tern.now()
	act_for(cx, pane)
	if not dirty then return end
	-- A link call past its budget pauses the link route, and Tern drops each
	-- jump you tap meanwhile. So when the act took long, its list goes out in a
	-- call of its own, at once after this one; until then `dirty` stays set,
	-- for the action loop to publish if that call does not come. Not while
	-- Tern holds such calls (a paused `await`): the list would wait with them.
	if tern.now() - began >= Cross.Slice.MS and Cross.paused.await == nil then
		require("./lib/step").next(tern.sleep(0), Cross.publish_act)
	else
		Cross.publish_act(nil, nil, cx)
	end
end

function Cross.publish_act(_: nil, _err: string?, cx: WindowCx?)
	if cx == nil or not dirty then return end
	dirty = false
	Cross.acted = true
	local ok, err = pcall(Perf.call, perf, "act_list", publish_rosters, cx)
	Cross.acted = nil
	if not ok then error(err, 0) end
end

-- Another window's roster: handle only its records for agents here.
-- The roster itself may have moved here since the hint or a held answer.
function Cross.act_remote(cx: WindowCx, pane: number)
	if cx.session:pane(pane) ~= nil then
		Cross.act_now(cx, pane)
		return
	end
	if not settings.all_windows or table.find(roster_blocks(), pane) == nil then
		if require("./lib/actions").forming(pane) then wind_down(cx, pane, true) end
		return
	end
	Cross.serving[pane] = true
	Cross.gone_at[pane] = nil
	act_for(cx, pane, true)
end

-- Tells roster block `pane` of this window to look at its keys now (its
-- list or its acks changed) rather than at its next look (roster.luau
-- LOOK_MS): an action event on its app node, which its block handles
-- (`Contracts.WAKE_ACT`). A pane that is not here, or a failed event, is
-- left to that look.
function Cross.wake_roster(cx: WindowCx, pane: number)
	pcall(function()
		if cx.session:pane(pane) ~= nil then
			cx.session:event(pane, { ev = "action", id = "main.app", act = Contracts.WAKE_ACT })
		end
	end)
end

-- A roster canvas from an earlier version becomes a roster block, once.
local migrated = false
local function migrate(cx: WindowCx?)
	if fixture.enabled then return end
	if migrated or cx == nil then
		return
	end
	migrated = true
	if close_old_canvases(cx) and #roster_blocks() == 0 then
		cx:new_block(ROSTER_KIND, nil, "tab", { focus = false })
	end
end

tern.chrome.status(function(_pane: StatusPaneInfo): { StatusSegment }?
	return segments
end)

-- Simul's widget in the widget bar (lib/widget.luau), offered once; the user
-- places it (palette › Edit widgets…). No local here: this chunk sits at
-- Luau's 200-local limit.
Cross.Widget.init(tern, { head = "plugin." .. ID .. ".queue-head", open = OPEN })
require("./lib/runs").init(tern)

-- The timer chains. The action loop starts a step after the poll, so the
-- first poll, the heaviest, never shares its round.
function start_chains()
	start_chain("poll", 0, POLL_MS, poll_step)
	start_chain("action", ACTION_MS, ACTION_MS, act_step)
end

-- Tern's hook pauses (`Cross.paused`). A paused timer hook hands the action
-- pass to the sleep loop, and a paused driver's hook hands the poll to the
-- next driver at once (`simul.may_poll`). Let held timers run on resume:
-- an unrelated hook's resume must not reset the poll and action clocks.
-- The block hears no `budget` events. Keep the pause that holds off its
-- reload longest, even across a reload of this window half. A resume writes
-- nothing: the stored end passes by itself.
tern.on("budget", function(ev: BudgetEvent, cx: WindowCx)
	Cross.paused[ev.hook] = if ev.state == "paused" then tern.now() + (ev.paused_ms or math.huge) else nil
	if ev.state ~= "paused" then return end
	local Kv = require("./lib/kv")
	local key = Contracts.pause_key(cx:window_key())
	local ok, raw = Kv.fresh(tern, key)
	if not ok then return end
	local pause = Model.pause_after(raw, OWNER, ev.hook, os.time(), ev.paused_ms or 0)
	if pause ~= nil then pcall(Kv.set, tern, key, pause) end
end)

-- A reload need not emit window_start, so the drivers start at load; the
-- sleep loop's first call starts the watch loop.
start_chains()
require("./lib/step").next(tern.sleep(SLEEP_MS // 2), sleep_loop)
tern.timer(500, function(cx: WindowCx?)
	pcall(migrate, cx)
end)
tern.timer(750, function() require("./lib/inventory_window").install(tern) end)
if not fixture.enabled then require("./lib/remote_window").start(tern, function() return agents end, function() return settings.remote_messages end) end
