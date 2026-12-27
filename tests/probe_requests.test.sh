#!/bin/sh
# The host's queue of probe requests in kv (host.luau Probing.take, lib/kv.luau),
# run from the real functions: a request that a lost update puts back after the
# host took it does not run again, and one the host never saw still runs.
set -eu
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cp -R lib "$tmp/lib"
cat >"$tmp/host.luau" <<'LUA'
local Kv = require("./lib/kv")
local store = {}
local tern = { kv = {
	get = function(k) return store[k] end,
	set = function(k, v) store[k] = v end,
} }
local host_api
local primary = { owns = function() return true end }
local runs = {}
local Probing = { REQUESTS = "probe_requests", ACTIONS = "probe_actions", QUEUE_MAX = 16,
	busy = false, generation = 0, pane_store_loaded = true, probes = {}, taken = {}, removals = {},
	Move = { fenced = function() return false end }, set_job = function() end,
	probe = function(cwd, done) runs[cwd] = (runs[cwd] or 0) + 1; done() end }
LUA
for name in reset read take pump; do
	sed -n "/^function Probing.$name(/,/^end$/p" host.luau >>"$tmp/host.luau"
done
cat >>"$tmp/host.luau" <<'LUA'
local now = os.time()

local function ask(api, cwd, at)
	assert(Kv.change(api, "probe_requests", function(current)
		local out = table.clone(current or {})
		out[cwd] = at
		return out
	end))
end

-- A message wakes the host between its ticks; only a tick checks kv first.
local function look(wake)
	if not wake then Kv.check(host_api) end
	Probing.take(wake)
	Probing.pump()
end

-- Another process writes the file as it was before the first request.
local function roll_back()
	store.probe_requests, store["probe_requests~w"] = nil, nil
end

for _, wake in { false, true } do
	local how = if wake then " (wake)" else " (tick)"
	local function start()
		store, runs = {}, {}
		host_api = { kv = tern.kv }
		Probing.reset()
		Probing.pane_store_loaded = true
		return { kv = tern.kv }, { kv = tern.kv }
	end

	local a, b = start()
	ask(a, "/a", now)
	look(wake)
	assert(runs["/a"] == 1, "a request runs" .. how)
	roll_back()
	ask(b, "/b", now)
	Kv.check(a)
	look(wake)
	assert(runs["/b"] == 1, "a new request beside a finished one runs" .. how)
	assert(runs["/a"] == 1, "the finished one does not run again" .. how)
	assert(store.probe_requests == nil, "and does not stay in kv" .. how)

	a, b = start()
	ask(a, "/a", now - 1)
	look(wake)
	roll_back()
	Kv.check(a)
	look(wake)
	assert(runs["/a"] == 1, "a client's repair after the clear does not run it again" .. how)
	ask(b, "/a", now)
	look(wake)
	assert(runs["/a"] == 2, "a later request for the same folder runs" .. how)

	a, b = start()
	ask(a, "/a", now)
	roll_back()
	ask(b, "/b", now)
	Kv.check(a)
	look(wake)
	look(wake)
	assert(runs["/a"] == 1 and runs["/b"] == 1, "a lost request the host never took still runs" .. how)

	a = start()
	ask(a, "/a", now)
	Probing.pane_store_loaded = false
	look(wake)
	assert(runs["/a"] == nil, "a request waits for the move records" .. how)
	Probing.reset()
	Probing.pane_store_loaded = true
	roll_back()
	Kv.check(a)
	look(true)
	assert(runs["/a"] == 1, "a request dropped with the lease can run when it comes back" .. how)
end
print("ok   probe requests: a taken one that comes back does not run again; a new or lost one runs")
LUA
luau "$tmp/host.luau"
