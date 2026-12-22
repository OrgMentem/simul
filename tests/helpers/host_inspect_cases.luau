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
end

return Cases
