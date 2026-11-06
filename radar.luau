--!strict
-- Agent Radar's pure logic: no `tern` calls, so `tests/radar.test.luau` runs
-- it under the plain `luau` CLI. `window.luau` feeds it what `cx.agents:list()`
-- reports and acts on the answers.

local cache = require("./cache")
local Contracts = require("./lib/contracts")

local radar = {}

-- An agent as the window half keeps it after each poll.
export type Agent = {
	pane: number,
	state: string, -- "working", "waiting_input", "idle", "exited", "parked" or a newer value
	name: string,
	project: string,
	cwd: string,
	home: string?, -- `cwd` in the main checkout when `cwd` is in a linked worktree (radar.repo)
	model: string?,
	session: number?,
	since: number, -- os.time() when it entered `state`
	-- The state it was in before `state`, when known.
	from: string?,
	-- Some window has had its pane focused since it entered `state`.
	looked: boolean?,
	-- The user dismissed it during this spell: it is out of the queue until its
	-- state changes.
	dismissed: boolean?,
	-- This idle spell began when Agent Radar restarted it: omp's start is not a
	-- finished turn.
	restarted: boolean?,
	-- The restart came during a finished turn that had no new prompt yet: the
	-- restarted spell still counts as that turn.
	turn: boolean?,
	last_message: string?,
	-- The focused pane of this window: the user can see it.
	focused: boolean,
	-- Tern has raised its own attention alert for it (the "Finished its turn"
	-- banner, the check on its tab), which stays until the user sees the pane.
	alert: boolean,
	-- How much of its context window omp reports used, when it reports it.
	context: Context?,
	-- omp's prediction of the user's next message, read with the context
	-- from its composer (`radar.composer`); nil when it offers none.
	prediction: string?,
	-- The program the agent runs, `radar.program` of its command: "omp" for omp.
	program: string?,
	-- What is known about its prompt cache; nil when nothing is.
	cache: cache.Facts?,
	-- How the omp behind it runs (its process, version and session file), from
	-- the host half; nil for an agent that is not a local omp.
	launch: Launch?,
	-- The newest omp installed, when the host half could ask it.
	latest: string?,
	-- True for a parked agent's pane: its row brings the pane back to a tab.
	parked: boolean?,
	-- The `agent_finished` result of its last finished turn ("done", "failed",
	-- "exited" or "closed"). The window records it on the state spell
	-- (`radar.finish`); it stays while the agent is idle or exited and is gone
	-- once the agent works or waits for input again.
	result: string?,
	-- The last `tern run|send <pane>` of this agent's current turn, from the
	-- host's transcript facts (`turns_v2`): the pane it handed work to and when.
	handoff: { to: number, at: number }?,
	-- When this agent handed work to any pane in the last hour (epoch s, newest
	-- last), from the same facts.
	handoffs: { number }?,
	-- NAME of the "[NAME session]" prefix of its last prompt: the title tag of
	-- the agent that drove it, for a driver whose own transcript shows no handoff.
	prompt_from: string?,
	-- Set by `radar.pairs` on every poll: the pane of a live agent that holds
	-- the turn while this one waits for it. A waiting agent is not in the queue.
	waiting_on: number?,
	-- Set by `radar.pairs`: this agent handed work to a partner that never took
	-- it, or both stopped handing work back; a finished turn in the queue.
	loop_stopped: boolean?,
	-- Set by the window on every poll (`WModel.mark_reasons`): the reason kind
	-- the card of an agent that needs the user shows ("dialog", "asks", …). The
	-- queue orders agents whose cache does not decide by it.
	reason_kind: string?,
	-- Tern lists the agent but no longer draws it: its row has no model and its
	-- pane has no surface (`radar.undrawn`). Its pane looks
	-- blank, so it is in the queue until a restart draws it again.
	undrawn: boolean?,
}

-- How an omp agent runs, from `tern process` on its pane: what the host half
-- stores per pane (`versions` in `tern.kv`) and what a restart needs.
export type Launch = {
	-- The omp process, the pane's foreground process.
	pid: number,
	-- The omp version it runs, when known, and how that is known: "process"
	-- (its executable's name: Tern's managed omp names each build by its
	-- version) or "transcript" (the newest build stamp in its session file).
	version: string?,
	via: string?,
	-- The command line it was started with, and its working directory.
	argv: { string },
	cwd: string,
	-- The shell omp runs in and the shell's directory; nil when omp is the
	-- pane's own program, which leaves no prompt to start a new omp from.
	shell: number?,
	shell_cwd: string?,
	-- The session file Tern links to the pane; nil when it names none.
	file: string?,
}

-- What the host half stores as `versions`: the newest omp installed, the
-- binary that says so, and the launch of each local omp pane by its window id.
export type Versions = { latest: string?, bin: string?, panes: { [number]: Launch } }

-- omp's context meter: `value` is 0 to 1; `label` and `total` are the percent
-- and the context window as omp writes them ("41%", "1M"); `title` is omp's own
-- tooltip.
export type Context = { value: number, label: string?, total: string?, title: string? }

-- When each pane entered its state, keyed by `tostring(pane)` so it encodes as
-- a JSON object in `tern.kv`. Every window shares the map, and a remote pane can
-- have a different id in each window, so an entry also records when a window
-- last listed it (`seen`) and is dropped only once no window has for a while.
-- `from` is the state before this one; `looked` is set once a window has had
-- the pane focused during this spell; `dismissed` once the user dismissed it;
-- `restarted` when the spell is the idle that follows a restart, and `turn`
-- when that restart came during a finished turn (see `radar.settle_restarts`).
-- `result` is how the last finished turn ended (`radar.finish`). `bound` is
-- the omp the partner pane of the pane's handoff ran when the handoff was
-- first seen (`radar.bind`).
export type Bound = { to: number, at: number, file: string?, pid: number? }
export type Since = {
	[string]: {
		state: string,
		at: number,
		seen: number,
		from: string?,
		looked: boolean?,
		dismissed: boolean?,
		restarted: boolean?,
		turn: boolean?,
		result: string?,
		bound: Bound?,
	},
}

-- How often a listed pane's `seen` is renewed, and how long an unlisted entry
-- is kept, in seconds. Each renewal rewrites the shared `since` map (and the
-- plugin's whole kv.json); half of KEEP_UNSEEN still keeps a listed pane.
local SEEN_EVERY = 60
local KEEP_UNSEEN = 120

export type Counts = { working: number, waiting: number, idle: number }

-- Sort rank per state; unknown states sort after these. "parked" is an omp
-- whose pane is in no tab (the host half finds it; Tern's agent list does not
-- name it): it goes last, out of the queue and the counts.
local RANK: { [string]: number } = { waiting_input = 1, working = 2, idle = 3, exited = 4, parked = 5 }

-- The programs of the agents Tern itself knows: omp, and the CLIs it opens as
-- chats. One of them as a pane's program makes the pane an agent even before
-- Tern reports its model.
local AGENT_PROGRAMS: { [string]: boolean } = { omp = true, claude = true, codex = true, copilot = true }

-- Whether a block that `cx.agents:list()` reports is an agent: Tern reports a
-- model for it, or a reply, or its program is a known agent's (`program` as
-- `radar.program` names it). Older Terns listed any pane that reports progress
-- with OSC 9;4 as an agent block, for example a script's tab that waits for
-- Touch ID or a build with a progress bar; Tern 0.9.10 keeps such a pane a
-- `terminal` and out of the list, but lists other full-screen programs as
-- agent panes (`rumen tui`, seen live 2026-11-04). Those have none of the
-- three, and Agent Radar leaves them out of everything: the queue, the bar, the
-- keys, the roster, the counts and the toasts. An omp whose surface Tern lost
-- keeps its row but loses its model and command (and its message while its
-- session has no turn; proven in a sandbox, 2026-11-04): the window then
-- gives the program its pane runs (`pane_program` in window.luau).
function radar.is_agent(model: string?, last_message: string?, program: string?): boolean
	return (model ~= nil and model ~= "")
		or (last_message ~= nil and last_message ~= "")
		or (program ~= nil and AGENT_PROGRAMS[program] == true)
end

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
				dismissed = if entry.dismissed == true then true else nil,
				restarted = if entry.restarted == true then true else nil,
				turn = if entry.turn == true then true else nil,
				result = if type(entry.result) == "string" then entry.result else nil,
				bound = if type(entry.bound) == "table" and type(entry.bound.to) == "number" and type(entry.bound.at) == "number"
					then {
						to = entry.bound.to,
						at = entry.bound.at,
						file = if type(entry.bound.file) == "string" then entry.bound.file else nil,
						pid = if type(entry.bound.pid) == "number" then entry.bound.pid else nil,
					}
					else nil,
			}
		end
	end
	return out
end

