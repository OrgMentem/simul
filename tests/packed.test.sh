#!/bin/sh
# The host's probe history in kv (host.luau, lib/packed.luau), run from the
# real functions: a failed read writes nothing, a value that does not decode
# is replaced, and a table an older release stored is rewritten packed.
set -eu
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cp -R lib "$tmp/lib"
cp tests/helpers/json.luau "$tmp/json.luau"
cat >"$tmp/host.luau" <<'LUA'
local json = require("./json")
local store, broken, warned = {}, false, 0
local broken_key = "probe_history_v1"
local tern = { kv = {
	get = function(k) if broken and k == broken_key then error("kv.json: read failed") end return store[k] end,
	set = function(k, v) store[k] = v end,
}, json = { encode = json.encode, decode = json.decode, array = function(t) return t end } }
local host_api = { kv = tern.kv, json = json }
local primary = { owns = function() return true end }
local seen_warnings = {}
local function warn_once(key) if not seen_warnings[key] then seen_warnings[key] = true; warned += 1 end end
local Probe = require("./lib/probe")
local fixture = { enabled = false }
local Probing = { PUBLISHED = "probes_v1", HISTORY = "probe_history_v1", HISTORY_KEEP_S = 86400,
	Move = { fenced = function() return false end }, take = function() end, pump = function() end, fence = function() end }
LUA
sed -n '/^function Probing.stored(/,/^-- Publishes what a probe found/p' host.luau >>"$tmp/host.luau"
for name in store settle poll; do
	sed -n "/^function Probing.$name(/,/^end$/p" host.luau >>"$tmp/host.luau"
done
cat >>"$tmp/host.luau" <<'LUA'
local now = os.time()
local function snap(total) return { at = now, total = total, items = { a = total } } end

local function history()
	local value = store.probe_history_v1
	return (if type(value) == "string" then json.decode(value) else value).projects
end

store.probe_history_v1 = { schema = 1, projects = { ["/a"] = { snap(1) } } }
Probing.pack_old()
assert(type(store.probe_history_v1) == "string" and history()["/a"][1].total == 1, "a table is rewritten packed")
assert(store.probes_v1 == nil, "an absent key is not made")

Probing.save_history("/b", { snap(2) })
assert(history()["/a"][1].total == 1 and history()["/b"][1].total == 2, "a save keeps the other folders")

-- Another process's write puts back what the key held before the last save:
-- the next save restores that save first, then builds on it.
local old, old_stamp = store.probe_history_v1, store["probe_history_v1~w"]
Probing.save_history("/lost", { snap(4) })
store.probe_history_v1, store["probe_history_v1~w"] = old, old_stamp
Probing.save_history("/after", { snap(5) })
assert(history()["/lost"] and history()["/lost"][1].total == 4 and history()["/after"], "a lost save is repaired before the next one")
print("ok   probe history: a lost save is repaired before the next one builds on it")

local before = store.probe_history_v1
broken = true
Probing.save_history("/c", { snap(3) })
assert(Probing.history("/a") == nil, "a failed read is no empty history")
broken = false
assert(store.probe_history_v1 == before and history()["/a"][1].total == 1, "a failed read leaves the other folders")

-- Another writer's value, with a stamp of its own.
store.probe_history_v1, store["probe_history_v1~w"] = "{broken", { w = "other", n = 1 }
Probing.save_history("/c", { snap(3) })
assert(history()["/c"][1].total == 3 and warned == 2, "a value that does not decode is logged and replaced")
print("ok   probe history: a failed read writes nothing; a value that does not decode is replaced")

-- A read that fails as a probe ends leaves its mark for the next poll.
local function probes()
	local value = store.probes_v1
	return (if type(value) == "string" then json.decode(value) else value).projects
end
broken_key = "probes_v1"
local writes = 0
for _, ending in {
	function() Probing.store("/a", "1.0.0", nil, "x", nil) end,
	function() Probing.settle("/a", nil, "x") end,
	function() Probing.mark("/a", false) end,
} do
	store.probes_v1 = json.encode({ schema = 1, projects = { ["/a"] = { at = now, busy = true }, ["/b"] = { at = now, busy = true } } })
	writes += 1
	store["probes_v1~w"] = { w = "other", n = writes }
	Probing.loaded, Probing.running = true, nil
	broken = true
	ending()
	assert(Probing.loaded == false, "a failed read asks for a clear")
	Probing.poll()
	assert(Probing.loaded == false, "which waits for a read that works")
	broken = false
	assert(probes()["/a"].busy, "nothing was written")
	Probing.running = "/b"
	Probing.poll()
	assert(Probing.loaded and probes()["/a"].busy == nil, "the next poll clears the mark")
	assert(probes()["/b"].busy, "the mark of the probe that runs stays")
end
print("ok   probes: a mark that a failed read left is cleared by the next poll")
LUA
luau "$tmp/host.luau"
