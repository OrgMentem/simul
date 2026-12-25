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
	-- The agent as the roster's list shows it now (nil: gone); its
	-- `role_overrides` lay its omp's own selectors over `roles`.
	agent: () -> any,
	-- Sends one chord to the agent's pane; false when the action could not go.
	press: (chord: string) -> boolean,
	-- Wakes the agent's pane when Tern hibernated it: the id of its `wake-omp`
	-- record, whose answer comes through RoleSwitch.answer; nil when the
	-- action could not go.
	wake: (() -> string?)?,
	-- Says why the switch ended before the role: on the agent's open card,
	-- else in a short notice (PRODUCT.md, What to Show 9).
	-- `toast` shows the notice too, for a line the running switch would hide.
	refuse: (text: string, toast: boolean?) -> (),
	now: () -> number, -- seconds
	after: (ms: number, fn: () -> ()) -> (),
}

local running: { [number]: boolean } = {}
-- The panes whose switch waits for its omp to come back, and what the
-- answers to their `wake-omp` records run, by record id.
local waking: { [number]: boolean } = {}
local answers: { [string]: (why: string?) -> () } = {}

-- Whether a switch of `pane` waits for the agent to wake (the card says so).
function RoleSwitch.waking(pane: number): boolean
	return waking[pane] == true
end

-- The final answer to `wake-omp` record `id`: nil, or why the pane did not wake.
function RoleSwitch.answer(id: string, why: string?)
	local done = answers[id]
	answers[id] = nil
	if done ~= nil then done(why) end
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

