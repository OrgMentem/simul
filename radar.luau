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
	-- The state it was in before `state`, when known.
	from: string?,
	-- Some window has had its pane focused since it entered `state`.
	looked: boolean?,
	last_message: string?,
	-- The focused pane of this window: the user can see it.
	focused: boolean,
	-- Tern has raised its own attention alert for it (the "Finished its turn"
	-- banner, the check on its tab), which stays until the user sees the pane.
	alert: boolean,
	-- How much of its context window omp reports used, when it reports it.
	context: Context?,
}

-- omp's context meter: `value` is 0 to 1; `title` is omp's own tooltip.
export type Context = { value: number, label: string?, title: string? }

-- When each pane entered its state, keyed by `tostring(pane)` so it encodes as
-- a JSON object in `tern.kv`. Every window shares the map, and a remote pane can
-- have a different id in each window, so an entry also records when a window
-- last listed it (`seen`) and is dropped only once no window has for a while.
-- `from` is the state before this one; `looked` is set once a window has had
-- the pane focused during this spell.
export type Since = {
	[string]: { state: string, at: number, seen: number, from: string?, looked: boolean? },
}

-- How often a listed pane's `seen` is renewed, and how long an unlisted entry
-- is kept, in seconds.
local SEEN_EVERY = 30
local KEEP_UNSEEN = 120

export type Counts = { working: number, waiting: number, idle: number }

-- Sort rank per state; unknown states sort after these.
local RANK: { [string]: number } = { waiting_input = 1, working = 2, idle = 3, exited = 4 }

-- How many agents are working, waiting for input and idle. Exited agents and
-- states this version does not know are not counted. Only `state` counts, so
-- every kind of agent block is included.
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

-- The persisted entry times from what `tern.kv` holds: known keys of the right
-- type, else nothing.
function radar.since(raw: any): Since
	local out: Since = {}
	if type(raw) ~= "table" then
		return out
	end
	for key, entry in raw do
		if type(key) == "string" and type(entry) == "table" and type(entry.state) == "string" and type(entry.at) == "number" then
			out[key] = {
				state = entry.state,
				at = entry.at,
				seen = if type(entry.seen) == "number" then entry.seen else entry.at,
				from = if type(entry.from) == "string" then entry.from else nil,
				looked = if entry.looked == true then true else nil,
			}
		end
	end
	return out
end

-- Records when each listed pane entered its current state, and the state it
-- left. Keeps the time of a pane whose state did not change, stamps `now` on a
-- new or changed one, marks a pane `looked` once it is focused, and drops
-- entries that no window has listed for `KEEP_UNSEEN` seconds (another window
-- may still list a pane this one does not). Returns the new map and whether it
-- changed.
function radar.track(
	since: Since,
	panes: { { pane: number, state: string, focused: boolean? } },
	now: number
): (Since, boolean)
	local out: Since = {}
	local changed = false
	for _, row in panes do
		local key = tostring(row.pane)
		local entry = since[key]
		if entry and entry.state == row.state then
			local looked = entry.looked or row.focused == true
			if now - entry.seen >= SEEN_EVERY or looked ~= (entry.looked or false) then
				out[key] = {
					state = entry.state,
					at = entry.at,
					seen = now,
					from = entry.from,
					looked = if looked then true else nil,
				}
				changed = true
			else
				out[key] = entry
			end
		else
			out[key] = {
				state = row.state,
				at = now,
				seen = now,
				from = if entry then entry.state else nil,
				looked = if row.focused == true then true else nil,
			}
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

-- When the transition into `state` began, for a claim: the time `since` holds
-- for a pane in `state`, else `now` (no window has listed the change yet).
function radar.began(since: Since, pane: number, state: string, now: number): number
	local entry = since[tostring(pane)]
	return if entry ~= nil and entry.state == state then entry.at else now
end

-- The agents that began waiting for input since the last poll: known panes
-- (`prev` maps a pane to its state) whose state changed to waiting. A pane not
-- in `prev` (new, or the first poll) never counts, nor does the focused pane:
-- the user is looking at it.
function radar.newly_waiting(prev: { [number]: string }, agents: { Agent }): { Agent }
	local out: { Agent } = {}
	for _, agent in agents do
		local before = prev[agent.pane]
		if before ~= nil and before ~= agent.state and agent.state == "waiting_input" and not agent.focused then
			table.insert(out, agent)
		end
	end
	return out
end

-- Whether a finished turn gets a Radar notice: the agent reported `done` or
-- `failed` (a closed or exited agent is not a finished turn), the user is not
-- looking at its pane, and Tern raised no alert of its own for it. Returns the
-- notice kind ("finished" or "failed"), or nil.
function radar.finish_kind(result: string, agent: Agent): string?
	if result ~= "done" and result ~= "failed" then
		return nil
	end
	if agent.focused or agent.alert then
		return nil
	end
	return if result == "failed" then "failed" else "finished"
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

