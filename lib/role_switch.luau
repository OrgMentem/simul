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
-- window's poll), and the most presses one switch sends.
RoleSwitch.STEP_S = 15
RoleSwitch.MAX_PRESSES = 6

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
	keys: OmpKeys.Bindings,
	-- The agent as the roster's list shows it now (nil: gone); its
	-- `role_overrides` lay its omp's own selectors over `roles`.
	agent: () -> any,
	-- Sends one chord to the agent's pane; false when the action could not go.
	press: (chord: string) -> boolean,
	-- Says why the switch ended before the role: on the agent's open card,
	-- else in a short notice (PRODUCT.md, What to Show 9).
	refuse: (text: string) -> (),
	now: () -> number, -- seconds
	after: (ms: number, fn: () -> ()) -> (),
}

local running: { [number]: boolean } = {}

-- The session's model and role as the feed shows them: a press changes it.
local function seen(agent: any): string
	return tostring(agent.current_model) .. "\1" .. tostring(agent.model_role) .. "\1" .. tostring(agent.cycle_role)
end

-- The same with the session file, so a /resume in the pane is another
-- state: what a refused switch's line on the card waits on.
function RoleSwitch.seen(agent: any): string
	return seen(agent) .. "\1" .. tostring(agent.session_file)
end

-- Starts a switch of `pane` to role `target`; a second switch of the same
-- pane while one runs does nothing.
function RoleSwitch.start(pane: number, target: string, deps: Deps)
	if running[pane] then return end
	local pressed = 0
	local visited: { [string]: boolean } = {}
	local function step()
		local agent = deps.agent()
		if agent == nil then
			running[pane] = nil
			return
		end
		local roles = ModelRole.session_roles(deps.roles, agent.role_overrides) :: { [string]: string }
		local plan = RoleSwitch.plan(roles, deps.keys, agent.current_model, agent.model_role, target, deps.order, agent.cycle_role)
		if plan.presses == 0 then
			running[pane] = nil
			if plan.why ~= nil then deps.refuse("Role not switched: " .. plan.why) end
			return
		end
		local state = seen(agent)
		if visited[state] then
			running[pane] = nil
			deps.refuse("Role not switched: the session came back to a role it had; omp's Ctrl+P cycle may differ from the roles Simul knows for this agent")
			return
		end
		visited[state] = true
		if pressed >= RoleSwitch.MAX_PRESSES or not deps.press(plan.chord :: string) then
			running[pane] = nil
			deps.refuse("Role not switched: omp did not take the model-cycle key")
			return
		end
		pressed += 1
		local since = deps.now()
		local function wait()
			local now_agent = deps.agent()
			if now_agent == nil then
				running[pane] = nil
			elseif seen(now_agent) ~= state then
				step()
			elseif deps.now() - since > RoleSwitch.STEP_S then
				running[pane] = nil
				deps.refuse("Could not confirm the role switch")
			else
				deps.after(300, wait)
			end
		end
		deps.after(300, wait)
	end
	running[pane] = true
	step()
end

return RoleSwitch
