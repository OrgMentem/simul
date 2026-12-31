-- Run with: luau tests/cold.test.luau
local Cold = require("../lib/cold")
local T = require("./helpers/check")
local check = T.check
local function near(a: number?, b: number): boolean return a ~= nil and math.abs(a - b) < 0.000001 end
local model = { name = "Opus", window = 1000000, cost = { input = 4, output = 20, cacheRead = 0.2, cacheWrite = 5 } }
local summary = { id = "c1", method = "remote", reason = "idle", at = 1000, before = 369000, after = 37000,
	goals = { "1. Keep the paging unchanged." }, cover = 0.22, user_since = 0, undo = "ok" }
check("idle remote undo is a summary", Cold.summary(summary) ~= nil)
for _, change in { { "method", "soft" }, { "reason", "manual" }, { "undo", "none" }, { "user_since", 1 } } do
	local c = table.clone(summary); c[change[1]] = change[2]
	check("summary excludes " .. change[1], Cold.summary(c) == nil)
end
check("bad goals fail closed", Cold.compaction({ id = "x", at = 1, user_since = 0, undo = "ok", goals = { string.rep("a", 161) } }) == nil)
do
	local c = table.clone(summary) :: any
	c.reader, c.unread = "openai-codex", true
	check("a summary that the model cannot read is none to keep or undo", Cold.summary(c) == nil and Cold.compaction(c).unread == true)
	check("a switch of model alone changes the key", Cold.compaction_key(Cold.compaction(c)) ~= Cold.compaction_key((function() c.unread = false; return Cold.compaction(c) end)()))
	check("read by its own provider it is one again", Cold.summary(c) ~= nil and (Cold.summary(c) :: any).reader == "openai-codex")
	check("a Snapcompact larger than its count before has no count before", Cold.before("snapcompact", 97692, 186854) == nil
		and Cold.before("snapcompact", 182000, 23000) == 182000 and Cold.before("remote", 30000, 47000) == 30000 and Cold.before("snapcompact", nil, 5) == nil)
