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
local s = Idle.read({ enabled = true, threshold = 200000, timeout_s = 300, methods = { "remote", "snapcompact", "soft" } }) :: Idle.Settings
check("the feed's settings read back", s ~= nil and s.enabled and s.threshold == 200000 and s.timeout_s == 300 and s.methods[1] == "remote")
check("an older feed or a bad value gives none", Idle.read(nil) == nil and Idle.read({ enabled = "yes", threshold = 1, timeout_s = 1 }) == nil and Idle.read({ enabled = true, threshold = 0 / 0, timeout_s = 300 }) == nil)

local hour = { last = 1000, ttl = 3600, source = "measured" }
local who = { program = "omp", state = "idle", since = 1200, tokens = 300000, model_key = "anthropic/claude-opus-5-5" }
check("a 1h cache compacts 6 min 5 s before cold", Idle.at(s, hour, who) == 1000 + 3235)
check("a run that settles after that point compacts at once", Idle.at(s, hour, { program = "omp", state = "idle", since = 4400, tokens = 300000 }) == 4400)
local off = table.clone(s); off.enabled = false
check("idle compaction off: no compaction", Idle.at(off, hour, who) == nil)
check("under the threshold: no compaction", Idle.at(s, hour, { program = "omp", state = "idle", since = 1200, tokens = 199999 }) == nil)
check("an agent waiting on a question is not idle", Idle.at(s, hour, { program = "omp", state = "waiting_input", since = 1200, tokens = 300000 }) == nil)
check("a Codex cache never expires: no compaction", Idle.at(s, hour, { program = "omp", state = "idle", since = 1200, tokens = 300000, model_key = "openai-codex/gpt-6.1-terra" }) == nil)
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
	and (Idle.read({ enabled = true, threshold = 200000, timeout_s = 300, methods = {}, changed_at = 1620 }) :: Idle.Settings).changed_at == 1620)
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

-- The cold return while the full context is still cached.
local model = { name = "Opus", window = 1000000, cost = { input = 4, output = 20, cacheRead = 0.2, cacheWrite = 5 } }
local summary = { id = "c1", method = "remote", reason = "idle", at = 1000, before = 369000, after = 37000, goals = {}, cover = 0.22, user_since = 0, undo = "ok" }
local function facts(undo_until: number?): Cold.Facts
	return Cold.facts({ pane = 3, state = "idle", model_key = "anthropic/claude-opus-5-5", context_tokens = 37000, compaction = summary,
		cache = { tone = "cold", ttl = 3600, undo_until = undo_until } }, now, { models = { ["anthropic/claude-opus-5-5"] = model } }, nil, Cold.settings(nil)) :: Cold.Facts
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
	cache = { tone = "cold", ttl = 3600, undo_until = now + 300 } }, now, { models = { ["anthropic/claude-opus-5-5"] = model } }, nil, Cold.settings(nil)) :: Cold.Facts, "Go on", 2) :: Cold.Decision).rule == "keep")
check("too close to the deadline it is not cached for the send", facts(now + Cold.UNDO_MARGIN - 1).undo == nil and Cold.decide_warm(facts(now + Cold.UNDO_MARGIN - 1), "Go on", nil) == nil)
check("after the deadline the full context is priced cold again", (function()
	for _, way in facts(nil).here.ways do if way.id == "full" then return way.cached == nil and math.abs((way.price :: number) - 369000 * 8 / 1e6) < 1e-9 end end
	return false
end)())

-- cache.state hands the window the undo window.
local st = cache.state({ last = 1000, ttl = 3600, reset = "compaction", source = "measured" }, now)
check("cache.state gives the undo window, not a deadline", st.deadline == nil and st.undo_until == 4600)

-- The line in the meter's own parts and mark (lib/ui.luau).
local U = require("../lib/ui")
U.use({
	node = function(k: string, p: any, c: any?) return { k = k, p = p, c = c } end,
	el = function(tag: string, p: any, c: any?) return { tag = tag, p = p, c = c } end,
})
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
local cached = note({ tone = "cold", ttl = 3600, undo_until = now + 300 }, { context = 0.037, context_tokens = 37000, compaction = summary })
check("compacted, the full context still cached: a grey note with the summary and the time left, a tap opens the choices",
	string.find(cached.total, "compacted 369K→37K · full context 5m", 1, true) ~= nil and string.sub(cached.role, 1, 16) == "ar.context.model"
	and cached.actions.click == "cold-pop=3")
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

-- A crew tab draws its member with a copy of the roster's `ui` (Crew.card),
-- under the crew's card: the context choices a tap opened (the roster's own
-- state, VCold.act) still show there, under that card's path, and a tap on
-- one of their rows reaches the member, not the crew's lead (0.267.0).
do
	local U = require("../lib/ui")
	local Fake = require("./helpers/fake_ui")
	U.use(Fake.ui)
	local CREW_PATH = "main.app.body.lanes.a.needs.body.inner.a7"
	local worker: any = { pane = 3, lane = "needs", state = "idle", model_key = "anthropic/claude-opus-5-5", current_model = "anthropic/claude-opus-5-5",
		context = 0.037, context_total = "1M", context_tokens = 37000, compaction = summary,
		cache = { tone = "cold", ttl = 3600, undo_until = now + 300 } }
	local function drawn(shared: boolean): ({ any }, any)
		local roster_ui: any = { view = "agents", open = 7, crew_active = 3, drafts = {} }
		local base = { now = now, ui = roster_ui, ui_root = if shared then roster_ui else nil,
			card_path = function(_agent: any): string return CREW_PATH end,
			cold = { settings = Cold.settings(nil), catalog = { models = { ["anthropic/claude-opus-5-5"] = model } } } }
		VCold.act({ ui = roster_ui }, "cold-pop", "3", function() end)
		local tab = table.clone(base)
		tab.ui = table.clone(roster_ui)
		tab.ui.open, tab.ui.crew_active = 3, nil
		local out = { U.div("ctx-stub", nil, "ctx"), U.div("reply-stub", nil, "reply") }
		VCold.decorate(tab, worker, out)
		return out, roster_ui
	end
	check("a copy of ui with no roster ui of its own finds no open choices", #(drawn(false)) == 3)
	local out, roster_ui = drawn(true)
	check("a crew tab draws the choices a tap opened", #out == 4)
	local lists = Fake.all(U.div("", out, "root"), function(n: any) return n.k == "list" and type(n.p.selected) == "string" end)
	check("their lit row's path is under the crew's card", #lists > 0 and string.sub(lists[1].p.selected, 1, #CREW_PATH + 1) == CREW_PATH .. ".")
	check("a tap on a row there reaches the worker's choices", VCold.select({ ui = roster_ui, list = { agents = { worker } } },
		{ ev = "select", id = CREW_PATH .. ".quick.drawer.warm", item = CREW_PATH .. ".quick.drawer.warm.warm-full" }))
end

T.done()
