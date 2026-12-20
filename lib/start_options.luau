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

local StartOptions = {}

-- Tern keeps the whole launch command and appends its own --resume or
-- --fork. Mark only our plain past-session launches so the host can drop
-- the initial selector without touching shell launches or other wrappers.
local RESUME = "SIMUL_RESUME=1 omp --resume "

function StartOptions.resume(file: string): string
	return RESUME .. simul.shell_quote(file)
end

function StartOptions.reopen(ev: { agent: string, command: string }): string?
	if ev.agent == "omp" and string.sub(ev.command, 1, #RESUME) == RESUME then
		return "omp"
	end
	return nil
end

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

-- `flags`: new omps do not load Simul's extension (its feed is optional), so
-- the start passes omp's own `--model` and `--thinking`, with the faults
-- above, rather than lose the choice.
function StartOptions.command(options: Options?, overlay_path: string?, flags: boolean?): string
	if options == nil then
		return "omp"
	end
	local before: { string } = {}
	local after: { string } = {}
	local thinking = options.thinking
	local role = options.model
	if role ~= nil and role ~= "" and role ~= "default" then
		if flags then
			table.insert(after, "--model " .. simul.shell_quote(role))
		else
			table.insert(before, "SIMUL_START_MODEL=" .. simul.shell_quote(role))
		end
	end
	if thinking ~= nil and thinking ~= "auto" and thinking ~= "" then
		if flags then
			table.insert(after, "--thinking " .. simul.shell_quote(thinking))
		else
			table.insert(before, "SIMUL_START_THINKING=" .. simul.shell_quote(thinking))
		end
	end
	table.insert(before, "omp")
	table.move(after, 1, #after, #before + 1, before)
	local command = table.concat(before, " ")
	if options.worktree == true then
		assert(overlay_path ~= nil and overlay_path ~= "", "worktree start needs a config overlay")
		command ..= " --config " .. simul.shell_quote(overlay_path :: string)
	end
	return command
end

return StartOptions
