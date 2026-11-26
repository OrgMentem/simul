--!nonstrict
-- The host's `tern inspect` look (host.luau run_inspect, lib/inspect.luau). The
-- look sets `inspect_busy` before it starts and clears it in its callback. The
-- kv read that names the Tern CLI raises while another VM rewrites kv.json
-- (tern.d.luau); a raise before the callback left the flag set, and no look
-- ran again until the plugin reloaded. The host's step ran it with no pcall,
-- so the raise ended the tick as well.
local H = require("./focus_runtime")
local json = require("./json")
local Cases = {}

local function check(name, ok, detail)
	assert(ok, name .. (if detail then ": " .. detail else ""))
	print("ok host inspect: " .. name)
end

function Cases.run()
	-- What the host half needs of Tern beyond the fake's: events, the pane list.
	H.tern.on = function() end
	H.tern.pane = { list = function() return {} end }
	H.tern.json.decode = json.decode
	-- kv `tern` names the CLI; its first read raises.
	H.values.tern = "/opt/tern"
	local failures = 1
	local get = H.tern.kv.get
	H.tern.kv.get = function(key)
		if key == "tern" and failures > 0 then
			failures -= 1
			error("kv.json: read failed")
		end
		return get(key)
	end
	-- The looks that ran: `tern inspect --json` answers an empty list of panes.
	local looks = {}
	local run = H.tern.process.run
	H.tern.process.run = function(argv, opts, callback)
		if argv[2] == "inspect" then
			table.insert(looks, argv)
			callback({ status = 0, stdout = "{}", stderr = "" }, H.cx)
		else
			run(argv, opts, callback)
		end
	end

	local host = require("../../host")
	host.tick()
	check("a kv read that raises before the look clears the busy flag", host.busy() == false)
	check("and the look did not run", #looks == 0)
	-- INSPECT_MS later (host.luau), a look is due again.
	H.clock += 11000
	host.tick()
	check("the next look runs, with the CLI kv names", #looks == 1 and looks[1][1] == "/opt/tern" and looks[1][3] == "--json", tostring(#looks))
	check("and ends in its callback", host.busy() == false)
	H.clock += 11000
	host.tick()
	check("and so does the one after", #looks == 2 and host.busy() == false, tostring(#looks))
end

return Cases
