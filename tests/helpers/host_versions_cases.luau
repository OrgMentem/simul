--!nonstrict
-- The host's stored omp versions (host.luau publish_versions) for panes that
-- stop running omp. A stored entry is dropped only when `tern inspect` lists
-- the pane and nothing names it as an omp pane; a failed look, or one that
-- leaves the pane out, keeps what the last run stored.
local H = require("./focus_runtime")
local json = require("./json")
local Cases = {}

local function check(name, ok, detail)
	assert(ok, name .. (if detail then ": " .. detail else ""))
	print("ok host versions: " .. name)
end

local function encode(v: any): string
	if type(v) == "string" then return "\"" .. string.gsub(string.gsub(v, "[\\\"]", "\\%0"), "\n", "\\n") .. "\"" end
	if type(v) ~= "table" then return tostring(v) end
	local out = {}
	if #v > 0 then
		for _, x in v do table.insert(out, encode(x)) end
		return "[" .. table.concat(out, ",") .. "]"
	end
	for k, x in v do table.insert(out, encode(tostring(k)) .. ":" .. encode(x)) end
	table.sort(out)
	return "{" .. table.concat(out, ",") .. "}"
end

function Cases.run()
	H.time = function() return 1000000 + H.clock // 1000 end
	local events = {}
	H.tern.on = function(name, callback) events[name] = callback end
	H.tern.pane = { list = function() return { { pane = 7, title = "x" }, { pane = 8, title = "y" } } end }
	H.tern.json.decode = json.decode
	H.tern.json.encode = encode
	H.tern.fs.write = function(path, text) H.files[path] = text end
	H.values.tern = "/opt/tern"
	H.values.omp_bin = "/opt/omp"
	local root = require("../../lib/omp_agent").sessions(H.tern.getenv, H.tern.fs.exists)
	local session = root .. "/--w-app--/2026-12-01T00-00-00-000Z_a.jsonl"
	-- What `tern inspect` answers: nil for a look that fails.
	local inspected: string? = nil
	-- The version look: it can fail, or give a pane no `tern process` answer.
	local broken, silent, cut = false, false, false
	local hold, held = false, nil
	-- Tern stopped the pane's program: `tern process` answers with none.
	local stopped = false
	local pid = 111
	H.tern.process.run = function(argv, _opts, callback)
		local out, status = "", 0
		if argv[1] == "/bin/ps" then
			out = string.gsub(argv[3], ",", "\n") .. "\n"
		elseif argv[2] == "inspect" then
			if inspected == nil then status = 1 else out = inspected end
		elseif argv[1] == "/bin/sh" and string.find(argv[3], "@@ latest", 1, true) then
			if broken then status = 1 end
			out = "@@ latest omp/19.9.0\n"
			for i = 7, #argv do
				if cut then break end
				out ..= "@@ " .. argv[i] .. if silent then " \n" elseif stopped then ' {"foreground":null,"child":null}\n' else ' {"foreground":{"pid":' .. pid .. ',"name":"19.8.0","argv":["omp"],"cwd":"/w/app"},"child":{"pid":50,"cwd":"/w/app"}}\n'
			end
			if hold then
				held = function() callback({ status = status, stdout = out, stderr = "" }, H.cx) end
				return
			end
		end
		if callback then callback({ status = status, stdout = out, stderr = "" }, H.cx) end
	end
	local Store = require("../../lib/store")
	local C = require("../../lib/contracts")
	Store.set(H.tern, C.TURNS_KEY, { schema = C.SCHEMA, at = 1, panes = { ["17"] = { at = 1, text = "Closed" } } })
	local stored = { pid = 90, version = "19.8.0", argv = { "omp" }, cwd = "/w/app" }
	Store.set(H.tern, "versions", { v = 1, panes = { ["7"] = stored, ["8"] = stored }, at = 1 })
	local host = require("../../host")
	local function look(): any
		for _ = 1, 6 do
			H.clock += 11000
			H.values.versions_request = H.clock
			host.tick()
		end
		return Store.get(H.tern, "versions").panes
	end
	local panes = look()
	check("a failed look keeps the stored versions", panes["7"] ~= nil and panes["8"] ~= nil)
	check("no live turns clears the last closed pane after reload", next(Store.get(H.tern, C.TURNS_KEY).panes) == nil)
	inspected = '{"panes":[]}'
	panes = look()
	check("a look that leaves a pane out keeps its version", panes["7"] ~= nil and panes["8"] ~= nil)
	inspected = '{"panes":[{"pane":8,"program":"claude"}]}'
	panes = look()
	check("a pane listed as another program loses the stored version", panes["8"] == nil and panes["7"] ~= nil)
	inspected = '{"panes":[{"pane":7,"program":"zsh","omp_session_file":"' .. session .. '"}]}'
	silent = true
	panes = look()
	check("no process answer after reload keeps the stored version", panes["7"] ~= nil and panes["7"].pid == 90)
	silent = false
	panes = look()
	check("a live omp is looked at", panes["7"] ~= nil and panes["7"].pid == 111)
	silent = true
	panes = look()
	check("an empty answer for a pane keeps what was known of it", panes["7"] ~= nil and panes["7"].pid == 111, encode(panes))
	silent = false
	-- A window asks while the look fails: a later look answers the request,
	-- though nothing it stores changed.
	local function tick()
		H.clock += 11000
		host.tick()
	end
	local function stored_at(): number
		return Store.get(H.tern, "versions").at
	end
	for _ = 1, 4 do tick() end
	local before = stored_at()
	broken = true
	H.values.versions_request = H.clock
	tick()
	check("a failed look stores nothing", stored_at() == before)
	broken = false
	for _ = 1, 4 do tick() end
	check("and the window's request is answered by the next look", stored_at() > before)
	hold, broken = true, true
	H.values.versions_request = H.clock
	tick()
	events.command_started({ pane = 7 }, H.cx)
	held()
	hold, broken, pid = false, false, 222
	H.clock += 2000
	host.tick()
	check("a late failure does not delay the new command's process check", Store.get(H.tern, "versions").panes["7"].pid == 222)
	hold, pid = true, 333
	H.values.versions_request = H.clock
	tick()
	events.command_started({ pane = 7 }, H.cx)
	held()
	check("a result for the previous command cannot replace the launch", Store.get(H.tern, "versions").panes["7"].pid == 222)
	hold, cut, pid = false, true, 444
	H.clock += 2000
	host.tick()
	check("a missing process line keeps the last launch", Store.get(H.tern, "versions").panes["7"].pid == 222)
	cut = false
	for _ = 1, 3 do tick() end
	check("a missing process line gets a retry without a window request", Store.get(H.tern, "versions").panes["7"].pid == 444)
	-- A routine process look, without a window request to retry it.
	hold, held, pid = true, nil, 456
	events.command_started({ pane = 7 }, H.cx)
	H.clock += 2000
	host.tick()
	local get = H.tern.kv.get
	H.tern.kv.get = function(key)
		if key == "background" then error("pane list busy") end
		return get(key)
	end
	held()
	H.tern.kv.get = get
	check("an unreadable pane list cannot validate a new launch", Store.get(H.tern, "versions").panes["7"].pid == 444)
	hold, pid = false, 457
	for _ = 1, 3 do tick() end
	check("the routine check retries after the pane list recovers", Store.get(H.tern, "versions").panes["7"].pid == 457)
	-- Tern hibernates the pane and wakes it. Its program and session file stay,
	-- and no event comes: the next look at the panes must find both, not the
	-- routine look at every process minutes later.
	local awake = inspected
	inspected, stopped = string.gsub(awake, '"pane":7', '"pane":7,"hibernated":true'), true
	tick()
	check("a pane Tern hibernated has no omp", Store.get(H.tern, "versions").panes["7"] == nil)
	inspected, stopped, pid = awake, false, 458
	tick()
	local woken = Store.get(H.tern, "versions").panes["7"]
	check("the omp of a pane that woke is found at the next look", woken ~= nil and woken.pid == 458)
	-- It sleeps and wakes between two looks: only omp's feed says so.
	local feed = H.tern.getenv("HOME") .. "/.omp/run/simul/a.json"
	local function fed(omp: number)
		local now = H.time()
		H.files[feed] = encode({ schema = 1, writer = "tern-radar-feed", session_id = "a", session_file = session, pid = omp, bound_at = now, updated_at = now,
			heartbeat_s = 60, seq = 1, rev = 1, state = "idle", state_since = now, compacting = false, retrying = false, run = { will_continue = false }, step = { index = 0 },
			tools = {}, tools_full_omitted = true, subagents = {}, turn = { working = false, steers = {} } })
	end
	fed(458)
	tick()
	tick()
	check("setup: the host reads its feed", host.links()[7].feed_value ~= nil)
	pid = 459
	fed(459)
	for _ = 1, 3 do tick() end
	check("an omp that came back between two looks is found by its feed", Store.get(H.tern, "versions").panes["7"].pid == 459)
	H.files[feed] = nil
	-- The lookup of Tern's CLI can fail once.
	pid = 460
	events.command_started({ pane = 7 }, H.cx)
	H.clock += 2000
	local read = H.tern.kv.get
	H.tern.kv.get = function(key)
		if key == "tern" then error("kv.json: read failed") end
		return read(key)
	end
	host.tick()
	H.tern.kv.get = read
	H.clock += 2000
	host.tick()
	check("a look whose CLI lookup failed is still due", Store.get(H.tern, "versions").panes["7"].pid == 460)
	hold, pid = true, 555
	H.values.versions_request = H.clock
	tick()
	inspected = '{"panes":[{"pane":7,"program":"claude"}]}'
	tick()
	held()
	check("a late success cannot restore an omp that quit", Store.get(H.tern, "versions").panes["7"] == nil)
	hold = false
	panes = look()
	check("an omp that quit for another agent in its pane loses its version", panes["7"] == nil, encode(panes))
end

return Cases
