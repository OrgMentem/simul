--!nonstrict
-- The window checks the current pane's host. It never mounts another block.
local KIND = require("./spheres_view_kind")
local LINK = "tern-simul://spheres-ready/"
local ACT = "spheres-ready"
local Ready = {}
local pending, serial = {}, 0

function Ready.status(types)
	local installed = false
	for _, info in types do
		if info.kind == KIND then return "ready" end
		if info.kind == "spheres.page" or string.match(info.kind, "^spheres%.page%-v%d+$") then installed = true end
	end
	return if installed then "Update Spheres" else "unknown"
end

function Ready.route(api)
	api.route.link(function(link, cx)
		local token = string.match(link.url, "^tern%-simul://spheres%-ready/(%d+%-%d+)$")
		if not token then return nil end
		local pane = cx.session:pane(link.pane)
		if pane and pane.block == "simul.roster" then
			cx.session:event(link.pane, { ev = "action", act = ACT, value = token .. "|" .. Ready.status(cx.session:block_types()) })
		end
		return { handled = true }
	end)
end

local UNAVAILABLE = "Spheres is unavailable on this host"

-- No Ready kind may mean a missing plugin or a failed host load. The daemon's
-- own list, not the Mac client's filesystem, distinguishes the two.
local function diagnose(api, done)
	local cli = api.kv.get("cli")
	local program = if type(cli) == "table" and type(cli.path) == "string" then cli.path else "tern"
	local ok = pcall(api.process.run, { program, "plugin", "list", "--json" }, { timeout_ms = 2000 }, function(res)
		if res.status ~= 0 then done(UNAVAILABLE); return end
		local parsed, list = pcall(api.json.decode, res.stdout)
		if not parsed or type(list) ~= "table" or type(list.plugins) ~= "table" then done(UNAVAILABLE); return end
		for _, item in list.plugins do
			if type(item) == "table" and item.id == "spheres" then done(UNAVAILABLE); return end
		end
		done("Install Spheres")
	end)
	if not ok then done(UNAVAILABLE) end
end

function Ready.check(api, cx, window, done)
	serial += 1
	local pane = cx.pane
	local request = { token = tostring(math.floor(api.now())) .. "-" .. serial, done = done }
	pending[pane] = request
	api.timer(2500, function()
		if pending[pane] ~= request then return end
		pending[pane] = nil
		done(UNAVAILABLE)
	end)
	cx:open(LINK .. request.token, if window ~= nil then { window = if window == "main" then "" else window } else nil)
end

function Ready.event(api, cx, ev)
	if ev.ev ~= "action" or ev.act ~= ACT then return false end
	local request = pending[cx.pane]
	local token, status = string.match(ev.value or "", "^([^|]+)|(.+)$")
	if request and request.token == token and not request.answered
		and (status == "ready" or status == "Update Spheres" or status == "unknown") then
		request.answered = true
		local function finish(result)
			if pending[cx.pane] ~= request then return end
			pending[cx.pane] = nil
			request.done(result)
		end
		if status == "unknown" then diagnose(api, finish) else finish(status) end
	end
	return true
end

return Ready
