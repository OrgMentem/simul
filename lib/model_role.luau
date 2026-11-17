--!strict
-- Which of omp's model roles a session runs on, by omp's own rule, and how
-- Radar names a role. omp records the role: each model change appends a
-- `model_change` entry that names it after Ctrl+P or a start on a role
-- (`omp --model slow`), names none for `default`, and says "temporary" after
-- /switch. The feed writer passes on what omp's own reader returns
-- (`getLastModelChangeRole`; FEED.md `model_role`). omp's Ctrl+P cycle then
-- keeps that role while its selector names the session's model, and
-- otherwise takes the first role in its cycle order that does
-- (`getRoleModelCycle`). The thinking level plays no part: Shift+Tab leaves
-- the role as it is. Read from omp 18.22.0 and probed with `omp --model smol`
-- (2026-11-17).
--
-- The roles and the cycle order are the user's own (omp's `modelRoles` and
-- `cycleOrder` settings, which the window keeps in kv `model_roles` and
-- `model_cycle`): no role name is fixed here but omp's own `default`.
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

-- A selector's model and its thinking level: `a/b:max` is `a/b`, `max`;
-- a suffix that is no level stays part of the model.
function ModelRole.split(selector: string): (string, string?)
	local base, level = string.match(selector, "^(.+):([^:]+)$")
	if base ~= nil and level ~= nil and LEVELS[level] then
		return base, level
	end
	return selector, nil
end

-- A model as Radar shows it: no provider, no thinking level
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

-- The role omp counts this session on: the recorded `role` (the feed's
-- `model_role`) while it names the session's model, else the first role in
-- omp's cycle order that names it. Nil when Radar has not read the roles,
-- the model is unknown, or no role names the model (a /switch to another
-- model).
function ModelRole.current(roles: { [string]: string }?, model: string?, role: string?, order: { string }?): string?
	if roles == nil or model == nil then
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

-- What names the session's model (user, 2026-11-17: "role first, and
-- disclose model when relevant"): its role, else the model without its
-- provider. Nil when the model is unknown.
function ModelRole.label(roles: { [string]: string }?, model: string?, role: string?, order: { string }?): string?
	if model == nil or model == "" then
		return nil
	end
	return ModelRole.current(roles, model, role, order) or ModelRole.name(model)
end

-- What a selector runs as, `model:effort` without the provider
-- (`anthropic/claude-opus-5-5:max` is `claude-opus-5-5:max`).
function ModelRole.runs(selector: string): string
	local _, level = ModelRole.split(selector)
	return ModelRole.name(selector) .. (if level ~= nil then ":" .. level else "")
end

-- A role to switch to, role first, then what it runs as `model:effort`
-- without the provider (`slow · claude-opus-5-5:max`, `smol ·
-- zai-glm-5-3:auto`). Only a role on the session's model `now` with no
-- effort of its own shows alone: it changes neither. User, 2026-11-17:
-- "role first, and disclose model when relevant"; "these should show
-- model:effort".
function ModelRole.target(roles: { [string]: string }, role: string, now: string?): string
	local selector = roles[role]
	if type(selector) ~= "string" then
		return role
	end
	local model, level = ModelRole.split(selector)
	if now ~= nil and model == now and level == nil then
		return role
	end
	return role .. " · " .. ModelRole.runs(selector)
end

return ModelRole
