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
	local transcript = nil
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
					local text = if pane_of[argv[i]] == 9 and transcript then transcript else LINE
					result.stdout ..= string.format("%d %d %s\n", #text, version, argv[i])
				end
			end
		elseif argv[1] == "/usr/bin/tail" then
			result.stdout = if pane_of[argv[5]] == 9 and transcript then transcript else LINE
		elseif argv[1] == "/bin/sh" and pane_of[argv[5]] ~= nil then
			reading = true
			local pane = pane_of[argv[5]]
			table.insert(reads, pane)
			if pane == 9 and transcript then
				local restart = argv[7] ~= "2:9"
				local offset = if restart then 0 else tonumber(argv[6])
				result.stdout = string.format("@@ %d 2:9 %d %d 0\n", #transcript, #transcript, if restart then 1 else 0)
					.. string.sub(transcript, offset + 1)
			elseif pane == 9 and timeouts > 0 then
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

	-- The first read ends just after the prompt. Force a slice boundary
	-- after the first call in the next read, then append before resuming.
	local function call(id)
		return '{"type":"message","id":"m' .. id .. '","message":{"role":"assistant","stopReason":"toolUse","content":'
			.. '[{"type":"toolCall","id":"' .. id .. '","name":"read","arguments":{"path":"a.ts"}}]}}\n'
	end
	transcript = '{"type":"message","id":"p","message":{"role":"user","content":"Read the files"}}\n'
	again()
	local link = host.links()[9]
	local prompt, start = link.facts, link.read.offset
	local first = call("one")
	transcript ..= first .. call("two")
	local line = string.sub(first, 1, -2)
	local resume = nil
	local timer = H.tern.timer
	H.tern.json.decode = function(text)
		if text == line then H.clock += 20 end
		return json.decode(text)
	end
	H.tern.timer = function(ms, fn)
		if ms == 0 then resume = fn else return timer(ms, fn) end
	end
	again()
	H.tern.timer, H.tern.json.decode = timer, json.decode
	check("a partial slice does not advance facts ahead of the cursor",
		resume ~= nil and link.facts == prompt and link.read.offset == start)
	local stamp = link.mtime
	transcript ..= call("three")
	again()
	check("the append reaches the host between slices", stamp ~= link.mtime)
	resume()
	pump()
	local ids = {}
	for _, tool in Transcript.tools(9) or {} do table.insert(ids, tool.id) end
	check("the append continues the snapshot without repeating a call",
		table.concat(ids, " ") == "one two three" and Transcript.work(9).calls == 3 and link.read.offset == #transcript,
		table.concat(ids, " "))
end

return Cases
