--!strict
-- Which of omp's model roles a session runs on, by omp's own rule, and how
-- Simul names a role. omp records the role: each model change appends a
-- `model_change` entry that names it after Ctrl+P or a start on a role
-- (`omp --model slow`), names none for `default`, and says "temporary" after
-- /switch. The feed distinguishes the displayed pick (`model_role`) from
-- the raw marker after a primary restore (`cycle_role`). omp's Ctrl+P cycle
-- keeps the raw role while its selector names the session's model, otherwise
-- the first matching role in cycle order (`getRoleModelCycle`). Shift+Tab
-- changes thinking, not the role.
--
-- The roles and the cycle order are the user's own (omp's `modelRoles` and
-- `cycleOrder` settings, which the window keeps in kv `model_roles` and
-- `model_cycle`): no role name is fixed here but omp's own `default`. One
-- omp can run some roles on selectors of its own (its `--model` sets
-- `default`): every role decision for a card takes `ModelRole.session_roles`.
--
-- No requires: lib/cold.luau (which lib/contracts.luau requires) uses it.

local ModelRole = {}

-- omp's default `cycleOrder` setting, for a window that has not read it.
ModelRole.DEFAULT_ORDER = { "smol", "default", "slow" }

-- omp's thinking selectors, as a role's `:level` suffix.
local LEVELS = { auto = true, off = true, minimal = true, low = true, medium = true, high = true, xhigh = true, max = true }

-- The cycle order kv holds, or omp's default when it holds no list of names.
function ModelRole.order(raw: any): { string }
	if type(raw) ~= "table" or #raw == 0 then
		return ModelRole.DEFAULT_ORDER
	end
	local out: { string } = {}
	for _, name in raw do
		if type(name) ~= "string" or string.match(name, "^[%w_%-]+$") == nil then
			return ModelRole.DEFAULT_ORDER
		end
		table.insert(out, name)
	end
	return out
end

