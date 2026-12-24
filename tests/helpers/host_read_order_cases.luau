--!nonstrict
-- After a reload every transcript is read again, one at a time. The one an
-- open card waits for goes first (user, 2026-12-23: cards in Needs you with a
-- spinner and no text), and cannot keep the reader from the others.
local H = require("./focus_runtime")
local json = require("./json")
local Cases = {}

local function check(name, ok, detail)
	assert(ok, name .. (if detail then ": " .. detail else ""))
	print("ok host read order: " .. name)
end

local LINE = '{"type":"message","id":"a","message":{"role":"assistant","stopReason":"stop","content":"Done."}}\n'

function Cases.run()
	local now = 1793840200
	H.time = function() return now end
	H.tern.on = function() end
	H.tern.json.decode = json.decode
	H.values.tern = "/opt/tern"
	local Transcript = require("../../lib/transcript")
	local panes, listed, path_of, pane_of = { 5, 6, 7, 9 }, {}, {}, {}
	for _, pane in panes do
		local path = string.format("/s/%d.jsonl", pane)
		path_of[pane], pane_of[path] = path, pane
		table.insert(listed, string.format('{"pane":%d,"omp_session_file":%s}', pane, json.quote(path)))
	end
	H.tern.pane = { list = function()
		local out = {}
		for _, pane in panes do table.insert(out, { pane = pane, title = "omp" }) end
		return out
	end }
	local host = nil
	local version, reads, timeouts, changes = 1, {}, 0, 0
	-- Processes answer in `pump`: the transcript reads after all the others.
	local quick, slow = {}, {}
	local function pump()
		while #quick + #slow > 0 do
			local answer = table.remove(if #quick > 0 then quick else slow, 1)
			answer()
		end
	end
	H.tern.process.run = function(argv, _opts, callback)
		local result = { status = 0, stdout = "", stderr = "" }
		local reading = false
		if argv[2] == "inspect" then
			result.stdout = '{"panes":[' .. table.concat(listed, ",") .. "]}"
		elseif argv[1] == "/usr/bin/stat" then
			for i = 5, #argv do
				if pane_of[argv[i]] ~= nil then
					result.stdout ..= string.format("%d %d %s\n", #LINE, version, argv[i])
				end
			end
		elseif argv[1] == "/usr/bin/tail" then
			result.stdout = LINE
		elseif argv[1] == "/bin/sh" and pane_of[argv[5]] ~= nil then
			reading = true
			local pane = pane_of[argv[5]]
			table.insert(reads, pane)
			if pane == 9 and timeouts > 0 then
				timeouts -= 1
				result = { status = -1, stdout = "", stderr = "", timed_out = true }
			else
				if pane == 9 and changes > 0 then
					-- omp wrote to the file while it was read.
					changes -= 1
					host.links()[9].mtime = "changed" .. changes
				end
				result.stdout = string.format("@@ %d 1:%d %d 1 0\n", #LINE, pane, #LINE) .. LINE
			end
		end
		if callback then
			table.insert(if reading then slow else quick, function() callback(result, H.cx) end)
		end
	end
	Transcript.wait_for(900, 9)
	host = require("../../host")
	pump()
	check("the windows can tell the daemon's panes", table.concat(H.values.daemon_panes_v1.panes, " ") == "5 6 7 9")
	local function again()
		reads = {}
		version += 1
		now += 70
		H.clock += 70000
		host.tick()
		pump()
		return table.concat(reads, " ")
	end
	again() -- links the panes to their transcripts
	again()
	check("the open card's transcript is read first after a load", table.concat(reads, " ") == "9 5 6 7", table.concat(reads, " "))
	check("and gives the card its message", Transcript.full_final_text(9) == "Done.")

	Transcript.wait_for(900, nil)
	local order = again()
	check("with no card waiting the oldest read goes first", order == "5 6 7 9", order)

	Transcript.wait_for(900, 9)
	changes = 2
	order = again()
	check("a file that changes during its reads takes turns with the others", order == "9 5 9 6 9 7" , order)

	timeouts = 1
	order = again()
	check("a read that timed out leaves the reader to the others", order == "9 5 6 7", order)
	now += 3
	H.clock += 3000
	reads = {}
	host.tick()
	pump()
	check("and is read again once its retry is due", reads[1] == 9, table.concat(reads, " "))
end

return Cases
