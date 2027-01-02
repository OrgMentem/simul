--!strict
-- A role switch from an agent's menu (user, 2026-11-17: "make the menu
-- switch use ctrl+p so omp records the role"). omp's /switch records role
-- "temporary"; only its Ctrl+P cycle (or a start on a role) records the role
-- itself. So the switch types omp's own model-cycle chord into the pane, one
-- press at a time: two presses typed at once moved omp one role only (a
-- sandbox, omp 18.22.0). After each press it waits until the agent's feed
-- shows another role or model, then plans again from there, until the
-- session is on the role. The shorter way round wins: omp's backward chord
-- (the user's `alt+p`) when it is fewer presses and a terminal can type it.
-- The plan reads the agent's own roles (ModelRole.session_roles): an omp
-- started with `--model` cycles its own `default`. A press that brings the
-- session back to a state it had in this switch ends it: Simul's roles do
-- not match omp's cycle (2026-11-27, IDEAS on an older feed writer: slow,
-- fable, slow, … until six presses).
-- The presses take seconds, so a pick shows at once: the card's context line
-- says where the session goes (RoleSwitch.shown) until the list says it too, a
-- later pick takes the place of an earlier one, and a message you send
-- meanwhile waits for the new model (roster.luau `do_send`).
--
-- All that is for an omp without Simul's current extension. One that has it
-- takes the pick itself, in one step and with no key (`Deps.pick`,
-- lib/picks.luau).

local ModelRole = require("./model_role")
local OmpKeys = require("./omp_keys")

local RoleSwitch = {}