-- Records when each listed pane entered its current state, and the state it
-- left. Keeps the time of a pane whose state did not change, stamps `now` on a
-- new or changed one, marks a pane `looked` once it is focused, and drops
-- entries that no window has listed for `KEEP_UNSEEN` seconds (another window
-- may still list a pane this one does not). `watching` is when this window
-- began to list panes: an entry also stays `KEEP_UNSEEN` seconds past it, as
-- a window that opens after none ran finds every `seen` old and lists some
-- agents only from its second poll on (a relaunched sandbox window listed 2
-- of 5 omps at first). Dropped there, an agent loses its spell (`from`,
-- `turn`, `dismissed`, `looked`), and a finished turn leaves the queue. Returns the
-- new map and whether it changed. The `result` of a finished turn stays while
-- the pane is idle or exited and goes when it works or waits for input.
function radar.track(
	since: Since,
	panes: { { pane: number, state: string, focused: boolean? } },
	now: number,
	watching: number?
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
					dismissed = entry.dismissed,
					restarted = entry.restarted,
					turn = entry.turn,
					result = entry.result,
					bound = entry.bound,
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
				result = if entry ~= nil and (row.state == "idle" or row.state == "exited") then entry.result else nil,
				bound = if entry ~= nil then entry.bound else nil,
			}
			changed = true
		end
	end
	for key, entry in since do
		if out[key] == nil then
			local last = if watching ~= nil and watching > entry.seen then watching else entry.seen
			if now - last < KEEP_UNSEEN then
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

-- `since` with the pane's current spell marked dismissed: it leaves the queue
-- until its state changes. Unchanged when the pane has no entry.
function radar.dismiss(since: Since, pane: number): Since
	local key = tostring(pane)
	local entry = since[key]
	if entry == nil then
		return since
	end
	local out = table.clone(since)
	local marked = table.clone(entry)
	marked.dismissed = true
	out[key] = marked
	return out
end

-- `since` with how the pane's last turn ended (`agent_finished`'s result):
-- "done", "failed", "exited" or "closed". `radar.track` keeps it while the pane
-- is idle or exited and drops it when the pane works or waits for input. A
-- pane no window has listed yet gets an entry at `now`, so the result is not
-- lost before the first poll; it counts as exited for "exited" and "closed",
-- else idle (a wrong guess is replaced by the next poll's state).
function radar.finish(since: Since, pane: number, result: string, now: number): Since
	local key = tostring(pane)
	local entry = since[key]
	local out = table.clone(since)
	if entry == nil then
		local state = if result == "exited" or result == "closed" then "exited" else "idle"
		out[key] = { state = state, at = now, seen = now, result = result }
	else
		local marked = table.clone(entry)
		marked.result = result
		out[key] = marked
	end
	return out
end

-- The jump history a window keeps in `tern.kv` (`history`), so a reload keeps
-- "Previous agent" and "Jump back": the recently focused agents, newest first,
-- at most `keep`, and where the last jump left from.
export type History = { recent: { number }, back: { pane: number, session: number? }? }

function radar.history(raw: any, keep: number): History
	local out: History = { recent = {}, back = nil }
	if type(raw) ~= "table" then
		return out
	end
	if type(raw.recent) == "table" then
		for _, pane in raw.recent do
			if type(pane) == "number" and #out.recent < keep and not table.find(out.recent, pane) then
				table.insert(out.recent, pane)
			end
		end
	end
	local back = raw.back
	if type(back) == "table" and type(back.pane) == "number" then
		out.back = { pane = back.pane, session = if type(back.session) == "number" then back.session else nil }
	end
	return out
end

-- The state each pane was in as `since` holds it, keyed like the poll's `prev`:
-- what a window that just loaded compares its first poll with, so a wait that
-- began while it reloaded still toasts, and one that already did does not.
function radar.stored_states(since: Since): { [number]: string }
	local out: { [number]: string } = {}
	for key, entry in since do
		local pane = tonumber(key)
		if pane ~= nil then
			out[pane] = entry.state
		end
	end
	return out
end

-- The restarts not yet settled, keyed by `tostring(pane)` as `tern.kv` holds
-- them: when (`os.time()`) each began, when its restart reported success, and
-- whether it came during a finished turn (`turn`) and whether that turn had
-- been looked at (`looked`), which the restarted spell keeps.
export type Mark = { began: number, done: number?, turn: boolean?, looked: boolean? }
export type Restarts = { [string]: Mark }

function radar.restarts(raw: any): Restarts
	local out: Restarts = {}
	if type(raw) == "table" then
		for key, mark in raw do
			if type(key) == "string" and type(mark) == "table" and type(mark.began) == "number" then
				out[key] = {
					began = mark.began,
					done = if type(mark.done) == "number" then mark.done else nil,
					turn = if mark.turn == true then true else nil,
					looked = if mark.looked == true then true else nil,
				}
			end
		end
	end
	return out
end

-- The mark of a restart of `agent` that begins at `now`. A finished turn the
-- user had not dismissed stays one through the restart: a restart for a new
-- omp is not an answer to the agent.
function radar.restart_mark(agent: Agent, now: number): Mark
	local turn = radar.finished(agent) and agent.dismissed ~= true
	return {
		began = now,
		turn = if turn then true else nil,
		looked = if turn and (agent.looked == true or agent.focused) then true else nil,
	}
end

-- Marks every idle spell of a pane while its restart is pending
-- (`restarted`), so a restart is never a finished turn of its own: not omp's
-- start after it, and not Tern's alert for the old omp's exit when the pane
-- stays idle throughout. A restart that came during a finished turn passes it
-- on (`turn`, and `looked` when the user had seen it), so the agent keeps its
-- place in the queue. A restart settles once a spell that began after it is
-- idle, or `grace` seconds after it reported success; one older than `keep`
-- seconds is dropped. Returns the new map, the restarts left, and whether
-- either changed.
function radar.settle_restarts(since: Since, restarts: Restarts, now: number, keep: number, grace: number): (Since, Restarts, boolean)
	local out = since
	local left: Restarts = {}
	local changed = false
	for key, mark in restarts do
		local entry = out[key]
		local idle = entry ~= nil and entry.state == "idle"
		if idle and entry.restarted ~= true then
			if out == since then
				out = table.clone(since)
			end
			local marked = table.clone(entry)
			marked.restarted = true
			if mark.turn then
				marked.turn = true
				if mark.looked then
					marked.looked = true
				end
			end
			out[key] = marked
			changed = true
		end
		local settled = (idle and entry.at >= mark.began) or (mark.done ~= nil and now - mark.done > grace)
		if settled or now - mark.began > keep then
			changed = true
		else
			left[key] = mark
		end
	end
	return out, left, changed
end

-- The recently focused agents, newest first: `pane` moves to the front, panes
-- no longer in `alive` drop out, and at most `keep` stay.
function radar.remember(recent: { number }, pane: number?, alive: { [number]: boolean }, keep: number): { number }
	local out: { number } = {}
	if pane ~= nil and alive[pane] then
		table.insert(out, pane)
	end
	for _, other in recent do
		if #out >= keep then
			break
		end
		if other ~= pane and alive[other] then
			table.insert(out, other)
		end
	end
	return out
end

-- The agent to go back to: the most recently focused one that is not
-- `focused`, or nil when there is none.
function radar.previous_agent(recent: { number }, focused: number?): number?
	for _, pane in recent do
		if pane ~= focused then
			return pane
		end
	end
	return nil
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
	table.sort(agents, radar.state_before)
end

-- Whether `a` comes before `b` in roster order. Any agent-like record with a
-- state, a since and a pane takes part, so a merged list of agents from
-- several windows (lib/wmodel.luau `WModel.merge`) is ordered as one window's.
function radar.state_before(a: { read state: string, read since: number, read pane: number }, b: { read state: string, read since: number, read pane: number }): boolean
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
-- for it still stands). The pane in front of the user is never unseen. The
-- idle after a restart is unseen only as the turn it carries (`turn`), when
-- nobody had looked at that turn: Tern's alert for the old omp's exit is not
-- one.
function radar.unseen(agent: Agent): boolean
	if agent.state ~= "idle" or agent.focused then
		return false
	end
	if agent.restarted then
		return agent.turn == true and agent.looked ~= true
	end
	return agent.alert or (agent.from == "working" and agent.looked ~= true)
end

-- Whether the user has seen an agent that needs them, for the bar, which dims
-- its marker: a window has its pane focused, or had it focused during this
-- spell (`looked`), and Tern's own alert for it is gone. Tern raises that alert
-- when a turn ends where the user cannot see it, also in the focused pane of a
-- window behind another app (proven in a 0.9.7 sandbox), and keeps it until
-- the user sees the pane, so the focus alone is not enough. After a restart,
-- Tern's alert for the old omp's exit is not one: the turn it carries counts.
function radar.seen(agent: Agent): boolean
	if agent.restarted then
		return agent.focused or agent.looked == true
	end
	return not agent.alert and (agent.focused or agent.looked == true)
end

type Keyed = { agent: Agent, rank: number, deadline: number, weight: number }

