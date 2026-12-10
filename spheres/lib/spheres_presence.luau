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

return Ready