-- How long one press may take to show in the feed (its 2 s watch, the
-- window's poll), the most model-cycle presses one switch sends, and the
-- most thinking presses (omp cycles off, auto, then the model's levels).
RoleSwitch.STEP_S = 15
-- How long the answer to a wake may take: longer than the window waits for one
-- (RC.WAKE_S), and it can get lost with the roster that asked.
RoleSwitch.WAKE_S = 60
RoleSwitch.MAX_PRESSES = 6
RoleSwitch.MAX_LEVEL_PRESSES = 9
-- How long the pick still shows after the switch, for a list that lags.
RoleSwitch.LAND_S = 15

-- `step`: 1 when the chord goes forward through omp's cycle, -1 backward.
export type Plan = { chord: string?, presses: number, why: string?, step: number? }

-- The next press toward `target`: its chord and how many presses remain.
-- `presses` 0 with no `why`: the session is on the role.
function RoleSwitch.plan(roles: { [string]: string }, keys: OmpKeys.Bindings, model: string?, role: string?, target: string, order: { string }?, cycle_role: string?): Plan
	local list, at = ModelRole.cycle(roles, model, cycle_role or role, order)
	local to = table.find(list, target)
	if to == nil then
		return { presses = 0, why = "omp's Ctrl+P cycle has no " .. target .. " role" }
	end
	if ModelRole.current(roles, model, role, order) == target then
		return { presses = 0 }
	end
	local n = #list
	if n == 1 then
		return { presses = 0, why = "omp needs at least two roles to cycle" }
	end
	local forward, backward = (to - at) % n, (at - to) % n
	if forward == 0 then
		-- A temporary pick can share the target's cycle position without
		-- assigning that role. Return to this position through the cycle.
		forward, backward = n, n
	end
	local next_chord = OmpKeys.typeable(keys.model_next)
	local prev_chord = OmpKeys.typeable(keys.model_prev)
	if prev_chord ~= nil and (backward < forward or next_chord == nil) then
		return { chord = prev_chord, presses = backward, step = -1 }
	elseif next_chord ~= nil then
		return { chord = next_chord, presses = forward, step = 1 }
	end
	return { presses = 0, why = "omp's model-cycle keys cannot be typed into its pane" }
end

-- The level the planned presses leave on the way to `target`: each press
-- sets the level of a role with one of its own (omp 19.2.1, probed
-- 2026-11-27), so the last such role before the target decides it when the
-- target has none. Nil: no role on the way has a level; the session keeps
-- its own (ModelRole.after).
function RoleSwitch.passed(roles: { [string]: string }, keys: OmpKeys.Bindings, model: string?, role: string?, target: string, order: { string }?, cycle_role: string?): string?
	local plan = RoleSwitch.plan(roles, keys, model, role, target, order, cycle_role)
	if plan.step == nil or plan.presses < 2 then
		return nil
	end
	local list, at = ModelRole.cycle(roles, model, cycle_role or role, order)
	local level: string? = nil
	for i = 1, plan.presses - 1 do
		local selector = roles[list[(at - 1 + (plan.step :: number) * i) % #list + 1]]
		if type(selector) == "string" then
			local _, own = ModelRole.split(selector)
			level = own or level
		end
	end
	return level
end

export type Deps = {
	roles: { [string]: string }, -- the global roles (kv `model_roles`)
	order: { string }?, -- omp's `cycleOrder` (ModelRole.order)
	-- omp's chords when the agent's feed does not name its own (`omp_keys`,
	-- the keys that omp read when its TUI started).
	keys: OmpKeys.Bindings,
	-- Put back the target role's own level when the session is on that role
	-- (the card menu's entry for it).
	level: boolean?,
	-- A thinking level to set (the card menu's Effort entries,
	-- `effort-set`): only omp's thinking chord, until the feed's
	-- `effort_configured` shows it; `target` is then the level, no role.
	effort: string?,
	-- The agent as the card drew it when you picked. An effort goes to no
	-- other model: you can change the model in the pane before the card shows it.
	drawn: any,
	-- The model that an effort is for; nil: any. What the entry was drawn for
	-- (`drawn` when it does not say), or what the pick before this one left.
	from: string?,
	-- The agent as the roster's list shows it now (nil: gone); its
	-- `role_overrides` lay its omp's own selectors over `roles`.
	agent: () -> any,
	-- Gives the pick to omp's extension: its id, or nil and why it could not
	-- go. `picked`: what it did with it, nil until it answered.
	pick: ((want: { role: string?, effort: string?, from_model: string?, from_role: string? }) -> (string?, string?))?,
	picked: ((id: string) -> { error: string?, model: string?, role: string?, effort: string? }?)?,
	-- Sends one chord to the agent's pane; false when the action could not go.
	press: (chord: string) -> boolean,
	-- Wakes the agent's pane when Tern hibernated it: the id of its `wake-omp`
	-- record, whose answer comes through RoleSwitch.answer; nil when the
	-- action could not go.
	wake: (() -> string?)?,
	-- When the omp of the session's fresh feed bound it, if it takes picks.
	bound: (() -> number?)?,
	-- Says why the switch ended before the role: on the agent's open card,
	-- else in a short notice (PRODUCT.md, What to Show 9).
	-- `toast` shows the notice too, for a line the running switch would hide.
	refuse: (text: string, toast: boolean?) -> (),
	-- The switch ended: on its target (nil), or before it, and why.
	ended: ((why: string?) -> ())?,
	now: () -> number, -- seconds
	after: (ms: number, fn: () -> ()) -> (),
}

-- What a pick leaves the session on. `model`: nil when the role names none.
-- `level`: the pick was for the level alone.
-- `till`: the switch is done, and the list has until then (os.time) to show it.
-- `past`: what the list can still show until then, once omp's extension took
-- the pick: anything else is a change you made after it. `left`: the card
-- showed such a change, so it draws the pick no more. `overrides`: the
-- session's `role_overrides`, which the list lacks right after a wake.
-- `woken`: when the switch asked for its wake (RoleSwitch.woken), for a message
-- that waits for it.
export type Ahead = { model: string?, role: string?, effort: string?, configured: string?, level: boolean, session: string?, till: number?, past: { [string]: boolean }?, left: boolean?, overrides: { [string]: string }?, woken: number? }

-- The switch on its way in each pane, with the pick that runs after it.
-- `to`: the model that the switch itself goes to.
local running: { [number]: { next: ((left: string?) -> ())?, to: string? } } = {}
local ahead: { [number]: Ahead } = {}
-- The draft of the last message to each pane, from any Simul block. While it is
-- `sending`, no key goes: the window types a key before a message that it takes
-- in the same pass, and the message would go to another model. For
-- LEAVING_S: a block that closed never reads what became of its message.
RoleSwitch.LEAVING_S = 60
local leaving: { [number]: { draft: any, at: number } } = {}
-- The panes whose switch waits for its omp to come back, and what the
-- answers to their `wake-omp` records run, by record id.
local waking: { [number]: boolean } = {}
local answers: { [string]: (why: string?, woke: boolean?) -> () } = {}
-- When a switch last asked Tern to wake each pane (epoch s), for WAKE_S +
-- LAND_S. Each Simul block has its own list, which shows the wake in its own
-- time (RoleSwitch.behind).
local asked: { [number]: number } = {}
-- The done pick after a wake, for a block whose list does not show the wake
-- yet, once another block's list has it.
local landed: { [number]: Ahead } = {}
-- The wake that some block's list already showed, by pane, and the time of the
-- first such row (`listed_at`).
local spotted: { [number]: { woken: number, at: number } } = {}
-- The newest omp that a list showed while a switch waits for one, as `spotted`.
local met: { [number]: { woken: number, at: number } } = {}
-- How old (s) a window's look at which panes sleep can be when it builds a row.
-- A row asleep after that is a new sleep: Tern waits a minute of idle time.
local LAG_S = 10

-- Whether a switch of `pane` waits for the agent to wake (the card says so).
function RoleSwitch.waking(pane: number): boolean
	return waking[pane] == true
end

-- When a switch asked for the wake that the list may not show yet, for
-- `Feed.live`; nil when there is none.
local function forget(pane: number)
	asked[pane], landed[pane], spotted[pane], met[pane] = nil, nil, nil, nil
end

local function recent(at: number): boolean
	return os.time() - at <= RoleSwitch.WAKE_S + RoleSwitch.LAND_S
end

function RoleSwitch.woken(pane: number): number?
	local at = asked[pane]
	return if at ~= nil and recent(at) then at else nil
end

function RoleSwitch.sent(pane: number, draft: any)
	leaving[pane] = if draft ~= nil then { draft = draft, at = os.time() } else nil :: any
end

local function on_its_way(pane: number): boolean
	local last = leaving[pane]
	return last ~= nil and last.draft.state == "sending" and os.time() - last.at < RoleSwitch.LEAVING_S
end

-- Whether a switch of `pane` is on its way.
function RoleSwitch.busy(pane: number): boolean
	return running[pane] ~= nil
end

-- Whether `agent` is where the pick `to` leaves it.
function RoleSwitch.on(agent: any, to: Ahead): boolean
	return (to.model == nil or agent.current_model == to.model) and (to.role == nil or agent.model_role == nil or agent.model_role == to.role)
		and (not to.level or agent.effort_configured == to.configured)
end

local function state_of(model: any, role: any, configured: any): string
	return tostring(model) .. "\1" .. tostring(role) .. "\1" .. tostring(configured)
end

-- Whether `agent` shows a change that you made after the done switch `to`. Only
-- for what the card draws: a message that waits for the switch goes by `on`.
local function changed(agent: any, to: Ahead): boolean
	return to.till ~= nil and to.past ~= nil and agent.current_model ~= nil
		and not to.past[state_of(agent.current_model, agent.model_role, agent.effort_configured)]
end

-- Whether `agent`, as a list has it, is the one that the wake at `woken` gave:
-- on a model, from an omp that bound the session since.
local function shows(agent: any, woken: number): boolean
	return agent.sleep ~= "asleep" and agent.current_model ~= nil and (agent.bound_at == nil or agent.bound_at >= woken)
end

-- Whether a list does not show the wake asked for at `woken` yet: it can have
-- the agent awake from before the sleep, then asleep, then awake with no model.
-- It says nothing of a switch until then. A sleep after that wake is another one.
function RoleSwitch.behind(agent: any, woken: number?): boolean
	if woken == nil or not recent(woken) or shows(agent, woken) then return false end
	local first = spotted[agent.pane]
	return first == nil or first.woken ~= woken or agent.listed_at == nil or agent.listed_at <= first.at + LAG_S
end

-- `woken` while `agent`'s row does not show that wake, for `Feed.live`.
function RoleSwitch.since(agent: any, woken: number?): number?
	return if agent ~= nil and RoleSwitch.behind(agent, woken) then woken else nil
end

-- Takes the wakes that `agents`, a block's new list, show. `at`: the time of the
-- list, for rows of a window that does not say when it built them.
function RoleSwitch.listed(agents: { any }, at: number)
	for pane, woken in asked do
		if not recent(woken) then forget(pane) end
	end
	for _, agent in agents do
		local pane = agent.pane
		agent.listed_at = agent.listed_at or at
		local woken, first = asked[pane], spotted[pane]
		if waking[pane] and agent.bound_at ~= nil and agent.sleep ~= "asleep" and agent.current_model ~= nil
			and (met[pane] == nil or met[pane].woken < agent.bound_at) then met[pane] = { woken = agent.bound_at, at = agent.listed_at } end
		-- During the wait, only a row that names its omp: one without can be from
		-- before the sleep.
		if woken ~= nil and (not waking[pane] or agent.bound_at ~= nil) and (first == nil or first.woken ~= woken) and shows(agent, woken) then spotted[pane] = { woken = woken, at = agent.listed_at } end
	end
end

-- The pick that `agent`, as the list has it, does not show yet. Another
-- session in the pane has none.
function RoleSwitch.pending(agent: any, pane: number): Ahead?
	local to = ahead[pane] or landed[pane]
	if to == nil then return nil end
	local behind = RoleSwitch.behind(agent, to.woken)
	if (ahead[pane] == nil and not behind) or (to.session ~= nil and agent.omp_session ~= nil and agent.omp_session ~= to.session) then return nil end
	if to.till ~= nil and not behind and (os.time() > to.till or RoleSwitch.on(agent, to)) then
		ahead[pane] = nil
		if to.woken ~= nil and recent(to.woken) then landed[pane] = to end
		return nil
	end
	return to
end

-- `agent` as the card shows it: on the role and level you picked, from the
-- pick on. A switch that ends before its target takes that back, and so does
-- another model, role or level that you take in the pane after it.
function RoleSwitch.shown(agent: any, pane: number): any
	local to = RoleSwitch.pending(agent, pane)
	if to == nil then return agent end
	local behind = RoleSwitch.behind(agent, to.woken)
	if to.left or (not behind and changed(agent, to)) then
		to.left = true
		return agent
	end
	local out = table.clone(agent)
	out.current_model, out.model_role, out.cycle_role = to.model or agent.current_model, to.role or agent.model_role, nil
	out.effort, out.effort_configured = to.effort, to.configured
	if behind then out.role_overrides = to.overrides end
	return out
end

-- The final answer to `wake-omp` record `id`: nil, or why the pane did not wake.
-- `woke`: it slept; else it was awake.
function RoleSwitch.answer(id: string, why: string?, woke: boolean?)
	local done = answers[id]
	answers[id] = nil
	if done ~= nil then done(why, woke) end
end

-- The session's model and role as the feed shows them: a press changes it.
local function seen(agent: any): string
	return tostring(agent.current_model) .. "\1" .. tostring(agent.model_role) .. "\1" .. tostring(agent.cycle_role)
end

-- The same with the level the session is set to and the session file, so a
-- Shift+Tab or a /resume in the pane is another state: what a refused
-- switch's line on the card waits on.
function RoleSwitch.seen(agent: any): string
	return seen(agent) .. "\1" .. tostring(agent.effort_configured) .. "\1" .. tostring(agent.session_file)
end

-- The level of `role`'s own selector when the session runs another, else
-- nil: no level of its own, the session on it, or a feed that does not say
-- what the session is set to (`configured` nil).
-- omp sets a role's level only on the way in (Ctrl+P), so after Shift+Tab
-- the session can run slow at off; a switch to the role it is on puts the
-- role's level back with omp's thinking chord (user, 2026-11-28).
function RoleSwitch.level_gap(roles: { [string]: string }?, role: string, configured: string?): string?
	local selector = if roles ~= nil then roles[role] else nil
	if type(selector) ~= "string" or configured == nil then
		return nil
	end
	local _, own = ModelRole.split(selector)
	return if own ~= nil and own ~= configured then own else nil
end

-- What a press changes: the model and role (`seen`), or the level; the
-- session file too, so a /resume ends the wait (and then the switch).
local function level_seen(agent: any): string
	return seen(agent) .. "\1" .. tostring(agent.effort_configured) .. "\1" .. tostring(agent.session_file)
end

-- Where a pick of `target` (Deps) leaves `agent`.
local function goal(agent: any, target: string, deps: Deps): Ahead
	local to: Ahead = { model = agent.current_model, role = agent.model_role, effort = agent.effort, configured = agent.effort_configured,
		level = deps.effort ~= nil or deps.level == true, session = agent.omp_session, overrides = agent.role_overrides }
	local level = deps.effort
	if level == nil then
		local roles = ModelRole.session_roles(deps.roles, agent.role_overrides) :: { [string]: string }
		local selector = roles[target]
		if type(selector) == "string" then
			to.model, level = ModelRole.split(selector)
		else
			to.model = nil
		end
		to.role = target
		level = level or if agent.picks then nil else RoleSwitch.passed(roles, agent.omp_keys or deps.keys, agent.current_model, agent.model_role, target, deps.order, agent.cycle_role)
	end
	level = level or to.configured
	-- The level that auto chose is the old model's.
	if level ~= to.configured or to.model ~= agent.current_model then to.effort, to.configured = level, level end
	return to
end

-- Starts a switch of `pane` to role `target`; a pick made while another
-- switch of the pane runs goes after it, the last one only. Model-cycle presses until the session
-- is on the role, with the agent's own chords when its feed names them. With
-- `deps.level`, a switch to the role the session is already on presses
-- omp's thinking chord instead, until it runs the role's own level
-- (RoleSwitch.level_gap). Not after model-cycle presses: Ctrl+P into a role
-- sets its level (omp 19.2.1), and a feed can show the new role a write
-- before its level, which would read as a gap.
-- A pane Tern hibernated wakes first. No press goes before the feed of the
-- omp that came back is in: what the list showed until then is what the
-- session last ran on.
function RoleSwitch.start(pane: number, target: string, deps: Deps)
	local other = running[pane]
	if other ~= nil then
		-- An effort for the model that the switch before it goes to takes the
		-- one it lands on, which can be the role's second. One for another
		-- model (its entry was drawn before that switch) stays for that one.
		local follows = deps.from == nil or deps.from == other.to
		other.next = function(left: string?)
			local after = table.clone(deps)
			after.drawn, after.from = nil, if follows then left else deps.from
			RoleSwitch.start(pane, target, after)
		end
		local agent = deps.agent()
		if agent ~= nil then
			local past = if ahead[pane] ~= nil then ahead[pane].past else nil
			ahead[pane] = goal(RoleSwitch.shown(agent, pane), target, deps)
			ahead[pane].woken = RoleSwitch.woken(pane)
			ahead[pane].past = past
		end
		return
	end
	local from = if deps.effort == nil then nil elseif deps.from ~= nil then deps.from elseif deps.drawn ~= nil then RoleSwitch.shown(deps.drawn, pane).current_model else nil
	-- The model the session is on when this switch ends.
	local left: string? = nil
	local pressed, leveled, began = 0, 0, deps.now()
	local visited: { [string]: boolean } = {}
	-- The session and role the thinking presses began on: a Ctrl+P, a
	-- /resume or another model meanwhile is yours, so the switch stops there.
	local level_from: string? = nil
	-- The omp session the pick was for: no key goes to another one.
	local session: string? = nil
	local what = if deps.effort ~= nil or deps.level == true then "Level not set: " else "Role not switched: "
	-- Wakes the pane, then goes on; once per switch. `first_awake`: the list
	-- had the agent awake when the switch began.
	local rouse: () -> ()
	local roused, first_awake = false, false
	-- When an omp that takes picks was back (deps.now).
	local back_at: number? = nil
	local step: () -> ()
	local function aim(agent: any): Ahead
		local to = goal(agent, target, deps)
		to.woken = RoleSwitch.woken(pane)
		return to
	end
	-- Ends the switch: on its target, or before it with `why`, which `quiet`
	-- keeps off the card (what ended it shows by itself).
	local function stop(why: string?, toast: boolean?, quiet: boolean?)
		local after: any = (running[pane] :: any).next
		running[pane], waking[pane] = nil, nil
		if why == nil and after ~= nil then
			after(left)
			return
		end
		if why == nil then
			if ahead[pane] ~= nil then ahead[pane].till = os.time() + RoleSwitch.LAND_S end
		else
			ahead[pane] = nil
			if not quiet then deps.refuse(why, toast) end
		end
		if deps.ended ~= nil then deps.ended(why) end
	end
	-- A list without the pane proves nothing (a window's first list can be
	-- partial): the change waits for it, STEP_S from `since`, then says so.
	local function lost(since: number): boolean
		if deps.now() - since <= RoleSwitch.STEP_S then return false end
		stop(what .. "the agent left the list", true)
		return true
	end
	-- Waits for the extension's word on the pick `id`.
	local function await(id: string)
		local since = deps.now()
		local function look()
			local agent = deps.agent()
			if agent ~= nil and agent.omp_session ~= nil and agent.omp_session ~= session then
				return stop(what .. "its session changed")
			end
			local result = (deps.picked :: any)(id)
			if result ~= nil then
				-- The role's first model can be one that omp has no key for. Not what
				-- the feed shows now: you can have changed it in the pane since.
				local to = ahead[pane]
				if result.error == nil then
					left = result.model
					if to ~= nil and to.past ~= nil then to.past[state_of(result.model, result.role, result.effort)] = true end
					if to ~= nil and (running[pane] :: any).next == nil then
						to.model, to.role, to.configured = result.model, result.role, result.effort
					end
				end
				return stop(if result.error ~= nil then what .. result.error else nil)
			elseif deps.now() - since > RoleSwitch.STEP_S then
				return stop(if deps.effort ~= nil or deps.level == true then "Could not confirm the thinking level" else "Could not confirm the role switch")
			end
			deps.after(100, look)
		end
		deps.after(100, look)
	end
	-- Whether the extension takes the pick (or there is nothing to do): no key.
	local function direct(agent: any): boolean
		if deps.pick == nil or agent.picks ~= true or pressed + leveled > 0 then return false end
		local want: { role: string?, effort: string?, from_model: string?, from_role: string? }
		if deps.effort ~= nil then
			want = { effort = deps.effort, from_model = from or agent.current_model }
		else
			local roles = ModelRole.session_roles(deps.roles, agent.role_overrides) :: { [string]: string }
			local there = ModelRole.current(roles, agent.current_model, agent.model_role, deps.order) == target
			if deps.level ~= true then
				want = { role = target }
			elseif not there then
				stop("Level not set: the session is no longer on " .. target)
				return true
			else
				want = { effort = RoleSwitch.level_gap(roles, target, agent.effort_configured), from_model = agent.current_model, from_role = agent.model_role }
			end
			if (there and want.role ~= nil) or (want.role == nil and want.effort == nil) then
				stop()
				return true
			end
		end
		if want.effort ~= nil and want.effort == agent.effort_configured then
			stop()
			return true
		end
		-- No key instead: the card offered a pick in one step, and a key can
		-- pass through other roles or meet a question.
		local id, why = deps.pick(want)
		if id == nil then
			-- The agent can sleep while the list still shows it awake.
			if why == nil and not roused and deps.wake ~= nil and session ~= nil and agent.state == "idle" then
				rouse()
				return true
			elseif why == nil and back_at ~= nil and deps.now() - back_at <= RoleSwitch.STEP_S then
				-- Its feed was in a moment ago.
				deps.after(300, step)
				return true
			end
			stop(what .. (why or "Simul could not reach its omp: try again"))
			return true
		end
		local to = ahead[pane]
		if to ~= nil then
			local past = to.past or {}
			past[state_of(agent.current_model, agent.model_role, agent.effort_configured)] = true
			if deps.drawn ~= nil then past[state_of(deps.drawn.current_model, deps.drawn.model_role, deps.drawn.effort_configured)] = true end
			to.past = past
		end
		await(id)
		return true
	end
	function step()
		if pressed + leveled == 0 and on_its_way(pane) then
			if deps.now() - began > RoleSwitch.STEP_S then return stop(what .. "your last message is still on its way") end
			return deps.after(100, step)
		end
		local agent = deps.agent()
		if agent == nil then return stop(what .. "the agent left the list", nil, true) end
		if back_at ~= nil and (agent.sleep == "asleep" or agent.picks ~= true) and (agent.omp_session == nil or agent.omp_session == session) then
			-- The feed that showed it is gone (an extension reload): no key, and
			-- what the list has is from before.
			if deps.now() - back_at <= RoleSwitch.STEP_S then return deps.after(300, step) end
			return stop(what .. "Simul could not reach its omp: try again")
		end
		if session ~= nil and agent.omp_session ~= session then
			return stop(what .. "its session changed")
		end
		-- The extension checks the model too; a key cannot.
		if from ~= nil and pressed + leveled == 0 and agent.current_model ~= from and (agent.current_model ~= nil or agent.picks ~= true) then
			return stop(what .. (if agent.current_model ~= nil then "the model changed in its pane" else "Simul does not know its model now: try again"))
		end
		left = agent.current_model
		if direct(agent) then return end
		if level_from ~= nil and seen(agent) .. "\1" .. tostring(agent.session_file) ~= level_from then
			return stop(what .. "the model changed in its pane", nil, true)
		end
		local keys: OmpKeys.Bindings = agent.omp_keys or deps.keys
		local roles = ModelRole.session_roles(deps.roles, agent.role_overrides) :: { [string]: string }
		local plan: Plan = if deps.effort ~= nil then { presses = 0 }
			else RoleSwitch.plan(roles, keys, agent.current_model, agent.model_role, target, deps.order, agent.cycle_role)
		local chord: string
		if deps.level == true and plan.presses > 0 then
			-- The menu's entry for the role the session was on: it moved since
			-- the menu opened (a move during the presses stopped above).
			return stop("Level not set: the session is no longer on " .. target)
		elseif plan.presses > 0 then
			local state = seen(agent)
			if visited[state] then
				return stop("Role not switched: the session came back to a role it had; omp's Ctrl+P cycle may differ from the roles Simul knows for this agent")
			end
			visited[state] = true
			if pressed >= RoleSwitch.MAX_PRESSES then
				return stop("Role not switched: omp did not take the model-cycle key")
			end
			pressed += 1
			chord = plan.chord :: string
		elseif plan.why ~= nil then
			return stop("Role not switched: " .. plan.why)
		else
			local want = if deps.effort ~= nil then (if agent.effort_configured ~= deps.effort then deps.effort else nil)
				elseif pressed == 0 and deps.level == true then RoleSwitch.level_gap(roles, target, agent.effort_configured) else nil
			if want == nil then
				return stop()
			end
			local key = OmpKeys.typeable(keys.thinking)
			local state = "level\1" .. tostring(agent.effort_configured)
			level_from = seen(agent) .. "\1" .. tostring(agent.session_file)
			if key == nil or visited[state] or leveled >= RoleSwitch.MAX_LEVEL_PRESSES then
				return stop(if key == nil then "Level not set: omp's thinking key cannot be typed into its pane"
					else "Level not set: omp's thinking cycle did not reach " .. want .. " for this model")
			end
			visited[state] = true
			leveled += 1
			chord = key
		end
		if not deps.press(chord) then
			return stop(if plan.presses > 0 then "Role not switched: omp did not take the model-cycle key" else "Level not set: omp did not take the thinking key")
		end
		local look = if plan.presses > 0 then seen else level_seen
		local before = look(agent)
		local since = deps.now()
		local function wait()
			local now_agent = deps.agent()
			if now_agent == nil then
				-- With no session named, nothing tells who comes back.
				if session == nil then
					stop(what .. "the agent left the list", true)
				elseif not lost(since) then
					deps.after(300, wait)
				end
			elseif look(now_agent) ~= before and now_agent.current_model ~= nil then
				-- No model: the feed ended (a /resume), and `omp_session` can
				-- still be the old one until the pane's new file is known.
				step()
			elseif deps.now() - since > RoleSwitch.STEP_S then
				stop(if plan.presses > 0 then "Could not confirm the role switch" else "Could not confirm the thinking level")
			else
				deps.after(300, wait)
			end
		end
		deps.after(300, wait)
	end
	function rouse()
		roused = true
		-- An omp from before the wake does not count, also one of this second, and
		-- no two wakes have the same time.
		local held = if deps.bound ~= nil then deps.bound() else nil
		local wanted: number = math.max(os.time(), (held or 0) + 0.0005, (asked[pane] or 0) + 0.0005)
		local id = (deps.wake :: any)()
		if id == nil then return stop(what .. "the agent did not wake", nil, true) end
		waking[pane], asked[pane] = true, wanted
		if ahead[pane] ~= nil then ahead[pane].woken = wanted end
		local function give_up(why: string)
			stop(what .. why)
		end
		local function asleep_still(why: string)
			forget(pane)
			give_up(why)
		end
		deps.after(RoleSwitch.WAKE_S * 1000, function()
			if answers[id] ~= nil then
				answers[id] = nil
				asleep_still("the agent did not wake in time")
			end
		end)
		local function awake(agent: any)
			waking[pane], back_at = nil, if agent.picks == true then deps.now() else nil
			-- It can have bound the session just before the tap, and a list can
			-- have shown it since.
			local bound = agent.bound_at
			if asked[pane] ~= nil and bound ~= nil and bound < wanted then
				asked[pane] = bound
				if met[pane] ~= nil and met[pane].woken == bound then spotted[pane] = met[pane] end
				if ahead[pane] ~= nil then ahead[pane].woken = bound end
			end
			-- The list had what the agent last ran on; a later pick shows its own.
			local to = aim(agent)
			running[pane].to = to.model
			if (running[pane] :: any).next == nil then ahead[pane] = to end
			step()
		end
		-- omp's extension takes a pick as soon as it runs, some seconds before the
		-- window and the list know of the wake: its feed then ends the wait. The
		-- list can also still show the agent awake from before the sleep.
		local function early()
			if answers[id] == nil then return end
			local agent = deps.agent()
			if agent ~= nil and agent.bound_at ~= nil and agent.bound_at >= wanted and agent.sleep ~= "asleep" and agent.omp_session == session
				and agent.current_model ~= nil and agent.picks == true then
				answers[id] = nil
				return awake(agent)
			end
			deps.after(200, early)
		end
		if deps.pick ~= nil then deps.after(200, early) end
		answers[id] = function(why: string?, woke: boolean?)
			if why ~= nil then return asleep_still(why) end
			if woke ~= true then
				-- No wake for a list to show, and the omp from before counts.
				forget(pane)
				if ahead[pane] ~= nil then ahead[pane].woken = nil end
			end
			-- Whether `agent` has the facts of its feed now: after a sleep, one of
			-- another omp than before.
			local function back(agent: any): boolean
				local bound = if deps.bound ~= nil then deps.bound() else nil
				return deps.bound == nil or (bound ~= nil and bound == agent.bound_at and (woke ~= true or bound ~= held))
			end
			local since = deps.now()
			local function live()
				local agent = deps.agent()
				if agent == nil then
					if not lost(since) then deps.after(300, live) end
				elseif agent.omp_session ~= nil and agent.omp_session ~= session then
					-- You opened another session in the pane meanwhile.
					give_up("its session changed")
				elseif agent.sleep ~= "asleep" and agent.omp_session ~= nil and agent.current_model ~= nil
					and (agent.picks ~= true or back(agent)) then
					awake(agent)
				elseif first_awake and agent.sleep ~= "asleep" and (deps.bound == nil or deps.bound() == nil)
					and (woke ~= true or deps.now() - since > RoleSwitch.STEP_S) then
					-- An awake omp with no feed to say its model.
					waking[pane] = nil
					return step()
				elseif deps.now() - since > RoleSwitch.STEP_S then
					give_up("the agent woke, but its omp does not report to Simul. Change it in its pane")
				else
					deps.after(300, live)
				end
			end
			live()
		end
	end
	running[pane], landed[pane] = {}, nil
	local first = deps.agent()
	local before = ahead[pane]
	ahead[pane] = if first ~= nil then aim(first) else nil :: any
	-- The list can still show what an earlier pick left behind.
	if first ~= nil and before ~= nil and before.session == first.omp_session then ahead[pane].past = before.past end
	running[pane].to = if first ~= nil then ahead[pane].model else nil
	session = if first ~= nil then first.omp_session else nil
	first_awake = first ~= nil and first.sleep ~= "asleep"
	-- The list shows a sleep some seconds late: until then the agent has a
	-- session and no model. The wake looks for itself, and is done at once when
	-- the pane is awake. Tern by itself hibernates only an idle agent. One that
	-- never reported to Simul has no model when it is awake either.
	local unsure = first_awake and first.state == "idle" and session ~= nil and first.current_model == nil
		and not (first.omp ~= nil and first.omp.unfed)
	if first == nil or deps.wake == nil or (first_awake and not unsure) then
		return step()
	end
	if session == nil then
		return stop("Simul does not know this agent's session yet: try again")
	end
	rouse()
end

return RoleSwitch