-- Queue order of the agents that need the user: what waiting costs them now.
-- 1: the cache is in the last quarter of its lifetime, earliest deadline first.
-- 2: the cache is warm, earliest deadline first. 3: lifetime unknown. 4: the
-- cache is already cold. In 3 and 4 the cost does not decide, so the reason
-- does (IMPORTANCE), then the longest wait.
local QUEUE_RANK: { [string]: number } = { expiring = 1, warm = 2, unknown = 3, cold = 4 }

-- How much a reason weighs, most important first: an agent Tern no longer
-- draws (nothing else can be done with it before a restart) or a question open
-- in the pane (the turn waits), a question in the message, an offer that waits
-- for a go-ahead, work that cannot go on, a stopped loop or a reason the judge
-- was unsure of, then a report. The kinds are the judge's (Contracts.JUDGE).
local IMPORTANCE: { [string]: number } = {
	undrawn = 1,
	dialog = 1,
	waiting = 1,
	asks = 2,
	offers = 3,
	blocked = 4,
	failed = 4,
	loop_stopped = 5,
	unsure = 5,
	done = 6,
	finished = 6,
}

-- An agent's IMPORTANCE; without a marked kind, a wait for input counts as
-- one and anything else as a finished turn.
local function weight(agent: Agent): number
	return radar.reason_weight(agent.reason_kind, agent.state)
end

-- The weight of a reason kind; without one, a wait for input counts as one
-- and anything else as a finished turn.
function radar.reason_weight(kind: string?, state: string): number
	local named: string = kind or (if state == "waiting_input" then "waiting" else "finished")
	return IMPORTANCE[named] or IMPORTANCE.finished
end

