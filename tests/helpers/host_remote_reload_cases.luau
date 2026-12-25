--!nonstrict
-- The host half starts again while another host is offline: what it stored for
-- that host's pane stands until a window has had time to name the pane.
local H = require("./focus_runtime")
local json = require("./json")
local Net = require("./remote_net")
local Cases = {}

local function check(name, ok, detail)
	assert(ok, name .. (if detail then ": " .. tostring(detail) else ""))
	print("ok host remote reload: " .. name)
end

function Cases.run()
	local now = 1798120000
	H.time = function() return now end
	H.tern.json.decode = json.decode
	H.tern.json.encode = Net.encode
	H.values.tern = "/opt/tern"
	H.values.settings = { classify_model = "off" }
	local hooks = {}
	H.tern.on = function(name, fn) if name == "message" then table.insert(hooks, fn) end end
	H.tern.pane = { list = function() return { { pane = 5, title = "omp" }, { pane = 6, title = "zsh" }, { pane = 8, title = "omp" } } end }
	H.tern.process.run = function(argv, _opts, done)
		local result = { status = 0, stdout = "", stderr = "" }
		if argv[2] == "inspect" then result.stdout = '{"panes":[{"pane":5,"omp_session_file":"/s/2026_local.jsonl"},{"pane":8,"omp_session_file":"/s/2026_worker.jsonl"}]}' end
		if done then done(result, H.cx) end
	end
	H.tern.fs.write = function(path, text) H.files[path] = text end
	H.tern.fs.rename = function(from, to) H.files[to], H.files[from] = H.files[from], nil end
	local Store = require("../../lib/store")
	local Contracts = require("../../lib/contracts")
	local function facts(session)
		return { at = now - 60, turn = "turn-1", turn_at = now - 60, turn_started = now - 90, text = "Done.", omp_session = session, remote = { skew = 0 } }
	end
	Store.set(H.tern, Contracts.TURNS_KEY, { schema = Contracts.SCHEMA, at = now - 60,
		panes = { [tostring(Net.PANE)] = facts(Net.SESSION), ["6"] = facts("other"),
			["8"] = { at = now - 60, turn = "turn-8", omp_session = "worker", text = "Local." } } })
	H.values.cache = { v = 1, at = now - 60, panes = { [tostring(Net.PANE)] = { via = "remote", session = Net.SESSION, at = now - 60 }, ["6"] = { via = "remote", session = "other", at = 1 } } }
	local host = require("../../host")
	local function tick(n)
		for _ = 1, n do
			now += 2
			H.clock += 2000
			host.tick()
		end
	end
	local function stored(pane)
		local ok, value = pcall(Store.get, H.tern, Contracts.TURNS_KEY)
		return if ok and value ~= nil then value.panes[tostring(pane)] else nil
	end
	tick(10)
	check("a remote pane nobody named yet keeps its facts", stored(Net.PANE) ~= nil and stored(Net.PANE).text == "Done.")
	-- A local pane that closes before this run read its transcript: what the
	-- last run stored goes with it (lib/moves.luau, a crew's links).
	check("a local pane is linked and not read yet", host.links()[8] ~= nil and host.links()[8].facts == nil)
	H.tern.pane = { list = function() return { { pane = 5, title = "omp" }, { pane = 6, title = "zsh" } } end }
	tick(1)
	check("a closed local pane leaves its facts to the agent that moved", host.parted()[8] ~= nil and host.parted()[8].facts ~= nil and host.parted()[8].facts.text == "Local.")
	check("and its cache", H.values.cache.panes[tostring(Net.PANE)] ~= nil)
	check("a local pane on another's number gets none", stored(6) == nil and H.values.cache.panes["6"] == nil)
	local function name()
		for _, hook in hooks do
			hook({ data = { op = "remote_sync", host = "dev@server", panes = { [tostring(Net.PANE)] = Net.FILE }, up = false }, window = "main", reply = function() end })
		end
	end
	name()
	tick(4)
	check("a window that names the pane keeps them", stored(Net.PANE) ~= nil and stored(Net.PANE).text == "Done.")
	tick(70)
	check("a pane no window shows loses them", stored(Net.PANE) == nil)
end

return Cases
