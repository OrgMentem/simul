--!strict
-- Pure new-agent role labels and shell commands. A start on a role passes the
-- role's name (`omp --model slow`): omp resolves it, applies its thinking
-- suffix and records the role in the session, which a resolved model id
-- (`--model anthropic/claude-opus-5-5`) does not (omp 18.22.0, 2026-11-17).
local radar = require("../radar")

local StartOptions = {}

-- `model` is an omp role's name (`slow`); nil or `default` is omp's own.
export type Options = { worktree: boolean?, model: string?, thinking: string? }

local LEVELS: { [string]: boolean } = { auto = true, off = true, low = true, medium = true, high = true, xhigh = true, max = true }

local function model_parts(model: string): (string, string?)
	local id, level = string.match(model, "^(.+):([^:]+)$")
	if id ~= nil and level ~= nil and LEVELS[level] then
		return id, level
	end
	return model, nil
end

-- The roles the new-agent form offers: `default` (omp's own model, even when
-- modelRoles.default is set), then the user's Ctrl+P roles in their order
-- (omp's `cycleOrder`, kv `model_cycle`; omp's default order when unread),
-- then omp's `plan` role, each only with a selector.
function StartOptions.roles(record: any, order: { string }?): { string }
	local out = { "default" }
	if type(record) == "table" then
		local names = table.clone(order or require("./model_role").DEFAULT_ORDER)
		table.insert(names, "plan")
		for _, role in names do
			local value = record[role]
			if type(value) == "string" and string.find(value, "%S") ~= nil and table.find(out, role) == nil then
				table.insert(out, role)
			end
		end
	end
	return out
end

function StartOptions.short_name(model: string): string
	local id = model_parts(model)
	local name = string.match(id, "([^/]+)$") or id
	name = string.lower(name)
	name = string.gsub(name, "^anthropic%.", "")
	name = string.gsub(name, "^claude%-", "")
	name = string.gsub(name, "%-%d%d%d%d%d%d%d%d$", "")
	name = string.gsub(name, "(%d)%-(%d)", "%1.%2")
	name = string.gsub(name, "[%s_%-]+", " ")
	return string.match(name, "^%s*(.-)%s*$") or name
end

function StartOptions.command(options: Options?, overlay_path: string?): string
	if options == nil then
		return "omp"
	end
	local command = "omp"
	local thinking = options.thinking
	local role = options.model
	if role ~= nil and role ~= "" and role ~= "default" then
		command ..= " --model " .. radar.shell_quote(role)
	end
	if thinking ~= nil and thinking ~= "auto" and thinking ~= "" then
		command ..= " --thinking " .. radar.shell_quote(thinking)
	end
	if options.worktree == true then
		assert(overlay_path ~= nil and overlay_path ~= "", "worktree start needs a config overlay")
		command ..= " --config " .. radar.shell_quote(overlay_path :: string)
	end
	return command
end

return StartOptions
