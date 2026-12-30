--!strict
-- The quota rings: how much of each provider's allowance is left. A tap on the
-- left end of the open card's context line opens the row above that line
-- (user, 2026-12-29, design A of the quota-rings prototype).
--
-- One source at a time, read only on a tap: the quota file when another tool
-- keeps it fresh (docs/reference/quota-file.md), else `omp usage`. Two sources
-- side by side could show one provider twice, with different windows. omp keeps
-- its own answers for five minutes, so a tap seldom reaches a provider.
local U = require("./ui")
local require = require("./once")(function(path: string): any return (require(path)) end)

local Quota = {}

Quota.FRESH_S = 15 * 60
Quota.FILE_MAX = 64 * 1024
Quota.MAX_RINGS = 24
local TIMEOUT_MS = 30000
local AVAILABLE_S = 30
-- Percent left from which a ring is green, and from which it is amber.
local GOOD, WARN = 40, 15

-- `provider`: omp's provider id, which names the logo and the agents it is for.
export type Ring = {
	id: string, name: string, provider: string?, icon: string?, left: number, time_left: number?,
	window: string?, resets_at: number?, tone: string, at: number, stale: boolean?,
}
type Open = { pane: number, pick: string?, rerender: () -> () }

-- Tern's API (none in tests that do not set it) and the fixture's answer of
-- `omp usage --json`, which stands in for omp.
local api: any, canned: (() -> any)? = nil, nil
local open: { [any]: Open } = setmetatable({}, { __mode = "k" }) :: any
-- `filed`: the rings came from the quota file.
local known = { rings = nil :: { Ring }?, filed = false, busy = false, failed = nil :: string?, checked = -math.huge, available = false }

function Quota.use(tern_api: any, fixture: (() -> any)?)
	api, canned = tern_api, fixture
	known = { rings = nil, filed = false, busy = false, failed = nil, checked = -math.huge, available = false }
end

-- Reading the sources ----------------------------------------------------------------------

local function finite(x: any): number?
	return if type(x) == "number" and x == x and math.abs(x) ~= math.huge then x else nil
end

local function word(x: any, max: number): string?
	return if type(x) == "string" and x ~= "" and #x <= max and string.find(x, "%c") == nil then x else nil
end

local function tone_of(left: number): string
	return if left >= GOOD then "success" elseif left >= WARN then "warning" else "error"
end

local TONES = { good = "success", warn = "warning", bad = "error" }

-- The rings of a decoded quota file, or nil and why it is not used.
function Quota.from_file(doc: any, now: number): ({ Ring }?, string?)
	if type(doc) ~= "table" or doc.simul_quota ~= 1 or type(doc.providers) ~= "table" then return nil, "not a quota file" end
	local at = finite(doc.at)
	if at == nil or at > now + 60 or now - at > Quota.FRESH_S then return nil, "old" end
	local out: { Ring }, seen: { [string]: boolean } = {}, {}
	for _, row in ipairs(doc.providers) do
		if type(row) ~= "table" or #out == Quota.MAX_RINGS then continue end
		local id, name, left = word(row.id, 64), word(row.name, 40), finite(row.left)
		if id == nil or name == nil or left == nil or seen[id] then continue end
		seen[id] = true
		left = math.clamp(left, 0, 100)
		local time_left = finite(row.time_left)
		table.insert(out, {
			id = id, name = name, provider = word(row.provider, 64), icon = word(row.icon, 64), left = left,
			time_left = if time_left ~= nil then math.clamp(time_left, 0, 100) else nil,
			window = word(row.window, 40), resets_at = finite(row.resets_at),
			tone = TONES[row.tone] or tone_of(left), at = at, stale = row.stale == true,
		})
	end
	if #out == 0 then return nil, "no provider" end
	return out, nil
end

local NAMES: { [string]: string } = {
	anthropic = "Claude", ["openai-codex"] = "Codex", commandcode = "Command Code", ["github-copilot"] = "GitHub Copilot",
	["google-ai-ultra"] = "Google AI Ultra", ["xai-oauth"] = "Grok", zai = "Z.ai", ["minimax-code"] = "MiniMax",
	["opencode-go"] = "OpenCode", ["litellm"] = "LiteLLM", ["kimi-code"] = "Kimi",
}

local function name_of(provider: string): string
	return NAMES[provider] or (string.gsub(string.gsub(provider, "[-_]+", " "), "%f[%w]%l", string.upper))
