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
-- The poll also keeps the Agent Radar canvas (the roster, or its settings) up
-- to date.
-- Commands: "Show Agent Radar" opens the roster, "Jump to next agent that needs
-- you" (cmd+alt+j) goes to the next agent in the queue (see `radar.attention`)
-- and cycles, "Jump to the agent that needs you most" (ctrl+cmd+alt+j, which
-- the Hammerspoon hotkey sends) goes to the head of the queue, "Jump to next
-- agent waiting for input" and "Jump to next idle agent" cycle through one
-- state, "Jump back" (cmd+alt+shift+j) returns to the pane shown before the
-- last jump, and "Agent Radar settings" opens the settings. A click on a
-- roster row focuses that agent.

local cache = require("./cache")
local publish = require("./publish")
local radar = require("./radar")

type Agent = radar.Agent

local ID = tern.plugin.id
local OPEN = "plugin." .. ID .. ".open"
local WAITING = "plugin." .. ID .. ".next-waiting"
local TITLE = "Agent Radar"
local ABOUT = "Every agent in Tern with its project, its state, how long it has been in that state "
	.. "and, for omp, its model and context use, and Agent Radar's settings. Clicking a row opens that "
	.. "agent; clicking a setting changes it. Agent Radar only reads agent state; it never types into an agent."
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
-- `role` of a settings row; radar.css styles it as a button too.
local SETTING_ROLE = "agent-radar.setting"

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
-- State per pane at the last poll; nil until the first poll, which only
-- records states and never toasts.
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
-- Where the last jump left from, for "Jump back".
local back: { pane: number, session: number? }? = nil
-- The recently focused agents, newest first, for "Previous agent".
local recent: { number } = {}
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
-- The encoded view each owned canvas shows now, by pane.
local shown: { [number]: string } = {}
-- The status line segments, built by `poll` so the 4 ms formatter only returns
-- them, and their encoding, to refresh the status line only on a change.
local segments: { StatusSegment }? = nil
local segments_key = ""
-- The error the roster's dock shows; nil once a poll succeeds.
local last_error: string? = nil
-- The last error toasted, so a repeating one toasts once; nil only after a
-- whole poll, canvas update included, succeeds.
local toasted_error: string? = nil
-- tern.now() of the last poll.
local last_poll = -math.huge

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