-- Starts a switch of `pane` to role `target`; a second switch of the same
-- pane while one runs is refused. Model-cycle presses until the session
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
	if running[pane] then
		deps.refuse((if deps.effort ~= nil or deps.level == true then "Level not set: " else "Role not switched: ")
			.. "another change is still running", true)
		return
	end
	local pressed, leveled = 0, 0
	local visited: { [string]: boolean } = {}
	-- The session and role the thinking presses began on: a Ctrl+P, a
	-- /resume or another model meanwhile is yours, so the switch stops there.
	local level_from: string? = nil
	-- The omp session the pick was for: no key goes to another one.
	local session: string? = nil
	local what = if deps.effort ~= nil or deps.level == true then "Level not set: " else "Role not switched: "
	-- A list without the pane proves nothing (a window's first list can be
	-- partial): the change waits for it, STEP_S from `since`, then says so.
	local function lost(since: number): boolean
		if deps.now() - since <= RoleSwitch.STEP_S then return false end
		running[pane], waking[pane] = nil, nil
		deps.refuse(what .. "the agent left the list", true)
		return true
	end
	local function step()
		local agent = deps.agent()
		if agent == nil then
			running[pane] = nil
			return
		end
		if session ~= nil and agent.omp_session ~= session then
			running[pane] = nil
			deps.refuse((if deps.effort ~= nil or deps.level == true then "Level not set: " else "Role not switched: ") .. "its session changed")
			return
		end
		if level_from ~= nil and seen(agent) .. "\1" .. tostring(agent.session_file) ~= level_from then
			running[pane] = nil
			return
		end
		local keys: OmpKeys.Bindings = agent.omp_keys or deps.keys
		local roles = ModelRole.session_roles(deps.roles, agent.role_overrides) :: { [string]: string }
		local plan: Plan = if deps.effort ~= nil then { presses = 0 }
			else RoleSwitch.plan(roles, keys, agent.current_model, agent.model_role, target, deps.order, agent.cycle_role)
		local chord: string
		if deps.level == true and plan.presses > 0 then
			-- The menu's entry for the role the session was on: it moved since
			-- the menu opened (a move during the presses stopped above).
			running[pane] = nil
			deps.refuse("Level not set: the session is no longer on " .. target)
			return
		elseif plan.presses > 0 then
			local state = seen(agent)
			if visited[state] then
				running[pane] = nil
				deps.refuse("Role not switched: the session came back to a role it had; omp's Ctrl+P cycle may differ from the roles Simul knows for this agent")
				return
			end
			visited[state] = true
			if pressed >= RoleSwitch.MAX_PRESSES then
				running[pane] = nil
				deps.refuse("Role not switched: omp did not take the model-cycle key")
				return
			end
			pressed += 1
			chord = plan.chord :: string
		elseif plan.why ~= nil then
			running[pane] = nil
			deps.refuse("Role not switched: " .. plan.why)
			return
		else
			local want = if deps.effort ~= nil then (if agent.effort_configured ~= deps.effort then deps.effort else nil)
				elseif pressed == 0 and deps.level == true then RoleSwitch.level_gap(roles, target, agent.effort_configured) else nil
			if want == nil then
				running[pane] = nil
				return
			end
			local key = OmpKeys.typeable(keys.thinking)
			local state = "level\1" .. tostring(agent.effort_configured)
			level_from = seen(agent) .. "\1" .. tostring(agent.session_file)
			if key == nil or visited[state] or leveled >= RoleSwitch.MAX_LEVEL_PRESSES then
				running[pane] = nil
				deps.refuse(if key == nil then "Level not set: omp's thinking key cannot be typed into its pane"
					else "Level not set: omp's thinking cycle did not reach " .. want .. " for this model")
				return
			end
			visited[state] = true
			leveled += 1
			chord = key
		end
		if not deps.press(chord) then
			running[pane] = nil
			deps.refuse(if plan.presses > 0 then "Role not switched: omp did not take the model-cycle key" else "Level not set: omp did not take the thinking key")
			return
		end
		local look = if plan.presses > 0 then seen else level_seen
		local before = look(agent)
		local since = deps.now()
		local function wait()
			local now_agent = deps.agent()
			if now_agent == nil then
				-- With no session named, nothing tells who comes back.
				if session == nil then
					running[pane] = nil
					deps.refuse(what .. "the agent left the list", true)
				elseif not lost(since) then
					deps.after(300, wait)
				end
			elseif look(now_agent) ~= before and now_agent.current_model ~= nil then
				-- No model: the feed ended (a /resume), and `omp_session` can
				-- still be the old one until the pane's new file is known.
				step()
			elseif deps.now() - since > RoleSwitch.STEP_S then
				running[pane] = nil
				deps.refuse(if plan.presses > 0 then "Could not confirm the role switch" else "Could not confirm the thinking level")
			else
				deps.after(300, wait)
			end
		end
		deps.after(300, wait)
	end
	running[pane] = true
	local first = deps.agent()
	session = if first ~= nil then first.omp_session else nil
	if first == nil or first.sleep ~= "asleep" or deps.wake == nil then
		return step()
	end
	if session == nil then
		running[pane] = nil
		deps.refuse("Simul does not know this agent's session yet: try again")
		return
	end
	local id = deps.wake()
	if id == nil then
		running[pane] = nil
		return
	end
	waking[pane] = true
	local function give_up(why: string)
		running[pane], waking[pane] = nil, nil
		deps.refuse((if deps.effort ~= nil or deps.level == true then "Level not set: " else "Role not switched: ") .. why)
	end
	deps.after(RoleSwitch.WAKE_S * 1000, function()
		if answers[id] ~= nil then
			answers[id] = nil
			give_up("the agent did not wake in time")
		end
	end)
	answers[id] = function(why: string?)
		if why ~= nil then return give_up(why) end
		local since = deps.now()
		local function live()
			local agent = deps.agent()
			if agent == nil then
				if not lost(since) then deps.after(300, live) end
			elseif agent.omp_session ~= nil and agent.omp_session ~= session then
				-- You opened another session in the pane meanwhile.
				give_up("its session changed")
			elseif agent.sleep ~= "asleep" and agent.omp_session ~= nil and agent.current_model ~= nil then
				waking[pane] = nil
				step()
			elseif deps.now() - since > RoleSwitch.STEP_S then
				give_up("the agent woke, but its omp does not report to Simul. Change it in its pane")
			else
				deps.after(300, live)
			end
		end
		live()
	end
end

return RoleSwitch
