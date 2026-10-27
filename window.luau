--!strict
-- Agent Radar, window half. It has three sources:
--   * Tern's `agent_finished` event: a turn that ends gets its toast at once;
--   * Tern's `focus` event, and every jump as it moves the focus: the export's
--     `active` (the agent you are on, which the bar outlines) changes at once;
--   * a poll of `cx.agents:list()` every second, for what no event reports:
--     the waiting state (a toast when an agent starts waiting), the counts in
--     the status line, each agent's prompt-cache state (the host half reads the
--     transcripts; see `host.luau`) and the export of the queue.
-- A notice, from the event or the poll, shows in one window only: the window
-- that wins the claim in `tern.kv` (see `claim`) toasts it and plays the sound.
-- The poll also stores the roster (or its settings) in `tern.kv` (`roster`)
-- for the roster block, which the host half draws (see `roster.luau`).
-- Commands: "Show Agent Radar" opens the roster, "Jump to next agent that needs
-- you" (cmd+alt+j) goes to the next agent in the queue (see `radar.attention`)
-- and cycles, "Jump to the agent that needs you most" (ctrl+cmd+alt+j, which
-- the Hammerspoon hotkey sends) goes to the head of the queue, "Jump to next
-- agent waiting for input" and "Jump to next idle agent" cycle through one
-- state, "Jump back" (cmd+alt+shift+j) returns to the pane shown before the
-- last jump, and "Agent Radar settings" opens the settings. A click on a
-- roster row focuses that agent.

-- The phone reads the host's shared roster. It must never start desktop
-- polling, inspect the phone's HOME, or launch a process (including sleep).
if tern.runtime.os == "ios" then
	tern.command({
		id = "open",
		title = "Show Agent Radar",
		icon = "app-omp",
		run = function(cx: WindowCx)
			if cx:new_block(tern.plugin.id .. ".roster", nil, "tab") == nil then
				cx:toast("error", "Agent Radar could not open")
			end
		end,
	})
	return
end

local cache = require("./cache")
local publish = require("./publish")
local radar = require("./radar")
local fixture = require("./prototype/fixture")
if fixture.enabled then
	tern.command({
		id = "fixture-error",
		title = "Toggle the fixture error dock",
		run = function()
			local ok, value = pcall(tern.kv.get, "fixture_error")
			tern.kv.set("fixture_error", not (ok and value == true))
		end,
	})
	tern.command({
		id = "fixture-empty",
		title = "Toggle the empty fixture roster",
		run = function()
			tern.kv.set("fixture_empty", tern.kv.get("fixture_empty") ~= true)
		end,
	})
	tern.command({
		id = "fixture-stall",
		title = "Stall the next fixture poll past the hook budget",
		run = function()
			tern.kv.set("fixture_stall", true)
		end,
	})
end

type Agent = radar.Agent

local ID = tern.plugin.id
local OPEN = "plugin." .. ID .. ".open"
local WAITING = "plugin." .. ID .. ".next-waiting"
local TITLE = "Agent Radar"
-- The roster block (`roster.luau`) and the `tern.kv` keys it shares: the
-- roster this window builds, the open rosters, and the clicks on them, with
-- the last click a window acted on.
local ROSTER_KIND = ID .. ".roster"
local ROSTER_DATA_KEY = "roster"
local ROSTER_BLOCKS_KEY = "roster_blocks"
local ROSTER_ACTION_KEY = "roster_action"
local ROSTER_HANDLED_KEY = "roster_handled"
-- How often a window looks for a click on a roster, in milliseconds, and how
-- old a click may be and still count, in seconds.
local ACTION_MS = 150
local ACTION_MAX_AGE_S = 10
local POLL_MS = 1000
local SINCE_KEY = "since"
local SETTINGS_KEY = "settings"
local CLAIMS_KEY = "claims"
local HOME = tern.getenv("HOME")
local MOD = if tern.runtime.os == "macos" then "cmd" else "ctrl"
local ATTENTION_KEY = MOD .. "+alt+j"
local BACK_KEY = MOD .. "+alt+shift+j"
-- The chord the Hammerspoon hotkey sends to jump to the head of the queue; it
-- only exists on macOS, where that hotkey does.
local HEAD_KEY = "ctrl+cmd+alt+j"
-- The chords the kanata agent layer reaches through Hammerspoon (macOS only,
-- like HEAD_KEY). Hyper plus a key Hammerspoon does not bind itself.
local PREV_KEY = "ctrl+cmd+alt+k"
local RECENT_KEY = "ctrl+cmd+alt+h"
local DISMISS_KEY = "ctrl+cmd+alt+n"
local ROSTER_KEY = "ctrl+cmd+alt+m"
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
local IDS_KEY = "ids"
local VERSIONS_KEY = "versions"
local VERSIONS_REQUEST_KEY = "versions_request"
-- The omp panes in no tab (see `radar.parked_panes`), and how long one a
-- window brought back stays out of the roster's Parked group: the host half
-- looks again within ten seconds.
local PARKED_KEY = "parked"
local UNPARK_HIDE_S = 20
-- The restarts not yet settled, by pane (see `radar.settle_restarts`): how
-- long one may take to settle, and how long after a restart reported success
-- its pane still counts as restarting, in seconds.
local RESTARTS_KEY = "restarts"
local RESTART_SETTLE_S = 120
local RESTART_GRACE_S = 10
-- How long one restart may take, in milliseconds.
local RESTART_TIMEOUT_MS = 40000
-- `role` of the restart row: a button while idle agents can restart, else text.
local RESTART_ROLE = "agent-radar.restart"
local RESTART_WAIT_ROLE = "agent-radar.restart-wait"
-- How long `tern focus` may take before it is stopped.
local FOCUS_TIMEOUT_MS = 5000
-- `role` of a roster row; radar.css styles it as a button. A row whose context
-- is high adds a second role word, which radar.css turns into a warning or error
-- meter: Tern's own meter only changes color at 75% and 90%.
local ROW_ROLE = "agent-radar.row"
local CONTEXT_ROLE: { [string]: string } = { warn = "agent-radar.ctx-warn", bad = "agent-radar.ctx-bad" }
-- How often a pane's context is read again, and the most one poll spends on
-- reading them, in milliseconds. Tern disables a hook that runs over 50 ms.
local CONTEXT_EVERY_MS = 3000
local CONTEXT_BUDGET_MS = 8
-- The sound of a notice: macOS's Glass; on Linux the freedesktop theme's
-- message sound, through the first of pw-play and paplay that exists.
local SOUND_MACOS = "/System/Library/Sounds/Glass.aiff"
local SOUND_LINUX = "/usr/share/sounds/freedesktop/stereo/message.oga"
local LINUX_PLAYER = 'for p in pw-play paplay; do if command -v "$p" >/dev/null 2>&1; then exec "$p" "$1"; fi; done; exit 127'

-- Status of a roster row's `agent` node per agent state: a live pulse while
-- working, a hollow ring while waiting or idle, a slash once exited.
local ROW_STATUS: { [string]: string } = {
	working = "running",
	waiting_input = "pending",
	idle = "idle",
	exited = "aborted",
}

-- The last poll's agents, in roster order.
local agents: { Agent } = {}
local counts: radar.Counts = { working = 0, waiting = 0, idle = 0 }
-- The settings as of the last poll (or the last change in this window).
local settings: radar.Settings = radar.settings(nil)
-- What the canvas shows: the roster ("agents") or the settings ("settings").
local mode = "agents"
-- State per pane at the last poll. The first poll after a load compares with
-- the states `since` holds (`radar.stored_states`), so a wait that began during
-- a reload still toasts; a pane no window listed lately has no state there.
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
local omp_sent = ""
-- Where the last jump left from, for "Jump back", and the recently focused
-- agents, newest first, for "Previous agent". Both live in `tern.kv`
-- (`history`) as well, so a reload keeps them; with several windows, the one
-- that stored last wins.
local HISTORY_KEY = "history"
local stored_history = (function(): radar.History
	local ok, raw = pcall(tern.kv.get, HISTORY_KEY)
	return radar.history(if ok then raw else nil, RECENT_KEEP)
end)()
local back: { pane: number, session: number? }? = stored_history.back
local recent: { number } = stored_history.recent
-- The history as last stored, encoded; written again only when it changed.
local history_sent = tern.json.encode({ recent = recent, back = back or tern.json.null })
-- Project name per working directory.
local projects: { [string]: string } = {}
-- omp's context per pane and when `tern.now()` it was read; `context` is nil
-- for a pane that reports none, which is asked again like any other.
local contexts: { [number]: { context: radar.Context?, at: number } } = {}
-- This window's name in a claim. Windows that run at the same moment still
-- differ in the milliseconds since they started and in the random part.
local OWNER = string.format("%x.%x.%x", os.time(), math.floor(tern.now() * 1000), math.random(0, 0xffffff))
-- Whether a failed sound was logged, so it logs once.
local sound_warned = false
-- The encoded roster this window stored last.
local published_roster = ""
-- The number of the last roster click this window saw; clicks from before it
-- loaded never count.
local seen_action = -1
-- The status line segments, built by `poll` so the 4 ms formatter only returns
-- them, and their encoding, to refresh the status line only on a change.
local segments: { StatusSegment }? = nil
local segments_key = ""
-- The error the roster's dock shows; nil once a poll succeeds.
local last_error: string? = nil
-- `os.time()` of the last poll that worked; the top bar shows it as the sync
-- state, or the error while one lasts.
local synced_at: number? = nil
-- The last error toasted, so a repeating one toasts once; nil only after a
-- whole poll, canvas update included, succeeds.
local toasted_error: string? = nil
-- tern.now() of the last poll.
local last_poll = -math.huge
-- The newest omp binary, as the host half last found it (`versions`).
local versions_bin: string? = nil
-- The parked panes this window brought back, by the daemon's id: when.
local unparked: { [number]: number } = {}
-- The panes being restarted now: their rows say so until the restart ends.
local restarting: { [number]: boolean } = {}

-- A non-empty string, else nil (`cx.agents` reports unknown fields as tern.json.null).
local function str(value: any): string?
	return if type(value) == "string" and value ~= "" then value else nil
end

local function has_git(dir: string): boolean
	local ok, yes = pcall(tern.fs.exists, dir .. "/.git")
	return ok and yes == true
end