-- A finished turn the agent has not been given a new prompt for: the agent is
-- idle and was working before (or Tern's own alert for it still stands). It
-- stays so while the user looks at it, and ends when the agent works again or
-- exits, or its pane closes. The idle after a restart is one only when the
-- restart came during a finished turn (`turn`).
function radar.finished(agent: Agent): boolean
	if agent.state ~= "idle" then
		return false
	end
	if agent.restarted then
		return agent.turn == true
	end
	return agent.from == "working" or agent.alert
end

-- Whether an agent needs the user: it waits for input, Tern no longer draws
-- it (`undrawn`: only a restart brings it back), or it finished a turn and was
-- not prompted again, and the user did not dismiss it. An agent that waits on
-- a partner that holds the turn (`waiting_on`, set by `radar.pairs`) does not:
-- the partner is the one in the queue. Looking at an agent does not take it
-- out of the queue, so the marker of the agent in front of the user stays on
-- the bar.
function radar.needs_you(agent: Agent): boolean
	return agent.dismissed ~= true
		and agent.waiting_on == nil
		and (agent.state == "waiting_input" or agent.undrawn == true or radar.finished(agent))
end

-- Which listed agents Tern no longer draws. `blank` holds, by pane, when each
-- was first seen bare (kept from poll to poll); `bare`, the panes bare now: an
-- omp that Tern lists with no model and whose pane has no surface (Tern lost
-- its agent block, or it draws plain rows). One that stays
-- bare for `grace` seconds is undrawn. A pane that draws again, or that left
-- the list, is forgotten. A fresh omp is bare for a second or two before its
-- first frame, which `grace` leaves out.
function radar.undrawn(blank: { [number]: number }, bare: { [number]: boolean }, now: number, grace: number): ({ [number]: number }, { [number]: boolean })
	local kept: { [number]: number } = {}
	local out: { [number]: boolean } = {}
	for pane in bare do
		local since = blank[pane] or now
		kept[pane] = since
		if now - since >= grace then
			out[pane] = true
		end
	end
	return kept, out
end

-- Whether a codepoint is a symbol or an icon glyph, not a letter: arrows,
-- technical and shape symbols, dingbats (U+2190 to U+2BFF), private use
-- (Nerd Font icons) and emoji. Letters of other scripts are not, so a title
-- that starts with "Über" has no icon.
local function is_glyph(cp: number): boolean
	return (cp >= 0x2190 and cp <= 0x2BFF)
		or (cp >= 0xE000 and cp <= 0xF8FF)
		or (cp >= 0x1F000 and cp <= 0x1FAFF)
		or cp >= 0xF0000
end

-- An omp session title in three parts: the icon glyph it starts with (one
-- symbol or private-use character, with an emoji selector if any, then a
-- space), the tag (2 to `LIMIT.tag` capitals, digits, `-` or `_`, then `: `)
-- and the rest. "<icon> RELOAD: Improve Agent Radar" gives the icon, "RELOAD"
-- and "Improve Agent Radar". The tag keeps its case; lowercase words before a
-- colon ("note: text") are no tag.
function radar.title_parts(title: string): (string?, string?, string)
	local icon: string? = nil
	local rest = title
	if #title > 0 and utf8.len(title) ~= nil then
		local first = utf8.codepoint(title, 1)
		if first >= 0x80 and is_glyph(first) then
			local stop = utf8.offset(title, 2) or (#title + 1)
			if string.sub(title, stop, stop + 2) == "\u{FE0F}" then
				stop += 3
			end
			if string.sub(title, stop, stop) == " " then
				icon = string.sub(title, 1, stop - 1)
				rest = string.match(string.sub(title, stop + 1), "^%s*(.*)$") or ""
			end
		end
	end
	local name, after = string.match(rest, "^([A-Z0-9_%-]+): (.*)$")
	if name ~= nil and #name >= 2 and #name <= Contracts.LIMIT.tag then
		return icon, name, string.match(after :: string, "^%s*(.*)$") or ""
	end
	return icon, nil, rest
end

-- A live agent: listed, and neither exited nor parked.
local function live(agent: Agent): boolean
	return agent.state ~= "exited" and agent.state ~= "parked" and agent.parked ~= true
end

local function busy(agent: Agent): boolean
	return agent.state == "working" or agent.state == "waiting_input"
end

-- Whether `agent`'s handoff still reaches the agent it was meant for. It does
-- not when the partner's pane now runs another omp: its `launch.file` or
-- `launch.pid` differs from the one `radar.bind` saw when the handoff was
-- first seen, or its current spell came from "exited" after the handoff (a
-- new omp started in the same pane). A partner whose launch is unknown, or a
-- handoff `radar.bind` has not seen yet, counts as the same agent.
local function reaches(agent: Agent, partner: Agent, since: Since?): boolean
	local handoff = agent.handoff
	if handoff == nil then
		return false
	end
	if partner.from == "exited" and partner.since >= handoff.at then
		return false
	end
	local entry = if since ~= nil then since[tostring(agent.pane)] else nil
	local bound = if entry ~= nil then entry.bound else nil
	local launch = partner.launch
	if bound == nil or bound.to ~= handoff.to or bound.at ~= handoff.at or launch == nil then
		return true
	end
	if bound.file ~= nil and launch.file ~= nil and launch.file ~= bound.file then
		return false
	end
	return bound.pid == nil or launch.pid == bound.pid
end

-- Saves, for each listed agent that has a handoff, which omp its partner pane
-- ran when the handoff was first seen (`bound` on the agent's entry), so
-- `radar.pairs` can tell a partner that was replaced. A new handoff gets a new
-- record; a record made before the partner's launch was known takes it once
-- it is; an agent with no handoff has no record. Returns the new map and
-- whether it changed.
function radar.bind(since: Since, agents: { Agent }): (Since, boolean)
	local by_pane: { [number]: Agent } = {}
	for _, agent in agents do
		by_pane[agent.pane] = agent
	end
	local out = since
	local changed = false
	for _, agent in agents do
		local key = tostring(agent.pane)
		local entry = out[key]
		if entry ~= nil then
			local handoff = agent.handoff
			local bound = entry.bound
			local next_bound: Bound? = bound
			if handoff == nil then
				next_bound = nil
			else
				local launch = if by_pane[handoff.to] ~= nil then by_pane[handoff.to].launch else nil
				if bound == nil or bound.to ~= handoff.to or bound.at ~= handoff.at then
					next_bound = {
						to = handoff.to,
						at = handoff.at,
						file = if launch ~= nil then launch.file else nil,
						pid = if launch ~= nil then launch.pid else nil,
					}
				elseif bound.file == nil and bound.pid == nil and launch ~= nil then
					next_bound = { to = bound.to, at = bound.at, file = launch.file, pid = launch.pid }
				end
			end
			if next_bound ~= bound then
				if out == since then
					out = table.clone(since)
				end
				local marked = table.clone(entry)
				marked.bound = next_bound :: Bound?
				out[key] = marked
				changed = true
			end
		end
	end
	return out, changed
end

-- Sets `waiting_on` and `loop_stopped` on every agent from what the agents
-- handed to each other, so a poll can run it each time (it clears both first).
-- Only an idle agent that is not dismissed can wait. `since` (after
-- `radar.bind`) lets it drop a handoff whose partner pane now runs another omp.
--
-- 1. X handed work to a live pane P (not X itself) that still is the agent it
--    reached: X waits on P while P works or waits for input. When P is idle
--    too and not dismissed (a dismissed P does not hold the turn): with
--    crossed handoffs (P handed work back to X) X waits on P until the newer
--    handoff is `loop_stall_s` old, then X is `loop_stopped`; when P's idle
--    spell began before the handoff (it never took the work) the same,
--    counted from X's handoff; when P finished after the handoff and handed
--    nothing back, P holds the turn and is in the queue on its own, so X
--    waits on it.
-- 2. Otherwise a driver D handed work to X: the newest agent whose handoff
--    went to X, else the one other agent whose title tag is X's `prompt_from`
--    (case ignored). X waits on D while D is live and working or waiting for
--    input.
function radar.pairs(agents: { Agent }, now: number, since: Since?)
	local by_pane: { [number]: Agent } = {}
	-- The newest handoff to each pane, and the agent that made it.
	local drivers: { [number]: { agent: Agent, at: number } } = {}
	for _, agent in agents do
		agent.waiting_on = nil
		agent.loop_stopped = nil
		by_pane[agent.pane] = agent
	end
	for _, agent in agents do
		local handoff = agent.handoff
		if handoff ~= nil and handoff.to ~= agent.pane then
			local target = by_pane[handoff.to]
			local best = drivers[handoff.to]
			if
				(target == nil or reaches(agent, target, since))
				and (best == nil or handoff.at > best.at or (handoff.at == best.at and agent.pane < best.agent.pane))
			then
				drivers[handoff.to] = { agent = agent, at = handoff.at }
			end
		end
	end

	-- The agents by lowercase title tag, built when the first agent needs it.
	local tagged: { [string]: { Agent } } = {}
	local indexed = false
	local function by_tag(name: string, except: Agent): Agent?
		if not indexed then
			indexed = true
			for _, agent in agents do
				local _, tag = radar.title_parts(agent.name)
				if tag ~= nil then
					local key = string.lower(tag)
					local group = tagged[key] or {}
					table.insert(group, agent)
					tagged[key] = group
				end
			end
		end
		local found: Agent? = nil
		for _, agent in tagged[string.lower(name)] or {} do
			if agent ~= except then
				if found ~= nil then
					return nil
				end
				found = agent
			end
		end
		return found
	end

	-- X waits on P until a handoff at `at` is `loop_stall_s` old, then X is
	-- `loop_stopped`.
	local function stall(agent: Agent, partner: Agent, at: number)
		if now - at < Contracts.TIME.loop_stall_s then
			agent.waiting_on = partner.pane
		else
			agent.loop_stopped = true
		end
	end

	for _, agent in agents do
		if agent.state == "idle" and agent.dismissed ~= true then
			local handoff = agent.handoff
			local partner = if handoff ~= nil then by_pane[handoff.to] else nil
			if
				handoff ~= nil
				and partner ~= nil
				and partner ~= agent
				and live(partner)
				and (busy(partner) or (partner.state == "idle" and partner.dismissed ~= true))
				and reaches(agent, partner, since)
			then
				if busy(partner) then
					agent.waiting_on = partner.pane
				else
					local back = partner.handoff
					if back ~= nil and back.to == agent.pane and reaches(partner, agent, since) then
						stall(agent, partner, math.max(handoff.at, back.at))
					elseif partner.since < handoff.at then
						stall(agent, partner, handoff.at)
					else
						agent.waiting_on = partner.pane
					end
				end
			else
				local driver = drivers[agent.pane]
				local named = agent.prompt_from
				local from: Agent? = nil
				if driver ~= nil then
					from = driver.agent
				elseif named ~= nil then
					from = by_tag(named, agent)
				end
				if from ~= nil and live(from) and busy(from) then
					agent.waiting_on = from.pane
				end
			end
		end
	end
end

-- The queue rank of a cache tone ("expiring", "warm", "unknown", "cold").
function radar.queue_rank(tone: string): number
	return QUEUE_RANK[tone] or 3
end

export type QueueKey = { rank: number, deadline: number, weight: number, since: number, pane: number }

-- Whether `a` comes before `b` in the queue: the rank first, the earliest
-- deadline in ranks 1 and 2, the heavier reason in ranks 3 and 4, then the
-- longest wait. A key is the same for an agent of this window and one of
-- another (`WModel.merge`).
function radar.queue_before(a: QueueKey, b: QueueKey): boolean
	if a.rank ~= b.rank then
		return a.rank < b.rank
	end
	if a.rank <= 2 and a.deadline ~= b.deadline then
		return a.deadline < b.deadline
	end
	if a.rank >= 3 and a.weight ~= b.weight then
		return a.weight < b.weight
	end
	if a.since ~= b.since then
		return a.since < b.since
	end
	return a.pane < b.pane
end

-- The agents that need the user, in queue order at `now`. The roster keeps its
-- own order (`radar.sort`); this is the order of the needs-you lane, the hotkey
-- and the bar. Where the cache does not decide (ranks 3 and 4), the most
-- important reason comes first, then the longest wait.
function radar.attention(agents: { Agent }, now: number): { Agent }
	local keyed: { Keyed } = {}
	for _, agent in agents do
		if radar.needs_you(agent) then
			local state = cache.state(agent.cache, now)
			table.insert(keyed, {
				agent = agent,
				rank = QUEUE_RANK[state.state] or 3,
				deadline = state.deadline or math.huge,
				weight = weight(agent),
			})
		end
	end
	table.sort(keyed, function(a: Keyed, b: Keyed): boolean
		return radar.queue_before(
			{ rank = a.rank, deadline = a.deadline, weight = a.weight, since = a.agent.since, pane = a.agent.pane },
			{ rank = b.rank, deadline = b.deadline, weight = b.weight, since = b.agent.since, pane = b.agent.pane }
		)
	end)
	local out: { Agent } = {}
	for _, row in keyed do
		table.insert(out, row.agent)
	end
	return out
end

-- The agent the user should go to first, or nil when nothing needs them.
function radar.head(agents: { Agent }, now: number): Agent?
	return radar.attention(agents, now)[1]
end

-- The agent that needs the user `step` places from `focused` in queue order
-- (1 is the next, -1 the previous), wrapping around, or the first (with -1,
-- the last) when `focused` is not one of them. Nil when nothing needs the
-- user. It is `focused` itself when that is the only one.
function radar.next_attention(agents: { Agent }, focused: number?, now: number, step: number?): Agent?
	local list = radar.attention(agents, now)
	local by = step or 1
	if #list == 0 then
		return nil
	end
	for i, agent in list do
		if agent.pane == focused then
			return list[(i - 1 + by) % #list + 1]
		end
	end
	return if by < 0 then list[#list] else list[1]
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

-- Tries to claim the notice of one transition: `kind` ("waiting", "finished"
-- or "failed") of `pane`, that began at `began`. Wins unless some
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

-- Refresh failures toast once for a run of failures, not once per poll.
-- `open`: a failure run is under way; `failed`: the poll that just ended
-- failed. Returns the new `open` and whether this poll starts a run (its
-- toast is due): the first failure after a success, or after the start, does;
-- failures while the run lasts do not, whatever their cause; a success ends
-- the run, so the next failure starts a new one.
function radar.episode(open: boolean, failed: boolean): (boolean, boolean)
	return failed, failed and not open
end

-- The toast for agents that changed the same way in one poll (`kind` is
-- "waiting", "finished" or "failed"): one agent is named with its project as
-- the detail; several are counted and named in the detail.
function radar.notice(kind: string, agents: { Agent }): (string, string?)
	if #agents == 1 then
		local agent = agents[1]
		local text = if kind == "waiting"
			then agent.name .. " is waiting for input"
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
	-- Show the idle count in the status line.
	show_idle: boolean,
	-- Play a system sound with each notice.
	sound: boolean,
	-- Write `attention.json` for the SketchyBar item and the hotkey.
	export: boolean,
	-- Idle above fleet in one column on a wide window (on by default, 0.38.1).
	stack: boolean,
	-- List the agents of the other Tern windows in each roster.
	all_windows: boolean,
	-- While a card is open, the other lanes show their cards' headers alone
	-- (the quiet carousel, 0.52.0); off by default.
	quiet: boolean,
	return_key: string?,
}

-- Settings from what `tern.kv` holds: known keys of the right type, else the
-- defaults.
function radar.settings(raw: any): Settings
	local out: Settings = { toast_waiting = true, toast_finished = true, show_idle = true, sound = false, export = false, stack = true, all_windows = false, quiet = false, return_key = "auto" }
	if type(raw) ~= "table" then
		return out
	end
	out.return_key = require("./lib/return_key").read(raw.return_key)
	if type(raw.toast_waiting) == "boolean" then
		out.toast_waiting = raw.toast_waiting
	end
	if type(raw.toast_finished) == "boolean" then
		out.toast_finished = raw.toast_finished
	end
	if type(raw.show_idle) == "boolean" then
		out.show_idle = raw.show_idle
	end
	if type(raw.sound) == "boolean" then
		out.sound = raw.sound
	end
	if type(raw.export) == "boolean" then
		out.export = raw.export
	end
	if type(raw.stack) == "boolean" then
		out.stack = raw.stack
	end
	if type(raw.all_windows) == "boolean" then
		out.all_windows = raw.all_windows
	end
	if type(raw.quiet) == "boolean" then
		out.quiet = raw.quiet
	end
	return out
end

-- `settings` with `name` flipped. Unknown names change nothing.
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
	elseif name == "export" then
		out.export = not settings.export
	elseif name == "stack" then
		out.stack = not settings.stack
	elseif name == "all_windows" then
		out.all_windows = not settings.all_windows
	elseif name == "quiet" then
		out.quiet = not settings.quiet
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
	elseif state == "parked" then
		return "Parked"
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
-- unknown directory. A linked worktree is its main repository's project:
-- `git_file(dir)` gives the text of `dir/.git` when it is a file (a linked
-- worktree's `gitdir: <repo>/.git/worktrees/<name>`), so an agent omp started
-- in `~/.omp/wt/wt-<stamp>` (`worktree.onStart: create`) stays on its repo's
-- card. The second result is then `cwd`'s place in the main checkout (the
-- same folder under the repo's own root): the project card's directory, so
-- its plus and its past sessions stay in the main checkout (0.64.0).
function radar.repo(cwd: string, has_git: ((dir: string) -> boolean)?, git_file: ((dir: string) -> string?)?): (string, string?)
	if cwd == "" then
		return "", nil
	end
	local dir: string? = if has_git then cwd else nil
	while dir ~= nil do
		if (has_git :: (string) -> boolean)(dir) then
			local text = if git_file ~= nil then git_file(dir) else nil
			local main = if text ~= nil then string.match(text, "^gitdir:%s*(.-)/%.git/worktrees/[^/\r\n]+%s*$") else nil
			if main ~= nil and main ~= "" then
				return basename(main), main .. string.sub(cwd, #(dir :: string) + 1)
			end
			return basename(dir), nil
		end
		dir = parent(dir)
	end
	return basename(cwd), nil
end

function radar.project(cwd: string, has_git: ((dir: string) -> boolean)?, git_file: ((dir: string) -> string?)?): string
	return (radar.repo(cwd, has_git, git_file))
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

-- `text` without the markdown marks that read as noise on one line: headings,
-- quote and list markers, bold, inline code, and links (their text stays).
-- Single `*` and `_` stay: they also appear in plain text and identifiers.
function radar.plain(text: string): string
	local lines: { string } = {}
	for _, line in string.split(text, "\n") do
		line = string.gsub(line, "^%s*#+%s+", "")
		line = string.gsub(line, "^%s*>%s?", "")
		line = string.gsub(line, "^%s*[%-%*+]%s+", "")
		table.insert(lines, line)
	end
	local out = table.concat(lines, "\n")
	out = string.gsub(out, "%*%*", "")
	out = string.gsub(out, "__([^_\n]+)__", "%1")
	out = string.gsub(out, "`+", "")
	out = string.gsub(out, "%[([^%]\n]+)%]%([^%)\n]*%)", "%1")
	return out
end

-- When an agent's state began, for the roster's time and the queue's order.
-- `since` is when the windows first listed it in that state; with no `from`
-- that is only when Agent Radar first saw it (after a Tern or plugin start),
-- not when the state began. For an idle, waiting or parked agent the
-- transcript knows better: `written` is when its newest turn was written, the
-- moment it stopped. A later `written` is a turn after `since` and changes
-- nothing.
function radar.state_began(since: number, from: string?, state: string, written: number?): number
	if from == nil and written ~= nil and written < since and (state == "idle" or state == "waiting_input" or state == "parked") then
		return written
	end
	return since
end

-- The omp panes in no tab, from a decoded `tern inspect --json`, by pane id: a
-- pane none of the sessions' tabs holds is parked (in a deck,
-- or left when its tab or session closed) and still runs. Only panes with an
-- omp session file count, so a parked shell or plugin block is left out.
export type Parked = { title: string, cwd: string, file: string }
function radar.parked_panes(info: any): { [number]: Parked }
	local out: { [number]: Parked } = {}
	if type(info) ~= "table" or type(info.panes) ~= "table" or type(info.sessions) ~= "table" then
		return out
	end
	local in_tab: { [number]: boolean } = {}
	for _, session in info.sessions do
		if type(session) == "table" and type(session.tabs) == "table" then
			for _, tab in session.tabs do
				if type(tab) == "table" and type(tab.blocks) == "table" then
					for _, block in tab.blocks do
						if type(block) == "table" and type(block.id) == "number" then
							in_tab[block.id] = true
						end
					end
				end
			end
		end
	end
	for _, pane in info.panes do
		if
			type(pane) == "table"
			and type(pane.pane) == "number"
			and not in_tab[pane.pane]
			and type(pane.omp_session_file) == "string"
			and pane.omp_session_file ~= ""
		then
			out[pane.pane] = {
				title = if type(pane.title) == "string" then pane.title else "",
				cwd = if type(pane.cwd) == "string" then pane.cwd else "",
				file = pane.omp_session_file,
			}
		end
	end
	return out
end

-- The omp agents of a closed window, from its decoded `tern inspect --window
-- <key> --json`: every pane Tern links to an omp session file whose program
-- has not exited (`exited` holds its status then; a JSON null decodes to nil,
-- proven in a 0.9.10 window half), in a tab or parked there. `quiet_ms` is
-- how long its pane has been quiet (0 while it works).
export type BackgroundPane = { pane: number, title: string, cwd: string, file: string, working: boolean, quiet_ms: number }
function radar.background_panes(info: any): { BackgroundPane }
	local out: { BackgroundPane } = {}
	if type(info) ~= "table" or type(info.panes) ~= "table" then
		return out
	end
	for _, pane in info.panes do
		local status = if type(pane) == "table" then pane.exited else nil
		if
			type(pane) == "table"
			and type(pane.pane) == "number"
			and type(pane.omp_session_file) == "string"
			and pane.omp_session_file ~= ""
			and type(status) ~= "number"
			and type(status) ~= "table"
			and status ~= true
		then
			local working = pane.working == true
			local quiet = if type(pane.quiet_ms) == "number" and pane.quiet_ms > 0 then pane.quiet_ms else 0
			table.insert(out, {
				pane = pane.pane,
				title = if type(pane.title) == "string" then pane.title else "",
				cwd = if type(pane.cwd) == "string" then pane.cwd else "",
				file = pane.omp_session_file,
				working = working,
				quiet_ms = if working then 0 else quiet,
			})
		end
	end
	return out
end

-- The keys of the open windows, from a decoded `tern inspect --json` (its
-- `clients`), as a set; nil when the answer lists no clients.
function radar.open_windows(info: any): { [string]: boolean }?
	if type(info) ~= "table" or type(info.clients) ~= "table" then
		return nil
	end
	local out: { [string]: boolean } = {}
	for _, client in info.clients do
		if type(client) == "table" and client.kind == "window" and type(client.window) == "string" then
			out[client.window] = true
		end
	end
	return out
end

-- The window keys to look for a closed window's sessions under: the first
-- window's "" and the numbers from 2 to `high`, less the open ones. Tern
-- names a closed window's key nowhere (`tern ls --window K` lists the open
-- ones), so they are probed.
function radar.background_keys(open: { [string]: boolean }, high: number): { string }
	local out: { string } = {}
	if not open[""] then
		table.insert(out, "")
	end
	for key = 2, high do
		local name = tostring(key)
		if not open[name] then
			table.insert(out, name)
		end
	end
	return out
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
					total = if type(props.total) == "string" and props.total ~= "" then props.total else nil,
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

-- omp's composer field in a pane's surface tree: the `editor` node of the row
-- with the role `omp.composer.line` (omp 18.16, Tern 0.9.10: id
-- `j.line/input`, under `omp.editor`; the field itself has no role). `text` is
-- what is typed there; `ghost` omp's inline guess after the caret: with
-- `composer.predictions` and an empty field, the whole predicted next message
-- (with typed text, only the rest of it). Nil when the tree holds none.
export type Composer = { id: string, text: string, ghost: string? }

function radar.composer(tree: any): Composer?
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
		if type(props) == "table" and props.role == "omp.composer.line" and type(node.c) == "table" then
			for _, child in node.c do
				local p = if type(child) == "table" then child.p else nil
				if child.k == "editor" and type(child.id) == "string" and type(p) == "table" then
					return {
						id = child.id,
						text = if type(p.text) == "string" then p.text else "",
						ghost = if type(p.ghost) == "string" and p.ghost ~= "" then p.ghost else nil,
					}
				end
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

-- omp's queue in a pane's surface tree (omp 18.16 `queued-messages.ts`): the
-- rows with the role `omp.queue.item`, oldest first, each with its text as
-- omp shows it (line breaks as " ↵ ") and the id of its Edit (`omp.queue.edit`,
-- action `queue.edit`, which gives back the newest message whichever row it
-- is on), and whether it is a steer. Empty when the tree holds no queue.
export type Queued = { text: string, edit: string?, steer: boolean }

function radar.queue(tree: any): { Queued }
	local out: { Queued } = {}
	if type(tree) ~= "table" then
		return out
	end
	local stack: { any } = {}
	for _, region in { tree.layer, tree.dock, tree.main } do
		if type(region) == "table" then
			table.insert(stack, region)
		end
	end
	local visited = 0
	while #stack > 0 and visited < 800 do
		local node = table.remove(stack) :: any
		visited += 1
		local props = node.p
		if type(props) == "table" and props.role == "omp.queue.item" and type(node.c) == "table" then
			-- The row's title is its group: "Steering" or "After yield".
			local item: Queued = { text = "", steer = props.title == "Steering" }
			for _, child in node.c do
				local p = if type(child) == "table" then child.p else nil
				if type(p) == "table" then
					if child.k == "text" and type(p.text) == "string" then
						item.text = p.text
					elseif p.role == "omp.queue.edit" and type(child.id) == "string" then
						item.edit = child.id
					end
				end
			end
			table.insert(out, item)
		elseif type(node.c) == "table" then
			for i = #node.c, 1, -1 do
				table.insert(stack, node.c[i])
			end
		end
	end
	return out
end

-- The row omp's Edit gives back: its last steer, else its last follow-up
-- (omp 18.16 `popLastQueuedMessage`). Nil for an empty queue.
function radar.queue_next(queue: { Queued }): Queued?
	local steer: Queued? = nil
	for _, item in queue do
		if item.steer then
			steer = item
		end
	end
	return steer or queue[#queue]
end

-- A message as omp's queue shows it: line breaks (and the space around them)
-- as " ↵ ", trimmed.
function radar.queue_text(text: string): string
	local shown = string.gsub(text, "%s*\r?\n%s*", " ↵ ")
	return (string.match(shown, "^%s*(.-)%s*$") :: string)
end

-- omp's guess at the user's next message: the composer's ghost while its field
-- is empty and the agent is idle. omp keeps the old ghost for a moment after a
-- send, while the agent already works, so a working agent has none.
function radar.prediction(composer: Composer?, state: string): string?
	if composer == nil or state ~= "idle" or composer.text ~= "" then
		return nil
	end
	return composer.ghost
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

-- The export: `attention.json`, which the SketchyBar item and the Hammerspoon
-- hotkey read. Schema 2: `{ schema, live, at, queue, active }`; `queue` is every
-- agent that needs the user, in the order of `radar.attention` (its first entry
-- is the head the hotkey jumps to), and empty when none does; each entry says
-- whether the user has seen it (`seen`, which an older file lacks: unseen);
-- `active` is the pane of the queued agent in front of the user, nil when the
-- focused pane is not in the queue; `live` is false, with neither, once no Tern
-- window exports any more.
radar.EXPORT_SCHEMA = 2

export type Entry = {
	pane: number,
	project: string,
	-- The session title (the pane title), when the agent has one of its own:
	-- nil when its name only repeats the project or the program. The bar shows
	-- it instead of the project when two agents of one project need the user.
	title: string?,
	-- The cache state when written: "warm", "expiring", "cold" or "unknown".
	state: string,
	-- Epoch seconds when the cache dies, and its lifetime; nil when unknown.
	deadline: number?,
	ttl: number?,
	-- Epoch seconds when the agent began to wait (or finished its turn).
	since: number,
	-- The user has seen it since it began to wait or finished its turn
	-- (`radar.seen`): the bar dims its marker.
	seen: boolean,
}

export type Attention = { schema: number, live: boolean, at: number, queue: { Entry }?, active: number? }

-- The pane of `focused` when it is in `queue`, else nil: the agent the bar
-- outlines.
function radar.active(queue: { Entry }, focused: number?): number?
	for _, entry in queue do
		if entry.pane == focused then
			return focused
		end
	end
	return nil
end

-- The queue at `now` as the file carries it. The project falls back to the
-- agent's name when its directory is unknown.
function radar.queue_entries(agents: { Agent }, now: number): { Entry }
	local out: { Entry } = {}
	for _, agent in radar.attention(agents, now) do
		local state = cache.state(agent.cache, now)
		local project = if agent.project ~= "" then agent.project else agent.name
		table.insert(out, {
			pane = agent.pane,
			project = project,
			title = if agent.name ~= project and agent.name ~= agent.program then agent.name else nil,
			state = state.state,
			deadline = if state.deadline ~= nil then math.floor(state.deadline + 0.5) else nil,
			ttl = if state.ttl ~= nil then math.floor(state.ttl + 0.5) else nil,
			since = agent.since,
			seen = radar.seen(agent),
		})
	end
	return out
end

local function entry_key(entry: Entry): string
	return string.format(
		"%d|%s|%s|%s|%s|%s|%d|%s",
		entry.pane,
		entry.project,
		entry.title or "",
		entry.state,
		if entry.deadline ~= nil then string.format("%d", entry.deadline) else "",
		if entry.ttl ~= nil then string.format("%d", entry.ttl) else "",
		entry.since,
		if entry.seen then "seen" else ""
	)
end

-- What identifies an export for the bar: the file is written again only when
-- this changes, never as time passes (the bar computes colors from the
-- deadlines).
function radar.queue_key(queue: { Entry }, active: number?): string
	local parts = table.create(#queue)
	for i, entry in queue do
		parts[i] = entry_key(entry)
	end
	local text = if #queue == 0 then "-" else table.concat(parts, ";")
	return if active ~= nil then string.format("%s@%d", text, active) else text
end

-- What a decoded `attention.json` says about the queue and the active agent,
-- as `radar.queue_key` spells it, or nil when the file is stale, of another
-- schema or not a file at all. A window compares it with what it meant to write.
function radar.file_key(raw: any): string?
	if type(raw) ~= "table" or raw.schema ~= radar.EXPORT_SCHEMA or raw.live ~= true then
		return nil
	end
	local active = if type(raw.active) == "number" then raw.active else nil
	local queue = raw.queue
	if type(queue) ~= "table" then
		return radar.queue_key({}, active)
	end
	local out: { Entry } = {}
	for _, entry in queue do
		if type(entry) ~= "table" or type(entry.pane) ~= "number" or type(entry.project) ~= "string" or type(entry.state) ~= "string" or type(entry.since) ~= "number" then
			return nil
		end
		table.insert(out, {
			pane = entry.pane,
			project = entry.project,
			title = if type(entry.title) == "string" then entry.title else nil,
			state = entry.state,
			deadline = if type(entry.deadline) == "number" then entry.deadline else nil,
			ttl = if type(entry.ttl) == "number" then entry.ttl else nil,
			since = entry.since,
			seen = entry.seen == true,
		})
	end
	return radar.queue_key(out, active)
end

-- The file's content: stale (`live` false, no queue, no active agent) when
-- `live` is false.
function radar.attention_file(queue: { Entry }, live: boolean, now: number, active: number?): Attention
	return {
		schema = radar.EXPORT_SCHEMA,
		live = live,
		at = now,
		queue = if live then queue else nil,
		active = if live then active else nil,
	}
end

-- The export lease: only the window that holds it writes `attention.json`, and
-- it renews the lease while it lives. A window that stops (closed, or hung) lets
-- the lease go stale, so another window takes over, and the host half marks the
-- file stale when none does. `dir` is where the holder writes, so the host
-- marks the same file. `n` is how many agents need the user in the holder's
-- own view (`radar.lease_step`).
export type Lease = { owner: string, at: number, dir: string, n: number?, rev: number?, merged_at: number?, merged_until: number? }

-- A lease renews this often, and is stale this long after its last renewal,
-- in seconds. Each renewal rewrites the plugin's whole kv.json, and a window
-- whose timer hook pauses (5 s, then 10 s, ...) must not lose the lease to a
-- window with fewer agents (the bar then shows the wrong queue): 3 s and 9 s
-- made 20 rewrites a minute and lost it on a 10 s pause.
radar.LEASE_RENEW = 10
radar.LEASE_STALE = 30

-- The lease from what `tern.kv` holds: a complete entry, else nothing.
function radar.lease(raw: any): Lease?
	if type(raw) == "table" and type(raw.owner) == "string" and type(raw.at) == "number" and type(raw.dir) == "string" then
		return {
			owner = raw.owner, at = raw.at, dir = raw.dir,
			n = if type(raw.n) == "number" then raw.n else nil,
			rev = if type(raw.rev) == "number" then raw.rev else nil,
			merged_at = if type(raw.merged_at) == "number" then raw.merged_at else nil,
			merged_until = if type(raw.merged_until) == "number" then raw.merged_until else nil,
		}
	end
	return nil
end

-- Whether nobody holds the lease any more at `now`.
function radar.lease_stale(lease: Lease?, now: number): boolean
	return lease == nil or now - lease.at > radar.LEASE_STALE
end

-- A merged view needs its own successful-publish beat: export renewal alone
-- must not make an old merged file look fresh. The export keeps its longer
-- takeover grace, while readers fall back after two holder heartbeats.
-- `merged_until` is the earliest source-window expiry, so sharing cannot
-- extend an already old source's normal list-staleness limit.
function radar.lease_merged_fresh(lease: Lease?, now: number): boolean
	return lease ~= nil and lease.rev ~= nil and lease.merged_at ~= nil
		and now >= lease.at and now - lease.at <= 2 * radar.LEASE_RENEW
		and now >= lease.merged_at and now - lease.merged_at <= 2 * radar.LEASE_RENEW
		and lease.merged_until ~= nil and now < lease.merged_until
end

-- What `owner` does with the lease at `now`, with `queued` agents that need the
-- user in its own view and `listed` agents in its own sessions: "keep" (it
-- holds it and it is fresh), "renew" (it holds it and it is due, or its count
-- changed), "take" (nobody holds it, or another window holds it with fewer
-- agents in its queue) or "yield" (another window holds it with as many or
-- more). A window lists only the agents of its own sessions: an empty second
-- window that held the lease wrote an empty queue, and the bar stayed blank
-- while agents needed the user. So a window that lists no agents never takes
-- the lease, not even a stale one: the window with the agents takes it back
-- when it polls again. A holder that loses its agents keeps the lease and
-- writes the empty queue. A lease without a count, written by an older
-- version, counts as empty.
function radar.lease_step(held: Lease?, owner: string, now: number, queued: number, listed: number): string
	if radar.lease_stale(held, now) then
		return if listed > 0 then "take" else "yield"
	end
	local lease = held :: Lease
	local count = lease.n or 0
	if lease.owner ~= owner then
		return if queued > count then "take" else "yield"
	end
	return if count ~= queued or now - lease.at >= radar.LEASE_RENEW then "renew" else "keep"
end

-- Poll drivers

-- A window polls from several drivers of different hook kinds, because Tern
-- turns off a hook kind for the VM's life after one call runs over 50 ms, and a
-- stall of the whole app is enough. A stall can only turn off a hook that runs
-- while it lasts, and a poll runs for milliseconds where a beat runs for
-- microseconds. So the drivers relay: only one polls, and the others beat. The
-- first driver always polls. A later one takes over only once every driver
-- before it has been silent for `takeover` ms, while it beat with no gap all
-- that time. The wait outlasts the stall that stopped the driver before it,
-- and a window that sleeps (all its drivers silent together) breaks the
-- streak, so a driver that only paused keeps its turn. A driver that comes
-- back takes its turn again.

-- A driver's run of beats: when it began and the last one, in ms.
export type Beat = { first: number, last: number }

radar.TAKEOVER_MS = 120000

-- The beat at `now` after `beat`: a gap of more than `gap` ms starts a new run.
function radar.beat(beat: Beat?, now: number, gap: number): Beat
	if beat == nil or now - beat.last > gap then
		return { first = now, last = now }
	end
	return { first = beat.first, last = now }
end

-- Whether driver `rank` (1 is the first) may poll at `now`, from each driver's
-- last run of beats.
function radar.may_poll(beats: { [number]: Beat }, rank: number, now: number, takeover: number): boolean
	if rank == 1 then
		return true
	end
	local own = beats[rank]
	if own == nil or now - own.first < takeover then
		return false
	end
	for i = 1, rank - 1 do
		local before = beats[i]
		if before ~= nil and now - before.last < takeover then
			return false
		end
	end
	return true
end

-- omp versions and restarts

-- The version in an executable's name, when the whole name is one: Tern's
-- managed omp keeps each build as `omp/versions/18.12.6`, so its processes are
-- named `18.12.6`. Nil for any other name (`omp`, `bun`, `python3.12`).
function radar.build_name(name: any): string?
	if type(name) ~= "string" then
		return nil
	end
	return string.match(name, "^v?(%d+%.%d+%.%d+[%w%.%-]*)$")
end

-- The version `omp --version` prints (`omp/18.12.6`), else nil.
function radar.version_line(text: any): string?
	if type(text) ~= "string" then
		return nil
	end
	return string.match(text, "omp/(%d+%.%d+%.%d+[%w%.%-]*)")
end

-- -1, 0 or 1 as version `a` is older than, the same as or newer than `b`. The
-- three numbers decide; with the same numbers a pre-release (`18.13.0-rc.1`)
-- is older than the release.
function radar.version_compare(a: string, b: string): number
	local a1, a2, a3, arest = string.match(a, "^(%d+)%.(%d+)%.(%d+)(.*)$")
	local b1, b2, b3, brest = string.match(b, "^(%d+)%.(%d+)%.(%d+)(.*)$")
	if a1 == nil or b1 == nil then
		return if a == b then 0 elseif a < b then -1 else 1
	end
	local na = { tonumber(a1) :: number, tonumber(a2) :: number, tonumber(a3) :: number }
	local nb = { tonumber(b1) :: number, tonumber(b2) :: number, tonumber(b3) :: number }
	for i = 1, 3 do
		if na[i] ~= nb[i] then
			return if na[i] < nb[i] then -1 else 1
		end
	end
	if arest == brest then
		return 0
	elseif arest == "" then
		return 1
	elseif brest == "" then
		return -1
	end
	return if (arest :: string) < (brest :: string) then -1 else 1
end

-- The launch of the omp in a pane, from a decoded `tern process --json`
-- (`foreground` and `child` hold `pid`, `name`, `argv` and `cwd`), the session
-- file Tern links to the pane and the newest build stamp in that file. Nil
-- when the pane's foreground process is not omp (omp exited, or the shell runs
-- something else).
function radar.launch(info: any, file: string?, stamped: string?): Launch?
	if type(info) ~= "table" or type(info.foreground) ~= "table" then
		return nil
	end
	local fg = info.foreground
	if type(fg.pid) ~= "number" or type(fg.argv) ~= "table" or type(fg.argv[1]) ~= "string" then
		return nil
	end
	local argv: { string } = {}
	for _, arg in fg.argv do
		if type(arg) ~= "string" then
			return nil
		end
		table.insert(argv, arg)
	end
	local from_name = radar.build_name(fg.name)
	local command = basename(argv[1])
	if from_name == nil and command ~= "omp" and radar.build_name(command) == nil then
		return nil
	end
	local version, via = from_name, if from_name ~= nil then "process" else nil
	if version == nil and stamped ~= nil then
		version, via = stamped, "transcript"
	end
	local child = info.child
	local shell: number? = nil
	local shell_cwd: string? = nil
	if type(child) == "table" and type(child.pid) == "number" and child.pid ~= fg.pid then
		shell = child.pid
		shell_cwd = if type(child.cwd) == "string" then child.cwd else nil
	end
	return {
		pid = fg.pid,
		version = version,
		via = via,
		argv = argv,
		cwd = if type(fg.cwd) == "string" then fg.cwd else "",
		shell = shell,
		shell_cwd = shell_cwd,
		file = if file ~= nil and file ~= "" then file else nil,
	}
end

-- `versions` as `tern.kv` holds it: the complete entries only, keyed by pane.
function radar.versions(raw: any): Versions
	local out: Versions = { panes = {} }
	if type(raw) ~= "table" then
		return out
	end
	out.latest = if type(raw.latest) == "string" then raw.latest else nil
	out.bin = if type(raw.bin) == "string" then raw.bin else nil
	if type(raw.panes) == "table" then
		for key, entry in raw.panes do
			local pane = tonumber(key)
			if pane ~= nil and type(entry) == "table" and type(entry.pid) == "number" and type(entry.argv) == "table" then
				local argv: { string } = {}
				local whole = true
				for _, arg in entry.argv do
					if type(arg) ~= "string" then
						whole = false
						break
					end
					table.insert(argv, arg)
				end
				if whole and #argv > 0 then
					out.panes[pane] = {
						pid = entry.pid,
						version = if type(entry.version) == "string" then entry.version else nil,
						via = if type(entry.via) == "string" then entry.via else nil,
						argv = argv,
						cwd = if type(entry.cwd) == "string" then entry.cwd else "",
						shell = if type(entry.shell) == "number" then entry.shell else nil,
						shell_cwd = if type(entry.shell_cwd) == "string" then entry.shell_cwd else nil,
						file = if type(entry.file) == "string" and entry.file ~= "" then entry.file else nil,
					}
				end
			end
		end
	end
	return out
end

-- omp's launch flags, from `packages/coding-agent/src/cli/flag-tables.ts`
-- (omp 18.12.6): the flags that take a value whatever follows, the optional-
-- value ones, the one that yields to a flag-looking successor, and the ones
-- that never take a value. A long flag in none of them may be an extension's,
-- which takes a successor that does not start with "-".
local STRING_VALUE_FLAGS: { [string]: boolean } = {}
for _, flag in {
	"--cwd", "--config", "--add-dir", "--mode", "--fork", "--provider", "--model", "--smol", "--slow",
	"--goal", "--plan", "--prewalk-into", "--plan-yolo-into", "--max-time", "--service-tier", "--api-key",
	"--system-prompt", "--system-prompt-template", "--append-system-prompt", "--provider-session-id",
	"--prompt-cache-key", "--session-dir", "--models", "--tools", "--thinking", "--export", "--hook",
	"--extension", "-e", "--trusted-extension", "--plugin-dir", "--skills", "--approval-mode",
} do
	STRING_VALUE_FLAGS[flag] = true
end
local OPTIONAL_VALUE_FLAGS: { [string]: boolean } = { ["--resume"] = true, ["-r"] = true, ["--restore"] = true, ["--session"] = true }
local SHADOWABLE_FLAGS: { [string]: boolean } = { ["--plan"] = true }
local VALUELESS_FLAGS: { [string]: boolean } = {}
for _, flag in {
	"--help", "--version", "--allow-home", "--continue", "--from-claude", "--from-codex", "--no-session",
	"--no-tools", "--no-lsp", "--no-pty", "--hide-thinking", "--advisor", "--external-thinking", "--prewalk",
	"--no-prewalk", "--plan-yolo", "--print", "--print-thoughts", "--no-extensions", "--no-skills",
	"--no-rules", "--no-title", "--no-ui", "--auto-approve", "--yolo",
} do
	VALUELESS_FLAGS[flag] = true
end
-- The selectors a relaunch drops: it resumes its own session instead.
local ONE_SHOT_FLAGS: { [string]: boolean } = {}
for _, flag in { "--resume", "-r", "--restore", "--session", "--continue", "-c", "--fork", "--from-claude", "--from-codex", "--goal" } do
	ONE_SHOT_FLAGS[flag] = true
end

-- Whether launch flag `flag` takes the next argument `next` as its value
-- (omp's `flagConsumesValue`).
local function consumes_value(flag: string, next: string?): boolean
	if string.sub(flag, 1, 2) == "--" and string.find(flag, "=", 1, true) then
		return false
	end
	if next == nil then
		return false
	end
	if STRING_VALUE_FLAGS[flag] then
		return true
	end
	local value_like = string.sub(next, 1, 1) ~= "-"
	if SHADOWABLE_FLAGS[flag] then
		return value_like
	end
	if OPTIONAL_VALUE_FLAGS[flag] then
		return value_like and next ~= ""
	end
	if string.sub(flag, 1, 2) == "--" and not VALUELESS_FLAGS[flag] then
		return value_like
	end
	return false
end

-- omp's launch arguments (after the program) as a relaunch of the same session
-- keeps them, like omp's own `/restart` (`restartArgv`): every flag stays with
-- its value; the session selectors go, and so do positionals (the first
-- prompt, `@file` arguments), which are already in the transcript. Everything
-- after `--` is prompt text.
function radar.restart_argv(args: { string }): { string }
	local kept: { string } = {}
	local i = 1
	while i <= #args do
		local arg = args[i]
		if arg == "--" then
			break
		end
		if string.sub(arg, 1, 1) == "-" then
			local takes = consumes_value(arg, args[i + 1])
			local flag = if string.sub(arg, 1, 2) == "--" then (string.match(arg, "^([^=]*)") :: string) else arg
			if ONE_SHOT_FLAGS[flag] then
				if takes then
					i += 1
				end
			else
				table.insert(kept, arg)
				if takes then
					i += 1
					table.insert(kept, args[i])
				end
			end
		end
		i += 1
	end
	return kept
end

-- `word` as one shell word: as it is when it holds only safe characters, else
-- in single quotes. Both POSIX shells and fish read the result the same way.
function radar.shell_quote(word: string): string
	if word ~= "" and string.match(word, "^[%w%-%._/=:@,+%%]+$") then
		return word
	end
	return "'" .. string.gsub(word, "'", "'\\''") .. "'"
end

-- The command line that starts `launch` again on the newest omp and resumes
-- its session, typed at the prompt of the shell it ran in. A bare program name
-- (`omp`) is typed as it was, so the shell finds omp the way it did at launch;
-- a path (an old build started by its path) is replaced by `bin`, the newest
-- omp. When omp moved to another directory than its shell's (`/move`), the
-- line changes to it first. Nil without a shell or a session file.
function radar.restart_line(launch: Launch, bin: string?): string?
	if launch.shell == nil or launch.file == nil then
		return nil
	end
	local program = launch.argv[1]
	if string.find(program, "/", 1, true) or string.find(program, "\\", 1, true) then
		program = bin or "omp"
	end
	local args = table.move(launch.argv, 2, #launch.argv, 1, {})
	local words: { string } = { radar.shell_quote(program) }
	for _, arg in radar.restart_argv(args) do
		table.insert(words, radar.shell_quote(arg))
	end
	table.insert(words, "--resume")
	table.insert(words, radar.shell_quote(launch.file :: string))
	local line = table.concat(words, " ")
	if launch.cwd ~= "" and launch.shell_cwd ~= nil and launch.cwd ~= launch.shell_cwd then
		line = "cd -- " .. radar.shell_quote(launch.cwd) .. " && " .. line
	end
	return line
end

-- The command that starts `launch` again on the newest omp and resumes its
-- session in a new pane, for an omp that is its pane's own program (no shell
-- to type into). Tern starts it without the user's shell setup, so the program
-- is `bin`, the newest omp, by its path; a bare name stays only when `bin` is
-- unknown. Nil without a session file.
function radar.restart_command(launch: Launch, bin: string?): { string }?
	if launch.file == nil then
		return nil
	end
	local args = table.move(launch.argv, 2, #launch.argv, 1, {})
	local out: { string } = { bin or launch.argv[1] }
	for _, arg in radar.restart_argv(args) do
		table.insert(out, arg)
	end
	table.insert(out, "--resume")
	table.insert(out, launch.file :: string)
	return out
end

-- Whether an agent runs an older omp than the newest installed.
function radar.outdated(agent: Agent): boolean
	local launch = agent.launch
	return launch ~= nil and launch.version ~= nil and agent.latest ~= nil
		and radar.version_compare(launch.version :: string, agent.latest :: string) < 0
end

-- Why an agent cannot be restarted now, or nil when it can: only an idle omp
-- with a session file to resume is restarted, in its shell or, when omp is the
-- pane's own program, in a new pane in its place. A working agent would lose
-- its turn, and a waiting one its question. An agent Tern no longer draws
-- (`undrawn`) restarts working or waiting too: nothing else brings it back, and
-- the restart sheet says what stops with it.
function radar.restart_blocker(agent: Agent): string?
	local launch = agent.launch
	local undrawn = agent.undrawn == true
	if launch == nil then
		return "not a local omp"
	elseif agent.state == "working" and not undrawn then
		return "working"
	elseif agent.state == "waiting_input" and not undrawn then
		return "waiting for input"
	elseif agent.state == "parked" then
		return "it is parked: bring it back to a tab first"
	elseif agent.state ~= "idle" and agent.state ~= "working" and agent.state ~= "waiting_input" then
		return agent.state
	elseif launch.file == nil then
		return "Tern names no session file for it"
	end
	return nil
end

-- The agents that run an older omp (`outdated`), and those of them that can be
-- restarted now, in roster order: idle ones only, also when Tern no longer
-- draws one (a working or waiting one restarts from its own card).
function radar.restart_plan(agents: { Agent }): ({ Agent }, { Agent })
	local outdated: { Agent } = {}
	local ready: { Agent } = {}
	for _, agent in agents do
		if radar.outdated(agent) then
			table.insert(outdated, agent)
			if agent.state == "idle" and radar.restart_blocker(agent) == nil then
				table.insert(ready, agent)
			end
		end
	end
	return outdated, ready
end

-- The restart row's hint when none of the `outdated` agents can restart now:
-- the reason, when it is not only that they work or wait for input.
function radar.restart_wait_hint(outdated: { Agent }): string
	local other: string? = nil
	for _, agent in outdated do
		local blocker = radar.restart_blocker(agent)
		if blocker ~= nil and blocker ~= "working" and blocker ~= "waiting for input" then
			other = blocker
			break
		end
	end
	if other == nil then
		return "None is idle. Agents that work or wait for input are not restarted."
	elseif #outdated == 1 then
		return "It cannot restart now: " .. other .. "."
	end
	return "None can restart now. Hover an amber version badge to see why."
end

-- The toast after a restart: how many agents run the newest omp again, and
-- what failed (the agent's name and the reason), or nil when nothing did.
function radar.restart_notice(done: { string }, failed: { { name: string, reason: string } }, latest: string?): (string, string?)
	local target = if latest ~= nil then "omp " .. latest else "the newest omp"
	local text: string
	if #failed == 0 then
		text = if #done == 1
			then string.format("%s restarted on %s", done[1], target)
			else string.format("%d agents restarted on %s", #done, target)
	elseif #done == 0 then
		text = if #failed == 1 then string.format("Could not restart %s", failed[1].name) else string.format("Could not restart %d agents", #failed)
	else
		text = string.format("%d of %d agents restarted on %s", #done, #done + #failed, target)
	end
	if #failed == 0 then
		return text, nil
	end
	local parts: { string } = {}
	for _, item in failed do
		table.insert(parts, item.name .. ": " .. item.reason)
	end
	return text, table.concat(parts, "; ")
end

return radar
