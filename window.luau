--!strict
-- Agent Radar, window half. Every second it reads `cx.agents:list()` and:
--   * keeps status line segments with how many agents work, wait and idle;
--   * toasts when an agent starts waiting for input, when one finishes a turn
--     that Tern did not announce itself, and once when one has waited long;
--   * keeps the Agent Radar canvas (the roster, or its settings) up to date.
-- Commands: "Show Agent Radar" opens the roster, "Jump to next agent waiting
-- for input" (cmd+alt+j) and "Jump to next idle agent" cycle through agents,
-- "Jump back" (cmd+alt+shift+j) returns to the pane shown before the last
-- jump, and "Agent Radar settings" opens the settings. A click on a roster row
-- focuses that agent.

local radar = require("./radar")

type Agent = radar.Agent

local ID = tern.plugin.id
local OPEN = "plugin." .. ID .. ".open"
local NEXT = "plugin." .. ID .. ".next-waiting"
local TITLE = "Agent Radar"
local ABOUT = "Every agent in Tern with its project, its state and how long it has been in that state, "
	.. "and Agent Radar's settings. Clicking a row opens that agent; clicking a setting changes it. "
	.. "Agent Radar only reads agent state; it never types into an agent."
local POLL_MS = 1000
local SINCE_KEY = "since"
local SETTINGS_KEY = "settings"
local HOME = tern.getenv("HOME")
local MOD = if tern.runtime.os == "macos" then "cmd" else "ctrl"
local NEXT_KEY = MOD .. "+alt+j"
local BACK_KEY = MOD .. "+alt+shift+j"
-- `role` of a roster row; radar.css styles it as a button.
local ROW_ROLE = "agent-radar.row"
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
-- Panes that finished at the last poll, toasted at this one unless Tern
-- announced them (see `radar.unannounced`).
local finished: { number } = {}
-- Waiting spells already reminded of (see `radar.reminders`).
local reminded: { [number]: number } = {}
-- Where the last jump left from, for "Jump back".
local back: { pane: number, session: number? }? = nil
-- Project name per working directory.
local projects: { [string]: string } = {}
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
	local out: radar.Since = {}
	if ok and type(value) == "table" then
		for key, entry in value do
			if type(key) == "string" and type(entry) == "table"
				and type(entry.state) == "string" and type(entry.at) == "number" then
				local seen = if type(entry.seen) == "number" then entry.seen else entry.at
				out[key] = { state = entry.state, at = entry.at, seen = seen }
			end
		end
	end
	return out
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
	end
	local ms = math.max(0, now - agent.since) * 1000
	return tern.ui.node("agent", {
		key = "a" .. tostring(agent.pane),
		role = ROW_ROLE,
		name = agent.name,
		agent = if agent.project ~= "" then agent.project else nil,
		badges = badges,
		task = if agent.last_message then radar.clip(agent.last_message, 200) else nil,
		status = ROW_STATUS[agent.state] or "parked",
		model = agent.model,
		-- `agent` counts `age` live only while running or pending and shows a
		-- frozen `took` otherwise. Every poll sends both again from `since`.
		stats = if agent.state == "working" or agent.state == "waiting_input"
			then { age = ms }
			else { took = ms },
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
		tern.ui.text({ tern.ui.span("Start omp in any pane and it shows up here.", "muted") }),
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
		setting("toast_finished", "Toast when an agent finishes a turn",
			"Only when Tern did not announce the turn itself.",
			on_off(s.toast_finished), s.toast_finished),
		setting("remind", "Remind me when an agent keeps waiting",
			"One more toast per wait. A click steps through Off, 5, 10 and 30 minutes.",
			if s.remind > 0 then string.format("After %d min", s.remind) else "Off", s.remind > 0),
		setting("show_idle", "Show the idle count in the status line",
			"Working and waiting counts always show while an agent is open.",
			on_off(s.show_idle), s.show_idle),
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
		tern.ui.node("kbd", { keys = string.split(NEXT_KEY, "+") }),
		line("next waiting", "muted"),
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
			command = if c.waiting > 0 then NEXT else OPEN,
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

-- Polling

local function poll(cx: WindowCx)
	load_shared()
	local rows = cx.agents:list()
	local states: { { pane: number, state: string } } = {}
	for _, item in rows do
		table.insert(states, { pane = item.pane, state = str(item.state) or "unknown" })
	end
	local since, changed = radar.track(load_since(), states, os.time())
	if changed then
		tern.kv.set(SINCE_KEY, since)
	end

	local list: { Agent } = {}
	local locals = local_panes(cx)
	for i, item in rows do
		local extra = item :: any -- this build also reports title, session, focused and alert
		local cwd = str(item.cwd) or ""
		local project = project_of(cwd, locals == nil or locals[item.pane] == true)
		local name = str(extra.title)
		if name == nil then
			local info = cx.session:pane(item.pane)
			name = if info then str(info.title) else nil
		end
		table.insert(list, {
			pane = item.pane,
			state = states[i].state,
			name = name or (if project ~= "" then project else "Agent " .. tostring(item.pane)),
			project = project,
			cwd = cwd,
			model = str(item.model),
			session = if type(extra.session) == "number" then extra.session else nil,
			since = since[tostring(item.pane)].at,
			last_message = str(item.last_message),
			focused = extra.focused == true,
			alert = extra.alert == true,
		})
	end
	radar.sort(list)
	agents = list

	if prev ~= nil then
		-- Tern shows one toast at a time, so each kind of change becomes one
		-- toast, and waiting goes last to stay up.
		local done = radar.unannounced(finished, list)
		if #done > 0 and settings.toast_finished then
			cx:toast("success", radar.notice("finished", done))
		end
		finished = {}
		local due
		due, reminded = radar.reminders(list, os.time(), settings.remind * 60, reminded)
		if #due > 0 then
			cx:toast("info", radar.notice("reminder", due))
		end
		local waiting: { Agent } = {}
		for _, change in radar.changes(prev, list) do
			local agent = find(change.pane)
			if change.kind == "finished" then
				table.insert(finished, change.pane)
			elseif agent then
				table.insert(waiting, agent)
			end
		end
		if #waiting > 0 and settings.toast_waiting then
			cx:toast("info", radar.notice("waiting", waiting))
		end
	else
		-- Waits that were already long when the radar started get no reminder.
		reminded = {}
		for _, agent in list do
			if agent.state == "waiting_input" and settings.remind > 0
				and os.time() - agent.since >= settings.remind * 60 then
				reminded[agent.pane] = agent.since
			end
		end
	end
	local seen: { [number]: string } = {}
	for _, agent in list do
		seen[agent.pane] = agent.state
	end
	prev = seen
	counts = radar.count(list)
	refresh_segments()
	last_error = nil
	update_canvases(cx)
	toasted_error = nil
end

-- Polls. A failure is logged, toasted once until a poll succeeds or fails
-- differently, and shown in the roster's dock while it lasts.
local function safe_poll(cx: WindowCx)
	last_poll = tern.now()
	local ok, err = pcall(poll, cx)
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

-- Two drivers poll, each skipping a tick the other just ran. Tern disables a
-- hook for the rest of the VM's life after one call runs over its budget (a
-- stalled UI thread is enough), and timers and awaits are separate hooks: if
-- one driver is disabled, the other keeps the radar alive.
local function poll_if_due(cx: WindowCx?)
	if cx and tern.now() - last_poll >= POLL_MS - 100 then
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

-- Shows `pane`, switching to its session first when it lives in another one,
-- and remembers where it left from for "Jump back".
local function reveal(cx: WindowCx, pane: number, session: number?)
	local from = cx.session:focused()
	local from_session = cx.sessions:current().id
	local target = session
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
	if target ~= nil and target ~= from_session then
		cx.sessions:switch(target)
	end
	cx.layout:focus(pane)
	if from ~= nil and from ~= pane then
		back = { pane = from, session = from_session }
	end
end

-- Opens the roster canvas, or shows the one this plugin already has.
local function show(cx: WindowCx)
	safe_poll(cx)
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
	safe_poll(cx)
	local target = radar.next_agent(agents, state, cx.session:focused())
	if target == nil then
		cx:toast("info", none)
		return
	end
	reveal(cx, target.pane, target.session)
end

-- Commands

tern.command({
	id = "open",
	title = "Show Agent Radar",
	icon = "app-omp",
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
	id = "next-waiting",
	title = "Jump to next agent waiting for input",
	icon = "bell",
	keys = { NEXT_KEY },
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