end

local function window_name(window: any): string?
	local ms = finite(window.durationMs)
	if ms ~= nil then
		local hours = ms / 3600000
		if hours == 168 then return "Weekly" end
		if hours == 24 then return "Daily" end
		if hours >= 672 and hours <= 744 then return "Monthly" end
		if hours < 24 and hours >= 1 and hours % 1 == 0 then return string.format("%d-hour", hours) end
	end
	return word(window.label, 40)
end

-- The share of a limit that is used, by the rules of omp's own usage views.
local function used_of(amount: any): number?
	if type(amount) ~= "table" then return nil end
	local used, limit, rest = finite(amount.used), finite(amount.limit), finite(amount.remainingFraction)
	return finite(amount.usedFraction)
		or (if used ~= nil and limit ~= nil and limit > 0 then used / limit
			elseif used ~= nil and amount.unit == "percent" then used / 100
			elseif rest ~= nil then 1 - rest
			else nil)
end

type Account = { left: number, rank: number, time: number?, resets_at: number?, window: string?, at: number }

-- What one account has left: the window with the least left. A limit of one
-- model or tier says nothing about the others, and a balance has no window:
-- each counts only where the account has no better.
local function account_of(report: any, now: number): Account?
	local best: Account? = nil
	for _, limit in ipairs(report.limits) do
		local used = if type(limit) == "table" then used_of(limit.amount) else nil
		if used == nil then continue end
		local window: any = if type(limit.window) == "table" then limit.window else nil
		local scope: any = if type(limit.scope) == "table" then limit.scope else {}
		local rank = (if scope.tier ~= nil or scope.modelId ~= nil then 2 else 0) + (if window == nil then 1 else 0)
		local left = math.clamp(1 - used, 0, 1) * 100
		local resets, length = nil :: number?, nil :: number?
		if window ~= nil then resets, length = finite(window.resetsAt), finite(window.durationMs) end
		if resets ~= nil then resets /= 1000 end
		if best == nil or rank < best.rank or (rank == best.rank and (left < best.left
			or (left == best.left and (resets or 0) > (best.resets_at or 0)))) then
			best = { left = left, rank = rank, resets_at = resets, at = (finite(report.fetchedAt) or 0) / 1000,
				window = if window ~= nil then window_name(window) else nil,
				time = if resets ~= nil and length ~= nil and length > 0 then math.clamp((resets - now) / (length / 1000), 0, 1) * 100 else nil }
		end
	end
	return best
end

