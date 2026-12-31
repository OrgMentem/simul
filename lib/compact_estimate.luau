--!strict
-- What omp's compaction methods leave and what they cost: the one place for
-- these numbers (user, 2026-12-13: "i dont trust that weve modelled this
-- right"). They come from the audit in dev/research/compaction-model: omp
-- 19.5.1's source and 14,704 session files of one user. Each is a median, so
-- every surface shows it with "≈". No Tern, process, clock or file access.
local E = {}

export type Rates = { input: number, output: number, cacheRead: number, cacheWrite: number }
export type Model = { name: string, window: number, cost: Rates, long: (Rates & { inputThreshold: number })? }
-- What a method runs on. `warm`: the prompt cache holds the context.
-- `standing`: the method of the compaction the context stands on (FEED.md
-- `compaction.method`). `smol`: the smol role's model, which Smolscan calls.
-- No `model`: sizes only.
export type Context = { tokens: number, key: string, model: Model?, ttl: number?, warm: boolean?, standing: string?, smol: Model? }
-- `after`: the context it leaves; nil where nothing was measured. `call`:
-- its own price, 0 with no model call. `call_to`: that price when the read
-- of a warm cache misses. `send`: the next send after it.
export type Estimate = { after: number?, call: number?, call_to: number?, send: number? }

-- omp's target for Shake, Spotlight and Smolscan
-- (`compaction.spotlightTargetTokens`): at or under it they have nothing to
-- do, and Shake drops only the output omp marks unused.
E.TARGET = 64000
-- The context after a summary is its head, the summary and the kept tail: a
-- size that hardly follows the context it replaced (remote, 479 runs:
-- 30K-80K; omp's local summary, 38; a handoff, 16).
E.SUMMARY = { remote = 50000, soft = 61000, handoff = 47000 } :: { [string]: number }
-- A summary's own output (remote on Opus, 179 calls: 3.6K-9.4K; a handoff,
-- 6 calls). omp caps it at 13,107 tokens, a handoff at 16,384.
E.OUTPUT = { remote = 5000, soft = 5000, handoff = 8000 } :: { [string]: number }
-- Smolscan's size is a ceiling, not an estimate: the smol role's model
-- decides how far under the target it cuts (a test of four sessions of 50K
-- to 182K, two runs a model: 23K to 43K left on average, and 38% to 81% of
-- the checked facts recalled, by model).
E.CEILING = { smolscan = true } :: { [string]: boolean }
-- Shake keeps 42% (32 idle passes: 33%-46%) and stops at the target.
E.SHAKE = 0.42
-- Snapcompact keeps 49% (3,857 runs: 35%-55%). On a summary in text it
-- draws that text and the turns since, and omp refuses a result that is not
-- smaller: 32% on the provider's summary (87 runs), 44% on omp's local one
-- (18). OpenAI's is an opaque payload, where it kept 50% (14). For a model
-- that cannot read the payload omp draws the original turns: 25%-65% (6),
-- too few to give that case its own share.
E.SNAP = 0.49
E.SNAP_ON = { remote = 0.32, handoff = 0.32, soft = 0.44 } :: { [string]: number }

local function openai(key: string): boolean
	return string.match(key, "^openai/") ~= nil or string.match(key, "^openai%-codex/") ~= nil
end

function E.rates(model: Model, tokens: number): Rates
	return if model.long ~= nil and tokens > model.long.inputThreshold then model.long else model.cost
end

-- One token the cache does not hold, in dollars: a write on the providers
-- that bill one (twice the input rate for a one-hour entry), else the input
-- rate. Nil for a model with no price.
function E.miss(model: Model, key: string, tokens: number, ttl: number?): number?
	local r = E.rates(model, tokens)
	if r.input <= 0 then return nil end
	local writes = r.cacheWrite > 0 and not openai(key)
	local rate = if writes and ttl == 3600 then 2 * r.input
		elseif writes then r.cacheWrite else r.input
	return rate / 1e6
end

-- The context `id` leaves: `remote`, `soft` (omp's local summary),
-- `handoff`, `shake`, `snapcompact`, `spotlight`, `smolscan`; any other id
-- (`none`) leaves it as it is. Nil: Snapcompact at or under the target,
-- where no run was measured.
function E.after(id: string, c: Context): number?
	local n = c.tokens
	local summary = E.SUMMARY[id]
	if summary ~= nil then return math.min(n, summary) end
	if id == "shake" then return math.max(math.min(n, E.TARGET), n * E.SHAKE) end
	if id == "spotlight" or id == "smolscan" then return math.min(n, E.TARGET) end
	if id == "snapcompact" then
		if n <= E.TARGET then return nil end
		local on = if c.standing == nil or (c.standing == "remote" and openai(c.key)) then nil else E.SNAP_ON[c.standing]
		return n * (on or E.SNAP)
	end
	return n
end

-- `id` on `c`: what it leaves, what it costs, and the next send after it.
-- A compaction changes the prompt, so the send after it writes the cache
-- again; only `none` on a warm cache reads it. A summary's call reads the
-- whole context: from a warm cache (78 of 175 remote calls on Opus missed
-- it and wrote it instead, hence `call_to`), else as a write, which omp's
-- remote call makes at the provider's short-lived rate (87 calls) and a
-- handoff at the session's. omp's local summary sends the transcript as new
-- text. Smolscan's call reads its own prompt of at most the target on the
-- smol role's model. Spotlight's service has no price here.
function E.of(id: string, c: Context): Estimate
	local after = E.after(id, c)
	local m = c.model
	if m == nil then return { after = after } end
	local n = c.tokens
	local r = E.rates(m, n)
	local function fresh(count: number, ttl: number?): number?
		local rate = E.miss(m, c.key, count, ttl)
		return if rate ~= nil then count * rate else nil
	end
	local send: number? = nil
	if id == "none" and c.warm then
		if r.input > 0 then send = n * r.cacheRead / 1e6 end
	elseif after ~= nil then
		send = fresh(after, c.ttl)
	end
	local call: number?, call_to: number? = 0, nil
	-- omp refuses a summary of an empty context before any call.
	local output = if n > 0 then E.OUTPUT[id] else nil
	if output ~= nil then
		local write: number? = if id ~= "soft" then fresh(n, if id == "handoff" then c.ttl else nil)
			elseif r.input > 0 then n * r.input / 1e6 else nil
		local pay = output * r.output / 1e6
		if write == nil then call = nil
		elseif c.warm and id ~= "soft" then call, call_to = n * r.cacheRead / 1e6 + pay, write + pay
		else call = write + pay end
	elseif id == "smolscan" then
		local s, read = c.smol, math.min(n, E.TARGET)
		local rate = if s ~= nil then E.rates(s, read).input else 0
		call = if rate > 0 then read * rate / 1e6 else nil
	end
	return { after = after, call = call, call_to = call_to, send = send }
end

-- Through the next send: the call and that send. `total_to`: with a missed read.
function E.total(e: Estimate): number?
	return if e.call ~= nil and e.send ~= nil then e.call + e.send else nil
end

function E.total_to(e: Estimate): number?
	return if e.call_to ~= nil and e.send ~= nil then e.call_to + e.send else nil
end

return E
