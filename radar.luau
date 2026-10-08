--!strict
-- Agent Radar's pure logic: no `tern` calls, so `tests/radar.test.luau` runs
-- it under the plain `luau` CLI. `window.luau` feeds it what `cx.agents:list()`
-- reports and acts on the answers.

local radar = {}

-- An agent as the window half keeps it after each poll.
export type Agent = {
	pane: number,
	state: string, -- "working", "waiting_input", "idle", "exited" or a newer value
	name: string,
	project: string,
	cwd: string,
	model: string?,
	session: number?,
	since: number, -- os.time() when it entered `state`
	last_message: string?,
	-- The focused pane of this window: the user can see it.
	focused: boolean,
	-- Tern has raised its own attention alert for it (the "Finished its turn"
	-- banner, the check on its tab), which stays until the user sees the pane.
	alert: boolean,
}

-- When each pane entered its state, keyed by `tostring(pane)` so it encodes as
-- a JSON object in `tern.kv`. Every window shares the map, and a remote pane can
-- have a different id in each window, so an entry also records when a window
-- last listed it (`seen`) and is dropped only once no window has for a while.
export type Since = { [string]: { state: string, at: number, seen: number } }

-- How often a listed pane's `seen` is renewed, and how long an unlisted entry
-- is kept, in seconds.
local SEEN_EVERY = 30
local KEEP_UNSEEN = 120

export type Counts = { working: number, waiting: number, idle: number }

-- A transition worth a toast.
export type Change = { pane: number, kind: string } -- "waiting" or "finished"

-- Sort rank per state; unknown states sort after these.
local RANK: { [string]: number } = { waiting_input = 1, working = 2, idle = 3, exited = 4 }

-- How many agents are working, waiting for input and idle. Exited agents and
-- states this version does not know are not counted.
function radar.count(agents: { Agent }): Counts
	local counts = { working = 0, waiting = 0, idle = 0 }
	for _, agent in agents do
		if agent.state == "working" then
			counts.working += 1
		elseif agent.state == "waiting_input" then
			counts.waiting += 1
		elseif agent.state == "idle" then
			counts.idle += 1
		end
	end
	return counts
end

-- Records when each listed pane entered its current state. Keeps the time of
-- a pane whose state did not change, stamps `now` on a new or changed one, and
-- drops entries that no window has listed for `KEEP_UNSEEN` seconds (another
-- window may still list a pane this one does not). Returns the new map and
-- whether it changed.
function radar.track(since: Since, panes: { { pane: number, state: string } }, now: number): (Since, boolean)
	local out: Since = {}
	local changed = false
	for _, row in panes do
		local key = tostring(row.pane)
		local entry = since[key]
		if entry and entry.state == row.state then
			if now - entry.seen >= SEEN_EVERY then
				out[key] = { state = entry.state, at = entry.at, seen = now }
				changed = true
			else
				out[key] = entry
			end
		else
			out[key] = { state = row.state, at = now, seen = now }
			changed = true
		end
	end
	for key, entry in since do
		if out[key] == nil then
			if now - entry.seen < KEEP_UNSEEN then
				out[key] = entry
			else
				changed = true
			end
		end
	end
	return out, changed
end

-- The transitions between two polls that deserve a toast: a known agent that
-- starts waiting for input, or one that goes from working to idle without an
-- alert from Tern (Tern announces that turn itself). A pane not in `prev`
-- (new, or the first poll) never toasts, nor does the focused pane: the user
-- is looking at it.
function radar.changes(prev: { [number]: string }, agents: { Agent }): { Change }
	local out: { Change } = {}
	for _, agent in agents do
		local before = prev[agent.pane]
		if before ~= nil and before ~= agent.state and not agent.focused then
			local kind = if agent.state == "waiting_input"
				then "waiting"
				elseif agent.state == "idle" and before == "working" and not agent.alert then "finished"
				else nil
			if kind then
				table.insert(out, { pane = agent.pane, kind = kind })
			end
		end
	end
	return out
end

