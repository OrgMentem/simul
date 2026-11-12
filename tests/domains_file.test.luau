--!nonstrict
-- Run with: luau tests/domains_file.test.luau
-- The registry's reads and writes (lib/domains_file.luau) on an in-memory
-- disk and a fake tools/domains-write.sh: the sandbox guard on the path, the
-- pending seed and its marker, `owner: "hand"`, a held lock, and a change
-- another program made between Radar's read and its write (its keys
-- survive). tests/domains_write.test.sh runs the real script.
local J = require("../lib/ojson")
local D = require("../lib/domains")
local Store = require("../lib/domains_file")

local failures = 0
local function check(name: string, ok: boolean, detail: string?)
	if ok then
		print("ok   " .. name)
	else
		failures += 1
		print("FAIL " .. name .. (if detail then ": " .. detail else ""))
	end
end

local HOME = "/Users/u"
local REG = "/tmp/xdg/agent-domains/domains.json"

-- An in-memory disk and a script that acts as tools/domains-write.sh does.
local function world(env: { [string]: string })
	local files: { [string]: string } = {}
	local w: any = { files = files, runs = 0, before_compare = nil, lock_pid = nil, clock = 0 }
	w.io = {
		getenv = function(name: string): string?
			return env[name]
		end,
		fs = {
			exists = function(path: string): boolean
				return files[path] ~= nil
			end,
			read = function(path: string, _max: number?): string
				local text = files[path]
				if text == nil then
					error("no such file " .. path)
				end
				return text
			end,
			write = function(path: string, text: string)
				files[path] = text
			end,
			mkdir = function(_path: string) end,
			remove = function(path: string)
				files[path] = nil
			end,
		},
		run = function(argv: { string }, opts: any, cb: (any) -> ())
			w.runs += 1
			local reg, tmp, mode = argv[3], argv[5], argv[6]
			if w.lock_pid ~= nil then
				files[tmp] = nil
				cb({ status = 3, stdout = tostring(w.lock_pid) .. "\n", stderr = "" })
				return
			end
			if w.before_compare ~= nil then
				local f = w.before_compare
				w.before_compare = nil
				f(files)
			end
			local same = if mode == "absent" then files[reg] == nil else files[reg] == opts.stdin
			if not same then
				files[tmp] = nil
				cb({ status = 4, stdout = "", stderr = "" })
				return
			end
			files[reg] = files[tmp]
			files[tmp] = nil
			cb({ status = 0, stdout = "", stderr = "" })
		end,
		now = function(): number
			w.clock += 10000 -- every read is past the cache
			return w.clock
		end,
		plugin_dir = "/plugin",
	}
	return w
end

local ENV = { HOME = HOME, XDG_CONFIG_HOME = "/tmp/xdg" }

local function write(w: any, entries: { any }, change: (any) -> string?): (boolean, string?)
	local result_ok, result_why = nil, nil
	Store.change(w.io, entries, HOME, change, function(ok: boolean, why: string?)
		result_ok, result_why = ok, why
	end)
	return result_ok, result_why
end

-- The path, and the sandbox guard.
do
	local p = Store.paths(function(n: string): string?
		return ({ HOME = HOME }) [n]
	end)
	check("no XDG_CONFIG_HOME: ~/.config/agent-domains/domains.json", p ~= nil and p.registry == HOME .. "/.config/agent-domains/domains.json")
	check("XDG_CONFIG_HOME moves it", (Store.paths(function(n: string): string? return ENV[n] end)).registry == REG)
	local off, why = Store.paths(function(n: string): string?
		return ({ HOME = HOME, AGENT_RADAR_FIXTURE = "1" }) [n]
	end)
	check("a sandbox with no XDG_CONFIG_HOME has no registry (never the real one)", off == nil and why ~= nil)
	local off2 = Store.paths(function(n: string): string?
		return ({ HOME = HOME, AGENT_RADAR_FIXTURE = "1", XDG_CONFIG_HOME = HOME .. "/.config" }) [n]
	end)
	check("a sandbox whose XDG_CONFIG_HOME is the real folder has no registry", off2 == nil)
	local temp = Store.paths(function(n: string): string?
		return ({ HOME = HOME, AGENT_RADAR_FIXTURE = "1", XDG_CONFIG_HOME = "/tmp/ar-x/config" }) [n]
	end)
	check("a sandbox with a temp XDG_CONFIG_HOME uses it", temp ~= nil and temp.registry == "/tmp/ar-x/config/agent-domains/domains.json")
end

