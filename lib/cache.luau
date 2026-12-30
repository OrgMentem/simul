--!strict
-- Simul's prompt-cache logic: pure, no `tern` calls, so
-- `tests/simul.test.luau` runs it under the plain `luau` CLI. The host half
-- (`host.luau`) reads an omp transcript's tail and hands the decoded entries to
-- `observe`; the window half turns what it finds into a `State` per agent.
--
-- What the cache state means: while an agent's prompt cache is warm, going back
-- to it is cheap; once the cache is cold, the next turn pays for the whole
-- conversation again. `state` answers "does waiting cost me something now".
--
-- See THIRD_PARTY_NOTICES.md for the upstream licenses.
-- Two rules, both from Collie and herdr-cache-alert (MIT, Altan Sarisin):
--   * MEASURED BEATS DOCUMENTED. A lifetime the transcript itself reports
--     (`usage.cttl`) outranks any rule.
--   * WHEN UNSURE, USE THE SHORTER LIFETIME. A wrong "cold" costs a glance; a
--     wrong "warm" sends the user back to a cache that died long ago.
-- Nothing is shown before it is known: no clock or no lifetime is `unknown`.

local cache = {}

-- Where a documented lifetime comes from. `retrieved` is the date somebody
-- last read the page; Collie read all of them on 2026-08-24 and this file keeps
-- that date, because a newer date would claim a reading nobody made.
export type Source = { url: string, title: string, publisher: string, retrieved: string, quote: string }

export type Rule = {
	id: string,
	-- Seconds.
	ttl: number,
	-- "documented" (the vendor says so) or "reported" (a gateway restates it).
	confidence: string,
	source: Source,
	note: string?,
}

local ANTHROPIC_DOC = {
	url = "https://platform.claude.com/docs/en/build-with-claude/prompt-caching",
	title = "Prompt caching, Claude Platform Docs",
	publisher = "Anthropic",
	retrieved = "2026-08-24",
}
local OPENAI_DOC = {
	url = "https://developers.openai.com/api/docs/guides/prompt-caching",
	title = "Prompt caching | OpenAI API",
	publisher = "OpenAI",
	retrieved = "2026-08-24",
}
local OPENROUTER_DOC = {
	url = "https://openrouter.ai/docs/features/prompt-caching",
	title = "Prompt Caching, OpenRouter",
	publisher = "OpenRouter",
	retrieved = "2026-08-24",
}

local function sourced(doc: { url: string, title: string, publisher: string, retrieved: string }, quote: string): Source
	return { url = doc.url, title = doc.title, publisher = doc.publisher, retrieved = doc.retrieved, quote = quote }
end

-- The sourced rules, ported from Collie's `bridge/cache/rules/providers.ts`.
-- Collie notes that Anthropic measures the lifetime from the START of the
-- request, so a countdown from the request's start is right; a long streamed
-- answer does eat into it.
cache.RULES = {
	anthropic = {
		id = "anthropic",
		ttl = 300,
		confidence = "documented",
		source = sourced(ANTHROPIC_DOC, "By default, the cache has a 5-minute lifetime."),
		note = 'The caller can ask for an hour with `"ttl": "1h"`; omp does so for some models, and its transcript then says so, which outranks this rule.',
	} :: Rule,
	["openai-modern"] = {
		id = "openai-modern",
		ttl = 1800,
		confidence = "documented",
		source = sourced(
			OPENAI_DOC,
			"The 30-minute lifetime begins when the prefix is written and refreshes whenever the prefix is reused."
		),
		note = "GPT-5.6 and later.",
	} :: Rule,
	["openai-legacy"] = {
		id = "openai-legacy",
		ttl = 300,
		confidence = "documented",
		source = sourced(
			OPENAI_DOC,
			"When using the in-memory policy, cached prefixes generally remain active for 5 to 10 minutes of inactivity, up to a maximum of one hour."
		),
		note = "Models before GPT-5.6, and any OpenAI model whose name does not parse. The low end of the range is used.",
	} :: Rule,
	google = {
		id = "google",
		ttl = 180,
		confidence = "reported",
		source = sourced(OPENROUTER_DOC, "Note that the TTL is on average 3-5 minutes, but will vary"),
		note = "Google publishes no lifetime for implicit caching; this is OpenRouter's restatement. The low end of the range is used.",
	} :: Rule,
}

