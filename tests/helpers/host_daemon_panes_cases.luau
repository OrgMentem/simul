--!nonstrict
-- The daemon's pane list (lib/daemon_panes.luau): the host half in the session
-- daemon stores it, the one that a window without a daemon runs does not.
local H = require("./focus_runtime")
local Cases = {}

function Cases.host(args: string)
	local now = 1793840200
	H.time = function() return now end
	H.tern.on = function() end
	H.tern.pane = { list = function() return { { pane = 9, title = "omp" }, { pane = 5, title = "zsh" } } end }
	local probes = 0
	H.tern.process.run = function(argv, _opts, callback)
		if argv[3] ~= nil and string.find(argv[3], "PPID", 1, true) then
			probes += 1
			-- The first probe times out, as on a busy Mac.
			if probes == 1 then return callback({ status = -1, stdout = "", stderr = "", timed_out = true }, H.cx) end
			callback({ status = 0, stdout = "PPID=42\n 42 /Applications/Tern.app/Contents/MacOS/tern" .. args .. "\n", stderr = "" }, H.cx)
		end
	end
	local host = require("../../host")
	for _ = 1, 16 do
		host.tick()
		now += 5
		H.clock += 5000
	end
	return H.values.daemon_panes_v1
end

function Cases.run()
	local stored = Cases.host(" daemon")
	assert(stored ~= nil and table.concat(stored.panes, " ") == "5 9", "the daemon's host half stores its panes")
	print("ok host daemon panes: the daemon's host half stores its panes")
end

return Cases
