--!strict
-- Cold-return arithmetic and decisions. No Tern, process, clock or file access.
local ModelRole = require("./model_role")

local Cold = {}
Cold.ROOM = 850000
Cold.CATALOG_KEY = "cold_catalog_v1"
Cold.COUNTS_KEY = "cold_counts_v1"
Cold.SETTINGS_KEY = "cold_settings_v1"

local UNCOMPACT = "simul-uncompact"
Cold.UNCOMPACT_SNAP = UNCOMPACT .. " snapcompact"
Cold.UNCOMPACT_FULL = UNCOMPACT .. " full"

export type Compaction = {
	id: string, method: string?, reason: string?, at: number,
	before: number?, after: number?, goals: { string }, cover: number?, user_since: number, undo: string,
}
-- The feed's `restore`: what the last context restore did to the summary `from`.
-- `refused` means snapcompact did not run and the full context stays restored.
export type Restore = { from: string, outcome: string, at: number }
export type Rates = { input: number, output: number, cacheRead: number, cacheWrite: number }
export type Model = { name: string, window: number, cost: Rates, long: (Rates & { inputThreshold: number })? }
export type Way = { id: string, label: string, icon: string, cmd: string, after: number, price: number?, later: number?, estimate: boolean, off: boolean?, cached: boolean? }
export type Prices = { key: string, model: Model, ttl: number?, price: number?, ways: { Way }, fits: boolean }
-- A role the cold choices offer besides the one the session is on: its
-- name and this send's prices on its model.
export type Alt = { role: string, prices: Prices }
-- `undo`: while the context from before an idle summary is still cached
-- (cache.State `undo_until`, at least UNDO_MARGIN ahead), its deadline.
-- `roles`: Cold.alternatives, in omp's cycle order.
export type Facts = { tokens: number, summary: Compaction?, here: Prices, roles: { Alt }, undo: number? }
export type Signals = { jev_unrecoverable: number?, jev_missing: number?, jev_worse: number?, cover: number?, status_or_go: boolean, msg_len: number }
export type Decision = { rule: string, reason: string, signals: Signals, jev_ms: number? }
-- `cost` (user, 2026-11-17): the next send's price that makes a card
-- without a summary warn; 0 is off. Unpriced models warn from UNPRICED tokens.
-- `ask` (user, 2026-11-18, prototype cold-rec): when a send with the idle
-- summary and no plan opens the choices: "always"; "unsure" (the default)
-- only when the recommendation is unsure (Cold.unsure), else Simul follows
-- it; "follow": never, Simul follows the recommendation. 0.150.0's "snap"
-- (ask only when snapcompact is recommended) reads as "unsure".
export type Settings = { cost: number, ask: string }

local function finite(n: any): boolean
	return type(n) == "number" and n == n and n >= 0 and n < math.huge
end

function Cold.compaction(v: any): Compaction?
	if type(v) ~= "table" or type(v.id) ~= "string" or v.id == "" or #v.id > 256
		or not finite(v.at) or not finite(v.user_since) or v.user_since % 1 ~= 0
		or (v.undo ~= "ok" and v.undo ~= "none") then return nil end
	local goals = {}
	if type(v.goals) ~= "table" or #v.goals > 3 then return nil end
	for _, goal in ipairs(v.goals) do
		if type(goal) ~= "string" or (utf8.len(goal) or math.huge) > 160 then return nil end
		table.insert(goals, goal)
	end
	return {
		id = v.id, method = if type(v.method) == "string" then v.method else nil,
		reason = if type(v.reason) == "string" then v.reason else nil, at = v.at,
		before = if finite(v.before) then v.before else nil, after = if finite(v.after) then v.after else nil,
		goals = goals, cover = if finite(v.cover) and v.cover <= 1 then v.cover else nil,
		user_since = v.user_since, undo = v.undo,
	}
end

function Cold.summary(v: any): Compaction?
	local c = Cold.compaction(v)
	return if c ~= nil and c.method == "remote" and c.reason == "idle" and c.undo == "ok" and c.user_since == 0 then c else nil
end

function Cold.compaction_key(v: Compaction?): string
	if v == nil then return "" end
	return table.concat({ v.id, v.method or "", v.reason or "", tostring(v.at), tostring(v.before), tostring(v.after),
		tostring(v.cover), tostring(v.user_since), v.undo, table.concat(v.goals, "\n") }, "\1")
