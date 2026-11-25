--!nonstrict
-- Run with: luau tests/areas_file.test.luau
-- The areas file's reads and writes (lib/areas_file.luau) on an in-memory
-- disk and a fake tools/areas-write.sh: the sandbox guard on the path, the
-- pending seed and its marker, `owner: "hand"`, a held lock, and a change
-- another program made between Simul's read and its write (its keys
-- survive). tests/areas_write.test.sh runs the real script.
local J = require("../lib/ojson")
local Areas = require("../lib/areas")
local Store = require("../lib/areas_file")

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
local REG = "/tmp/xdg/simul/areas.json"

-- An in-memory disk and a script that acts as tools/areas-write.sh does.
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
	check("no XDG_CONFIG_HOME: ~/.config/simul/areas.json", p ~= nil and p.areas_file == HOME .. "/.config/simul/areas.json")
	check("XDG_CONFIG_HOME moves it", (Store.paths(function(n: string): string? return ENV[n] end)).areas_file == REG)
	local off, why = Store.paths(function(n: string): string?
		return ({ HOME = HOME, SIMUL_FIXTURE = "1" }) [n]
	end)
	check("a sandbox with no XDG_CONFIG_HOME has no areas file (never the real one)", off == nil and why ~= nil)
	local off2 = Store.paths(function(n: string): string?
		return ({ HOME = HOME, SIMUL_FIXTURE = "1", XDG_CONFIG_HOME = HOME .. "/.config" }) [n]
	end)
	check("a sandbox whose XDG_CONFIG_HOME is the real folder has no areas file", off2 == nil)
	local temp = Store.paths(function(n: string): string?
		return ({ HOME = HOME, SIMUL_FIXTURE = "1", XDG_CONFIG_HOME = "/tmp/ar-x/config" }) [n]
	end)
	check("a sandbox with a temp XDG_CONFIG_HOME uses it", temp ~= nil and temp.areas_file == "/tmp/ar-x/config/simul/areas.json")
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
	check("no file: the seed is pending in the view", not v.exists and v.writable and v.pending.dev == true and #v.reg.areas == 1)
	check("no file: viewing writes nothing", w.files[REG] == nil and w.runs == 0)
	local ok = write(w, entries, function(tree)
		return (select(2, Areas.add(tree, "~/@pim", HOME)))
	end)
	local tree = J.decode(w.files[REG] or "null")
	check("the first write makes an owner tools areas file", ok and J.get(tree, "owner") == "tools" and J.number(J.get(tree, "version")) == 1)
	check("it holds the seed (from: seed) and the change", J.get(Areas.find(tree, "dev"), "from") == "seed" and Areas.find(tree, "pim") ~= nil)
	check("it sets the seed marker", Areas.editor_value(tree, "seeded") == 1)
	check("the file ends with a newline and has two-space indents", string.sub(w.files[REG], -1) == "\n" and string.find(w.files[REG], '\n  "owner"', 1, true) ~= nil)
	-- The person deletes the seeded area: it never comes back.
	write(w, entries, function(t)
		Areas.remove(t, "dev")
		return nil
	end)
	write(w, entries, function(t)
		Areas.set_editor(t, "mode", "pattern")
		return nil
	end)
	local after = J.decode(w.files[REG])
	check("a seeded area the person deleted does not come back", Areas.find(after, "dev") == nil and Areas.find(after, "pim") ~= nil)
	local v2 = Store.view(w.io, entries, HOME)
	check("a seeded areas file shows nothing pending", next(v2.pending) == nil and v2.seeded and v2.mode == "pattern")
end

-- An existing areas file without the marker: the seed adds only what it lacks.
do
	Store.reset()
	local w = world(ENV)
	w.files[REG] = '{\n  "version": 1,\n  "owner": "tools",\n  "areas": [\n    { "name": "development", "paths": ["~/@dev"] }\n  ]\n}\n'
	local entries = Store.seed_entries("~/@dev", "~/code", HOME)
	local v = Store.view(w.io, entries, HOME)
	check("the seed skips a folder a area has as its projects folder", v.pending.dev == nil and v.pending.code == true and #v.reg.areas == 2)
end

-- A area with no name (areas-file.json's case): the seed and a write skip it
-- as a key, keep it in the file, and the queue is free after (review of 29c966b).
do
	Store.reset()
	local w = world(ENV)
	w.files[REG] = '{\n  "version": 1,\n  "owner": "tools",\n  "areas": [\n    { "paths": ["~/f"] },\n    { "name": "pim", "paths": ["~/@pim"] }\n  ]\n}\n'
	local entries = Store.seed_entries("~/@dev", nil, HOME)
	local ok_view, v = pcall(Store.view, w.io, entries, HOME)
	check("a nameless area: the view reads, the seed is pending", ok_view and v.pending.dev == true, tostring(v))
	local ok, why = write(w, entries, function(t)
		return (select(2, Areas.add(t, "~/@x", HOME)))
	end)
	local t = J.decode(w.files[REG])
	local nameless = 0
	for _, node in J.get(t, "areas").items do
		if J.get(node, "name") == nil then
			nameless += 1
		end
	end
	check("a nameless area: the write lands and keeps it", ok == true and nameless == 1 and Areas.find(t, "dev") ~= nil and Areas.find(t, "x") ~= nil, tostring(why))
	check("a nameless area: the queue is free after", not Store.busy())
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
	local text = '{ "version": 1, "owner": "hand", "areas": [ { "name": "pim", "paths": ["~/@pim"] } ] }\n'
	w.files[REG] = text
	local entries = Store.seed_entries("~/@dev", nil, HOME)
	local v = Store.view(w.io, entries, HOME)
	check("owner hand: the view is read only and says why", not v.writable and v.readonly ~= nil and string.find(v.readonly, "hand", 1, true) ~= nil and next(v.pending) == nil)
	local ok, why = write(w, entries, function(t)
		return (select(2, Areas.add(t, "~/@x", HOME)))
	end)
	check("owner hand: a write is refused and the file is unchanged", ok == false and why ~= nil and w.files[REG] == text and w.runs == 0)
end

-- Another version: read as absent, never written.
do
	Store.reset()
	local w = world(ENV)
	local text = '{ "version": 2, "owner": "tools", "areas": [] }\n'
	w.files[REG] = text
	local v = Store.view(w.io, {}, HOME)
	check("version 2: read as absent, says why, read only", not v.reg.present and v.readonly ~= nil and not v.writable)
	local ok = write(w, {}, function(t)
		return (select(2, Areas.add(t, "~/@x", HOME)))
	end)
	check("version 2: never written", ok == false and w.files[REG] == text)
end

-- A change another program made between Simul's read and its write: the
-- script finds the file changed (exit 4); Simul reads again and changes the
-- new text, so the other program's keys survive.
do
	Store.reset()
	local w = world(ENV)
	w.files[REG] = '{\n  "version": 1,\n  "owner": "tools",\n  "areas": [],\n  "editors": { "simul": { "seeded": 1 } }\n}\n'
	w.before_compare = function(files)
		local t = J.decode(files[REG])
		J.set(t, "restricted", J.obj())
		J.set(J.get(t, "restricted"), "training-routes", J.obj())
		Areas.add(t, "~/@research", HOME)
		J.set(Areas.find(t, "research"), "allow", J.arr({ "training-routes" }))
		J.set(t, "x-cli", "kept")
		files[REG] = J.encode(t)
	end
	local ok = write(w, {}, function(t)
		return (select(2, Areas.add(t, "~/@dev", HOME)))
	end)
	local tree = J.decode(w.files[REG])
	check("a change between two reads: the write tries again and succeeds", ok == true and w.runs == 2)
	check("the other program's keys survive", J.get(tree, "x-cli") == "kept" and J.get(J.get(tree, "restricted"), "training-routes") ~= nil
		and J.get(Areas.find(tree, "research"), "allow") ~= nil and Areas.find(tree, "dev") ~= nil, w.files[REG])
end

-- A held lock: the reason goes to the person, nothing is written.
do
	Store.reset()
	local w = world(ENV)
	w.lock_pid = 4242
	local ok, why = write(w, {}, function(t)
		return (select(2, Areas.add(t, "~/@dev", HOME)))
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
	w.files[REG] = '{\n  "version": 1,\n  "owner": "tools",\n  "areas": [],\n  "editors": {\n    "simul": {\n      "seeded": 1\n    }\n  }\n}\n'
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
		return (select(2, Areas.add(t, "~/a", HOME)))
	end, function()
		table.insert(order, "a")
	end)
	Store.change(w.io, {}, HOME, function(t)
		return (select(2, Areas.add(t, "~/b", HOME)))
	end, function()
		table.insert(order, "b")
	end)
	check("a second write waits while one is in flight", Store.busy() and #pending == 1)
	table.remove(pending, 1)()
	table.remove(pending, 1)()
	local tree = J.decode(w.files[REG])
	check("queued writes both land, in order", table.concat(order, ",") == "a,b" and Areas.find(tree, "a") ~= nil and Areas.find(tree, "b") ~= nil)
end

-- Mode mappings survive every existing editor operation through the writer.
do
	Store.reset()
	local w = world(ENV)
	w.files[REG] = J.encode(J.decode([[{ "version": 1, "owner": "tools", "areas": [
		{ "name": "dev", "paths": ["~/@dev"], "modes": ["Work"] },
		{ "name": "pim", "paths": ["~/@pim"], "modes": ["Personal", "Do Not Disturb"] },
		{ "name": "a", "paths": ["~/p/a"], "from": "pattern", "modes": ["Reading"] },
		{ "name": "b", "paths": ["~/p/b"], "from": "pattern", "modes": ["Work"] }
	], "editors": { "simul": { "seeded": 1 } } }]]))
	local function modes_of(name)
		for _, d in Areas.read(w.files[REG]).areas do
			if d.name == name then return table.concat(d.modes, ",") end
		end
		return "(gone)"
	end
	check("modes: first appearance order without duplicates", table.concat(Areas.modes(Areas.read(w.files[REG])), ",") == "Work,Personal,Do Not Disturb,Reading")
	check("modes: no areas file means no names", #Areas.modes(Areas.read(nil)) == 0)
	local ok1 = write(w, {}, function(t) return Areas.rename(t, "dev", "code") end)
	check("modes: a rename keeps the list", ok1 == true and modes_of("code") == "Work")
	local seen: { string } = {}
	for _, a in Areas.read(w.files[REG]).areas do table.insert(seen, a.name) end
	local ok2 = write(w, {}, function(t)
		return if Areas.place(t, "pim", seen[1], seen) then nil else "not placed"
	end)
	check("modes: a move keeps the list", ok2 == true and modes_of("pim") == "Personal,Do Not Disturb" and Areas.read(w.files[REG]).areas[1].name == "pim")
	local ok3 = write(w, {}, function(t)
		Areas.sync_pattern(t, { "~/p/a", "~/p/c" }, HOME)
		return nil
	end)
	check("modes: a pattern re-expand keeps a matched area's list", ok3 == true and modes_of("a") == "Reading")
	check("modes: an unmatched pattern area stays for its list without its mark", modes_of("b") == "Work"
		and J.get(Areas.find(J.decode(w.files[REG]), "b"), "from") == nil)
	check("modes: the new pattern area has none", modes_of("c") == "")
	local ok4 = write(w, {}, function(t) return Areas.toggle_mode(t, "pim", "Personal") end)
	check("modes: removing one preserves the other lists", ok4 == true and modes_of("pim") == "Do Not Disturb" and modes_of("code") == "Work" and modes_of("a") == "Reading")
	local ok5 = write(w, {}, function(t) return Areas.toggle_mode(t, "pim", "Do Not Disturb") end)
	check("modes: the last removal deletes the key", ok5 == true and J.get(Areas.find(J.decode(w.files[REG]), "pim"), "modes") == nil)
	local ok6 = write(w, {}, function(t) return Areas.toggle_mode(t, "pim", "Personal") end)
	check("modes: adding to an absent list", ok6 == true and modes_of("pim") == "Personal")
	local before, runs = w.files[REG], w.runs
	local missing = write(w, {}, function(t) return Areas.toggle_mode(t, "gone", "Work") end)
	check("modes: a missing area refuses without writing", missing == false and w.files[REG] == before and w.runs == runs)
	local empty = write(w, {}, function(t) return Areas.toggle_mode(t, "pim", "") end)
	check("modes: an empty name refuses without writing", empty == false and w.files[REG] == before and w.runs == runs)
	w.files[REG] = string.gsub(before, '"owner": "tools"', '"owner": "hand"')
	local hand = w.files[REG]
	local ok7 = write(w, {}, function(t) return Areas.toggle_mode(t, "code", "Reading") end)
	check("modes: owner hand refuses without writing", ok7 == false and w.files[REG] == hand and w.runs == runs)
end

do
	local tree = J.decode([[{"version":1,"owner":"tools","areas":[
		{"name":"dev","paths":["~/dev"],"modes":["Work",false,"",17,"Work","work"],"unknown":{"z":1,"a":2}},
		{"name":"pim","paths":["~/pim"],"modes":false}
	]}]])
	check("modes: reader skips invalid entries and preserves exact names", table.concat(Areas.modes(Areas.read(J.encode(tree))), ",") == "Work,work")
	local unknown = J.encode(J.get(Areas.find(tree, "dev"), "unknown"))
	Areas.toggle_mode(tree, "dev", "Work")
	check("modes: removal drops all exact duplicates only", J.encode(J.get(Areas.find(tree, "dev"), "modes")) == J.encode(J.arr({ false, "", J.num(17), "work" })))
	check("modes: unrelated ordered keys stay intact", J.encode(J.get(Areas.find(tree, "dev"), "unknown")) == unknown)
	Areas.toggle_mode(tree, "pim", "Work")
	check("modes: a non-list becomes a list on add", J.encode(J.get(Areas.find(tree, "pim"), "modes")) == J.encode(J.arr({ "Work" })))
end

-- A retained pattern area loses its `from` mark, but not the reason it
-- stayed. Simul owns that fact in its editor metadata, never on the area.
do
	Store.reset()
	local w = world(ENV)
	w.io.fs.list = function() return {} end
	w.files[REG] = J.encode(J.decode([[{"version":1,"owner":"tools","areas":[
		{"name":"mapped","paths":["~/mapped"],"from":"pattern","modes":["Work"],"unknown":{"z":1,"a":2}},
		{"name":"folders","paths":["~/folders","~/extra"],"from":"pattern"},
		{"name":"plain","paths":["~/plain"],"from":"pattern"},
		{"name":"manual","paths":["~/manual"],"modes":["Work"]},
		{"name":"matched","paths":["~/matched"],"from":"pattern","allow":["g"]},
		{"name":"invalid-path","paths":[],"from":"pattern","deny":["l"]},
		{"name":"Bad Name","paths":["~/bad"],"from":"pattern","unknown":true}
	],"editors":{"other":{"z":1},"simul":{"seeded":1,"other":"keep"}}}]]))
	local mapped = J.copy(Areas.find(J.decode(w.files[REG]), "mapped"))
	J.del(mapped, "from")
	local ok = write(w, {}, function(t)
		Areas.sync_pattern(t, { "~/matched" }, HOME)
		return nil
	end)
	local tree = J.decode(w.files[REG])
	check("retained: other keys and extra folders get persistent reasons", ok == true
		and Areas.editor_value(tree, "pattern-kept:mapped") == true and Areas.editor_value(tree, "pattern-kept:folders") == true)
	check("retained: only the area marker changes", J.encode(Areas.find(tree, "mapped")) == J.encode(mapped))
	check("retained: unrelated editor keys survive", Areas.editor_value(tree, "other") == "keep" and J.number(J.get(J.get(J.get(tree, "editors"), "other"), "z")) == 1)
	check("retained: an unmatched plain area goes without a reason", Areas.find(tree, "plain") == nil and Areas.editor_value(tree, "pattern-kept:plain") == nil)
	check("retained: matching and manual areas have no reason", Areas.editor_value(tree, "pattern-kept:matched") == nil
		and J.get(Areas.find(tree, "matched"), "from") == "pattern" and Areas.editor_value(tree, "pattern-kept:manual") == nil)
	check("retained: no valid projects folder still keeps other keys", Areas.editor_value(tree, "pattern-kept:invalid-path") == true)
	check("retained: invalid names get no editor reason", Areas.editor_value(tree, "pattern-kept:Bad Name") == nil)
	write(w, {}, function(t) Areas.sync_pattern(t, { "~/matched" }, HOME); return nil end)
	tree = J.decode(w.files[REG])
	check("retained: another expansion keeps the reason after the marker is gone", Areas.editor_value(tree, "pattern-kept:mapped") == true)

	local B = require("../lib/areas_editor")
	local U = require("../lib/ui")
	local Fake = require("./helpers/fake_ui")
	U.use(Fake.ui)
	B.use(w.io)
	local ctx = { ui = {}, settings = { actions = {} }, now = 0 }
	local function page()
		return U.div("", B.settings_page(ctx), "body")
	end
	local list = page()
	local row = Fake.by_key(list, "row-1011")
	local info = Fake.by_key(row, "info-retained-mapped")
	check("retained: Areas row has one info icon after reading the file", info ~= nil and #Fake.all(row, function(n) return n.k == "icon" and n.p.name == "info" end) == 1)
	check("retained: reason is only behind info, not visible prose", info ~= nil
		and string.find(Fake.text(row), "no longer matches", 1, true) == nil)
	require("../lib/info").act(ctx.ui, "info", "retained:mapped")
	check("retained: info opens the reason beside its icon", string.find(Fake.text(Fake.by_key(Fake.by_key(page(), "row-1011"), "info-retained-mapped")), "other keys or folders", 1, true) ~= nil)
	require("../lib/info").act(ctx.ui, "info", "retained:mapped")
	check("retained: a manual row has no info reason", Fake.by_key(Fake.by_key(list, "row-1013"), "info-retained-mapped") == nil)
	B.act(ctx, nil, "bx-del", "1", function() return false end)
	check("retained: removing a area removes its reason", Areas.editor_value(J.decode(w.files[REG]), "pattern-kept:mapped") == nil)
	B.act(ctx, nil, "bx-undo", nil, function() return false end)
	check("retained: undo restores the area and its reason", Areas.find(J.decode(w.files[REG]), "mapped") ~= nil
		and Areas.editor_value(J.decode(w.files[REG]), "pattern-kept:mapped") == true)
	write(w, {}, function(t) Areas.set_editor(t, "mode", "pattern"); return nil end)
	local pattern = page()
	local retained = Fake.by_key(pattern, "retained-mapped")
	check("retained: pattern mode shows a plain area row with info", retained ~= nil and Fake.by_key(retained, "info-retained-mapped") ~= nil
		and Fake.text(retained) == "mapped" and #Fake.by_class(retained, "ar-chip") == 0)
	check("retained: pattern summary does not repeat retained areas", string.find(Fake.text(Fake.by_key(pattern, "others")), "mapped", 1, true) == nil)
	w.files[REG] = string.gsub(w.files[REG], '"owner": "tools"', '"owner": "hand"')
	Store.forget()
	check("retained: read-only Areas keeps the info reason", Fake.by_key(Fake.by_key(page(), "retained-mapped"), "info-retained-mapped") ~= nil)
	w.files[REG] = string.gsub(w.files[REG], '"owner": "hand"', '"owner": "tools"')
	write(w, {}, function(t)
		Areas.set_editor(t, "mode", "list")
		Areas.set_editor(t, "pattern-kept:manual", false)
		return Areas.rename(t, "mapped", "renamed")
	end)
	tree = J.decode(w.files[REG])
	check("retained: rename moves the editor reason", Areas.editor_value(tree, "pattern-kept:mapped") == nil and Areas.editor_value(tree, "pattern-kept:renamed") == true)
	check("retained: false metadata is not a reason", Fake.by_key(Fake.by_key(page(), "row-1013"), "retained") == nil)
	write(w, {}, function(t) Areas.set_editor(t, "mode", "pattern"); return nil end)
	local false_pattern = page()
	check("retained: pattern mode ignores false metadata", Fake.by_key(false_pattern, "retained-manual") == nil
		and string.find(Fake.text(Fake.by_key(false_pattern, "others")), "manual", 1, true) ~= nil)
	write(w, {}, function(t) Areas.set_editor(t, "mode", "list"); return nil end)
	B.act(ctx, nil, "bx-del", "3", function() return false end)
	B.act(ctx, nil, "bx-undo", nil, function() return false end)
	check("retained: undo preserves false metadata exactly", Areas.editor_value(J.decode(w.files[REG]), "pattern-kept:manual") == false)
	write(w, {}, function(t)
		Areas.sync_pattern(t, { "~/mapped", "~/matched" }, HOME)
		return nil
	end)
	tree = J.decode(w.files[REG])
	check("retained: matching again clears the reason without reclaiming ownership", Areas.editor_value(tree, "pattern-kept:renamed") == nil
		and J.get(Areas.find(tree, "renamed"), "from") == nil)
	check("retained: matching another area leaves unmatched reasons intact", Areas.editor_value(tree, "pattern-kept:folders") == true and Areas.editor_value(tree, "pattern-kept:invalid-path") == true)
	write(w, {}, function(t) return Areas.set_projects_folder(t, "folders", "~/new-folder", HOME) end)
	check("retained: a manual projects folder change clears the old reason", Areas.editor_value(J.decode(w.files[REG]), "pattern-kept:folders") == nil)
	B.act(ctx, nil, "bx-del", "1", function() return false end)
	B.act(ctx, nil, "bx-undo", nil, function() return false end)
	check("retained: undo of an ordinary area adds no reason", Areas.find(J.decode(w.files[REG]), "renamed") ~= nil
		and Areas.editor_value(J.decode(w.files[REG]), "pattern-kept:renamed") == nil)
	B.act(ctx, nil, "bx-del", "5", function() return false end)
	write(w, {}, function(t) return (select(2, Areas.add(t, "~/replacement", HOME, "invalid-path"))) end)
	B.act(ctx, nil, "bx-undo", nil, function() return false end)
	tree = J.decode(w.files[REG])
	check("retained: refused undo does not give the replacement a reason", J.get(Areas.find(tree, "invalid-path"), "paths").items[1] == "~/replacement"
		and Areas.editor_value(tree, "pattern-kept:invalid-path") == nil)
end

do
	local tree = J.decode([[{"version":1,"owner":"tools","areas":[
		{"name":"a","paths":["~/a"],"from":"pattern"},
		{"name":"b","paths":["~/b"]},
		{"name":"c","paths":["~/c"]}
	]}]])
	Areas.sync_pattern(tree, { "~/a" }, HOME)
	check("retained: a matched area with no reason adds no metadata", J.get(tree, "editors") == nil)
	Areas.rename(tree, "b", "bee")
	check("retained: an ordinary rename adds no metadata", J.get(tree, "editors") == nil)
	Areas.set_projects_folder(tree, "bee", "~/new", HOME)
	check("retained: an ordinary projects folder change adds no metadata", J.get(tree, "editors") == nil)
	Areas.remove(tree, "c")
	check("retained: an ordinary removal adds no metadata", J.get(tree, "editors") == nil)
end

-- False is an existing editor value, even though it shows no info reason.
do
	local tree = J.decode([[{"version":1,"owner":"tools","areas":[
		{"name":"a","paths":["~/a"]},{"name":"b","paths":["~/b"]},
		{"name":"c","paths":["~/c"]},{"name":"d","paths":["~/d"]}
	],"editors":{"simul":{"pattern-kept:a":false,"pattern-kept:b":false,
		"pattern-kept:c":false,"pattern-kept:d":false}}}]])
	Areas.remove(tree, "a")
	check("retained: removal clears false metadata", Areas.editor_value(tree, "pattern-kept:a") == nil)
	Areas.rename(tree, "b", "bee")
	check("retained: rename moves false metadata exactly", Areas.editor_value(tree, "pattern-kept:b") == nil
		and Areas.editor_value(tree, "pattern-kept:bee") == false)
	Areas.set_projects_folder(tree, "c", "~/new-c", HOME)
	check("retained: projects folder change clears false metadata", Areas.editor_value(tree, "pattern-kept:c") == nil)
	Areas.sync_pattern(tree, { "~/d" }, HOME)
	check("retained: matching clears false metadata", Areas.editor_value(tree, "pattern-kept:d") == nil)
end

if failures > 0 then
	print(failures .. " failed")
end
