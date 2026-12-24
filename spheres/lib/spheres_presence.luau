--!nonstrict
-- Spheres advertises its versioned block on the daemon, even when no Mac
-- window is open. Ask that host's plugin list, not a window's route handler.
local require = require("./once")(function(path: string): any return (require(path)) end)
local BLOCK = string.sub(require("./spheres_view_kind"), #"spheres." + 1)
local UNAVAILABLE = "Spheres is unavailable on this host"
local Ready = {}

local function plugins(api, done)
	local found, cli = pcall(require("./inspect").cli, api)
	if not found then return done(nil) end
	local ok = pcall(api.process.run, { cli or "tern", "plugin", "list", "--json" }, { timeout_ms = 2000 }, function(res)
		if res.status ~= 0 then return done(nil) end
		local parsed, list = pcall(api.json.decode, res.stdout)
		done(if parsed and type(list) == "table" and type(list.plugins) == "table" then list.plugins else nil)
	end)
	if not ok then done(nil) end
end

function Ready.controller(api, done)
	plugins(api, function(list)
		if not list then return done(nil, "Cannot check which plugin is installed on this host") end
		for _, item in list do
			if type(item) == "table" and item.id == "simul" then
				if item.status ~= "ready" or item.host ~= true then return done(nil, "Simul is unavailable on this host") end
				return done("Simul")
			end
		end
		done("Spheres")
	end)
end

local function version_of(text)
	local a, b, c = string.match(type(text) == "string" and text or "", "^(%d+)%.(%d+)%.(%d+)$")
	return if a then { tonumber(a), tonumber(b), tonumber(c) } else nil
end

-- Whether version `a` is below `b`. An unreadable `a` counts as older.
local function older(a, b)
	local x, y = version_of(a), version_of(b)
	if not y then return false end
	if not x then return true end
	for i = 1, 3 do
		if x[i] ~= y[i] then return x[i] < y[i] end
	end
	return false
end

-- The version of the Spheres folder that ships in this plugin's folder, or nil
-- (Spheres itself has no such folder).
local function bundled_version(api)
	local ok, text = pcall(function() return api.fs.read(api.plugin.dir .. "/spheres/plugin.toml", 65536) end)
	return if ok and type(text) == "string" then string.match(text, '\nversion%s*=%s*"([^"\n]+)"') else nil
end

-- done(status, item): item is Spheres' entry in the plugin list, if any. A
-- Spheres without the block that is newer than this Simul's own copy needs a
-- newer Simul, not an older Spheres: "Update Simul".
local function scan(api, done)
	plugins(api, function(list)
		if not list then return done(UNAVAILABLE) end
		for _, item in list do
			if type(item) == "table" and item.id == "spheres" then
				if item.status ~= "ready" or item.host ~= true or type(item.blocks) ~= "table" then
					done(UNAVAILABLE, item)
					return
				end
				for _, block in item.blocks do
					if type(block) == "table" and block.id == BLOCK then done("ready", item); return end
				end
				local bundled = bundled_version(api)
				done(if bundled and older(bundled, item.version) then "Update Simul" else "Update Spheres", item)
				return
			end
		end
		done("Install Spheres")
	end)
end

-- Every caller gets exactly one reply; callers that may go stale guard their own reply.
function Ready.check(api, done)
	scan(api, function(status) done(status) end)
end

local function last_line(text)
	local line
	for each in string.gmatch(text or "", "[^\n]+") do line = each end
	return line
end

-- What an install needs, or why it cannot run: done(nil, cli, source) or
-- done(reason). A linked Spheres belongs to its own folder: left alone.
local function locate(api, done)
	local found, cli = pcall(require("./inspect").cli, api)
	local source = api.plugin.dir .. "/spheres"
	if not found then return done("Cannot find the Tern command") end
	if not api.fs.exists(source .. "/plugin.toml") then return done("This Simul has no Spheres folder") end
	cli = cli or "tern"
	local ok = pcall(api.process.run, { cli, "plugin", "dir" }, { timeout_ms = 2000 }, function(res)
		local dir = res.status == 0 and last_line(res.stdout)
		if not dir then return done("Cannot find Tern's plugin folder") end
		if api.fs.exists(dir .. "/spheres.path") then return done("Spheres is linked: update its folder") end
		done(nil, cli, source)
	end)
	if not ok then done("Cannot ask Tern for its plugin folder") end
end

local function run_install(api, cli, source, done)
	local started = pcall(api.process.run, { cli, "plugin", "install", source, "--force" }, { timeout_ms = 30000 }, function(run)
		if run.status ~= 0 then return done(last_line(run.stderr) or "The install failed") end
		done(nil)
	end)
	if not started then done("Cannot start the install") end
end

-- Install the Spheres folder that ships in this Simul's folder, replacing an
-- older installed copy. done(nil) after the install, else done(reason). A
-- finished install reloads every plugin, this one included, so done may never
-- come. Callers offer it only for "Install Spheres" and "Update Spheres", so
-- it never replaces a newer Spheres.
function Ready.install(api, done)
	locate(api, function(err, cli, source)
		if err then return done(err) end
		run_install(api, cli, source, done)
	end)
end

-- One automatic repair at a time in this VM.
local repairing = false

-- Ready.check, and a repair that asks nothing: an absent Spheres, or an
-- installed one that is older than the Spheres in this Simul's folder and
-- lacks the block, gets that folder. Only once per bundled version: the mark
-- in the plugin's data folder is written once the install can start (not for
-- a linked Spheres), because the install reloads every plugin and a repair
-- that does not take must fall back to the status and its buttons, not loop.
-- A newer or linked Spheres is left alone. `hooks.live()` is asked just
-- before the install, so a caller that has moved on starts none;
-- `hooks.starting()` runs just before it, as the reload may come before any
-- answer. A started repair may never answer: the reload restarts this VM.
function Ready.ensure(api, done, hooks)
	scan(api, function(status, item)
		if status ~= "Install Spheres" and status ~= "Update Spheres" then return done(status) end
		local bundled = bundled_version(api)
		if repairing or not bundled or not api.plugin.data or (item and not older(item.version, bundled)) then return done(status) end
		local mark = api.plugin.data .. "/spheres-repair"
		local read, tried = pcall(api.fs.read, mark, 256)
		if read and tried == bundled then return done(status) end
		repairing = true
		locate(api, function(err, cli, source)
			if err or (hooks and hooks.live and not hooks.live()) or not pcall(api.fs.write, mark, bundled) then
				repairing = false
				return done(status)
			end
			if hooks and hooks.starting then pcall(hooks.starting) end
			run_install(api, cli, source, function(failed)
				repairing = false
				if failed then return done(status) end
				Ready.check(api, done)
			end)
		end)
	end)
end

return Ready