-- A finished turn nobody has looked at yet: the agent is idle, was working
-- before, and no window has had its pane focused since (or Tern's own alert
-- for it still stands). The pane in front of the user is never unseen.
function radar.unseen(agent: Agent): boolean
	if agent.state ~= "idle" or agent.focused then
		return false
	end
	return agent.alert or (agent.from == "working" and agent.looked ~= true)
end

-- The agents that need the user: those waiting for input, longest wait first,
-- then those that finished a turn unseen, most recent first.
function radar.attention(agents: { Agent }): { Agent }
	local waiting: { Agent } = {}
	local finished: { Agent } = {}
	for _, agent in agents do
		if agent.state == "waiting_input" then
			table.insert(waiting, agent)
		elseif radar.unseen(agent) then
			table.insert(finished, agent)
		end
	end
	radar.sort(waiting)
	radar.sort(finished)
	for _, agent in finished do
		table.insert(waiting, agent)
	end
	return waiting
end

-- The agent that needs the user after `focused` in `radar.attention` order,
-- wrapping around, or the first when `focused` is not one of them. Nil when
-- nothing needs the user. It is `focused` itself when that is the only one.
function radar.next_attention(agents: { Agent }, focused: number?): Agent?
	local list = radar.attention(agents)
	if #list == 0 then
		return nil
	end
	for i, agent in list do
		if agent.pane == focused then
			return list[i % #list + 1]
		end
	end
	return list[1]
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

-- Notices claimed so far, by `"<pane>:<kind>"`. Windows share the map through
-- `tern.kv`. An entry holds when the transition began (`began`), when its owner
-- claimed it (`at`) and which window did (`owner`).
export type Claims = { [string]: { began: number, at: number, owner: string } }

-- `began` times this many seconds apart name the same transition: two windows
-- stamp a finish from their own clocks, a second or so apart.
local CLAIM_SLACK = 2
-- How long a claim is kept, in seconds.
local CLAIM_KEEP = 600

-- The claims from what `tern.kv` holds: known keys of the right type, else
-- nothing.
function radar.claims(raw: any): Claims
	local out: Claims = {}
	if type(raw) ~= "table" then
		return out
	end
	for key, entry in raw do
		if type(key) == "string" and type(entry) == "table" and type(entry.began) == "number"
			and type(entry.at) == "number" and type(entry.owner) == "string" then
			out[key] = { began = entry.began, at = entry.at, owner = entry.owner }
		end
	end
	return out
end

-- Tries to claim the notice of one transition: `kind` ("waiting", "reminder",
-- "finished" or "failed") of `pane`, that began at `began`. Wins unless some
-- window already claimed the same transition, that is the same pane and kind
-- with a `began` within `CLAIM_SLACK`. A new transition of the same pane and
-- kind wins again. Returns whether `owner` won and the claims to store (those
-- given when it did not). Claims older than `CLAIM_KEEP` seconds are dropped.
function radar.claim(
	claims: Claims,
	pane: number,
	kind: string,
	began: number,
	now: number,
	owner: string
): (boolean, Claims)
	local key = tostring(pane) .. ":" .. kind
	local held = claims[key]
	if held ~= nil and math.abs(held.began - began) <= CLAIM_SLACK then
		return false, claims
	end
	local out: Claims = {}
	for other, entry in claims do
		if other ~= key and now - entry.at <= CLAIM_KEEP then
			out[other] = entry
		end
	end
	out[key] = { began = began, at = now, owner = owner }
	return true, out
end

-- Whether `claims` (read back after storing) still holds `owner`'s claim of
-- that transition. `tern.kv` has no compare-and-set, so a window that wrote at
-- the same moment as another can lose its claim here.
function radar.holds(claims: Claims, pane: number, kind: string, began: number, owner: string): boolean
	local held = claims[tostring(pane) .. ":" .. kind]
	return held ~= nil and held.owner == owner and math.abs(held.began - began) <= CLAIM_SLACK
end

-- The toast for agents that changed the same way in one poll (`kind` is
-- "waiting", "reminder", "finished" or "failed"): one agent is named with its
-- project as the detail; several are counted and named in the detail.
function radar.notice(kind: string, agents: { Agent }): (string, string?)
	if #agents == 1 then
		local agent = agents[1]
		local text = if kind == "waiting"
			then agent.name .. " is waiting for input"
			elseif kind == "reminder" then agent.name .. " is still waiting for input"
			elseif kind == "failed" then agent.name .. " failed"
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
		elseif kind == "failed" then string.format("%d agents failed", #agents)
		else string.format("%d agents finished", #agents)
	return text, radar.clip(table.concat(names, ", "), 120)
end

-- The toast level of a notice kind, one of Tern's toast levels.
function radar.level(kind: string): "success" | "info" | "error"
	if kind == "failed" then
		return "error"
	elseif kind == "finished" then
		return "success"
	end
	return "info"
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
	-- Play a system sound with each notice.
	sound: boolean,
}

-- The reminder delays a click on the setting steps through, in minutes.
radar.REMIND_STEPS = { 0, 5, 10, 30 }

-- Settings from what `tern.kv` holds: known keys of the right type, else the
-- defaults.
function radar.settings(raw: any): Settings
	local out: Settings = { toast_waiting = true, toast_finished = true, remind = 10, show_idle = true, sound = false }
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
	if type(raw.sound) == "boolean" then
		out.sound = raw.sound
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
	elseif name == "sound" then
		out.sound = not settings.sound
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

-- The first word of a command line that is the program: past `NAME=value`
-- settings, quotes honored. Nil for an empty command.
local function first_word(command: string): string?
	local rest = command
	while true do
		rest = string.match(rest, "^%s*(.-)$") or rest
		local word: string?
		local quote = string.sub(rest, 1, 1)
		if quote == '"' or quote == "'" then
			word = string.match(rest, "^" .. quote .. "([^" .. quote .. "]*)" .. quote)
			if word == nil then
				word = string.sub(rest, 2)
			end
		else
			word = string.match(rest, "^(%S+)")
		end
		if word == nil or word == "" then
			return nil
		end
		if quote ~= '"' and quote ~= "'" and string.match(word, "^[%a_][%w_]*=") then
			rest = string.sub(rest, #word + 1)
		else
			return word
		end
	end
end

-- The program an agent block runs, from its command line: `claude` for
-- `/usr/local/bin/claude --resume`, `omp` for `omp`. Nil without a command.
function radar.program(command: string?): string?
	if command == nil then
		return nil
	end
	local word = first_word(command)
	if word == nil then
		return nil
	end
	local name = basename(word)
	local bare = string.match(name, "^(.+)%.[eE][xX][eE]$")
	return bare or name
end

-- What to call an agent: its pane title, else the program its command runs,
-- else its project, else its pane. A title that only repeats the command (the
-- program's own path, which Tern shows until the program sets a title) does
-- not name anything, so it counts as no title.
function radar.name(title: string?, command: string?, project: string, pane: number): string
	if title ~= nil and title ~= "" then
		local first = if command ~= nil then first_word(command) else nil
		if first == nil or (title ~= first and title ~= basename(first)) then
			return title
		end
	end
	local program = radar.program(command)
	if program ~= nil then
		return program
	end
	if project ~= "" then
		return project
	end
	return "Agent " .. tostring(pane)
end

-- The nearest folder above `path`; nil at a root (`/`, `C:\`, `\\server\share`).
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

-- The context meter of an omp pane, read from its composer: the node with the
-- role `omp.composer.context` anywhere in the surface tree (`main`, `dock` or
-- `layer`, as `cx.session:surface` returns them). Nil when the tree holds none
-- or the node has no number, so a pane that does not report it shows nothing.
-- The node id moves between omp versions, so the role finds it.
function radar.context(tree: any): Context?
	if type(tree) ~= "table" then
		return nil
	end
	local stack: { any } = {}
	for _, region in { tree.layer, tree.dock, tree.main } do
		if type(region) == "table" then
			table.insert(stack, region)
		end
	end
	local visited = 0
	while #stack > 0 and visited < 500 do
		local node = table.remove(stack) :: any
		visited += 1
		local props = node.p
		if type(props) == "table" and props.role == "omp.composer.context" then
			if type(props.value) == "number" and props.value == props.value then
				return {
					value = math.clamp(props.value, 0, 1),
					label = if type(props.label) == "string" and props.label ~= "" then props.label else nil,
					title = if type(props.title) == "string" and props.title ~= "" then props.title else nil,
				}
			end
		end
		if type(node.c) == "table" then
			for i = #node.c, 1, -1 do
				table.insert(stack, node.c[i])
			end
		end
	end
	return nil
end

-- Context use at or above these fractions shows as a warning and as an error.
local CONTEXT_WARN = 0.5
local CONTEXT_BAD = 0.85

-- How alarming a context fraction is: "ok", "warn" (50% and up) or "bad" (85%
-- and up, where omp compacts on its own).
function radar.context_level(value: number): string
	if value >= CONTEXT_BAD then
		return "bad"
	elseif value >= CONTEXT_WARN then
		return "warn"
	end
	return "ok"
end

-- A context fraction as a whole percentage.
function radar.percent(value: number): number
	return math.floor(value * 100 + 0.5)
end

return radar
