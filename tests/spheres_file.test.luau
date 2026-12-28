--!nonstrict
-- Run with: luau tests/spheres_file.test.luau
-- The spheres file's reads and writes (lib/spheres_file.luau) on an in-memory
-- disk and a fake tools/spheres-write.sh: the sandbox guard on the path, the
-- pending seed and its marker, `owner: "hand"`, a held lock, and a change
-- another program made between Simul's read and its write (its keys
-- survive). tests/spheres_write.test.sh runs the real script.
local J = require("../lib/ojson")
local Spheres = require("../lib/spheres")
local Store = require("../lib/spheres_file")

local T = require("./helpers/check")
local check = T.check

local HOME = "/Users/u"
local REG = "/tmp/xdg/simul/spheres.json"

-- An in-memory disk and a script that acts as tools/spheres-write.sh does.
local function world(env: { [string]: string })
	local files: { [string]: string } = {}
	-- `answers`: results the script gives first, one per run, before it acts.
	local w: any = { files = files, runs = 0, before_compare = nil, lock_pid = nil, clock = 0, answers = nil }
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
			-- A plain path resolves through its folders; on macOS /tmp is a link to /private/tmp.
			if argv[3] == "--resolve" then cb({ status = 0, stdout = (string.gsub(argv[4], "^/tmp/", "/private/tmp/")) .. "\nfile\n" }); return end
			w.runs += 1
			local reg, tmp, mode = argv[3], argv[5], argv[6]
			local answer = if w.answers ~= nil then table.remove(w.answers, 1) else nil
			if answer ~= nil then
				if answer.status == 4 then
					files[tmp] = nil
				end
				cb(answer)
				return
			end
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
	check("no XDG_CONFIG_HOME: ~/.config/simul/spheres.json", p ~= nil and p.spheres_file == HOME .. "/.config/simul/spheres.json")
	check("XDG_CONFIG_HOME moves it", (Store.paths(function(n: string): string? return ENV[n] end)).spheres_file == REG)
	local off, why = Store.paths(function(n: string): string?
		return ({ HOME = HOME, SIMUL_FIXTURE = "1" }) [n]
	end)
	check("a sandbox with no XDG_CONFIG_HOME has no spheres file (never the real one)", off == nil and why ~= nil)
	local off2 = Store.paths(function(n: string): string?
		return ({ HOME = HOME, SIMUL_FIXTURE = "1", XDG_CONFIG_HOME = HOME .. "/.config" }) [n]
	end)
	check("a sandbox whose XDG_CONFIG_HOME is the real folder has no spheres file", off2 == nil)
	local temp = Store.paths(function(n: string): string?
		return ({ HOME = HOME, SIMUL_FIXTURE = "1", XDG_CONFIG_HOME = "/tmp/ar-x/config" }) [n]
	end)
	check("a sandbox with a temp XDG_CONFIG_HOME uses it", temp ~= nil and temp.spheres_file == "/tmp/ar-x/config/simul/spheres.json")
end

do
	Store.reset()
	local state = "/tmp/xdg-state"
	local dir = state .. "/simul/kit-journal"
	local alias = dir .. "/.policy-file"
	local w = world({ HOME = HOME, XDG_CONFIG_HOME = ENV.XDG_CONFIG_HOME, XDG_STATE_HOME = state })
	w.files[dir .. "/.policy-origin"] = J.encode(REG)
	w.files[alias] = '{"version":2,"owner":"tools","spheres":[{"name":"moved","projects_folder":"/tmp/moved"}]}'
	local view = Store.view(w.io, {}, HOME)
	check("the view follows the stable policy entry without the old file", view.path == alias and view.reg.present and view.reg.spheres[1].name == "moved")
	local ok = write(w, {}, function(tree) Spheres.set_editor(tree, "mode", "pattern"); return nil end)
	check("the editor writes to the stable policy entry", ok and w.files[REG] == nil and Spheres.editor_value(J.decode(w.files[alias]), "mode") == "pattern")
	w.files[dir .. "/.policy-origin"] = J.encode("/tmp/other/simul/spheres.json")
	view = Store.view(w.io, {}, HOME)
	check("a stable entry cannot redirect a different configured file", view.path == REG and not view.exists)
end