-- Seed entries from the older store.
do
	local e = Store.seed_entries("~/@dev", "/Users/u/@dev:/Users/u/code:~", HOME)
	check("seed entries: the setting, then AGENT_RADAR_ROOTS, each folder once, never ~", #e == 2 and J.get(e[1], "name") == "dev" and J.get(e[2], "name") == "code", J.encode(J.arr(e)))
end

-- No file: the view shows the pending seed; the first write makes the file
-- with the seed, the marker and the change.
do
	Store.reset()
	local w = world(ENV)
	local entries = Store.seed_entries("~/@dev", nil, HOME)
	local v = Store.view(w.io, entries, HOME)
	check("no file: the seed is pending in the view", not v.exists and v.writable and v.pending.dev == true and #v.reg.domains == 1)
	check("no file: viewing writes nothing", w.files[REG] == nil and w.runs == 0)
	local ok = write(w, entries, function(tree)
		return (select(2, D.add(tree, "~/@pim", HOME)))
	end)
	local tree = J.decode(w.files[REG] or "null")
	check("the first write makes an owner tools registry", ok and J.get(tree, "owner") == "tools" and J.number(J.get(tree, "version")) == 1)
	check("it holds the seed (from: seed) and the change", J.get(D.find(tree, "dev"), "from") == "seed" and D.find(tree, "pim") ~= nil)
	check("it sets the seed marker", D.editor_value(tree, "seeded") == 1)
	check("the file ends with a newline and has two-space indents", string.sub(w.files[REG], -1) == "\n" and string.find(w.files[REG], '\n  "owner"', 1, true) ~= nil)
	-- The person deletes the seeded domain: it never comes back.
	write(w, entries, function(t)
		D.remove(t, "dev")
		return nil
	end)
	write(w, entries, function(t)
		D.set_editor(t, "mode", "pattern")
		return nil
	end)
	local after = J.decode(w.files[REG])
	check("a seeded domain the person deleted does not come back", D.find(after, "dev") == nil and D.find(after, "pim") ~= nil)
	local v2 = Store.view(w.io, entries, HOME)
	check("a seeded registry shows nothing pending", next(v2.pending) == nil and v2.seeded and v2.mode == "pattern")
end

-- An existing registry without the marker: the seed adds only what it lacks.
do
	Store.reset()
	local w = world(ENV)
	w.files[REG] = '{\n  "version": 1,\n  "owner": "tools",\n  "domains": [\n    { "name": "development", "paths": ["~/@dev"] }\n  ]\n}\n'
	local entries = Store.seed_entries("~/@dev", "~/code", HOME)
	local v = Store.view(w.io, entries, HOME)
	check("the seed skips a folder a domain has as its base", v.pending.dev == nil and v.pending.code == true and #v.reg.domains == 2)
end

-- A domain with no name (registry.json's case): the seed and a write skip it
-- as a key, keep it in the file, and the queue is free after (review of 29c966b).
do
	Store.reset()
	local w = world(ENV)
	w.files[REG] = '{\n  "version": 1,\n  "owner": "tools",\n  "domains": [\n    { "paths": ["~/f"] },\n    { "name": "pim", "paths": ["~/@pim"] }\n  ]\n}\n'
	local entries = Store.seed_entries("~/@dev", nil, HOME)
	local ok_view, v = pcall(Store.view, w.io, entries, HOME)
	check("a nameless domain: the view reads, the seed is pending", ok_view and v.pending.dev == true, tostring(v))
	local ok, why = write(w, entries, function(t)
		return (select(2, D.add(t, "~/@x", HOME)))
	end)
	local t = J.decode(w.files[REG])
	local nameless = 0
	for _, node in J.get(t, "domains").items do
		if J.get(node, "name") == nil then
			nameless += 1
		end
	end
	check("a nameless domain: the write lands and keeps it", ok == true and nameless == 1 and D.find(t, "dev") ~= nil and D.find(t, "x") ~= nil, tostring(why))
	check("a nameless domain: the queue is free after", not Store.busy())
end

-- A change that raises: refused, and the queue is free for the next write.
do
	Store.reset()
	local w = world(ENV)
	local ok, why = write(w, {}, function(_t)
		error("boom")
	end)
	check("a change that raises is refused and frees the queue", ok == false and why ~= nil and not Store.busy())
end

-- owner hand: read only, nothing written, no seed.
do
	Store.reset()
	local w = world(ENV)
	local text = '{ "version": 1, "owner": "hand", "domains": [ { "name": "pim", "paths": ["~/@pim"] } ] }\n'
	w.files[REG] = text
	local entries = Store.seed_entries("~/@dev", nil, HOME)
	local v = Store.view(w.io, entries, HOME)
	check("owner hand: the view is read only and says why", not v.writable and v.readonly ~= nil and string.find(v.readonly, "hand", 1, true) ~= nil and next(v.pending) == nil)
	local ok, why = write(w, entries, function(t)
		return (select(2, D.add(t, "~/@x", HOME)))
	end)
	check("owner hand: a write is refused and the file is unchanged", ok == false and why ~= nil and w.files[REG] == text and w.runs == 0)
end

-- Another version: read as absent, never written.
do
	Store.reset()
	local w = world(ENV)
	local text = '{ "version": 2, "owner": "tools", "domains": [] }\n'
	w.files[REG] = text
	local v = Store.view(w.io, {}, HOME)
	check("version 2: read as absent, says why, read only", not v.reg.present and v.readonly ~= nil and not v.writable)
	local ok = write(w, {}, function(t)
		return (select(2, D.add(t, "~/@x", HOME)))
	end)
	check("version 2: never written", ok == false and w.files[REG] == text)
end

-- A change another program made between Radar's read and its write: the
-- script finds the file changed (exit 4); Radar reads again and changes the
-- new text, so the other program's keys survive.
do
	Store.reset()
	local w = world(ENV)
	w.files[REG] = '{\n  "version": 1,\n  "owner": "tools",\n  "domains": [],\n  "editors": { "agent-radar": { "seeded": 1 } }\n}\n'
	w.before_compare = function(files)
		local t = J.decode(files[REG])
		J.set(t, "grants", J.obj())
		J.set(J.get(t, "grants"), "training-routes", J.obj())
		D.add(t, "~/@research", HOME)
		J.set(D.find(t, "research"), "grants", J.arr({ "training-routes" }))
		J.set(t, "x-cli", "kept")
		files[REG] = J.encode(t)
	end
	local ok = write(w, {}, function(t)
		return (select(2, D.add(t, "~/@dev", HOME)))
	end)
	local tree = J.decode(w.files[REG])
	check("a change between two reads: the write tries again and succeeds", ok == true and w.runs == 2)
	check("the other program's keys survive", J.get(tree, "x-cli") == "kept" and J.get(J.get(tree, "grants"), "training-routes") ~= nil
		and J.get(D.find(tree, "research"), "grants") ~= nil and D.find(tree, "dev") ~= nil, w.files[REG])
end

-- A held lock: the reason goes to the person, nothing is written.
do
	Store.reset()
	local w = world(ENV)
	w.lock_pid = 4242
	local ok, why = write(w, {}, function(t)
		return (select(2, D.add(t, "~/@dev", HOME)))
	end)
	check("a held lock: refused with the holder's pid", ok == false and why ~= nil and string.find(why, "4242", 1, true) ~= nil and w.files[REG] == nil, why)
	local temps = 0
	for path in w.files do
		if string.find(path, ".tmp", 1, true) then
			temps += 1
		end
	end
	check("a held lock leaves no temp file", temps == 0)
end

-- A change that refuses writes nothing; one that changes nothing runs no script.
do
	Store.reset()
	local w = world(ENV)
	w.files[REG] = '{\n  "version": 1,\n  "owner": "tools",\n  "domains": [],\n  "editors": {\n    "agent-radar": {\n      "seeded": 1\n    }\n  }\n}\n'
	local ok, why = write(w, {}, function(_t)
		return "no"
	end)
	check("a refused change is not written", ok == false and why == "no" and w.runs == 0)
	local ok2 = write(w, {}, function(_t)
		return nil
	end)
	check("no change: nothing runs", ok2 == true and w.runs == 0)
end

-- Writes queue: the second waits for the first.
do
	Store.reset()
	local w = world(ENV)
	local pending: { () -> () } = {}
	local real_run = w.io.run
	w.io.run = function(argv, opts, cb)
		table.insert(pending, function()
			real_run(argv, opts, cb)
		end)
	end
	local order = {}
	Store.change(w.io, {}, HOME, function(t)
		return (select(2, D.add(t, "~/a", HOME)))
	end, function()
		table.insert(order, "a")
	end)
	Store.change(w.io, {}, HOME, function(t)
		return (select(2, D.add(t, "~/b", HOME)))
	end, function()
		table.insert(order, "b")
	end)
	check("a second write waits while one is in flight", Store.busy() and #pending == 1)
	table.remove(pending, 1)()
	table.remove(pending, 1)()
	local tree = J.decode(w.files[REG])
	check("queued writes both land, in order", table.concat(order, ",") == "a,b" and D.find(tree, "a") ~= nil and D.find(tree, "b") ~= nil)
end

if failures > 0 then
	print(failures .. " failed")
end
