--!strict
-- One way into omp's compaction (user, 2026-12-12: "consider our other
-- compaction screens for a holistic approach"; design A of the compaction
-- prototype, 2026-12-13: "A for both. ship it"). One sheet for two moments:
--   Compact context      the card's menu ("Compact context…") or a tap on
--                        the context line of a warm card: what runs now.
--   Before your message  a tap on the context line of a cold card, or a send
--                        Simul holds to ask (lib/v_cold.luau V.hold): what
--                        runs before the next send. omp 19.5 compacts a cold
--                        agent itself before a person's send (its idle
--                        order's cold step, the message as the query), so the
--                        default is omp's own method; a pick changes it for
--                        that send (lib/v_cold.luau `cold-pick` and `run_choice`). After
--                        omp's idle summary: keep it, the full context, or
--                        snapcompact (V.hold's plan).
-- The methods sit in groups by what they need: Uses your message
-- (Spotlight, Smolscan), No model call (Snapcompact, Shake), Summarise. Each
-- row says what it keeps, what it costs and the context after it. Summarise
-- is one row (user, 2026-12-13: "combine them into one summary"): Simul
-- picks `/compact remote` or `/handoff` from the facts (`summary_route`).
-- The reply field's text, when there is some, goes with a summary as its
-- focus.
--
-- A bottom drawer on a phone (≤ 60 columns or ≤ 22 rows); above the open
-- card's context line elsewhere, or in the middle for the long list before
-- a send. Tern's modal backdrop takes a tap outside it, so that tap only
-- closes it (user, 2026-12-12).
--
-- Numbers: the cold choices' estimates where they exist (Cold.prices: shake
-- keeps 92%, snapcompact 50%, a summary 12%, a handoff 6%), on the model's
-- catalogue rates. A warm cache reads at the cache-read rate; omp's local
-- summary sends the transcript as new text, at the input rate. A summary's
-- own output is at most SUMMARY tokens. Smolscan, Spotlight and a manual
-- Shake aim at omp's 64K target (`compaction.spotlightTargetTokens`); under
-- it Spotlight and Smolscan have nothing to do and Shake drops only unused
-- output. Smolscan's call reads the context on the smol role's model;
-- Spotlight's service has no price here. After omp's summary, Snapcompact
-- images the summarised turns again, so the context can grow (user,
-- 2026-12-13, a 50K context after a remote summary of 349K: "these dont seem
-- like the right options"; snapcompact took it to 105K). Under the target
-- nothing is recommended.
--
-- State: `sheet` per roster ui (the pane and the moment). Not saved.
local C = require("./contracts")
local Cold = require("./cold")
local Commands = require("./commands")
local Idle = require("./idle")
local Menus = require("./menus")
local ModelRole = require("./model_role")
local Reply = require("./reply")
local U = require("./ui")
local VCold = require("./v_cold")

local M = {}

-- One choice: a method (`summary`, `shake`, `snapcompact`, `smolscan`,
-- `spotlight`), `none` (send as is), or a summary's (`keep`, `full`, `snap`).
type Row = { id: string, label: string, line: string, icon: string, price: number?, after: number?,
	estimate: boolean, badge: string?, on: boolean?, off: boolean? }
type Group = { title: string?, note: string?, rows: { Row } }
-- `default`: the row a send runs with no pick; `clears`: a pick of it clears
-- the pick (omp's own step), else it is a pick like any other (a plan after
-- omp's idle summary).
type View = { mode: string, title: string, status: { string }, groups: { Group }, default: string?, clears: boolean?, pane: number }

local NAME: { [string]: string } = {
	summary = "Summary", shake = "Shake", snapcompact = "Snapcompact", smolscan = "Smolscan", spotlight = "Spotlight",
	none = "Send as is", keep = "Keep the summary", full = "Full context", snap = "Snapcompact",
}
local LINE: { [string]: string } = {
	shake = "Moves big tool output to files it can read back", snapcompact = "Keeps all old turns, as images",
	smolscan = "Keeps the turns your message needs", spotlight = "Keeps what matches your message",
	none = "Sends the whole context", keep = "Sends with omp's summary", full = "Restores the full context first",
	snap = "Restores it, then keeps old turns as images",
}
-- The compaction methods that leave a summary in place of the turns
-- (FEED.md `compaction.method`). omp's snapcompact images that summary's
-- turns again (its standing summary is replaced, omp 19.5.1
-- session-maintenance.ts `#projectPreSnapcompactContextTokens`).
local SUMMARISED: { [string]: boolean } = { remote = true, soft = true, handoff = true }
local ICON: { [string]: string } = {
	summary = "file", shake = "eraser", snapcompact = "shrink", smolscan = "funnel", spotlight = "search",
	none = "send", keep = "note", full = "revert", snap = "shrink",
}
-- What runs now. omp's `/compact remote` falls back to its local summary
-- itself (omp registry.ts: remote's manual order is remote, soft);
-- `summary_route` can make it a `/handoff`.
local CMD: { [string]: string } = { summary = "compact remote", shake = "compact shake", snapcompact = "compact snapcompact" }
local SHARE: { [string]: number } = { summary = 0.12, handoff = 0.06, shake = 0.92, snapcompact = 0.5 }
local TARGET = 64000
local SUMMARY = 6000

local states: { [any]: { sheet: { pane: number, mode: string }? } } = setmetatable({}, { __mode = "k" }) :: any
local function state(ui: any): { sheet: { pane: number, mode: string }? }
	if states[ui] == nil then states[ui] = {} end
	return states[ui]
end

local function get(key: string): any
	if tern == nil then return nil end
	local ok, value = pcall(tern.kv.get, key)
	return if ok then value else nil
end

local function data(ctx: any): any
	if ctx.compact == nil then
		ctx.compact = { settings = Cold.settings(get(Cold.SETTINGS_KEY)), catalog = get(Cold.CATALOG_KEY), roles = get("model_roles"), order = ModelRole.order(get("model_cycle")) }
	end
	return ctx.compact
end

local function draft_text(ui: any, pane: number): string
	local draft = ui.drafts[tostring(pane)]
	return if draft ~= nil then Reply.typed(draft) else ""
end

-- The reply field's text as a summary's focus: none on a dialog (the field
-- answers it), while a send is in flight, or with an image in the field.
local function focus_of(ui: any, agent: any): string
	if agent.state == "waiting_input" or require("./after_dialog").waits(agent, "cmd") then return "" end
	local draft = ui.drafts[tostring(agent.pane)]
	if draft == nil or Reply.in_flight(draft) or (draft.buf.images ~= nil and #draft.buf.images > 0) then return "" end
	return Reply.typed(draft)
end

local function agent_of(list: any, pane: number?): any
	for _, agent in if list ~= nil and pane ~= nil then list.agents else {} do
		if agent.pane == pane then return agent end
	end
	return nil
end

local function model_of(d: any, key: string?): any
	local models = if type(d.catalog) == "table" and type(d.catalog.models) == "table" then d.catalog.models else {}
	local m = if key ~= nil then models[key] else nil
	return if type(m) == "table" and type(m.cost) == "table" and m.cost.input > 0 then m else nil
end

local function rate(m: any, tokens: number): any
	return if m.long ~= nil and tokens > m.long.inputThreshold then m.long else m.cost
end

-- What a card knows of its context, cache and omp's idle plan.
-- `sized`: the feed gave the context's size (else `tokens` is 0 and the
-- sheet shows no size); `focus`: the reply field's text a summary takes.
-- `standing`: omp's summary the context stands on (SUMMARISED), with both
-- sizes; `under`: the context is at or under omp's 64K target.
export type Facts = { agent: any, tokens: number, sized: boolean, window: number?, warm: boolean, cold: boolean, left: number?, key: string, model: any?,
	ttl: number?, cf: Cold.Facts?, plan: { string }, omp_runs: boolean, server: boolean, draft: string, focus: string, d: any,
	standing: Cold.Compaction?, under: boolean }

local function facts(ctx: any, agent: any): Facts?
	if agent == nil or agent.omp == nil then return nil end
	local d, now = data(ctx), ctx.now
	local key = Cold.model_key(agent.model_key) or ""
	-- The feed's count, else the meter's share of the window (as Cold.facts
	-- reads it), on a window of 1M when none is known.
	local known = model_of(d, key)
	local window = agent.context_window or (if known ~= nil then known.window else nil) or 1e6
	local sized: number? = if type(agent.context_tokens) == "number" then agent.context_tokens
		elseif type(agent.context) == "number" then agent.context * window else nil
	local tokens: number = sized or 0
	local cache = agent.cache
	local cold = Cold.cold(agent, now)
	local deadline = if type(cache) == "table" then cache.deadline else nil
	local warm = not cold and type(deadline) == "number" and deadline > now
	local codex = string.match(key, "^openai%-codex/") ~= nil
	local roles = ModelRole.session_roles(if type(d.roles) == "table" then d.roles else nil, agent.role_overrides)
	local cf = if cold then Cold.facts(agent, now, d.catalog, roles, d.settings, d.order) else nil
	-- omp's cold step: its own plan for this agent (C.Agent.cold_plan), else
	-- (an older feed) the window's idle order's methods that need no warm
	-- cache and that the model can run (lib/idle.luau).
	local plan: { string } = {}
	local omp_runs: boolean
	if agent.cold_plan ~= nil then
		plan = agent.cold_plan
		omp_runs = #plan > 0
	else
		local idle = if ctx.list ~= nil and ctx.list.facts ~= nil then ctx.list.facts.idle else nil
		local steps = if idle ~= nil then Idle.steps(idle) else nil
		for _, id in if steps ~= nil then steps.cold else {} do
			if (id ~= "snapcompact" or agent.model_images ~= false) and (id ~= "spotlight" or agent.spotlight ~= false) then table.insert(plan, id) end
		end
		omp_runs = idle ~= nil and idle.enabled and idle.threshold > 0 and tokens >= idle.threshold and not codex and #plan > 0
	end
	-- Server compaction: omp's own answer for the session's model (FEED.md
	-- `idle_compaction.plan.server`), else the providers that have it.
	local provider = string.match(key, "^[^/]+") or ""
	local server = if type(agent.compact_server) == "boolean" then agent.compact_server
		else provider == "anthropic" or provider == "openai" or codex
	local ui = ctx.ui_root or ctx.ui
	local c = Cold.compaction(agent.compaction)
	local standing = if c ~= nil and c.method ~= nil and SUMMARISED[c.method] and c.before ~= nil and c.after ~= nil then c else nil
	return {
		agent = agent, tokens = tokens, sized = sized ~= nil, window = window, warm = warm, cold = cold,
		left = if warm then (deadline :: number) - now else nil, key = key, model = known, ttl = if type(cache) == "table" then cache.ttl else nil,
		cf = cf, plan = plan, omp_runs = omp_runs, server = server, draft = draft_text(ui, agent.pane), focus = focus_of(ui, agent), d = d,
		standing = standing, under = sized ~= nil and tokens <= TARGET,
	}
end

-- What the next send meets: a cold card that omp compacts first, that
-- carries omp's idle summary, or whose send passes the cold warning.
local function sends_cold(f: Facts): boolean
	local cf = f.cf
	if cf == nil or f.agent.state == "working" then return false end
	return f.omp_runs or cf.summary ~= nil or Cold.warns(cf, f.d.settings)
end

-- The one Summary row: Simul picks omp's command from the facts.
--   working       /handoff: it runs beside the turn; a summary waits for it
--   server        /compact remote: the provider reads the cached context
--   warm, none    /handoff: it reads the cached context, where omp's local
--                 summary would send the transcript as new text
--   cold, none    /compact remote, which omp turns into its local summary
local function summary_route(f: Facts): string
	if f.agent.state == "working" then return "handoff" end
	if f.server then return "remote" end
	return if f.warm then "handoff" else "remote"
end

local function summary_line(f: Facts, route: string): string
	if route == "handoff" then
		return if f.agent.state == "working" then "The agent writes its own brief without stopping" else "The agent writes its own brief"
	end
	return if f.server then "The provider summarises it" else "Your model summarises the transcript"
end

local function row(id: string, price: number?, after: number?, estimate: boolean): Row
	return { id = id, label = NAME[id], line = LINE[id] or "", icon = ICON[id], price = price, after = after, estimate = estimate }
end

-- Snapcompact: half the context, or after omp's summary half of what the
-- summary replaced and the turns since (it images them all); the row moves
-- to "More detail" when that is larger than now. nil after: no size known.
local function snap_row(f: Facts): (Row, boolean)
	local c = f.standing
	local n: number? = if c ~= nil then ((c.before :: number) + math.max(0, f.tokens - (c.after :: number))) * SHARE.snapcompact
		elseif f.sized then f.tokens * SHARE.snapcompact else nil
	local r = row("snapcompact", 0, n, true)
	if c ~= nil then r.line = "Brings back the summarised turns, as images" end
	if n ~= nil and f.window ~= nil and n > f.window then r.off = true end
	return r, c ~= nil and f.sized and n ~= nil and n > f.tokens
end

-- Shake: under omp's target it stops after the output it marks unused.
local function shake_row(f: Facts, price: number?): Row
	if f.under then
		local r = row("shake", price, f.tokens, true)
		r.line = "Under omp's 64K target: drops only unused output"
		return r
	end
	return row("shake", price, if f.sized then f.tokens * SHARE.shake else nil, true)
end

-- The status lines every view shares after the first: omp's summary, the target.
local function context_notes(f: Facts, status: { string })
	local c = f.standing
	if c ~= nil then table.insert(status, "omp summarised it: " .. Cold.short(c.before) .. " → " .. Cold.short(c.after)) end
	if f.under then table.insert(status, "Already under omp's 64K target: little to gain") end
end

local function age(s: number): string
	return if s >= 3600 then string.format("%dh %02dm", s // 3600, (s % 3600) // 60) else tostring(math.max(1, s // 60)) .. "m"
end

local function clip(text: string, n: number): string
	local flat = string.gsub(text, "%s+", " ")
	if (utf8.len(flat) or 0) <= n then return flat end
	return string.sub(flat, 1, (utf8.offset(flat, n) or (n + 1)) - 1) .. "…"
end

-- Compact context: what runs at once.
local function now_view(f: Facts, pane: number): View
	-- No size known: no prices and no size after.
	local m, tokens = if f.sized then f.model else nil, f.tokens
	local cached = if m == nil then nil
		elseif f.warm then tokens * rate(m, tokens).cacheRead / 1e6
		else tokens * (Cold.miss(m, f.key, tokens, f.ttl) or 0)
	local full = if m ~= nil then tokens * rate(m, tokens).input / 1e6 else nil
	local route = summary_route(f)
	local function size(share: number): number? return if f.sized then tokens * share else nil end
	local summary = row("summary", nil, size(if route == "handoff" then SHARE.handoff else SHARE.summary), true)
	local read = if route == "remote" and not f.server then full else cached
	summary.price = if read ~= nil and m ~= nil then read + math.min(summary.after :: number, SUMMARY) * rate(m, tokens).output / 1e6 else nil
	summary.line = summary_line(f, route)
	local trim: { Row } = { shake_row(f, 0) }
	local more: { Row } = {}
	if f.agent.model_images ~= false then
		local snap, grows = snap_row(f)
		if grows then table.insert(more, snap) else table.insert(trim, 1, snap) end
	end
	-- A warm cache or a working agent: the summary; a cold cache needs no
	-- model call. Nothing under omp's target, where no method gains much.
	local rec = if f.under then nil elseif f.agent.state == "working" or f.warm then summary
		elseif not trim[1].off then trim[1] else nil
	if rec ~= nil then rec.badge = "Recommended" end
	local status = { (if f.sized then Cold.short(tokens) .. (if f.window ~= nil then " of " .. Cold.short(f.window) else "") else "Context size unknown")
		.. (if f.warm then " · cache warm, " .. age(f.left :: number) .. " left" elseif f.cold then " · cache cold" else "") }
	context_notes(f, status)
	local cache = f.agent.cache
	if type(cache) == "table" and cache.compacts_at ~= nil and cache.deadline ~= nil then
		table.insert(status, "omp runs " .. (if cache.compacts_with ~= nil then Commands.method_label(cache.compacts_with) else "its idle compaction")
			.. " itself at " .. age(cache.deadline - cache.compacts_at) .. " left")
	end
	if require("./after_dialog").waits(f.agent, "cmd") then table.insert(status, "Runs after you answer the question") end
	if f.focus ~= "" then table.insert(status, "Focus for a summary: “" .. clip(f.focus, 48) .. "”") end
	local groups: { Group } = {
		{ title = "Summarise", note = if f.warm then "reads the cached context" elseif f.sized then "reads " .. Cold.short(tokens) .. " at full price" else "reads the context at full price", rows = { summary } },
		{ title = "No model call", rows = trim },
	}
	if #more > 0 then table.insert(groups, { title = "More detail", note = "the context grows", rows = more }) end
	return { mode = "now", pane = pane, title = "Compact context", status = status, groups = groups }
end

local function way_of(cf: Cold.Facts, id: string): any
	for _, way in cf.here.ways do if way.id == id then return way end end
	return nil
end

-- Before your message: what runs before the next send of a cold card.
local function send_view(f: Facts, pane: number, choice: string?, held: string?): View
	local cf = f.cf :: Cold.Facts
	local groups: { Group } = {}
	local default: string
	local status: { string }
	if cf.summary ~= nil then
		local summary = cf.summary :: Cold.Compaction
		-- A held send's own recommendation (the judge's verdict), else the rule's.
		default = held or (Cold.decide_warm(cf, f.draft, nil) or Cold.decide(summary, f.draft, nil)).rule
		local rows: { Row } = { row("keep", cf.here.price, cf.tokens, false) }
		local full, snap = way_of(cf, "full"), way_of(cf, "snap")
		if full ~= nil then
			local r = row("full", full.price, full.after, false)
			if full.cached then r.label, r.line = "Full context (cached)", "Restores the full context at the cache-read price" end
			r.off = full.off
			table.insert(rows, r)
		end
		if snap ~= nil then
			local r = row("snap", snap.price, snap.after, true)
			-- Too large for the window, unless it is the held send's
			-- recommendation, which ⏎ takes anyway.
			r.off = snap.off and default ~= "snap"
			table.insert(rows, r)
		end
		table.insert(groups, { rows = rows })
		status = { "omp's summary " .. Cold.short(summary.before) .. " → " .. Cold.short(summary.after)
			.. (if cf.undo ~= nil then " · full context cached " .. age(math.max(60, (cf.undo :: number) - os.time())) else "") }
	else
		local m, tokens, as_is = f.model, f.tokens, cf.here.price
		local function next_send(n: number): number?
			return if m ~= nil then n * (Cold.miss(m, f.key, n, f.ttl) or 0) else nil
		end
		local function from(id: string, way: string): Row
			local w = way_of(cf, way)
			return row(id, if w ~= nil then w.price else nil, if w ~= nil then w.after else tokens * (SHARE[id] or 1), true)
		end
		default = if f.omp_runs then f.plan[1] else "none"
		local after = math.min(tokens, TARGET)
		local smol_model = model_of(f.d, Cold.model_key(if type(f.d.roles) == "table" then f.d.roles.smol else nil))
		local smol_call = if smol_model ~= nil then tokens * rate(smol_model, tokens).input / 1e6 else nil
		local message: { Row } = {}
		if f.agent.spotlight ~= false then table.insert(message, row("spotlight", next_send(after), after, true)) end
		table.insert(message, row("smolscan", if smol_call ~= nil and next_send(after) ~= nil then smol_call + (next_send(after) :: number) else nil, after, true))
		-- Under omp's target they have nothing to do (omp's own step still
		-- runs when it is the default).
		for _, r in message do
			if f.under and r.id ~= default then r.off, r.line = true, "Already under its 64K target" end
		end
		local trim: { Row } = { shake_row(f, nil) }
		trim[1].price = next_send(trim[1].after :: number)
		local more: { Row } = {}
		if f.agent.model_images ~= false then
			local snap, grows = snap_row(f)
			snap.price = if snap.after ~= nil then next_send(snap.after :: number) else nil
			if snap.off and snap.id == default then snap.off = nil end
			if grows then table.insert(more, snap) else table.insert(trim, 1, snap) end
		end
		-- A cold idle card: never a handoff (summary_route).
		local summary = from("summary", "compact")
		summary.line = summary_line(f, summary_route(f))
		table.insert(groups, { title = "Uses your message", note = "keeps what it needs", rows = message })
		table.insert(groups, { title = "No model call", rows = trim })
		table.insert(groups, { title = "Summarise", note = "reads " .. Cold.short(tokens) .. " at full price", rows = { summary } })
		if #more > 0 then table.insert(groups, { title = "More detail", note = "the context grows", rows = more }) end
		local none = row("none", as_is, tokens, false)
		if f.omp_runs then none.line = "Skips omp's compaction for this send" end
		table.insert(groups, { rows = { none } })
		status = { Cold.short(tokens) .. " · cache cold · as is " .. (if as_is ~= nil then "≈" .. Cold.money(as_is) else Cold.short(tokens) .. " tokens") }
		context_notes(f, status)
	end
	local picked = choice or default
	for _, g in groups do
		for _, r in g.rows do
			if r.id == default then
				r.badge = if cf.summary ~= nil then "Recommended" elseif f.omp_runs then "omp default" else nil
			end
			if r.id == picked then r.on = true end
		end
	end
	return { mode = "send", pane = pane, title = "Before your message", status = status, groups = groups, default = default, clears = cf.summary == nil }
end

local function view_of(ctx: any, agent: any, mode: string): View?
	local f = facts(ctx, agent)
	if f == nil then return nil end
	if mode == "auto" then mode = if sends_cold(f) then "send" else "now" end
	if mode == "send" then
		if f.cf == nil then return nil end
		local ui = ctx.ui_root or ctx.ui
		return send_view(f, agent.pane, VCold.choice(ui, agent.pane), VCold.recommended(ui, agent.pane))
	end
	return now_view(f, agent.pane)
end

-- "≈$0.21", "$0", the service it uses, or "—" without a price.
local function cost(r: Row): string
	if r.price == nil then return if r.id == "spotlight" then "Stencil" else "—" end
	if r.price <= 0 then return "$0" end
	return (if r.estimate then "≈" else "") .. Cold.money(r.price :: number)
end

local function after(r: Row): string
	if r.after == nil then return "" end
	return (if r.estimate then "≈" else "") .. Cold.short(r.after) .. " after"
end

local function list_row(v: View, r: Row): any
	local top: { any } = { U.text("cpx-l", r.label, "l") }
	if r.badge ~= nil then table.insert(top, U.text("cpx-badge" .. (if r.badge == "omp default" then " is-omp" else ""), r.badge, "badge")) end
	local kids: { any } = {
		U.div("cpx-ic", { U.icon(r.icon) }, "ic"),
		U.div("cpx-b", { U.div("cpx-top", top, "top"), U.text("cpx-s", r.line, "s") }, "b"),
		U.div("cpx-r", { U.text("cpx-now", cost(r), "now"), U.text("cpx-after", after(r), "after") }, "r"),
	}
	if v.mode == "send" then
		table.insert(kids, U.div("cpx-tick", if r.on then { U.icon("check") } else {}, "tick"))
	end
	-- Now, a row runs; before a send, a row is the pick (lib/v_cold.luau `cold-pick`).
	local act = if v.mode == "now" then "compact-go=" .. v.pane .. ":" .. r.id
		else "compact-pick=" .. v.pane .. ":" .. (if v.clears and r.id == v.default then "default" else r.id)
	return U.el("button", { key = "r-" .. r.id, class = "cpx-row" .. (if r.on then " is-on" else "") .. (if r.off then " is-off" else ""),
		disabled = r.off, actions = if r.off then nil else { click = act } }, kids)
end

local function body(v: View): { any }
	local out: { any } = {
		U.div("ar-cold-head", { U.text("ar-cold-title", v.title, "t"),
			U.el("button", { key = "close", class = "ar-cold-x", title = "Close", actions = { click = "compact-close=" .. v.pane } }, { U.icon("x") }) }, "head"),
	}
	local lines: { any } = {}
	for i, s in v.status do table.insert(lines, U.text("cpx-status-t" .. (if i > 1 then " is-sub" else ""), s, "s" .. i)) end
	table.insert(out, U.div("cpx-status", lines, "status"))
	local groups: { any } = {}
	for i, g in v.groups do
		local rows: { any } = {}
		for _, r in g.rows do table.insert(rows, list_row(v, r)) end
		local kids: { any } = {}
		if g.title ~= nil then
			table.insert(kids, U.div("cpx-gh", { U.text("cpx-gt", g.title, "t"), U.text("cpx-gn", g.note or "", "n") }, "gh"))
		end
		table.insert(kids, U.div("cpx-rows", rows, "rows"))
		table.insert(groups, U.div("cpx-group", kids, "g" .. i))
	end
	table.insert(out, U.div("cpx-scroll", groups, "scroll"))
	return out
end

-- The sheet in the roster's layer, or nil. `open`: the open card's agent,
-- `path` its node path. A send that Simul holds to ask (V.popped) opens it
-- before your message. Nil also clears a sheet whose agent has gone.
function M.layer(ctx: any, open: any, path: string?): any?
	local ui = ctx.ui_root or ctx.ui
	local s = state(ui)
	local sheet = s.sheet
	if sheet == nil and open ~= nil and VCold.popped(ui, open.pane) then sheet = { pane = open.pane, mode = "send" } end
	if sheet == nil then return nil end
	local agent = agent_of(ctx.list, sheet.pane)
	local v = if agent ~= nil and Menus.takes_compact(agent) then view_of(ctx, agent, sheet.mode) else nil
	if v == nil then
		s.sheet = nil
		return nil
	end
	local touch = (ui.settings_cols or 100) <= 60 or (ui.settings_rows or 40) <= 22
	local props: any = { key = "compactsheet", role = "ar.coldpop", size = "md", head = "", modal = true, actions = { outside = "compact-close=" .. sheet.pane } }
	if touch then props.side = "bottom"
	-- The long list before a send goes in the middle, where it has the height.
	elseif path ~= nil and open ~= nil and open.pane == sheet.pane and #v.groups < 3 then
		props.anchor = { node = require("./ask_bubble").ctx_path(path, sheet.pane), side = "above" }
	else props.anchor = "center" end
	return U.node("col", nil, { U.div("ar-cold-layer", { U.node("overlay", props, { U.div("ar-cold-pop cpx-pop", body(v), "pop") }) }, "scrim") })
end

local function find(nodes: { any }, key: string): number?
	for i, node in nodes do if type(node) == "table" and node.p ~= nil and node.p.key == key then return i end end
	return nil
end

-- The open card's way in: a tap on the right of its context line (where
-- its note is) opens the sheet for the moment it is in.
function M.decorate(_ctx: any, agent: any, out: { any })
	if not Menus.takes_compact(agent) then return end
	local at = find(out, "ctx")
	if at == nil then return end
	local hit = U.el("button", { key = "hit", class = "ar-cold-hit", title = "Compaction", actions = { click = "compact-open=" .. agent.pane .. ":auto" } })
	table.insert(out, at + 1, U.div("ar-cold-anchor", { hit }, "cold"))
end

-- The context line of a cold card names what runs before the send: omp's
-- method, your pick, or the plan after omp's idle summary.
function M.line(ctx: any, agent: any, node: any): any
	local f = facts(ctx, agent)
	if f == nil or not sends_cold(f) or (f.cf :: Cold.Facts).summary ~= nil then return node end
	local id = VCold.choice(ctx.ui_root or ctx.ui, agent.pane) or (if f.omp_runs then f.plan[1] else nil)
	if id == nil then return node end
	local name = NAME[id] or id
	node.p.role = (string.gsub(node.p.role or "ar.context", "%.model", ""))
	node.p.total = "before send: " .. string.lower(name)
	if string.sub(node.p.title or "", 1, 6) ~= "Cold ·" then node.p.title = "Cold · before send: " .. name end
	node.p.actions = { click = "compact-open=" .. tostring(agent.pane) .. ":auto" }
	return node
end

-- `compact-open=<pane>:<now|auto>`, `compact-close=<pane>`,
-- `compact-go=<pane>:<method>` (runs now, through the roster's `cmd` or,
-- with the reply field's text as the focus, its `send`) and
-- `compact-pick=<pane>:<choice>` (before the send: lib/v_cold.luau's
-- `cold-pick`). True when the act was the sheet's.
function M.act(roster: any, act: string, value: string?, run: (string, string?) -> ()): boolean
	if act ~= "compact-open" and act ~= "compact-close" and act ~= "compact-go" and act ~= "compact-pick" then return false end
	local ui = roster.ui
	local s = state(ui)
	local pane_text, rest_text = string.match(value or "", "^(%d+):?(.*)$")
	local pane = tonumber(pane_text)
	if pane == nil then return true end
	local id: string = rest_text or ""
	local at = tostring(pane)
	if act == "compact-close" then
		s.sheet = nil
		-- A send Simul holds to ask: closing cancels it, as the old drawer did.
		if VCold.popped(ui, pane) then run("cold-pop", at) end
		return true
	end
	local agent = agent_of(roster.list, pane)
	if agent == nil then return true end
	s.sheet = nil
	if act == "compact-open" then
		s.sheet = { pane = pane, mode = if id == "" then "auto" else id }
	elseif act == "compact-go" then
		local cmd: string? = CMD[id]
		local f = if id == "summary" then facts({ ui = ui, list = roster.list, now = os.time() }, agent) else nil
		if f ~= nil and summary_route(f) == "handoff" then cmd = "handoff" end
		if cmd == nil then return true end
		local typed = if f ~= nil then f.focus else ""
		if typed ~= "" then
			-- The field's text goes with it as the focus.
			Reply.replace(Reply.draft(ui, agent, os.time()), "/" .. cmd .. " " .. typed)
			run("send", at)
		else
			run("cmd", at .. ":" .. cmd)
		end
	else
		run("cold-pick", at .. ":" .. id)
	end
	return true
end

-- Esc closes the sheet (and a send held to ask). True when it did.
function M.key(roster: any, key: any, run: (string, string?) -> ()): boolean
	if type(key) ~= "table" or key.name ~= "escape" then return false end
	local ui = roster.ui
	local s = state(ui)
	local pane = if s.sheet ~= nil then s.sheet.pane else C.open_pane(ui)
	if s.sheet == nil and (pane == nil or not VCold.popped(ui, pane)) then return false end
	return M.act(roster, "compact-close", tostring(pane), run)
end

return M
