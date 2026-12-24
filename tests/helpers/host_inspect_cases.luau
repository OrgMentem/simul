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
	local looks = {}
	local listing = nil
	local inspected = "{}"
	local hold, held = false, nil
	local run = H.tern.process.run
	H.tern.process.run = function(argv, opts, callback)
		if argv[2] == "inspect" then
			table.insert(looks, argv)
			local function answer() callback({ status = 0, stdout = inspected, stderr = "" }, H.cx) end
			if hold then held = answer else answer() end
		elseif listing ~= nil and argv[1] == "/bin/sh" and string.find(argv[3], "ls -t", 1, true) then
			if listing == "spawn" then error("cannot spawn") end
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
	H.tern.pane.list = function() return { { pane = 5, title = "omp" }, { pane = 6, title = "omp" } } end
	inspected = '{"panes":[{"pane":6,"omp_session_file":"' .. path .. '"}]}'
	listing = { status = 1, stdout = "", stderr = "ls: busy" }
	H.clock += 11000
	host.tick()
	check("a failed listing keeps no match to a transcript another pane has exactly",
		host.links()[5] == nil and host.links()[6] ~= nil and host.links()[6].via == "exact" and host.links()[6].path == path)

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
		if argv[1] == "/bin/sh" and string.find(argv[3], "inspect --window", 1, true) then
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
		if argv[1] == "/bin/sh" and string.find(argv[3], "inspect --window", 1, true) then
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
end

return Cases