-- The rings of `omp usage --json`, one for a provider. Its accounts share the
-- ring: the mean of what they have left, with the window and the reset of the
-- one with the least. The mark is their mean too, and only over equal windows.
function Quota.from_omp(doc: any, now: number): { Ring }?
	if type(doc) ~= "table" or type(doc.reports) ~= "table" then return nil end
	local providers: { [string]: { Account } } = {}
	for _, report in ipairs(doc.reports) do
		local provider = if type(report) == "table" then word(report.provider, 64) else nil
		if provider == nil or type(report.limits) ~= "table" then continue end
		local account = account_of(report, now)
		if account == nil then continue end
		local accounts = providers[provider] or {}
		providers[provider] = accounts
		table.insert(accounts, account)
	end
	local out: { Ring } = {}
	for provider, accounts in providers do
		local least, left, time, at = accounts[1], 0, 0 :: number?, math.huge
		for _, account in accounts do
			if account.left < least.left then least = account end
			left += account.left
			at = math.min(at, account.at)
			time = if time ~= nil and account.time ~= nil and account.window == accounts[1].window then time + account.time / #accounts else nil
		end
		-- Without the float's last digits, or a mean of exactly 40 is not green.
		left = math.round(left / #accounts * 1e6) / 1e6
		table.insert(out, { id = provider, name = name_of(provider), provider = provider, left = left, time_left = time,
			window = least.window, resets_at = least.resets_at, tone = tone_of(left), at = at })
	end
	table.sort(out, function(a, b) return if a.name == b.name then a.id < b.id else a.name < b.name end)
	while #out > Quota.MAX_RINGS do table.remove(out) end
	return out
end

-- `$XDG_STATE_HOME/simul/quota.json`, else `~/.local/state/simul/quota.json`. A
-- fixture reads only a state folder of its own, never the user's file.
local function file(): string?
	if api.runtime.os == "windows" then return nil end
	local xdg, home = api.getenv("XDG_STATE_HOME"), api.getenv("HOME")
	if xdg ~= nil and xdg ~= "" then return xdg .. "/simul/quota.json" end
	return if canned == nil and home ~= nil and home ~= "" then home .. "/.local/state/simul/quota.json" else nil
end

local function omp(): string?
	return require("./model_pick").omp_bin()
end

-- After a failure the last rings stay, but not those of a file that is too old.
local function done(rings: { Ring }?, failed: string?, filed: boolean?)
	known.busy, known.failed = false, failed
	if rings ~= nil then
		known.rings, known.filed = rings, filed == true
	elseif known.filed and known.rings ~= nil and os.time() - known.rings[1].at > Quota.FRESH_S then
		known.rings = nil
	end
	for _, at in open do pcall(at.rerender) end
end

local function decode(text: string): any
	local ok, value = pcall(api.json.decode, text)
	return if ok then value else nil
end

local function read_omp()
	if canned ~= nil then return done(Quota.from_omp(canned(), os.time()), nil) end
	local bin = omp()
	if bin == nil then return done(nil, "Cannot find omp") end
	local started = pcall(api.process.run, { bin, "usage", "--json", "--redact", "--no-extensions" }, { timeout_ms = TIMEOUT_MS }, function(result: any)
		local rings = if result.status == 0 and not result.timed_out then Quota.from_omp(decode(result.stdout), os.time()) else nil
		if rings == nil then
			api.log.warn("simul: cannot read omp usage", result.status, result.timed_out, string.sub(result.stderr or "", 1, 160))
		end
		done(rings, if rings == nil then "omp gave no quota" else nil)
	end)
	if not started then done(nil, "Cannot start omp") end
end

local function read()
	if known.busy then return end
	known.busy = true
	local path = file()
	-- A child reads the file, so a stalled disk cannot hold the block.
	local started = path ~= nil and pcall(api.process.run, { "/usr/bin/head", "-c", tostring(Quota.FILE_MAX + 1), path }, { timeout_ms = 2000 }, function(result: any)
		local rings = if result.status == 0 and not result.timed_out and #result.stdout <= Quota.FILE_MAX
			then Quota.from_file(decode(result.stdout), os.time()) else nil
		if rings ~= nil then done(rings, nil, true) else read_omp() end
	end)
	if not started then read_omp() end
end

-- Without a source the context line has no tap.
local function available(): boolean
	if api == nil then return false end
	local now = os.time()
	if math.abs(now - known.checked) >= AVAILABLE_S then
		local path = file()
		known.checked = now
		known.available = canned ~= nil or omp() ~= nil or (path ~= nil and api.fs.exists(path))
	end
	return known.available
end

-- The view ---------------------------------------------------------------------------------

local PROGRAMS = { claude = "anthropic", codex = "openai-codex", copilot = "github-copilot", cursor = "cursor", ["cursor-agent"] = "cursor" }

-- omp's id of the provider that `agent` uses.
function Quota.provider(agent: any): string?
	return string.match(agent.current_model or agent.model_key or "", "^([^/]+)/") or PROGRAMS[agent.program or ""]
end

local function span(seconds: number): string
	local minutes = math.max(1, seconds // 60)
	if minutes < 60 then return string.format("%dm", minutes) end
	local hours = minutes // 60
	if hours < 24 then return string.format("%dh %dm", hours, minutes % 60) end
	return string.format("%dd %dh", hours // 24, hours % 24)
end

-- "Claude · Weekly · resets in 1d 13h", and the age of an old reading.
function Quota.said(r: Ring, now: number): string
	local parts = { r.name }
	if r.window ~= nil then table.insert(parts, r.window) end
	if r.resets_at ~= nil then
		table.insert(parts, if r.resets_at > now then "resets in " .. span(r.resets_at - now) else "reset is due")
	end
	if r.stale then
		table.insert(parts, "old reading")
	elseif now - r.at > Quota.FRESH_S then
		table.insert(parts, "read " .. span(now - r.at) .. " ago")
	end
	return table.concat(parts, " · ")
end

local function ring(r: Ring, mine: string?, pick: string?, now: number): any
	local left = math.floor(r.left + 0.5)
	local old = r.stale or now - r.at > Quota.FRESH_S
	local said = string.format("%s, %d%% left", Quota.said(r, now), left)
	return U.el("div", {
		key = r.id, title = said, actions = { click = "quota-pick=" .. r.id },
		class = "qr-ring is-" .. r.tone .. (if r.provider ~= nil and r.provider == mine then " is-mine" else "")
			.. (if pick == r.id then " is-pick" else "") .. (if old then " is-old" else ""),
		attrs = { role = "button", ["aria-label"] = said, ["aria-pressed"] = tostring(pick == r.id) },
	}, {
		U.node("meter", { key = "m", style = "ring", size = "lg", value = r.left / 100, tone = r.tone,
			marks = if r.time_left ~= nil and (r.resets_at == nil or r.resets_at > now) then { { at = r.time_left / 100, tone = "accent" } } else nil }),
		U.text("qr-n", tostring(left), "n"),
		U.node("avatar", { key = "logo", size = "xs", text = r.name, icon = "provider:" .. (r.icon or r.provider or r.id) }),
	})
end

-- The tap area over the left end of the context line. Its right end is the
-- compaction sheet's (lib/compact_sheet.luau `decorate`, called first). Both
-- are in one anchor, which the history puts under its pill (V.card there).
function Quota.decorate(agent: any, out: { any })
	if not available() then return end
	for i, node in out do
		if type(node) == "table" and node.p ~= nil and node.p.key == "ctx" then
			local hit = U.el("button", { key = "quota", class = "ar-cold-hit is-left", title = "Quota", actions = { click = "quota-open=" .. tostring(agent.pane) } })
			local anchor = out[i + 1]
			if type(anchor) == "table" and anchor.p ~= nil and anchor.p.key == "cold" then
				table.insert(anchor.c, hit)
			else
				table.insert(out, i + 1, U.div("ar-cold-anchor", { hit }, "cold"))
			end
			return
		end
	end
end

function Quota.close(ui: any)
	open[ui] = nil
end

-- The row, anchored to the context line of the card it opened from; it closes
-- when another card opens. `path`: the open card's node.
function Quota.layer(ui: any, agent: any, path: string?): any?
	local at = open[ui]
	if at == nil then return nil end
	if agent == nil or agent.pane ~= at.pane or path == nil then
		open[ui] = nil
		return nil
	end
	local now, kids = os.time(), {} :: { any }
	local rings = known.rings
	if rings ~= nil and #rings > 0 then
		local row: { any }, mine = {}, Quota.provider(agent)
		-- A quota file has an order of its own; omp's rings start with the agent's.
		for _, r in rings do
			table.insert(row, if not known.filed and r.provider == mine then 1 else #row + 1, ring(r, mine, at.pick, now))
		end
		table.insert(kids, U.div("qr-row", row, "row"))
		for _, r in rings do
			if r.id == at.pick then table.insert(kids, U.text("qr-said", Quota.said(r, now), "said")) end
		end
	elseif known.busy then
		table.insert(kids, U.div("qr-said", { U.wait_spinner("Reads the quota") }, "wait"))
	end
	if known.failed ~= nil or #kids == 0 then
		table.insert(kids, U.text("qr-said", known.failed or "No provider reports a quota", "none"))
	end
	return U.node("col", nil, { U.node("overlay", { key = "quota", role = "ar.quota", anchor = { node = path .. ".ctx", side = "above" },
		size = "sm", head = "", modal = true, actions = { outside = "quota-close" } }, kids) })
end

-- `quota-open=<pane>`, `quota-pick=<ring>` (again: puts it away) and
-- `quota-close`. True when the act was the row's.
function Quota.act(ui: any, act: string, value: string?, rerender: () -> ()): boolean
	if act == "quota-open" then
		local pane = tonumber(value)
		if pane ~= nil and available() then
			open[ui] = { pane = pane, rerender = rerender }
			read()
		end
	elseif act == "quota-pick" then
		local at = open[ui]
		if at ~= nil then at.pick = if at.pick == value then nil else value end
	elseif act == "quota-close" then
		open[ui] = nil
	else
		return false
	end
	return true
end

-- Esc closes the row. True when it did.
function Quota.key(ui: any, key: any): boolean
	if open[ui] == nil or type(key) ~= "table" or key.name ~= "escape" then return false end
	open[ui] = nil
	return true
end

return Quota