-- Of the agents that finished at the previous poll (`pending`), those that
-- still need a toast: Tern announces a finished turn itself when the user was
-- not looking (its `alert`), so only an agent that is still idle, unalerted
-- and unfocused one poll later gets one.
function radar.unannounced(pending: { number }, agents: { Agent }): { Agent }
	local out: { Agent } = {}
	for _, pane in pending do
		for _, agent in agents do
			if agent.pane == pane then
				if agent.state == "idle" and not agent.alert and not agent.focused then
					table.insert(out, agent)
				end
				break
			end
		end
	end
	return out
end

-- Roster order: waiting, working, idle, exited, then unknown states. Waiting
-- and working agents that have been so longest come first; idle and exited
-- ones that changed most recently come first, so a turn that just ended sits
-- at the top of its group.
function radar.sort(agents: { Agent })
	table.sort(agents, function(a: Agent, b: Agent): boolean
		local ra, rb = RANK[a.state] or 99, RANK[b.state] or 99
		if ra ~= rb then
			return ra < rb
		end
		if a.since ~= b.since then
			if a.state == "idle" or a.state == "exited" then
				return a.since > b.since
			end
			return a.since < b.since
		end
		return a.pane < b.pane
	end)
end

-- The agent in `state` to show next: the one after `focused` in roster order
-- (longest waiting first, most recently idle first), wrapping around, or the
-- first when `focused` is not such an agent. Nil when no agent is in `state`.
function radar.next_agent(agents: { Agent }, state: string, focused: number?): Agent?
	local matching: { Agent } = {}
	for _, agent in agents do
		if agent.state == state then
			table.insert(matching, agent)
		end
	end
	if #matching == 0 then
		return nil
	end
	radar.sort(matching)
	for i, agent in matching do
		if agent.pane == focused then
			return matching[i % #matching + 1]
		end
	end
	return matching[1]
end

-- Waiting agents that have waited `limit` seconds or more and still need a
-- reminder: one per waiting spell, never for the focused pane. `reminded`
-- maps a pane to the `since` of the spell it was reminded of (or that was
-- already overdue when the radar started). Returns the agents to remind and
-- the map for the next poll, which keeps only panes that still wait.
function radar.reminders(
	agents: { Agent },
	now: number,
	limit: number,
	reminded: { [number]: number }
): ({ Agent }, { [number]: number })
	local due: { Agent } = {}
	local out: { [number]: number } = {}
	for _, agent in agents do
		if agent.state == "waiting_input" then
			if reminded[agent.pane] == agent.since then
				out[agent.pane] = agent.since
			elseif limit > 0 and now - agent.since >= limit and not agent.focused then
				table.insert(due, agent)
				out[agent.pane] = agent.since
			end
		end
	end
	return due, out
end

-- The toast for agents that changed the same way in one poll (`kind` is
-- "waiting", "finished" or "reminder"): one agent is named with its project as
-- the detail; several are counted and named in the detail.
function radar.notice(kind: string, agents: { Agent }): (string, string?)
	if #agents == 1 then
		local agent = agents[1]
		local text = if kind == "waiting"
			then agent.name .. " is waiting for input"
			elseif kind == "reminder" then agent.name .. " is still waiting for input"
			else agent.name .. " finished"
		return text, if agent.project ~= "" then agent.project else nil
	end
	local names: { string } = {}
	for _, agent in agents do
		table.insert(names, agent.name)
	end
	local text = if kind == "waiting"
		then string.format("%d agents are waiting for input", #agents)
		elseif kind == "reminder" then string.format("%d agents are still waiting for input", #agents)
		else string.format("%d agents finished", #agents)
	return text, radar.clip(table.concat(names, ", "), 120)
end

-- User settings, shared by every window through `tern.kv`.
export type Settings = {
	-- Toast when an agent starts waiting for input.
	toast_waiting: boolean,
	-- Toast when an agent finishes a turn that Tern did not announce.
	toast_finished: boolean,
	-- Remind once when an agent has waited this many minutes; 0 is off.
	remind: number,
	-- Show the idle count in the status line.
	show_idle: boolean,
}

-- The reminder delays a click on the setting steps through, in minutes.
radar.REMIND_STEPS = { 0, 5, 10, 30 }

-- Settings from what `tern.kv` holds: known keys of the right type, else the
-- defaults.
function radar.settings(raw: any): Settings
	local out: Settings = { toast_waiting = true, toast_finished = true, remind = 10, show_idle = true }
	if type(raw) ~= "table" then
		return out
	end
	if type(raw.toast_waiting) == "boolean" then
		out.toast_waiting = raw.toast_waiting
	end
	if type(raw.toast_finished) == "boolean" then
		out.toast_finished = raw.toast_finished
	end
	if type(raw.remind) == "number" and table.find(radar.REMIND_STEPS, raw.remind) then
		out.remind = raw.remind
	end
	if type(raw.show_idle) == "boolean" then
		out.show_idle = raw.show_idle
	end
	return out
end

-- `settings` with `name` flipped, or for `remind` moved to the next step.
-- Unknown names change nothing.
function radar.toggle(settings: Settings, name: string): Settings
	local out = table.clone(settings)
	if name == "toast_waiting" then
		out.toast_waiting = not settings.toast_waiting
	elseif name == "toast_finished" then
		out.toast_finished = not settings.toast_finished
	elseif name == "show_idle" then
		out.show_idle = not settings.show_idle
	elseif name == "remind" then
		local steps = radar.REMIND_STEPS
		local i = table.find(steps, settings.remind) or 0
		out.remind = steps[i % #steps + 1]
	end
	return out
end

-- The roster's group heading for a state.
function radar.group(state: string): string
	if state == "waiting_input" then
		return "Waiting for input"
	elseif state == "working" then
		return "Working"
	elseif state == "idle" then
		return "Idle"
	elseif state == "exited" then
		return "Exited"
	end
	return "Other"
end

-- Both separators count, so Windows paths (`C:\work\repo`) split too.
local function basename(path: string): string
	return string.match(path, "([^/\\]+)[/\\]*$") or path
end

-- The folder above `path`; nil at a root (`/`, `C:\`, `\\server\share`).
local function parent(path: string): string?
	local up = string.match(path, "^(.*)[/\\][^/\\]+[/\\]*$")
	if up == nil or up == "" or string.match(up, "^%a:$") or string.match(up, "^[/\\][/\\][^/\\]*$") then
		return nil
	end
	return up
end

-- The project of a working directory: the name of the nearest folder at or
-- above `cwd` that holds `.git`, else the name of `cwd` itself. `has_git(dir)`
-- answers whether `dir/.git` exists; nil means the directory cannot be checked
-- from here (a remote host), so the name of `cwd` is used. Empty for an
-- unknown directory.
function radar.project(cwd: string, has_git: ((dir: string) -> boolean)?): string
	if cwd == "" then
		return ""
	end
	local dir: string? = if has_git then cwd else nil
	while dir ~= nil do
		if (has_git :: (string) -> boolean)(dir) then
			return basename(dir)
		end
		dir = parent(dir)
	end
	return basename(cwd)
end

-- `text` on one line, cut to `max` characters with a trailing ellipsis.
function radar.clip(text: string, max: number): string
	local line = string.gsub(text, "%s+", " ")
	line = string.match(line, "^%s*(.-)%s*$") or line
	local length = utf8.len(line)
	if length == nil then
		return if #line <= max then line else string.sub(line, 1, max - 1) .. "…"
	end
	if length <= max then
		return line
	end
	local cut = utf8.offset(line, max) or (#line + 1)
	return string.sub(line, 1, cut - 1) .. "…"
end

-- `path` with the home directory written `~`.
function radar.tilde(path: string, home: string?): string
	if home and home ~= "" then
		if path == home then
			return "~"
		end
		if string.sub(path, 1, #home + 1) == home .. "/" then
			return "~" .. string.sub(path, #home + 1)
		end
	end
	return path
end

return radar
