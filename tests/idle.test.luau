-- Run with: luau tests/idle.test.luau
-- omp's idle compaction on the cache line, the snooze and the cold return
-- (lib/idle.luau, lib/snooze.luau, lib/cold.luau).
local Idle = require("../lib/idle")
local Snooze = require("../lib/snooze")
local Cold = require("../lib/cold")
local Model = require("../lib/model")
local cache = require("../lib/cache")
local T = require("./helpers/check")
local check = T.check

-- The feed's `idle_compaction`, as the writer reads it from omp's settings.
local s = Idle.read({ enabled = true, threshold = 200000, timeout_s = 300 }) :: Idle.Settings
check("the feed's settings read back", s ~= nil and s.enabled and s.threshold == 200000 and s.timeout_s == 300 and s.order == nil and s.plan == nil)
check("an older feed or a bad value gives none", Idle.read(nil) == nil and Idle.read({ enabled = "yes", threshold = 1, timeout_s = 1 }) == nil and Idle.read({ enabled = true, threshold = 0 / 0, timeout_s = 300 }) == nil)

-- omp 19.5's idle order and its plan for one model (FEED.md `idle_compaction`).
local ordered = Idle.read({ enabled = true, threshold = 200000, timeout_s = 300, order = { "remote", "smolscan", "snapcompact", "shake" }, warm = { "remote" },
	plan = { timer = { "remote" }, cold = { "smolscan", "snapcompact", "shake" }, persistent = false } }) :: Idle.Settings
local steps = Idle.steps(ordered) :: any
check("server compaction first: the timer tries it, a cold send the rest in order",
	steps ~= nil and #steps.timer == 1 and steps.timer[1] == "remote" and table.concat(steps.cold, ",") == "smolscan,snapcompact,shake"
	and ordered.plan ~= nil and (ordered.plan :: Idle.Plan).timer[1] == "remote")
