--!nonstrict
-- The host's `tern inspect` look (host.luau run_inspect, lib/inspect.luau). The
-- look sets `inspect_busy` before it starts and clears it in its callback. The
-- kv read that names the Tern CLI raises while another VM rewrites kv.json
-- (tern.d.luau); a raise before the callback left the flag set, and no look
-- ran again until the plugin reloaded. The host's step ran it with no pcall,
-- so the raise ended the tick as well. Then the transcript links (relink), and
-- the looks that a change in the windows' session files asks for (kv
-- `omp_files`).
local H = require("./focus_runtime")
local json = require("./json")
local Cases = {}

local function check(name, ok, detail)
	assert(ok, name .. (if detail then ": " .. detail else ""))
	print("ok host inspect: " .. name)
end

function Cases.run()
	-- The read deadlines use their process-group wrapper on this host.
	H.files["/usr/bin/perl"] = ""
	local now = 1793840200
	H.time = function() return now end
	-- What the host half needs of Tern beyond the fake's: events, the pane list.
	H.tern.on = function() end
	H.tern.pane = { list = function() return {} end }
	-- Tern's decoded tables can have a protected metatable.
	H.tern.json.decode = function(text)
		local value = json.decode(text)
		if type(value) == "table" and type(value.panes) == "table" then
			setmetatable(value.panes, { __metatable = "protected" })
		end
		return value
	end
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
	-- The transcript listing (host.luau relink, NEWEST_SCRIPT) answers
	-- `listing`: a result, or "spawn" for a /bin/sh that cannot start. While
	-- `hold` is set a look does not answer until `held` is called.
	local function script(argv, part)
		local i = if argv[1] == "/usr/bin/perl" then 5 else 1
		return argv[i] == "/bin/sh" and string.find(argv[i + 2], part, 1, true) ~= nil
	end
	local looks = {}
	local listing, timeout = nil, nil
	local inspected = "{}"
	local hold, held = false, nil
	local run = H.tern.process.run
	H.tern.process.run = function(argv, opts, callback)
		if argv[2] == "inspect" then
			table.insert(looks, argv)
			local snapshot = inspected
			local function answer() callback({ status = 0, stdout = snapshot, stderr = "" }, H.cx) end
			if hold then held = answer else answer() end
		elseif listing ~= nil and script(argv, "ls -t") then
			if listing == "spawn" then error("cannot spawn") end
			if listing == "blocked" then
				local Deadline = require("../../lib/deadline")
				if argv[3] == Deadline.WRAPPER then
					timeout = function()
						callback({ status = Deadline.TIMED_OUT, timed_out = false, stdout = "", stderr = "" }, H.cx)
					end
				end
				return
			end
			callback(listing, H.cx)
		else
			run(argv, opts, callback)
		end
	end

	H.values.omp_files = { ["5"] = "/s/a.jsonl" }
	local host = require("../../host")
	host.tick()
	check("a kv read that raises before the look clears the busy flag", host.busy() == false)
	check("and the look did not run", #looks == 0)
	-- INSPECT_MS later (host.luau), a look is due again.
	H.clock += 11000
	host.tick()
	check("the next look runs, with the CLI kv names", #looks == 1 and looks[1][1] == "/opt/tern" and looks[1][3] == "--json", tostring(#looks))
	check("and ends in its callback", host.busy() == false)
	H.clock += 2000
	host.tick()
	check("the session files found at the start ask for no look of their own", #looks == 1, tostring(#looks))
	H.clock += 11000
	host.tick()
	check("and so does the one after", #looks == 2 and host.busy() == false, tostring(#looks))

	-- An omp pane Tern names no transcript for links by its folder's newest
	-- transcript. A listing that fails, times out or cannot start is no proof
	-- that the transcript changed: the pane keeps its link (and what was read
	-- from it), as for a failed look.
	local root = require("../../lib/omp_agent").sessions(H.tern.getenv, H.tern.fs.exists)
	local dir = root .. "/--w-app--"
	H.files[dir] = ""
	H.values.omp = { ["5"] = "/w/app" }
	H.tern.pane.list = function() return { { pane = 5, title = "omp" } } end
	local path = dir .. "/2026-12-01T00-00-00-000Z_a.jsonl"
	listing = { status = 0, stdout = dir .. "\t" .. path .. "\t/w/app\n", stderr = "" }
	H.clock += 11000
	host.tick()
	local linked = host.links()[5]
	check("a listed transcript links its pane", linked ~= nil and linked.via == "cwd" and linked.path == path)
	for _, answer in { { status = 1, stdout = "", stderr = "ls: busy" }, { status = -1, stdout = "", stderr = "", timed_out = true }, "spawn" } do
		listing = answer
		H.clock += 11000
		host.tick()
		check("a listing that " .. (if answer == "spawn" then "cannot start" elseif answer.timed_out then "timed out" else "failed")
			.. " keeps the link", host.links()[5] == linked)
	end
	listing = { status = 0, stdout = "", stderr = "" }
	H.clock += 11000
	host.tick()
	check("a listing that finds no transcript drops it", host.links()[5] == nil)
	-- Tern now names that transcript exactly for another pane while the listing
	-- fails: the transcript is that pane's, and the kept match goes.
	listing = { status = 0, stdout = dir .. "\t" .. path .. "\t/w/app\n", stderr = "" }
	H.clock += 11000
	host.tick()
	check("a listing links the pane again", host.links()[5] ~= nil and host.links()[5].path == path)
	listing = "blocked"
	H.clock += 11000
	host.tick()
	check("a child holding the listing pipe has a group deadline", timeout ~= nil)
	local replacement = dir .. "/2026-12-02T00-00-00-000Z_b.jsonl"
	listing = { status = 0, stdout = dir .. "\t" .. replacement .. "\t/w/app\n", stderr = "" }
	H.clock += 11000
	host.tick()
	timeout()
	check("the deadline releases the queued listing", host.links()[5] ~= nil and host.links()[5].path == replacement)
	path = replacement
	H.tern.pane.list = function() return { { pane = 5, title = "omp" }, { pane = 6, title = "omp" } } end
	inspected = '{"panes":[{"pane":6,"omp_session_file":"' .. path .. '"}]}'
	listing = { status = 1, stdout = "", stderr = "ls: busy" }
	H.clock += 11000
	host.tick()
	check("a failed listing keeps no match to a transcript another pane has exactly",
		host.links()[5] == nil and host.links()[6] ~= nil and host.links()[6].via == "exact" and host.links()[6].path == path)
	do
		local alias = "/tmp/sessions/2026-12-02T00-00-00-000Z_alias.jsonl"
		listing = { status = 0, stdout = dir .. "\t" .. alias .. "\t/w/app\n", stderr = "" }
		H.clock += 11000
		host.tick()
		check("setup: the directory match uses the short path", host.links()[5].path == alias)
		local original = inspected
		inspected = '{"panes":[{"pane":6,"omp_session_file":"/private' .. alias .. '"}]}'
		listing = { status = 1, stdout = "", stderr = "ls: busy" }
		H.tern.runtime.os = "linux"
		H.clock += 11000
		host.tick()
		check("a failed Linux listing keeps the distinct transcript beside the exact path",
			host.links()[5] ~= nil and host.links()[5].path == alias and host.links()[6].path == "/private" .. alias)
		H.tern.runtime.os = "macos"
		H.clock += 11000
		host.tick()
		check("a failed listing cannot keep a short alias of another pane's exact transcript",
			host.links()[5] == nil and host.links()[6].path == "/private" .. alias)
		inspected = "{}"
		H.clock += 11000
		host.tick()
		check("a look without a pane list cannot erase an exact match", host.links()[6].path == "/private" .. alias)
		inspected = original
		H.clock += 11000
		host.tick()
	end

	do
		local Past = require("../../lib/past")
		local Archive = require("../../lib/archive")
		local Deadline = require("../../lib/deadline")
		Archive.set({ { file = path, at = 1, cwd = "/w/app", title = "Running elsewhere" } })
		check("Find excludes an inspected session even with no project history requests",
			#Past.wanted() == 0 and Archive.is_live(path) and #Archive.matches({ "elsewhere" }, 1) == 0)
		local closed = dir .. "/2026-12-03T00-00-00-000Z_closed.jsonl"
		H.values.background = { closed = { "3" }, panes = { ["5"] = { window = "3", file = closed } } }
		local read, background_reads = H.tern.kv.get, 0
		H.tern.kv.get = function(key)
			if key == "background" then background_reads += 1 end
			return read(key)
		end
		for _ = 1, 2 do
			background_reads = 0
			H.clock += 2000
			host.tick()
			check("an idle tick shares one background read with Find",
				background_reads == 1 and Archive.is_live(closed) and Archive.is_live(path), tostring(background_reads))
		end
		H.tern.kv.get = read
		H.values.background = nil
		Archive.set({})

		local alt = root .. "/--w-alt--"
		H.files[alt] = ""
		local previous = H.tern.process.run
		local scans, reads = 0, 0
		local a, b = alt .. "/a.jsonl", alt .. "/b.jsonl"
		Past.set({ ["/w/alt"] = { { file = a, at = 1, title = "Previous" } } })
		Past.want(901, { "/w/app", "/w/alt", "/w/empty" })
		Past.ask(901, { { file = a, at = 1, title = "Previous" }, { file = b, at = 2, title = "Next" } })
		H.tern.process.run = function(argv, opts, callback)
			-- An unwrapped read holds its pipe forever. The wrapper reports
			-- the timeout instead, letting the next read run.
			if table.find(argv, Past.SCRIPT) then
				scans += 1
				if argv[3] ~= Deadline.WRAPPER then return end
				if scans == 1 then
					callback({ status = Deadline.TIMED_OUT, stdout = "", stderr = "" }, H.cx)
					return
				end
				local other = if scans == 2 then "@@@ failed" else '@@@ file 2 ' .. b .. '\n{"type":"title","title":"Recovered"}'
				local out = '@@@ dir ' .. alt .. '\n' .. other .. '\n@@@ dir ' .. dir
					.. '\n@@@ file 3 ' .. dir .. '/c.jsonl\n{"type":"title","title":"Fresh"}\n'
				callback({ status = 0, stdout = out, stderr = "" }, H.cx)
			elseif table.find(argv, Past.SUMMARY_SCRIPT) then
				reads += 1
				if argv[3] ~= Deadline.WRAPPER then return end
				if reads == 1 then
					callback({ status = Deadline.TIMED_OUT, stdout = "", stderr = "" }, H.cx)
				else
					callback({ status = 0, stdout = '@@@ sum ' .. argv[#argv] .. '\nA "text":"Next prompt"\n', stderr = "" }, H.cx)
				end
			else
				previous(argv, opts, callback)
			end
		end
		local function advance(ms)
			H.clock += ms
			host.tick()
		end
		advance(2000)
		advance(2000)
		check("a timed-out scan keeps the previous rows without retrying every tick",
			scans == 1 and Past.all()["/w/alt"][1].title == "Previous" and not Past.covered("/w/alt"))
		local sums = Past.summaries()
		check("a blocked summary costs only that file", reads == 2 and sums[a] == false and sums[b] and sums[b].prompt == "Next prompt")
		advance(11000)
		check("the next scan publishes the readable folder and retains the unreadable one",
			scans == 2 and Past.all()["/w/app"][1].title == "Fresh" and Past.covered("/w/app")
			and Past.all()["/w/alt"][1].title == "Previous" and not Past.covered("/w/alt"))
		check("a requested directory without a session folder still has a history key",
			Past.covered("/w/empty") and #Past.all()["/w/empty"] == 0)
		advance(11000)
		check("consecutive failures increase the delay even after a partial publication", scans == 2)
		advance(11000)
		check("an unchanged request recovers after a failed folder",
			scans == 3 and Past.covered("/w/alt") and Past.all()["/w/alt"][1].title == "Recovered")
		advance(11000)
		check("a complete publication ends retries", scans == 3)
		Past.want(901, nil)
		H.tern.process.run = previous
		H.files[alt] = nil
	end

	-- A tick before the next look is due.
	local function soon()
		H.clock += 2000
		host.tick()
	end
	H.clock += 11000
	host.tick()
	local before = #looks
	H.values.omp_files = { ["5"] = "/s/b.jsonl" }
	soon()
	check("changed session files cause one look at once", #looks == before + 1, tostring(#looks - before))
	soon()
	check("unchanged ones cause none", #looks == before + 1, tostring(#looks - before))
	H.values.omp_files = "not a map"
	soon()
	check("a malformed map causes none", #looks == before + 1, tostring(#looks - before))

	hold = true
	H.clock += 11000
	host.tick()
	local running = #looks
	H.values.omp_files = { ["5"] = "/s/c.jsonl" }
	soon()
	check("a change while a look runs starts no second one beside it", #looks == running and host.busy() == true)
	hold = false
	held()
	soon()
	check("and causes one more look when that one ends", #looks == running + 1, tostring(#looks - running))
	soon()
	check("only one", #looks == running + 1, tostring(#looks - running))

	do
		local ReturnKey = require("../../lib/return_key")
		local Contracts = require("../../lib/contracts")
		local ui = {}
		for _, watch_first in { false, true } do
			local count = #looks
			local file = if watch_first then "/s/watch.jsonl" else "/s/panes.jsonl"
			inspected = '{"clients":[{"kind":"window","window":""}],"panes":[{"pane":6,"omp_session_file":"' .. file .. '"}]}'
			hold = true
			H.clock += 11000
			Contracts.note_size(ui, if watch_first then 44 else 45, 41, H.clock - 1)
			if watch_first then ReturnKey.watch(H.clock) end
			host.tick()
			if not watch_first then ReturnKey.watch(H.clock) end
			check("simultaneous pane and phone looks share one process", #looks == count + 1 and host.busy())
			local finish = held
			if not watch_first then
				H.clock += 500
				ReturnKey.watch(H.clock)
				check("the shared look took this watch", #looks == count + 1)
				H.clock += 1000
				ReturnKey.watch(H.clock)
				check("a slow pane look does not delay the next watch", #looks == count + 2)
				held()
			end
			hold = false
			finish()
			check("the shared answer serves both the pane and Return key",
				not host.busy() and host.links()[6].path == file and not ReturnKey.key_touch(ui))
			if watch_first then
				local list = H.tern.pane.list
				hold = true
				H.clock += 11000
				ReturnKey.watch(H.clock)
				host.tick()
				local shared = #looks
				H.tern.pane.list = function() return { { pane = 5 }, { pane = 6 }, { pane = 7 } } end
				inspected = '{"clients":[{"kind":"window","window":""}],"panes":[{"pane":7,"omp_session_file":"/s/seven.jsonl"}]}'
				soon()
				check("a new pane waits for the shared look", host.busy() and #looks == shared)
				hold = false
				held()
				soon()
				check("the next tick finds the new pane without a session-file report",
					#looks == shared + 1 and host.links()[7] ~= nil and host.links()[7].path == "/s/seven.jsonl")
				H.tern.pane.list = list
			end
		end
		H.clock += 1500
		hold = true
		local count = #looks
		ReturnKey.watch(H.clock)
		check("the next watch starts on time", #looks == count + 1)
		hold = false
		H.values.omp_files = { ["6"] = "/s/new.jsonl" }
		inspected = '{"clients":[{"kind":"remote"}],"panes":[{"pane":6,"omp_session_file":"/s/new.jsonl"}]}'
		soon()
		held()
		check("a new session takes a fresh look despite an older phone look",
			#looks == count + 2 and host.links()[6].path == "/s/new.jsonl" and ReturnKey.key_touch(ui))
		Contracts.note_size(ui, 170, 60, H.clock)
	end

	-- Two open windows: `tern inspect` answers for the first, and one
	-- `inspect --window` for each other. Pane 8 is of a window that closed.
	local two = dir .. "/2026-12-02T00-00-00-000Z_two.jsonl"
	local closed = dir .. "/2026-12-03T00-00-00-000Z_closed.jsonl"
	local clients = '"clients":[{"kind":"window","window":""},{"kind":"window","window":"2"}]'
	inspected = '{' .. clients .. ',"panes":[{"pane":5,"omp_session_file":"' .. path .. '"}]}'
	local second = '{"panes":[{"pane":7,"omp_session_file":"' .. two .. '"}]}'
	local answers = true
	local skipped = nil
	local previous = H.tern.process.run
	H.tern.process.run = function(argv, opts, callback)
		if script(argv, "inspect --window") then
			local asked = table.find(argv, "2", 6) ~= nil
			callback({ status = 0, stdout = if answers and asked then "@@ [2] " .. second .. "\n" else "", stderr = "" }, H.cx)
		elseif opts.stdin ~= nil and string.find(opts.stdin, ".jsonl", 1, true) then
			skipped = opts.stdin
			callback({ status = 0, stdout = "", stderr = "" }, H.cx)
		else
			previous(argv, opts, callback)
		end
	end
	H.tern.pane.list = function() return { { pane = 5, title = "omp" }, { pane = 7, title = "omp" }, { pane = 8, title = "omp" } } end
	listing = { status = 0, stdout = "", stderr = "" }
	H.values.background = { closed = { "3" }, panes = { ["8"] = { window = "3", file = closed, cwd = "/w/app" } } }
	require("../../lib/past").want(900, { "/w/app" })
	H.clock += 11000
	host.tick()
	local other = host.links()[7]
	check("a second window's omp gets its exact link with the first look",
		other ~= nil and other.via == "exact" and other.path == two, if other then other.via else "no link")
	soon()
	check("and neither it nor a closed window's running omp is a past session",
		skipped ~= nil and string.find(skipped, "_two.jsonl", 1, true) ~= nil and string.find(skipped, "_closed.jsonl", 1, true) ~= nil, tostring(skipped))
	answers = false
	H.clock += 11000
	host.tick()
	check("a window that gives no answer keeps its links", host.links()[7] ~= nil and host.links()[7].via == "exact")

	-- Each window reports its own omp panes; an older window half wrote `omp`.
	inspected = '{"clients":[{"kind":"window","window":""},{"kind":"window","window":"2"}],"panes":[]}'
	answers, second = true, '{"panes":[]}'
	H.tern.pane.list = function()
		local out = {}
		for pane = 5, 10 do table.insert(out, { pane = pane, title = "omp" }) end
		return out
	end
	-- One folder per pane, each with its own transcript.
	local lines = {}
	for pane = 5, 11 do
		local folder = root .. "/--w-p" .. pane .. "--"
		H.files[folder] = ""
		table.insert(lines, folder .. "\t" .. folder .. "/2026-12-01T00-00-00-000Z_p" .. pane .. ".jsonl\t/w/p" .. pane)
	end
	listing = { status = 0, stdout = table.concat(lines, "\n") .. "\n", stderr = "" }
	H.values.omp = { ["6"] = "/w/p6" }
	H.values["omp_v1:main"] = { ["5"] = "/w/p5" }
	H.values["omp_v1:2"] = { ["7"] = "/w/p7" }
	-- Window 3 closed: 8 still runs omp there, 9's ended. Window 4 closed and
	-- no look has read it yet: 10 counts; 11's program is gone.
	H.values["omp_v1:3"] = { ["8"] = "/w/p8", ["9"] = "/w/p9" }
	H.values["omp_v1:4"] = { ["10"] = "/w/p10", ["11"] = "/w/p11" }
	H.clock += 11000
	host.tick()
	soon()
	local linked = {}
	for pane in host.links() do table.insert(linked, pane) end
	table.sort(linked)
	check("every window's omp panes link, dead and ended ones not",
		table.concat(linked, ",") == "5,6,7,8,10", table.concat(linked, ","))

	-- The second window closes: its answers go with it.
	second = '{"panes":[{"pane":7,"omp_session_file":"' .. two .. '"}]}'
	H.clock += 11000
	host.tick()
	check("the second window answers again", host.links()[7] ~= nil and host.links()[7].path == two)
	inspected = '{"clients":[{"kind":"window","window":""}],"panes":[]}'
	H.values["omp_v1:2"] = nil
	H.clock += 11000
	host.tick()
	local gone = host.links()[7]
	check("a closed window's last answer links nothing", gone == nil or gone.path ~= two, if gone then gone.path else nil)

	-- A window Tern keeps no sessions for any more (the background look): its
	-- map counts for nothing.
	H.values["omp_v1:2"] = { ["7"] = "/w/p7" }
	H.values.background = { closed = {}, gone = { "2" }, panes = {} }
	soon()
	check("the map of a window that closed for good links nothing", host.links()[7] == nil)
	H.values["omp_v1:2"] = nil

	-- The quick terminal and a window past the ninth report panes too.
	H.tern.pane.list = function()
		local out = {}
		for pane = 5, 13 do table.insert(out, { pane = pane, title = "omp" }) end
		return out
	end
	for pane = 12, 13 do
		local folder = root .. "/--w-p" .. pane .. "--"
		H.files[folder] = ""
		table.insert(lines, folder .. "\t" .. folder .. "/2026-12-01T00-00-00-000Z_p" .. pane .. ".jsonl\t/w/p" .. pane)
	end
	listing = { status = 0, stdout = table.concat(lines, "\n") .. "\n", stderr = "" }
	inspected = '{"clients":[{"kind":"window","window":""},{"kind":"window","window":"12"}],"panes":[]}'
	answers, second = false, '{"panes":[]}'
	H.values["omp_v1:quick"] = { ["12"] = "/w/p12" }
	H.values["omp_v1:12"] = { ["13"] = "/w/p13" }
	H.clock += 11000
	host.tick()
	soon()
	check("the quick terminal's and window 12's omp panes link",
		host.links()[12] ~= nil and host.links()[13] ~= nil, tostring(host.links()[12] ~= nil) .. " " .. tostring(host.links()[13] ~= nil))
	before = #looks
	H.values["omp_files_v1:quick"] = { ["12"] = "/s/q.jsonl" }
	soon()
	check("and a new session file there asks for a look at once", #looks == before + 1, tostring(#looks - before))

	-- Another window answers late: a newer first window's answer stands.
	local clients2 = '"clients":[{"kind":"window","window":""},{"kind":"window","window":"2"}]'
	local old_file, new_file = dir .. "/2026-12-04T00-00-00-000Z_old.jsonl", dir .. "/2026-12-05T00-00-00-000Z_new.jsonl"
	local late = nil
	local run_now = H.tern.process.run
	H.tern.process.run = function(argv, opts, callback)
		if script(argv, "inspect --window") then
			late = function() callback({ status = 0, stdout = '@@ [2] {"panes":[]}\n', stderr = "" }, H.cx) end
		else
			run_now(argv, opts, callback)
		end
	end
	inspected = '{' .. clients2 .. ',"panes":[{"pane":5,"omp_session_file":"' .. old_file .. '"}]}'
	H.clock += 11000
	host.tick()
	inspected = '{' .. clients2 .. ',"panes":[{"pane":5,"omp_session_file":"' .. new_file .. '"},{"pane":6,"omp_session_file":"' .. two .. '"}]}'
	H.clock += 11000
	host.tick()
	late()
	local five, six = host.links()[5], host.links()[6]
	check("a late answer of another window keeps the first window's newer links",
		five ~= nil and five.path == new_file and six ~= nil and six.via == "exact",
		(if five then tostring(five.path) else "no link") .. " " .. (if six then six.via else "no link"))

	-- Let the primary claim settle. A failed first publication must not
	-- suppress an identical answer on the next ordinary look.
	do
		now += 5
		local fail = { cli = true, parked = true, background = true }
		local set = H.tern.kv.set
		H.tern.kv.set = function(key, value)
			if fail[key] then
				fail[key] = nil
				error("kv write failed")
			end
			set(key, value)
		end
		H.values.background = nil
		inspected = '{"clients":[{"kind":"window","window":""}],"sessions":[],"panes":[{"pane":5,"omp_session_file":"' .. new_file .. '"}]}'
		H.tern.process.run = function(argv, opts, callback)
			if script(argv, "inspect --window") then
				callback({ status = 0, stdout = "@@- [2]\n", stderr = "" }, H.cx)
			else
				previous(argv, opts, callback)
			end
		end
		H.clock += 11000
		host.tick()
		check("the first CLI and parked writes failed", not fail.cli and not fail.parked and H.values.cli == nil and H.values.parked == nil)
		soon()
		check("the next tick publishes the unchanged CLI", H.values.cli and H.values.cli.path == "/opt/tern")
		H.clock += 11000
		host.tick()
		check("the next look publishes the same parked pane", H.values.parked and H.values.parked.panes["5"].file == new_file)
		check("the first background write failed", not fail.background and H.values.background == nil)
		H.clock += 301000
		host.tick()
		check("the next background look publishes the same closed window result",
			H.values.background and table.find(H.values.background.gone, "2") ~= nil)

		local reads = { omp = 0, tern = 0 }
		H.tern.kv.get = function(key)
			if reads[key] then reads[key] += 1 end
			return get(key)
		end
		soon()
		check("a quiet primary tick reads the pane report and CLI once", reads.omp == 1 and reads.tern == 1,
			tostring(reads.omp) .. "/" .. tostring(reads.tern))
	end

	-- A pane goes from window 2 to window 3, while window 2 gives
	-- no answer any more: the newer answer counts.
	do
		local third = nil
		local deaf = false
		H.tern.process.run = function(argv, opts, callback)
			if script(argv, "inspect --window") then
				local out = if deaf then "" else '@@ [2] {"panes":[{"pane":7,"omp_session_file":"' .. two .. '"}]}\n'
				if third ~= nil then out ..= "@@ [3] " .. third .. "\n" end
				callback({ status = 0, stdout = out, stderr = "" }, H.cx)
			else
				run_now(argv, opts, callback)
			end
		end
		inspected = '{"clients":[{"kind":"window","window":""},{"kind":"window","window":"2"},{"kind":"window","window":"3"}],"panes":[]}'
		local function look()
			H.clock += 11000
			host.tick()
		end
		look()
		look()
		deaf = true
		local moved = dir .. "/2026-12-06T00-00-00-000Z_moved.jsonl"
		third = '{"panes":[{"pane":7,"omp_session_file":"' .. moved .. '"}]}'
		for _ = 1, 4 do
			look()
			check("a pane that moved between two other windows follows the newer answer", host.links()[7] ~= nil and host.links()[7].path == moved, host.links()[7] and host.links()[7].path)
		end
		deaf = false
		local later = dir .. "/2026-12-07T00-00-00-000Z_later.jsonl"
		third = '{"panes":[{"pane":7,"omp_session_file":"' .. later .. '"}]}'
		look()
		look()
		check("of two answers in one look, the later one counts", host.links()[7].path == later, host.links()[7].path)
		H.tern.process.run = run_now
	end
end

return Cases
