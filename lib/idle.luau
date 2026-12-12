--!strict
-- omp's idle compaction, as far as a card needs it (user, 2026-11-17: "show
-- idle compaction threshold on the cache ttl line … make sure any change is
-- conditional on the users omp settings"). Pure: no Tern, clock or files.
--
-- omp 19.5 (`session/idle-maintenance.ts`, `session/compaction/idle-gate.ts`)
-- compacts an idle session when ALL of these hold:
--   * `compaction.idleEnabled` (default off) and `idleThresholdTokens` > 0;
--   * the context has at least `idleThresholdTokens` tokens (default 200K);
--   * the model's prompt cache can expire (omp's `prompt-cache-persistent`
--     catalog axis: only `openai-codex` on its own endpoint).
-- `compaction.idleMethodOrder` then splits into two steps (omp's
-- `resolveIdleCompactionPlan`, after it drops the methods the model cannot
-- run): the methods that need the warm cache (server compaction, handoff,
-- soft compaction) run on an idle timer, but only when the first usable
-- method is one of them; the others (Spotlight, Shake, Smolscan,
-- Snapcompact) run before a person's next send once the cache is cold, with
-- that message as their query. Each step tries its methods in order until
-- one runs. Probed with omp 19.5.1 (2026-12-12): server compaction on the
-- timer of a Claude session; Smolscan before a cold send; Snapcompact when
-- Smolscan could not run; no timer and Smolscan, Shake for a model without
-- server compaction or image input; nothing at all on OpenAI Codex.
-- The timer: with a 1h (long-tier) entry, just before omp's warmer would refresh it,
-- `touchedAt + min(0.9 ttl, ttl - 10 s) - 5 s` (6 min 5 s before cold), or at
-- once when the run settles after that; any other entry (5 min, OpenAI's
-- 30 min, unknown) `idleTimeoutSeconds` (60..3600, default 300) after the run
-- settles. Each omp's feed writer reads the settings in omp
-- (`omp/simul-feed.ts`, FEED.md `idle_compaction`) and writes the feed
-- again when omp reloads them: omp watches its config files and reloads
-- every running omp within 200 ms of a change. These are the values that omp
-- holds, its project file included. omp also holds the compaction while a
-- draft sits in its editor; Simul cannot see that.
--
-- After it, the context before the compaction stays cached only until its own
-- deadline (probe 2026-11-17): `cache.state` carries that as `undo_until`,
-- and the window keeps it only behind omp's idle summary (lib/wmodel.luau).

local Idle = {}

