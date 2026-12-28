--!strict
-- Pure injected filesystem/kv tests. No real files or runtime are used.
local Store = require("../lib/store")
local Kv = require("../lib/kv")
local C = require("../lib/contracts")
local T = require("./helpers/check")
local check = T.check
local function copy(value: any): any
	if type(value) ~= "table" then return value end
	local out = {}
	for key, item in value do out[key] = copy(item) end
	return out
end
local function fixture(): any
	local f: any = { kv = {}, files = {}, encoded = {}, reads = {}, events = {}, sequence = 0, fail_write = false, fail_pointer = false, fail_get = false }
	f.api = {
		plugin = { data = "/data" },
		json = {
			encode = function(value)
				f.sequence += 1
				local text = "json:" .. tostring(f.sequence)
				f.encoded[text] = copy(value)
				return text
			end,
			decode = function(text)
				assert(f.encoded[text] ~= nil, "invalid JSON")
				return copy(f.encoded[text])
			end,
		},
		kv = {
			get = function(key)
				assert(not f.fail_get, "kv read failure")
				return copy(f.kv[key])
			end,
			set = function(key, value)
				if string.match(key, "^store_v1:") then assert(not f.fail_pointer, "kv write failure") end
				table.insert(f.events, "kv:" .. key)
				f.kv[key] = copy(value)
			end,
		},
		fs = {
			read = function(path, limit)
				table.insert(f.reads, path)
				check("read passes a native byte bound", type(limit) == "number" and limit <= C.LIMIT.store_bytes)
				if f.before_read ~= nil then f.before_read(path) end
				local text = f.files[path]
				assert(type(text) == "string" and #text <= limit, "read failure/oversize")
				return text
			end,
			write = function(path, text)
				assert(not f.fail_write, "file write failure")
				table.insert(f.events, "file:" .. path)
				f.files[path] = text
			end,
			exists = function(path)
				return f.files[path] ~= nil
			end,
			remove = function(path)
				assert(f.files[path] ~= nil, "no such file")
				table.insert(f.events, "remove:" .. path)
				f.files[path] = nil
			end,
			list = function(dir)
				local names = {}
				for path in f.files do
					local name = string.match(path, "^" .. dir .. "/([^/]+)$")
					if name ~= nil then table.insert(names, name) end
				end
				table.sort(names)
				return names
			end,
		},
	}
	return f
end
local function turns(at: number): any
	return { schema = C.SCHEMA, at = at, panes = { ["7"] = { at = at, text = tostring(at) } } }
end
local function selected(f: any): string
	return "/data/" .. f.kv[C.store_key(C.TURNS_KEY)].file
end

do
	local f = fixture()
	local writer, reader = Store.new(f.api), Store.new(f.api)
	writer.set(C.TURNS_KEY, turns(1))
	check("file precedes pointer publication", string.sub(f.events[1], 1, 5) == "file:" and f.events[2] == "kv:" .. C.store_key(C.TURNS_KEY))
	local first_file = selected(f)
	local first = reader.get(C.TURNS_KEY)
	check("valid value reads", first.at == 1)
	check("unchanged pointer reuses value identity", reader.get(C.TURNS_KEY) == first and #f.reads == 1)
	writer.set(C.TURNS_KEY, turns(2))
	check("second write selects the other slot", selected(f) ~= first_file)
	check("reader reads only selected slot", reader.get(C.TURNS_KEY).at == 2 and f.reads[2] == selected(f))
	Store.new(f.api).set(C.TURNS_KEY, turns(3))
	check("reload revision grows and reuses A", f.kv[C.store_key(C.TURNS_KEY)].rev == 3 and selected(f) == first_file)
	check("reload carries the committed value", Store.new(f.api).restore(C.TURNS_KEY).at == 3)
end

do
	local f = fixture()
	local writer, reader = Store.new(f.api), Store.new(f.api)
	writer.set(C.TURNS_KEY, turns(1))
	local good = reader.get(C.TURNS_KEY)
	writer.set(C.TURNS_KEY, turns(2))
	local path, bytes = selected(f), f.files[selected(f)]
	f.files[path] = nil
	check("cold writer refuses to replace an unreadable committed value", not pcall(Store.new(f.api).restore, C.TURNS_KEY))
	check("missing file retains last good", reader.get(C.TURNS_KEY) == good)
	f.files[path] = "partial JSON"
	check("decode error retains last good", reader.get(C.TURNS_KEY) == good)
	check("restore never treats the reader's older fallback as the committed revision", not pcall(reader.restore, C.TURNS_KEY))
	f.files[path] = string.rep("x", C.LIMIT.store_bytes + 1)
	check("oversize read retains last good", reader.get(C.TURNS_KEY) == good)
	f.files[path] = bytes
	local envelope = f.encoded[bytes]
	local valid = copy(envelope.value)
	envelope.value = { schema = C.SCHEMA, at = 2, panes = "wrong" }
	check("bad payload shape retains last good", reader.get(C.TURNS_KEY) == good)
	envelope.value = valid
	local bad_irc = copy(valid)
	bad_irc.panes["7"].start_irc = { id = "bad", from = 7 }
	envelope.value = bad_irc
	check("bad IRC origin retains last good turn facts", reader.get(C.TURNS_KEY) == good)
	envelope.value = valid
	local rev = envelope.rev
	envelope.rev += 2
	check("reused slot envelope rejects a later revision", reader.get(C.TURNS_KEY) == good)
	envelope.rev = rev
	envelope.key = C.PAST_KEY
	check("wrong envelope key retains last good", reader.get(C.TURNS_KEY) == good)
	envelope.key = C.TURNS_KEY
	f.fail_get = true
	check("kv errors retain last good", reader.get(C.TURNS_KEY) == good)
	f.fail_get = false
	check("same pointer retries after errors", reader.get(C.TURNS_KEY).at == 2)
	local pointer = f.kv[C.store_key(C.TURNS_KEY)]
	f.kv[C.store_key(C.TURNS_KEY)] = { file = "../../outside", rev = 3 }
	local count = #f.reads
	check("untrusted pointer paths never reach fs", reader.get(C.TURNS_KEY).at == 2 and #f.reads == count)
	f.kv[C.store_key(C.TURNS_KEY)] = pointer
end

do
	-- kv's lost update (lib/kv.luau) puts a pointer back to an older revision.
	local f = fixture()
	local writer, reader = Store.new(f.api), Store.new(f.api)
	writer.set(C.TURNS_KEY, turns(1))
	local old = copy(f.kv[C.store_key(C.TURNS_KEY)])
	writer.set(C.TURNS_KEY, turns(2))
	local newer = reader.get(C.TURNS_KEY)
	check("reader holds the newer revision", newer.at == 2)
	f.kv[C.store_key(C.TURNS_KEY)] = old
	check("a pointer put back to an older revision never rolls the reader back", reader.get(C.TURNS_KEY) == newer)
	check("restore keeps the newer commit through a pointer rollback", reader.restore(C.TURNS_KEY) == newer)
	writer.set(C.TURNS_KEY, turns(3))
	check("the writer's next revision stays above the one it wrote", f.kv[C.store_key(C.TURNS_KEY)].rev == 3)
	check("and the reader takes it", reader.get(C.TURNS_KEY).at == 3)
end

do
	local f = fixture()
	local writer, key = Store.new(f.api), C.store_key(C.TURNS_KEY)
	writer.set(C.TURNS_KEY, turns(1))
	local first = f.kv[key]
	writer.set(C.TURNS_KEY, turns(2))
	local committed = selected(f)
	f.kv[key] = first
	local set = f.api.kv.set
	local refused = false
	f.api.kv.set = function(name, value)
		if name == key and value.rev == 3 then
			refused = true
			error("publication failed")
		end
		set(name, value)
	end
	local ok = pcall(writer.set, C.TURNS_KEY, turns(3))
	check("rollback repairs the pointer before staging a revision that fails publication",
		not ok and refused and selected(f) == committed and f.kv[key].rev == 2)
	Kv.check(f.api)
	check("a cold reader can still restore the last commit", Store.new(f.api).restore(C.TURNS_KEY).at == 2)
end

do
	local f = fixture()
	local writer, key = Store.new(f.api), C.store_key(C.TURNS_KEY)
	writer.set(C.TURNS_KEY, turns(1))
	local first = f.kv[key]
	writer.set(C.TURNS_KEY, turns(2))
	f.kv[key], f.fail_pointer = first, true
	local before = #f.events
	check("a failed rollback repair stops before either slot changes",
		not pcall(writer.set, C.TURNS_KEY, turns(3)) and #f.events == before)
	f.fail_pointer = false
	Kv.check(f.api)
	check("a later repair restores the committed revision for a cold reader", Store.new(f.api).restore(C.TURNS_KEY).at == 2)
end

do
	-- The same lost update, then a writer that starts fresh (a reload) before
	-- Kv.check repairs the pointer: its first revision must pass every slot's,
	-- or it reuses the revision and slot the reader already holds.
	local f = fixture()
	local writer, reader = Store.new(f.api), Store.new(f.api)
	writer.set(C.TURNS_KEY, turns(1))
	local old = copy(f.kv[C.store_key(C.TURNS_KEY)])
	writer.set(C.TURNS_KEY, turns(2))
	check("reader holds revision 2", reader.get(C.TURNS_KEY).at == 2)
	f.kv[C.store_key(C.TURNS_KEY)] = old
	Store.new(f.api).set(C.TURNS_KEY, turns(3))
	check("a fresh writer after the lost update writes above the slot's revision", f.kv[C.store_key(C.TURNS_KEY)].rev == 3, tostring(f.kv[C.store_key(C.TURNS_KEY)].rev))
	check("and the reader takes the fresh writer's value", reader.get(C.TURNS_KEY).at == 3)
	local fresh = Store.new(f.api)
	fresh.set(C.TURNS_KEY, turns(4))
	local count = #f.reads
	fresh.set(C.TURNS_KEY, turns(5))
	check("a writer reads the slots only at its first write of a key", #f.reads == count and f.kv[C.store_key(C.TURNS_KEY)].rev == 5)
	-- The same, with the slot the reader holds unreadable to the fresh writer.
	local g = fixture()
	local w2, r2 = Store.new(g.api), Store.new(g.api)
	w2.set(C.TURNS_KEY, turns(1))
	local first = copy(g.kv[C.store_key(C.TURNS_KEY)])
	w2.set(C.TURNS_KEY, turns(2))
	check("second reader holds revision 2", r2.get(C.TURNS_KEY).at == 2)
	local held_path = selected(g)
	g.kv[C.store_key(C.TURNS_KEY)] = first
	local fresh2 = Store.new(g.api)
	g.before_read = function(path)
		if path == held_path then error("read failure") end
	end
	fresh2.set(C.TURNS_KEY, turns(3))
	g.before_read = nil
	check("a fresh writer that cannot read a slot writes far above any counted revision", g.kv[C.store_key(C.TURNS_KEY)].rev > 1000, tostring(g.kv[C.store_key(C.TURNS_KEY)].rev))
	check("and the reader takes that value", r2.get(C.TURNS_KEY).at == 3)
	-- A slot envelope a reader would reject (no schema) gives the scan no
	-- revision, so its huge `rev` cannot exhaust the writer's count.
	local h = fixture()
	Store.new(h.api).set(C.TURNS_KEY, turns(1))
	local other = "/data/" .. string.gsub(h.kv[C.store_key(C.TURNS_KEY)].file, "%-A%.json$", "-B.json")
	h.encoded["json:forged"] = { key = C.TURNS_KEY, rev = 9007199254740990, file = string.match(other, "[^/]+$") }
	h.files[other] = "json:forged"
	check("a slot a reader would reject cannot exhaust a fresh writer's revision", pcall(Store.new(h.api).set, C.TURNS_KEY, turns(2)))
	h.encoded["json:forged"] = { schema = C.STORE_SCHEMA, key = C.TURNS_KEY, rev = 9007199254740990, file = string.match(other, "[^/]+$") }
	h.files[other] = "json:forged"
	check("nor can one with the schema but no valid value", pcall(Store.new(h.api).set, C.TURNS_KEY, turns(3)))
end

do
	local f = fixture()
	local writer, reader = Store.new(f.api), Store.new(f.api)
	writer.set(C.TURNS_KEY, turns(1))
	local good = reader.get(C.TURNS_KEY)
	writer.set(C.TURNS_KEY, turns(2))
	f.before_read = function(_path)
		f.before_read = nil
		writer.set(C.TURNS_KEY, turns(3))
		writer.set(C.TURNS_KEY, turns(4))
	end
	check("two writes during a delayed read reject A/B reuse", reader.get(C.TURNS_KEY) == good)
	check("next pointer observes the newest complete value", reader.get(C.TURNS_KEY).at == 4)
end

do
	local f = fixture()
	local writer, reader = Store.new(f.api), Store.new(f.api)
	writer.set(C.TURNS_KEY, turns(1))
	local file = selected(f)
	f.fail_write = true
	check("failed file write raises", not pcall(writer.set, C.TURNS_KEY, turns(2)))
	check("failed file write keeps pointer", selected(f) == file and f.kv[C.store_key(C.TURNS_KEY)].rev == 1)
	f.fail_write, f.fail_pointer = false, true
	check("failed pointer write raises", not pcall(writer.set, C.TURNS_KEY, turns(2)))
	check("failed publication keeps the selected file intact", reader.get(C.TURNS_KEY).at == 1)
	f.fail_pointer = false
	writer.set(C.TURNS_KEY, turns(2))
	check("failed publication retries", reader.get(C.TURNS_KEY).at == 2)
	writer.set(C.TURNS_KEY, nil)
	check("explicit tombstone clears reader", reader.get(C.TURNS_KEY) == nil)
	Store.new(f.api).set(C.TURNS_KEY, turns(4))
	check("tombstone retains revision across reload", f.kv[C.store_key(C.TURNS_KEY)].rev == 4)
end

do
	local f = fixture()
	local writer, reader = Store.new(f.api), Store.new(f.api)
	local value = turns(1)
	value.panes["7"].feed = { schema = 1, tail = string.rep("x", 61000) }
	writer.set(C.TURNS_KEY, value)
	check("full feed payload survives transport", #reader.get(C.TURNS_KEY).panes["7"].feed.tail == 61000)
	local list = { schema = C.SCHEMA, at = 1, rev = 1, window = "main", gen = "owner", agents = {}, facts = {} }
	for _, key in { C.list_key(42), C.win_list_key("main") } do
		writer.set(key, list)
		check("roster list shape accepted", reader.get(key).gen == "owner")
	end
	writer.set(C.MERGED_KEY, { owner = "owner", rev = 1, at = 1, windows = { main = { key = "semantic", list = list } } })
	check("merged snapshot shape accepted", reader.get(C.MERGED_KEY).windows.main.key == "semantic")
	writer.set(C.PAST_KEY, { schema = C.SCHEMA, at = 1, dirs = { ["/project"] = { { file = "session", title = "Title", at = 1 } } } })
	check("past shape accepted", reader.get(C.PAST_KEY).dirs["/project"][1].title == "Title")
	writer.set(C.VERSIONS_KEY, { v = 1, panes = { ["7"] = { pid = 7, argv = { "omp" } } } })
	check("versions shape accepted", reader.get(C.VERSIONS_KEY).panes["7"].pid == 7)
	check("invalid writes fail before publication", not pcall(writer.set, C.PAST_KEY, { schema = C.SCHEMA, at = 1, dirs = { bad = 42 } }))
	list.agents = { { pane = "wrong" } }
	check("invalid roster entries fail before publication", not pcall(writer.set, C.list_key(42), list))
end

do
	local f = fixture()
	local writer = Store.new(f.api)
	writer.set(C.TURNS_KEY, turns(1))
	local first_revision = f.kv[C.store_key(C.TURNS_KEY)].rev
	f.files[selected(f)] = "corrupt"
	local cold = Store.new(f.api)
	check("cold corrupt restore remains an error", not pcall(cold.restore, C.TURNS_KEY))
	-- The caller can rebuild after its independent data sources settle.
	cold.set(C.TURNS_KEY, turns(2))
	check("complete new data repairs an unreadable committed file", cold.get(C.TURNS_KEY).at == 2)
	check("repair preserves pointer revision monotonicity", f.kv[C.store_key(C.TURNS_KEY)].rev > first_revision)
end

-- Deleting a roster list (window wind_down) publishes
-- the tombstone as for any key, then removes the other slot file, which holds
-- the old list. The pointer and its revision stay, so a later write continues.
do
	local f = fixture()
	local writer, reader = Store.new(f.api), Store.new(f.api)
	local function list(rev: number): any
		return { schema = C.SCHEMA, at = rev, rev = rev, window = "main", gen = "owner", agents = {}, facts = {} }
	end
	local key = C.list_key(42)
	local a, b = "/data/store-roster_v2%3a42-A.json", "/data/store-roster_v2%3a42-B.json"
	writer.set(key, list(1))
	writer.set(key, list(2))
	check("a roster's list fills both slots", f.files[a] ~= nil and f.files[b] ~= nil)
	check("reader holds the open list", reader.get(key).rev == 2)
	local open = f.kv[C.store_key(key)]
	local old_file = "/data/" .. open.file
	local before = #f.events
	writer.set(key, nil)
	local pointer = f.kv[C.store_key(key)]
	local tombstone_file = "/data/" .. pointer.file
	check("delete publishes a tombstone pointer one revision on", pointer ~= nil and pointer.rev == open.rev + 1 and tombstone_file ~= old_file)
	check("delete keeps the slot the tombstone pointer names", f.files[tombstone_file] ~= nil)
	check("delete removes the other slot, which held the old list", f.files[old_file] == nil)
	check("the file and the pointer come before the old slot's removal",
		f.events[before + 1] == "file:" .. tombstone_file and f.events[before + 2] == "kv:" .. C.store_key(key)
		and f.events[#f.events] == "remove:" .. old_file)
	check("the tombstone reads as deleted", writer.get(key) == nil and reader.get(key) == nil)
	-- A write after the delete continues the revision: readers take it.
	Store.new(f.api).set(key, list(3))
	check("a later write continues the revision", f.kv[C.store_key(key)].rev == pointer.rev + 1 and reader.get(key).rev == 3)
	check("a later write alternates back to the slot that was removed", f.files[old_file] ~= nil and f.kv[C.store_key(key)].file ~= pointer.file)

	-- A failed remove leaves the file and does not fail the delete.
	local g = fixture()
	local w = Store.new(g.api)
	w.set(key, list(1))
	w.set(key, list(2))
	g.api.fs.remove = function() error("remove failure") end
	local deleted = pcall(w.set, key, nil)
	check("a delete succeeds when the old slot cannot be removed", deleted and w.get(key) == nil)

	-- Another key's delete keeps its tombstone and writes no removal.
	local h = fixture()
	local x = Store.new(h.api)
	x.set(C.TURNS_KEY, turns(1))
	x.set(C.TURNS_KEY, turns(2))
	local removed = 0
	for _, event in h.events do
		if string.sub(event, 1, 7) == "remove:" then removed += 1 end
	end
	x.set(C.TURNS_KEY, nil)
	for _, event in h.events do
		if string.sub(event, 1, 7) == "remove:" then removed += 1 end
	end
	check("a key that is not a roster list removes no slot on delete", removed == 0 and h.kv[C.store_key(C.TURNS_KEY)] ~= nil)
end

T.done()
