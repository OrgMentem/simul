--!nonstrict
-- Spheres advertises its versioned block on the daemon, even when no Mac
-- window is open. Ask that host's plugin list, not a window's route handler.
local BLOCK = string.sub(require("./spheres_view_kind"), #"spheres." + 1)
local UNAVAILABLE = "Spheres is unavailable on this host"
local Ready = {}
local pending = {}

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

function Ready.check(api, pane, done)
	local request = {}
	pending[pane] = request
	local function finish(status)
		if pending[pane] ~= request then return end
		pending[pane] = nil
		done(status)
	end
	plugins(api, function(list)
		if pending[pane] ~= request then return end
		if not list then return finish(UNAVAILABLE) end
		for _, item in list do
			if type(item) == "table" and item.id == "spheres" then
				if item.status ~= "ready" or item.host ~= true or type(item.blocks) ~= "table" then
					finish(UNAVAILABLE)
					return
				end
				for _, block in item.blocks do
					if type(block) == "table" and block.id == BLOCK then finish("ready"); return end
				end
				finish("Update Spheres")
				return
			end
		end
		finish("Install Spheres")
	end)
end

return Ready