-- Panes of the local machine, from `cx.hosts`. Nil when Tern cannot say, and
-- then every pane is checked as local.
local function local_panes(cx: WindowCx): { [number]: boolean }?
	local ok, hosts = pcall(function()
		return cx.hosts:list()
	end)
	if not ok then
		return nil
	end
	local out: { [number]: boolean } = {}
	for _, host in hosts do
		if host.kind == "local" then
			for _, pane in host.panes do
				out[pane] = true
			end
		end
	end
	return out
end

-- `.git` checks read this machine only, so a remote agent's project is the
-- name of its directory.
local function project_of(cwd: string, is_local: boolean): string
	local key = (if is_local then "l:" else "r:") .. cwd
	local known = projects[key]
	if known == nil then
		known = radar.project(cwd, if is_local then has_git else nil)
		projects[key] = known
	end
	return known
end

-- The persisted entry times, shared by every window through `tern.kv`.
local function load_since(): radar.Since
	local ok, value = pcall(tern.kv.get, SINCE_KEY)
	return radar.since(if ok then value else nil)
end

-- The shared settings and canvas mode, from `tern.kv`.
local function load_shared()
	local ok, value = pcall(tern.kv.get, SETTINGS_KEY)
	settings = radar.settings(if ok then value else nil)
	local ok_mode, value_mode = pcall(tern.kv.get, "mode")
	mode = if ok_mode and value_mode == "settings" then "settings" else "agents"
end

local function find(pane: number): Agent?
	for _, agent in agents do
		if agent.pane == pane then
			return agent
		end
	end
	return nil
end

-- Roster

local function summary(): string
	return string.format("%d working · %d waiting · %d idle", counts.working, counts.waiting, counts.idle)
end

local function row_action(agent: Agent): string
	return if agent.daemon ~= nil then "unpark=" .. tostring(agent.daemon)
		else "open=" .. tostring(agent.pane) .. "\t" .. agent.cwd
end

-- A row's task line: the last message as plain text, cut to 200 characters.
-- `radar.plain` on a long reply takes milliseconds and every poll draws every
-- row, so each message is converted once; the cache keeps the messages of the
-- last two polls.
local tasks: { [string]: string } = {}
local tasks_old: { [string]: string } = {}
local function task_of(message: string): string
	local task = tasks[message] or tasks_old[message]
	if task == nil then
		task = radar.clip(radar.plain(message), 200)
	end
	tasks[message] = task
	return task
end

local function row(agent: Agent, now: number): Node
	local badges = {}
	local role = ROW_ROLE
	if agent.project ~= "" then role ..= " agent-radar.project" end
	if agent.state == "waiting_input" then
		table.insert(badges, { text = "waiting for input", tone = "warning" })
		role ..= " agent-radar.state"
	elseif radar.unseen(agent) then
		table.insert(badges, { text = "finished", tone = "success", title = "Finished a turn you have not looked at yet" })
		role ..= " agent-radar.state"
	end
	if radar.needs_you(agent) then
		local state = cache.state(agent.cache, now)
		-- Red with the minutes left in the last quarter of the lifetime, grey once
		-- cold; warm and unknown add nothing to the badge beside it.
		if state.state == "expiring" and state.left ~= nil then
			table.insert(badges, {
				text = string.format("cache %dm", cache.minutes(state.left)),
				tone = "error",
				title = cache.describe(state) .. " · " .. cache.basis(agent.cache),
			})
		elseif state.state == "cold" then
			table.insert(badges, { text = "cache cold", tone = "neutral", title = cache.describe(state) .. " · " .. cache.basis(agent.cache) })
		end
	end
	if agent.daemon ~= nil then
		table.insert(badges, {
			text = "parked",
			tone = "neutral",
			title = "In no tab, still running (a parked pane, or one left when its tab or session closed). Click to bring it back as the last tab of this session.",
		})
	end
	local launch = agent.launch
	if restarting[agent.pane] then
		table.insert(badges, { text = "restarting", tone = "accent", title = "Agent Radar is starting this agent again on the newest omp" })
	elseif launch ~= nil and launch.version ~= nil and radar.outdated(agent) then
		-- Only an older omp gets a badge: one on every current agent says nothing.
		local words: { string } = {}
		for _, arg in launch.argv do
			table.insert(words, radar.shell_quote(arg))
		end
		local started = "Started as: " .. radar.clip(table.concat(words, " "), 160)
		local from = if launch.via == "transcript" then " (from its session file)" else ""
		local version = launch.version :: string
		local blocker = radar.restart_blocker(agent)
		local next_step = if blocker == nil
			then "Restart it from the row at the top, or with Restart this omp agent."
			else "It cannot restart now: " .. blocker .. "."
		table.insert(badges, {
			text = "omp " .. version,
			tone = "warning",
			title = string.format("Runs omp %s%s; %s is installed. %s · %s", version, from, agent.latest or "?", next_step, started),
		})
	end
	local ms = math.max(0, now - agent.since) * 1000
	-- `agent` counts `age` live only while running or pending and shows a
	-- frozen `took` otherwise. A live `age` leaves the roster's change check
	-- (`roster_key`), so it is sent again only with another change. A frozen
	-- `took` is counted to the start of the clock's ten seconds (its minute past
	-- an hour), so every row's changes at once: each change rewrites kv.json.
	local step = if ms >= 3600000 then 60 else 10
	local stats: { [string]: any } = if agent.state == "working" or agent.state == "waiting_input"
		then { age = ms }
		else { took = math.max(0, now - now % step - agent.since) * 1000 }
	local context = agent.context
	if context then
		-- omp's own tooltip says how many tokens of how many; the percentage is
		-- all this row can say without it.
		stats.context = context.value
		stats.contextLabel = context.title or string.format("Context %d%%", radar.percent(context.value))
		local level = CONTEXT_ROLE[radar.context_level(context.value)]
		if level then
			role = role .. " " .. level
		end
	end
	local task = if agent.last_message then task_of(agent.last_message) else nil
	return tern.ui.node("agent", {
		key = "a" .. tostring(agent.pane),
		role = role,
		name = agent.name,
		agent = if agent.project ~= "" then agent.project else nil,
		badges = badges,
		task = task,
		status = ROW_STATUS[agent.state] or "parked",
		model = agent.model,
		stats = stats,
		title = radar.tilde(agent.cwd, HOME),
		-- Pane ids can differ between windows and the roster is shared, so the
		-- click also carries the directory to check the pane against. A parked
		-- agent's click carries the daemon's id, which brings it back.
		actions = {
			click = row_action(agent),
		},
	})
end

local function empty(): Node
	return tern.ui.node("col", { align = "center", gap = "sm", role = "agent-radar.empty" }, {
		tern.ui.node("spacer", { size = "lg" }),
		tern.ui.node("spacer", { size = "lg" }),
		tern.ui.node("icon", { name = "app-omp", tone = "muted" }),
		tern.ui.text({ tern.ui.span("No agents are running") }),
		tern.ui.text({ tern.ui.span("Start an agent block in any pane and it shows up here.", "muted") }),
	})
end

-- The restart sheet previews the idle agents before the host sends confirmation.
local function restart_row(): Node?
	local outdated, ready = radar.restart_plan(agents)
	if #outdated == 0 then
		return nil
	end
	local latest = outdated[1].latest or "?"
	local label = if #outdated == 1
		then string.format("1 agent runs an older omp than %s", latest)
		else string.format("%d agents run an older omp than %s", #outdated, latest)
	if #ready == 0 then
		return tern.ui.node("row", { key = "restart", role = RESTART_WAIT_ROLE, gap = "md" }, {
			tern.ui.node("col", { grow = 1, gap = "none" }, {
				tern.ui.text({ tern.ui.span(label) }),
				tern.ui.text({ tern.ui.span(radar.restart_wait_hint(outdated), "muted") }),
			}),
		})
	end
	local count = if #ready == 1 then "1 idle agent" else string.format("%d idle agents", #ready)
	local hint = string.format("Review %s before restarting on omp %s. Each resumes its session in its pane.", count, latest)
	return tern.ui.node("row", { key = "restart", role = RESTART_ROLE, gap = "md", actions = { click = "restart=all" } }, {
		tern.ui.node("col", { grow = 1, gap = "none" }, {
			tern.ui.text({ tern.ui.span(label) }),
			tern.ui.text({ tern.ui.span(hint, "muted") }),
		}),
		tern.ui.badge("Restart", "accent"),
	})
end

-- The agents in roster order, with a labeled rule over each state's group:
-- "Waiting for input · 2", under the restart row when one shows.
local function roster(): Node
	if #agents == 0 then
		return empty()
	end
	local now = os.time()
	local rows: { Node } = {}
	-- A new poll's rows: messages no longer shown leave the task cache.
	tasks_old, tasks = tasks, {}
	local banner = restart_row()
	if banner then
		table.insert(rows, banner)
	end
	local i = 1
	while i <= #agents do
		local state = agents[i].state
		local j = i
		while j + 1 <= #agents and agents[j + 1].state == state do
			j += 1
		end
		local group = radar.group(state)
		table.insert(rows, tern.ui.node("rule", {
			key = "g-" .. group,
			label = { tern.ui.span(group), tern.ui.span(" · " .. tostring(j - i + 1), "muted") },
		}))
		for k = i, j do
			table.insert(rows, row(agents[k], now))
		end
		i = j + 1
	end
	return tern.ui.node("col", { gap = "none" }, rows)
end


local function count_chip(n: number, label: string, state: string): Node
	return tern.ui.el("button", {
		key = "c-" .. state,
		class = "ar-count is-" .. state .. (if n > 0 then " is-hot" else ""),
		title = string.format("%d %s", n, label),
		actions = { click = "state=" .. state },
	}, {
		tern.ui.el("span", { key = "n", class = "ar-count-n", text = tostring(n) }),
		tern.ui.el("span", { key = "l", class = "ar-count-l", text = label }),
	})
end
local function top(): Node
	local sync: { Node }
	if last_error then
		sync = {
			tern.ui.node("icon", { key = "i", name = "warn", tone = "error" }),
			tern.ui.el("span", { key = "t", class = "ar-sync-t", text = "Refresh failed" }),
		}
	elseif synced_at then
		sync = {
			tern.ui.el("span", { key = "d", class = "ar-sync-dot" }),
			tern.ui.el("span", { key = "t", class = "ar-sync-t", text = "synced " .. os.date("%H:%M", synced_at) }),
		}
	else
		sync = {
			tern.ui.node("icon", { key = "i", name = "refresh" }),
			tern.ui.el("span", { key = "t", class = "ar-sync-t", text = "loading…" }),
		}
	end
	return tern.ui.el("div", { key = "top", class = "ar-top" }, {
		tern.ui.el("div", { key = "brand", class = "ar-brand" }, {
			tern.ui.node("icon", { key = "i", name = "app-omp" }),
			tern.ui.el("span", { key = "t", class = "ar-brand-t", text = TITLE }),
		}),
		tern.ui.el("div", { key = "counts", class = "ar-counts" }, {
			count_chip(counts.working, "working", "working"),
			count_chip(counts.waiting, "waiting", "waiting"),
			count_chip(counts.idle, "idle", "idle"),
		}),
		tern.ui.el("div", { key = "fill", class = "ar-fill" }, {}),
		tern.ui.el("button", {
			key = "sync",
			class = "ar-sync" .. (if last_error then " is-bad" else ""),
			title = "Refresh now",
			actions = { click = "refresh" },
		}, sync),
		tern.ui.el("button", {
			key = "cfg",
			class = "ar-ibtn",
			title = "Settings (,)",
			actions = { click = "settings" },
		}, { tern.ui.node("icon", { key = "i", name = "sliders" }) }),
		tern.ui.el("button", {
			key = "help",
			class = "ar-ibtn is-keys",
			title = "Keys (?)",
			actions = { click = "keys" },
		}, { tern.ui.node("icon", { key = "i", name = "keyboard" }) }),
	})
end

-- (The dock is drawn by the roster block from the summary below, so its
-- chips follow the open sheet. See `roster.luau`.)

-- The roster's tab title: the waiting count while any agent waits.
local function roster_title(): string
	return if counts.waiting > 0 then string.format("%s · %d waiting", TITLE, counts.waiting) else TITLE
end

local function view(): Node
	return tern.ui.node("col", { gap = "none" }, { top(), roster() })
end

-- The daemon's id of each open roster block (`roster_blocks`, which the host
-- half keeps).
local function roster_blocks(): { number }
	local ok, raw = pcall(tern.kv.get, ROSTER_BLOCKS_KEY)
	local out: { number } = {}
	if ok and type(raw) == "table" and type(raw.panes) == "table" then
		for _, pane in raw.panes do
			if type(pane) == "number" then
				table.insert(out, pane)
			end
		end
	end
	return out
