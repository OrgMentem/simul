--!strict
-- kv writes that survive a lost update. Tern keeps one `kv.json` per plugin;
-- the app and the daemon each replace the WHOLE file. The window's `set`
-- updates the app's pending map immediately. A background writer coalesces
-- the changes, so neither `set` nor a read back proves the daemon sees them.
-- The host writes synchronously. Two racing writes can lose one: the later
-- file still holds the earlier writer's key as it was
-- before (Simul 0.64.10, 2026-11-07, sandbox probes: the host's
-- `roster_blocks = [11]` 1 ms after the window's pointer to roster 11's list
-- dropped the pointer, and the roster showed "loading agents…" for good; the
-- mirror case dropped `roster_blocks`). One writer per key does not help.
--
-- `Kv.set` is for keys with ONE writer (one VM): it writes, then remembers for
-- GUARD_S what it wrote, the value before a burst and recent intermediate
-- values. `Kv.check` (each VM's loop) writes again a key that is back to one of
-- those values: that is the lost update's mark. Any other value ends the
-- guard. A key several VMs write (settings, `since`, a lease) goes through
-- `Kv.shared`, which also writes a stamp key `<key>~w` = `{ w, n }`: a value
-- check could not tell a lost update from another window setting the old
-- value back on purpose, but a lost update also puts back the old STAMP, and
-- any deliberate write brings a new one. The stamp is written BEFORE the value
-- (two sets, not necessarily two flushes): a partial write leaves the old
-- value under its new stamp, which other guards read as someone else's write
-- and leave alone. Value first would leave the new value under the old stamp,
-- and the old stamp's writer would "repair" it back. Every writer of a shared
-- key must use `Kv.shared` or `Kv.change`. Readers read `<key>` as before.
-- For map changes the stamp also names the immediate base stamp. Two edits
-- from the same base may have skipped each other (see `reconcile` below).
local Kv = {}

Kv.GUARD_S = 10 -- how long a write is watched
Kv.TRIES = 3 -- repairs per value (one writer), or per stamped shared write
Kv.BEFORES = 8 -- earlier values a guard keeps

-- `stamp`: set for a shared key's guard (`befores` then holds stamps).
-- `half`: a repair wrote this VM's stamp but not its value (Kv.check).
-- `base`: the input map of a change, never its (possibly impure) callback.
type Guard = { value: any, befores: { any }, base_at: number, at: number, tries: number, stamp: any?, half: boolean?, base: any? }

local function equal(a: any, b: any): boolean
	if a == b then
		return true
	end
	if type(a) ~= "table" or type(b) ~= "table" then
		return false
	end
	for k, v in a do
		if not equal(v, b[k]) then
			return false
		end
	end
	for k in b do
		if a[k] == nil then
			return false
		end
	end
	return true
end
Kv.equal = equal

-- Tern can protect a KV or JSON table's metatable. Take only its fields,
-- not its metatable. Nested values remain shared.
function Kv.shallow(value: any): any
	local out = {}
	for k, v in next, value do out[k] = v end
	return out
end

-- A deep copy that keeps each table's metatable (`tern.json.array()` marks an
-- empty array with one), so a write again encodes as the first did.
local function copy(value: any): any
	if type(value) ~= "table" then
		return value
	end
	local out = {}
	for k, v in value do
		out[k] = copy(v)
	end
	local mt = getmetatable(value)
	if type(mt) == "table" then
		pcall(setmetatable, out, mt)
	end
	return out
end

