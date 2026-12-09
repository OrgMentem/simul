--!nonstrict
-- Serve the shared move controller's durable pane records from the daemon.
local Inventory = require("./inventory")
local Kv = require("./kv")
local Move = require("./folder_move")
local Primary = require("./primary")
local Window = require("./folder_move_window")
local Host = {}

function Host.install(api, busy_editing)
	if api.runtime.os == "windows" then return function() return false end end
	local primary = Primary.new(api)
	primary.protect({ Move.PANES_REPLY, Move.STOP_REPLY, Move.PARKED, Window.FENCE })
	api.process.run({ "/bin/sh", "-c", 'echo "PPID=$PPID"; ps -o pid=,args= -p $PPID' }, { timeout_ms = 5000 }, function(result)
		if result.status == 0 then primary.identify(result.stdout) end
	end)
	local loaded, pending, retry_at, record = false, nil, 0, nil
	local function serve(req, key)
		local function publish(reply)
			if req.token and primary.owns() then Kv.set(api, key, reply) end
		end
		if req.op == "inventory" then
			local rows, gaps = Inventory.panes(api)
			return publish({ token = req.token, ok = #gaps == 0, record = rows })
		end
		local args = { req.op }
		local input
		if req.op ~= "discover" then
			table.insert(args, req.id)
			if req.op == "checkpoint" or req.op == "retire" then table.insert(args, tostring(req.revision)) end
			if req.record then input = api.json.encode(req.record) end
		end
		if req.op == "checkpoint" and req.record.controller ~= "Spheres" then
			return publish({ token = req.token, ok = false, why = "Spheres cannot take over another controller's move" })
		end
		local function finish(result)
			if pending ~= req then return end
			pending = nil
			if not primary.owns() then return end
			local parsed, data = pcall(api.json.decode, result.stdout or "")
			if result.status ~= 0 or not parsed or type(data) ~= "table" then
				retry_at = api.now() + 1000
				return publish({ token = req.token, ok = false, why = (result.stderr or ""):match("^%s*(.-)%s*$") })
			end
			if not data.stale then
				if req.op == "discover" or (req.op == "retry-resume" and type(data.record) == "table" and data.record.id == req.id) then
					record = if type(data.record) == "table" then data.record else nil
					Move.host_fence(record, nil, api, "Spheres")
					loaded = true
				elseif req.op == "checkpoint" then
					record = req.record
					Move.host_fence(record, nil, api, "Spheres")
				elseif req.op == "retire" then
					record = nil
					Move.host_fence(nil, req.id, api, "Spheres")
				end
			end
			publish({ token = req.token, ok = data.stale ~= true, stale = data.stale, record = data.record, revision = data.revision })
		end
		pending = req
		local ok, err = pcall(api.process.run, Move.bun_args(api.plugin.dir .. "/src/move/pane-cli.ts", args),
			{ timeout_ms = 5000, stdin = input }, finish)
		if not ok then finish({ status = -1, stderr = tostring(err) }) end
	end
	local function tick()
		api.timer(200, tick)
		if not primary.tick() then loaded = false; return end
		local active = Move.active_fence()
		local fence = if active and active.controller == "Spheres" then
			{ controller = "Spheres", id = active.id, ready = not busy_editing() } else nil
		if not Kv.equal(api.kv.get(Window.FENCE), fence) then Kv.set(api, Window.FENCE, fence) end
		if pending or api.now() < retry_at then return end
		local req, key = api.kv.get(Move.PANES_REQUEST), Move.PANES_REPLY
		if not loaded then
			if not req or req.op ~= "discover" then req = { op = "discover" } end
		else
			local stop = api.kv.get(Move.STOP_REQUEST)
			local reply = api.kv.get(Move.STOP_REPLY)
			if stop and (not reply or reply.token ~= stop.token) then req, key = stop, Move.STOP_REPLY end
			local before = api.kv.get(key)
			if not req or (before and before.token == req.token) then return end
		end
		serve(req, key)
	end
	api.timer(100, tick)
	return function()
		if not loaded then return "Spheres is checking for a folder move" end
		if Move.active_fence() then return "Wait for the folder move to finish" end
		return nil
	end
end
return Host
