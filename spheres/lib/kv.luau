--!strict
-- kv writes that survive a lost update. Tern keeps one `kv.json` per plugin;
-- the window halves (app process) and the host half and blocks (daemon
-- process) each write the WHOLE file from their own copy, and read it again
-- only when it changes on disk. Two writes from two processes a few ms apart
-- lose one: the later file still holds the earlier writer's key as it was
-- before (Simul 0.64.10, 2026-11-07, sandbox probes: the host's
-- `roster_blocks = [11]` 1 ms after the window's pointer to roster 11's list
-- dropped the pointer, and the roster showed "loading agents…" for good; the
-- mirror case dropped `roster_blocks`). One writer per key does not help.
--
-- `Kv.set` is for keys with ONE writer (one VM): it writes, then remembers for
-- GUARD_S what it wrote and every value the key held before its writes in that
-- time. `Kv.check` (each VM's loop) writes again a key that is back to one of
-- those values: that is the lost update's mark. Any other value ends the
-- guard. A key several VMs write (settings, `since`, a lease) goes through
-- `Kv.shared`, which also writes a stamp key `<key>~w` = `{ w, n }`: a value
-- check could not tell a lost update from another window setting the old
-- value back on purpose, but a lost update also puts back the old STAMP, and
-- any deliberate write brings a new one. The stamp is written BEFORE the value
-- (two separate file writes): a writer killed between them leaves the old
-- value under its new stamp, which other guards read as someone else's write
-- and leave alone. Value first would leave the new value under the old stamp,
-- and the old stamp's writer would "repair" it back. Every writer of a shared
-- key must use `Kv.shared`. Readers read `<key>` as before.
local Kv = {}

Kv.GUARD_S = 10 -- how long a write is watched
Kv.TRIES = 3 -- repairs per value (one writer), or per stamped shared write
Kv.BEFORES = 8 -- earlier values a guard keeps

-- `stamp`: set for a shared key's guard (`befores` then holds stamps).
-- `half`: a repair wrote this VM's stamp but not its value (Kv.check).
type Guard = { value: any, befores: { any }, at: number, tries: number, stamp: any?, half: boolean? }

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
	local befores: { any } = {}
	if last ~= nil and now - last.at <= Kv.GUARD_S then
		befores = last.befores
	end
	if ok and not equal(before, value) then
		-- A list cannot hold nil: an absent key is ABSENT.
		table.insert(befores, if before == nil then ABSENT else copy(before))
	end
	while #befores > Kv.BEFORES do
		table.remove(befores, 1)
	end
	if #befores == 0 then
		held[key] = nil
	else
		held[key] = { value = copy(value), befores = befores, at = now,
			tries = if last ~= nil and now - last.at <= Kv.GUARD_S and equal(last.value, value) then last.tries else 0 }
	end
end

-- The stamp key of a shared key: `{ w = writer, n = count }`, written with it.
function Kv.stamp_key(key: string): string
	return key .. "~w"
end

-- This VM's writer id, and its count of shared writes.
local WRITER = string.format("%x.%x", os.time(), math.random(0, 0x7fffffff))
local count = 0

-- Writes a key several VMs write (raises as `kv.set` does) with a new stamp,
-- and watches it. A lost update puts back the old value AND the old stamp;
-- another window's write, even of the old value, has a stamp of its own.
function Kv.shared(api: any, key: string, value: any)
	local skey = Kv.stamp_key(key)
	local ok, before = pcall(api.kv.get, skey)
	count += 1
	local stamp = { w = WRITER, n = count }
	-- Stamp first: see the header. If the value write then raises, this VM
	-- has no guard and the file keeps the old value under a stamp nobody holds.
	api.kv.set(skey, stamp)
	api.kv.set(key, value)
	local held = guards_of(api)
	local now = os.time()
	local last = held[key]
	local befores: { any } = {}
	if last ~= nil and last.stamp ~= nil and now - last.at <= Kv.GUARD_S then
		befores = last.befores
		table.insert(befores, last.stamp)
	end
	if ok then
		table.insert(befores, if before == nil then ABSENT else copy(before))
	end
	while #befores > Kv.BEFORES do
		table.remove(befores, 1)
	end
	held[key] = { value = copy(value), stamp = stamp, befores = befores, at = now, tries = 0 }
end

local function seen(befores: { any }, value: any): boolean
	for _, before in befores do
		if (before == ABSENT and value == nil) or equal(before, value) then
			return true
		end
	end
	return false
end

-- Repair a lost value at most TRIES times. A new value/stamp gets a fresh budget.
-- Log suppression is separate: report each repaired key only once per VM.
function Kv.check(api: any, now: number?): { string }
	local at = now or os.time()
	local held = guards_of(api)
	local wrote: { string } = {}
	local logged = reported[api]
	if logged == nil then logged = {}; reported[api] = logged end
	local function note(key: string)
		if not logged[key] then
			logged[key] = true
			table.insert(wrote, key)
		end
	end
	for key, guard in held do
		local allowed = if fences[api] then fences[api][key] else nil
		if allowed ~= nil then
			local ok, owns = pcall(allowed, at)
			if not ok or not owns then held[key] = nil; continue end
		end
		if at - guard.at > Kv.GUARD_S then
			held[key] = nil
			continue
		end
		-- Keep an exhausted guard until it expires, so repeated sets of the
		-- same one-writer value cannot reset its repair budget. A half repair
		-- (below) still gets its one completion.
		if guard.tries >= Kv.TRIES and not guard.half then continue end
		if guard.stamp ~= nil then
			-- A shared key: its stamp says whose write the file holds.
			local ok_s, stamp = pcall(api.kv.get, Kv.stamp_key(key))
			local ok_v, current = pcall(api.kv.get, key)
			if not ok_s or not ok_v then
				continue
			end
			if equal(stamp, guard.stamp) then
				if not equal(current, guard.value) and (guard.tries < Kv.TRIES or guard.half) then
					-- Completing a half repair is free once; any other repair
					-- spends a try.
					if guard.half then guard.half = false else guard.tries += 1 end
					if pcall(api.kv.set, key, guard.value) then
						note(key)
					end
				end
				continue
			end
			if not seen(guard.befores, stamp) then
				held[key] = nil
				continue
			end
			-- Past the budget only the completion above may run.
			if guard.tries >= Kv.TRIES then continue end
			guard.tries += 1
			-- Stamp first, as in Kv.shared: a half repair leaves this VM's stamp,
			-- which the branch above completes on the next check, even after the
			-- last try. Every repair here spends a try, so the budget holds.
			if pcall(api.kv.set, Kv.stamp_key(key), guard.stamp) then
				if pcall(api.kv.set, key, guard.value) then
					guard.half = false
					note(key)
				else
					guard.half = true
				end
			end
			continue
		end
		local ok, current = pcall(api.kv.get, key)
		if not ok or equal(current, guard.value) then
			continue
		end
		if not seen(guard.befores, current) then
			held[key] = nil
			continue
		end
		guard.tries += 1
		if pcall(api.kv.set, key, guard.value) then
			note(key)
		end
	end
	return wrote
end

return Kv