local default = Idle.steps(Idle.read({ enabled = true, threshold = 200000, timeout_s = 300, order = { "spotlight", "shake" }, warm = {} }) :: Idle.Settings) :: any
check("omp's default order arms no timer: both run on a cold send", #default.timer == 0 and table.concat(default.cold, ",") == "spotlight,shake")
local late = Idle.steps(Idle.read({ enabled = true, threshold = 200000, timeout_s = 300, order = { "smolscan", "remote" }, warm = { "remote" } }) :: Idle.Settings) :: any
check("a warm method after a cold one never runs: no timer", #late.timer == 0 and table.concat(late.cold, ",") == "smolscan")
check("no order from omp: no steps", Idle.steps(s) == nil)
check("an order before omp's functions load (no warm list): no steps",
	Idle.steps(Idle.read({ enabled = true, threshold = 200000, timeout_s = 300, order = { "remote", "smolscan" } }) :: Idle.Settings) == nil)

local hour = { last = 1000, ttl = 3600, source = "measured" }
local who = { program = "omp", state = "idle", since = 1200, tokens = 300000, model_key = "anthropic/claude-opus-5-5" }
check("a 1h cache compacts 6 min 5 s before cold", Idle.at(s, hour, who) == 1000 + 3235)
check("a run that settles after that point compacts at once", Idle.at(s, hour, { program = "omp", state = "idle", since = 4400, tokens = 300000 }) == 4400)
local off = table.clone(s); off.enabled = false
check("idle compaction off: no compaction", Idle.at(off, hour, who) == nil)
check("under the threshold: no compaction", Idle.at(s, hour, { program = "omp", state = "idle", since = 1200, tokens = 199999 }) == nil)
check("an agent waiting on a question is not idle", Idle.at(s, hour, { program = "omp", state = "waiting_input", since = 1200, tokens = 300000 }) == nil)
check("a Codex cache never expires: no compaction", Idle.at(s, hour, { program = "omp", state = "idle", since = 1200, tokens = 300000, model_key = "openai-codex/gpt-6.1-terra" }) == nil)
check("omp's plan with a timer marks the line", Idle.at(ordered, hour, who) == 1000 + 3235)
local coldonly = table.clone(ordered); coldonly.plan = { timer = {}, cold = { "smolscan", "shake" }, persistent = false }
check("a model without server compaction arms no timer: no mark", Idle.at(coldonly, hour, who) == nil)
local persistent = table.clone(ordered); persistent.plan = { timer = { "remote" }, cold = { "smolscan" }, persistent = true }
check("omp's plan says the cache never expires: no mark", Idle.at(persistent, hour, who) == nil)
check("a reset cache has compacted already", Idle.at(s, { last = 1000, ttl = 3600, source = "measured", reset = "compaction" }, who) == nil)
check("a miss with no known lifetime gives no compaction deadline", Idle.at(s, { last = 1000, source = "unknown", reset = "miss" }, who) == nil)
check("unknown context: no guess", Idle.at(s, hour, { program = "omp", state = "idle", since = 1200 }) == nil)
check("another program: no guess", Idle.at(s, hour, { program = "claude", state = "idle", since = 1200, tokens = 300000 }) == nil)
check("a 5 min cache compacts after it is cold (300 s delay): nothing on its line", Idle.at(s, { last = 1000, ttl = 300, source = "measured" }, { program = "omp", state = "idle", since = 1020, tokens = 300000 }) == nil)
local quick = table.clone(s); quick.timeout_s = 60
check("a 60 s delay compacts a 5 min cache while warm", Idle.at(quick, { last = 1000, ttl = 300, source = "measured" }, { program = "omp", state = "idle", since = 1020, tokens = 300000 }) == 1080)
check("a 30 min OpenAI cache compacts the delay after it settles", Idle.at(s, { last = 1000, ttl = 1800, source = "rule" }, { program = "omp", state = "idle", since = 1020, tokens = 300000, model_key = "openai/gpt-6.1-sol" }) == 1320)
local rearmed = table.clone(s); rearmed.changed_at = 1620
check("a settings change while idle starts omp's delay again from it", Idle.at(rearmed, { last = 1000, ttl = 1800, source = "rule" }, { program = "omp", state = "idle", since = 1020, tokens = 300000, model_key = "openai/gpt-6.1-sol" }) == 1920
	and (Idle.read({ enabled = true, threshold = 200000, timeout_s = 300, changed_at = 1620 }) :: Idle.Settings).changed_at == 1620)
check("a change before the agent went idle moves nothing", Idle.at(rearmed, hour, { program = "omp", state = "idle", since = 1700, tokens = 300000 }) == 1000 + 3235)

-- The cache line and the snooze.
local now = 2000
local warm = { tone = "warm" :: any, deadline = 4600, ttl = 3600, compacts_at = 4235 }
local line = Model.cache_line(warm, now) :: Model.CacheLine
check("the line marks the compaction at its time left", line ~= nil and line.compacts_left == "6m" and math.abs((line.compacts :: number) - 365 / 3600) < 1e-9)
check("no compaction, no mark", (Model.cache_line({ tone = "warm" :: any, deadline = 4600, ttl = 3600 }, now) :: Model.CacheLine).compacts == nil)
local agent = { pane = 1, lane = "needs", cache = warm } :: any
local ctx = { settings = { snooze_alert = "5" }, now = now } :: any
check("the wake floor is the whole minute before the compaction", Snooze.floor_s(agent) == 420)
check("a 5 min wake moves before the compaction", Snooze.alert_s(ctx, agent) == 420)
check("a 10 min wake stays", Snooze.alert_s({ settings = { snooze_alert = "10" }, now = now } :: any, agent) == 600)
check("without a compaction the wake is the chip's", Snooze.alert_s(ctx, { pane = 1, lane = "needs", cache = { tone = "warm", deadline = 4600, ttl = 3600 } } :: any) == 300)
check("a snooze that would wake at once is not offered", not Snooze.can(agent, 4600 - 400) and Snooze.can(agent, 4600 - 500))
check("a compacted card is cold, so a snoozed one wakes", #Snooze.to_wake({ settings = { snooze_alert = "5" }, now = now, list = { agents = {
	{ pane = 2, lane = "idle", dismissed = true, snoozed = true, since = 1, cache = { tone = "cold", ttl = 3600, undo_until = 4600 } },
} } } :: any, {}) == 1)