end

-- What decides whether the roster changed: the payload without its stamp and
-- without the live `age` of each row, which the block counts on its own.
local function roster_key(payload: { [string]: any }): string
	local ages: { { [string]: any } } = {}
	local function strip(node: any)
		if type(node) ~= "table" then
			return
		end
		local stats = type(node.p) == "table" and node.p.stats
		if type(stats) == "table" and stats.age ~= nil then
			table.insert(ages, stats)
			table.insert(ages, stats.age)
			stats.age = nil
		end
		if type(node.c) == "table" then
			for _, child in node.c do
				strip(child)
			end
		end
	end
	strip(payload.main)
	local at = payload.at
	payload.at = nil
	local key = tern.json.encode(payload)
	payload.at = at
	for i = 1, #ages, 2 do
		ages[i].age = ages[i + 1]
	end
	return key
end

-- Stores the roster for the roster blocks when it changed, while one is open
-- (or `force`, for a roster that is opening). The block draws the view, the
-- dock (from the summary, sync time and error in the payload) and the sheets.
-- Each store rewrites the plugin's whole `kv.json`, which every other VM then
-- reads again, so a poll that changed nothing the block shows stores nothing:
-- the sync time goes in whole minutes (the dock shows HH:MM).
local function update_roster(_cx: WindowCx?, force: boolean?)
	if not force and #roster_blocks() == 0 then
		published_roster = ""
		return
	end
	local main, title = view(), roster_title()
	local items, ready = {}, {}
	for _, agent in agents do
		table.insert(items, { id = tostring(agent.daemon or agent.pane) .. "\t" .. agent.cwd, key = "a" .. tostring(agent.pane), action = row_action(agent) })
	end
	local _, targets = radar.restart_plan(agents)
	for _, agent in targets do
		table.insert(ready, { id = tostring(agent.pane) .. "\t" .. agent.cwd, name = agent.name, version = agent.launch and agent.launch.version or "?", latest = agent.latest or "?" })
	end
	local payload: { [string]: any } = {
		at = tern.now(), title = title, main = main,
		summary = summary(), synced = if synced_at ~= nil then synced_at - synced_at % 60 else nil, err = last_error,
		settings = { toast_waiting = settings.toast_waiting, toast_finished = settings.toast_finished, show_idle = settings.show_idle, sound = settings.sound, export = settings.export },
		items = items, ready = ready, mode = mode,
	}
	local key = roster_key(payload)
	if force or key ~= published_roster then
		published_roster = key
		tern.kv.set(ROSTER_DATA_KEY, payload)
	end
end

-- Status line

-- One segment per count. A click opens the roster, or on a waiting count
-- jumps to the agent that waits. The idle count hides when the settings say so.
local function status_segments(c: radar.Counts): { StatusSegment }?
	if c.working + c.waiting + c.idle == 0 then
		return nil
	end
	local out: { StatusSegment } = {
		{ icon = "app-omp", text = string.format("%d working", c.working), tone = "muted", command = OPEN },
		{
			text = string.format("%d waiting", c.waiting),
			tone = if c.waiting > 0 then "warn" else "muted",
			command = if c.waiting > 0 then WAITING else OPEN,
		},
	}
	if settings.show_idle then
		table.insert(out, { text = string.format("%d idle", c.idle), tone = "muted", command = OPEN })
	end
	return out
end

-- Rebuilds the status line segments, and redraws the status line when they
-- changed.
local function refresh_segments()
	local next_segments = status_segments(counts)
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
		argv = { "sh", "-c", LINUX_PLAYER, "agent-radar", SOUND_LINUX }
	else
		return
	end
	local function done(result: ProcessResult)
		if result.status ~= 0 and not sound_warned then
			sound_warned = true
			tern.log.warn("agent-radar sound failed", argv[1], result.status, result.stderr)
		end
	end
	local ok, err = pcall(function()
		tern.process.run(argv, { timeout_ms = 10000 }, done)
	end)
	if not ok and not sound_warned then
		sound_warned = true
		tern.log.warn("agent-radar sound failed", tostring(err))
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
	local won, claims = radar.claim(radar.claims(raw), pane, kind, began, os.time(), OWNER)
	if not won then
		return false
	end
	if not pcall(tern.kv.set, CLAIMS_KEY, claims) then
		return true
	end
	local ok_back, back = pcall(tern.kv.get, CLAIMS_KEY)
	return not ok_back or radar.holds(radar.claims(back), pane, kind, began, OWNER)
end

-- Announces `due` agents that share one kind of notice: claims each one's
-- transition (it began at its `since`), then toasts the ones this window won,
-- as one toast, when `toast` is on, and plays the sound once when it is on.
-- The claim does not depend on the settings, which every window shares.
local function announce(cx: WindowCx, kind: string, due: { Agent }, toast: boolean)
	local mine: { Agent } = {}
	for _, agent in due do
		if claim(agent.pane, kind, agent.since) then
			table.insert(mine, agent)
		end
	end
	if #mine == 0 then
		return
	end
	if toast then
		cx:toast(radar.level(kind), radar.notice(kind, mine))
	end
	if settings.sound then
		play_sound()
	end
end

-- Context

-- Reads omp's context meter of each listed pane that is due, within a small
-- time budget, and drops the panes that are gone. omp's composer sits in its
-- dock region; the node is found by its role, so a pane without omp's composer
-- reads nothing and the row shows no meter.
local function refresh_contexts(cx: WindowCx, list: { Agent })
	local started = tern.now()
	local live: { [number]: boolean } = {}
	for _, agent in list do
		if agent.state ~= "exited" and agent.state ~= "parked" then
			live[agent.pane] = true
			local held = contexts[agent.pane]
			if (held == nil or started - held.at >= CONTEXT_EVERY_MS) and tern.now() - started < CONTEXT_BUDGET_MS then
				local ok, tree = pcall(function()
					return cx.session:surface(agent.pane, { as = "table", root = "dock", depth = 12, nodes = 300 })
				end)
				held = { context = if ok then radar.context(tree) else nil, at = started }
				contexts[agent.pane] = held
			end
			agent.context = if held then held.context else nil
		end
	end
	for pane in contexts do
		if not live[pane] then
			contexts[pane] = nil
		end
	end
end

-- Polling

