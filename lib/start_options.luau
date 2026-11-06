--!strict
-- Pure new-agent role labels and shell commands. The route resolves a role to
-- its configured model id; only the command removes a thinking suffix.
local radar = require("../radar")

local StartOptions = {}

export type Options = { worktree: boolean?, model: string?, thinking: string? }

local LEVELS: { [string]: boolean } = { auto = true, off = true, low = true, medium = true, high = true, xhigh = true, max = true }

local function model_parts(model: string): (string, string?)
	local id, level = string.match(model, "^(.+):([^:]+)$")
	if id ~= nil and level ~= nil and LEVELS[level] then
		return id, level
	end
	return model, nil
end

-- Default always means omp's own model, even when modelRoles.default is set.
function StartOptions.roles(record: any): { string }
	local out = { "default" }
	if type(record) == "table" then
		for _, role in { "slow", "plan", "smol" } do
			local value = record[role]
			if type(value) == "string" and string.find(value, "%S") ~= nil then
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
	local model = options.model
	if model ~= nil and model ~= "" and model ~= "default" then
		local id, suffix = model_parts(model)
		command ..= " --model " .. radar.shell_quote(id)
		if thinking == nil or thinking == "auto" then
			thinking = suffix
		end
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
