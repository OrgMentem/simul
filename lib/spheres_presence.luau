--!nonstrict
-- Spheres advertises its versioned block on the daemon, even when no Mac
-- window is open. Ask that host's plugin list, not a window's route handler.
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

-- Every caller gets exactly one reply; callers that may go stale guard their own reply.
function Ready.check(api, done)
	plugins(api, function(list)
		if not list then return done(UNAVAILABLE) end
		for _, item in list do
			if type(item) == "table" and item.id == "spheres" then
				if item.status ~= "ready" or item.host ~= true or type(item.blocks) ~= "table" then
					done(UNAVAILABLE)
					return
				end
				for _, block in item.blocks do
					if type(block) == "table" and block.id == BLOCK then done("ready"); return end
				end
				done("Update Spheres")
				return
			end
		end
		done("Install Spheres")
	end)
end

local function last_line(text)
	local line
	for each in string.gmatch(text or "", "[^\n]+") do line = each end
	return line
end

-- Install the Spheres folder that ships in this Simul's folder, replacing an
-- older installed copy. A linked Spheres belongs to its own folder, so it is
-- left alone. done(nil) after the install, else done(reason). A finished
-- install reloads every plugin, this one included, so done may never come.
function Ready.install(api, done)
	local found, cli = pcall(require("./inspect").cli, api)
	local source = api.plugin.dir .. "/spheres"
	if not found then return done("Cannot find the Tern command") end
	if not api.fs.exists(source .. "/plugin.toml") then return done("This Simul has no Spheres folder") end
	cli = cli or "tern"
	local ok = pcall(api.process.run, { cli, "plugin", "dir" }, { timeout_ms = 2000 }, function(res)
		local dir = res.status == 0 and last_line(res.stdout)
		if not dir then return done("Cannot find Tern's plugin folder") end
		if api.fs.exists(dir .. "/spheres.path") then return done("Spheres is linked: update its folder") end
		local started = pcall(api.process.run, { cli, "plugin", "install", source, "--force" }, { timeout_ms = 30000 }, function(run)
			if run.status ~= 0 then return done(last_line(run.stderr) or "The install failed") end
			done(nil)
		end)
		if not started then done("Cannot start the install") end
	end)
	if not ok then done("Cannot ask Tern for its plugin folder") end
end

return Ready