-- The rows of `cx.agents:list()` that are agents (see `radar.is_agent`): a pane
-- that only reports progress is left out here, before anything else sees it.
local function agent_rows(cx: WindowCx): { AgentBlock }
	local out: { AgentBlock } = {}
	for _, item in cx.agents:list() do
		local program = radar.program(str(item.command) or str((item :: any).program))
		if radar.is_agent(str(item.model), str(item.last_message), program) then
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
	looked: boolean?
): Agent
	local extra = item :: any
	local cwd = str(item.cwd) or ""
	local project = project_of(cwd, locals == nil or locals[item.pane] == true)
	local title = str(extra.title)
	if title == nil then
		local info = cx.session:pane(item.pane)
		title = if info then str(info.title) else nil
	end
	return {
		pane = item.pane,
		state = str(item.state) or "unknown",
		name = radar.name(title, str(item.command) or str(extra.program), project, item.pane),
		project = project,
		cwd = cwd,
		model = str(item.model),
		program = radar.program(str(item.command) or str((item :: any).program)),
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
-- daemon's id of each by the window's id. Tern's agent list names a pane
-- parked in the session this window shows (as idle or working) but not one
-- elsewhere: the first come back here as the ids, which `poll` marks parked;
-- the others as agents of their own. One this window just brought back is
-- left out (the host half looks again within seconds). They are this
-- machine's panes: the host half sees only those.
local function parked_agents(rows: { AgentBlock }): ({ Agent }, { [number]: number })
	local out: { Agent } = {}
	local ids: { [number]: number } = {}
	local ok, raw = pcall(tern.kv.get, PARKED_KEY)
	if not ok or type(raw) ~= "table" or type(raw.panes) ~= "table" then
		return out, ids
	end
	local listed: { [number]: boolean } = {}
	for _, item in rows do
		listed[item.pane] = true
	end
	local now = os.time()
	for daemon, at in unparked do
		if now - at >= UNPARK_HIDE_S then
			unparked[daemon] = nil
		end
	end
	for key, entry in raw.panes do
		local pane = tonumber(key)
		if pane ~= nil and type(entry) == "table" and type(entry.daemon) == "number" and unparked[entry.daemon] == nil then
			ids[pane] = entry.daemon
			if not listed[pane] then
				local cwd = if type(entry.cwd) == "string" then entry.cwd else ""
				local project = project_of(cwd, true)
				local title = if type(entry.title) == "string" and entry.title ~= "" then entry.title else nil
				table.insert(out, {
					pane = pane,
					state = "parked",
					name = radar.name(title, "omp", project, pane),
					project = project,
					cwd = cwd,
					program = "omp",
					since = now,
					focused = false,
					alert = false,
					daemon = entry.daemon,
				})
			end
		end
	end
	return out, ids
end

-- The cache facts of each agent, from what the host half stored for its pane
-- and the sourced rules (`cache.facts`). Only this machine's panes are looked
-- up: a remote pane can share its id with a local one. `ttl_override` in the
-- plugin's `tern.kv` replaces every lifetime, for trying the radar out. The
-- transcript also corrects when an agent's state began (`radar.state_began`).
local function attach_cache(list: { Agent }, locals: { [number]: boolean }?)
	local ok, raw = pcall(tern.kv.get, CACHE_KEY)
	local links = cache.links(if ok then raw else nil)
	local ok_ttl, override = pcall(tern.kv.get, "ttl_override")
	local ttl = if ok_ttl and type(override) == "number" then override else nil
	for _, agent in list do
		if agent.state ~= "exited" then
			local link = if locals == nil or locals[agent.pane] == true or agent.state == "parked" then links[agent.pane] else nil
			if link ~= nil then
				agent.since = radar.state_began(agent.since, agent.from, agent.state, link.written)
			end
			agent.cache = cache.facts({ program = agent.program, model = agent.model, since = agent.since }, link, ttl)
		end
	end
end

-- How the omp behind each local agent runs (its process, version and session
-- file) and the newest omp, from what the host half stored (`versions`). The
-- host keys a pane by this machine's window id, so remote panes are skipped.
local function attach_versions(list: { Agent }, locals: { [number]: boolean }?)
	local ok, raw = pcall(tern.kv.get, VERSIONS_KEY)
	local found = radar.versions(if ok then raw else nil)
	versions_bin = found.bin
	for _, agent in list do
		if agent.state ~= "exited" and (locals == nil or locals[agent.pane] == true or agent.state == "parked") then
			agent.launch = found.panes[agent.pane]
			agent.latest = found.latest
		end
	end
end

-- Tells the host which panes are omp agents and where, for the match by
-- directory: it cannot tell an agent from any other pane. Written when the set
-- changes, never per poll.
local function report_omp(list: { Agent }, locals: { [number]: boolean }?)
	local omp: { [string]: string } = {}
	for _, agent in list do
		if agent.program == "omp" and agent.state ~= "exited" and agent.state ~= "parked" and agent.cwd ~= "" and (locals == nil or locals[agent.pane] == true) then
			omp[tostring(agent.pane)] = agent.cwd
		end
	end
	local encoded = tern.json.encode(omp)
	if encoded ~= omp_sent then
		omp_sent = encoded
		tern.kv.set(OMP_KEY, omp)
	end
end

-- Export

-- Hands the file to the publisher: `queue` is empty when nothing needs the
-- user, and a file that is not `live` has none. Nulls and the empty array are
-- explicit, as the file's readers expect.
local function write_export(dir: string, queue: { radar.Entry }, live: boolean, now: number, active: number?)
	local file = radar.attention_file(queue, live, now, active)
	local out: { [string]: any } = {
		schema = file.schema,
		live = file.live,
		at = file.at,
		queue = tern.json.null,
		active = if file.active ~= nil then file.active else tern.json.null,
	}
	if file.queue ~= nil then
		local items = tern.json.array()
		for _, entry in file.queue do
			table.insert(items, {
				pane = entry.pane,
				project = entry.project,
				title = if entry.title ~= nil then entry.title else tern.json.null,
				state = entry.state,
				deadline = if entry.deadline ~= nil then entry.deadline else tern.json.null,
				ttl = if entry.ttl ~= nil then entry.ttl else tern.json.null,
				since = entry.since,
			})
		end
		out.queue = items
	end
	channel.send(dir, out)
end

-- One step of the export, from a poll or a focus change. Only the window that
-- holds the lease (a record in `tern.kv` that it renews every few seconds)
-- writes `attention.json`, and only when the queue, a state, a deadline or the
-- active agent changed: the bar computes colors from the deadlines as time
-- passes. `focused` is the pane this window shows, which the caller reads from
-- Tern rather than from the last poll's list (a second old after a jump); the
-- queue is the last poll's. Every renewal also compares the file with what
-- this window meant to write, which puts right a stale mark that the host half
-- wrote in the moment between two windows.
local function export_step(now: number, focused: number?)
	local held = radar.lease(tern.kv.get(LEASE_KEY))
	if not settings.export then
		if exporting then
			-- Turned off: hide the bar item and let the lease go.
			write_export(exported_dir, {}, false, now)
			if held ~= nil and held.owner == OWNER then
				tern.kv.set(LEASE_KEY, nil)
			end
			exporting, exported_key = false, nil
		end
		return
	end
	local dir = publish.dir()
	local step = radar.lease_step(held, OWNER, now)
	if step == "yield" then
		exporting, exported_key = false, nil
		return
	end
	if step ~= "keep" then
		tern.kv.set(LEASE_KEY, { owner = OWNER, at = now, dir = dir })
		if step == "take" then
			-- Read it back: another window may have taken it in the same moment.
			local again = radar.lease(tern.kv.get(LEASE_KEY))
			if again == nil or again.owner ~= OWNER then
				exporting, exported_key = false, nil
				return
			end
			exported_key = nil
		end
	end
	exporting = true
	local queue = radar.queue_entries(agents, now)
	local active = radar.active(queue, focused)
	local key = radar.queue_key(queue, active)
	if dir ~= exported_dir then
		exported_key = nil
	elseif step ~= "keep" and exported_key == key and radar.file_key(publish.read(dir)) ~= key then
		exported_key = nil
	end
	if key ~= exported_key or now - exported_at >= HEARTBEAT_S then
		exported_key, exported_dir, exported_at = key, dir, now
		write_export(dir, queue, true, now, active)
	end
end

-- Runs one export step. A failure is logged once and never stops the caller:
-- a poll that cannot write the file still counts, toasts and draws, and a jump
-- still moves the focus.
local function export(now: number, focused: number?)
	if fixture.enabled then return end
	local exported, failure = pcall(export_step, now, focused)
	if not exported and not export_warned then
		export_warned = true
		tern.log.warn("agent-radar export failed", tostring(failure))
	end
end

-- How long each part of the last poll took, in milliseconds, for the warning
-- about a slow poll: which part comes close to the 50 ms a hook gets.
local PHASES = { "list", "agents", "contexts", "states", "export", "view" }
local phase_ms: { number } = table.create(#PHASES, 0)
local phase_at = 0
local phase_n = 0

local function phase_start()
	table.clear(phase_ms)
	phase_at = tern.now()
	phase_n = 0
end

local function phase_end()
	local t = tern.now()
	phase_n += 1
	phase_ms[phase_n] = t - phase_at
end

local function poll(cx: WindowCx)
	if fixture.enabled then
		load_shared()
		agents = if tern.kv.get("fixture_empty") == true then {} else fixture.agents()
		radar.sort(agents)
		counts = radar.count(agents)
		refresh_segments()
		local ok, failed = pcall(tern.kv.get, "fixture_error")
		last_error = if ok and failed == true then "Fixture poll failed; last good roster stays visible" else nil
		if last_error == nil then synced_at = os.time() end
		update_roster(cx)
		if tern.kv.get("fixture_stall") == true then
			-- A stall of the app while this hook runs: Tern turns the hook off.
			tern.kv.set("fixture_stall", false)
			local stall_at = tern.now()
			while tern.now() - stall_at < 70 do end
		end
		return
	end

	phase_start()
	load_shared()
	local rows = agent_rows(cx)
	phase_end()
	local now = os.time()
	local states: { { pane: number, state: string, focused: boolean } } = {}
	for _, item in rows do
		local extra = item :: any
		table.insert(states, { pane = item.pane, state = str(item.state) or "unknown", focused = extra.focused == true })
	end
	local stored = load_since()
	if prev == nil then
		prev = radar.stored_states(stored)
	end
	local times, changed = radar.track(stored, states, now)
	local ok_restarts, raw_restarts = pcall(tern.kv.get, RESTARTS_KEY)
	local pending_restarts = radar.restarts(if ok_restarts then raw_restarts else nil)
	if next(pending_restarts) ~= nil then
		local settled, left, moved = radar.settle_restarts(times, pending_restarts, now, RESTART_SETTLE_S, RESTART_GRACE_S)
		if moved then
			times, changed = settled, true
			tern.kv.set(RESTARTS_KEY, left)
		end
	end
	if changed then
		tern.kv.set(SINCE_KEY, times)
	end

	local list: { Agent } = {}
	local locals = local_panes(cx)
	local parked, parked_ids = parked_agents(rows)
	for _, item in rows do
		local entry = times[tostring(item.pane)]
		local agent = make_agent(cx, item, locals, entry.at, entry.from, entry.looked)
		agent.dismissed = entry.dismissed
		agent.restarted = entry.restarted
		agent.turn = entry.turn
		-- A listed pane in no tab: parked, unless it waits for input, which still
		-- toasts and queues (its row brings it back all the same).
		agent.daemon = parked_ids[item.pane]
		if agent.daemon ~= nil and agent.state ~= "waiting_input" then
			agent.state = "parked"
		end
		table.insert(list, agent)
	end
	for _, agent in parked do
		table.insert(list, agent)
	end
	radar.sort(list)
	phase_end()
	refresh_contexts(cx, list)
	phase_end()
	attach_cache(list, locals)
	attach_versions(list, locals)
	-- The transcript may have moved a start back (`radar.state_began`).
	radar.sort(list)
	report_omp(list, locals)
	agents = list

	if prev ~= nil then
		-- A finished turn is not here: its event announces it.
		local waiting = radar.newly_waiting(prev, list)
		if #waiting > 0 then
			announce(cx, "waiting", waiting, settings.toast_waiting)
		end
	end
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
	recent = radar.remember(recent, focused_agent, alive, RECENT_KEEP)
	-- Jumps change `back` between polls; the next poll stores it.
	local history = tern.json.encode({ recent = recent, back = back or tern.json.null })
	if history ~= history_sent then
		history_sent = history
		pcall(tern.kv.set, HISTORY_KEY, { recent = recent, back = back or tern.json.null })
	end
	phase_end()
	export(now, cx.session:focused())
	phase_end()
	counts = radar.count(list)
	refresh_segments()
	last_error = nil
	synced_at = now
	update_roster(cx)
	toasted_error = nil
	phase_end()
end

-- Polls. A failure is logged, toasted once until a poll succeeds or fails
-- differently, and shown in the roster's dock while it lasts.
local SLOW_POLL_MS = 30
local slow_logged = -math.huge

local function safe_poll(cx: WindowCx)
	local started = tern.now()
	last_poll = started
	local ok, err = pcall(poll, cx)
	local took = tern.now() - started
	if took >= SLOW_POLL_MS and started - slow_logged >= 60000 then
		-- A call past 50 ms disables its hook; this says how close polls come,
		-- and where the time went.
		slow_logged = started
		local parts: { string } = {}
		for i, name in PHASES do
			table.insert(parts, string.format("%s %.1f", name, phase_ms[i] or 0))
		end
		tern.log.warn("agent-radar poll slow", string.format("%d ms", took), table.concat(parts, ", "))
	end
	if ok then
		return
	end
	local raw = tostring(err)
	tern.log.warn("agent-radar poll failed", raw)
	-- Drop the "path:line: " prefix Luau puts on runtime errors.
	local message = radar.clip((string.gsub(raw, "^.-:%d+: ", "")), 120)
	last_error = message
	if message ~= toasted_error then
		toasted_error = message
		cx:toast("error", "Agent Radar is not updating", message)
	end
	pcall(update_roster, cx)
end

-- Three drivers of different hook kinds poll in a relay (see
-- `radar.may_poll`): the timer, then the sleep loop, then the watch loop, a
-- `sleep` child every WATCH_S seconds whose end runs a process callback. Each
-- one beats on every call, which takes no time in the UI; only the one whose
-- turn it is polls, so a stall that turns off the poller's hook leaves the
-- others on. The window events poll only while no driver does, for example in
-- the wait before the next driver takes over. Commands poll when a poll is due,
-- so a jump acts on a fresh list.
local function poll_due(): boolean
	return tern.now() - last_poll >= POLL_MS - 100
end

local function poll_if_due(cx: WindowCx?)
	if cx and poll_due() then
		safe_poll(cx)
	end
end

local WATCH_S = 10
local WATCH_ARGV = { "/bin/sleep", tostring(WATCH_S) }
local WATCH_OPTS = { timeout_ms = (WATCH_S + 5) * 1000 }
-- No poll for this long: no driver polls.
local STALLED_MS = 3 * POLL_MS
local watch_warned = false

local DRIVERS = { "the timer", "the sleep loop", "the watch loop" }
-- A gap this long in a driver's beats breaks its run.
local DRIVER_GAPS = { 3 * POLL_MS, 3 * POLL_MS, 3 * WATCH_S * 1000 }
local beats: { [number]: radar.Beat } = {}
-- The driver that polled last, for the log line when another takes over.
local poller = 1

local function drive(rank: number, cx: WindowCx?)
	local now = tern.now()
	beats[rank] = radar.beat(beats[rank], now, DRIVER_GAPS[rank])
	if cx == nil or not poll_due() or not radar.may_poll(beats, rank, now, radar.TAKEOVER_MS) then
		return
	end
	if rank ~= poller then
		tern.log.warn("agent-radar polls from " .. DRIVERS[rank], "after " .. DRIVERS[poller])
		poller = rank
	end
	safe_poll(cx)
end

local function timer_loop(cx: WindowCx?)
	tern.timer(POLL_MS, timer_loop)
	drive(1, cx)
end

local function sleep_loop(_: nil, _err: string?, cx: WindowCx?)
	tern.sleep(POLL_MS):next(sleep_loop)
	drive(2, cx)
end

local function watch_loop(_result: ProcessResult?, cx: WindowCx?)
	local started, err = pcall(tern.process.run, WATCH_ARGV, WATCH_OPTS, watch_loop)
	if not started and not watch_warned then
		watch_warned = true
		tern.log.warn("agent-radar: cannot run the watch loop", tostring(err))
	end
	drive(3, cx)
end

local function poll_if_stalled(cx: WindowCx)
	if tern.now() - last_poll >= STALLED_MS then
		safe_poll(cx)
	end
end

for _, name in { "pane_created", "pane_closed", "tab_created", "tab_closed", "title", "cwd", "command_started", "command_finished" } do
	tern.on(name, function(_ev: any, cx: WindowCx)
		poll_if_stalled(cx)
	end)
end

-- A focus change is exported at once, outside the pace above: `active` names
-- the agent you are on, and the bar would wait up to a second for the next
-- poll. The export runs on the last poll's queue, writing only when something
-- changed, and touches no UI. Only while no driver polls does the event poll
-- instead, which exports the new focus itself. Never both in one call: a poll
-- can take most of the 50 ms a hook gets. Before the first poll there is no
-- queue to export.
tern.on("focus", function(ev: FocusEvent, cx: WindowCx)
	if tern.now() - last_poll >= STALLED_MS then
		safe_poll(cx)
	elseif prev ~= nil then
		export(os.time(), ev.pane)
	end
end)

-- The daemon's id of `pane` and the Tern CLI's path, from `ids` in `tern.kv`
-- (the host half's list of this machine's panes); nil for a remote pane, or
-- before the host half has listed it.
local function daemon_pane(pane: number, locals: { [number]: boolean }?): (number?, string?)
	if locals ~= nil and locals[pane] ~= true then
		return nil, nil
	end
	local ok, raw = pcall(tern.kv.get, IDS_KEY)
	if not ok or type(raw) ~= "table" or type(raw.cli) ~= "string" or type(raw.panes) ~= "table" then
		return nil, nil
	end
	local daemon = raw.panes[tostring(pane)]
	if type(daemon) ~= "number" then
		return nil, nil
	end
	return daemon, raw.cli
end

-- Has the daemon show the pane it calls `daemon` (`tern focus`): its session,
-- its tab and the pane. It runs on its own; a failure is logged.
local function focus_by_cli(cli: string, daemon: number)
	local id = tostring(daemon)
	local started, err = pcall(tern.process.run, { cli, "focus", id }, { timeout_ms = FOCUS_TIMEOUT_MS }, function(result: ProcessResult, _cx: any)
		if result.status ~= 0 then
			tern.log.warn("agent-radar: tern focus failed", id, radar.clip(result.stderr, 200))
		end
	end)
	if not started then
		tern.log.warn("agent-radar: cannot run tern focus", tostring(err))
	end
end

-- Switches this window to the host and the session that hold `pane`; false
-- when Tern takes neither the session's id nor its name. `cx.sessions:switch`
-- rejects a session id the window cut (see `radar.window_pane`: "Unknown
-- session") but takes the session's exact name, so a failed id is tried again
-- by name when that name is unique ("Default" is not: every host has one).
local function switch_to(cx: WindowCx, pane: number, session: number?): boolean
	local target: number? = session
	if target == nil then
		local tab = cx.session:tab_of(pane)
		if tab then
			for _, info in cx.session:sessions() do
				if table.find(info.tabs, tab) then
					target = info.id
				end
			end
		end
	end
	for _, host in cx.hosts:list() do
		local holds = table.find(host.panes, pane) ~= nil or (target ~= nil and table.find(host.sessions, target) ~= nil)
		if holds and not host.current then
			cx.hosts:switch(host.id)
		end
	end
	local wanted = target
	if wanted == nil or wanted == cx.sessions:current().id then
		return true
	end
	if pcall(function()
		cx.sessions:switch(wanted)
	end) then
		return true
	end
	local name: string? = nil
	local same = 0
	local listed = cx.sessions:list()
	for _, info in listed do
		if info.id == wanted then
			name = info.name
		end
	end
	for _, info in listed do
		if info.name == name then
			same += 1
		end
	end
	return name ~= nil and same == 1 and pcall(function()
		cx.sessions:switch(name)
	end)
end

-- Shows `pane`, and remembers where it left from for "Jump back". This window
-- cannot focus a pane whose id it cut (`cx.layout:focus` does nothing; see
-- `radar.window_pane`), so the daemon shows it, by the daemon's id. Any other
-- pane is shown here: its host, its session, then the pane; one of this
-- machine whose session Tern will not switch to goes through the daemon too.
local function reveal(cx: WindowCx, pane: number, session: number?)
	if fixture.enabled then cx:toast("info", "Stub agent", "No real pane or omp process is opened."); return end
	local from = cx.session:focused()
	local from_session = cx.sessions:current().id
	local daemon, cli = daemon_pane(pane, local_panes(cx))
	if daemon ~= nil and cli ~= nil and daemon ~= pane then
		focus_by_cli(cli, daemon)
	elseif switch_to(cx, pane, session) then
		cx.layout:focus(pane)
		-- Export the move at once as well, so the bar outlines the agent you are
		-- on now. When Tern applies the focus only after this hook returns, the
		-- focus event exports it then.
		if prev ~= nil then
			export(os.time(), cx.session:focused())
		end
	elseif daemon ~= nil and cli ~= nil then
		focus_by_cli(cli, daemon)
	else
		tern.log.warn("agent-radar: cannot switch to the agent's session", string.format("pane %d session %s", pane, tostring(session)))
		cx.layout:focus(pane)
	end
	-- Record the move at once, so "Previous agent" right after a jump goes
	-- back even before the next poll sees the new focus.
	local alive: { [number]: boolean } = {}
	for _, agent in agents do
		alive[agent.pane] = true
	end
	recent = radar.remember(radar.remember(recent, from, alive, RECENT_KEEP), pane, alive, RECENT_KEEP)
	if from ~= nil and from ~= pane then
		back = { pane = from, session = from_session }
	end
end

-- Closes the canvases earlier versions of Agent Radar opened for the roster:
-- the roster block replaces them. A canvas whose id the window cut is closed
-- through the daemon, by the daemon's id. True when there was one.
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
			local daemon, cli = daemon_pane(canvas.pane, nil)
			if daemon ~= nil and cli ~= nil and daemon ~= canvas.pane then
				pcall(tern.process.run, { cli, "close", tostring(daemon) }, { timeout_ms = FOCUS_TIMEOUT_MS }, function(_result: ProcessResult, _cx: any) end)
			else
				pcall(function()
					cx.layout:close(canvas.pane)
				end)
			end
		end
	end
	return found
end

-- Opens a new roster block in a new tab of the current session.
local function open_roster(cx: WindowCx)
	local from = cx.session:focused()
	local from_session = cx.sessions:current().id
	local pane = cx:new_block(ROSTER_KIND, nil, "tab")
	if pane == nil then
		cx:toast("error", "Agent Radar could not open", "Run tern plugin list to see why.")
		return
	end
	published_roster = ""
	update_roster(cx, true)
	if from ~= nil and from ~= pane then
		back = { pane = from, session = from_session }
	end
end

-- Brings a pane in no tab back, by the daemon's id, as the last tab of the
-- current session, and shows it. `cx.layout:arrange` deals a parked pane by a
-- resolve spec (the daemon's id as text), which works where the window cut the
-- pane's id (`unpark` and `move_to_new_tab` reject a cut id). It puts the new
-- tab first, so the script opens a placeholder tab at the end, moves the pane
-- into it (the first tab, now empty, closes) and closes the placeholder; with
-- one tab only, nothing moves. A failure prints its reason on stderr.
local UNPARK_SCRIPT = [==[
PATH=/usr/bin:/bin
cli=$1; pane=$2; session=$3; tabs=$4
if [ "$tabs" -gt 1 ]; then
  holder=$("$cli" new tab "$session" -- /bin/sleep 600) || { echo "cannot open a tab at the end" >&2; exit 2; }
  "$cli" move "$pane" tab $((tabs + 1)) >/dev/null 2>&1; moved=$?
  "$cli" close "$holder" >/dev/null 2>&1
  [ "$moved" -eq 0 ] || { echo "cannot move it to the last tab" >&2; exit 3; }
fi
"$cli" focus "$pane" >/dev/null 2>&1 || { echo "cannot show it" >&2; exit 4; }
]==]

-- Deals the parked pane `daemon` into the current session and runs the script
-- above; false when the deal failed (the pane stays parked).
local function bring_back(cx: WindowCx, daemon: number, cli: string): boolean
	local from = cx.session:focused()
	local from_session = cx.sessions:current().id
	local ok, tabs, err = pcall(function()
		return cx.layout:arrange({ tabs = { { blocks = { tostring(daemon) } } }, rest = "keep" })
	end)
	if not ok or tabs == nil then
		tern.log.warn("agent-radar: cannot bring back a parked pane", tostring(daemon), tostring(if ok then err else tabs))
		return false
	end
	unparked[daemon] = os.time()
	local session = cx.sessions:current()
	local args = { "/bin/sh", "-c", UNPARK_SCRIPT, "sh", cli, tostring(daemon), session.name, tostring(session.tabs) }
	local started, run_err = pcall(tern.process.run, args, { timeout_ms = FOCUS_TIMEOUT_MS * 2 }, function(result: ProcessResult, now_cx: WindowCx?)
		if result.status == 0 then
			if from ~= nil then
				back = { pane = from, session = from_session }
			end
		else
			local reason = radar.clip(result.stderr or "", 160)
			tern.log.warn("agent-radar: a parked pane came back, but", tostring(daemon), reason)
			if now_cx then
				now_cx:toast("info", "It is back in a tab of this session", reason)
			end
		end
	end)
	if not started then
		tern.log.warn("agent-radar: cannot run /bin/sh", tostring(run_err))
	end
	return true
end

-- A click on a parked agent's row: brings it back (see `bring_back`).
local function unpark(cx: WindowCx, value: string)
	local daemon = tonumber(value)
	local ok, raw = pcall(tern.kv.get, IDS_KEY)
	local cli = if ok and type(raw) == "table" and type(raw.cli) == "string" then raw.cli else nil
	if daemon == nil or cli == nil then
		cx:toast("error", "Agent Radar cannot bring it back", "The host half has not found the Tern CLI.")
		return
	end
	if not bring_back(cx, daemon, cli) then
		cx:toast("error", "Agent Radar cannot bring it back", "Tern did not deal it into a tab; see the log.")
		return
	end
	update_roster(cx)
end

-- Shows a roster the window cannot see by its own id (see `radar.window_pane`)
-- through the daemon. A parked roster has no tab to show: `tern focus` says
-- "in no tab" and the script exits 3.
local ROSTER_FOCUS_SCRIPT = [==[
out=$("$1" focus "$2" 2>&1) && exit 0
case $out in
*"in no tab"*) exit 3 ;;
esac
printf '%s\n' "$out" >&2
exit 1
]==]

-- Goes to the `i`th open roster (daemon ids, see `roster_blocks`), or opens a
-- new one when none is left. A parked roster (no tab, still running: closing
-- its tab or session can leave it so) comes back as the last tab of the
-- current session; one that cannot is closed and the next is tried.
local function show_roster(cx: WindowCx, open: { number }, i: number)
	local daemon = open[i]
	if daemon == nil then
		open_roster(cx)
		return
	end
	local pane = radar.window_pane(daemon)
	local info = cx.session:pane(pane)
	if info ~= nil then
		if info.parked == true then
			local tab, err = cx.layout:move_to_new_tab(pane, cx.sessions:current().id)
			if tab == nil then
				tern.log.warn("agent-radar: cannot bring back the parked roster", tostring(err))
				cx.layout:close(pane)
				show_roster(cx, open, i + 1)
				return
			end
		end
		reveal(cx, pane)
		return
	end
	local _, cli = daemon_pane(pane, nil)
	if cli == nil then
		show_roster(cx, open, i + 1)
		return
	end
	local from = cx.session:focused()
	local from_session = cx.sessions:current().id
	local args = { "/bin/sh", "-c", ROSTER_FOCUS_SCRIPT, "sh", cli, tostring(daemon) }
	local started, err = pcall(tern.process.run, args, { timeout_ms = FOCUS_TIMEOUT_MS * 2 }, function(result: ProcessResult, now_cx: WindowCx?)
		if result.status == 0 then
			if from ~= nil then
				back = { pane = from, session = from_session }
			end
		elseif result.status == 3 and now_cx ~= nil then
			if not bring_back(now_cx, daemon, cli :: string) then
				pcall(tern.process.run, { cli :: string, "close", tostring(daemon) }, { timeout_ms = FOCUS_TIMEOUT_MS }, function(_r: ProcessResult, _c: any) end)
				show_roster(now_cx, open, i + 1)
			end
		else
			tern.log.warn("agent-radar: cannot show the roster", tostring(daemon), radar.clip(result.stderr or "", 200))
		end
	end)
	if not started then
		tern.log.warn("agent-radar: cannot run tern focus", tostring(err))
	end
end

-- Opens a roster block, or goes to the one already open in any session.
local function show(cx: WindowCx)
	poll_if_due(cx)
	close_old_canvases(cx)
	show_roster(cx, roster_blocks(), 1)
end

-- Asks every roster block to open (`settings`) or close (`agents`) its
-- settings sheet. The sheet lives in the block (`roster.luau`); `mode` is the
-- shared request, so the palette command and the icon agree.
local function set_mode(cx: WindowCx, value: string)
	mode = if value == "settings" then "settings" else "agents"
	tern.kv.set("mode", mode)
	update_roster(cx)
end

-- Focuses the next agent in `state`, or toasts `none` when there is none.
local function jump(cx: WindowCx, state: string, none: string)
	poll_if_due(cx)
	local target = radar.next_agent(agents, state, cx.session:focused())
	if target == nil then
		cx:toast("info", none)
		return
	end
	reveal(cx, target.pane, target.session)
end

-- Focuses the agent that needs the user next in queue order (see
-- `radar.attention`), cycling from the focused pane. Toasts "All agents clear"
-- when none does. A failed poll toasts its own error and leaves the jump
-- undone: the list is stale then, and "clear" would be a guess.
local function jump_attention(cx: WindowCx)
	poll_if_due(cx)
	if last_error then
		return
	end
	local focused = cx.session:focused()
	local target = radar.next_attention(agents, focused, os.time())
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

-- Focuses the head of the queue: the agent the bar item names. The Hammerspoon
-- hotkey sends this from another app, where "the next one after the focused
-- pane" is not what the user means. Already there: nothing to do.
local function jump_head(cx: WindowCx)
	poll_if_due(cx)
	if last_error then
		return
	end
	local target = radar.head(agents, os.time())
	if target == nil then
		cx:toast("success", "All agents clear")
		return
	end
	if target.pane ~= cx.session:focused() then
		reveal(cx, target.pane, target.session)
	end
end

-- Focuses the agent that needs the user before the focused one in queue
-- order, cycling; from a pane outside the queue, the last of it.
local function jump_prev(cx: WindowCx)
	poll_if_due(cx)
	if last_error then
		return
	end
	local focused = cx.session:focused()
	local target = radar.next_attention(agents, focused, os.time(), -1)
	if target == nil then
		cx:toast("success", "All agents clear")
	elseif target.pane ~= focused then
		reveal(cx, target.pane, target.session)
	end
end

-- Focuses the agent at marker `n` of the bar, counted from the notch (1 is the
-- head): the bar draws the queue in order, so it is the queue's `n`th agent.
local function jump_marker(cx: WindowCx, n: number)
	poll_if_due(cx)
	if last_error then
		return
	end
	local target = radar.attention(agents, os.time())[n]
	if target == nil then
		cx:toast("info", string.format("No agent at marker %d", n))
	elseif target.pane ~= cx.session:focused() then
		reveal(cx, target.pane, target.session)
	end
end

-- Focuses the agent you were on before this one, whichever way you got there:
-- pressed twice it goes back, like cmd+tab. `reveal` updates the list at once,
-- so a second press before the next poll still goes back. The list starts
-- empty when the plugin loads and fills as you visit agents.
local function jump_recent(cx: WindowCx)
	poll_if_due(cx)
	local focused = cx.session:focused()
	local pane = radar.previous_agent(recent, focused)
	local target = if pane ~= nil then find(pane) else nil
	if target == nil then
		cx:toast("info", "No previous agent yet: it fills as you visit agents")
		return
	end
	reveal(cx, target.pane, target.session)
end

-- Takes the queued agent you are on out of the queue until its state changes,
-- then goes to the next agent that needs you.
local function dismiss(cx: WindowCx)
	poll_if_due(cx)
	if last_error then
		return
	end
	local focused = cx.session:focused()
	local current = if focused ~= nil then find(focused) else nil
	if current == nil or not radar.needs_you(current) then
		cx:toast("info", "This pane is not an agent that needs you")
		return
	end
	local after = radar.next_attention(agents, focused, os.time())
	tern.kv.set(SINCE_KEY, radar.dismiss(load_since(), current.pane))
	-- Out of the queue at once, not at the next poll: the bar drops its marker.
	current.dismissed = true
	export(os.time(), focused)
	if after ~= nil and after.pane ~= current.pane then
		reveal(cx, after.pane, after.session)
	end
end

-- Restart

-- One restart, in the pane's shell. Arguments: the Tern CLI, the daemon's id
-- of the pane, omp's pid, its session file and the line to type. It checks that
-- omp is still the pane's foreground program, stops it with SIGTERM (omp
-- restores the terminal and exits), lets the pane go quiet, then types the line
-- and Enter. omp has exited by then, so the shell reads what is typed even
-- before it draws its prompt. A failure prints its reason on stderr.
local RESTART_SCRIPT = [==[
PATH=/usr/bin:/bin
cli=$1; pane=$2; pid=$3; file=$4; line=$5
[ -f "$file" ] || { echo "its session file is gone" >&2; exit 2; }
fg=$("$cli" process "$pane" --json 2>/dev/null | tr -d '\n ')
case $fg in
  *"\"foreground\":{\"pid\":$pid,"*) ;;
  *) echo "omp is no longer the pane's foreground program" >&2; exit 3 ;;
esac
kill -TERM "$pid" 2>/dev/null || { echo "cannot stop omp" >&2; exit 4; }
i=0
while kill -0 "$pid" 2>/dev/null; do
  i=$((i + 1))
  if [ "$i" -ge 150 ]; then echo "omp did not exit within 15 s" >&2; exit 5; fi
  sleep 0.1
done
"$cli" wait "$pane" --until idle=300 --timeout 5 >/dev/null 2>&1 || true
"$cli" send "$pane" text "$line" >/dev/null 2>&1 || { echo "cannot type into the pane" >&2; exit 6; }
"$cli" send "$pane" keys enter >/dev/null 2>&1 || { echo "cannot press Enter in the pane" >&2; exit 7; }
]==]

