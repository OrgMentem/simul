--!nonstrict
-- Spheres advertises its versioned block on the daemon, even when no Mac
-- window is open. Ask that host's plugin list, not a window's route handler.
local BLOCK = string.sub(require("./spheres_view_kind"), #"spheres." + 1)
local UNAVAILABLE = "Spheres is unavailable on this host"
local Ready = {}
local pending = {}

function Ready.check(api, pane, done)
	local request = {}
	pending[pane] = request
	local function finish(status)
		if pending[pane] ~= request then return end
		pending[pane] = nil
		done(status)
	end
	local found, cli = pcall(require("./inspect").cli, api)
	if not found then finish(UNAVAILABLE); return end
	local program = cli or "tern"
	local ok = pcall(api.process.run, { program, "plugin", "list", "--json" }, { timeout_ms = 2000 }, function(res)
		if pending[pane] ~= request then return end
		if res.status ~= 0 then finish(UNAVAILABLE); return end
		local parsed, list = pcall(api.json.decode, res.stdout)
		if not parsed or type(list) ~= "table" or type(list.plugins) ~= "table" then finish(UNAVAILABLE); return end
		for _, item in list.plugins do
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
	if not ok then finish(UNAVAILABLE) end
end

return Ready