end

function Cold.restore(v: any): Restore?
	if type(v) ~= "table" or type(v.from) ~= "string" or v.from == "" or #v.from > 256 or not finite(v.at)
		or (v.outcome ~= "running" and v.outcome ~= "done" and v.outcome ~= "refused") then return nil end
	return { from = v.from, outcome = v.outcome, at = v.at }
end

function Cold.restore_key(v: Restore?): string
	return if v == nil then "" else v.from .. "\1" .. v.outcome .. "\1" .. tostring(v.at)
end

-- A token count: "640", "12K", "1.2M". A count that would round to 1000K
-- reads in millions. Folder moves parse it back (lib/folder_move.luau).
function Cold.short(n: number?): string
	if n == nil then return "?" end
	if n >= 999.5e3 then return (string.gsub(string.format("%.1f", n / 1e6), "%.0$", "")) .. "M" end
	if n >= 999.5 then return tostring(math.floor(n / 1e3 + 0.5)) .. "K" end
	return tostring(math.floor(n + 0.5))
end

function Cold.money(n: number): string
	return if n >= 10 or math.abs(n - math.floor(n + 0.5)) < 0.005 then string.format("$%.0f", n) else string.format("$%.2f", n)
end

function Cold.room(tokens: number): number
	return math.max(0, Cold.ROOM - tokens)
end

function Cold.model_key(value: string?): string?
	if type(value) ~= "string" or value == "" then return nil end
	return (ModelRole.split(value))
end