-- One restart of an omp that is its pane's own program: no shell is left to
-- type into, so a new pane takes its place. Arguments: the Tern CLI, the
-- daemon's id of the pane, omp's pid, its session file, its directory, then the
-- command (`radar.restart_command`). It checks omp as above, keeps the pane open
-- (so its tab stays), stops omp, splits a pane beside it that runs the
-- command, then closes the old pane, which leaves the new one in its place.
-- Two such moves at once put a new pane in the wrong tab or in none, so the
-- split and the close run one restart at a time (a lock directory; one older
-- than a minute is left over from a killed run), with a pause for the window
-- to apply them. It prints the daemon's id of the new pane (what `tern split`
-- prints), so the restart's mark can follow the agent there.
local OWN_RESTART_SCRIPT = [==[
PATH=/usr/bin:/bin
cli=$1; pane=$2; pid=$3; file=$4; cwd=$5; shift 5
[ -f "$file" ] || { echo "its session file is gone" >&2; exit 2; }
fg=$("$cli" process "$pane" --json 2>/dev/null | tr -d '\n ')
case $fg in
  *"\"foreground\":{\"pid\":$pid,"*) ;;
  *) echo "omp is no longer the pane's foreground program" >&2; exit 3 ;;
esac
"$cli" keep-open "$pane" on >/dev/null 2>&1 || { echo "cannot keep its pane open" >&2; exit 8; }
kill -TERM "$pid" 2>/dev/null || { "$cli" keep-open "$pane" off >/dev/null 2>&1; echo "cannot stop omp" >&2; exit 4; }
i=0
while kill -0 "$pid" 2>/dev/null; do
  i=$((i + 1))
  if [ "$i" -ge 150 ]; then echo "omp did not exit within 15 s" >&2; exit 5; fi
  sleep 0.1
