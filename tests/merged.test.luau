--!strict
-- Run with: luau tests/merged.test.luau
local M = require("../lib/merged")
local WModel = require("../lib/wmodel")
local simul = require("../lib/simul")
local C = require("../lib/contracts")

local T = require("./helpers/check")
local check = T.check

local function own(window: string, pane: number, state: string): C.List
	return WModel.build({
		window = window, gen = "gen-" .. window, now = 100,
		agents = {{ pane = pane, state = state, name = "agent", project = window, cwd = "/" .. window,
			since = 90, focused = false, alert = false }},
		queue = {}, others = {},
		places = {{ name = "place-" .. window, cwd = "/place-" .. window, session = pane }},
	})
end

local a, b = own("main", 1, "working"), own("2", 2, "idle")
local snapshot, changed = M.build(nil, "holder", { a, b }, 100)
local lease: simul.Lease = { owner = "holder", at = 100, dir = "/state", rev = snapshot.rev, merged_at = 100, merged_until = 130 }
check("holder builds views for both distinct windows", changed and snapshot.windows.main ~= nil and snapshot.windows["2"] ~= nil)
local selected = M.select(snapshot, lease, b, 101)
check("non-holder keeps its own agent and the holder agent", selected ~= nil and #selected.agents == 2)
local routed, local_agent = false, false
if selected ~= nil then
	for _, agent in selected.agents do
		if agent.pane == 1 then routed = agent.window == "main" end
		if agent.pane == 2 then local_agent = agent.window == nil end
	end
end
check("action routes stay relative to the receiving window", routed and local_agent)
check("places stay in the receiving window's session", selected ~= nil and selected.places ~= nil and selected.places[1].session == 2)
local merged = M.build(nil, "holder", { a, b }, 101)
local late = M.select(merged, lease, WModel.build({ window = "2", gen = "gen-2", now = 101,
	agents = {{ pane = 2, state = "idle", name = "agent", project = "2", cwd = "/2", since = 90, focused = false, alert = false }},
	queue = {}, others = {}, places = {{ name = "place-2", cwd = "/place-2", session = 2 }} }), 101)
local times = late ~= nil and late.at == 101
for _, agent in if late ~= nil then late.agents else {} do times = times and agent.listed_at == 100 end
check("a merged list is as new as its window, and its rows as old as their source", times)
check("selection does not change the shared source timestamp", snapshot.windows["2"].list.at == 100)

local same, same_changed = M.build(snapshot, "holder", { a, b }, 110)
check("unchanged inputs reuse the merge and its revision", same == snapshot and not same_changed)
local newer = own("2", 2, "working")
check("a new local state refuses an older merged view", M.select(snapshot, lease, newer, 101) == nil)
local distinct = own("3", 3, "idle")
check("a window missing from coverage builds its own view", M.select(snapshot, lease, distinct, 101) == nil)
local added = own("2", 3, "idle")
check("a distinct new local agent cannot disappear behind holder freshness", M.select(snapshot, lease, added, 101) == nil)
local updated, updated_changed = M.build(snapshot, "holder", { a, newer }, 103)
check("local semantic changes advance the shared revision", updated_changed and updated.rev == snapshot.rev + 1)
local removed, removed_changed = M.build(updated, "holder", { a }, 104)
check("a stale removed window disappears from coverage", removed_changed and removed.windows["2"] == nil and #removed.windows.main.list.agents == 1)
local taken = M.build(snapshot, "replacement", { a, b }, 110)
check("a new holder does not publish the old holder identity", taken.owner == "replacement" and taken.rev == 1)
check("wrong holder files fall back", M.select(taken, lease, b, 110) == nil)
check("wrong revisions fall back", M.select(updated, lease, b, 110) == nil)
check("no lease falls back", M.select(snapshot, nil, b, 101) == nil)
check("an old lease without merge fields falls back", M.select(snapshot, { owner = "holder", at = 100, dir = "/state" }, b, 101) == nil)
check("two heartbeat intervals are still fresh", M.select(snapshot, lease, b, 100 + 2 * simul.LEASE_RENEW) ~= nil)
check("more than two heartbeat intervals falls back", M.select(snapshot, lease, b, 101 + 2 * simul.LEASE_RENEW) == nil)
local renewed = table.clone(lease)
renewed.at = 120
check("export renewal cannot revive an old merged snapshot", M.select(snapshot, renewed, b, 121) == nil)
local no_heartbeat = table.clone(lease)
no_heartbeat.merged_at = 120
check("merge timestamp cannot hide a stale holder heartbeat", M.select(snapshot, no_heartbeat, b, 121) == nil)
local source_expired = table.clone(lease)
source_expired.merged_until = 105
check("holder freshness does not extend a source window's stale limit", M.select(snapshot, source_expired, b, 105) == nil)
check("clock rollback falls back", M.select(snapshot, lease, b, 99) == nil)
check("malformed snapshot falls back", M.select({ owner = "holder", rev = 1, windows = {} }, lease, b, 101) == nil)
local read = simul.lease(lease)
check("lease parsing preserves merged publication fields", read ~= nil and read.rev == lease.rev and read.merged_at == lease.merged_at and read.merged_until == lease.merged_until)

-- The inputs stay byte-for-byte the same while the remote cache runs out.
do
	local main, remote = own("main", 1, "waiting_input"), own("2", 2, "waiting_input")
	main.agents[1].cache = { tone = "warm", deadline = 140, ttl = 40 }
	remote.agents[1].cache = { tone = "warm", deadline = 106, ttl = 16 }
	local worker = own("3", 3, "working")
	worker.agents[1].cache = { tone = "expiring", deadline = 101, ttl = 16 }
	local lists = { main, remote, worker }
	local function head(held: M.Snapshot): number?
		for _, agent in held.windows.main.list.agents do
			if agent.queue == 1 then return agent.pane end
		end
		return nil
	end
	local first = M.build(nil, "holder", lists, 100)
	local reused, invalidated = M.build(first, "holder", lists, 101)
	check("a cache outside the queue does not invalidate its order", head(first) == 2 and reused == first and not invalidated)
	local red, red_changed = M.build(first, "holder", lists, 102)
	check("the last quarter starts a new queue state", red_changed and head(red) == 2)
	local held, early = M.build(red, "holder", lists, 105)
	check("the same cache state reuses the view", held == red and not early)
	local advertised = table.clone(lease)
	advertised.rev = red.rev
	check("readers stop using the old queue at the deadline", M.select(red, advertised, main, 105) ~= nil and M.select(red, advertised, main, 106) == nil)
	local cold, expired = M.build(red, "holder", lists, 106)
	check("an expired remote yields the head to a warm local card", expired and head(cold) == 1 and cold.windows.main.list.facts.next_cold_s == 34)
	local later, again = M.build(cold, "holder", lists, 107)
	check("the expired card does not force another publication", later == cold and not again)
	local back, reversed = M.build(cold, "holder", lists, 105)
	check("a clock rollback restores the remote head without changing the source", reversed and head(back) == 2 and (remote.agents[1].cache :: C.Cache).tone == "warm")
end

-- The host can show a parked pane in every window. Only Tern's listed
-- copy identifies the window that can receive Bring back.
do
	local Model = require("../lib/model")
	local function parked(window: string, unlisted: boolean?): C.List
		local list = assert(WModel.build({
			window = window, gen = "gen-" .. window, now = 100, queue = {}, others = {},
			agents = {{ pane = 7, state = "parked", parked = true, parked_state = "idle", unlisted = unlisted,
				name = window, project = window, cwd = "/" .. window, since = 90, focused = false, alert = false }},
		}))
		local row = list.agents[1]
		row.context, row.context_thresholds = 0.95, { warn = 0.7, bad = 0.9 }
		row.omp = { outdated = true }
		list.facts.context_hot, list.facts.outdated = 1, 1
		return assert(Model.read(list))
	end
	local copy, other, listed = parked("main", true), parked("2", true), parked("3", nil)
	local cached = M.build(nil, "holder", { copy, other }, 100)
	local fallback = cached.windows.main.list
	check("the local cache card remains when no window lists it", #fallback.agents == 1 and fallback.agents[1].window == nil and fallback.agents[1].unlisted == true)
	local relisted, moved = M.build(cached, "holder", { copy, parked("2", nil) }, 101)
	check("the owner alone changing reroutes the card", moved and relisted.windows.main.list.agents[1].window == "2")
	local merged = M.build(nil, "holder", { copy, listed, other }, 100)
	local main = merged.windows.main.list
	check("a listed owner beats both a local copy and a later remote copy", #main.agents == 1 and main.agents[1].window == "3" and main.agents[1].title == "3" and not main.agents[1].unlisted)
	check("Bring back stays local for the owner", merged.windows["3"].list.agents[1].window == nil)
	check("a parked pane counts once in lane, project, context and version totals", main.facts.counts.idle == 1 and main.facts.projects == 1 and main.facts.context_hot == 1 and main.facts.outdated == 1)
end

-- A merged view changes when only time passes: a message nobody took turns
-- into a failure after GRACE, and closes after KEEP. The next build after
-- that second rebuilds, the builds before it do not.
do
	local Links = require("../lib/links")
	local function at(window: string, agent: any, now: number): C.List
		agent.name, agent.project, agent.cwd, agent.focused, agent.alert = "agent", window, "/" .. window, false, false
		return WModel.build({ window = window, gen = "gen-" .. window, now = now, agents = { agent }, queue = {}, others = {}, places = {} })
	end
	local function lists(now: number): { C.List }
		return {
			at("main", { pane = 1, state = "idle", since = 96, turn_started = 90,
				hands = { { to = 2, at = 95, id = "m1", expects_reply = true } } }, now),
			at("2", { pane = 2, state = "idle", since = 80, turn_started = 50 }, now),
		}
	end
	local function lane(view: any): string
		for _, agent in view.windows.main.list.agents do
			if agent.pane == 1 then return agent.lane end
		end
		return "gone"
	end
	local function step(previous: any, now: number): (any, boolean)
		return M.build(previous, "holder", lists(now), now)
	end
	local first = step(nil, 100)
	check("a message just sent holds its sender in working", lane(first) == "working", lane(first))
	local held, held_changed = step(first, 95 + Links.GRACE - 1)
	check("the second before GRACE ends reuses the view", held == first and not held_changed)
	local function accepts(view: M.Snapshot, now: number): boolean
		local beat = table.clone(lease)
		beat.at, beat.merged_at, beat.merged_until, beat.rev = now, now, now + 30, view.rev
		return M.select(view, beat, lists(now)[1], now) ~= nil
	end
	check("a fresh heartbeat cannot extend a pending message past GRACE",
		accepts(first, 95 + Links.GRACE - 1) and not accepts(first, 95 + Links.GRACE))
	local late, late_changed = step(first, 95 + Links.GRACE)
	check("GRACE ended: the sender needs you", late_changed and late.rev == first.rev + 1 and lane(late) == "needs", lane(late))
	local same, same_changed = step(late, 95 + Links.GRACE + 600)
	check("then the view is reused", same == late and not same_changed)
	local back, back_changed = step(late, 95 + Links.GRACE - 1)
	check("a clock set back before GRACE rebuilds", back_changed and lane(back) == "working", lane(back))
	local last, last_changed = step(late, 95 + Links.KEEP)
	check("at KEEP the message is still open", last == late and not last_changed)
	check("a reader drops the old failure only after KEEP",
		accepts(late, 95 + Links.KEEP) and not accepts(late, 95 + Links.KEEP + 1))
	local closed, closed_changed = step(late, 95 + Links.KEEP + 1)
	check("past KEEP it closes", closed_changed and lane(closed) == "idle", lane(closed))
end

T.done()
