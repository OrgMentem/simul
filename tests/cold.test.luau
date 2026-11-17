-- Run with: luau tests/cold.test.luau
local Cold = require("../lib/cold")
local failures = 0
local function check(name: string, ok: boolean)
	if ok then print("ok   " .. name) else failures += 1; print("FAIL " .. name) end
end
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
local unknown = table.clone(summary); unknown.cover = nil; unknown.before = nil
check("nullable signal and token count survive", Cold.compaction(unknown) ~= nil and Cold.compaction(unknown).cover == nil)
check("all summary facts affect the change key", Cold.compaction_key(summary) ~= Cold.compaction_key(unknown))
check("one hour Anthropic write is twice input", near(Cold.miss(model, "anthropic/opus", 37000, 3600), 0.000008))
check("five minute Anthropic write uses catalog", near(Cold.miss(model, "anthropic/opus", 37000, 300), 0.000005))
check("OpenAI ignores a write premium", near(Cold.miss(model, "openai/model", 37000, 3600), 0.000004))
local tier = table.clone(model)
tier.long = { inputThreshold = 200000, input = 8, output = 40, cacheRead = 0.4, cacheWrite = 10 }
check("threshold itself uses the base tier", near(Cold.miss(tier, "anthropic/opus", 200000, 3600), 0.000008))
check("above threshold uses the long tier", near(Cold.miss(tier, "anthropic/opus", 200001, 3600), 0.000016))
local free = { name = "Free", window = 1000000, cost = { input = 0, output = 0, cacheRead = 0, cacheWrite = 0 } }
check("zero price falls back to tokens", Cold.miss(free, "commandcode/model", 37000, nil) == nil)
local prices = Cold.prices(37000, model, "anthropic/opus", 3600, 369000)
check("keep price uses the summarized context", near(prices.price, 0.296))
check("snap estimate is half the pre-summary context", prices.ways[1].after == 184500 and prices.ways[1].estimate)
check("snap estimate has no model call cost", near(prices.ways[1].price, 1.476))
check("full context uses its own tier and size", prices.ways[2].after == 369000 and near(prices.ways[2].price, 2.952))
check("after a summary there is no hand off: it would summarize the summary", #prices.ways == 2)
local ordinary = Cold.prices(300000, model, "anthropic/opus", 3600, nil)
check("ordinary cold popup has four steps", #ordinary.ways == 4)
check("ordinary snap uses half the context", ordinary.ways[2].after == 150000)
check("a step over the model window cannot run", Cold.prices(37000, { name = "Small", window = 100000, cost = model.cost }, "anthropic/small", 3600, 369000).ways[1].off == true)
check("restore outcomes outside the feed's set read as absent", Cold.restore({ from = "c", outcome = "maybe", at = 1 }) == nil
	and Cold.restore({ from = "c", outcome = "refused", at = 1 }).outcome == "refused")
check("room uses 850K tokens", Cold.room(184500) == 665500)
check("room clamps at zero", Cold.room(1000000) == 0)
check("token size formatting", Cold.short(369000) == "369K" and Cold.short(1000000) == "1M")
check("money formatting", Cold.money(1.476) == "$1.48" and Cold.money(1) == "$1")
check("thinking suffix strips", Cold.model_key("anthropic/opus:max") == "anthropic/opus")
check("model id suffix stays", Cold.model_key("openrouter/model:free") == "openrouter/model:free")
check("current full selector matches", Cold.same_model("anthropic/claude-sonnet-5-5", "anthropic/claude-sonnet-5-5"))
check("older Tern model id matches", Cold.same_model("claude-sonnet-5-5", "anthropic/claude-sonnet-5-5"))
check("older Tern thinking suffix matches", Cold.same_model("claude-sonnet-5-5:high", "anthropic/claude-sonnet-5-5"))
check("display name is not an invented model id", not Cold.same_model("Sonnet 5.5", "anthropic/claude-sonnet-5-5"))
check("unknown model never confirms a switch", not Cold.same_model(nil, "anthropic/claude-sonnet-5-5"))
check("Anthropic write rates also work through a gateway", near(Cold.miss(model, "openrouter/anthropic/opus", 37000, 3600), 0.000008))
do
	-- The cheapest role in omp's Ctrl+P cycle on another model, priced here by a table.
	local roles = { default = "a/mid", smol = "a/cheap:auto", slow = "a/dear:max", plan = "a/cheapest:high" }
	local prices = { ["a/mid"] = 2, ["a/cheap"] = 1, ["a/dear"] = 9, ["a/cheapest"] = 0.5 }
	local function price_of(k: string): any return if prices[k] ~= nil then { price = prices[k] } else nil end
	check("the cheapest other role in the default cycle", (Cold.cheaper(roles, nil, "a/dear", 9, price_of)) == "smol")
	check("a user's own cycle offers its own roles", (Cold.cheaper(roles, { "slow", "plan" }, "a/dear", 9, price_of)) == "plan")
	check("no role cheaper than the send as is: none", Cold.cheaper(roles, nil, "a/cheap", 1, price_of) == nil)
	check("an unpriced send offers none", Cold.cheaper(roles, nil, "a/dear", nil, price_of) == nil)
end
do
	local user = { default = "anthropic/claude-opus-5-5", smol = "mistral/zai-glm-5-3:auto", slow = "anthropic/claude-opus-5-5:max" }
	local ModelRole = require("../lib/model_role")
	check("the role: the recorded role while it names the session's model; thinking plays no part",
		ModelRole.current(user, "anthropic/claude-opus-5-5", "slow") == "slow"
			and ModelRole.current(user, "anthropic/claude-opus-5-5", "default") == "default"
			and ModelRole.current({ plan = "openai/gpt-y:high" }, "openai/gpt-y", "plan") == "plan")
	check("the role: after /switch, no role or a stale one, the first role in omp's cycle order naming the model",
		ModelRole.current(user, "anthropic/claude-opus-5-5", "temporary") == "default"
			and ModelRole.current(user, "anthropic/claude-opus-5-5", nil) == "default"
			and ModelRole.current(user, "mistral/zai-glm-5-3", "slow") == "smol"
			and ModelRole.current({ slow = "a/b:max" }, "x/y", nil) == "default")
	check("the role: none when no role names the model or the roles are unread",
		ModelRole.current(user, "openai/gpt-x", "temporary") == nil
			and ModelRole.current(nil, "anthropic/claude-opus-5-5", "slow") == nil)
	check("the context line names the role first, else the model alone",
		ModelRole.label(user, "anthropic/claude-opus-5-5", "slow") == "slow"
			and ModelRole.label(user, "openai/gpt-x", "temporary") == "gpt-x"
			and ModelRole.label(user, nil, "slow") == nil)
	check("a switch target names its role, then its model when it changes, else its thinking level",
		ModelRole.target(user, "smol", "anthropic/claude-opus-5-5") == "smol · zai-glm-5-3"
			and ModelRole.target(user, "slow", "anthropic/claude-opus-5-5") == "slow · max"
			and ModelRole.target(user, "default", "anthropic/claude-opus-5-5") == "default"
			and ModelRole.target(user, "slow", nil) == "slow · claude-opus-5-5")
	check("a user's own cycle order decides between roles on one model",
		ModelRole.current({ default = "a/b", fast = "a/b:low" }, "a/b", nil, { "fast", "default" }) == "fast")
	local U = require("../lib/ui")
	U.use({ node = function(k: string, p: any) return { k = k, p = p } end })
	check("the context line's model takes the right up to half, the left past it; no model keeps the plain line",
		U.context_line(0.5, "1M", "gpt-x").p.role == "ar.context.model"
			and U.context_line(0.51, "1M", "gpt-x").p.role == "ar.context.model.left"
			and U.context_line(0.9, "1M", nil).p.role == "ar.context"
			and U.context_line(nil, "1M", "gpt-x").p.role == "ar.context")
end
local settings = Cold.settings({ rule = "size", size = 50000 })
check("old settings read as the one $1 threshold", settings.cost == 1 and (settings :: any).rule == nil)
local f = { tokens = 37000, summary = summary, here = prices }
check("summary always exposes the choices", Cold.warns(f, Cold.settings({ cost = 0 })))
local plain = { tokens = 300000, here = ordinary }
check("ordinary cold cost warning", Cold.warns(plain, settings))
check("a higher threshold hides it", not Cold.warns(plain, Cold.settings({ cost = 5 })))
check("off hides it", not Cold.warns(plain, Cold.settings({ cost = 0 })))
local status, go = Cold.cues("What is the status?")
check("status cue", status and not go)
status, go = Cold.cues("  Please do the changes")
check("go cue only at the start", go and not status)
status, go = Cold.cues("I want to go ahead after a decision")
check("embedded go does not count", not go)
status, go = Cold.cues("progressive and status_code")
check("message cues have word boundaries", not status and not go)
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
local flips = 0
for i = 1, 1000 do
	local arm = Cold.arm("session" .. i, "compaction")
	if arm == "flip" then flips += 1 end
	check("stable arm " .. i, arm == Cold.arm("session" .. i, "compaction"))
end
check("one fifth of stable offers flip", flips >= 180 and flips <= 220)
local identities = {}
for i = 1, 50 do identities[Cold.arm("session" .. i, "c1")] = "session" .. i end
for _, arm in { "rule", "flip" } do
	for _, rule in { "keep", "snap" } do
		local offer = Cold.offer(f, { pane = 7, omp_session = identities[arm] }, { rule = rule, reason = "Reason", signals = { status_or_go = false, msg_len = 100 } })
		check(arm .. " " .. rule .. " default", offer.default == (if arm == "flip" then (if rule == "keep" then "snap" else "keep") else rule))
		check(arm .. " " .. rule .. " hold", offer.offer_shown == (rule == "snap" or arm == "flip"))
		local null = {}
		local logged = Cold.log(offer, "choice", "snap", 1234, null)
		check(arm .. " " .. rule .. " log shape", logged.v == 1 and logged.at == 1234 and logged.event == "choice" and logged.choice == "snap" and logged.price.full ~= nil and logged.room.snap == 665500)
		check(arm .. " " .. rule .. " log has no text", logged.message == nil and logged.text == nil and logged.session_file == nil)
	end
end
if failures > 0 then error(tostring(failures) .. " failures") end
