--!strict
-- Run with: luau tests/compact_estimate.test.luau
-- What omp's compaction methods leave and cost (lib/compact_estimate.luau),
-- on the cases of the audit in dev/research/compaction-model.
local E = require("../lib/compact_estimate")
local T = require("./helpers/check")
local check = T.check

local function near(a: number?, b: number): boolean return a ~= nil and math.abs(a - b) < 0.000001 end

local model: E.Model = { name = "Opus", window = 1000000, cost = { input = 4, output = 20, cacheRead = 0.2, cacheWrite = 5 } }
local smol: E.Model = { name = "Small", window = 200000, cost = { input = 1, output = 5, cacheRead = 0.1, cacheWrite = 1.25 } }
local MODEL_ID = "anthropic/opus"

-- One token the cache does not hold.
check("one hour Anthropic write is twice input", near(E.miss(model, MODEL_ID, 37000, 3600), 0.000008))
check("five minute Anthropic write uses catalog", near(E.miss(model, MODEL_ID, 37000, 300), 0.000005))
check("OpenAI ignores a write premium", near(E.miss(model, "openai/model", 37000, 3600), 0.000004)
	and near(E.miss(model, "openai-codex/model", 37000, 3600), 0.000004))
check("Anthropic write rates also work through a gateway", near(E.miss(model, "openrouter/anthropic/opus", 37000, 3600), 0.000008))
local tier = table.clone(model)
tier.long = { inputThreshold = 200000, input = 8, output = 40, cacheRead = 0.4, cacheWrite = 10 }
check("threshold itself uses the base tier", near(E.miss(tier, MODEL_ID, 200000, 3600), 0.000008))
check("above threshold uses the long tier", near(E.miss(tier, MODEL_ID, 200001, 3600), 0.000016))
local free: E.Model = { name = "Free", window = 1000000, cost = { input = 0, output = 0, cacheRead = 0, cacheWrite = 0 } }
check("zero price falls back to tokens", E.miss(free, "commandcode/model", 37000, nil) == nil)

do
	-- The case that started the audit: 51K on a cold cache, on a remote
	-- summary of 349K. 0.398.0 said a summary leaves 6K and Shake 47K.
	local c: E.Context = { tokens = 51000, key = MODEL_ID, model = model, ttl = 3600, standing = "remote" }
	check("a summary of a small context leaves about what is there", E.after("remote", c) == 50000 and E.after("handoff", c) == 47000
		and E.after("soft", c) == 51000)
	check("under omp's target Shake, Spotlight and Smolscan leave it as it is", E.after("shake", c) == 51000
		and E.after("spotlight", c) == 51000 and E.after("smolscan", c) == 51000)
	check("under the target Snapcompact has no measured size, and so no price", E.after("snapcompact", c) == nil and E.of("snapcompact", c).send == nil)
end

do
	-- 369K on a cold one-hour cache, with no compaction under it.
	local c: E.Context = { tokens = 369000, key = MODEL_ID, model = model, ttl = 3600, smol = smol }
	local none, snap, shake = E.of("none", c), E.of("snapcompact", c), E.of("shake", c)
	check("as is: the whole context as a new write", none.after == 369000 and none.call == 0 and near(none.send, 2.952))
	check("snapcompact keeps 49%, with no call", near(snap.after, 180810) and snap.call == 0 and near(snap.send, 1.44648))
	check("shake keeps 42%, not 92%", near(shake.after, 154980) and shake.call == 0 and near(shake.send, 1.23984))
	local remote, soft = E.of("remote", c), E.of("soft", c)
	check("a summary leaves a near-fixed size, not a share", remote.after == 50000 and soft.after == 61000)
	check("the provider's summary of a cold context writes it at the short-lived rate, then 5K of output", near(remote.call, 369000 * 5 / 1e6 + 5000 * 20 / 1e6)
		and remote.call_to == nil and near(remote.send, 0.4) and near(E.total(remote), 2.345))
	check("omp's local summary sends the transcript as new text", near(soft.call, 369000 * 4 / 1e6 + 0.1) and near(E.total(soft), 1.576 + 0.488))
	local spot, scan = E.of("spotlight", c), E.of("smolscan", c)
	check("spotlight and smolscan aim at omp's 64K target", spot.after == 64000 and scan.after == 64000 and spot.call == 0 and near(spot.send, 0.512))
	check("smolscan's call reads its own prompt of at most the target on the smol model", near(scan.call, 0.064) and near(E.total(scan), 0.576))
	local no_smol = table.clone(c); no_smol.smol = nil
	check("with no price for the smol model, smolscan has none", E.of("smolscan", no_smol).call == nil and E.total(E.of("smolscan", no_smol)) == nil)
	check("shake stops at the target", E.after("shake", { tokens = 100000, key = MODEL_ID }) == 64000)
	check("smolscan's size is a ceiling: its smol model decides how far under the target it cuts", E.CEILING.smolscan == true and E.CEILING.spotlight == nil)
