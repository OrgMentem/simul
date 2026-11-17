--!strict
-- Which of omp's model roles a session runs on, by omp's own rule. omp
-- records the role: each model change appends a `model_change` entry that
-- names it after Ctrl+P or a start on a role (`omp --model slow`), names none
-- for `default`, and says "temporary" after /switch. The feed writer passes
-- on what omp's own reader returns (`getLastModelChangeRole`; FEED.md
-- `model_role`). omp's Ctrl+P cycle then keeps that role while its selector
-- names the session's model, and otherwise takes the first role in its cycle
-- order that does (`getRoleModelCycle`). The thinking level plays no part:
-- Shift+Tab leaves the role as it is. Read from omp 18.22.0 and probed with
-- `omp --model smol` (2026-11-17).
--
-- No requires: lib/cold.luau (which lib/contracts.luau requires) uses it.

local ModelRole = {}

-- omp's chat roles that Radar offers a switch to, in the menu's order.
ModelRole.CHAT = { "default", "smol", "slow" }

-- omp's default `cycleOrder` setting. The user's is the same; Radar does not
-- read the setting.
local CYCLE = { "smol", "default", "slow" }

-- omp's thinking selectors, as a role's `:level` suffix.
local LEVELS = { auto = true, off = true, minimal = true, low = true, medium = true, high = true, xhigh = true, max = true }

-- A selector's model and its thinking level: `a/b:max` is `a/b`, `max`;
-- a suffix that is no level stays part of the model.
function ModelRole.split(selector: string): (string, string?)
	local base, level = string.match(selector, "^(.+):([^:]+)$")
	if base ~= nil and level ~= nil and LEVELS[level] then
		return base, level
	end
	return selector, nil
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

-- The role omp counts this session on: the recorded `role` (the feed's
-- `model_role`) while it names the session's model, else the first role in
-- omp's cycle order that names it. Nil when Radar has not read the roles,
-- the model is unknown, or no role names the model (a /switch to another
-- model).
function ModelRole.current(roles: { [string]: string }?, model: string?, role: string?): string?
	if roles == nil or model == nil then
		return nil
	end
	if role ~= nil and model_of(roles, role, model) == model then
		return role
	end
	for _, each in CYCLE do
		if model_of(roles, each, model) == model then
			return each
		end
	end
	return nil
end

-- omp's Ctrl+P cycle (`getRoleModelCycle`): the roles in its cycle order that
-- have a selector (`default` always), and where the session stands in it —
-- the recorded role while it is in the cycle and names the model, else the
-- first role that names the model, else the first (omp's index 0).
function ModelRole.cycle(roles: { [string]: string }, model: string?, role: string?): ({ string }, number)
	local list: { string } = {}
	for _, each in CYCLE do
		if type(roles[each]) == "string" or each == "default" then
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

-- What the context line shows for the session's model (user, 2026-11-17:
-- "show the role on the card next to the model"): the model without its
-- provider, then its role when ModelRole.current names one
-- (`claude-opus-5-5 · slow`). Nil when the model is unknown.
function ModelRole.label(roles: { [string]: string }?, model: string?, role: string?): string?
	if model == nil or model == "" then
		return nil
	end
	local name = string.match(model, "[^/]+$") or model
	local now_on = ModelRole.current(roles, model, role)
	return if now_on ~= nil then name .. " · " .. now_on else name
end

return ModelRole