-- omp's own plan for one session's current model (FEED.md
-- `idle_compaction.plan`): method ids, each list in omp's order.
export type Plan = {
	-- What the idle timer tries while the cache is warm; empty when no timer
	-- arms for this model.
	timer: { string },
	-- What omp tries before a person's next send once the cache is cold.
	cold: { string },
	-- The model's cache does not expire: omp never compacts it while idle.
	persistent: boolean,
	-- `/compact remote` runs on the provider (omp's `canUseRemoteCompaction`);
	-- nil from an omp without it.
	server: boolean?,
}

-- The feed's `idle_compaction`.
export type Settings = {
	enabled: boolean,
	threshold: number,
	timeout_s: number,
	-- `compaction.idleMethodOrder` and the ids in it that need the warm cache
	-- (omp's `requiresWarmPrefix`); nil from a writer or omp without them.
	order: { string }?,
	warm: { string }?,
	-- The plan for the feed's own session; nil when unknown. Settings, which
	-- speak for every agent, use `order` and `warm` instead.
	plan: Plan?,
	-- When `enabled`, `threshold` or `timeout_s` last changed while that omp
	-- ran (epoch s): omp then starts its idle delay again from that moment.
	changed_at: number?,
}

-- The seconds a snooze wakes ahead of the compaction, at least.
Idle.LEAD = 30

-- Up to 8 strings of array `raw`; nil when it is no table.
local function ids(raw: any): { string }?
	if type(raw) ~= "table" then
		return nil
	end
	local out: { string } = {}
	for _, id in raw do
		if type(id) == "string" and #out < 8 then
			table.insert(out, id)
		end
	end
	return out
end

local function read_plan(raw: any): Plan?
	if type(raw) ~= "table" or type(raw.persistent) ~= "boolean" then
		return nil
	end
	local timer, cold = ids(raw.timer), ids(raw.cold)
	if timer == nil or cold == nil then
		return nil
	end
	return { timer = timer, cold = cold, persistent = raw.persistent, server = if type(raw.server) == "boolean" then raw.server else nil }
end

-- The feed's `idle_compaction`, or nil for anything else (an older writer,
-- an omp without the settings registry).
function Idle.read(raw: any): Settings?
	if type(raw) ~= "table" or type(raw.enabled) ~= "boolean" or type(raw.threshold) ~= "number" or type(raw.timeout_s) ~= "number"
		or raw.threshold ~= raw.threshold or raw.timeout_s ~= raw.timeout_s then
		return nil
	end
	local order = ids(raw.order)
	return { enabled = raw.enabled, threshold = raw.threshold, timeout_s = raw.timeout_s, order = order,
		warm = if order ~= nil then ids(raw.warm) else nil, plan = read_plan(raw.plan),
		changed_at = if type(raw.changed_at) == "number" and raw.changed_at == raw.changed_at then raw.changed_at else nil }
end

-- The two steps of `s.order` for every agent, as omp splits it before it
-- drops what a model cannot run: `timer` is empty unless the first method
-- needs the warm cache. Nil without an order.
function Idle.steps(s: Settings): { timer: { string }, cold: { string } }?
	local order, warm = s.order, s.warm
	if order == nil or warm == nil then
		return nil
	end
	local is_warm: { [string]: boolean } = {}
	for _, id in warm do
		is_warm[id] = true
	end
	local timer: { string }, cold: { string } = {}, {}
	for _, id in order do
		table.insert(if is_warm[id] then timer else cold, id)
	end
	if order[1] == nil or not is_warm[order[1]] then
		table.clear(timer)
	end
	return { timer = timer, cold = cold }
end

export type Subject = {
	program: string?,
	state: string,
	-- Epoch seconds the idle state began (when the run settled).
	since: number,
	-- omp's context meter, from the feed.
	tokens: number?,
	-- "provider/model" of the session's current model.
	model_key: string?,
}

-- Epoch seconds when omp is expected to compact this agent while idle, or
-- nil when it will not before `deadline` (or nothing says it will). `facts`
-- is the agent's cache (`cache.facts`): `last` is when the entry was last
-- touched, `ttl` its lifetime, `source` "measured" for a lifetime omp wrote.
function Idle.at(s: Settings?, facts: { last: number, ttl: number?, source: string, reset: string? }?, who: Subject): number?
	if s == nil or not s.enabled or s.threshold <= 0 or facts == nil or facts.reset ~= nil or facts.ttl == nil then
		return nil
	end
	if who.program ~= "omp" or who.state ~= "idle" or who.tokens == nil or who.tokens < s.threshold then
		return nil
	end
	local plan = s.plan
	if plan ~= nil then
		if plan.persistent or plan.timer[1] == nil then
			return nil
		end
	elseif who.model_key ~= nil and string.match(who.model_key, "^openai%-codex/") ~= nil then
		return nil
	end
	local deadline = facts.last + facts.ttl
	-- omp starts the stretch's delay again when the settings change while the
	-- agent is idle (`IdleMaintenance.refresh`): it counts from the later of
	-- the two.
	local start = math.max(who.since, s.changed_at or who.since)
	local at: number
	if facts.source == "measured" and facts.ttl == 3600 then
		at = math.max(start, facts.last + math.floor(math.min(facts.ttl * 0.9, facts.ttl - 10)) - 5)
	else
		at = start + math.clamp(s.timeout_s, 60, 3600)
	end
	return if at < deadline then at else nil
end

-- The earliest wake, in seconds of cache left, that comes before the
-- compaction: whole minutes, at least LEAD seconds ahead of it. Nil without
-- a compaction on the line.
function Idle.wake_floor(compacts_at: number?, deadline: number?): number?
	if compacts_at == nil or deadline == nil or compacts_at >= deadline then
		return nil
	end
	return math.ceil((deadline - compacts_at + Idle.LEAD) / 60) * 60
end

-- Seconds of cache left when omp compacts a 1-hour (long-tier) entry while
-- idle: ttl - (min(0.9 ttl, ttl - 10) - 5) = 365 s, a fixed point on the
-- line (the Settings row says it in minutes). Nil for any other entry: omp
-- compacts those a delay after the run settles.
function Idle.lead(ttl: number?): number?
	if ttl ~= 3600 then
		return nil
	end
	local t = ttl :: number
	return t - (math.floor(math.min(t * 0.9, t - 10)) - 5)
end

-- How long a card shows the moment omp compacts it while idle (its icon
-- springs from the line's mark once): the window sees the feed's compaction
-- within a poll.
Idle.MOMENT_S = 6

-- A key naming omp's idle compaction `c` (a feed's `compaction`) while it is
-- younger than MOMENT_S, else nil.
function Idle.moment(c: any, now: number): string?
	if type(c) ~= "table" or c.reason ~= "idle" or type(c.at) ~= "number" then
		return nil
	end
	local age = now - c.at
	if age < 0 or age >= Idle.MOMENT_S then
		return nil
	end
	return tostring(c.id or c.at)
end

return Idle