end

do
	-- The same context while the cache holds it.
	local c: E.Context = { tokens = 369000, key = MODEL_ID, model = model, ttl = 3600, warm = true }
	local none, remote, handoff = E.of("none", c), E.of("remote", c), E.of("handoff", c)
	check("as is on a warm cache is a cache read", near(none.send, 0.0738))
	check("a warm summary reads the cache, or misses it and writes instead", near(remote.call, 0.0738 + 0.1) and near(remote.call_to, 1.845 + 0.1)
		and near(E.total(remote), 0.5738) and near(E.total_to(remote), 2.345))
	check("a handoff writes more, and a miss writes at the session's rate", handoff.after == 47000 and near(handoff.call, 0.0738 + 0.16)
		and near(handoff.call_to, 2.952 + 0.16) and near(handoff.send, 0.376))
	check("omp's local summary never reads the cache", E.of("soft", c).call_to == nil and near(E.of("soft", c).call, 1.576))
	check("the send after any compaction writes the cache again", near(E.of("snapcompact", c).send, 1.44648) and near(E.of("shake", c).send, 1.23984))
end

do
	-- Snapcompact on a compaction: it draws a summary's text and the turns since.
	local function snap(standing: string?, key: string): number?
		return E.after("snapcompact", { tokens = 300000, key = key, standing = standing })
	end
	check("on the provider's summary or a handoff it keeps 32%", near(snap("remote", MODEL_ID), 96000) and near(snap("handoff", MODEL_ID), 96000))
	check("on omp's local summary 44%", near(snap("soft", MODEL_ID), 132000))
	check("on OpenAI's payload, on another archive or on none 49%", near(snap("remote", "openai-codex/gpt"), 147000)
		and near(snap("snapcompact", MODEL_ID), 147000) and near(snap(nil, MODEL_ID), 147000))
end

do
	local sizes = E.of("remote", { tokens = 369000, key = MODEL_ID })
	check("without a model: sizes and no prices", sizes.after == 50000 and sizes.call == nil and sizes.send == nil)
	local unpriced = E.of("remote", { tokens = 369000, key = "commandcode/model", model = free, warm = true })
	check("a model with no price has none, on a warm cache too", unpriced.call == nil and unpriced.send == nil
		and E.of("none", { tokens = 369000, key = "commandcode/model", model = free, warm = true }).send == nil)
	local empty = E.of("remote", { tokens = 0, key = MODEL_ID, model = model, ttl = 3600, warm = true })
	check("an empty context has nothing to summarise: no call", empty.after == 0 and empty.call == 0 and empty.call_to == nil)
	local long = E.of("none", { tokens = 369000, key = MODEL_ID, model = tier, ttl = 3600 })
	check("a context over the long threshold pays the long tier, the smaller one after it the base tier", near(long.send, 369000 * 16 / 1e6)
		and near(E.of("remote", { tokens = 369000, key = MODEL_ID, model = tier, ttl = 3600 }).send, 0.4))
end

T.done()