-- One guard table per runtime (`api` is `tern`, or a test's fake).
local guards: { [any]: { [string]: Guard } } = setmetatable({}, { __mode = "k" }) :: any
local fences: { [any]: { [string]: (number) -> boolean } } = setmetatable({}, { __mode = "k" }) :: any
local reported: { [any]: { [string]: boolean } } = setmetatable({}, { __mode = "k" }) :: any

-- A lease owner can lose ownership between a write and another hook's check.
-- Fence repairs in this module, because the roster also calls Kv.check.
function Kv.fence(api: any, key: string, allowed: (number) -> boolean)
	if fences[api] == nil then fences[api] = {} end
	fences[api][key] = allowed
end
local function guards_of(api: any): { [string]: Guard }
	local held = guards[api]
	if held == nil then
		held = {}
		guards[api] = held
	end
	return held
end
-- The earlier value of a key that was absent.
local ABSENT = table.freeze({})

-- The first value can be the only one the other process ever saw. Keep it
-- through a burst longer than BEFORES, but not forever on a busy key. Each
-- kv.get already gives us a private snapshot; only caller inputs need copying.
local function remember(last: Guard?, now: number, ok: boolean, before: any): ({ any }, number)
	local values = if last then last.befores else {}
	local base_at = if last then last.base_at else now
	if ok then
		local snapshot = if before == nil then ABSENT else before
		if now - base_at > Kv.GUARD_S then
			values[1], base_at = snapshot, now
		else
			table.insert(values, snapshot)
		end
	end
	while #values > Kv.BEFORES + 1 do
		table.remove(values, 2)
	end
	return values, base_at
end

-- Writes a one-writer `key` (raises as `kv.set` does) and watches it. A write
-- while the last one is still watched keeps that one's earlier values: after
-- rev 2 and rev 3, a lost update can put back rev 1. A new value gets its
-- own repair budget; repeated sets of the same value keep that value's budget.
function Kv.set(api: any, key: string, value: any)
	local ok, before = pcall(api.kv.get, key)
	api.kv.set(key, value)
	local held = guards_of(api)
	local now = os.time()
	local last = held[key]
	if last ~= nil and now - last.at > Kv.GUARD_S then last = nil end
	local befores, base_at = remember(last, now, ok and not equal(before, value), before)
	if #befores == 0 then
		held[key] = nil
	else
		held[key] = { value = copy(value), befores = befores, base_at = base_at, at = now,
			tries = if last ~= nil and equal(last.value, value) then last.tries else 0 }
	end
end

-- The stamp key of a shared key: `{ w = writer, n = count }`, written with it.
function Kv.stamp_key(key: string): string
	return key .. "~w"
end

-- This VM's writer id, and its count of shared writes.
local WRITER = string.format("%x.%x", os.time(), math.random(0, 0x7fffffff))
local count = 0

-- Whether a stamp read from kv is of this VM's writes, a repair included.
function Kv.own(stamp: any): boolean
	return type(stamp) == "table" and stamp.w == WRITER
end

local function next_stamp(base: any): any
	count += 1
	return { w = WRITER, n = count, base = base }
end

-- Only the parent id travels with a map edit, not the map or a chain of
-- stamps. False names an unstamped base; nil means no evidence of a change.
local function parent(stamp: any): any
	if stamp == nil then return false end
	if type(stamp) == "table" and type(stamp.w) == "string" and type(stamp.n) == "number" then
		return { w = stamp.w, n = stamp.n }
	end
	return nil
end

local function publish(api: any, key: string, value: any, ok: boolean, before: any, base: any)
	local stamp = next_stamp(if base ~= nil and type(value) == "table" then parent(before) else nil)
	-- Stamp first: see the header. If the value write then raises, this VM
	-- has no guard and the file keeps the old value under a stamp nobody holds.
	api.kv.set(Kv.stamp_key(key), stamp)
	api.kv.set(key, value)
	local held = guards_of(api)
	local now = os.time()
	local last = held[key]
	if last ~= nil and (last.stamp == nil or now - last.at > Kv.GUARD_S) then last = nil end
	if last ~= nil and not equal(last.stamp, before) then
		table.insert(last.befores, last.stamp)
	end
	local befores, base_at = remember(last, now, ok, before)
	held[key] = { value = copy(value), stamp = stamp, befores = befores, base_at = base_at, at = now, tries = 0,
		base = if stamp.base ~= nil then base else nil }
end

-- Assignments, including deletes, supersede other writers. They never
-- advertise a base for reconciliation, even when assigning a map.
function Kv.shared(api: any, key: string, value: any)
	local ok, before = pcall(api.kv.get, Kv.stamp_key(key))
	publish(api, key, value, ok, before, nil)
end

local function seen(befores: { any }, value: any): boolean
	for _, before in befores do
		if (if before == ABSENT then value == nil else equal(before, value)) then
			return true
		end
	end
	return false
end

-- Compare only on a fork, not on every check. A record is indivisible:
-- e.g. a pane's `7`, `7:snooze` and `7:read` marks belong together.
local function edits(base: any, value: any): { [string]: boolean }?
	local fields = {}
	for name, item in value do
		if type(name) ~= "string" then return nil end
		if not equal(item, base[name]) then fields[name] = true end
	end
	for name in base do
		if type(name) ~= "string" then return nil end
		if value[name] == nil then fields[name] = true end
	end
	return if next(fields) then fields else nil
end

local function record(name: string): string
	return string.match(name, "^[^:]+") or name
end

-- A fresh stamp normally ends our guard. Only two changes from the same
-- immediate base prove a fork. Take the saved effect once, never rerun put
-- (it may increment a counter, use the clock or have other side effects).
-- Leave arrays, clears, half writes and overlapping edits to the later writer.
local function reconcile(guard: Guard, stamp: any, current: any): any
	if guard.base == nil or type(stamp) ~= "table" or not equal(stamp.base, guard.stamp.base)
		or type(current) ~= "table" or next(current) == nil then return nil end
	local mine = edits(guard.base, guard.value)
	local theirs = edits(guard.base, current)
	if not mine or not theirs then return nil end
	local changed = {}
	for name in theirs do changed[record(name)] = true end
	for name in mine do
		if changed[record(name)] then return nil end
	end
	local merged = copy(current)
	for name in mine do merged[name] = guard.value[name] end
	return merged
end

-- What a repair outside Kv.check put back, for the next check to report.
local unsaid: { [any]: { string } } = setmetatable({}, { __mode = "k" }) :: any

-- One look at the guard of `key`: writes a lost value again, at most TRIES
-- times. A new value/stamp gets a fresh budget. Returns whether kv is as far as
-- this VM can bring it: false when a read or a write it needed failed. When it
-- read the value and left it as it is, also `true` and that value.
local function repair(api: any, key: string, at: number, note: (string) -> ()): (boolean, boolean?, any)
	local held = guards_of(api)
	local guard = held[key]
	if guard == nil then return true end
	local allowed = if fences[api] then fences[api][key] else nil
	if allowed ~= nil then
		local ok, owns = pcall(allowed, at)
		if not ok or not owns then held[key] = nil; return true end
	end
	if at - guard.at > Kv.GUARD_S then
		held[key] = nil
		return true
	end
	-- Keep an exhausted guard until it expires, so repeated sets of the
	-- same one-writer value cannot reset its repair budget. A half repair
	-- (below) still gets its one completion.
	if guard.tries >= Kv.TRIES and not guard.half then return true end
	if guard.stamp ~= nil then
		-- A shared key: its stamp says whose write the file holds.
		local ok_s, stamp = pcall(api.kv.get, Kv.stamp_key(key))
		local ok_v, current = pcall(api.kv.get, key)
		if not ok_s or not ok_v then
			return false
		end
		if equal(stamp, guard.stamp) then
			if not equal(current, guard.value) and (guard.tries < Kv.TRIES or guard.half) then
				-- Completing a half repair is free once; any other repair
				-- spends a try.
				if guard.half then guard.half = false else guard.tries += 1 end
				if not pcall(api.kv.set, key, guard.value) then return false end
				note(key)
				return true
			end
			return true, true, current
		end
		local merged
		if not seen(guard.befores, stamp) then
			merged = reconcile(guard, stamp, current)
			if not merged then
				held[key] = nil
				return true, true, current
			end
		end
		-- Past the budget only the completion above may run.
		if guard.tries >= Kv.TRIES then return true end
		guard.tries += 1
		-- Stamp first, as in Kv.shared: a half repair leaves this VM's stamp,
		-- which the branch above completes on the next check, even after the
		-- last try. Every repair here spends a try, so the budget holds.
		local target = if merged then next_stamp(guard.stamp.base) else guard.stamp
		if not pcall(api.kv.set, Kv.stamp_key(key), target) then return false end
		if merged then
			-- Neither sibling's stamp may own the merged value. Remember
			-- both so another whole-file rollback restores the union.
			table.insert(guard.befores, guard.stamp)
			guard.befores, guard.base_at = remember(guard, at, true, stamp)
			guard.stamp, guard.value = target, merged
		end
		if not pcall(api.kv.set, key, guard.value) then
			guard.half = true
			return false
		end
		guard.half = false
		note(key)
		return true
	end
	local ok, current = pcall(api.kv.get, key)
	if not ok then return false end
	if equal(current, guard.value) then return true, true, current end
	if not seen(guard.befores, current) then
		held[key] = nil
		return true, true, current
	end
	guard.tries += 1
	if not pcall(api.kv.set, key, guard.value) then return false end
	note(key)
	return true
end

-- Repairs every lost value (`repair`). Log suppression is separate: returns
-- each repaired key only once per VM.
function Kv.check(api: any, now: number?): { string }
	local at = now or os.time()
	local wrote: { string } = {}
	local logged = reported[api]
	if logged == nil then logged = {}; reported[api] = logged end
	local function note(key: string)
		if not logged[key] then
			logged[key] = true
			table.insert(wrote, key)
		end
	end
	for _, key in unsaid[api] or {} do note(key) end
	unsaid[api] = nil
	for key in table.clone(guards_of(api)) do repair(api, key, at, note) end
	return wrote
end

-- Reads `key` to write it again: a lost write of this VM goes back first.
-- False and why when kv could not be read; then nothing may be written.
function Kv.fresh(api: any, key: string): (boolean, any)
	local settled, read, value = repair(api, key, os.time(), function(name: string)
		local list = unsaid[api] or {}
		unsaid[api] = list
		table.insert(list, name)
	end)
	if not settled then return false, "could not read " .. key end
	if read then return true, value end
	return pcall(api.kv.get, key)
end

-- `put` returns this to leave the key as it is.
Kv.KEEP = table.freeze({})

-- Changes a key several VMs write: `put` gets the value kv holds now and
-- returns the next one (nil deletes the key, Kv.KEEP writes nothing). A read,
-- a change and a write in two steps lost data in two ways: a failed read
-- counted as an empty value, so the write kept only the change; and a write
-- built on a value that another process had just put back got a new stamp,
-- which ended the guard of the lost write (Kv.check). So a lost write of
-- this VM goes back first, and a failed read writes nothing: false and why.
-- A different VM can reconcile a skipped map edit only while its guard
-- lives. This is still not an atomic read-modify-write across processes.
function Kv.change(api: any, key: string, put: (any) -> any): (boolean, string?)
	local ok, current = Kv.fresh(api, key)
	if not ok then return false, tostring(current) end
	local read, before = pcall(api.kv.get, Kv.stamp_key(key))
	if not read then return false, tostring(before) end
	-- A put can edit its argument in place. Reuse a snapshot that fresh
	-- just checked, or keep a private one before calling put.
	local base
	if current == nil then
		base = ABSENT
	elseif type(current) == "table" and current[1] == nil then
		local last = guards_of(api)[key]
		base = if last and last.stamp and last.value ~= current and last.tries < Kv.TRIES and equal(last.stamp, before)
			then last.value else copy(current)
	end
	local value = put(current)
	if value == Kv.KEEP then return true, nil end
	local stored, why = pcall(publish, api, key, value, true, before, base)
	return stored, if stored then nil else tostring(why)
end

return Kv