end
local unknown = table.clone(summary); unknown.cover = nil; unknown.before = nil
check("nullable signal and token count survive", Cold.compaction(unknown) ~= nil and Cold.compaction(unknown).cover == nil)
check("all summary facts affect the change key", Cold.compaction_key(summary) ~= Cold.compaction_key(unknown))
-- The numbers are lib/compact_estimate.luau's (tests/compact_estimate.test.luau).
local prices = Cold.prices(37000, model, "anthropic/opus", 3600, 369000)
check("keep price uses the summarized context", near(prices.price, 0.296))
check("snap estimate is 49% of the pre-summary context", near(prices.ways[1].after, 180810) and prices.ways[1].estimate)
check("snap estimate has no model call cost", near(prices.ways[1].price, 1.44648))
check("full context uses its own tier and size", prices.ways[2].after == 369000 and near(prices.ways[2].price, 2.952))
check("after a summary: the restored context, or snapcompact on it", #prices.ways == 2)
local ordinary = Cold.prices(300000, model, "anthropic/opus", 3600, nil)
check("a cold card with no summary weighs the two methods with no model call", #ordinary.ways == 2
	and ordinary.ways[1].id == "shake" and near(ordinary.ways[1].after, 126000) and ordinary.ways[2].id == "snapcompact" and near(ordinary.ways[2].after, 147000))
check("under omp's target snapcompact has no measured size and is left out", #Cold.prices(51000, model, "anthropic/opus", 3600, nil).ways == 1)
local small_before = Cold.prices(37000, model, "anthropic/opus", 3600, 60000)
check("after a restore snapcompact stays a choice with no measured size: the restored context is only its ceiling", #small_before.ways == 2
	and small_before.ways[1].id == "snap" and small_before.ways[1].bound == true and small_before.ways[1].after == 60000 and prices.ways[1].bound == nil)
local bound_offer = Cold.offer({ tokens = 37000, summary = summary, here = small_before }, { pane = 7, omp_session = "s" },
	{ rule = "keep", reason = "Reason", signals = { status_or_go = false, msg_len = 100 } })
check("a ceiling is never logged as the snapcompact estimate", bound_offer.snap_est == nil and bound_offer.price.snap == nil and bound_offer.price.full ~= nil)
check("snapcompact on a standing summary uses that summary's share, as the sheet does",
	near(Cold.prices(300000, model, "anthropic/opus", 3600, nil, nil, "remote").ways[2].after, 96000)
		and near(Cold.prices(37000, model, "anthropic/opus", 3600, 369000, nil, "remote").ways[1].after, 180810))
check("a step over the model window cannot run", Cold.prices(37000, { name = "Small", window = 100000, cost = model.cost }, "anthropic/small", 3600, 369000).ways[1].off == true)
check("restore outcomes outside the feed's set read as absent", Cold.restore({ from = "c", outcome = "maybe", at = 1 }) == nil
	and Cold.restore({ from = "c", outcome = "refused", at = 1 }).outcome == "refused")
check("room uses 850K tokens", Cold.room(184500) == 665500)
check("room clamps at zero", Cold.room(1000000) == 0)
check("token size formatting", Cold.short(369000) == "369K" and Cold.short(1000000) == "1M")
check("token size: a count that would round to 1000K reads in millions (simul-8f1994b37d48185a)",
	Cold.short(999600) == "1M" and Cold.short(999499) == "999K" and Cold.short(999.5) == "1K" and Cold.short(999) == "999")
check("money formatting", Cold.money(1.476) == "$1.48" and Cold.money(1) == "$1")
check("thinking suffix strips", Cold.model_key("anthropic/opus:max") == "anthropic/opus")
check("model id suffix stays", Cold.model_key("openrouter/model:free") == "openrouter/model:free")
do
	-- The context from before the summary, while its cache entry lasts.
	local now = 10000
	local agent = { state = "idle", model_key = "anthropic/opus", current_model = "anthropic/opus", model_role = "slow",
		context_tokens = 37000, compaction = summary, cache = { deadline = now - 1, ttl = 3600, undo_until = now + 600 } }
	local f = assert(Cold.facts(agent, now, { models = { ["anthropic/opus"] = model } }))
	check("the full context still cached costs a cache read", f.here.ways[2].cached == true and near(f.here.ways[2].price, 369000 * 0.2 / 1e6))
	local free_read = { name = "Free read", window = 1000000, cost = { input = 4, output = 20, cacheRead = 0, cacheWrite = 5 } }
	local free = assert(Cold.facts(agent, now, { models = { ["anthropic/opus"] = free_read } }))
	check("a zero-cost cached read is not a miss", free.here.ways[2].price == 0 and Cold.decide_warm(free, "", 1).rule == "full")
	local unpriced = assert(Cold.facts(agent, now, nil))
	check("an unpriced model still has no price for the cached read", unpriced.here.ways[2].price == nil)
	local manual = table.clone(summary); manual.reason, manual.user_since = "manual", 2
	local standing = assert(Cold.facts({ state = "idle", model_key = "anthropic/opus", context_tokens = 300000, compaction = manual,
		cache = { deadline = now - 1, ttl = 3600 } }, now, { models = { ["anthropic/opus"] = model } }))
	check("a cold card on a summary that is not omp's idle one weighs snapcompact at that summary's share",
		standing.summary == nil and near(standing.here.ways[2].after, 96000))
end
do
	-- A model missing from the catalog takes the feed's numeric window, never the label.
	local now = 10000
	local agent = { state = "idle", model_key = "x/unknown", model = "Unknown", context = 0.5, context_total = "1M", context_window = 1e9, cache = { deadline = now - 1, ttl = 3600 } }
	local f = Cold.facts(agent, now, { models = {} })
	check("the feed's numeric window prices an uncatalogued model", f ~= nil and f.tokens == 5e8 and (f.here :: any).model.window == 1e9)
end
do
	local user = { default = "anthropic/claude-opus-5-5", smol = "mistral/zai-glm-5-3:auto", slow = "anthropic/claude-opus-5-5:max" }
	local ModelRole = require("../lib/model_role")
	check("the role: the recorded role while it names the session's model; thinking plays no part",
		ModelRole.current(user, "anthropic/claude-opus-5-5", "slow") == "slow"
			and ModelRole.current(user, "anthropic/claude-opus-5-5", "default") == "default"
			and ModelRole.current({ plan = "openai/gpt-y:high" }, "openai/gpt-y", "plan") == "plan")
	check("a temporary pick has no role; missing or stale roles use the first match",
		ModelRole.current(user, "anthropic/claude-opus-5-5", "temporary") == nil
			and ModelRole.current(user, "anthropic/claude-opus-5-5", nil) == "default"
			and ModelRole.current(user, "mistral/zai-glm-5-3", "slow") == "smol"
			and ModelRole.current({ slow = "a/b:max" }, "x/y", nil) == "default")
	check("the role: none when no role names the model or the roles are unread",
		ModelRole.current(user, "openai/gpt-x", "temporary") == nil
			and ModelRole.current(nil, "anthropic/claude-opus-5-5", "slow") == nil)
	check("the word for where the session stands: its role, else omp's word for a pick with no role",
		ModelRole.word(user, "anthropic/claude-opus-5-5", "slow") == "slow"
			and ModelRole.word(user, "anthropic/claude-opus-5-5", "temporary") == "temporary"
			and ModelRole.word(user, "openai/gpt-x", nil) == nil
			and ModelRole.word(user, nil, "slow") == nil)
	check("a switch target names its role, then model:level after the switch; a role with no level keeps the session's",
		ModelRole.target(user, "smol", "high", "auto") == "smol · zai-glm-5-3:auto"
			and ModelRole.target(user, "slow", "high", "auto") == "slow · claude-opus-5-5:max"
			and ModelRole.target(user, "default", "high", "auto") == "default · claude-opus-5-5:auto"
			and ModelRole.target(user, "default", "max", "max") == "default · claude-opus-5-5:max"
			and ModelRole.target(user, "default", "high", nil) == "default · claude-opus-5-5:high"
			and ModelRole.target(user, "default", nil, nil) == "default · claude-opus-5-5")
	check("a user's own cycle order decides between roles on one model",
		ModelRole.current({ default = "a/b", fast = "a/b:low" }, "a/b", nil, { "fast", "default" }) == "fast")
	-- The context line: only what the config does not tell (PRODUCT.md, What
	-- to Show 5). `{}`: the feed says this omp runs no selector of its own.
	local OPUS, FABLE, GLM = "anthropic/claude-opus-5-5", "anthropic/claude-fable-5-2", "mistral/zai-glm-5-3"
	local function id(model: string?, role: string?, effort: string?, configured: string?, overrides: { [string]: string }?): string
		return tostring(ModelRole.identity(user, overrides, model, role, effort, configured))
	end
	local cases: { { any } } = {
		{ "default at a fixed level shows it: Simul does not read omp's default level", id(OPUS, "default", "high", "high", {}), "high" },
		{ "auto's pick always shows", id(OPUS, "default", "xhigh", "auto", {}), "xhigh(auto)" },
		{ "slow at its own level: the role alone", id(OPUS, "slow", "max", "max", {}), "slow" },
		{ "slow after Shift+Tab", id(OPUS, "slow", "off", "off", {}), "slow · off" },
		{ "smol on auto, its own level", id(GLM, "smol", "low", "auto", {}), "smol · low(auto)" },
		{ "smol fixed after Shift+Tab", id(GLM, "smol", "low", "low", {}), "smol · low" },
		{ "a session's own default names its model alone", id(FABLE, "default", "xhigh", "auto", { default = FABLE }), "claude-fable-5-2:xhigh(auto)" },
		{ "a /switch pick: omp's word and the model", id(FABLE, "temporary", "high", "high", {}), "temporary · claude-fable-5-2:high" },
		{ "unknown overrides: the model always shows", id(OPUS, "slow", "max", "max", nil), "slow · claude-opus-5-5" },
		{ "unknown overrides and level: the level unless it is the role's", id(OPUS, "default", "high", nil, nil), "claude-opus-5-5:high" },
		{ "an unknown model says nothing", id(nil, "slow", "max", "max", {}), "nil" },
		{ "default with a level of its own, as configured: silent", tostring(ModelRole.identity({ default = OPUS .. ":high" }, {}, OPUS, "default", "high", "high")), "nil" },
	}
	for _, case in cases do
		check("context line: " .. case[1], case[2] == case[3], case[2])
	end
end
local settings = Cold.settings({ rule = "size", size = 50000 })
check("old settings read as the one $1 threshold", settings.cost == 1 and (settings :: any).rule == nil)
local f = { tokens = 37000, summary = summary, here = prices }
check("summary always exposes the choices", Cold.warns(f, Cold.settings({ cost = 0 })))
local plain = { tokens = 300000, here = ordinary }
check("ordinary cold cost warning", Cold.warns(plain, settings))
check("a higher threshold hides it", not Cold.warns(plain, Cold.settings({ cost = 5 })))
check("off hides it", not Cold.warns(plain, Cold.settings({ cost = 0 })))
local flat = { tokens = 300000, here = Cold.prices(300000, { name = "Flat", window = 1000000, cost = { input = 4, output = 20, cacheRead = 0.2, cacheWrite = 0 } }, "openai/flat", nil, nil) }
for _, way in flat.here.ways do way.off = true end
check("no way that saves 20%: no warning", not Cold.warns(flat, settings))
-- 60K at $8 per million costs $0.48 to send; under omp's 64K target Shake
-- leaves it as it is and Snapcompact has no estimate.
check("under omp's target no method takes a fifth off: no warning",
	not Cold.warns({ tokens = 60000, here = Cold.prices(60000, model, "anthropic/opus", 3600, nil) }, Cold.settings({ cost = 0.5 }))
		and Cold.warns({ tokens = 100000, here = Cold.prices(100000, model, "anthropic/opus", 3600, nil) }, Cold.settings({ cost = 0.5 })))
do
	local function warn(tokens: number): boolean
		local card = { state = "idle", model_key = "anthropic/opus", model_images = false, context_tokens = tokens, cache = { tone = "cold", ttl = 3600 } }
		return Cold.warns(assert(Cold.facts(card, 1000, { models = { ["anthropic/opus"] = model } })), Cold.settings({ cost = 0.5 }))
	end
	check("a model without images cannot save a fifth with Snapcompact", not warn(79999))
	check("Shake taking exactly a fifth off qualifies", warn(80000))
end
local status, go = Cold.cues("What is the status?")
check("status cue", status and not go)
status, go = Cold.cues("  Please do the changes")
check("go cue only at the start", go and not status)
status, go = Cold.cues("I want to go ahead after a decision")
check("embedded go does not count", not go)
status, go = Cold.cues("progressive and status_code")
check("message cues have word boundaries", not status and not go)
for _, cue in { "A summary", "Summarise", "Summarize", "Are we done?" } do
	local decision = Cold.decide(summary, cue .. " for the open changes in the layout and the tests.", nil)
	check(cue .. " asks for status even in a long message", decision.signals.status_or_go and decision.rule == "keep")
end
check("partial words do not request a summary", not Cold.cues("Inspect the summarizer. What was undone?"))
local long = "Use the earlier decision and preserve all the field names in this plan."
check("coverage rule recommends snap", Cold.decide(summary, long, nil).rule == "snap")
check("coverage reason names the signal", Cold.decide(summary, long, nil).reason == "The summary leaves out recent names and paths")
check("short message keeps", Cold.decide(summary, "Make the plan", nil).rule == "keep")
check("go suppresses the coverage rule", Cold.decide(summary, "Yes, use the earlier decision and preserve all field names.", nil).rule == "keep")
check("status suppresses the coverage rule", Cold.decide(summary, "What is the status of the plan we agreed earlier this morning?", nil).rule == "keep")
local jev = { ok = true, unrecoverable = 0.4, missing = 0.7, worse = 0.6, ms = 321 }
check("Jev threshold is inclusive", Cold.decide(summary, "Status?", jev).rule == "snap")
check("Jev reason names the signal", Cold.decide(summary, "Status?", jev).reason == "Needs a decision or plan the summary leaves out")
check("invalid Jev does not fire", Cold.decide(summary, "Status?", { ok = true, unrecoverable = 2 }).rule == "keep")
local big = table.clone(summary); big.before = 450000
check("450K excludes both snap signals", Cold.decide(big, long, jev).rule == "keep")
local covered = table.clone(summary); covered.cover = 0.3
check("coverage threshold is strict", Cold.decide(covered, long, nil).rule == "keep")
check("Jev keeps all three probabilities and latency", Cold.decide(summary, long, jev).signals.jev_missing == 0.7 and Cold.decide(summary, long, jev).jev_ms == 321)
for _, rule in { "keep", "snap" } do
	local offer = Cold.offer(f, { pane = 7, omp_session = "s" }, { rule = rule, reason = "Reason", signals = { status_or_go = false, msg_len = 100 } })
	check(rule .. " default is the rule", offer.default == rule and offer.reason == "Reason")
	local null = {}
	local logged = Cold.log(offer, "choice", "snap", 1234, null)
	check(rule .. " log shape", logged.v == 1 and logged.at == 1234 and logged.event == "choice" and logged.choice == "snap" and logged.price.full ~= nil and logged.room.snap == 669190 and logged.arm == null)
	check(rule .. " log has no text", logged.message == nil and logged.text == nil and logged.session_file == nil)
end
check("the ask setting defaults to When unsure", Cold.settings(nil).ask == "unsure" and Cold.settings({ ask = "snap" }).ask == "unsure"
	and Cold.settings({ ask = "always" }).ask == "always" and Cold.settings({ ask = "follow" }).ask == "follow" and Cold.settings({ ask = "x" }).ask == "unsure")
local function judged(p: number?): Cold.Decision
	return Cold.decide({ id = "s", method = "remote", reason = "idle", at = 1, before = 369000, after = 37000, goals = {}, user_since = 0, undo = "ok" },
		"Use the earlier decision and keep the agreed field names.", if p ~= nil then { ok = true, unrecoverable = p } else nil)
end
check("unsure: no verdict, or a verdict in the grey band", Cold.unsure(judged(nil)) and Cold.unsure(judged(0.35)) and Cold.unsure(judged(0.44))
	and not Cold.unsure(judged(0.45)) and not Cold.unsure(judged(0.3)) and not Cold.unsure(judged(0.1)) and not Cold.unsure(judged(0.65)))

T.done()