done
lock=/tmp/agent-radar-restart.$(id -u).lock
i=0
until mkdir "$lock" 2>/dev/null; do
  [ -n "$(find "$lock" -maxdepth 0 -mmin +1 2>/dev/null)" ] && rmdir "$lock" 2>/dev/null
  i=$((i + 1))
  if [ "$i" -ge 200 ]; then echo "another restart held the pane layout for 20 s" >&2; exit 11; fi
  sleep 0.1
done
trap 'rmdir "$lock" 2>/dev/null' EXIT
if [ -n "$cwd" ]; then
  new=$("$cli" split "$pane" right --cwd "$cwd" -- "$@") || { echo "cannot start omp in a new pane" >&2; exit 9; }
else
  new=$("$cli" split "$pane" right -- "$@") || { echo "cannot start omp in a new pane" >&2; exit 9; }
fi
"$cli" close "$pane" >/dev/null 2>&1 || { echo "omp runs again in a new pane, but the old one did not close" >&2; exit 10; }
sleep 0.5
printf '%s\n' "$new"
]==]

-- Drops a pane's restart mark after a failed restart: its next idle may be a
-- real finished turn.
local function forget_restart(pane: number)
	local ok, raw = pcall(tern.kv.get, RESTARTS_KEY)
	local marks = radar.restarts(if ok then raw else nil)
	if marks[tostring(pane)] ~= nil then
		marks[tostring(pane)] = nil
		pcall(tern.kv.set, RESTARTS_KEY, marks)
	end