-- A crew snooze takes every member that needs you, warmest first; a crew
-- whose members that need you are all cold is not snoozed.
local function crew_list(members: { any }): any
	local panes, needs = {}, {}
	for _, m in members do
		table.insert(panes, m.pane)
		m.crew = 10
		if (m.own_lane or m.lane) == "needs" then table.insert(needs, m.pane) end
	end
	local lane = if #needs > 0 then "needs" else "idle"
	members[1].own_lane, members[1].lane = members[1].lane, lane
	return { agents = members, crews = { { root = 10, members = panes, edges = {}, lane = lane, needs = needs } } }
end
local hot = { tone = "warm", deadline = now + 1800, ttl = 3600 }
local half = { tone = "warm", deadline = now + 900, ttl = 3600 }
local gone = { tone = "cold", deadline = now - 10, ttl = 3600 }
do
	local idle = { agents = {
		{ pane = 1, lane = "idle", since = 3, cache = hot },
		{ pane = 2, lane = "idle", since = 2, cache = gone },
		{ pane = 3, lane = "idle", since = 1, cache = half },
	} } :: any
	local before = Snooze.tiers(idle, half.deadline - 1)
	local at = Snooze.tiers(idle, half.deadline)
	check("the idle order and tiers use the same second before expiry", #before == 2 and before[1].n == 0
		and before[1].agents[1].pane == 1 and before[1].agents[2].pane == 3 and before[2].agents[1].pane == 2)
	check("at expiry a member joins the cold tier in idle order", #at == 2 and at[1].agents[1].pane == 1
		and at[2].n == 1 and at[2].agents[1].pane == 2 and at[2].agents[2].pane == 3)
