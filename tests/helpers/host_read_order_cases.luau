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
	H.values.settings = { classify_model = "off" }
	local Transcript = require("../../lib/transcript")
	local panes, listed, pane_of = {}, {}, {}
	local function add(pane)
		local path = string.format("/s/%d.jsonl", pane)
		pane_of[path] = pane
		table.insert(panes, pane)
		table.insert(listed, string.format('{"pane":%d,"omp_session_file":%s}', pane, json.quote(path)))
	end
	for _, pane in { 5, 6, 7, 9 } do add(pane) end
	H.tern.pane = { list = function()
		local out = {}
		for _, pane in panes do table.insert(out, { pane = pane, title = "omp" }) end
		return out
	end }
	local host = nil
	local version, reads, timeouts, changes = 1, {}, 0, 0
	local fault, churn, fail_tail, grow, following = nil, 0, false, false, nil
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
			if fail_tail and pane_of[argv[5]] == 9 then error("tail cannot start") end
			result.stdout = if pane_of[argv[5]] == 9 and transcript then transcript else LINE
		elseif argv[1] == "/bin/sh" and pane_of[argv[5]] ~= nil then
			reading = true
			local pane = pane_of[argv[5]]
			table.insert(reads, pane)
			if (pane == 7 or pane == 9) and churn > 0 then
				churn -= 1
				host.links()[pane].mtime = "changed" .. churn
			end
			if pane == 9 and fault ~= nil then
				if fault == "spawn" then error("reader cannot start") end
				result.stdout = fault
			elseif pane == 9 and transcript then
				local restart = argv[7] ~= "2:9"
				local offset = if restart then 0 else tonumber(argv[6])
				if grow then
					grow = false
					host.links()[9].size = tostring(#transcript + 1)
				elseif following == nil then
					following = tonumber(argv[6])
				end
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

	Transcript.wait_for(901, 7)
	churn = 6
	order = again()
	check("two changing open cards cannot starve the other files",
		table.find(reads, 5) <= 2 and table.find(reads, 6) <= 4, order)
	Transcript.wait_for(901, nil)
	fail_tail = true
	order = again()
	check("one tail that cannot start does not block the rest of the look", order == "5 6 7", order)
	fail_tail = false
	for _, text in { "", "@@ gone\n", '@@ 99 1:9 99 1 0\n{"type":', "spawn" } do
		local link = host.links()[9]
		local cursor, facts = link.read, link.facts
		fault = text
		again()
		check("an incomplete read keeps facts and offset together", link.facts == facts and link.read == cursor)
		fault = nil
		now += 3
		H.clock += 3000
		reads = {}
		host.tick()
		pump()
		check("the reader retries the unchanged file", reads[1] == 9 and link.read ~= cursor, table.concat(reads, " "))
	end
	fault = ""
	again()
	for _ = 1, 3 do
		now += 10
		H.clock += 10000
		host.tick()
		pump()
	end
	fault = nil
	reads = {}
	now += 70
	H.clock += 70000
	host.tick()
	pump()
	check("an unchanged unreadable file stops retrying", #reads == 0, table.concat(reads, " "))

	-- The first read ends just after the prompt. Force a slice boundary
	-- after the first call in the next read, then append before resuming.
	local function call(id)
		return '{"type":"message","id":"m' .. id .. '","message":{"role":"assistant","stopReason":"toolUse","content":'
			.. '[{"type":"toolCall","id":"' .. id .. '","name":"read","arguments":{"path":"a.ts"}}]}}\n'
	end
	transcript = '{"type":"message","id":"p","message":{"role":"user","content":"Read the files"}}\n'
	grow = true
	again()
	check("a file that grows during the process makes progress before the next read",
		following == #transcript and host.links()[9].read.offset == #transcript)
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

	-- Fill the classifier, then admit two waiting turns. The older one
	-- has already waited a full request timeout when the first slot opens.
	local Gateway = require("../../lib/gateway")
	local calls, cancelled = {}, {}
	Gateway.ask = function(_body, _path, _version, done)
		table.insert(calls, done)
		return function() cancelled[done] = true end
	end
	H.values.settings = { classify_model = "@smol" }
	table.clear(panes)
	table.clear(listed)
	for i = 1, Gateway.MAX_IN_FLIGHT do add(i + 10) end
	local function tick(seconds)
		now += seconds
		H.clock += seconds * 1000
		host.tick()
		pump()
	end
	tick(5)
	tick(5)
	check("the classifier takes its full complement of turns", #calls == Gateway.MAX_IN_FLIGHT)
	add(40)
	tick(2)
	tick(2)
	add(30)
	tick(require("../../lib/contracts").TIME.classify_omp_s + 1)
	tick(2)
	check("both further turns wait for a slot", #calls == Gateway.MAX_IN_FLIGHT
		and host.links()[30].facts ~= nil and host.links()[40].facts ~= nil)
	calls[1]({ answer = { requests = {} } })
	calls[Gateway.MAX_IN_FLIGHT + 1]({ answer = { requests = {} } })
	check("an overdue turn goes before a newer arrival", host.links()[40].facts.reason ~= nil and host.links()[30].facts.reason == nil)

	local Primary = require("../../lib/primary")
	H.values[Primary.KEY] = { w = "other", at = now, since = now - 90 }
	tick(1)
	local last = calls[#calls]
	last({ answer = { requests = {} } })
	check("loss of the primary role cancels all outstanding calls", cancelled[last] and cancelled[calls[2]]
		and host.links()[30].facts.reason == nil)
end

return Cases