-- The roles one session's omp runs on: the user's global `roles` with that
-- omp's own selectors on top (C.Agent.role_overrides, FEED.md
-- `role_overrides`). omp 19.2.1 cycles and resolves roles from this merged
-- table: `omp --model <fable>` cycles smol → default (fable) → slow. With no
-- overrides, or unknown ones (a feed writer before 0.270.0): `roles`. A
-- selector list (a project's `slow: [a/b, c/d]`, which omp joins with ",")
-- runs the first model omp can reach; Simul takes the first.
function ModelRole.session_roles(roles: { [string]: string }?, overrides: { [string]: string }?): { [string]: string }?
	if roles == nil or overrides == nil or next(overrides) == nil then
		return roles
	end
	local out = table.clone(roles)
	for role, selector in overrides do
		out[role] = string.match(selector, "^([^,]+)") or selector
	end
	return out
end

-- A selector's model and its thinking level: `a/b:max` is `a/b`, `max`;
-- a suffix that is no level stays part of the model.
function ModelRole.split(selector: string): (string, string?)
	local base, level = string.match(selector, "^(.+):([^:]+)$")
	if base ~= nil and level ~= nil and LEVELS[level] then
		return base, level
	end
	return selector, nil
end

-- A model as Simul shows it: no provider, no thinking level
-- (`anthropic/claude-opus-5-5:max` is `claude-opus-5-5`).
function ModelRole.name(selector: string): string
	local model = ModelRole.split(selector)
	return string.match(model, "[^/]+$") or model
end

-- The model a role names. omp's `default` with no selector is the model the
-- session runs on. A selector omp matches by a short name (`opus`) is not
-- `provider/id`, so it names no model here.
local function model_of(roles: { [string]: string }, role: string, model: string): string?
	local selector = roles[role]
	if type(selector) == "string" then
		return (ModelRole.split(selector))
	end
	return if role == "default" then model else nil
end

-- omp's Ctrl+P cycle (`getRoleModelCycle`): the roles in the cycle order that
-- have a selector (`default` always), and where the session stands in it —
-- the recorded role while it is in the cycle and names the model, else the
-- first role that names the model, else the first (omp's index 0).
function ModelRole.cycle(roles: { [string]: string }, model: string?, role: string?, order: { string }?): ({ string }, number)
	local list: { string } = {}
	for _, each in order or ModelRole.DEFAULT_ORDER do
		if (type(roles[each]) == "string" or each == "default") and table.find(list, each) == nil then
			table.insert(list, each)
		end
	end
	if model == nil then
		return list, 1
	end
	local at = if role ~= nil then table.find(list, role) else nil
	if at ~= nil and model_of(roles, list[at], model) == model then
		return list, at
	end
	for i, each in list do
		if model_of(roles, each, model) == model then
			return list, i
		end
	end
	return list, 1
end

-- A fallback, prewalk or temporary change assigns no role (omp's modelRoleOf),
-- even when a role names the same model. Its Ctrl+P position is separate.
-- Otherwise prefer the recorded role while it names the model, then the
-- first matching role in the cycle.
function ModelRole.current(roles: { [string]: string }?, model: string?, role: string?, order: { string }?): string?
	if roles == nil or model == nil or role == "fallback" or role == "prewalk" or role == "temporary" then
		return nil
	end
	if role ~= nil and model_of(roles, role, model) == model then
		return role
	end
	local list = ModelRole.cycle(roles, model, nil, order)
	for _, each in list do
		if model_of(roles, each, model) == model then
			return each
		end
	end
	return nil
end

-- The cold choices' name for where the session stands: its role, else the
-- model without its provider. Nil when the model is unknown. The choice
-- shows `model:level` beside it (PRODUCT.md, What to Show 4).
function ModelRole.label(roles: { [string]: string }?, model: string?, role: string?, order: { string }?): string?
	if model == nil or model == "" then
		return nil
	end
	return ModelRole.current(roles, model, role, order) or ModelRole.name(model)
end

-- The thinking level a session runs at, as a card shows it: the level auto
-- picked for the last prompt as `xhigh(auto)` (user, 2026-11-27), else the
-- fixed level. `effort` is the feed's level in use, `configured` its
-- `effort_configured` (nil from feed writers before 0.272.0).
function ModelRole.level(effort: string?, configured: string?): string?
	if configured == "auto" then
		return if effort ~= nil and effort ~= "auto" then effort .. "(auto)" else "auto"
	end
	return configured or effort
end

-- What a session runs as after a switch to the role `selector` names:
-- `model:level` without the provider. A role with no level of its own keeps
-- the level the session is set to (omp 19.2.1, probed 2026-11-27: Ctrl+P
-- from slow into `default` stays at max): `auto` stays `auto`. Each press
-- on the way sets the level of a role it lands on: `passed` is the last
-- such level (RoleSwitch.passed), which the session then keeps.
function ModelRole.after(selector: string, effort: string?, configured: string?, passed: string?): string
	local _, level = ModelRole.split(selector)
	local kept = level or passed or configured or effort
	return ModelRole.name(selector) .. (if kept ~= nil then ":" .. kept else "")
end

-- A role to switch to, role first, then what the session runs as after it
-- (`slow · claude-opus-5-5:max`, `default · claude-opus-5-5:auto`):
-- PRODUCT.md, What to Show 6, the result before the act.
function ModelRole.target(roles: { [string]: string }, role: string, effort: string?, configured: string?, passed: string?): string
	local selector = roles[role]
	if type(selector) ~= "string" then
		return role
	end
	return role .. " · " .. ModelRole.after(selector, effort, configured, passed)
end

-- All of what a session runs as, for a place where you choose (PRODUCT.md,
-- What to Show 4): its role (omp's rule, else omp's word for a pick with no
-- role), then `model:level` (`default · claude-opus-5-5:high(auto)`). Nil
-- when the model is unknown. `roles` are the session's own
-- (ModelRole.session_roles).
function ModelRole.whole(roles: { [string]: string }?, model: string?, role: string?, effort: string?, configured: string?, order: { string }?): string?
	if model == nil or model == "" then
		return nil
	end
	local word = ModelRole.current(roles, model, role, order)
		or (if role == "temporary" or role == "fallback" or role == "prewalk" then role else nil)
	local level = ModelRole.level(effort, configured)
	local named = ModelRole.name(model) .. (if level ~= nil then ":" .. level else "")
	return if word ~= nil then word .. " · " .. named else named
end

-- What the open card's context line says of the session's role, model and
-- level (PRODUCT.md, What to Show 5): only what the config does not tell, so
-- nil for `default` on its configured model at a configured level.
--   the role, unless it is `default`; omp's word for a pick with no role
--   (`temporary`, `fallback`, `prewalk`);
--   the model, after the role, when no role names it, when the role runs on
--   this omp's own selector (`role_overrides`), or when Simul cannot tell
--   (`overrides` nil: a feed writer before 0.270.0); a model alone is
--   `default` on it (a phone's line has room for about 32 characters);
--   the level the auto picked always (`xhigh(auto)`); a fixed level unless
--   it is the role's own. A role with no level of its own runs at omp's
--   `defaultThinkingLevel`, which Simul does not read: its fixed level shows.
-- `roles` are the global roles, `overrides` the session's own selectors.
function ModelRole.identity(roles: { [string]: string }?, overrides: { [string]: string }?, model: string?, role: string?, effort: string?, configured: string?, order: { string }?): string?
	if model == nil or model == "" then
		return nil
	end
	local own = ModelRole.session_roles(roles, overrides)
	local on = ModelRole.current(own, model, role, order)
	local selector = if on ~= nil and own ~= nil then own[on] else nil
	local role_level: string? = nil
	if type(selector) == "string" then
		local _, own_level = ModelRole.split(selector)
		role_level = own_level
	end
	local level: string? = nil
	if configured == "auto" or (configured ~= nil and configured ~= role_level) then
		level = ModelRole.level(effort, configured)
	elseif configured == nil and effort ~= nil and effort ~= role_level then
		level = effort
	end
	local named = on == nil or overrides == nil or overrides[on] ~= nil
	local word = on or (if role == "temporary" or role == "fallback" or role == "prewalk" then role else nil)
	local parts: { string } = {}
	if word ~= nil and word ~= "default" then
		table.insert(parts, word)
	end
	if named then
		table.insert(parts, ModelRole.name(model) .. (if level ~= nil then ":" .. level else ""))
	elseif level ~= nil then
		table.insert(parts, level)
	end
	return if #parts > 0 then table.concat(parts, " · ") else nil
end

return ModelRole