end
do
	local card = { pane = 2, lane = "idle", dismissed = true, dismissed_at = now - 600, since = 1, cache = gone }
	local missed = { settings = { snooze_alert = "5", snooze_return = "back" }, now = now, list = { agents = { card } } } :: any
	check("Return catches a dismissal whose whole alert interval passed between polls", Snooze.to_wake(missed, {})[1] == 2)
	card.dismissed_at = gone.deadline - 300
	check("Return leaves a card dismissed at its alert out after expiry", #Snooze.to_wake(missed, {}) == 0)
	card.dismissed_at = now
	check("Return leaves a card dismissed while cold out", #Snooze.to_wake(missed, {}) == 0)
	card.cache = { tone = "cold", ttl = 3600, undo_until = now + 300, compacted_at = now - 65 }
	card.dismissed_at = now - 121
	check("an idle write without the earlier timer cannot reverse a dismissal", #Snooze.to_wake(missed, {}) == 0)
	card.cache.compacts_at = now - 65
	check("Return catches a wake missed before idle compaction", Snooze.to_wake(missed, {})[1] == 2)
	card.dismissed_at = now - 120
	check("a dismissal at the compaction wake floor stays done", #Snooze.to_wake(missed, {}) == 0)
end
local mixed = crew_list({
	{ pane = 10, lane = "idle", cache = hot },
	{ pane = 11, lane = "needs", cache = gone },
	{ pane = 12, lane = "needs", cache = half },
})
local picked = Snooze.targets(mixed, mixed.agents[1], now)
check("a crew snooze takes the members that need you, warmest first", #picked == 2 and picked[1].pane == 12 and picked[2].pane == 11)
check("a crew card is snoozed from any member", Snooze.can(mixed.agents[2], now, mixed) and not Snooze.can(mixed.agents[2], now))
-- A request in the middle of a turn keeps no wake time: no Snooze there.
local asking = { pane = 1, lane = "needs", state = "working", cache = hot, reason = { kind = "midturn", source = "signal", at = now - 5 } } :: any
check("a card that waits in the middle of its turn is not snoozed", not Snooze.can(asking, now))
asking.state, asking.reason = "idle", { kind = "asks", source = "signal" }
check("the same card at the end of its turn is", Snooze.can(asking, now))
local held = crew_list({
	{ pane = 10, lane = "needs", state = "idle", cache = hot },
	{ pane = 11, lane = "needs", state = "working", cache = hot, reason = { kind = "midturn", source = "signal", at = now - 5 } },
})
check("nor is a crew with such a member, from any member", not Snooze.can(held.agents[1], now, held) and not Snooze.can(held.agents[2], now, held))
local all_cold = crew_list({ { pane = 10, lane = "idle", cache = hot }, { pane = 11, lane = "needs", cache = gone } })
check("a crew that needs you only from cold members is not snoozed", not Snooze.can(all_cold.agents[1], now, all_cold))

-- A crew's snoozed members wake together, when a warm one is due or none
-- is warm; a cold one alone does not wake them.
local function slept(cache_b: any, cache_c: any): any
	return crew_list({
		{ pane = 10, lane = "idle", cache = hot },
		{ pane = 11, lane = "idle", dismissed = true, snoozed = true, since = 1, cache = cache_b },
		{ pane = 12, lane = "idle", dismissed = true, snoozed = true, since = 1, cache = cache_c },
	})
end
local wctx = { settings = { snooze_alert = "5" }, now = now } :: any
wctx.list = slept(gone, half)
check("a cold member does not wake a crew while another is warm", #Snooze.to_wake(wctx, {}) == 0)
wctx.list.agents[2].snoozed_at, wctx.list.agents[3].snoozed_at = now - 600, now - 600
check("a member warm at snooze wakes the crew even if its cache expired between polls", #Snooze.to_wake(wctx, {}) == 2)
wctx.list.agents[2].snoozed_at = gone.deadline - 100
check("expiry of a member too cold to snooze alone does not wake the crew", #Snooze.to_wake(wctx, {}) == 0)
wctx.list = slept(gone, { tone = "warm", deadline = now + 200, ttl = 3600 })
check("a warm member at its wake time wakes the whole crew", #Snooze.to_wake(wctx, {}) == 2)
wctx.list = slept(gone, gone)
check("a crew with no warm member left wakes", #Snooze.to_wake(wctx, {}) == 2)
check("a woken spell is not woken twice", #Snooze.to_wake(wctx, { [11] = 1, [12] = 1 }) == 0)
local landing = crew_list({
	{ pane = 10, lane = "idle", cache = hot, since = now - 600 },
	{ pane = 11, lane = "idle", dismissed = true, snoozed = true, snoozed_at = now, since = 1, cache = gone, snooze_group = "g", snooze_panes = { 11, 12 } },
	{ pane = 12, lane = "needs", cache = half, since = now - 100 },
})
wctx.list = landing
check("a cold member's snooze that lands before a warm one's wakes nothing", #Snooze.to_wake(wctx, {}) == 0)
wctx.now = now + 599
check("however long the warm member's snooze takes to land", #Snooze.to_wake(wctx, {}) == 0)
wctx.now = now + 600
check("a snooze that never lands holds the crew up only until its action expires", #Snooze.to_wake(wctx, {}) == 1)
wctx.now = now
landing.agents[2].snooze_panes = { 11 }
check("a member outside the snooze group (one Focus hid) holds nothing up", #Snooze.to_wake(wctx, {}) == 1)
landing.agents[2].snooze_panes = { 11, 12 }
check("a crew's tab offers Snooze while the crew needs you", Snooze.can(landing.agents[1], now, landing))
landing.agents[3].lane, landing.crews[1].lane = "working", "working"
check("a crew with only cold members snoozed wakes once nobody still needs you", #Snooze.to_wake(wctx, {}) == 1)
landing.agents[3].lane, landing.agents[3].since = "needs", now + 5
check("a need that began after the snooze wakes the crew whole", #Snooze.to_wake(wctx, {}) == 1)
local woke = slept(gone, hot)
woke.agents[3].dismissed, woke.agents[3].snoozed, woke.agents[3].lane, woke.agents[3].since = false, nil, "needs", 1
woke.agents[2].snooze_group, woke.agents[2].snoozed_at, woke.agents[3].woke_group = "g", now, "g"
wctx.list = woke
check("a member whose group woke before it (a due member, a wake by hand) wakes too", #Snooze.to_wake(wctx, {}) == 1)
local split = slept(hot, hot)
split.agents[2].snooze_group, split.agents[2].snoozed_at = "a", now
split.agents[3].snooze_group, split.agents[3].snoozed_at = "b", now
table.insert(split.agents, { pane = 13, crew = 10, lane = "needs", since = 1, woke_group = "a" })
table.insert(split.crews[1].members, 13)
wctx.list = split
local up = Snooze.to_wake(wctx, {})
check("a member's wake wakes only its own snooze group", #up == 1 and up[1] == 11)
local keep = { ["10/b"] = true, ["10/zz"] = true }
check("a group whose wake began keeps waking; a finished one is dropped", #Snooze.to_wake(wctx, {}, keep) == 2 and keep["10/zz"] == nil)
split.agents[4].woke_group = nil
local marked = Snooze.to_wake(wctx, {}, nil, { b = now })
check("a shared wake mark wakes its group after the member that woke began a new spell", #marked == 1 and marked[1] == 12)
local waking = { ["10/"] = true, ["99/"] = true }
wctx.list = slept(gone, half)
check("a crew whose wake began keeps waking", #Snooze.to_wake(wctx, {}, waking) == 2 and waking["99/"] == nil)
local riding = slept({ tone = "warm", deadline = now + 100, ttl = 3600 }, hot)
riding.agents[2].snoozed_at, riding.agents[3].snoozed_at = now - 5, now - 5
wctx.list = riding
check("a member snoozed past its wake time does not wake the crew", #Snooze.to_wake(wctx, {}) == 0)
local four = slept({ tone = "warm", deadline = now + 240, ttl = 3600 }, hot)
four.agents[2].snoozed_at, four.agents[3].snoozed_at = now, now
wctx.list = four
check("a member warm at its snooze wakes the crew under a longer alert set later", #Snooze.to_wake(wctx, {}) == 2)
do
	local staggered = slept(hot, half)
	staggered.agents[2].snooze_group, staggered.agents[3].snooze_group = "g", "g"
	staggered.agents[2].snoozed_at, staggered.agents[3].snoozed_at = now - 20, now - 5
	table.insert(staggered.agents, { pane = 13, crew = 10, lane = "needs", since = now - 10 })
	table.insert(staggered.crews[1].members, 13)
	wctx.list = staggered
	check("a need between two members' snoozes wakes the whole group", #Snooze.to_wake(wctx, {}) == 2)
	local compacted = slept({ tone = "cold", ttl = 3600, undo_until = now + 300, compacts_at = now - 65, compacted_at = now - 20 }, hot)
	compacted.agents[2].snoozed_at, compacted.agents[3].snoozed_at = now - 600, now - 600
	wctx.list = compacted
	check("a crew does not miss a warm member's wake while omp compacts it", #Snooze.to_wake(wctx, {}) == 2)
	compacted.agents[2].snoozed_at = now - 100
	check("a rider already past its floor does not wake the crew on compaction", #Snooze.to_wake(wctx, {}) == 0)
end
local both = slept(hot, half)
check("a snoozed crew's idle face is the member that goes cold first", Model.idle_face(both, both.agents[1], now).pane == 12)

-- The cold return while the full context is still cached.
local model = { name = "Opus", window = 1000000, cost = { input = 4, output = 20, cacheRead = 0.2, cacheWrite = 5 } }
local summary = { id = "c1", method = "remote", reason = "idle", at = 1000, before = 369000, after = 37000, goals = {}, cover = 0.22, user_since = 0, undo = "ok" }
local function facts(undo_until: number?): Cold.Facts
	return Cold.facts({ pane = 3, state = "idle", model_key = "anthropic/claude-opus-5-5", context_tokens = 37000, compaction = summary,
		cache = { tone = "cold", ttl = 3600, undo_until = undo_until } }, now, { models = { ["anthropic/claude-opus-5-5"] = model } }) :: Cold.Facts
end
local open = facts(now + 300)
local full = nil
for _, way in open.here.ways do if way.id == "full" then full = way end end
check("a compacted card offers its choices at once", open ~= nil and open.summary ~= nil)
check("the cached full context costs a cache read", full ~= nil and full.cached == true and math.abs((full.price :: number) - 369000 * 0.2 / 1e6) < 1e-9)
-- The cost and room rule (Cold.decide_warm; dev/research/cold-warm-bench):
-- the summary costs 4 calls' cache reads more up front here.
check("the summary wins back its first send after 4 calls", Cold.break_even(open) == 4)
check("with the work ahead unknown or long, the summary is recommended", (Cold.decide_warm(open, "Go on", nil) :: Cold.Decision).rule == "keep"
	and (Cold.decide_warm(open, "Go on", 13) :: Cold.Decision).rule == "keep")
check("after a short last turn, the cached full context is", (Cold.decide_warm(open, "Go on", 2) :: Cold.Decision).rule == "full"
	and Cold.offer(open, { omp_session = "s", pane = 3 }, Cold.decide_warm(open, "Go on", 2) :: Cold.Decision).offer_shown == false)
local near = table.clone(summary); near.before = 780000
check("near the window the summary is recommended for its room", (Cold.decide_warm(Cold.facts({ pane = 3, state = "idle", model_key = "anthropic/claude-opus-5-5", context_tokens = 37000, compaction = near,
	cache = { tone = "cold", ttl = 3600, undo_until = now + 300 } }, now, { models = { ["anthropic/claude-opus-5-5"] = model } }) :: Cold.Facts, "Go on", 2) :: Cold.Decision).rule == "keep")
check("too close to the deadline it is not cached for the send", facts(now + Cold.UNDO_MARGIN - 1).undo == nil and Cold.decide_warm(facts(now + Cold.UNDO_MARGIN - 1), "Go on", nil) == nil)
check("after the deadline the full context is priced cold again", (function()
	for _, way in facts(nil).here.ways do if way.id == "full" then return way.cached == nil and math.abs((way.price :: number) - 369000 * 8 / 1e6) < 1e-9 end end
	return false
end)())

-- cache.state hands the window the undo window.
local st = cache.state({ last = 1000, ttl = 3600, reset = "compaction", source = "measured" }, now)
check("cache.state gives the undo window, not a deadline", st.deadline == nil and st.undo_until == 4600)

-- The cache is per model: after a compaction another model has no undo
-- window, and the model that wrote the cache has it again.
do
	local function turns(...: any): any
		local out: { any } = { { type = "message", message = { role = "assistant", provider = "anthropic", model = "claude-opus-5-5",
			timestamp = 1000, usage = { cacheWrite = 1 } } }, { type = "compaction" } }
		for _, model in { ... } do table.insert(out, { type = "model_change", model = model }) end
		return cache.observe(out)
	end
	check("a transcript's model switch after a compaction ends the undo window", turns("anthropic/claude-sonnet-5-5").reset == "model")
	check("a switch back has it again", turns("anthropic/claude-sonnet-5-5", "anthropic/claude-opus-5-5").reset == "compaction")
	local Feed = require("../lib/feed")
	local function fed(model: string): string?
		return Feed.obs({ model = model, cache = { at = 1000, provider = "anthropic", model = "claude-opus-5-5", reset = "compaction" } } :: any).reset
	end
	check("the feed's compaction reset is a model reset under another model", fed("anthropic/claude-sonnet-5-5") == "model")
	check("a cache with no model name counts no switch", Feed.obs({ model = "anthropic/claude-sonnet-5-5",
		cache = { at = 1000, provider = "anthropic", reset = "compaction" } } :: any).reset == "compaction")
	check("and stays a compaction reset under the cache's model", fed("anthropic/claude-opus-5-5") == "compaction")
end

-- The line in the meter's own parts and mark (lib/ui.luau).
local U = require("../lib/ui")
U.use({
	node = function(k: string, p: any, c: any?) return { k = k, p = p, c = c } end,
	el = function(tag: string, p: any, c: any?) return { tag = tag, p = p, c = c } end,
})
do
	local card = { pane = 2, snoozed = true, snooze_alert = "2", cache = { tone = "warm", ttl = 300, deadline = now + 260, compacts_at = now + 240 } } :: any
	local chips = Snooze.row(ctx, card).c[3].c
	check("a compaction 20 seconds before cold offers no unusable one-minute wake",
		#chips == 1 and chips[1].p.key == "n2" and chips[1].p.actions.click == "snooze-alert=2:2")
end
local function meter(node: any): any
	for _, kid in node.c do if kid.k == "meter" then return kid.p end end
	return nil
end
local ahead = meter(U.cache_line(warm, now) :: any)
check("the stretch from the compaction point to cold is the meter's hatched first part, the mark at the point",
	ahead.parts[1].hatch == true and math.abs(ahead.parts[1].value - 365 / 3600) < 1e-9
	and ahead.parts[2].hatch == nil and math.abs(ahead.parts[1].value + ahead.parts[2].value - ahead.value) < 1e-9
	and math.abs(ahead.marks[1].at - 365 / 3600) < 1e-9)
local plain = meter(U.cache_line({ tone = "warm" :: any, deadline = 4600, ttl = 3600 }, now) :: any)
check("no compaction: one fill, no mark", plain.parts == nil and plain.marks == nil)
local kept = U.cache_line({ tone = "cold" :: any, ttl = 3600, undo_until = now + 300, compacted_at = now - 65 }, now, nil, "c1") :: any
local kept_meter = meter(kept)
check("after the compaction the line runs on hatched to cold, the mark where it fell, the moment's icon once",
	#kept_meter.parts == 1 and kept_meter.parts[1].hatch == true and math.abs(kept_meter.value - 300 / 3600) < 1e-9
	and math.abs(kept_meter.marks[1].at - 365 / 3600) < 1e-9 and kept.c[2] ~= nil and kept.c[2].p.key == "spark-c1")
local early = meter(U.cache_line({ tone = "cold" :: any, ttl = 3600, undo_until = now + 770, compacted_at = now - 1470 }, now) :: any)
check("a summary written 37 min before cold: the mark where it fell, the dashes short of it",
	math.abs(early.marks[1].at - 2240 / 3600) < 1e-9 and early.value < early.marks[1].at)
check("without the summary's time there is no line", U.cache_line({ tone = "cold" :: any, ttl = 3600, undo_until = now + 300 }, now) == nil)
check("a cold cache with nothing cached has no line", U.cache_line({ tone = "cold" :: any, ttl = 3600 }, now) == nil)
check("the moment lasts Idle.MOMENT_S, for idle compactions only", Idle.moment(summary, summary.at + 1) == "c1"
	and Idle.moment(summary, summary.at + Idle.MOMENT_S) == nil and Idle.moment({ id = "m", reason = "manual", at = 1000 }, 1001) == nil)

-- The open card's context line: its note (lib/v_cold.luau V.line).
local VCold = require("../lib/v_cold")
local function note(c: any, extra: any?): any
	local a: any = { pane = 3, state = "idle", model_key = "anthropic/claude-opus-5-5", current_model = "anthropic/claude-opus-5-5",
		context = 0.42, context_total = "1M", context_tokens = 420000, cache = c }
	for k, v in extra or {} do a[k] = v end
	return VCold.line({ now = now, cold = { settings = Cold.settings(nil), catalog = { models = { ["anthropic/claude-opus-5-5"] = model } } } }, a).p
end
local far = note({ tone = "warm", deadline = now + 2400, ttl = 3600, compacts_at = now + 2035 })
check("far from omp's compaction the note is the model's", string.find(far.total, "1M", 1, true) ~= nil and string.find(far.total, "compact", 1, true) == nil)
local soon = note({ tone = "expiring", deadline = now + 900, ttl = 3600, compacts_at = now + 535 })
check("in the cache's last quarter the note says when omp compacts it, grey in the model's place",
	string.find(soon.total, "compacts in 8m", 1, true) ~= nil and string.sub(soon.role, 1, 16) == "ar.context.model")
local lapsed = note({ tone = "cold", ttl = 3600, deadline = now - 3600, compacts_at = now - 3900 },
	{ context = 0.02, context_tokens = 20000 })
check("after the cache expired the note no longer says a compaction is due",
	string.find(lapsed.total, "compact", 1, true) == nil and string.find(lapsed.total, "1M", 1, true) ~= nil, lapsed.total)
local cached = note({ tone = "cold", ttl = 3600, undo_until = now + 300 }, { context = 0.037, context_tokens = 37000, compaction = summary })
check("compacted, the full context still cached: a grey note with the summary and the time left",
	string.find(cached.total, "compacted 369K→37K · full context 5m", 1, true) ~= nil and string.sub(cached.role, 1, 16) == "ar.context.model")
local paid = note({ tone = "cold", ttl = 3600 }, { context = 0.037, context_tokens = 37000, compaction = summary })
check("once a send pays for the cache: the cold note, as before", paid.role == "ar.context.neutral" and paid.total == "summary 369K→37K")
local manual = { id = "m1", method = "snapcompact", reason = "manual", at = now - 60, before = 74000, after = 36000, goals = {}, user_since = 0, undo = "none" }
local snapped = note({ tone = "warm", deadline = now + 3000, ttl = 3600 }, { context = 0.036, context_tokens = 36000, compaction = manual })
check("a compaction you ran shows on the context line until the next prompt, grey in the model's place",
	string.find(snapped.total, "snapcompact 74K→36K", 1, true) ~= nil and string.sub(snapped.role, 1, 16) == "ar.context.model"
		and string.find(snapped.title, "no prompt since", 1, true) ~= nil, snapped.total)
local snapped_cold = note({ tone = "cold", ttl = 3600 }, { context = 0.185, context_tokens = 185000, compaction = manual })
check("cold after a compaction you ran: the note names it in the warning colour, the price in the title",
	snapped_cold.role == "ar.context.neutral" and snapped_cold.total == "\u{f0068} snapcompact 74K→36K"
		and string.find(snapped_cold.title, "Cold · next send", 1, true) ~= nil, snapped_cold.total)
local prompted = table.clone(manual)
prompted.user_since = 1
check("a prompt since takes the compaction's note away", string.find(note({ tone = "warm", deadline = now + 3000, ttl = 3600 }, { compaction = prompted }).total, "74K", 1, true) == nil)

-- A crew tab draws its member with a copy of the roster's `ui` (Crew.card):
-- the compaction sheet a tap opened (the roster's own state, written by its
-- act) still shows for that member (0.267.0).
do
	local U = require("../lib/ui")
	local Fake = require("./helpers/fake_ui")
	U.use(Fake.ui)
	local Sheet = require("../lib/compact_sheet")
	local worker: any = { pane = 3, lane = "needs", state = "idle", omp = { version = "19.5.1" }, model_key = "anthropic/claude-opus-5-5",
		current_model = "anthropic/claude-opus-5-5", context = 0.037, context_total = "1M", context_tokens = 37000, compaction = summary,
		cache = { tone = "cold", ttl = 3600, undo_until = now + 300 } }
	local list = { agents = { worker } }
	local function drawn(shared: boolean): any
		local roster_ui: any = { view = "agents", open = 7, crew_active = 3, drafts = {} }
		Sheet.act({ ui = roster_ui, list = list }, "compact-open", "3:auto", function() end)
		local tab_ui = table.clone(roster_ui)
		tab_ui.open, tab_ui.crew_active = 3, nil
		return Sheet.layer({ now = now, ui = tab_ui, ui_root = if shared then roster_ui else nil, list = list }, nil)
	end
	check("a copy of ui with no roster ui of its own finds no open sheet", drawn(false) == nil)
	local layer = drawn(true)
	check("a crew tab draws the sheet a tap opened, before the member's next send", layer ~= nil
		and string.find(Fake.text(layer), "Before your message", 1, true) ~= nil
		and string.find(Fake.text(layer), "Restore the full context: 369K, not the 37K summary.", 1, true) ~= nil
		and string.find(Fake.text(layer), "The full context stays cached for 5m", 1, true) ~= nil, if layer ~= nil then Fake.text(layer) else "")
end

T.done()
