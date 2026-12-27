--!nonstrict
-- Kit's own command, `bin/simul kit …`: how the page and a new project's start run it.
local Move = require("./folder_move")
local Cli = {}

function Cli.argv(api, args)
	local dir = api.plugin.dir
	if api.plugin.id == "simul" then
		local argv = { "kit" }
		for _, arg in args do table.insert(argv, arg) end
		return Move.bun_args(dir .. "/bin/simul", argv)
	end
	return Move.bun_args(dir .. "/src/kit/read-cli.ts", args)
end

function Cli.env(api)
	local home = api.getenv("SIMUL_KIT_FIXTURE_HOME")
	local config = api.getenv("TERN_CONFIG_DIR")
	return if home and config and config:find("/tmp/tern-sandbox/", 1, true) then {
		HOME = home, XDG_CONFIG_HOME = home .. "/cfg", XDG_STATE_HOME = home .. "/state", PI_CODING_AGENT_DIR = home .. "/agent",
		XDG_CACHE_HOME = home .. "/cache", XDG_DATA_HOME = home .. "/data",
	} else nil
end

-- An ID for a change that one call plans and writes: known before the call.
function Cli.operation_id()
	local function hex() return string.format("%04x", math.random(0, 0xffff)) end
	return hex() .. hex() .. "-" .. hex() .. "-" .. hex() .. "-" .. hex() .. "-" .. hex() .. hex() .. hex()
end

Cli.PROJECT_MS = 20000

-- Adds the bundles `change.use` to the entry of a new project's empty folder in the spheres file, and takes
-- `change.stop` off it: one change, which Kit's Recent changes shows and Undo takes back. Kit keeps the
-- other bundles of an old entry. `done(ok, why, cx)` when the process ends. False and why when it did not start.
function Cli.new_project(api, folder, change, done)
	local json = api.json
	-- An empty Lua table has no list form in JSON.
	local function list(paths) return if #paths > 0 then json.encode(paths) else "[]" end
	local input = '{"op":"attach-bundle","newProject":true,"inProjects":' .. json.encode({ folder })
		.. ',"destinations":' .. list(change.use) .. ',"without":' .. list(change.stop) .. "}"
	local started, err = pcall(api.process.run, Cli.argv(api, { "plan", "-", "--direct=" .. Cli.operation_id(), "--yes", "--json", "--view" }),
		{ timeout_ms = Cli.PROJECT_MS, env = Cli.env(api), stdin = input }, function(res, cx)
			local ok, raw = pcall(json.decode, res.stdout or "")
			if ok and type(raw) == "table" and raw.phase == "done" and raw.refused == nil then done(true, nil, cx); return end
			local why = if ok and type(raw) == "table" then raw.refused else nil
			if type(why) ~= "string" then
				why = if res.timed_out then string.format("no answer in %d s", Cli.PROJECT_MS // 1000)
					elseif ok and type(raw) == "table" and raw.phase then "the bundles need a review on its page"
					else string.match(res.stderr or "", "[^\r\n]+") or "exit " .. tostring(res.status)
			end
			done(false, "Kit: " .. string.sub(why, 1, 240), cx)
		end)
	if not started then return false, "cannot run /bin/sh: " .. tostring(err) end
	return true, nil
end

return Cli