-- The vendor behind a provider name. OpenRouter is a gateway, so the vendor is
-- the prefix of the model id (`openai/gpt-5.6-sol`). With no provider (an agent
-- that is not omp reports only a model), the model's own name or `vendor/` prefix
-- says it. Nil when nothing says.
local function vendor(provider: string?, model: string?): string?
	local name = if provider ~= nil and provider ~= "" then string.lower(provider) else nil
	local id = if model ~= nil then string.lower(model) else ""
	if name == "openrouter" then
		return string.match(id, "^([^/]+)/")
	end
	if name ~= nil then
		return name
	end
	local prefix = string.match(id, "^([^/]+)/")
	if prefix ~= nil then
		return prefix
	end
	if string.match(id, "^claude") then
		return "anthropic"
	elseif string.match(id, "^gpt%-") or string.match(id, "^o%d") or string.match(id, "codex") then
		return "openai"
	elseif string.match(id, "^gemini") then
		return "google"
	end
	return nil
end

-- Whether an OpenAI model name is GPT-5.6 or later, the generation with the
-- 30-minute lifetime. A name that does not parse is not guessed into it.
local function openai_modern(model: string): boolean
	local id = string.lower(string.match(model, "([^/]*)$") or model)
	local major, minor, suffix = string.match(id, "^gpt%-(%d+)%.(%d+)(.*)$")
	if major == nil then
		major, suffix = string.match(id, "^gpt%-(%d+)(.*)$")
		minor = "0"
	end
	if suffix ~= nil and suffix ~= "" and not string.match(suffix, "^[-:]") then return false end
	local maj, min = tonumber(major), tonumber(minor)
	if maj == nil or min == nil then
		return false
	end
	return maj > 5 or (maj == 5 and min >= 6)
end

-- The sourced rule for a provider and model, or nil when no documented
-- lifetime covers them (then the cache state is `unknown`, never a guess).
function cache.rule(provider: string?, model: string?): Rule?
	local name = vendor(provider, model)
	if name == "anthropic" then
		return cache.RULES.anthropic
	elseif name == "openai" or name == "openai-codex" then
		return if openai_modern(model or "") then cache.RULES["openai-modern"] else cache.RULES["openai-legacy"]
	elseif name == "google" or name == "google-vertex" then
		return cache.RULES.google
	end
	return nil
end