local function row(agent: Agent, now: number): Node
	local badges = {}
	if agent.state == "waiting_input" then
		table.insert(badges, { text = "waiting for input", tone = "warning" })
	elseif radar.unseen(agent) then
		table.insert(badges, { text = "finished", tone = "success", title = "Finished a turn you have not looked at yet" })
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
	local ms = math.max(0, now - agent.since) * 1000
	-- `agent` counts `age` live only while running or pending and shows a
	-- frozen `took` otherwise. Every poll sends both again from `since`.
	local stats: { [string]: any } = if agent.state == "working" or agent.state == "waiting_input"
		then { age = ms }
		else { took = ms }
	local role = ROW_ROLE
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
	return tern.ui.node("agent", {
		key = "a" .. tostring(agent.pane),
		role = role,
		name = agent.name,
		agent = if agent.project ~= "" then agent.project else nil,
		badges = badges,
		task = if agent.last_message then radar.clip(agent.last_message, 200) else nil,
		status = ROW_STATUS[agent.state] or "parked",
		model = agent.model,
		stats = stats,
		title = radar.tilde(agent.cwd, HOME),
		-- Pane ids can differ between windows and the canvas is shared, so the
		-- click also carries the directory to check the pane against.
		actions = { click = "open=" .. tostring(agent.pane) .. "\t" .. agent.cwd },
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

-- The agents in roster order, with a labeled rule over each state's group:
-- "Waiting for input · 2".
local function roster(): Node
	if #agents == 0 then
		return empty()
	end
	local now = os.time()
	local rows: { Node } = {}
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

-- One settings row: the label, a hint under it, and the value as a badge. A
-- click on the row changes the setting.
local function setting(name: string, label: string, hint: string, value: string, on: boolean): Node
	return tern.ui.node("row", {
		key = "s-" .. name,
		role = SETTING_ROLE,
		gap = "md",
		actions = { click = "set=" .. name },
	}, {
		tern.ui.node("col", { grow = 1, gap = "none" }, {
			tern.ui.text({ tern.ui.span(label) }),
			tern.ui.text({ tern.ui.span(hint, "muted") }),
		}),
		tern.ui.badge(value, if on then "accent" else "neutral"),
	})
end

local function on_off(value: boolean): string
	return if value then "On" else "Off"
end

local function settings_view(): Node
	local s = settings
	return tern.ui.node("col", { gap = "sm" }, {
		tern.ui.node("rule", { key = "g-settings", label = "Settings · shared by every window" }),
		setting("toast_waiting", "Toast when an agent waits for input",
			"Names the agent and its project. Never for the pane you are looking at.",
			on_off(s.toast_waiting), s.toast_waiting),
		setting("toast_finished", "Toast when an agent finishes or fails a turn",
			"Only when Tern did not announce the turn itself.",
			on_off(s.toast_finished), s.toast_finished),
		setting("show_idle", "Show the idle count in the status line",
			"Working and waiting counts always show while an agent is open.",
			on_off(s.show_idle), s.show_idle),
		setting("sound", "Sound when an agent needs you",
			"Plays with each notice: Glass on macOS, pw-play or paplay on Linux. One window plays it.",
			on_off(s.sound), s.sound),
		setting("export", "Write attention.json for the SketchyBar item and the hotkey",
			"One window writes the agent to go to first and when its cache dies; the bar item and the Hammerspoon hotkey read it.",
			on_off(s.export), s.export),
	})
end

-- One line of spans that ends in "…" when the dock is too narrow for it; the
-- full text is its tooltip.
local function line(text: string, style: string): Node
	return tern.ui.node("text", { spans = { tern.ui.span(text, style) }, truncate = "end", title = text })
end

local function dock(): Node
	local parts: { Node } = {}
	if last_error then
		-- The rows above are from the last poll that worked.
		table.insert(parts, tern.ui.node("icon", { name = "warn", tone = "error", basis = "content" }))
		table.insert(parts, line("Not updating: " .. last_error, "error"))
	elseif #agents > 0 then
		table.insert(parts, line(summary(), "muted"))
	end
	table.insert(parts, tern.ui.node("row", { grow = 1 }, {}))
	table.insert(parts, tern.ui.node("row", { gap = "sm", basis = "content" }, {
		tern.ui.node("kbd", { keys = string.split(ATTENTION_KEY, "+") }),
		line("next needing you", "muted"),
		tern.ui.node("kbd", { keys = string.split(BACK_KEY, "+") }),
		line("back", "muted"),
	}))
	local settings_open = mode == "settings"
	local toggle = tern.ui.badge(if settings_open then "Done" else "Settings", if settings_open then "accent" else "neutral")
	local p: { [string]: any } = toggle.p or {}
	p.key = "mode"
	p.actions = { click = if settings_open then "mode=agents" else "mode=settings" }
	toggle.p = p
	table.insert(parts, toggle)
	return tern.ui.node("row", { gap = "sm" }, parts)
end

-- The canvas header: the waiting count while any agent waits.
local function canvas_title(): string
	return if counts.waiting > 0 then string.format("%s · %d waiting", TITLE, counts.waiting) else TITLE
end

local function view(): Node
	return if mode == "settings" then settings_view() else roster()
end

-- Canvases this plugin owns (normally one; a second window could open another).
local function canvases(cx: WindowCx): { number }
	local out: { number } = {}
	for _, canvas in cx.canvas:list() do
		if canvas.owner == ID then
			table.insert(out, canvas.pane)
		end
	end
	return out
end

local function update_canvases(cx: WindowCx)
	local panes = canvases(cx)
	if #panes == 0 then
		table.clear(shown)
		return
	end
	local main, bar = view(), dock()
	local title = canvas_title()
	local encoded = tern.json.encode({ title, main, bar })
	local live: { [number]: string } = {}
	for _, pane in panes do
		if shown[pane] ~= encoded then
			cx.canvas:set(pane, { title = title, view = main, dock = bar })
		end
		live[pane] = encoded
	end
	shown = live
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
		if agent.state ~= "exited" then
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

-- The cache facts of each agent, from what the host half stored for its pane
-- and the sourced rules (`cache.facts`). Only this machine's panes are looked
-- up: a remote pane can share its id with a local one. `ttl_override` in the
-- plugin's `tern.kv` replaces every lifetime, for trying the radar out.
local function attach_cache(list: { Agent }, locals: { [number]: boolean }?)
	local ok, raw = pcall(tern.kv.get, CACHE_KEY)
	local links = cache.links(if ok then raw else nil)
	local ok_ttl, override = pcall(tern.kv.get, "ttl_override")
	local ttl = if ok_ttl and type(override) == "number" then override else nil
	for _, agent in list do
		if agent.state ~= "exited" then
			local link = if locals == nil or locals[agent.pane] == true then links[agent.pane] else nil
			agent.cache = cache.facts({ program = agent.program, model = agent.model, since = agent.since }, link, ttl)
		end
	end
end

-- Tells the host which panes are omp agents and where, for the match by
-- directory: it cannot tell an agent from any other pane. Written when the set
-- changes, never per poll.
local function report_omp(list: { Agent }, locals: { [number]: boolean }?)
	local omp: { [string]: string } = {}
	for _, agent in list do
		if agent.program == "omp" and agent.state ~= "exited" and agent.cwd ~= "" and (locals == nil or locals[agent.pane] == true) then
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
	phase_at = t
end

local function poll(cx: WindowCx)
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
	local times, changed = radar.track(load_since(), states, now)
	if changed then
		tern.kv.set(SINCE_KEY, times)
	end

	local list: { Agent } = {}
	local locals = local_panes(cx)
	for _, item in rows do
		local entry = times[tostring(item.pane)]
		local agent = make_agent(cx, item, locals, entry.at, entry.from, entry.looked)
		agent.dismissed = entry.dismissed
		table.insert(list, agent)
	end
	radar.sort(list)
	phase_end()
	refresh_contexts(cx, list)
	phase_end()
	attach_cache(list, locals)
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
	phase_end()
	export(now, cx.session:focused())
	phase_end()
	counts = radar.count(list)
	refresh_segments()
	last_error = nil
	update_canvases(cx)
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
	pcall(update_canvases, cx)
end

-- Several drivers poll, each skipping a tick another just ran. Tern disables a
-- hook for the rest of the VM's life after one call runs over its budget (a
-- stalled UI thread is enough), and timers, awaits, process callbacks and each
-- event are separate hooks. The timer and the sleep loop keep the pace. The
-- watch loop is a `sleep` child every WATCH_S seconds, whose end runs a process
-- callback: it polls only once the other two have stopped, so the export's
-- heartbeat goes on and the bar item stays. The window events poll too.
local function poll_due(): boolean
	return tern.now() - last_poll >= POLL_MS - 100
end

local function poll_if_due(cx: WindowCx?)
	if cx and poll_due() then
		safe_poll(cx)
	end
end

local function timer_loop(cx: WindowCx?)
	tern.timer(POLL_MS, timer_loop)
	poll_if_due(cx)
end

local function sleep_loop(_: nil, _err: string?, cx: WindowCx?)
	tern.sleep(POLL_MS):next(sleep_loop)
	poll_if_due(cx)
end

local WATCH_S = 10
local WATCH_ARGV = { "/bin/sleep", tostring(WATCH_S) }
local WATCH_OPTS = { timeout_ms = (WATCH_S + 5) * 1000 }
-- No poll for this long: the timer and the sleep loop have stopped.
local STALLED_MS = 3 * POLL_MS
local watch_warned = false

local function watch_loop(_result: ProcessResult?, cx: WindowCx?)
	local started, err = pcall(tern.process.run, WATCH_ARGV, WATCH_OPTS, watch_loop)
	if not started and not watch_warned then
		watch_warned = true
		tern.log.warn("agent-radar: cannot run the watch loop", tostring(err))
	end
	if cx and tern.now() - last_poll >= STALLED_MS then
		safe_poll(cx)
	end
end

for _, name in { "pane_created", "pane_closed", "tab_created", "tab_closed", "title", "cwd", "command_started", "command_finished" } do
	tern.on(name, function(_ev: any, cx: WindowCx)
		poll_if_due(cx)
	end)
end

-- A focus change is exported at once, outside the pace above: `active` names
-- the agent you are on, and a jump that polled just before it moved the focus
-- leaves this event's poll not due yet, so the bar would wait up to a second
-- for the next tick. A due poll exports the new focus itself; otherwise only
-- the export runs, on the last poll's queue, writing only when something
-- changed. Never both in one call: a poll can take most of the 50 ms a hook
-- gets. Before the first poll there is no queue to export.
tern.on("focus", function(ev: FocusEvent, cx: WindowCx)
	if poll_due() then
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

-- Opens the roster canvas, or shows the one this plugin already has.
local function show(cx: WindowCx)
	poll_if_due(cx)
	local panes = canvases(cx)
	if #panes > 0 then
		reveal(cx, panes[1])
		return
	end
	local from = cx.session:focused()
	local from_session = cx.sessions:current().id
	local main, bar, title = view(), dock(), canvas_title()
	local pane, err = cx.canvas:open({
		title = title,
		about = ABOUT,
		view = main,
		dock = bar,
		how = "tab",
	})
	if pane == nil then
		cx:toast("error", "Agent Radar could not open", err)
		return
	end
	shown[pane] = tern.json.encode({ title, main, bar })
	if from ~= nil and from ~= pane then
		back = { pane = from, session = from_session }
	end
end

-- Shows the roster or the settings in every Agent Radar canvas.
local function set_mode(cx: WindowCx, value: string)
	mode = if value == "settings" then "settings" else "agents"
	tern.kv.set("mode", mode)
	update_canvases(cx)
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
	run = function(cx: WindowCx)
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
	end,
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

tern.on("canvas_action", function(ev: CanvasAction, cx: WindowCx): boolean?
	local value = ev.value or ""
	if ev.act == "open" then
		open_row(cx, value)
	elseif ev.act == "set" then
		load_shared()
		settings = radar.toggle(settings, value)
		tern.kv.set(SETTINGS_KEY, settings)
		refresh_segments()
		update_canvases(cx)
	elseif ev.act == "mode" then
		set_mode(cx, value)
	else
		return false
	end
	return true
end)

tern.chrome.status(function(_pane: StatusPaneInfo): { StatusSegment }?
	return segments
end)

-- A reload need not emit window_start, so the drivers start at load.
tern.timer(0, timer_loop)
tern.sleep(POLL_MS // 2):next(sleep_loop)
if tern.runtime.os ~= "windows" then
	watch_loop(nil, nil)
end