end

-- Restarts `targets` on the newest omp, each in its own pane and shell, all at
-- once; one toast says how it went when the last one ends. Each agent is
-- checked again first (`radar.restart_blocker`): the list may be a second old.
local function restart(cx: WindowCx, targets: { Agent })
	if fixture.enabled then cx:toast("info", "Stub restart", "No real omp process is restarted."); return end
	local locals = local_panes(cx)
	local done: { string } = {}
	local failed: { { name: string, reason: string } } = {}
	local latest: string? = nil
	local pending = 0
	local function finish(now_cx: WindowCx?)
		if pending > 0 then
			return
		end
		pcall(tern.kv.set, VERSIONS_REQUEST_KEY, os.time())
		local text, detail = radar.restart_notice(done, failed, latest)
		if #failed > 0 then
			tern.log.warn("agent-radar restart", text, detail or "")
		end
		if now_cx then
			now_cx:toast(if #failed == 0 then "success" else "error", text, detail)
		end
	end
	for _, agent in targets do
		latest = latest or agent.latest
		local blocker = radar.restart_blocker(agent)
		local launch = agent.launch
		local daemon, cli = daemon_pane(agent.pane, locals)
		-- Under a shell the new omp is typed at its prompt; as the pane's own
		-- program it starts in a new pane that takes the old one's place.
		local args: { string }? = nil
		if launch ~= nil and daemon ~= nil and cli ~= nil then
			if launch.shell ~= nil then
				local line = radar.restart_line(launch, versions_bin)
				if line ~= nil then
					args = { "/bin/sh", "-c", RESTART_SCRIPT, "sh", cli, tostring(daemon), tostring(launch.pid), launch.file :: string, line }
				end
			else
				local command = radar.restart_command(launch, versions_bin)
				if command ~= nil then
					local own = { "/bin/sh", "-c", OWN_RESTART_SCRIPT, "sh", cli, tostring(daemon), tostring(launch.pid), launch.file :: string, launch.cwd }
					table.move(command, 1, #command, #own + 1, own)
					args = own
				end
			end
		end
		if blocker ~= nil then
			table.insert(failed, { name = agent.name, reason = blocker })
		elseif restarting[agent.pane] then
			table.insert(failed, { name = agent.name, reason = "already restarting" })
		elseif args == nil then
			table.insert(failed, { name = agent.name, reason = "the host half has not listed its pane yet" })
		else
			local pane = agent.pane
			local name = agent.name
			local own = launch ~= nil and launch.shell == nil
			restarting[pane] = true
			local ok_raw, raw = pcall(tern.kv.get, RESTARTS_KEY)
			local marks = radar.restarts(if ok_raw then raw else nil)
			marks[tostring(pane)] = radar.restart_mark(agent, os.time())
			pcall(tern.kv.set, RESTARTS_KEY, marks)
			pending += 1
			local started, err = pcall(tern.process.run, args, { timeout_ms = RESTART_TIMEOUT_MS }, function(result: ProcessResult, now_cx: WindowCx?)
				pending -= 1
				restarting[pane] = nil
				if result.status == 0 then
					table.insert(done, name)
					local ok_done, raw_done = pcall(tern.kv.get, RESTARTS_KEY)
					local held = radar.restarts(if ok_done then raw_done else nil)
					local mark = held[tostring(pane)]
					if mark ~= nil then
						mark.done = os.time()
						-- The agent now runs in the new pane: its mark goes along,
						-- so omp's start there is no finished turn and a turn the
						-- restart came during stays one. That pane's first idle
						-- settles it, as for a restart in a shell.
						local new = if own then tonumber(string.match(result.stdout, "%d+")) else nil
						if new ~= nil then
							local moved = table.clone(mark)
							moved.done = nil
							held[tostring(radar.window_pane(new))] = moved
						end
						pcall(tern.kv.set, RESTARTS_KEY, held)
					end
				else
					local reason = radar.clip(result.stderr or "", 120)
					if result.timed_out then
						reason = "it took longer than 40 s"
					elseif reason == "" then
						reason = string.format("exit %d", result.status)
					end
					table.insert(failed, { name = name, reason = reason })
					forget_restart(pane)
				end
				finish(now_cx)
			end)
			if not started then
				pending -= 1
				restarting[pane] = nil
				table.insert(failed, { name = name, reason = "cannot run /bin/sh: " .. tostring(err) })
				forget_restart(pane)
			end
		end
	end
	update_roster(cx)
	finish(if pending == 0 then cx else nil)
end

-- The idle agents that run an older omp, restarted on the newest.
local function restart_outdated(cx: WindowCx)
	safe_poll(cx)
	local outdated, ready = radar.restart_plan(agents)
	if #ready > 0 then
		restart(cx, ready)
	elseif #outdated == 0 then
		cx:toast("info", "Every omp agent runs the newest omp")
	else
		cx:toast("info", string.format("%d agents run an older omp", #outdated), radar.restart_wait_hint(outdated))
	end
end

-- The focused agent, restarted on the newest omp, older or not: a restart
-- also makes it read its configuration and extensions again.
local function restart_focused(cx: WindowCx)
	safe_poll(cx)
	local agent = find(cx.session:focused() or -1)
	if agent == nil or agent.launch == nil then
		cx:toast("info", "This pane is not a local omp agent")
		return
	end
	local blocker = radar.restart_blocker(agent)
	if blocker ~= nil then
		cx:toast("info", "Cannot restart this agent now", blocker)
		return
	end
	restart(cx, { agent })
end

-- Restart only the identities shown in the sheet; never add newly idle agents.
local function restart_click(cx: WindowCx, value: string)
	local ok, ids = pcall(tern.json.decode, value)
	if not ok or type(ids) ~= "table" then return end
	safe_poll(cx)
	if last_error ~= nil then
		cx:toast("error", "Cannot restart from a stale roster", last_error)
		return
	end
	local targets = {}
	for _, agent in agents do
		local id = tostring(agent.pane) .. "\t" .. agent.cwd
		if table.find(ids, id) and radar.restart_blocker(agent) == nil and radar.outdated(agent) then
			table.insert(targets, agent)
		end
	end
	if #targets > 0 then restart(cx, targets) end
end

local function jump_back(cx: WindowCx)
	local to = back
	if to == nil then
		cx:toast("info", "No jump to go back from")
		return
	end
	local ok = pcall(reveal, cx, to.pane, to.session)
	if not ok then
		back = nil
		cx:toast("info", "The pane you jumped from is closed")
	end
end

local TAP_COMMANDS = {
	["next-attention"] = jump_attention,
	["attention-head"] = jump_head,
	["prev-attention"] = jump_prev,
	["previous-agent"] = jump_recent,
	["dismiss"] = dismiss,
	["back"] = jump_back,
	["open"] = function(cx: WindowCx) set_mode(cx, "agents"); show(cx) end,
}

-- Commands

tern.command({
	id = "open",
	title = "Show Agent Radar",
	icon = "app-omp",
	keys = if tern.runtime.os == "macos" then { ROSTER_KEY } else {},
	run = function(cx: WindowCx)
		set_mode(cx, "agents")
		show(cx)
	end,
})

tern.command({
	id = "settings",
	title = "Agent Radar settings",
	icon = "gear",
	run = function(cx: WindowCx)
		set_mode(cx, "settings")
		show(cx)
	end,
})

tern.command({
	id = "next-attention",
	title = "Jump to next agent that needs you",
	icon = "bell",
	keys = { ATTENTION_KEY },
	run = jump_attention,
})

tern.command({
	id = "attention-head",
	title = "Jump to the agent that needs you most",
	icon = "bell",
	keys = if tern.runtime.os == "macos" then { HEAD_KEY } else {},
	run = jump_head,
})

tern.command({
	id = "next-waiting",
	title = "Jump to next agent waiting for input",
	icon = "bell",
	run = function(cx: WindowCx)
		jump(cx, "waiting_input", "No agent is waiting for input")
	end,
})

tern.command({
	id = "next-idle",
	title = "Jump to next idle agent",
	icon = "check",
	run = function(cx: WindowCx)
		jump(cx, "idle", "No agent is idle")
	end,
})

tern.command({
	id = "back",
	title = "Jump back to where the last agent jump started",
	icon = "back",
	keys = { BACK_KEY },
	run = jump_back,
})

local MACOS = tern.runtime.os == "macos"

tern.command({
	id = "prev-attention",
	title = "Jump to previous agent that needs you",
	icon = "bell",
	keys = if MACOS then { PREV_KEY } else {},
	run = jump_prev,
})

tern.command({
	id = "previous-agent",
	title = "Jump to the agent you were on before",
	icon = "back",
	keys = if MACOS then { RECENT_KEY } else {},
	run = jump_recent,
})

tern.command({
	id = "dismiss",
	title = "Dismiss this agent until it changes, then jump to the next",
	icon = "check",
	keys = if MACOS then { DISMISS_KEY } else {},
	run = dismiss,
})

for n = 1, MARKERS do
	tern.command({
		id = "marker-" .. tostring(n),
		title = string.format("Jump to the agent at bar marker %d", n),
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
	icon = "app-omp",
	run = restart_outdated,
})

tern.command({
	id = "restart-agent",
	title = "Restart this omp agent on the newest omp",
	icon = "app-omp",
	run = restart_focused,
})

-- A row click opens its agent.
local function open_row(cx: WindowCx, value: string)
	local pane_text, cwd = string.match(value, "^(%d+)\t(.*)$")
	local pane = tonumber(pane_text)
	if pane == nil then
		return
	end
	safe_poll(cx)
	-- The row may come from another window's ids: trust the pane only when its
	-- directory matches, else take the one agent in that directory.
	local agent = find(pane)
	if agent == nil or agent.cwd ~= cwd then
		agent = nil
		for _, other in agents do
			if other.cwd == cwd then
				if agent then
					agent = nil
					break
				end
				agent = other
			end
		end
	end
	if agent == nil then
		cx:toast("info", "That agent is no longer open")
		return
	end
	reveal(cx, agent.pane, agent.session)
end

-- A turn that ends is announced from its event, as it happens. Only `done` and
-- `failed` are turns: `exited` and `closed` are the pane going away, which
-- Tern announces itself. The notice follows `radar.finish_kind`. Tern raises
-- its own alert before it sends the event, so the alert is already in the list
-- here; no second look is needed.
tern.on("agent_finished", function(ev: AgentFinishedEvent, cx: WindowCx)
	if ev.result ~= "done" and ev.result ~= "failed" then
		return
	end
	-- omp's start after a restart is not a finished turn.
	local ok_restarts, raw_restarts = pcall(tern.kv.get, RESTARTS_KEY)
	if ok_restarts and radar.restarts(raw_restarts)[tostring(ev.pane)] ~= nil then
		return
	end
	load_shared()
	if not (settings.toast_finished or settings.sound) then
		return
	end
	for _, item in agent_rows(cx) do
		if item.pane == ev.pane then
			-- The turn ended now, unless a poll already saw the pane idle.
			local began = radar.began(load_since(), ev.pane, "idle", os.time())
			local agent = make_agent(cx, item, local_panes(cx), began, nil, nil)
			local kind = radar.finish_kind(ev.result, agent)
			if kind then
				announce(cx, kind, { agent }, settings.toast_finished)
			end
			return
		end
	end
end)

-- A click on the roster: a row opens its agent, the keys/settings icons ask
-- for their sheets, the sync icon polls again, a setting changes, the restart
-- row restarts.
local function handle_action(cx: WindowCx, act: string, value: string)
	if act == "command" then
		if fixture.enabled then
			cx:toast("info", "Stub action", value)
			return
		end
		local command = TAP_COMMANDS[value]
		local marker = tonumber(string.match(value, "^marker%-([1-5])$"))
		if command then command(cx)
		elseif marker then jump_marker(cx, marker) end
		return
	elseif act == "state" then
		local state = if value == "waiting" then "waiting_input" else value
		if state == "working" or state == "waiting_input" or state == "idle" then
			jump(cx, state, "No agent is " .. value)
		end
		return
	end
	if act == "open" then
		open_row(cx, value)
	elseif act == "keys" or act == "settings" then
		return
	elseif act == "refresh" then
		safe_poll(cx)
		return
	elseif act == "set" then
		load_shared()
		settings = radar.toggle(settings, value)
		tern.kv.set(SETTINGS_KEY, settings)
		refresh_segments()
		update_roster(cx)
	elseif act == "mode" then
		set_mode(cx, value)
	elseif act == "restart-confirm" then
		restart_click(cx, value)
	elseif act == "unpark" then
		unpark(cx, value)
	end
end

-- Acts on a new roster click (`roster_action`, which the roster block stores).
-- With several windows open, the first to record it in `roster_handled` acts.
local function take_action(cx: WindowCx)
	local raw = tern.kv.get(ROSTER_ACTION_KEY)
	if type(raw) ~= "table" or type(raw.n) ~= "number" or type(raw.act) ~= "string" or raw.n <= seen_action then
		return
	end
	seen_action = raw.n
	if type(raw.at) ~= "number" or os.time() - raw.at > ACTION_MAX_AGE_S then
		return
	end
	local done = tern.kv.get(ROSTER_HANDLED_KEY)
	if type(done) == "number" and done >= raw.n then
		return
	end
	tern.kv.set(ROSTER_HANDLED_KEY, raw.n)
	handle_action(cx, raw.act, if type(raw.value) == "string" then raw.value else "")
end

local action_warned = false

local function action_loop(cx: WindowCx?)
	tern.timer(ACTION_MS, action_loop)
	if cx then
		local ok, err = pcall(take_action, cx)
		if not ok and not action_warned then
			action_warned = true
			tern.log.warn("agent-radar: roster click failed", tostring(err))
		end
	end
end

-- Clicks stored before this window loaded are not this window's to act on.
do
	local ok, raw = pcall(tern.kv.get, ROSTER_ACTION_KEY)
	if ok and type(raw) == "table" and type(raw.n) == "number" then
		seen_action = raw.n
	end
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

-- A reload need not emit window_start, so the drivers start at load.
tern.timer(0, timer_loop)
tern.sleep(POLL_MS // 2):next(sleep_loop)
tern.timer(0, action_loop)
tern.timer(500, function(cx: WindowCx?)
	pcall(migrate, cx)
end)
if tern.runtime.os ~= "windows" then
	watch_loop(nil, nil)
end