-- A sandbox reads the kit journal only in a temp state folder, never the real one.
do
	local reads: { string } = {}
	local fs = {
		read = function(path: string, _max: number?): string
			table.insert(reads, path)
			return J.encode("/tmp/ar-x/config/simul/spheres.json")
		end,
	}
	local function paths(state: string?)
		table.clear(reads)
		local env = { HOME = HOME, SIMUL_FIXTURE = "1", XDG_CONFIG_HOME = "/tmp/ar-x/config", XDG_STATE_HOME = state }
		return Store.paths(function(n: string): string? return env[n] end, fs)
	end
	local p = paths(nil)
	check("a sandbox with no XDG_STATE_HOME reads nothing under ~/.local/state", #reads == 0 and p ~= nil and p.spheres_file == "/tmp/ar-x/config/simul/spheres.json", table.concat(reads, ","))
	p = paths(HOME .. "/.local/state")
	check("a sandbox whose XDG_STATE_HOME is the real folder reads nothing there", #reads == 0 and p ~= nil and p.spheres_file == "/tmp/ar-x/config/simul/spheres.json", table.concat(reads, ","))
	p = paths("/private/var/folders/ab/T/state")
	check("a sandbox with a temp XDG_STATE_HOME follows the journal", #reads == 1 and p ~= nil
		and p.spheres_file == "/private/var/folders/ab/T/state/simul/kit-journal/.policy-file", table.concat(reads, ","))
end

-- Seed entries from the older store.
do
	local e = Store.seed_entries("~/@dev", "/Users/u/@dev:/Users/u/code:~", HOME)
	check("seed entries: the setting, then SIMUL_ROOTS, each folder once, never ~", #e == 2 and J.get(e[1], "name") == "dev" and J.get(e[2], "name") == "code", J.encode(J.arr(e)))
end

-- No file: the view shows the pending seed; the first write makes the file
-- with the seed, the marker and the change.
do
	Store.reset()
	local w = world(ENV)
	local entries = Store.seed_entries("~/@dev", nil, HOME)
	local v = Store.view(w.io, entries, HOME)
	check("no file: the seed is pending in the view", not v.exists and v.writable and v.pending.dev == true and #v.reg.spheres == 1)
	check("no file: viewing writes nothing", w.files[REG] == nil and w.runs == 0)
	local ok = write(w, entries, function(tree)
		return (select(2, Spheres.add(tree, "~/@pim", HOME)))
	end)
	local tree = J.decode(w.files[REG] or "null")
	check("the first write makes an owner tools spheres file", ok and J.get(tree, "owner") == "tools" and J.number(J.get(tree, "version")) == 2)
	check("it holds the seed (from: seed) and the change", J.get(Spheres.find(tree, "dev"), "from") == "seed" and Spheres.find(tree, "pim") ~= nil)
	check("it sets the seed marker", Spheres.editor_value(tree, "seeded") == 1)
	check("the file ends with a newline and has two-space indents", string.sub(w.files[REG], -1) == "\n" and string.find(w.files[REG], '\n  "owner"', 1, true) ~= nil)
	-- The person deletes the seeded sphere: it never comes back.
	write(w, entries, function(t)
		Spheres.remove(t, "dev")
		return nil
	end)
	write(w, entries, function(t)
		Spheres.set_editor(t, "mode", "pattern")
		return nil
	end)
	local after = J.decode(w.files[REG])
	check("a seeded sphere the person deleted does not come back", Spheres.find(after, "dev") == nil and Spheres.find(after, "pim") ~= nil)
	local v2 = Store.view(w.io, entries, HOME)
	check("a seeded spheres file shows nothing pending", next(v2.pending) == nil and v2.seeded and v2.mode == "pattern")
end

-- An existing spheres file without the marker: the seed adds only what it lacks.
do
	Store.reset()
	local w = world(ENV)
	w.files[REG] = '{\n  "version": 2,\n  "owner": "tools",\n  "spheres": [\n    { "name": "development", "projects_folder": "~/@dev" }\n  ]\n}\n'
	local entries = Store.seed_entries("~/@dev", "~/code", HOME)
	local v = Store.view(w.io, entries, HOME)
	check("the seed skips a folder a sphere has as its projects folder", v.pending.dev == nil and v.pending.code == true and #v.reg.spheres == 2)
end

-- A sphere with no name (spheres-file.json's case): the seed and a write skip it
-- as a key, keep it in the file, and the queue is free after (review of 29c966b).
do
	Store.reset()
	local w = world(ENV)
	w.files[REG] = '{\n  "version": 2,\n  "owner": "tools",\n  "spheres": [\n    { "projects_folder": "~/f" },\n    { "name": "pim", "projects_folder": "~/@pim" }\n  ]\n}\n'
	local entries = Store.seed_entries("~/@dev", nil, HOME)
	local ok_view, v = pcall(Store.view, w.io, entries, HOME)
	check("a nameless sphere: the view reads, the seed is pending", ok_view and v.pending.dev == true, tostring(v))
	local ok, why = write(w, entries, function(t)
		return (select(2, Spheres.add(t, "~/@x", HOME)))
	end)
	local t = J.decode(w.files[REG])
	local nameless = 0
	for _, node in J.get(t, "spheres").items do
		if J.get(node, "name") == nil then
			nameless += 1
		end
	end
	check("a nameless sphere: the write lands and keeps it", ok == true and nameless == 1 and Spheres.find(t, "dev") ~= nil and Spheres.find(t, "x") ~= nil, tostring(why))
	check("a nameless sphere: the queue is free after", not Store.busy())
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
	local text = '{ "version": 2, "owner": "hand", "spheres": [ { "name": "pim", "projects_folder": "~/@pim" } ] }\n'
	w.files[REG] = text
	local entries = Store.seed_entries("~/@dev", nil, HOME)
	local v = Store.view(w.io, entries, HOME)
	check("owner hand: the view is read only and says why", not v.writable and v.readonly ~= nil and string.find(v.readonly, "hand", 1, true) ~= nil and next(v.pending) == nil)
	local ok, why = write(w, entries, function(t)
		return (select(2, Spheres.add(t, "~/@x", HOME)))
	end)
	check("owner hand: a write is refused and the file is unchanged", ok == false and why ~= nil and w.files[REG] == text and w.runs == 0)
end

-- Another version: read as absent, never written.
do
	Store.reset()
	local w = world(ENV)
	local text = '{ "version": 3, "owner": "tools", "spheres": [] }\n'
	w.files[REG] = text
	local v = Store.view(w.io, {}, HOME)
	check("version 3: read as absent, says why, read only", not v.reg.present and v.readonly ~= nil and not v.writable)
	local ok = write(w, {}, function(t)
		return (select(2, Spheres.add(t, "~/@x", HOME)))
	end)
	check("version 3: never written", ok == false and w.files[REG] == text)
end

-- A change another program made between Simul's read and its write: the
-- script finds the file changed (exit 4); Simul reads again and changes the
-- new text, so the other program's keys survive.
do
	Store.reset()
	local w = world(ENV)
	w.files[REG] = '{\n  "version": 2,\n  "owner": "tools",\n  "spheres": [],\n  "editors": { "simul": { "seeded": 1 } }\n}\n'
	w.before_compare = function(files)
		local t = J.decode(files[REG])
		J.set(t, "lists", J.obj())
		J.set(J.get(t, "lists"), "training-routes", J.decode('{"restricted":true,"items":[]}'))
		Spheres.add(t, "~/@research", HOME)
		J.set(Spheres.find(t, "research"), "allow", J.arr({ "training-routes" }))
		J.set(t, "x-cli", "kept")
		files[REG] = J.encode(t)
	end
	local ok = write(w, {}, function(t)
		return (select(2, Spheres.add(t, "~/@dev", HOME)))
	end)
	local tree = J.decode(w.files[REG])
	check("a change between two reads: the write tries again and succeeds", ok == true and w.runs == 2)
	check("the other program's keys survive", J.get(tree, "x-cli") == "kept" and J.get(J.get(tree, "lists"), "training-routes") ~= nil
		and J.get(Spheres.find(tree, "research"), "allow") ~= nil and Spheres.find(tree, "dev") ~= nil, w.files[REG])
end

-- A held lock: the reason goes to the person, nothing is written.
do
	Store.reset()
	local w = world(ENV)
	w.lock_pid = 4242
	local ok, why = write(w, {}, function(t)
		return (select(2, Spheres.add(t, "~/@dev", HOME)))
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

-- A lock with no recorded owner: the script's words reach the person, not a process made from their first word.
do
	Store.reset()
	local w = world(ENV)
	local words = "The lock " .. REG .. ".lock has no recorded owner. Remove it only when no writer runs."
	w.answers = { { status = 3, stdout = words .. "\n", stderr = "" } }
	local ok, why = write(w, {}, function(t)
		return (select(2, Spheres.add(t, "~/@dev", HOME)))
	end)
	check("a lock with no owner: the script's text, as it is", ok == false and why == words, why)
end

-- A repeated key: a rewrite would drop the first value, so the board refuses and names the key.
do
	Store.reset()
	local w = world(ENV)
	local text = '{"version":2,"owner":"tools","spheres":[{"name":"a","deny":["secrets"],"deny":["social"]}],"editors":{"simul":{"seeded":1}}}'
	w.files[REG] = text
	local ok, why = write(w, {}, function(t)
		return (select(2, Spheres.add(t, "~/@dev", HOME)))
	end)
	check("a duplicate key: the edit is refused and names it", ok == false and why ~= nil and string.find(why, '"deny" is there twice', 1, true) ~= nil, why)
	check("a duplicate key: the file is unchanged and still shows", w.files[REG] == text and w.runs == 0 and Store.view(w.io, {}, HOME).reg.spheres[1].name == "a")
end

local function temps(w: any): number
	local n = 0
	for path in w.files do
		if string.find(path, ".tmp", 1, true) then
			n += 1
		end
	end
	return n
end

local function add(name: string): (any) -> string?
	return function(t)
		return (select(2, Spheres.add(t, "~/" .. name, HOME)))
	end
end

-- The file changes before every compare: Simul tries Store.TRIES times, then
-- refuses, and the queue is free so the next write lands. The script answers
-- 4 a few times more than that, then writes, so a loop that never counts
-- fails here instead of hanging.
do
	Store.reset()
	local w = world(ENV)
	w.answers = {}
	for _ = 1, Store.TRIES + 3 do
		table.insert(w.answers, { status = 4, stdout = "", stderr = "" })
	end
	local ok, why = write(w, {}, add("a"))
	check("a file that keeps changing: Store.TRIES attempts, then refused", ok == false and w.runs == Store.TRIES
		and why == "another program keeps changing the spheres file; try again", tostring(w.runs) .. " " .. tostring(why))
	check("a file that keeps changing: no temp file and the queue is free", temps(w) == 0 and not Store.busy())
	w.answers = nil
	local ok2 = write(w, {}, add("b"))
	check("a file that keeps changing: the next write lands", ok2 == true and Spheres.find(J.decode(w.files[REG] or "null"), "b") ~= nil)
end

-- An unexpected status: the refusal gives the script's words, or its exit code
-- when it says nothing; the temp file goes and the queue is free.
do
	Store.reset()
	local w = world(ENV)
	w.answers = { { status = 2, stdout = "  not valid JSON\n", stderr = "" } }
	local ok, why = write(w, {}, add("a"))
	check("an unexpected status: refused with the script's words", ok == false and why == "the write failed: not valid JSON", why)
	check("an unexpected status: no temp file and the queue is free", temps(w) == 0 and not Store.busy() and w.files[REG] == nil)
	w.answers = { { status = 7, stdout = "", stderr = "" } }
	ok, why = write(w, {}, add("a"))
	check("an unexpected status with no words: refused with the exit code", ok == false and why == "the write failed (exit 7)" and temps(w) == 0, why)
	local ok2 = write(w, {}, add("b"))
	check("an unexpected status: the next write lands", ok2 == true and Spheres.find(J.decode(w.files[REG] or "null"), "b") ~= nil)
end

-- The temp file cannot be written: refused, the partial temp file goes.
do
	Store.reset()
	local w = world(ENV)
	local real_write = w.io.fs.write
	w.io.fs.write = function(path: string, text: string)
		real_write(path, text)
		error("disk full")
	end
	local ok, why = write(w, {}, add("a"))
	check("a temp file that cannot be written: refused with the folder", ok == false and why ~= nil
		and string.find(why, "Simul cannot write in /tmp/xdg/simul: ", 1, true) == 1 and string.find(why, "disk full", 1, true) ~= nil, why)
	check("a temp file that cannot be written: removed, no script, the queue is free", temps(w) == 0 and w.runs == 0 and not Store.busy())
end

-- The script cannot start: refused, the temp file goes, the queue is free.
do
	Store.reset()
	local w = world(ENV)
	w.io.run = function(_argv, _opts, _cb)
		error("no such program")
	end
	local ok, why = write(w, {}, add("a"))
	check("a script that cannot start: refused", ok == false and why ~= nil
		and string.find(why, "the write did not start: ", 1, true) == 1 and string.find(why, "no such program", 1, true) ~= nil, why)
	check("a script that cannot start: no temp file and the queue is free", temps(w) == 0 and not Store.busy() and w.files[REG] == nil)
end

-- A change that refuses writes nothing; one that changes nothing runs no script.
do
	Store.reset()
	local w = world(ENV)
	w.files[REG] = '{\n  "version": 2,\n  "owner": "tools",\n  "spheres": [],\n  "editors": {\n    "simul": {\n      "seeded": 1\n    }\n  }\n}\n'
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
		return (select(2, Spheres.add(t, "~/a", HOME)))
	end, function()
		table.insert(order, "a")
	end)
	Store.change(w.io, {}, HOME, function(t)
		return (select(2, Spheres.add(t, "~/b", HOME)))
	end, function()
		table.insert(order, "b")
	end)
	check("a second write waits while one is in flight", Store.busy() and #pending == 1)
	table.remove(pending, 1)()
	table.remove(pending, 1)()
	local tree = J.decode(w.files[REG])
	check("queued writes both land, in order", table.concat(order, ",") == "a,b" and Spheres.find(tree, "a") ~= nil and Spheres.find(tree, "b") ~= nil)
end

-- A callback must not start a second writer over the job already waiting.
do
	Store.reset()
	local w = world(ENV)
	local pending, order = {}, {}
	local run = w.io.run
	w.io.run = function(argv, opts, cb)
		table.insert(pending, function() run(argv, opts, cb) end)
	end
	Store.change(w.io, {}, HOME, add("a"), function()
		Store.change(w.io, {}, HOME, add("c"), function() table.insert(order, "c") end)
	end)
	Store.change(w.io, {}, HOME, add("b"), function() table.insert(order, "b") end)
	table.remove(pending, 1)()
	check("a callback leaves only one writer in flight", #pending == 1)
	while #pending > 0 do table.remove(pending, 1)() end
	check("a callback write follows earlier jobs without a conflict", table.concat(order, ",") == "b,c" and w.runs == 3 and not Store.busy())
end

-- Mode mappings survive every existing editor operation through the writer.
do
	Store.reset()
	local w = world(ENV)
	w.files[REG] = J.encode(J.decode([[{ "version": 2, "owner": "tools", "spheres": [
		{ "name": "dev", "projects_folder": "~/@dev", "modes": ["Work"] },
		{ "name": "pim", "projects_folder": "~/@pim", "modes": ["Personal", "Do Not Disturb"] },
		{ "name": "a", "projects_folder": "~/p/a", "from": "pattern", "modes": ["Reading"] },
		{ "name": "b", "projects_folder": "~/p/b", "from": "pattern", "modes": ["Work"] }
	], "editors": { "simul": { "seeded": 1 } } }]]))
	local function modes_of(name)
		for _, d in Spheres.read(w.files[REG]).spheres do
			if d.name == name then return table.concat(d.modes, ",") end
		end
		return "(gone)"
	end
	check("modes: first appearance order without duplicates", table.concat(Spheres.modes(Spheres.read(w.files[REG])), ",") == "Work,Personal,Do Not Disturb,Reading")
	check("modes: no spheres file means no names", #Spheres.modes(Spheres.read(nil)) == 0)
	local ok1 = write(w, {}, function(t) return Spheres.rename(t, "dev", "code") end)
	check("modes: a rename keeps the list", ok1 == true and modes_of("code") == "Work")
	local seen: { string } = {}
	for _, a in Spheres.read(w.files[REG]).spheres do table.insert(seen, a.name) end
	local ok2 = write(w, {}, function(t)
		return if Spheres.place(t, "pim", seen[1], seen) then nil else "not placed"
	end)
	check("modes: a move keeps the list", ok2 == true and modes_of("pim") == "Personal,Do Not Disturb" and Spheres.read(w.files[REG]).spheres[1].name == "pim")
	local ok3 = write(w, {}, function(t)
		Spheres.sync_pattern(t, { "~/p/a", "~/p/c" }, HOME)
		return nil
	end)
	check("modes: a pattern re-expand keeps a matched sphere's list", ok3 == true and modes_of("a") == "Reading")
	check("modes: an unmatched pattern sphere stays for its list without its mark", modes_of("b") == "Work"
		and J.get(Spheres.find(J.decode(w.files[REG]), "b"), "from") == nil)
	check("modes: the new pattern sphere has none", modes_of("c") == "")
	local ok4 = write(w, {}, function(t) return Spheres.toggle_mode(t, "pim", "Personal") end)
	check("modes: removing one preserves the other lists", ok4 == true and modes_of("pim") == "Do Not Disturb" and modes_of("code") == "Work" and modes_of("a") == "Reading")
	local ok5 = write(w, {}, function(t) return Spheres.toggle_mode(t, "pim", "Do Not Disturb") end)
	check("modes: the last removal deletes the key", ok5 == true and J.get(Spheres.find(J.decode(w.files[REG]), "pim"), "modes") == nil)
	local ok6 = write(w, {}, function(t) return Spheres.toggle_mode(t, "pim", "Personal") end)
	check("modes: adding to an absent list", ok6 == true and modes_of("pim") == "Personal")
	local before, runs = w.files[REG], w.runs
	local missing = write(w, {}, function(t) return Spheres.toggle_mode(t, "gone", "Work") end)
	check("modes: a missing sphere refuses without writing", missing == false and w.files[REG] == before and w.runs == runs)
	local empty = write(w, {}, function(t) return Spheres.toggle_mode(t, "pim", "") end)
	check("modes: an empty name refuses without writing", empty == false and w.files[REG] == before and w.runs == runs)
	w.files[REG] = string.gsub(before, '"owner": "tools"', '"owner": "hand"')
	local hand = w.files[REG]
	local ok7 = write(w, {}, function(t) return Spheres.toggle_mode(t, "code", "Reading") end)
	check("modes: owner hand refuses without writing", ok7 == false and w.files[REG] == hand and w.runs == runs)
end

do
	local tree = J.decode([[{"version":2,"owner":"tools","spheres":[
		{"name":"dev","projects_folder": "~/dev","modes":["Work",false,"",17,"Work","work"],"unknown":{"z":1,"a":2}},
		{"name":"pim","projects_folder": "~/pim","modes":false}
	]}]])
	check("modes: reader skips invalid entries and preserves exact names", table.concat(Spheres.modes(Spheres.read(J.encode(tree))), ",") == "Work,work")
	local unknown = J.encode(J.get(Spheres.find(tree, "dev"), "unknown"))
	Spheres.toggle_mode(tree, "dev", "Work")
	check("modes: removal drops all exact duplicates only", J.encode(J.get(Spheres.find(tree, "dev"), "modes")) == J.encode(J.arr({ false, "", J.num(17), "work" })))
	check("modes: unrelated ordered keys stay intact", J.encode(J.get(Spheres.find(tree, "dev"), "unknown")) == unknown)
	local refused = Spheres.toggle_mode(tree, "pim", "Work")
	check("modes: a value that is not a list stays", refused ~= nil and J.get(Spheres.find(tree, "pim"), "modes") == false)
end

-- A retained pattern sphere loses its `from` mark, but not the reason it
-- stayed. Simul owns that fact in its editor metadata, never on the sphere.
do
	Store.reset()
	local w = world(ENV)
	w.io.fs.list = function() return {} end
	w.files[REG] = J.encode(J.decode([[{"version":2,"owner":"tools","spheres":[
		{"name":"mapped","projects_folder": "~/mapped","from":"pattern","modes":["Work"],"unknown":{"z":1,"a":2}},
		{"name":"folders","projects_folder":"~/folders","auto_adds":[{"kind":"folder","value":"~/extra"}],"from":"pattern"},
		{"name":"plain","projects_folder": "~/plain","from":"pattern"},
		{"name":"manual","projects_folder": "~/manual","modes":["Work"]},
		{"name":"matched","projects_folder": "~/matched","from":"pattern","allow":["g"]},
		{"name":"invalid-path","projects_folder":null,"from":"pattern","deny":["l"]},
		{"name":"Bad Name","projects_folder": "~/bad","from":"pattern","unknown":true}
	],"editors":{"other":{"z":1},"simul":{"seeded":1,"other":"keep","adopted_bundles":{
	"one":{"source":"~/mapped/.agents","entries":["skills"],"sphere":"mapped"},
	"two":{"source":"~/elsewhere/.agents","entries":["skills"],"sphere":"matched"}}}}}]]))
	local mapped = J.copy(Spheres.find(J.decode(w.files[REG]), "mapped"))
	J.del(mapped, "from")
	local ok = write(w, {}, function(t)
		Spheres.sync_pattern(t, { "~/matched" }, HOME)
		return nil
	end)
	local tree = J.decode(w.files[REG])
	check("retained: other keys and extra folders get persistent reasons", ok == true
		and Spheres.editor_value(tree, "pattern-kept:mapped") == true and Spheres.editor_value(tree, "pattern-kept:folders") == true)
	check("retained: only the sphere marker changes", J.encode(Spheres.find(tree, "mapped")) == J.encode(mapped))
	check("retained: unrelated editor keys survive", Spheres.editor_value(tree, "other") == "keep" and J.number(J.get(J.get(J.get(tree, "editors"), "other"), "z")) == 1)
	check("retained: an unmatched plain sphere goes without a reason", Spheres.find(tree, "plain") == nil and Spheres.editor_value(tree, "pattern-kept:plain") == nil)
	check("retained: matching and manual spheres have no reason", Spheres.editor_value(tree, "pattern-kept:matched") == nil
		and J.get(Spheres.find(tree, "matched"), "from") == "pattern" and Spheres.editor_value(tree, "pattern-kept:manual") == nil)
	check("retained: no valid projects folder still keeps other keys", Spheres.editor_value(tree, "pattern-kept:invalid-path") == true)
	check("retained: invalid names get no editor reason", Spheres.editor_value(tree, "pattern-kept:Bad Name") == nil)
	write(w, {}, function(t) Spheres.sync_pattern(t, { "~/matched" }, HOME); return nil end)
	tree = J.decode(w.files[REG])
	check("retained: another expansion keeps the reason after the marker is gone", Spheres.editor_value(tree, "pattern-kept:mapped") == true)

	write(w, {}, function(t) return Spheres.rename(t, "mapped", "renamed") end)
	tree = J.decode(w.files[REG])
	check("retained: rename moves the editor reason", Spheres.editor_value(tree, "pattern-kept:mapped") == nil
		and Spheres.editor_value(tree, "pattern-kept:renamed") == true)
	-- An adopted bundle's record names its sphere; a rename updates it and an
	-- undo (the rename back) restores it, so Kit keeps the record valid.
	write(w, {}, function(t) return Spheres.rename(t, "renamed", "kept-name") end)
	tree = J.decode(w.files[REG])
	local adopted = function(t, name)
		local bundles = J.get(J.get(J.get(t, "editors"), "simul"), "adopted_bundles")
		return J.get(J.get(bundles, name), "sphere")
	end
	check("retained: rename keeps an adopted bundle's sphere valid", adopted(tree, "one") == "kept-name")
	write(w, {}, function(t) return Spheres.rename(t, "kept-name", "renamed") end)
	tree = J.decode(w.files[REG])
	check("retained: the rename back restores the adopted bundle record", adopted(tree, "one") == "renamed"
		and adopted(tree, "two") == "matched")
	write(w, {}, function(t) Spheres.sync_pattern(t, { "~/mapped", "~/matched" }, HOME); return nil end)
	tree = J.decode(w.files[REG])
	check("retained: matching again clears the reason without reclaiming ownership", Spheres.editor_value(tree, "pattern-kept:renamed") == nil
		and J.get(Spheres.find(tree, "renamed"), "from") == nil)
	check("retained: matching another sphere leaves unmatched reasons intact", Spheres.editor_value(tree, "pattern-kept:folders") == true
		and Spheres.editor_value(tree, "pattern-kept:invalid-path") == true)
	write(w, {}, function(t) return Spheres.set_projects_folder(t, "folders", "~/new-folder", HOME) end)
	check("retained: a manual projects folder change clears the old reason", Spheres.editor_value(J.decode(w.files[REG]), "pattern-kept:folders") == nil)
end

do
	local tree = J.decode([[{"version":2,"owner":"tools","spheres":[
		{"name":"a","projects_folder": "~/a","from":"pattern"},
		{"name":"b","projects_folder": "~/b"},
		{"name":"c","projects_folder": "~/c"}
	]}]])
	Spheres.sync_pattern(tree, { "~/a" }, HOME)
	check("retained: a matched sphere with no reason adds no metadata", J.get(tree, "editors") == nil)
	Spheres.rename(tree, "b", "bee")
	check("retained: an ordinary rename adds no metadata", J.get(tree, "editors") == nil)
	Spheres.set_projects_folder(tree, "bee", "~/new", HOME)
	check("retained: an ordinary projects folder change adds no metadata", J.get(tree, "editors") == nil)
	Spheres.remove(tree, "c")
	check("retained: an ordinary removal adds no metadata", J.get(tree, "editors") == nil)
end

-- False is an existing editor value, even though it shows no info reason.
do
	local tree = J.decode([[{"version":2,"owner":"tools","spheres":[
		{"name":"a","projects_folder": "~/a"},{"name":"b","projects_folder": "~/b"},
		{"name":"c","projects_folder": "~/c"},{"name":"d","projects_folder": "~/d"}
	],"editors":{"simul":{"pattern-kept:a":false,"pattern-kept:b":false,
		"pattern-kept:c":false,"pattern-kept:d":false}}}]])
	Spheres.remove(tree, "a")
	check("retained: removal clears false metadata", Spheres.editor_value(tree, "pattern-kept:a") == nil)
	Spheres.rename(tree, "b", "bee")
	check("retained: rename moves false metadata exactly", Spheres.editor_value(tree, "pattern-kept:b") == nil
		and Spheres.editor_value(tree, "pattern-kept:bee") == false)
	Spheres.set_projects_folder(tree, "c", "~/new-c", HOME)
	check("retained: projects folder change clears false metadata", Spheres.editor_value(tree, "pattern-kept:c") == nil)
	Spheres.sync_pattern(tree, { "~/d" }, HOME)
	check("retained: matching clears false metadata", Spheres.editor_value(tree, "pattern-kept:d") == nil)
end

do
	Store.reset()
	local w = world(ENV)
	w.files[REG] = [[{"version":2,"owner":"tools","spheres":[
		{"name":"source","projects_folder":"~/source","from":"seed"},
		{"name":"papers","also_use":["source","third"],"auto_adds":[{"kind":"remote","value":"github.com/org/*"}]},
		{"name":"third"}
	],"placements":{"~/source/editor":"source","~/papers/book":"papers","~/source/runner":null},
	"editors":{"simul":{"pattern-kept:source":false,"pattern-kept:papers":true,"seeded":1},
	"other":{"pattern-kept:source":true}}}]]
	local function refs(tree)
		return J.get(tree, "placements"), J.get(Spheres.find(tree, "papers"), "also_use").items
	end
	local ok = write(w, {}, function(tree) return Spheres.rename(tree, "source", "code") end)
	local renamed = J.decode(w.files[REG])
	local placed, uses = refs(renamed)
	check("rename updates the placement, bundle reference, and editor keys in one write", ok and w.runs == 1
		and J.get(placed, "~/source/editor") == "code" and uses[1] == "code"
		and Spheres.editor_value(renamed, "pattern-kept:code") == false
		and Spheres.editor_value(renamed, "pattern-kept:source") == nil)
	ok = write(w, {}, function(tree) Spheres.remove(tree, "code"); return nil end)
	local removed = J.decode(w.files[REG])
	placed, uses = refs(removed)
	check("delete returns the project to Auto and drops only the deleted sphere's references", ok and w.runs == 2
		and J.get(placed, "~/source/editor") == nil and J.get(placed, "~/source/runner") == J.null
		and J.get(placed, "~/papers/book") == "papers" and #uses == 1 and uses[1] == "third"
		and Spheres.editor_value(removed, "pattern-kept:code") == nil and Spheres.editor_value(removed, "pattern-kept:papers") == true
		and J.get(J.get(J.get(removed, "editors"), "other"), "pattern-kept:source") == true)
end

do
	Store.reset()
	local w = world(ENV)
	local target = "/tmp/xdg/spheres-real.json"
	w.files[target] = '{"version":2,"spheres":[],"owner":"tools"}'
	local disk_run, read, exists = w.io.run, w.io.fs.read, w.io.fs.exists
	w.io.fs.read = function(path, max)
		if path == REG then error("a bounded read cannot follow a link") end
		return read(path, max)
	end
	w.io.fs.exists = function(path) return path == REG or exists(path) end
	w.io.run = function(argv, options, cb)
		if argv[3] == "--resolve" then
			assert(argv[4] == REG)
			cb({ status = 0, stdout = target .. "\nlink\n" })
		else
			assert(argv[3] == REG)
			argv[3] = target
			disk_run(argv, options, cb)
		end
	end
	local ok = write(w, {}, function(tree) return (select(2, Spheres.add(tree, "~/source", HOME))) end)
	check("an editor write reads the real file before requesting a compare-and-swap", ok and w.runs == 1
		and Spheres.find(J.decode(w.files[target]), "source") ~= nil and w.files[REG] == nil)
end

do
	Store.reset()
	local w = world(ENV)
	local legacy = "/tmp/xdg/simul/areas.json"
	local old = '{"version":1,"areas":[{"name":"old"}]}'
	w.files[legacy] = old
	local view = Store.view(w.io, {}, HOME)
	check("an old Areas file does not hide the empty spheres editor", view.writable and not view.exists and #view.reg.spheres == 0)
	local ok = write(w, {}, function(tree) Spheres.set_editor(tree, "mode", "pattern"); return nil end)
	check("the first edit creates the spheres file without importing the old data", ok and w.files[REG] ~= nil
		and #Spheres.read(w.files[REG], HOME).spheres == 0 and w.files[legacy] == old)
end

do
	Store.reset()
	local w = world(ENV)
	local input = [[{"version":2,"owner":"tools","spheres":[{"name":"a"},{"name":"client","deny":["Private"]}],
		"lists":{"Private":{"items":["skill:private"]}},"editors":{"simul":{"based_on":{"client":{"sphere":"a"}}}}}]]
	w.files[REG] = input
	local finish
	w.io.run = function(argv, opts, done)
		assert(argv[6] == "--resolve" and opts.stdin == input)
		finish = done
	end
	local refreshed = false
	local view = Store.view(w.io, {}, HOME, function() refreshed = true end)
	check("linked rows do not show stale stored policy while the CLI resolves it", not view.writable and not view.reg.present)
	local effective = J.decode(input)
	J.del(Spheres.find(effective, "client"), "deny")
	finish({ status = 0, stdout = J.encode(effective) })
	view = Store.view(w.io, {}, HOME)
	check("the view displays the resolved child but keeps the actual file bytes for CAS",
		refreshed and view.writable and view.text == input and #view.reg.spheres[2].deny == 0)
end

do
	-- A child's own unreadable list: the links resolve, so only edits stop.
	Store.reset()
	local w = world(ENV)
	local input = [[{"version":2,"owner":"tools","spheres":[{"name":"a"},{"name":"client","deny":"Private"}],
		"editors":{"simul":{"based_on":{"client":{"sphere":"a"}}}}}]]
	w.files[REG] = input
	w.io.run = function(argv, opts, done)
		local effective = J.decode(input)
		J.del(Spheres.find(effective, "client"), "deny")
		done({ status = 0, stdout = J.encode(effective), stderr = "unknown_list at /spheres/1/deny\n" })
	end
	Store.view(w.io, {}, HOME)
	local view = Store.view(w.io, {}, HOME)
	local problem = view.reg.problems[1]
	-- New project stops only on a link issue.
	check("a linked child's bad list is a problem of the file, not a link issue", view.link_issue == nil
		and #view.reg.problems == 1 and problem.code == "unknown_list" and problem.at == "/spheres/1/deny")
	local seeded = Store.view(w.io, { J.decode('{"name":"x","projects_folder":"~/x"}') }, HOME)
	check("a pending seed keeps the problem", seeded.pending.x == true and #seeded.reg.problems == 1)
end

do
	-- A mount that stands still stops the resolver: it goes after the other paths.
	Spheres.checkout_source("/elsewhere", { exists = function() return false end }, "/mount-home", nil, function(path) return path end)
	local asked
	Store.refresh_paths({ now = function() return 0 end, plugin_dir = "/p", getenv = function() return nil end,
		run = function(_, opts, done) asked = opts.stdin; done({ stdout = "" }) end } :: any,
		Store.path_cache(), { "/mount-home/checkouts", "/a", "/mount-home/checkouts/x", "/b" }, false)
	check("paths in the ovnfs mount are resolved after the other paths", asked == "/a\0/b\0/mount-home/checkouts\0/mount-home/checkouts/x\0", tostring(asked))
end

do
	-- A write waits out a transient resolver failure instead of refusing the edit.
	Store.reset()
	local w = world(ENV)
	local input = [[{"version":2,"owner":"tools","spheres":[{"name":"a"},{"name":"client"}],
		"editors":{"simul":{"based_on":{"client":{"sphere":"a"}}}}}]]
	w.files[REG] = input
	local resolves, writes = 0, 0
	local first
	local disk_run = w.io.run
	w.io.run = function(argv, opts, done)
		if argv[6] == "--resolve" then
			resolves += 1
			if resolves == 1 then first = done; return end
			-- Answer with the policy the bytes encode, as the real resolver does.
			done({ status = 0, stdout = J.encode(J.decode(opts.stdin)) })
			return
		end
		writes += 1
		disk_run(argv, opts, done)
	end
	local result_ok, result_why
	Store.view(w.io, {}, HOME)
	Store.change(w.io, {}, HOME, function(tree) return (select(2, Spheres.add(tree, "~/source", HOME))) end,
		function(ok, why) result_ok, result_why = ok, why end)
	check("the queued write waits for the active view read", result_ok == nil and writes == 0)
	first({ status = 1, timed_out = true, stdout = "", stderr = "" })
	check("the first queued write survives the timeout on identical bytes", result_ok and resolves == 2 and writes == 1
		and Spheres.find(J.decode(w.files[REG]), "source") ~= nil, tostring(result_why))
	Store.reset()
end

do
	-- A transient resolver failure is not a fact about the policy: the same bytes
	-- read again and succeed. A policy error stays until the bytes change.
	local function fresh(kind)
		Store.reset()
		local w = world(ENV)
		local input = [[{"version":2,"owner":"tools","spheres":[{"name":"a"},{"name":"client"}],
			"editors":{"simul":{"based_on":{"client":{"sphere":"a"}}}}}]]
		w.files[REG] = input
		local runs = 0
		w.runs_ = function() return runs end
		-- An explicit clock: the outer cache expires at CACHE_MS, the graph retries at RETRY_MS.
		w.io.now = function(): number return w.clock end
		w.io.run = function(argv, opts, done)
			assert(argv[6] == "--resolve" and opts.stdin == input)
			runs += 1
			if runs == 1 then
				if kind == "transient" then done({ status = 1, timed_out = true, stdout = input:sub(1, 20) })
				elseif kind == "partial" then done({ status = 0, stdout = input:sub(1, 20) })
				elseif kind == "start" then error("cannot start")
				-- The resolver prints the policy it read and names the problems on stderr.
				else done({ status = 1, stdout = input, stderr = "based_on_cycle at /a; invalid_based_on at /b\n" }) end
				return
			end
			done({ status = 0, stdout = input })
		end
		return w
	end
	local w = fresh("transient")
	local view = Store.view(w.io, {}, HOME)
	check("a failed resolver read blocks the view (transient)", not view.writable and view.link_issue ~= nil and w.runs_() == 1)
	w.clock = w.clock + Store.CACHE_MS + 1
	view = Store.view(w.io, {}, HOME)
	check("a transient failure is reused before its retry interval", w.runs_() == 1 and not view.writable)
	w.clock = w.clock + Store.RETRY_MS
	view = Store.view(w.io, {}, HOME)
	check("a transient failure reads again after the interval, on the same bytes", w.runs_() == 2 and view.writable and view.link_issue == nil)
	-- Refresh reads it again at once, without waiting for the interval.
	for _, kind in { "transient", "partial", "start" } do
		w = fresh(kind)
		view = Store.view(w.io, {}, HOME)
		check("the view blocks on " .. kind, not view.writable and view.link_issue ~= nil)
		Store.forget()
		view = Store.view(w.io, {}, HOME)
		check("Refresh retries " .. kind .. " on identical bytes", w.runs_() == 2 and view.writable)
	end
	w = fresh("policy")
	view = Store.view(w.io, {}, HOME)
	check("a policy error blocks the view", not view.writable and view.link_issue ~= nil and w.runs_() == 1)
	check("the read-only reason names no resolver code", view.readonly == "Sphere links form a cycle at /a; A sphere link is not valid at /b", view.readonly)
	check("every diagnostic uses the page terms", Store.link_text(view.link_issue) == "Sphere links form a cycle at /a; A sphere link is not valid at /b")
	w.clock = w.clock + Store.CACHE_MS + Store.RETRY_MS + 1
	view = Store.view(w.io, {}, HOME)
	check("a policy error is not retried on the same bytes", w.runs_() == 1 and not view.writable)
	Store.forget()
	w.clock = w.clock + Store.CACHE_MS + 1
	view = Store.view(w.io, {}, HOME)
	check("Refresh does not replace a policy error with a new read", w.runs_() == 1 and not view.writable)
	Store.reset()
end

do
	local at, reply = 0, nil
	local reads = {}
	local io = { now = function() return at end, plugin_dir = "/plugin",
		run = function(argv, opts: any, done)
			assert(argv[3] == "--folders" and argv[4] == nil)
			local paths = {}
			for path in string.gmatch(opts.stdin, "([^%z]+)%z") do table.insert(paths, path) end
			table.insert(reads, #paths)
			if reply ~= nil then
				done(reply)
			else
				local out = {}
				for _, path in paths do table.insert(out, "/real" .. path .. "\0") end
				done({ status = 0, stdout = table.concat(out) })
			end
		end }
	local cache = Store.path_cache()
	local batch = {}
	for i = 1, 4000 do Store.lookup_path(cache, "/archive/" .. i, at, batch) end
	Store.refresh_paths(io, cache, batch, false)
	check("the resolver refreshes 4000 archived folders in bounded batches", #reads > 1
		and math.max(table.unpack(reads)) < 4000 and cache.values["/archive/4000"] == "/real/archive/4000")
	at += Store.PATH_MS
	batch = {}
	Store.lookup_path(cache, "/archive/1", at, batch)
	Store.lookup_path(cache, "/archive/2", at, batch)
	reply = { status = -1, stdout = "/changed/1\0/unfinished" }
	Store.refresh_paths(io, cache, batch, false)
	batch = {}
	local first = Store.lookup_path(cache, "/archive/1", at, batch)
	local second = Store.lookup_path(cache, "/archive/2", at, batch)
	check("a timed-out batch updates the prefix and retries the old value of the omitted record",
		first == "/changed/1" and second == "/real/archive/2" and #batch == 1 and batch[1] == "/archive/2")
	reply = { status = 0, stdout = "\0" }
	Store.refresh_paths(io, cache, batch, false)
	batch = {}
	check("an explicit empty record clears the old value and does not retry it immediately",
		Store.lookup_path(cache, "/archive/2", at, batch) == nil and #batch == 0)
end

-- Current policy follows a retargeted link without waiting for the view
-- cache. A failed resolution must not return the old policy.
do
	local w = world({ HOME = HOME })
	local first, second = "/tmp/first-spheres", "/tmp/second-spheres"
	w.files[REG], w.files[first], w.files[second] = "link", "first", "second"
	local read = w.io.fs.read
	w.io.fs.read = function(path, cap)
		if path == REG then error("not a regular file") end
		return read(path, cap)
	end
	local target = first
	w.io.run = function(argv, _, done)
		assert(argv[3] == "--resolve" and argv[4] == REG)
		done(if target then { status = 0, stdout = target .. "\nlink\n" } else { status = 2 })
	end
	local function expect(text, failed)
		local invoked = false
		Store.read_latest(w.io, REG, function(current, why)
			invoked = true
			check("fresh symlink read returns the current target", current == text and (why ~= nil) == failed)
		end)
		assert(invoked)
	end
	expect("first", false)
	target = second
	expect("second", false)
	target = nil
	expect(nil, true)
end

-- A linked spheres file (a second host after `kit init --existing`, a
-- devbox generation): Tern's bounded read refuses the link and `exists`
-- follows it. `target` is where the link points; nil makes the resolver fail.
local function linked_world()
	Store.reset()
	local w = world(ENV)
	local clock = 0
	w.io.now = function() return clock end
	local read = w.io.fs.read
	w.io.fs.read = function(path, cap)
		if path == REG and w.link then error("not a regular file") end
		return read(path, cap)
	end
	w.link, w.resolves, w.queue = true, 0, {}
	w.io.run = function(argv, _, done)
		assert(argv[3] == "--resolve" and argv[4] == REG)
		w.resolves += 1
		local answer = if w.link then { status = 0, stdout = w.target .. "\nlink\n" } else { status = 0, stdout = REG .. "\nfile\n" }
		if w.hold then table.insert(w.queue, function() done(answer) end) else done(answer) end
	end
	w.tick = function(ms) clock += ms end
	return w
end
local function policy(name) return '{"version":2,"owner":"tools","spheres":[{"name":"' .. name .. '"}]}' end

-- A cold view waits for the link, shows loading to every page, then the
-- target's policy; each waiting view redraws exactly once.
do
	local w = linked_world()
	w.target, w.hold = "/kit/a.json", true
	w.files["/kit/a.json"] = policy("kit")
	local a, b = 0, 0
	local function view_a() a += 1 end
	local view = Store.view(w.io, {}, HOME, view_a)
	check("a cold linked view shows loading, not an empty policy", view.exists and not view.writable
		and view.link_pending and view.link_issue ~= nil and not view.reg.present and a == 0)
	Store.view(w.io, {}, HOME, function() b += 1 end)
	Store.view(w.io, {}, HOME, view_a)
	check("views that meet the cached loading view do not start a second resolve", w.resolves == 1)
	w.queue[1]()
	check("each waiting view redraws once", a == 1 and b == 1)
	view = Store.view(w.io, {}, HOME)
	check("the redrawn view reads the link target's policy", view.writable and not view.link_pending
		and #view.reg.spheres == 1 and view.reg.spheres[1].name == "kit")
end

-- A link moved to another readable target shows the new policy after PATH_MS.
do
	local w = linked_world()
	w.target = "/kit/a.json"
	w.files["/kit/a.json"], w.files["/kit/b.json"] = policy("old"), policy("new")
	check("the first target shows", Store.view(w.io, {}, HOME).reg.spheres[1].name == "old")
	w.target = "/kit/b.json"
	w.tick(Store.CACHE_MS)
	check("a fresh target is not checked again", Store.view(w.io, {}, HOME).reg.spheres[1].name == "old" and w.resolves == 1)
	w.tick(Store.PATH_MS)
	local woken = 0
	local view = Store.view(w.io, {}, HOME, function() woken += 1 end)
	check("a retargeted link shows the new target's policy", view.reg.spheres[1].name == "new" and w.resolves == 2)
	-- A target that goes away is followed again at once, not after PATH_MS.
	w.files["/kit/b.json"], w.files["/kit/c.json"], w.target = nil, policy("third"), "/kit/c.json"
	w.tick(Store.CACHE_MS)
	view = Store.view(w.io, {}, HOME)
	check("a cached target that vanished re-resolves at once", view.reg.spheres[1].name == "third" and w.resolves == 3)
	w.files["/kit/c.json"] = nil
	w.tick(Store.CACHE_MS)
	view = Store.view(w.io, {}, HOME)
	check("a target that stays missing resolves once per view and reports the dangling link", w.resolves == 4
		and string.find(view.readonly, "does not exist", 1, true) ~= nil and view.link_issue ~= nil)
end

-- A plain file that a link later replaces: the link is followed at once.
do
	local w = linked_world()
	w.link = false
	w.files[REG] = policy("plain")
	check("a plain file reads without the resolver", Store.view(w.io, {}, HOME).reg.spheres[1].name == "plain" and w.resolves == 0)
	w.link, w.target = true, "/kit/a.json"
	w.files["/kit/a.json"] = policy("kit")
	w.tick(Store.CACHE_MS)
	check("a link that replaces the file shows its target", Store.view(w.io, {}, HOME).reg.spheres[1].name == "kit")
end

-- An absent file under a linked folder (macOS /tmp is /private/tmp) is a first
-- run; only a link whose target is missing is dangling.
do
	Store.reset()
	local w = world(ENV)
	local view = Store.view(w.io, {}, HOME)
	check("an absent file under /tmp is an empty, writable start", not view.exists and view.writable and view.readonly == nil)
	local l = linked_world()
	l.target = "/kit/gone.json"
	view = Store.view(l.io, {}, HOME)
	check("a dangling link reports the missing target, not an empty policy", not view.writable and not view.reg.present
		and string.find(view.readonly, "/kit/gone.json", 1, true) ~= nil and string.find(view.readonly, "does not exist", 1, true) ~= nil)
end

T.done()
