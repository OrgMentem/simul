--!strict
-- Pure new-agent role labels and shell commands. A start on a role or a model
-- and a thinking choice go to Simul's omp extension as `SIMUL_START_MODEL`
-- and `SIMUL_START_THINKING` (omp/FEED.md §9.1), which sets them in a new
-- session only, not as `--model` and `--thinking`: `--model` also runs the
-- session's `default` role on that model (omp 19.2.1), so Ctrl+P could not
-- reach your config's `default`, and Tern runs a pane's command again with
-- `--resume` after a restart, which with either flag put the session back on
-- its first model and level (probed 2026-11-28).
local simul = require("./simul")
local require = require("./once")(function(path: string): any return (require(path)) end)

local StartOptions = {}

-- `model` is an omp role's name (`slow`) or a model selector; nil or
-- `default` is omp's own.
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

-- Skip the YAML preamble before deciding whether the root is a flow map.
local function flow_map(config: string): boolean
	for line in string.gmatch(config, "[^\r\n]+") do
		local first = string.match(line, "^%s*(%S)")
		if first == nil or first == "#" or first == "%" then continue end
		if string.match(line, "^%-%-%-%f[%s%z]") then
			first = string.match(line, "^%-%-%-%s*(%S)")
			if first == nil or first == "#" then continue end
		end
		return first == "{"
	end
	return false
end

-- The link exists. Check disabledExtensions before relying on the feed.
function StartOptions.disabled(config: string, decode: (string) -> any): boolean
	local name = "extension-module:simul-feed"
	if not string.find(config, name, 1, true) then return false end
	if flow_map(config) then
		local ok, parsed = pcall(decode, config)
		if ok and type(parsed) == "table" then
			return type(parsed.disabledExtensions) == "table" and table.find(parsed.disabledExtensions, name) ~= nil
		end
		-- The block reader cannot resolve a non-JSON flow map. Prefer flags
		-- when the map could disable the feed rather than lose the choices.
		return string.find(config, "disabledExtensions", 1, true) ~= nil
			and string.find(config, "extension%-module:simul%-feed%f[%s,'\"%]]") ~= nil
	end
	return require("./omp_keys").list_has(config, "disabledExtensions", name)
end

-- The role or model and the level that a start sets; nil where omp's own stands.
function StartOptions.choice(options: Options): (string?, string?)
	local role, thinking = options.model, options.thinking
	return if role ~= "" and role ~= "default" then role else nil, if thinking ~= "" and thinking ~= "auto" then thinking else nil
end

-- `flags`: new omps do not load Simul's extension (its feed is optional), so
-- the start passes omp's own `--model` and `--thinking`, with the faults
-- above, rather than lose the choice.
function StartOptions.command(options: Options?, overlay_path: string?, flags: boolean?): string
	if options == nil then
		return "omp"
	end
	local before: { string } = {}
	local after: { string } = {}
	local role, thinking = StartOptions.choice(options)
	if role ~= nil then
		if flags then
			table.insert(after, "--model " .. simul.shell_quote(role))
		else
			table.insert(before, "SIMUL_START_MODEL=" .. simul.shell_quote(role))
		end
	end
	if thinking ~= nil then
		if flags then
			table.insert(after, "--thinking " .. simul.shell_quote(thinking))
		else
			table.insert(before, "SIMUL_START_THINKING=" .. simul.shell_quote(thinking))
		end
	end
	table.insert(before, "omp")
	table.move(after, 1, #after, #before + 1, before)
	local command = table.concat(before, " ")
	if options.worktree ~= nil then
		assert(overlay_path ~= nil and overlay_path ~= "", "worktree start needs a config overlay")
		command ..= " --config " .. simul.shell_quote(overlay_path :: string)
	end
	return command
end

return StartOptions
