--!strict
-- Run with: luau tests/kv.test.luau
-- Lost kv updates (lib/kv.luau): the app and the daemon each write the whole
-- kv.json from their own copy, so one process's write can put back what a key
-- held before the other's. A key back to its old value is written again; a
-- third value is another writer's and stays; a guard ends after GUARD_S.
local Kv = require("../lib/kv")

local T = require("./helpers/check")
local check = T.check

local function fake(): (any, { [string]: any }, { string })
	local store: { [string]: any } = {}
	local sets: { string } = {}
	local api = {
		kv = {
			get = function(key: string): any
				return store[key]
			end,
			set = function(key: string, value: any)
				table.insert(sets, key)
				store[key] = value
			end,
		},
	}
	return api, store, sets
end

local NOW = os.time()

do
	local api, store = fake()
	store.blocks = { panes = {} }
	Kv.set(api, "blocks", { panes = { 11 } })
	-- The other process writes its copy, which still holds the old value.
	store.blocks = { panes = {} }
	local wrote = Kv.check(api, NOW)
	check("a key put back to its old value is written again", #wrote == 1 and store.blocks.panes[1] == 11)
	check("a key that holds the write needs nothing", #Kv.check(api, NOW) == 0)
end

do
	local api, store = fake()
	Kv.set(api, "store_v1:roster_v2:11", { file = "A", rev = 1 })
	store["store_v1:roster_v2:11"] = nil
	Kv.check(api, NOW)
	check("a new key the other process dropped comes back", store["store_v1:roster_v2:11"] ~= nil and store["store_v1:roster_v2:11"].rev == 1)
end

do
	local api, store = fake()
	store.out = { a = 1 }
	Kv.set(api, "out", nil)
	store.out = { a = 1 }
	Kv.check(api, NOW)
	check("a deleted key that came back is deleted again", store.out == nil)
end

do
	local api, store = fake()
	store.since = { [1] = 10 }
	Kv.set(api, "since", { [1] = 20 })
	-- Another window changes the shared key after this write.
	store.since = { [1] = 30 }
	local wrote = Kv.check(api, NOW)
	check("another writer's value stays", #wrote == 0 and store.since[1] == 30)
	store.since = { [1] = 10 }
	check("and ends the guard", #Kv.check(api, NOW) == 0 and store.since[1] == 10)
end

do
	local api, store = fake()
	store.blocks = 1
	Kv.set(api, "blocks", 2)
	store.blocks = 1
	check("a guard ends after GUARD_S", #Kv.check(api, NOW + Kv.GUARD_S + 1) == 0 and store.blocks == 1)
end

do
	local api, store, sets = fake()
	store.blocks = 1
	Kv.set(api, "blocks", 2)
	for _ = 1, Kv.TRIES + 2 do
		store.blocks = 1
		Kv.check(api, NOW)
	end
	check("a key is written again at most TRIES times", #sets == 1 + Kv.TRIES, tostring(#sets))
end

do
	local api, _store, sets = fake()
	Kv.set(api, "same", 5)
	Kv.set(api, "same", 5)
	check("a write of the value already there leaves no guard", #Kv.check(api, NOW) == 0 and #sets == 2)
end

do
	local api, store = fake()
	local value = { panes = { 3 } }
	Kv.set(api, "blocks", value)
	value.panes[1] = 4
	store.blocks = nil
	Kv.check(api, NOW)
	check("the guard keeps what was written, not the caller's later change", store.blocks.panes[1] == 3)
end

do
	local api, store = fake()
	store.ptr = { rev = 1 }
	Kv.set(api, "ptr", { rev = 2 })
	Kv.set(api, "ptr", { rev = 3 })
	-- The other process's copy still holds rev 1.
	store.ptr = { rev = 1 }
	Kv.check(api, NOW)
	check("after two writes, a lost update back to the first value is written again", store.ptr.rev == 3)
end

do
	-- The daemon saw only the snapshot before the app queued this burst.
	local api, store = fake()
	local n = Kv.BEFORES + 3
	store.ptr = { rev = 1 }
	for rev = 2, n do
		Kv.set(api, "ptr", { rev = rev })
		Kv.shared(api, "request", { pane = rev })
	end
	store.ptr, store.request, store["request~w"] = { rev = 1 }, nil, nil
	Kv.check(api, NOW)
	check("a coalesced burst restores its last pointer over the pre-burst copy", store.ptr.rev == n)
	check("a coalesced burst restores its last request and stamp", store.request and store.request.pane == n and store["request~w"] ~= nil)
	store.ptr = { rev = n - 1 }
	Kv.check(api, NOW)
	check("a flush during a burst still repairs a recent revision", store.ptr.rev == n)
end

do
	local api, store = fake()
	Kv.set(api, "out", { pending = true })
	store.out = {}
	Kv.check(api, NOW)
	check("an empty outbox is not an absent key", next(store.out) == nil)
end

do
	-- Another window writes the old value back on purpose: a new stamp.
	local api, store = fake()
	local other = { kv = api.kv }
	store.settings = { quiet = false }
	Kv.shared(api, "settings", { quiet = true })
	Kv.shared(other, "settings", { quiet = false })
	local wrote = Kv.check(api, NOW)
	check("another window's deliberate write of the old value stays", #wrote == 0 and store.settings.quiet == false)
end

do
	-- A lost update puts back the old value and the old stamp.
	local api, store = fake()
	local other = { kv = api.kv }
	Kv.shared(other, "since", { a = 1 })
	local old_value, old_stamp = store.since, store["since~w"]
	Kv.shared(api, "since", { a = 2 })
	store.since, store["since~w"] = old_value, old_stamp
	local wrote = Kv.check(api, NOW)
	check("a lost shared write is written again with its stamp", #wrote == 1 and store.since.a == 2 and store["since~w"].n ~= nil and store["since~w"] ~= old_stamp)
	check("and then holds", #Kv.check(api, NOW) == 0)
end

do
	-- A shared key that was absent, lost back to absent.
	local api, store = fake()
	Kv.shared(api, "lease", { w = "a" })
	store.lease, store["lease~w"] = nil, nil
	Kv.check(api, NOW)
	check("a lost first shared write comes back", store.lease ~= nil and store["lease~w"] ~= nil)
end

do
	-- A deliberate delete by another writer stays deleted.
	local api, store = fake()
	local other = { kv = api.kv }
	Kv.shared(api, "lease", { w = "a" })
	Kv.shared(other, "lease", nil)
	Kv.check(api, NOW)
	check("another writer's delete stays", store.lease == nil)
end

do
	local api, store, sets = fake()
	local reports = 0
	for revision = 1, 12 do
		store.ptr = { rev = 0 }
		Kv.set(api, "ptr", { rev = revision })
		local before = #sets
		for _ = 1, Kv.TRIES do
			store.ptr = { rev = 0 }
			reports += #Kv.check(api, NOW)
			check("changed pointer gets every repair: " .. revision, store.ptr.rev == revision)
		end
		store.ptr = { rev = 0 }
		reports += #Kv.check(api, NOW)
		check("each pointer value has its own bounded repair budget: " .. revision, #sets - before == Kv.TRIES and store.ptr.rev == 0)
	end
	check("changed values still report only once", reports == 1)
end

do
	local api, store = fake()
	local reports = 0
	for revision = 1, 4 do
		local before = store.ptr
		Kv.set(api, "ptr", { rev = revision })
		store.ptr = before
		reports += #Kv.check(api, NOW)
	end
	check("the fourth unrelated lost pointer repairs even when publication stops", store.ptr.rev == 4)
	check("unrelated losses do not repeat the warning", reports == 1)
end

do
	local api, store, sets = fake()
	local reports = 0
	for _ = 1, 12 do
		store.same = 0
		Kv.set(api, "same", 1)
		store.same = 0
		reports += #Kv.check(api, NOW)
	end
	check("repeated publication of the same value keeps its bounded budget", #sets == 12 + Kv.TRIES)
	check("same-value repairs report only once", reports == 1)
end

do
	local api, store, sets = fake()
	local reports = 0
	for revision = 1, 12 do
		Kv.shared(api, "shared", revision)
		local before = #sets
		for _ = 1, Kv.TRIES do
			-- A partial lost write leaves the current stamp but an old value.
			store.shared = 0
			reports += #Kv.check(api, NOW)
			check("each shared write gets every repair: " .. revision, store.shared == revision)
		end
		store.shared = 0
		reports += #Kv.check(api, NOW)
		check("each shared stamp has its own bounded repair budget: " .. revision, #sets - before == Kv.TRIES and store.shared == 0)
	end
	check("shared repairs report only once", reports == 1)
end

do
	local api, store = fake()
	Kv.set(api, "out", 1)
	store.out = nil
	check("the first normal lost write reports its repair", #Kv.check(api, NOW) == 1 and store.out == 1)
	store.out = nil
	check("a second normal loss still repairs without another warning", #Kv.check(api, NOW) == 0 and store.out == 1)
end

do
	local host, store = fake()
	local block = { kv = host.kv }
	Kv.fence(host, "requests", function() return false end)
	Kv.shared(block, "requests", { wanted = true })
	store.requests, store["requests~w"] = nil, nil
	check("host fences do not block the roster's own request repair", #Kv.check(block, NOW) == 1 and store.requests.wanted)
end

do
	-- Two VMs keep putting back each other's copy: the guard gives up after TRIES.
	local api, store, sets = fake()
	local other = { kv = api.kv }
	Kv.shared(other, "since", { a = 1 })
	local old_value, old_stamp = store.since, store["since~w"]
	Kv.shared(api, "since", { a = 2 })
	for _ = 1, Kv.TRIES + 2 do
		store.since, store["since~w"] = old_value, old_stamp
		Kv.check(api, NOW)
	end
	local n = 0
	for _, key in sets do
		if key == "since" then
			n += 1
		end
	end
	check("a shared key is written again at most TRIES times", n == 2 + Kv.TRIES, tostring(n))
end

do
	-- The file holds this VM's stamp with another value: write the value again, bounded.
	local api, store, sets = fake()
	Kv.shared(api, "lease", { w = "a" })
	store.lease = { w = "b" }
	local wrote = Kv.check(api, NOW)
	check("this VM's stamp over another value is written again", #wrote == 1 and store.lease.w == "a")
	for _ = 1, Kv.TRIES + 1 do
		store.lease = { w = "b" }
		Kv.check(api, NOW)
	end
	local n = 0
	for _, key in sets do
		if key == "lease" then
			n += 1
		end
	end
	check("and at most TRIES times", n == 1 + Kv.TRIES and store.lease.w == "b", tostring(n))
end

-- A writer that dies between a shared key's two writes must not make another
-- VM's guard put its own older value back.
do
	local a, store = fake()
	local b = { kv = { get = a.kv.get, set = a.kv.set } }
	Kv.shared(a, "settings", { quiet = true })
	local writes = 0
	b.kv.set = function(key: string, value: any)
		writes += 1
		if writes == 2 then
			error("killed")
		end
		a.kv.set(key, value)
	end
	pcall(function()
		Kv.shared(b, "settings", { quiet = false })
	end)
	local after_one = { value = store.settings, stamp = store["settings~w"] }
	local wrote = Kv.check(a, NOW)
	check("a half-written shared pair is not reverted by another guard",
		#wrote == 0 and Kv.equal(store.settings, after_one.value) and store["settings~w"] == after_one.stamp)
end

-- The last repair try writes the stamp but its value write fails: the next
-- check still finishes the value instead of leaving the old value under this
-- VM's stamp.
do
	local api, store = fake()
	local other = { kv = api.kv }
	local set = api.kv.set
	Kv.shared(other, "since", { a = 1 })
	local old_value, old_stamp = store.since, store["since~w"]
	Kv.shared(api, "since", { a = 2 })
	for _ = 1, Kv.TRIES - 1 do
		store.since, store["since~w"] = old_value, old_stamp
		Kv.check(api, NOW)
	end
	store.since, store["since~w"] = old_value, old_stamp
	local fail = true
	api.kv.set = function(key: string, value: any)
		if key == "since" and fail then
			fail = false
			error("disk full")
		end
		set(key, value)
	end
	Kv.check(api, NOW)
	local half = store["since~w"] ~= old_stamp and store.since.a == 1
	Kv.check(api, NOW)
	check("a failed last repair's value write is finished on the next check", half and store.since.a == 2)
end

-- Half repairs still spend the budget: when every value write fails and
-- another writer keeps putting the old pair back, the guard writes the stamp
-- at most TRIES times.
do
	local api, store = fake()
	local other = { kv = api.kv }
	local set = api.kv.set
	Kv.shared(other, "since", { a = 1 })
	local old_value, old_stamp = store.since, store["since~w"]
	Kv.shared(api, "since", { a = 2 })
	local stamps = 0
	api.kv.set = function(key: string, value: any)
		if key == "since" then error("disk full") end
		stamps += 1
		set(key, value)
	end
	for _ = 1, Kv.TRIES * 3 do
		store.since, store["since~w"] = old_value, old_stamp
		Kv.check(api, NOW)
	end
	check("half repairs stay within the repair budget", stamps == Kv.TRIES, tostring(stamps))
end

-- Protected metatables cannot prevent a caller from taking a plain copy.
do
	local child = { at = 3 }
	local stored = setmetatable({ task = child, [1] = "one" }, { __metatable = "protected" })
	local writable = Kv.shallow(stored)
	writable[1] = "two"
	check("shallow copies detach the outer table from protected KV values",
		getmetatable(writable) == nil and writable.task == child and stored[1] == "one" and writable[1] == "two")
end

-- Kv.change: a read, a change and a write of a shared key.
local function add(name: string): (any) -> any
	return function(current: any): any
		local out = if type(current) == "table" then current else {}
		out[name] = true
		return out
	end
end

do
	local api, store, sets = fake()
	store.map = { a = true, b = true }
	local get = api.kv.get
	api.kv.get = function(key: string): any
		if key == "map" then error("Too many open files") end
		return get(key)
	end
	local ok, why = Kv.change(api, "map", add("c"))
	check("change: a failed read writes nothing and says why",
		not ok and why ~= nil and #sets == 0 and store.map.a and store.map.b and store.map.c == nil)
end

do
	local api, store = fake()
	Kv.shared(api, "map", { old = true })
	local old_map, old_stamp = store.map, store["map~w"]
	Kv.shared(api, "map", { moved = true })
	-- Another process's whole-file write puts the old pair back.
	store.map, store["map~w"] = old_map, old_stamp
	local got: any
	Kv.change(api, "map", function(current: any): any
		got = current.moved
		return add("c")(current)
	end)
	check("change: a put-back value is repaired before `put` sees it", got == true and store.map.moved and store.map.c and store.map.old == nil)
	check("change: the repair is reported by the next check", table.concat(Kv.check(api, NOW), ",") == "map")
end

do
	local api, store, sets = fake()
	store.map = { a = true }
	local ok = Kv.change(api, "map", function(): any return Kv.KEEP end)
	check("change: KEEP writes nothing", ok and #sets == 0 and store.map.a)
	check("change: nil deletes the key", Kv.change(api, "map", function(): any return nil end) and store.map == nil)
end

do
	-- Another window's stamp ends the guard: its value is not repaired over.
	local api, store = fake()
	local other = { kv = api.kv }
	Kv.shared(api, "map", { mine = true })
	Kv.shared(other, "map", { theirs = true })
	Kv.change(api, "map", add("c"))
	check("change: a superseded guard is not repaired over another window's write",
		store.map.theirs and store.map.c and store.map.mine == nil)
end

do
	local a, store, sets = fake()
	local b = { kv = a.kv }
	local initial = { ["7"] = { at = 1 }, ["8"] = { at = 2 } }
	local legacy = { w = "earlier", n = 1 }
	store.since, store["since~w"] = initial, legacy
	local calls = 0
	local function snooze(pane: string): (any) -> any
		return function(current: any): any
			calls += 1
			local out = table.clone(current)
			out[pane] = { at = current[pane].at, snoozed = true }
			return out
		end
	end
	Kv.change(a, "since", snooze("7"))
	local first = store["since~w"]
	store.since, store["since~w"] = initial, legacy
	Kv.change(b, "since", snooze("8"))
	local second, right = store["since~w"], store.since
	Kv.check(a)
	local merged = store["since~w"]
	check("a skipped snooze joins the other pane's snooze without repeating either put",
		store.since["7"].snoozed and store.since["8"].snoozed and calls == 2)
	check("neither old writer stamp owns the combined value and older readers can identify the writer",
		type(merged.w) == "string" and type(merged.n) == "number" and not Kv.equal(merged, first) and not Kv.equal(merged, second))
	local writes = #sets
	Kv.check(b)
	Kv.check(a)
	check("the sibling guards do not trade repairs", #sets == writes)
	store.since, store["since~w"] = right, second
	Kv.check(a)
	check("another rollback to a sibling restores both snoozes", store.since["7"].snoozed and store.since["8"].snoozed)
	Kv.change(b, "since", function(current: any): any
		local out = table.clone(current)
		out["7"] = initial["7"]
		return out
	end)
	Kv.check(a)
	check("a later wake based on the merge stays awake", not store.since["7"].snoozed and store.since["8"].snoozed)
end

do
	local a, store = fake()
	local b = { kv = a.kv }
	local calls = 0
	store.map = { count = 2 }
	Kv.change(a, "map", function(current: any): any
		calls += 1
		current.count += 1
		return current
	end)
	store.map, store["map~w"] = { count = 2 }, nil
	Kv.change(b, "map", add("other"))
	local ok, joined = Kv.fresh(a, "map")
	check("fresh joins in-place changes from an unstamped map without replaying an increment",
		ok and joined.count == 3 and joined.other and calls == 1)
end

do
	local a, store = fake()
	local b = { kv = a.kv }
	Kv.change(a, "map", add("pending"))
	store.map, store["map~w"] = nil, nil
	Kv.shared(b, "map", { cancelled = true })
	Kv.check(a)
	check("an assignment from the same base does not revive a cancelled entry", store.map.cancelled and not store.map.pending)
	Kv.change(a, "map", add("pending"))
	Kv.change(b, "map", function(): any return { cancelled = true } end)
	Kv.check(a)
	check("a change that observed and removed an entry is not a fork", store.map.cancelled and not store.map.pending)
end

do
	local a, store = fake()
	local b = { kv = a.kv }
	Kv.change(a, "background_done", add("7:snooze"))
	store.background_done, store["background_done~w"] = nil, nil
	Kv.change(b, "background_done", add("7"))
	Kv.check(a)
	check("a competing dismissal of the same parked pane supersedes its snooze",
		store.background_done["7"] and not store.background_done["7:snooze"])
end

do
	local a, store = fake()
	local b = { kv = a.kv }
	Kv.change(a, "queue", function(): any return { "first" } end)
	store.queue, store["queue~w"] = nil, nil
	Kv.change(b, "queue", function(): any return { "second" } end)
	Kv.check(a)
	check("a skipped list operation is not replayed", #store.queue == 1 and store.queue[1] == "second")
end

do
	local a, store = fake()
	local b = { kv = a.kv }
	Kv.change(a, "map", add("left"))
	store.map, store["map~w"] = nil, nil
	Kv.change(b, "map", add("right"))
	local set = a.kv.set
	a.kv.set = function(key: string, value: any)
		if key == "map" then error("disk full") end
		set(key, value)
	end
	local ready = Kv.fresh(a, "map")
	a.kv.set = set
	Kv.check(b)
	Kv.check(a)
	check("a half-written merge finishes under its own stamp", not ready and store.map.left and store.map.right)
end

do
	-- The repair's write fails: nothing new is written and the guard stays.
	local api, store = fake()
	Kv.shared(api, "map", { old = true })
	local old_map, old_stamp = store.map, store["map~w"]
	Kv.shared(api, "map", { moved = true })
	store.map, store["map~w"] = old_map, old_stamp
	local set = api.kv.set
	api.kv.set = function() error("disk full") end
	local ok = Kv.change(api, "map", add("c"))
	check("change: a failed repair writes nothing", not ok and store.map.old and store.map.c == nil)
	api.kv.set = set
	Kv.check(api, NOW)
	check("change: and does not lose the guard", store.map.moved and store.map.old == nil)
end

do
	local api, store = fake()
	local reads = 0
	local get = api.kv.get
	api.kv.get = function(key: string): any
		reads += 1
		return get(key)
	end
	store.map = 1
	Kv.fresh(api, "map")
	check("fresh: a key this VM holds no guard for is read once", reads == 1)
	Kv.shared(api, "map", 2)
	reads = 0
	local ok, value = Kv.fresh(api, "map")
	check("fresh: a guarded key that holds the write costs one read of the value and one of its stamp", ok and value == 2 and reads == 2)
end

T.done()