-- Days since 1970-01-01 of a civil date (Howard Hinnant's algorithm).
local function days_from_civil(y: number, m: number, d: number): number
	y -= if m <= 2 then 1 else 0
	local era = math.floor(y / 400)
	local yoe = y - era * 400
	local doy = (153 * (m + (if m > 2 then -3 else 9)) + 2) // 5 + d - 1
	local doe = yoe * 365 + yoe // 4 - yoe // 100 + doy
	return era * 146097 + doe - 719468
end

-- Epoch seconds of an ISO 8601 UTC time (`2026-10-15T00:32:44.302Z`), or nil.
function cache.iso(text: any): number?
	if type(text) ~= "string" then
		return nil
	end
	local y, mo, d, h, mi, s, frac = string.match(text, "^(%d%d%d%d)%-(%d%d)%-(%d%d)T(%d%d):(%d%d):(%d%d)(%.?%d*)Z$")
	if y == nil or (frac ~= "" and not string.match(frac :: string, "^%.%d+$")) then return nil end
	local year, month, day = tonumber(y) :: number, tonumber(mo) :: number, tonumber(d) :: number
	local hour, minute, second = tonumber(h) :: number, tonumber(mi) :: number, tonumber(s) :: number
	if month < 1 or month > 12 or day < 1 or day > 31 or hour > 23 or minute > 59 or second > 59 then return nil end
	local days = days_from_civil(year, month, day)
	if day > 28 and days >= days_from_civil(year, month + 1, 1) then return nil end
	local seconds = days * 86400 + hour * 3600 + minute * 60 + second
	return seconds + (if frac ~= "" then tonumber(frac) :: number else 0)
end

-- The measured lifetime in a `usage.cttl` table (`{ ephemeral1h = tokens,
-- ephemeral5m = tokens }`): the keys that carry tokens say which lifetimes the
-- turn wrote. Both at once take the shorter. Nil for anything else.
function cache.measured(cttl: any): number?
	if type(cttl) ~= "table" then
		return nil
	end
	local short = type(cttl.ephemeral5m) == "number" and cttl.ephemeral5m > 0
	local long = type(cttl.ephemeral1h) == "number" and cttl.ephemeral1h > 0
	if short then
		return 300
	elseif long then
		return 3600
	end
	return nil
end

-- What the host reads out of a transcript for one session.
export type Obs = {
	-- Epoch seconds when the last request that used the cache began.
	at: number,
	-- The lifetime the transcript measured, in seconds, when it did.
	ttl: number?,
	provider: string?,
	model: string?,
	-- "compaction", "model", or "miss" when the next request starts cold.
	reset: string?,
}

local function number_or_nil(value: any): number?
	return if type(value) == "number" and math.abs(value) < math.huge then value else nil
end

local function text_or_nil(value: any): string?
	return if type(value) == "string" and value ~= "" then value else nil
end

-- The request time of an assistant entry, in epoch seconds: the message's own
-- `timestamp` (milliseconds in omp, when the request began), else the entry's
-- ISO time (when it was written).
local function request_time(entry: any, message: any): number?
	local stamp = number_or_nil(message.timestamp)
	if stamp ~= nil then
		return if stamp > 1e11 then stamp / 1000 else stamp
	end
	return cache.iso(entry.timestamp)
end

local function cache_reply(message: any): boolean
	if type(message) ~= "table" or message.role ~= "assistant" or message.stopReason == "error" then return false end
	local usage = message.usage
	return type(usage) == "table" and ((number_or_nil(usage.cacheRead) or 0) + (number_or_nil(usage.cacheWrite) or 0)) > 0
end

-- The cache facts of a session from its decoded entries, oldest first:
--   * the last assistant turn that used the cache (cache tokens read or written)
--     gives the request time, provider and model;
--   * the newest lifetime measured (`usage.cttl`) for that provider gives `ttl`;
--   * a compaction, or a switch to another model, after that turn gives `reset`
--     (the cache is per model, and a compaction rewrites the history); a switch
--     back to that turn's model ends the switch's reset.
-- Nil when no turn used the cache.
function cache.observe(entries: { any }): Obs?
	local last: { at: number, provider: string?, model: string? }? = nil
	local reset: string? = nil
	-- A model_change names another model than `last`'s. Kept apart from
	-- `reset`: a switch back finds the cache warm, unless something else
	-- reset it meanwhile.
	local switched = false
	local ttls: { [string]: number } = {}
	local last_outcome = 0
	local latest: { provider: string, model: string, sent: number, touched: number?, missed: boolean, ttl: number? }? = nil
	local cleared = false
	for _, entry in entries do
		if type(entry) == "table" then
			local kind = entry.type
			if kind == "message" and cache_reply(entry.message) then
				local message = entry.message
				local at = request_time(entry, message)
				local provider = text_or_nil(message.provider)
				local model = text_or_nil(message.model)
				local refresh = if at ~= nil and latest and latest.provider == provider and latest.model == model and latest.sent >= at then latest else nil
				latest = refresh
				local ttl = (if refresh then refresh.ttl else nil) or cache.measured(message.usage.cttl)
				if ttl ~= nil then ttls[provider or ""] = ttl end
				switched, cleared = false, false
				if at == nil then
					-- Keep the measurement but not an older request's clock.
					last, reset, last_outcome = nil, nil, 0
				else
					last = { at = math.max(at, if refresh then refresh.touched or 0 else 0), provider = provider, model = model }
					last_outcome = if refresh then refresh.sent else at
					reset = if refresh and refresh.missed then "miss" else nil
				end
			elseif kind == "model_usage" and type(entry.usage) == "table"
				and (not last or switched or (entry.provider == last.provider and entry.model == last.model)) then
				local outcome = entry.cacheRefresh
				local ms = if type(outcome) == "table" then number_or_nil(outcome.sentAt) else nil
				local provider, model = text_or_nil(entry.provider), text_or_nil(entry.model)
				if ms and ms > 0 and ms / 1000 >= last_outcome and type(outcome.hit) == "boolean" and provider and model then
					local sent = ms / 1000
					local prior = if latest and latest.provider == provider and latest.model == model then latest else nil
					if prior and prior.sent > sent then continue end
					local cached = outcome.hit or (number_or_nil(entry.usage.cacheWrite) or 0) > 0
					local touched = if cached then sent elseif prior then prior.touched else nil
					local ttl = (if cached then cache.measured(entry.usage.cttl) else nil) or (if prior then prior.ttl else nil)
					latest = { provider = provider, model = model, sent = sent, touched = touched, ttl = ttl, missed = not cached }
					if not cleared and not switched and (reset == nil or reset == "miss") and (last or cached) then
						if cached then last = { at = sent, provider = provider, model = model } end
						last_outcome = sent
						reset = if cached then nil else "miss"
						if ttl then ttls[provider] = ttl end
					end
				end
			elseif kind == "message" and type(entry.message) == "table" and entry.message.role ~= "assistant" then
				latest = nil
			elseif kind == "reset_boundary" then
				last, reset, latest, cleared, switched = nil, nil, nil, true, false
				last_outcome = 0
				table.clear(ttls)
			elseif kind == "compaction" then
				latest, cleared = nil, true
				if last ~= nil and reset == nil then
					reset = "compaction"
				end
			elseif kind == "model_change" then
				local model = text_or_nil(entry.model)
				if last ~= nil and model ~= nil then
					local lm = last.model or ""
					local full = if last.provider ~= nil then last.provider .. "/" .. lm else lm
					switched = model ~= full and model ~= lm
					if switched then latest = nil end
				end
			end
		end
	end
	if last == nil then
		return nil
	end
	local key = ""
	if last.provider ~= nil then
		key = last.provider
	end
	return { at = last.at, ttl = ttls[key], provider = last.provider, model = last.model,
		reset = if switched then "model" else reset }
end

-- Bounded transcript tail, newest `keep` ordinary cache records plus their
-- refreshes. A refresh can arrive off-leaf, so use the physical record's
-- parent (not its activeLeafId) to check ownership on the selected branch.
function cache.entries(text: string, truncated: boolean, decode: (string) -> any, keep: number): { any }
	local lines = string.split(text, "\n")
	if truncated then
		table.remove(lines, 1)
	end
	local leaf: string? = nil
	local have_leaf = false
	-- For a child on a sibling path, the owner's prefix holds only until
	-- the next selected message or structural change, not across a new prompt.
	local valid_until: { [string]: number } = {}
	local next_context = math.huge
	local side: { [any]: number } = {}
	local function selected(id: string, parent: string?, kind: string, index: number)
		valid_until[id], leaf = next_context, parent
		if kind == "message" or kind == "custom_message" or kind == "model_change" or kind == "reset_boundary" or kind == "compaction" then
			next_context = index
		end
	end
	local found: { any } = {}
	local ordinary = 0
	for i = #lines, 1, -1 do
		local line = lines[i]
		if line == "" then continue end
		local outcome = string.find(line, '"type"%s*:%s*"model_usage"') and string.find(line, '"cacheRefresh"%s*:')
		local candidate = outcome or string.find(line, '"role"%s*:%s*"assistant"')
			or string.find(line, '"type"%s*:%s*"compaction"') or string.find(line, '"type"%s*:%s*"model_change"')
			or string.find(line, '"type"%s*:%s*"reset_boundary"')
		if not candidate then
			if not have_leaf and not string.find(line, '"id"%s*:') then continue end
			-- The ordinary v19 wire header is enough to walk past a large tool
			-- result. Decode the tip (to validate it) or an unfamiliar layout.
			if have_leaf then
				local kind, id, parent = string.match(line, '^{"type":"([^"]+)","id":"([^"]+)","parentId":"([^"]+)"')
				if id ~= nil then
					if id == leaf then selected(id, parent, kind, i) end
					continue
				end
			end
		end
		local entry = decode(line)
		if type(entry) ~= "table" then continue end
		if type(entry.id) == "string" then
			if not have_leaf then
				have_leaf = true
				leaf = entry.activeLeafId or entry.id
				-- Tern drops null object members. An off-leaf append can
				-- name an empty branch, in any field order.
				if entry.activeLeafId == nil and (string.find(line, '"activeLeafId"%s*:%s*null%s*}%s*$')
					or (entry.type == "model_usage" and string.find(line, '"activeLeafId"%s*:%s*null%s*,'))) then break end
			end
			if entry.id == leaf then
				selected(entry.id, entry.parentId, entry.type, i)
			elseif outcome then
				side[entry] = i
			else
				continue
			end
		end
		if candidate then
			if entry.type ~= "model_usage" then
				if ordinary >= keep then break end
				ordinary += 1
			end
			table.insert(found, entry)
		end
	end
	local out: { any } = table.create(#found)
	for i = #found, 1, -1 do
		local entry = found[i]
		local index = side[entry]
		if not index or index < (valid_until[entry.parentId] or 0) then
			table.insert(out, entry)
			if index then valid_until[entry.id] = valid_until[entry.parentId] end
		end
	end
	return out
end

-- The newest omp build stamp (`runtime.version`, which omp writes on every
-- entry since 14 Oct 2026) among decoded entries, oldest first; nil when none
-- carries one. A version for an omp whose process name does not say it.
function cache.runtime_version(entries: { any }): string?
	for i = #entries, 1, -1 do
		local entry = entries[i]
		if type(entry) == "table" and type(entry.runtime) == "table" then
			local version = entry.runtime.version
			if type(version) == "string" and version ~= "" then
				return version
			end
		end
	end
	return nil
end

-- Epoch seconds when the newest of the decoded entries (oldest first) was
-- written: the entry's own ISO `timestamp`, the end of the last turn. Nil when
-- none carries one.
function cache.written(entries: { any }): number?
	for i = #entries, 1, -1 do
		local entry = entries[i]
		if type(entry) == "table" then
			local at = if entry.type == "model_usage" or entry.type == "reset_boundary" then nil else cache.iso(entry.timestamp)
			if at ~= nil then
				return at
			end
		end
	end
	return nil
end

-- What the window knows about an agent's cache before it computes a state.
export type Facts = {
	-- Epoch seconds when the cache's clock last started.
	last: number,
	-- Lifetime in seconds; a known reset does not need a known lifetime.
	ttl: number?,
	-- "compaction", "model", or "miss" when the next request starts cold.
	reset: string?,
	-- Where the lifetime came from: "measured" (the transcript), "rule" (a
	-- sourced rule) or "estimate" (a rule, with the clock taken from when the
	-- agent stopped, for an agent whose transcript is not read).
	source: string,
	rule: Rule?,
}

export type State = {
	-- "warm", "expiring" (the last quarter of the lifetime), "cold" or "unknown".
	state: string,
	-- Epoch seconds when the cache dies; nil after a reset (the next request
	-- starts cold whatever the clock says).
	deadline: number?,
	ttl: number?,
	-- Seconds until the deadline; negative once it has passed; nil after a reset.
	left: number?,
	-- Why a cold cache is cold: "expired" or the reset.
	reason: string?,
	source: string?,
	-- After a compaction reset: the deadline of the context from before the
	-- compaction, while it has not passed. The compaction does not refresh
	-- that entry (probe 2026-11-17: a remote compaction at 54 min left the
	-- messages to expire at 60), but an undo to it before then reads it warm.
	undo_until: number?,
}

-- The share of the lifetime that counts as its last part.
cache.LAST = 0.25

-- The state at `now`. Cold once the deadline passed, or an action since the
-- last request dropped the cache (then no deadline: the clock no longer says
-- when the next request pays); expiring in the last quarter of the lifetime
-- (the deadline minus a quarter of the lifetime, inclusive); warm before
-- that. No facts: unknown, which is never urgent.
function cache.state(facts: Facts?, now: number): State
	if facts == nil then
		return { state = "unknown" }
	end
	local ttl = facts.ttl
	if facts.reset ~= nil then
		local undo = if facts.reset == "compaction" and ttl ~= nil and facts.last + ttl > now then facts.last + ttl else nil
		return { state = "cold", reason = facts.reset, ttl = ttl, source = facts.source, undo_until = undo }
	end
	if ttl == nil then return { state = "unknown" } end
	local deadline = facts.last + ttl
	local left = deadline - now
	local out: State = { state = "warm", deadline = deadline, ttl = ttl, left = left, source = facts.source }
	if left <= 0 then
		out.state = "cold"
		out.reason = "expired"
	elseif left <= ttl * cache.LAST then
		out.state = "expiring"
	end
	return out
end

-- How soon the clock is allowed to trust a transcript read: it must have been
-- read at least this many seconds after the agent changed state, so the entry
-- that ended the turn is in it.
cache.GRACE = 1

-- What the host holds per pane, from `tern.kv` (see `host.luau`).
export type Link = {
	-- "exact" (the process that has the transcript open), "cwd" (the newest
	-- transcript of the pane's directory) or "ambiguous" (several agents share
	-- the directory and no process link settles it), or "remote" (the feed of
	-- `session`, an omp on another host: lib/remote_feed.luau).
	via: string,
	session: string?,
	at: number?,
	ttl: number?,
	provider: string?,
	model: string?,
	reset: string?,
	-- Epoch seconds when the host last read the transcript.
	checked: number?,
	-- Epoch seconds when the transcript's newest turn was written.
	written: number?,
}

-- An agent, as far as the cache needs it.
export type Subject = { program: string?, model: string?, since: number }

-- The `Link`s from what `tern.kv` holds: known keys of the right type.
function cache.links(raw: any): { [number]: Link }
	local out: { [number]: Link } = {}
	if type(raw) ~= "table" or type(raw.panes) ~= "table" then
		return out
	end
	for key, entry in raw.panes do
		local pane = tonumber(key)
		if pane ~= nil and type(entry) == "table" and type(entry.via) == "string" then
			out[pane] = {
				via = entry.via,
				session = text_or_nil(entry.session),
				at = number_or_nil(entry.at),
				ttl = number_or_nil(entry.ttl),
				provider = text_or_nil(entry.provider),
				model = text_or_nil(entry.model),
				reset = text_or_nil(entry.reset),
				checked = number_or_nil(entry.checked),
				written = number_or_nil(entry.written),
			}
		end
	end
	return out
end

-- The transcript of each pane, from a decoded `tern inspect --json`: its panes
-- carry `omp_session_file`, the session file an omp agent writes, when Tern
-- knows it. This is the exact link.
function cache.sessions(info: any): { [number]: string }
	local out: { [number]: string } = {}
	if type(info) ~= "table" or type(info.panes) ~= "table" then
		return out
	end
	for _, pane in info.panes do
		if type(pane) == "table" and type(pane.pane) == "number" and type(pane.omp_session_file) == "string" and pane.omp_session_file ~= "" then
			out[pane.pane] = pane.omp_session_file
		end
	end
	return out
end

-- The facts for one agent, or nil when its cache cannot be told:
--   * an omp agent, or any agent Tern names a transcript for ("exact",
--     "remote"), needs
--     its transcript: a link that says which one (exactly, or the only one in
--     its directory), read after the agent stopped, with a request in it;
--     lifetime measured, else the sourced rule for its provider and model,
--     else nil;
--   * any other agent has no transcript read: the sourced rule for its model,
--     with the clock taken from when it stopped (`since`).
-- `override` replaces the lifetime when set (a testing knob).
function cache.facts(subject: Subject, link: Link?, override: number?): Facts?
	local last: number
	local ttl: number?
	local source: string
	local reset: string? = nil
	local rule: Rule? = nil
	if subject.program == "omp" or (link ~= nil and (link.via == "exact" or link.via == "remote")) then
		if link == nil or (link.via ~= "exact" and link.via ~= "cwd" and link.via ~= "remote") or link.at == nil then
			return nil
		end
		if link.checked == nil or link.checked < subject.since + cache.GRACE then
			return nil
		end
		last = link.at
		reset = link.reset
		if link.ttl ~= nil then
			ttl, source = link.ttl, "measured"
		else
			rule = cache.rule(link.provider, link.model)
			ttl, source = if rule then rule.ttl else nil, "rule"
		end
	else
		rule = cache.rule(nil, subject.model)
		last, ttl, source = subject.since, if rule then rule.ttl else nil, "estimate"
	end
	if override ~= nil and override > 0 then
		ttl, source = override, "override"
	end
	if ttl == nil and reset == nil then
		return nil
	end
	return { last = last, ttl = ttl, reset = reset, source = if ttl == nil then "unknown" else source, rule = rule }
end

-- Whole minutes left, rounded up, at least 1: "3" for 2 minutes 10 seconds.
function cache.minutes(left: number): number
	return math.max(1, math.ceil(left / 60))
end

-- A short, human label of a state for tooltips: "warm, 41 min left of 60".
function cache.describe(state: State): string
	if state.state == "cold" then
		return if state.reason == "expired" then "cache cold: expired" else "cache cold: " .. (state.reason or "reset")
	end
	if state.state == "unknown" or state.left == nil or state.ttl == nil then
		return "cache unknown"
	end
	local of = string.format("%d min", math.floor(state.ttl / 60 + 0.5))
	return string.format("cache %s, %d min left of %s", state.state, cache.minutes(state.left), of)
end

-- Where a lifetime comes from, in words, for a tooltip: "measured in its
-- transcript", the rule's source with its retrieval date, or an estimate.
function cache.basis(facts: Facts?): string
	if facts == nil then
		return "nothing is known about its cache"
	elseif facts.ttl == nil then
		return "lifetime unknown"
	elseif facts.source == "measured" then
		return "lifetime measured in its transcript"
	elseif facts.source == "override" then
		return "lifetime set by the ttl_override setting"
	end
	local rule = facts.rule
	local from = if rule ~= nil then string.format("%s docs, read %s", rule.source.publisher, rule.source.retrieved) else "a documented rule"
	if facts.source == "estimate" then
		return from .. "; counted from when the agent stopped"
	end
	return from
end

-- The spelling omp uses for local session paths. Only macOS resolves
-- /tmp, /var and /etc under /private. Use the same spelling for the folder
-- slug, a header's cwd and the exact transcript reserved for a pane.
function cache.session_path(platform: string?): (string) -> string
	if platform ~= "macos" then return function(path: string): string return path end end
	return function(path: string): string
		for _, link in { "/tmp", "/var", "/etc" } do
			if path == link or string.sub(path, 1, #link + 1) == link .. "/" then return "/private" .. path end
		end
		return path
	end
end

-- Where omp keeps a session's transcript, relative to its sessions folder: the
-- candidate folder names for a working directory. omp names the folder after the
-- directory: `-` and the path below the home folder (`~/Projects/example`
-- becomes `-Projects-example`), else `--` and the whole path between double dashes
-- (`--private-tmp-web--` for `/tmp/web` on macOS). A `:`
-- or `\` in the path is a `-` too, as each `/` (omp session-paths.ts
-- encodeRelativeSessionDirName, encodeLegacyAbsoluteSessionDirName). omp also
-- has a scheme for the temporary folder that this does not follow, so a working
-- directory there finds no folder and its agent stays unknown.
function cache.slugs(cwd: string, home: string?, canon: (string) -> string): { string }
	local out: { string } = {}
	if cwd == "" or string.sub(cwd, 1, 1) ~= "/" then
		return out
	end
	if home ~= nil and home ~= "" then
		if cwd == home then
			table.insert(out, "-")
		elseif string.sub(cwd, 1, #home + 1) == home .. "/" then
			table.insert(out, "-" .. (string.gsub(string.sub(cwd, #home + 2), "[/\\:]", "-")))
		end
	end
	local whole = canon(cwd)
	table.insert(out, "--" .. (string.gsub(string.sub(whole, 2), "[/\\:]", "-")) .. "--")
	return out
end

-- A transcript of an omp session folder: its path, and the folder its
-- session header names (nil when it names none).
export type Listed = { path: string, cwd: string? }

local ESCAPES: { [string]: string } = { ['"'] = '"', ["\\"] = "\\", ["/"] = "/", b = "\b", f = "\f", n = "\n", r = "\r", t = "\t" }

-- A JSON string's text without its escapes, `\uXXXX` (and its surrogate
-- pairs) too.
local function unescape(s: string): string
	if string.find(s, "\\", 1, true) == nil then return s end
	local out: { string } = {}
	local i = 1
	while i <= #s do
		local at = string.find(s, "\\", i, true)
		if at == nil then
			table.insert(out, string.sub(s, i))
			break
		end
		table.insert(out, string.sub(s, i, at - 1))
		local e = string.sub(s, at + 1, at + 1)
		local hex = if e == "u" then string.match(s, "^%x%x%x%x", at + 2) else nil
		if hex ~= nil then
			local code = tonumber(hex, 16) :: number
			i = at + 6
			local low = if code >= 0xD800 and code < 0xDC00 then string.match(s, "^\\u(%x%x%x%x)", i) else nil
			local n = if low ~= nil then tonumber(low, 16) :: number else nil
			if n ~= nil and n >= 0xDC00 and n < 0xE000 then
				code = 0x10000 + (code - 0xD800) * 0x400 + (n - 0xDC00)
				i += 6
			end
			local ok, ch = pcall(utf8.char, code)
			table.insert(out, if ok then ch else "\\u" .. hex)
		else
			table.insert(out, ESCAPES[e] or "\\" .. e)
			i = at + 2
		end
	end
	return table.concat(out)
end

-- The transcripts of each session folder, newest first, from host.luau's
-- NEWEST_SCRIPT lines "<folder>\t<path>\t<cwd>" (<cwd> JSON-escaped, or
-- empty).
function cache.listed(stdout: string): { [string]: { Listed } }
	local out: { [string]: { Listed } } = {}
	for line in string.gmatch(stdout, "[^\n]+") do
		local dir, path, cwd = string.match(line, "^(.-)\t(.-)\t(.*)$")
		if dir ~= nil and path ~= nil and path ~= "" then
			local list = out[dir]
			if list == nil then
				list = {}
				out[dir] = list
			end
			local named = if cwd ~= nil and cwd ~= "" then unescape(cwd) else nil
			table.insert(list, { path = path, cwd = named })
		end
	end
	return out
end

-- The newest transcript in `list` whose session header names `cwd`, by
-- `canon` (cache.session_path). omp gives `/a:b`, `/a/b`
-- and `/a-b` one session folder, so the folder alone does not say whose a
-- transcript is, and one whose header names no folder is nobody's. A pane
-- whose session is older than the folder's 20 newest stays unknown.
function cache.newest_for(list: { Listed }?, cwd: string, canon: (string) -> string): string?
	if list == nil then return nil end
	local want = canon(cwd)
	for _, t in list do
		if t.cwd ~= nil and canon(t.cwd) == want then return t.path end
	end
	return nil
end

-- The transcript of each omp pane that Tern names none for (`exact`: pane to
-- path, for every pane Tern names one for, `panes` or not). `panes` lists every
-- omp pane the windows reported with its directory; `newest(cwd)` is the
-- newest transcript path of that directory, or nil. An unlinked pane gets
-- that path ("cwd") only when it is the one unlinked pane of its directory and
-- the path is not another pane's exact transcript; otherwise the match is
-- "ambiguous" and its cache state is unknown. A directory is the folder, not
-- its spelling (on macOS `/private/tmp/app` is `/tmp/app`, as
-- `newest_for` matches it). A directory with no transcript gives no entry.
function cache.fallback(
	panes: { { pane: number, cwd: string } },
	exact: { [number]: string },
	newest: (cwd: string) -> string?,
	canon: (string) -> string
): { [number]: { via: string, path: string? } }
	local unlinked: { [string]: number } = {}
	-- Every exact path is some pane's: also one of a pane `panes` leaves out (a
	-- parked omp, which no window reports, that Tern still links exactly).
	local taken: { [string]: boolean } = {}
	for _, path in exact do
		taken[canon(path)] = true
	end
	for _, row in panes do
		if exact[row.pane] == nil then
			local dir = canon(row.cwd)
			unlinked[dir] = (unlinked[dir] or 0) + 1
		end
	end
	local out: { [number]: { via: string, path: string? } } = {}
	for _, row in panes do
		if exact[row.pane] == nil then
			local path = newest(row.cwd)
			if path ~= nil then
				if unlinked[canon(row.cwd)] == 1 and not taken[canon(path)] then
					out[row.pane] = { via = "cwd", path = path }
				else
					out[row.pane] = { via = "ambiguous" }
				end
			end
		end
	end
	return out
end

return cache