-- The roles the cold choices offer besides the one the session is on
-- (`current`, ModelRole.current; nil for a pick with no role, which offers
-- them all): every role of omp's Ctrl+P cycle, the user's own roles and
-- order (ModelRole.cycle), in that order, each priced on its model,
-- dearer ones too (user, 2026-11-29: "let the user pick from any of their
-- cycleorder roles"; 2026-11-17: "it needs to work for users with a
-- modified role set"). `price_of` prices a model key; a role whose model
-- is not in the catalog (nil) is left out, one priced at zero shows tokens.
function Cold.alternatives(roles: any, order: { string }?, current: string?, price_of: (string) -> Prices?): { Alt }
	local out: { Alt } = {}
	if type(roles) ~= "table" then return out end
	for _, role in (ModelRole.cycle(roles, nil, nil, order)) do
		local key = if role ~= current then Cold.model_key(roles[role]) else nil
		local p = if key ~= nil then price_of(key) else nil
		if p ~= nil then table.insert(out, { role = role, prices = p }) end
	end
	return out
end

-- The offered role named `role`, or nil.
function Cold.alt(f: Facts, role: string?): Alt?
	if role == nil then return nil end
	for _, alt in f.roles do
		if alt.role == role then return alt end
	end
	return nil
end

local function rates(model: Model, tokens: number): Rates
	return if model.long ~= nil and tokens > model.long.inputThreshold then model.long else model.cost
end

function Cold.miss(model: Model, key: string, tokens: number, ttl: number?): number?
	local r = rates(model, tokens)
	if r.input <= 0 then return nil end
	local writes = r.cacheWrite > 0 and string.match(key, "^openai/") == nil and string.match(key, "^openai%-codex/") == nil
	local rate = if writes and ttl == 3600 then 2 * r.input
		elseif writes then r.cacheWrite else r.input
	return rate / 1e6
end

-- `cached`: the context from before the summary is still in the prompt cache
-- (Facts.undo), so restoring it reads `before` at the cache-read rate.
function Cold.prices(tokens: number, model: Model, key: string, ttl: number?, before: number?, cached: boolean?): Prices
	local function price(n: number): number?
		local rate = Cold.miss(model, key, n, ttl)
		return if rate ~= nil then n * rate else nil
	end
	local ways: { Way } = {}
	local function add(id: string, label: string, icon: string, command: string, n: number, call: boolean)
		local later = price(n)
		table.insert(ways, { id = id, label = label, icon = icon, cmd = command, after = n,
			price = if call and later ~= nil then tokens * rates(model, tokens).input / 1e6 + later else later,
			later = if call then later else nil, estimate = id ~= "full", off = if n > model.window then true else nil })
	end
	if before ~= nil then
		add("snap", "snapcompact instead", "shrink", Cold.UNCOMPACT_SNAP, before * 0.5, false)
		add("full", "full context", "revert", Cold.UNCOMPACT_FULL, before, false)
		if cached == true then
			local full = ways[#ways]
			local read = rates(model, before).cacheRead
			full.price = if read > 0 then before * read / 1e6 else full.price
			full.cached = true
		end
	else
		-- These medians are estimates, not promises about a particular transcript.
		add("shake", "shake", "eraser", "shake", tokens * 0.92, false)
		add("snapcompact", "snapcompact", "shrink", "compact snapcompact", tokens * 0.5, false)
		add("compact", "compact", "file", "compact remote", tokens * 0.12, true)
	end
	-- After a summary there is no hand off: it would write a summary of the summary.
	if before == nil then add("handoff", "hand off", "share", "handoff", tokens * 0.06, true) end
	return { key = key, model = model, ttl = ttl, price = price(tokens), ways = ways, fits = tokens <= model.window }
end

Cold.UNPRICED = 100000

function Cold.settings(raw: any): Settings
	local r = if type(raw) == "table" then raw else {}
	return { cost = if table.find({ 0, 0.5, 1, 2, 5 }, r.cost) ~= nil then r.cost else 1,
		ask = if r.ask == "always" or r.ask == "follow" then r.ask else "unsure" }
end

function Cold.cold(agent: any, now: number): boolean
	local cache = agent.cache
	return type(cache) == "table" and ((type(cache.deadline) == "number" and cache.deadline <= now) or (cache.deadline == nil and cache.tone == "cold"))
end

-- The seconds a restore of the full context needs before its cache entry
-- expires (the command, its confirmation, then the send).
Cold.UNDO_MARGIN = 30

function Cold.facts(agent: any, now: number, catalog: any, roles: any, settings: Settings, order: { string }?): Facts?
	if not Cold.cold(agent, now) or agent.parked or agent.undrawn then return nil end
	local summary = if agent.state == "idle" then Cold.summary(agent.compaction) else nil
	local key = Cold.model_key(agent.model_key) or ""
	local models = if type(catalog) == "table" and type(catalog.models) == "table" then catalog.models else {}
	local model = models[key]
	local window = if type(model) == "table" then model.window else nil
	if window == nil and type(agent.context_total) == "string" then
		local n, unit = string.match(agent.context_total, "^(%d+%.?%d*)([KMB]?)$")
		window = if n ~= nil then (tonumber(n) :: number) * (if unit == "B" then 1e9 elseif unit == "M" then 1e6 elseif unit == "K" then 1e3 else 1) else nil
	end
	local tokens = if finite(agent.context_tokens) then agent.context_tokens elseif finite(agent.context) and window ~= nil then agent.context * window elseif summary ~= nil then summary.after else nil
	if tokens == nil then return nil end
	if type(model) ~= "table" then
		model = { name = agent.model or "Model", window = window or 1e6, cost = { input = 0, output = 0, cacheRead = 0, cacheWrite = 0 } }
	end
	local cache = agent.cache
	local ttl = if type(cache) == "table" then cache.ttl else nil
	local before = if summary ~= nil then summary.before else nil
	-- The context from before the summary, while its cache entry still has
	-- UNDO_MARGIN to run: only on the same model (the cache is per model).
	local until_at = if summary ~= nil and type(cache) == "table" and finite(cache.undo_until) then cache.undo_until else nil
	local undo = if until_at ~= nil and until_at - now >= Cold.UNDO_MARGIN then until_at else nil
	local f: Facts = { tokens = tokens, summary = summary, here = Cold.prices(tokens, model, key, ttl, before, undo ~= nil), roles = {}, undo = undo }
	local current = ModelRole.current(roles, agent.current_model, agent.model_role, order)
	f.roles = Cold.alternatives(roles, order, current, function(k: string): Prices?
		local m = models[k]
		-- Cold, on the session's own model too: the presses on the way can
		-- pass another model, which resets the feed's cache, and a new
		-- thinking level can miss Anthropic's message cache.
		return if type(m) == "table" then Cold.prices(tokens, m, k, ttl, before) else nil
	end)
	return f
end

function Cold.warns(f: Facts, settings: Settings): boolean
	if f.summary ~= nil then return true end
	local base = f.here.price or f.tokens
	local best = base
	local each = { f.here }
	for _, alt in f.roles do table.insert(each, alt.prices) end
	for _, p in each do
		if p.fits then best = math.min(best, p.price or f.tokens) end
		for _, way in p.ways do if not way.off then best = math.min(best, way.price or way.after) end end
	end
	if base <= 0 or 1 - best / base < 0.2 then return false end
	if settings.cost <= 0 then return false end
	if f.here.price == nil then return f.tokens >= Cold.UNPRICED end
	return (f.here.price :: number) >= settings.cost
end

-- Lua frontier patterns implement bench5.py's ASCII word boundaries, not substrings.
function Cold.cues(message: string): (boolean, boolean)
	local text = string.lower(message)
	local status = false
	for _, phrase in { "status", "where are we", "what remains", "progress", "summar", "recap", "done%?", "what's left", "whats left", "update me" } do
		if string.find(text, "%f[%w_]" .. phrase .. "%f[^%w_]") ~= nil then status = true; break end
	end
	local start = string.match(text, "^%s*(.*)$") or text
	local go = false
	for _, phrase in { "yes", "yep", "ok", "okay", "go", "go ahead", "do it", "proceed", "continue", "merge", "push", "ship", "land", "commit", "sure", "please do" } do
		if string.find(start, "^" .. phrase .. "%f[^%w_]") ~= nil then go = true; break end
	end
	return status, go
end

function Cold.decide(compaction: Compaction, message: string, jev: any): Decision
	local status, go = Cold.cues(message)
	local function probability(n: any): number?
		return if finite(n) and n <= 1 then n else nil
	end
	local valid = type(jev) == "table" and jev.ok == true
	local signals: Signals = {
		jev_unrecoverable = if valid then probability(jev.unrecoverable) else nil,
		jev_missing = if valid then probability(jev.missing) else nil,
		jev_worse = if valid then probability(jev.worse) else nil,
		cover = compaction.cover, status_or_go = status or go, msg_len = utf8.len(message) or #message,
	}
	local eligible = compaction.before ~= nil and compaction.before < 450000
	-- The reason names the signal that decided. The choices show no
	-- recommendation for an empty draft (lib/v_cold.luau): nothing to judge.
	local rule, reason = "keep", if status then "Status question; the summary covers it"
		else "Your message needs nothing it leaves out"
	if eligible and signals.jev_unrecoverable ~= nil and signals.jev_unrecoverable >= 0.40 then
		rule, reason = "snap", "Needs a decision or plan the summary leaves out"
	elseif eligible and signals.cover ~= nil and signals.cover < 0.30 and not signals.status_or_go and signals.msg_len >= 40 then
		rule, reason = "snap", "The summary leaves out recent names and paths"
	end
	return { rule = rule, reason = reason, signals = signals, jev_ms = if valid and finite(jev.ms) then jev.ms else nil }
end

-- The judge's grey band around the snapcompact threshold (0.40), narrowed
-- after the warm-window benchmark (dev/research/cold-warm-bench: a wider
-- flag asked on 62-70% of labelled returns; user, 2026-11-18).
Cold.UNSURE = { 0.35, 0.45 }

-- A recommendation Simul should not follow without asking: the judge gave no
-- verdict, or its verdict sits in the grey band.
function Cold.unsure(decision: Decision): boolean
	local p = decision.signals.jev_unrecoverable
	return p == nil or (p >= Cold.UNSURE[1] and p < Cold.UNSURE[2])
end

-- What each call after the first costs: a cache read of the context (what a
-- call adds costs the same whichever context it starts from).
function Cold.per_turn(q: Prices, tokens: number): number
	local r = if q.model.long ~= nil and tokens > q.model.long.inputThreshold then q.model.long else q.model.cost
	return tokens * r.cacheRead / 1e6
end

-- The cached full context, while the context from before the summary is
-- still cached (Facts.undo) and fits the model's window; else nil.
function Cold.cached_full(f: Facts): any?
	if f.undo == nil or f.summary == nil then return nil end
	for _, way in f.here.ways do
		if way.id == "full" and way.cached and not way.off then return way end
	end
	return nil
end

-- The calls after which the summary's cheaper calls win back its dearer
-- first send against the cached full context; nil when they never do.
function Cold.break_even(f: Facts): number?
	local full = Cold.cached_full(f)
	if full == nil or full.price == nil or f.here.price == nil then return nil end
	local full_turn, keep_turn = Cold.per_turn(f.here, full.after), Cold.per_turn(f.here, f.tokens)
	if f.here.price <= full.price then return 0 end
	if full_turn <= keep_turn then return nil end
	return math.ceil((f.here.price - full.price) / (full_turn - keep_turn))
end

-- The full context that nearly fills the window (user, 2026-11-17: "+70%").
Cold.NEAR = 0.7
function Cold.near_window(f: Facts): boolean
	local full = Cold.cached_full(f)
	return full ~= nil and full.after / f.here.model.window >= Cold.NEAR
end

-- The recommendation while the full context is still cached: the summary
-- or the cached full context, by cost and room (the warm-window benchmark,
-- dev/research/cold-warm-bench, 2026-11-18: a code rule; the judge's "new
-- work" field added nothing). The summary's cheaper calls win back its
-- dearer first send after a mean 4.9 calls, and the previous stretch passed
-- that in 709 of 731 returns; it also leaves room (mid-task compactions 5%
-- against 19%). `calls`: the agent's last turn's calls, a lower bound of the
-- work ahead; nil when unknown. Nil when the full context is not cached.
function Cold.decide_warm(f: Facts, message: string, calls: number?): Decision?
	local full = Cold.cached_full(f)
	if full == nil then return nil end
	local signals = Cold.decide(f.summary :: Compaction, message, nil).signals
	local even = Cold.break_even(f)
	if Cold.near_window(f) then
		return { rule = "keep", signals = signals, reason = "Near the window: the summary leaves room for the work" }
	elseif even == nil then
		return { rule = "full", signals = signals, reason = "Cached: cheaper now and no dearer on later turns" }
	elseif calls ~= nil and calls < even then
		return { rule = "full", signals = signals, reason = "A short follow-up: the last task took " .. calls .. (if calls == 1 then " turn" else " turns")
			.. "; the summary pays off after " .. even }
	end
	if even == 0 then return { rule = "keep", signals = signals, reason = "Cheaper than the full context from the first send, with more room" } end
	return { rule = "keep", signals = signals, reason = "Cheaper than the full context after " .. even .. (if even == 1 then " turn" else " turns") .. ", with more room" }
end

-- The record of one recommendation (`log`). `offer_shown`: whether the
-- choices opened for it; the caller sets it.
function Cold.offer(f: Facts, agent: any, decision: Decision): any
	local prices, room = { keep = f.here.price }, { keep = Cold.room(f.tokens) }
	local snap_est = nil
	for _, way in f.here.ways do
		if way.id == "snap" or way.id == "full" then
			prices[way.id], room[way.id] = way.price, Cold.room(way.after)
			if way.id == "snap" then snap_est = way.after end
		end
	end
	return { session_id = agent.omp_session or "", compaction_id = (f.summary :: Compaction).id,
		pane = agent.pane, model = f.here.key, before = (f.summary :: Compaction).before, after = (f.summary :: Compaction).after,
		ctx = f.tokens, snap_est = snap_est, price = prices, room = room, signals = decision.signals, jev_ms = decision.jev_ms,
		rule = decision.rule, reason = decision.reason, default = decision.rule, offer_shown = false }
end

-- Only these fields reach the append-only log. Never copy the draft or request.
function Cold.log(offer: any, event: string, choice: string?, at: number, null: any): any
	local function val(v: any): any return if v == nil then null else v end
	local s = offer.signals or {}
	local price, room = offer.price or {}, offer.room or {}
	return { v = 1, at = at, event = event, session_id = val(offer.session_id), compaction_id = val(offer.compaction_id),
		pane = val(offer.pane), model = val(offer.model), before = val(offer.before), after = val(offer.after), ctx = val(offer.ctx), snap_est = val(offer.snap_est),
		price = { keep = val(price.keep), snap = val(price.snap), full = val(price.full) },
		room = { keep = val(room.keep), snap = val(room.snap), full = val(room.full) },
		signals = { jev_unrecoverable = val(s.jev_unrecoverable), jev_missing = val(s.jev_missing), jev_worse = val(s.jev_worse),
			cover = val(s.cover), status_or_go = val(s.status_or_go), msg_len = val(s.msg_len) },
		jev_ms = val(offer.jev_ms), rule = val(offer.rule), reason = val(offer.reason), arm = val(offer.arm), default = val(offer.default),
		offer_shown = offer.offer_shown == true, choice = val(choice) }
end

return Cold
