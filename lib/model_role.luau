--!strict
-- Which of omp's model roles a session runs on now. omp records no role for a
-- /switch (its `model_change` says "temporary"), and two roles can name one
-- model with different thinking (the user's `default` is
-- `anthropic/claude-opus-5-5`, his `slow` the same model with `:max`). So the
-- role comes from the session's model and its thinking selector (the feed's
-- `model`, `thinking`), matched against the role selectors (`model_roles`);
-- the role a Ctrl+P named (the feed's `model_role`) breaks a tie. Probed with
-- omp 18.22.0 (2026-11-17): /switch wrote role "temporary" and configured
-- "max", Ctrl+P role "smol" and configured "auto".
--
-- No requires: lib/cold.luau (which lib/contracts.luau requires) uses it.

local ModelRole = {}

-- omp's chat roles that Radar offers, in its cycle order.
ModelRole.CHAT = { "default", "smol", "slow" }

-- omp's thinking selectors, as a role's `:level` suffix or the feed's `thinking`.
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

-- The chat role this session runs on, or nil when the model or thinking is
-- unknown, no role names this model, or the roles that do cannot be told apart.
-- A role with a level matches only that level; a role without one matches any.
function ModelRole.current(roles: { [string]: string }?, model: string?, thinking: string?, hint: string?): string?
	if roles == nil or model == nil or thinking == nil then
		return nil
	end
	local exact: { string } = {}
	local bare: { string } = {}
	for _, role in ModelRole.CHAT do
		local selector = roles[role]
		if type(selector) ~= "string" then
			continue
		end
		local base, level = ModelRole.split(selector)
		if base ~= model then
			continue
		end
		if level == nil then
			table.insert(bare, role)
		elseif level == thinking then
			table.insert(exact, role)
		end
	end
	for _, list in { exact, bare } do
		if #list == 1 then
			return list[1]
		elseif #list > 1 then
			return if hint ~= nil and table.find(list, hint) ~= nil then hint else nil
		end
	end
	return nil
end

-- What the context line shows for the session's model (user, 2026-11-17:
-- "show the role on the card next to the model"): the model without its
-- provider, then its role when ModelRole.current names one
-- (`claude-opus-5-5 · slow`). Nil when the model is unknown.
function ModelRole.label(roles: { [string]: string }?, model: string?, thinking: string?, hint: string?): string?
	if model == nil or model == "" then
		return nil
	end
	local name = string.match(model, "[^/]+$") or model
	local role = ModelRole.current(roles, model, thinking, hint)
	return if role ~= nil then name .. " · " .. role else name
end

return ModelRole
