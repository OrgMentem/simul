--!nonstrict
-- Two hosts in memory for the remote feed's tests: `net.there` is the other
-- host's Tern, `net.here` this machine's, and `net.cx` a window whose
-- `hosts:send` reaches both. Answers wait in a queue until `net.pump`.
local json = require("./json")
local Net = {}

function Net.encode(v)
	if v == json.null then return "null" end
	if type(v) == "string" then return json.quote(v) end
	if type(v) ~= "table" then
		return if type(v) == "number" and v % 1 ~= 0 then string.format("%.3f", v) else tostring(v)
	end
	local out = {}
	if #v > 0 or next(v) == nil then
		for _, item in v do table.insert(out, Net.encode(item)) end
		return "[" .. table.concat(out, ",") .. "]"
	end
	for k, item in v do table.insert(out, json.quote(tostring(k)) .. ":" .. Net.encode(item)) end
	return "{" .. table.concat(out, ",") .. "}"
end

local SESSION = "00000000-0000-7000-8000-00000000000a"
Net.SESSION = SESSION
Net.FILE = "/home/dev/.omp/agent/sessions/-tmp/2026-01-01T00-00-00-000Z_" .. SESSION .. ".jsonl"
Net.PANE = 4573968533028866

-- A feed the validator takes; `edit` changes it.
function Net.feed(now, edit)
	local value = {
		schema = 1, writer = "tern-radar-feed", session_id = SESSION, session_file = Net.FILE, pane = 7,
		cwd = "/tmp", pid = 42, omp_version = "19.8.14", bound_at = now - 100, heartbeat_s = 60, updated_at = now,
		seq = 5, rev = 3, changed_at = now, state = "idle", state_since = now - 5, compacting = false, retrying = false,
		run = { started_at = now - 60, will_continue = false }, step = { index = 2, started_at = now - 20 },
		turn = { started_at = now - 60, working = false, prompt = "Read the logs on the server", hands = {}, steers = {}, answers = {},
			items = {}, items_omitted = 0, items_whole = true,
			last = { id = "turn-1", at = now - 5, stop = "stop", text = "Done.", final_tail = "Done.", final_chars = 5 } },
		tools = {}, tools_full_omitted = false, subagents = {},
		sends = { { fp = "27:abc123", at = now - 60, state = "taken", done_at = now - 59, via = "message" } },
	}
	if edit ~= nil then edit(value) end
	return value
end

function Net.new()
	local net = { files = {}, opts = {}, processes = {}, sent = {}, down = false, missing = false, skew = 0, clock = 0, queue = {}, hooks = {} }
	local function copy(v)
		if type(v) ~= "table" or v == json.null then return v end
		local out = {}
		for k, item in v do out[k] = copy(item) end
		return out
	end
	local function api(side)
		net.hooks[side] = {}
		return {
			getenv = function(name) return if name == "HOME" then "/home/dev" else nil end,
			now = function() return net.clock end,
			runtime = { os = if side == "there" then "linux" else "macos" },
			plugin = { dir = "/plugin" },
			kv = { get = function() return nil end },
			json = { decode = json.decode, encode = Net.encode, array = function(v) return v end },
			fs = { read = function(path, limit)
				assert(side == "there", "this machine opened a file for a remote pane: " .. path)
				local text = net.files[path]
				if text == nil or #text > limit then error("no file") end
				return text
			end, exists = function(path)
				assert(side == "there", "this machine looked for a file of a remote pane: " .. path)
				return net.files[path] ~= nil
			end },
			process = { run = function(argv, opts, done)
				assert(side == "there", "this machine ran a process for a remote pane: " .. table.concat(argv, " "))
				table.insert(net.processes, argv)
				net.opts[argv] = opts
				table.insert(net.queue, function() done(net.process(argv)) end)
			end },
			on = function(name, fn) if name == "message" then table.insert(net.hooks[side], fn) end end,
			timer = function() end,
			log = { warn = function(...) error(table.concat({ ... }, " ")) end },
		}
	end
	net.there, net.here = api("there"), api("here")
	net.process = function(argv)
		if argv[1] == "/bin/ps" then return { status = 0, stdout = " 42\n", stderr = "" } end
		return { status = 0, stdout = net.transcript or "", stderr = "" }
	end
	local hosts = {}
	function hosts:list()
		return { { id = 0, name = "mac", kind = "local", state = "connected", panes = { 7 } },
			{ id = 1, name = "server", kind = "remote", address = "dev@server", state = if net.down then "reconnecting" else "connected", panes = { Net.PANE } } }
	end
	function hosts:send(host, data, _opts)
		local side = if host == "local" then "here" else "there"
		table.insert(net.sent, { side = side, data = copy(data) })
		local waiting = {}
		function waiting:next(fn) waiting.fn = fn end
		local settled = false
		local function settle(value, err)
			if settled then return end
			settled = true
			value = copy(value)
			if side == "there" and type(value) == "table" and value.now ~= nil then value.now += net.skew end
			table.insert(net.queue, function() if waiting.fn ~= nil then waiting.fn(value, err, net.cx) end end)
		end
		table.insert(net.queue, function()
			if side == "there" and net.missing then return settle(nil, "plugin simul isn't running on this host") end
			if side == "there" and net.lose then return settle(nil, "send timed out") end
			local ev = { data = copy(data), window = "main", reply = function(_, value) settle(value) end }
			for _, hook in net.hooks[side] do
				local value = hook(ev)
				if value ~= nil then return settle(value) end
			end
		end)
		return waiting
	end
	net.cx = { hosts = hosts }
	function net.pump()
		while #net.queue > 0 do table.remove(net.queue, 1)() end
	end
	function net.put(value) net.files["/home/dev/.omp/run/simul/" .. value.session_id .. ".json"] = Net.encode(value) end
	return net
end

return Net
