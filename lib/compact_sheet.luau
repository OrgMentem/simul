--!strict
-- One way into omp's compaction (user, 2026-12-12: "consider our other
-- compaction screens for a holistic approach"). One sheet for two moments:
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
--
-- Its shape (user, 2026-12-13: "Simul's intent is to reduce cognitive demand
-- on the user, while keeping strong alternatives close"; of the
-- compaction-shape prototype: "go with C + B's rows. put the plot in the
-- info panel"):
--   the verdict   one sentence that says what happens and what it costs
--                 against doing nothing, at most one more, and the notes a
--                 person must see to act;
--   one button    takes the verdict's choice. A choice that already stands
--                 for the next send shows as a tick, and a cheaper way the
--                 verdict names gets the button;
--   the choices   behind "Other choices": a row each with its name, a bar
--                 and a size for the context after, and one cost, through
--                 the next send. No words: a row's title has them;
--   the ⓘ         a panel in the sheet (a callout would not fit the closed
--                 sheet): the choices as a plot of cost against the context
--                 after, and what each one keeps.
-- Summarise is one choice (user, 2026-12-13: "combine them into one
-- summary"): Simul picks `/compact remote` or `/handoff` from the facts
-- (`summary_route`). The reply field's text, when there is some, goes with a
-- summary as its focus.
--
-- Smolscan's result depends on the smol role's model (a test of four
-- sessions: 38% to 81% of the facts recalled by model, and every run ended
-- well under omp's target; dev/research/compaction-model). So the sheet
-- names that model, shows Smolscan's size and cost as ceilings ("≤"), and
-- Simul never recommends it: it carries "omp default" only when the user's
-- own idle order puts it first.
--
-- A centred card, which Tern draws on the phone as a bottom sheet
-- (lib/v_sheets.luau `Sheets.panel`). Tern's modal backdrop takes a tap outside it, so that tap only
-- closes it (user, 2026-12-12).
--
-- Numbers: lib/compact_estimate.luau's, on the model's catalogue rates. A
-- summary on a warm cache has a range, since its read of the cache can
-- miss. Under omp's 64K target Spotlight and Smolscan have nothing to do,
-- Shake drops only unused output, nothing is recommended (user, 2026-12-13,
-- a 50K context after a remote summary: "these dont seem like the right
-- options") and Snapcompact has no size: no run was measured there.
--
-- State per roster ui: `sheet` (the pane and the moment) and `more` (the
-- panes whose choices are open). The ⓘ is lib/info.luau's (`ui.info`). Not
-- saved.
local C = require("./contracts")
local Cold = require("./cold")
local Commands = require("./commands")
local Estimate = require("./compact_estimate")
local Idle = require("./idle")
local Info = require("./info")
local Menus = require("./menus")
local ModelRole = require("./model_role")
local Reply = require("./reply")
local U = require("./ui")
local VCold = require("./v_cold")
local require = require("./once")(function(path: string): any return (require(path)) end)

local M = {}

-- The ⓘ's id (lib/info.luau).
local INFO = "compact"

-- One choice: a method (`summary`, `shake`, `snapcompact`, `smolscan`,
-- `spotlight`), doing nothing (`asis` now, `none` before a send), a
-- summary's (`keep`, `full`, `snap`), or omp's own step when it is none of
-- the sheet's. `kind`: what it keeps (KINDS). `cost`: through the next send;
-- `cost_to`: the top of a cost that is a range. `exact`: no estimate;
-- `bound`: a ceiling. `base`: doing nothing.
type Row = { id: string, label: string, line: string, kind: string, cost: number?, cost_to: number?, after: number?,
	exact: boolean?, bound: boolean?, badge: string?, on: boolean?, off: boolean?, base: boolean?, act: string? }
-- `pick`: the verdict's choice; `alt`: a cheaper way the verdict names.
-- `button`: the pick does not stand yet, so a button takes it: what runs
-- now, the recommendation of a send Simul holds to ask (the button also
-- sends), or a recommendation after omp's idle summary that no plan has
-- saved (a send decides again then: lib/v_cold.luau V.hold).
type View = { mode: string, title: string, pane: number, rows: { Row }, pick: Row, alt: Row?, head: string, sub: string?, notes: { string }, button: boolean }

local NAME: { [string]: string } = {
	summary = "Summary", shake = "Shake", snapcompact = "Snapcompact", smolscan = "Smolscan", spotlight = "Spotlight",
	asis = "Leave as is", none = "Send as is", keep = "Keep the summary", full = "Full context", snap = "Snapcompact",
}
local LINE: { [string]: string } = {
	shake = "Moves big tool output to files it can read back", snapcompact = "Keeps all old turns, as images",
	spotlight = "Keeps what matches your message", asis = "No compaction",
	none = "Sends the whole context", keep = "Sends with omp's summary", full = "Restores the full context first",
	snap = "Restores it, then keeps old turns as images",
}
-- What a choice keeps, in the order of the bars' and the plot's colours.
local KINDS = { "turns", "message", "summary" }
local KIND: { [string]: string } = { summary = "summary", keep = "summary", spotlight = "message", smolscan = "message",
	remote = "summary", soft = "summary", handoff = "summary" }
local GROUP: { [string]: string } = { turns = "Keeps every turn", message = "Uses your message", summary = "A summary" }
-- The compaction methods that leave a summary in place of the turns
-- (FEED.md `compaction.method`): a note names its sizes.
local SUMMARISED: { [string]: boolean } = { remote = true, soft = true, handoff = true }
-- What runs now. omp's `/compact remote` falls back to its local summary
-- itself (omp registry.ts: remote's manual order is remote, soft);
-- `summary_route` can make it a `/handoff`.
local CMD: { [string]: string } = { summary = "compact remote", shake = "compact shake", snapcompact = "compact snapcompact" }

type State = { sheet: { pane: number, mode: string }?, more: { [number]: boolean } }
local states: { [any]: State } = setmetatable({}, { __mode = "k" }) :: any
local function state(ui: any): State
	if states[ui] == nil then states[ui] = { more = {} } end
	return states[ui]
end

local function get(key: string): any
	if tern == nil then return nil end
	local ok, value = pcall(tern.kv.get, key)
	return if ok then value else nil
end

local function data(ctx: any): any
	if ctx.compact == nil then
		ctx.compact = { settings = Cold.settings(get(Cold.SETTINGS_KEY)), catalog = get(Cold.CATALOG_KEY), roles = get("model_roles") }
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
	-- Never words typed for a console, nor a form's password.
	if draft == nil or draft.private or draft.secret or Reply.in_flight(draft) or (draft.buf.images ~= nil and #draft.buf.images > 0) then return "" end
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

-- What a card knows of its context, cache and omp's idle plan.
-- `sized`: the feed gave the context's size (else `tokens` is 0 and the
-- sheet shows no size and no price); `focus`: the reply field's text a
-- summary takes. `standing`: omp's summary the context stands on
-- (SUMMARISED), with both sizes; `under`: the context is at or under omp's
-- 64K target. `est`: what the estimates run on. `smol`: the smol role's
-- model, as Simul names a model.
export type Facts = { agent: any, tokens: number, sized: boolean, window: number?, warm: boolean, cold: boolean, left: number?, key: string,
	cf: Cold.Facts?, plan: { string }, omp_runs: boolean, server: boolean, draft: string, focus: string, d: any,
	standing: Cold.Compaction?, under: boolean, est: Estimate.Context, smol: string?, now: number }

local function facts(ctx: any, agent: any): Facts?
	if agent == nil or not Menus.runs_omp(agent) then return nil end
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
	local smol = if roles ~= nil and type(roles.smol) == "string" then roles.smol else nil
	local cf = if cold then Cold.facts(agent, now, d.catalog) else nil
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
		left = if warm then (deadline :: number) - now else nil, key = key,
		cf = cf, plan = plan, omp_runs = omp_runs, server = server, draft = draft_text(ui, agent.pane), focus = focus_of(ui, agent), d = d,
		standing = standing, under = sized ~= nil and tokens <= Estimate.TARGET,
		est = { tokens = tokens, key = key, model = known, ttl = if type(cache) == "table" then cache.ttl else nil, warm = warm,
			standing = if c ~= nil then c.method else nil, smol = model_of(d, Cold.model_key(smol)) },
		smol = if smol ~= nil then ModelRole.name(smol) else nil, now = now,
	}
end

-- A method's estimate; none without the context's size.
local function estimate(f: Facts, id: string): Estimate.Estimate
	return if f.sized then Estimate.of(id, f.est) else {}
end

-- What the next send meets: a cold card that omp compacts first, that
-- carries omp's idle summary, or whose send passes the cold warning. An agent
-- that waits for an answer takes no message first: an answer runs no pick
-- (lib/v_cold.luau `V.hold`), so a command for later is all it can take.
local function sends_cold(f: Facts): boolean
	local cf = f.cf
	if cf == nil or f.agent.state == "working" or f.agent.state == "waiting_input" then return false end
	return f.omp_runs or cf.summary ~= nil or Cold.warns(cf, f.d.settings)
end

-- The one Summary choice: Simul picks omp's command from the facts.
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

local function row(id: string, cost: number?, after: number?): Row
	return { id = id, label = NAME[id] or Commands.method_label(id), line = LINE[id] or "", kind = KIND[id] or "turns", cost = cost, after = after }
end

local function find_row(rows: { Row }, id: string?): Row?
	for _, r in rows do if r.id == id then return r end end
	return nil
end

local function sign(r: Row): string
	return if r.exact then "" elseif r.bound then "≤" else "≈"
end

-- "≈$0.21", "≈$0.21–1.90" for a range, "≤$0.58" for a ceiling, "$2.95", or
-- "—" without a price.
local function cost(r: Row): string
	local c, to = r.cost, r.cost_to
	if c == nil then return "—" end
	return sign(r) .. Cold.money(c) .. (if to ~= nil and to > c then "–" .. string.sub(Cold.money(to), 2) else "")
end

-- "≈50K", "≤64K", "369K", or nothing without a size.
local function size(r: Row): string
	return if r.after == nil then "" else sign(r) .. Cold.short(r.after)
end

-- "≈$1.61, not $3.28": a choice against doing nothing; their sizes for a
-- model with no price; nil with neither.
local function versus(r: Row, base: Row): string?
	if r.cost ~= nil and base.cost ~= nil then return cost(r) .. ", not " .. Cold.money(base.cost) end
	if r.after ~= nil and base.after ~= nil then return size(r) .. ", not " .. Cold.short(base.after) end
	return nil
end

local function age(s: number): string
	return if s >= 3600 then string.format("%dh %02dm", s // 3600, (s % 3600) // 60) else tostring(math.max(1, s // 60)) .. "m"
end

local function clip(text: string, n: number): string
	local flat = string.gsub(text, "%s+", " ")
	if (utf8.len(flat) or 0) <= n then return flat end
	return string.sub(flat, 1, (utf8.offset(flat, n) or (n + 1)) - 1) .. "…"
end

-- Snapcompact has no size under omp's target, where no run was measured and
-- omp refuses a result that saves nothing; Shake stops there after the
-- output it marks unused. Both cost the send after them.
local function snap_row(f: Facts): Row
	local e = estimate(f, "snapcompact")
	local r = row("snapcompact", e.send, e.after)
	if f.under then r.line = "Keeps old turns as images; omp refuses if that saves nothing" end
	if e.after ~= nil and f.window ~= nil and e.after > f.window then r.off = true end
	return r
end

local function shake_row(f: Facts): Row
	local e = estimate(f, "shake")
	local r = row("shake", e.send, e.after)
	if f.under then r.line = "Under omp's 64K target: drops only unused output" end
	return r
end

local function summarised(c: Cold.Compaction): string
	return "omp summarised it: " .. Cold.short(c.before) .. " → " .. Cold.short(c.after)
end

-- The turns after which a compaction's dearer next send is won back by the
-- cheaper cache reads of the smaller context; nil when unknown or never.
local function payback(f: Facts, r: Row, base: Row): number?
	local m = f.est.model
	if m == nil or r.cost == nil or base.cost == nil or r.after == nil then return nil end
	local extra = r.cost - base.cost
	if extra <= 0 then return 0 end
	-- Each size at its own rate: the smaller context can leave the long tier.
	local per = (f.tokens * Estimate.rates(m, f.tokens).cacheRead - r.after * Estimate.rates(m, r.after).cacheRead) / 1e6
	return if per > 0 then math.ceil(extra / per) else nil
end

-- Compact context, in one sentence and at most one more.
local function now_verdict(f: Facts, pick: Row, asis: Row): (string, string?)
	local tokens = f.tokens
	if not f.sized then return "The context's size is not known.", "Simul has no estimate without it." end
	if f.under then
		return Cold.short(tokens) .. " is already small. No method gains much.", if f.standing ~= nil then summarised(f.standing) .. "." else nil
	end
	if f.agent.state == "working" and not pick.base then
		return "Summary runs beside the turn.", "The agent writes its own brief without stopping. It leaves " .. size(pick) .. "."
	end
	if asis.cost == nil then
		local why = "This model has no price, so Simul shows sizes only."
		if pick.base then return Cold.short(tokens) .. " in context.", why end
		return pick.label .. " leaves " .. size(pick) .. " of " .. Cold.short(tokens) .. ".", why
	end
	if pick.base then return "As is, the next send costs " .. cost(asis) .. ".", nil end
	if f.warm then
		if f.window ~= nil and tokens / f.window >= Cold.NEAR then
			return "Near the window: Summary frees ≈" .. Cold.short(tokens - (pick.after or tokens)) .. ".", "It costs " .. cost(pick) .. " through the next send."
		end
		local turns = payback(f, pick, asis)
		return "As is, the next send costs " .. cost(asis) .. ".",
			"Summary costs " .. cost(pick) .. (if turns ~= nil and turns > 0 then " and pays back after ≈" .. U.plural(turns, "turn", "turns") else "")
				.. ". Compact for room, not for cost."
	end
	return pick.label .. " first: the next send costs " .. (versus(pick, asis) or cost(pick)) .. ".", pick.line .. ". No model call."
end

-- Compact context: what runs at once.
local function now_view(f: Facts, pane: number): View
	local route = summary_route(f)
	-- omp turns `/compact remote` into its local summary where the provider has none.
	local e = estimate(f, if route == "handoff" then "handoff" elseif f.server then "remote" else "soft")
	local summary = row("summary", Estimate.total(e), e.after)
	summary.cost_to, summary.line = Estimate.total_to(e), summary_line(f, route)
	local shake = shake_row(f)
	local trim = shake
	local rows: { Row } = { summary }
	if f.agent.model_images ~= false then
		trim = snap_row(f)
		table.insert(rows, trim)
	end
	table.insert(rows, shake)
	local asis = row("asis", estimate(f, "none").send, if f.sized then f.tokens else nil)
	asis.exact, asis.base = true, true
	table.insert(rows, asis)
	for _, r in rows do
		r.act = if r.base then "compact-close=" .. pane elseif r.off then nil else "compact-go=" .. pane .. ":" .. r.id
	end
	-- A warm cache or a working agent: the summary; a cold cache needs no
	-- model call. Nothing under omp's target, where no method gains much.
	local rec: Row? = if f.under then nil elseif f.agent.state == "working" or f.warm then summary
		elseif not trim.off then trim else nil
	if rec ~= nil then rec.badge = "Recommended" end
	local pick = rec or asis
	local head, sub = now_verdict(f, pick, asis)
	local notes: { string } = {}
	if f.standing ~= nil and not f.under then table.insert(notes, summarised(f.standing)) end
	local cache = f.agent.cache
	if type(cache) == "table" and cache.compacts_at ~= nil and cache.compacts_at > f.now then
		table.insert(notes, "omp runs " .. (if cache.compacts_with ~= nil then Commands.method_label(cache.compacts_with) else "its idle compaction")
			.. " itself in " .. age(cache.compacts_at - f.now))
	end
	if require("./after_dialog").waits(f.agent, "cmd") then table.insert(notes, "Runs after you answer the question") end
	if f.focus ~= "" then table.insert(notes, "Focus for a summary: “" .. clip(f.focus, 48) .. "”") end
	return { mode = "now", pane = pane, title = "Compact context", rows = rows, pick = pick, head = head, sub = sub, notes = notes, button = true }
end

-- The ways of a plan after omp's idle summary (lib/v_cold.luau).
local PLAN: { [string]: boolean } = { keep = true, full = true, snap = true }

local function way_of(cf: Cold.Facts, id: string): any
	for _, way in cf.here.ways do if way.id == id then return way end end
	return nil
end

-- A step that stands for the next send but is none of the sheet's rows
-- (omp's own, such as its local summary in the user's idle order; a saved
-- pick the card no longer offers): a choice with no numbers, first.
local function ensure(rows: { Row }, id: string?, line: string)
	if id == nil or find_row(rows, id) ~= nil then return end
	local r = row(id, nil, nil)
	r.line = line
	table.insert(rows, 1, r)
end

-- Before your message: what runs before the next send of a cold card.
-- `held`, `reason`: the recommendation of a send Simul holds to ask (the
-- judge's verdict), and why. `failed`: a restore of this summary went
-- unconfirmed.
local function send_view(f: Facts, pane: number, choice: string?, held: string?, reason: string?, failed: boolean): View
	local cf = f.cf :: Cold.Facts
	-- A pick is for the card it was made on: a plan's way after omp's idle
	-- summary, any other way without it. A send ignores the rest
	-- (lib/v_cold.luau V.hold), so the sheet does too.
	if choice ~= nil and (PLAN[choice] == true) ~= (cf.summary ~= nil) then choice = nil end
	local rows: { Row } = {}
	local notes: { string } = {}
	local default: string
	local pick: Row
	local alt: Row? = nil
	local head: string
	local sub: string? = nil
	if cf.summary ~= nil then
		local summary = cf.summary :: Cold.Compaction
		local decision = (if failed then nil else Cold.decide_warm(cf, f.draft, VCold.calls(pane))) or Cold.decide(summary, f.draft, nil)
		default = held or decision.rule
		local why = if held ~= nil then reason else decision.reason
		local keep = row("keep", cf.here.price, cf.tokens)
		keep.exact = true
		table.insert(rows, keep)
		local full, snap = way_of(cf, "full"), way_of(cf, "snap")
		if full ~= nil then
			local r = row("full", full.price, full.after)
			r.exact, r.off = true, full.off
			if full.cached then r.label, r.line = "Full context (cached)", "Restores the full context at the cache-read price" end
			table.insert(rows, r)
		end
		if snap ~= nil then
			-- No size or price where the way's are only a ceiling. Too large
			-- for the window, unless it is the held send's recommendation,
			-- which ⏎ takes anyway.
			local r = row("snap", if snap.bound then nil else snap.price, if snap.bound then nil else snap.after)
			r.off = snap.off and default ~= "snap"
			table.insert(rows, r)
		end
		ensure(rows, choice, "Your pick for the next send")
		pick = find_row(rows, choice or default) or keep
		local small, big = Cold.short(summary.after), Cold.short(summary.before)
		head = if pick.id == "keep" then "Keep omp's summary (" .. big .. " → " .. small .. ")."
			elseif pick.id == "full" then "Restore the full context: " .. big .. ", not the " .. small .. " summary."
			else "Snapcompact the full context" .. (if pick.after ~= nil then ": " .. size(pick) else "") .. ", not the " .. small .. " summary."
		sub = (if pick.id == default and why ~= nil then why else pick.line) .. "."
		if cf.undo ~= nil then table.insert(notes, "The full context stays cached for " .. age(math.max(60, (cf.undo :: number) - f.now))) end
	else
		-- Through the next send: the method's own call, then that send.
		local function through(id: string, method: string): Row
			local e = estimate(f, method)
			return row(id, Estimate.total(e), e.after)
		end
		default = if f.omp_runs then f.plan[1] else "none"
		if f.agent.spotlight ~= false then table.insert(rows, through("spotlight", "spotlight")) end
		-- The smol model decides how far under omp's target Smolscan cuts,
		-- and how well: its numbers are ceilings.
		local scan = through("smolscan", "smolscan")
		scan.bound = Estimate.CEILING.smolscan
		scan.line = "Your smol model" .. (if f.smol ~= nil then ", " .. f.smol .. "," else "") .. " picks the turns your message needs"
		table.insert(rows, scan)
		-- Under omp's target they have nothing to do (omp's own step still
		-- runs when it is the default).
		for _, r in rows do
			if f.under and r.id ~= default then r.off, r.line = true, "Already under its 64K target" end
		end
		if f.agent.model_images ~= false then
			local snap = snap_row(f)
			if snap.off and snap.id == default then snap.off = nil end
			table.insert(rows, snap)
		end
		table.insert(rows, shake_row(f))
		-- A cold idle card: never a handoff (summary_route).
		local summary = through("summary", if f.server then "remote" else "soft")
		summary.line = summary_line(f, summary_route(f))
		table.insert(rows, summary)
		local none = row("none", cf.here.price, f.tokens)
		none.exact, none.base = true, true
		if f.omp_runs then none.line = "Skips omp's compaction for this send" end
		table.insert(rows, none)
		if f.omp_runs then ensure(rows, default, "omp's own step before a cold send") end
		ensure(rows, choice, "Your pick for the next send")
		pick = find_row(rows, choice or default) or none
		if pick.base then
			head = if none.cost == nil then "As is, this send carries " .. size(none) .. "." else "As is, this send costs " .. cost(none) .. "."
			if f.under then sub = "Under omp's 64K target no method gains much."
			elseif f.omp_runs then sub = "omp's own " .. (NAME[default] or Commands.method_label(default)) .. " is skipped for it."
			else
				-- The cold warning's reason: a way with no model call that costs less.
				alt = find_row(rows, "snapcompact")
				if alt == nil or alt.off or versus(alt, none) == nil then alt = find_row(rows, "shake") end
				if alt ~= nil and not alt.off and versus(alt, none) ~= nil then
					sub = alt.label .. " first would " .. (if alt.cost ~= nil then "cost " .. cost(alt) else "leave " .. size(alt)) .. "."
				else alt = nil end
			end
		else
			local against = versus(pick, none)
			head = (if pick.id == default and f.omp_runs then "omp runs " .. pick.label .. " first" else pick.label .. " runs first")
				.. (if against ~= nil then ": " .. against else "") .. "."
			sub = pick.line .. "." .. (if pick.id == "smolscan" then " Results vary by model." else "")
		end
		if f.standing ~= nil and not f.under then table.insert(notes, summarised(f.standing)) end
	end
	-- `default`: a pick of omp's own step clears the pick; after omp's idle
	-- summary it is a pick like any other (a plan).
	local clears = cf.summary == nil
	-- What stands for the next send: a pick, omp's own step, or sending as
	-- is. After omp's idle summary only a saved plan stands: with none, a
	-- send decides again, so the recommendation is a button, as it is for a
	-- send Simul holds (where ⏎ takes it, so its row is the lit one).
	local stands = choice ~= nil or clears
	for _, r in rows do
		if r.id == default then r.badge = if cf.summary ~= nil then "Recommended" elseif f.omp_runs then "omp default" else nil end
		if r.id == pick.id and (stands or held ~= nil) then r.on = true end
		r.act = if r.off then nil else "compact-pick=" .. pane .. ":" .. (if clears and r.id == default then "default" else r.id)
	end
	return { mode = "send", pane = pane, title = "Before your message", rows = rows, pick = pick, alt = alt, head = head, sub = sub, notes = notes, button = not stands }
end

local function view_of(ctx: any, agent: any, mode: string): (View?, Facts?)
	local f = facts(ctx, agent)
	if f == nil then return nil, nil end
	if mode == "auto" then mode = if sends_cold(f) then "send" else "now" end
	if mode == "send" then
		if f.cf == nil then return nil, nil end
		local ui = ctx.ui_root or ctx.ui
		local held, reason = VCold.recommended(ui, agent.pane)
		local summary = f.cf.summary
		return send_view(f, agent.pane, VCold.choice(ui, agent), held, reason,
			summary ~= nil and VCold.restore_failed(ui, agent.pane, summary.id)), f
	end
	return now_view(f, agent.pane), f
end

-- The button's words for taking a choice.
local function verb(v: View, r: Row): string
	if v.mode == "now" then return if r.base then "Leave as is" else "Run " .. r.label end
	return if r.base then "Send as is" elseif r.id == "keep" then "Keep the summary" elseif r.id == "full" then "Restore the full context"
		elseif r.id == "snap" then "Snapcompact instead" else "Use " .. r.label
end

local function go(key: string, label: string, act: string?, primary: boolean): any
	return U.el("button", { key = key, class = "cpx-go" .. (if primary then " is-primary" else ""), actions = if act ~= nil then { click = act } else nil },
		{ U.text("cpx-go-t", label, "t") })
end

-- The verdict's button (View.button), or the tick of a choice that already
-- stands for the next send and the button of the cheaper way the verdict
-- names; then the way to the other choices. A button names its choice and
-- no cost: the verdict has the cost (user, 2026-12-13: "remove the estimate
-- from the button").
local function foot(v: View, open: boolean): any
	local kids: { any } = {}
	local pick = v.pick
	if v.button then
		table.insert(kids, go("go", verb(v, pick), pick.act, not pick.base))
	else
		local words = if pick.base then "This send goes as it is" elseif pick.id == "keep" then "Your next message uses the summary"
			else "Runs before your next message"
		table.insert(kids, U.div("cpx-on", { U.icon("check"), U.text("cpx-on-t", words, "t") }, "on"))
		local alt = v.alt
		if alt ~= nil then table.insert(kids, go("alt", verb(v, alt), alt.act, true)) end
	end
	table.insert(kids, U.el("button", { key = "more", class = "cpx-more" .. (if open then " is-open" else ""),
		attrs = { ["aria-expanded"] = tostring(open) }, actions = { click = "compact-more=" .. v.pane } },
		{ U.text("cpx-more-t", if open then "Hide the choices" else "Other choices", "t"), U.icon(if open then "chev-up" else "chev") }))
	return U.div("cpx-foot", kids, "foot")
end

-- Each kind's place among the kinds shown: its colour in the bars, and the
-- colour Tern's plot gives its group (the points go in this order).
local function tints(v: View): { [string]: number }
	local out: { [string]: number } = {}
	local n = 0
	for _, kind in KINDS do
		for _, r in v.rows do
			if r.kind == kind and out[kind] == nil then
				n += 1
				out[kind] = n
			end
		end
	end
	return out
end

-- The choices: a row each with its name, a bar and a size for the context
-- after, and its cost. Now, a row runs; before a send, a row is the pick
-- (lib/v_cold.luau `cold-pick`) and the pick has the tick.
local function choices(v: View): { any }
	local tint = tints(v)
	local scale = 1
	for _, r in v.rows do scale = math.max(scale, r.after or 0) end
	local rows: { any } = {}
	for _, r in v.rows do
		local top: { any } = { U.text("cpx-l", r.label, "l") }
		if r.badge ~= nil then table.insert(top, U.text("cpx-badge" .. (if r.badge == "omp default" then " is-omp" else ""), r.badge, "badge")) end
		local after = r.after
		local kids: { any } = {
			U.div("cpx-top", top, "top"),
			U.div("cpx-bar is-c" .. (tint[r.kind] or 1),
				if after ~= nil then { U.node("meter", { key = "m", value = after / scale, size = "md", title = size(r) .. " of " .. Cold.short(scale) }) } else {}, "bar"),
			U.text("cpx-after", size(r), "after"),
			U.text("cpx-now", cost(r), "now"),
		}
		if v.mode == "send" then table.insert(kids, U.div("cpx-tick", if r.on then { U.icon("check") } else {}, "tick")) end
		table.insert(rows, U.el("button", { key = "r-" .. r.id, title = r.line, disabled = r.off, actions = if r.act ~= nil then { click = r.act } else nil,
			class = "cpx-row" .. (if r.on then " is-on" else "") .. (if r.base then " is-base" else "") .. (if r.off then " is-off" else "") }, kids))
	end
	local legend: { any } = {}
	for _, kind in KINDS do
		if tint[kind] ~= nil then
			table.insert(legend, U.div("cpx-key is-c" .. tint[kind], { U.div("cpx-dot", nil, "d"), U.text("cpx-key-t", GROUP[kind], "t") }, kind))
		end
	end
	return {
		U.div("cpx-cols" .. (if v.mode == "send" then " is-send" else ""),
			{ U.text("cpx-col is-a", "context after", "a"), U.text("cpx-col is-c", "cost to next reply", "c") }, "cols"),
		U.div("cpx-rows", rows, "rows"),
		U.div("cpx-legend", legend, "legend"),
	}
end

-- The ⓘ's panel: the choices as a plot of cost against the context after
-- (Tern's scatter chart; it names a dot by its tag, so each dot has one:
-- what marks it, else its cost), and what each kind keeps.
local function about(v: View, f: Facts): any
	local kids: { any } = { U.text("cpx-about-t", "About these choices", "t") }
	local points: { any } = {}
	for _, kind in KINDS do
		for _, r in v.rows do
			if r.kind == kind and r.cost ~= nil and r.after ~= nil and not r.off then
				local mark = if r.badge ~= nil then string.lower(r.badge) elseif r.on then "picked" else nil
				table.insert(points, { x = r.cost, y = math.floor(r.after / 1000 + 0.5), label = r.label, group = GROUP[kind],
					tag = mark or cost(r), tone = if mark ~= nil then "accent" else "neutral",
					title = r.label .. " · " .. cost(r) .. " · " .. size(r) .. " after" })
			end
		end
	end
	if #points >= 2 then
		table.insert(kids, U.div("cpx-plot", { U.node("chart", { key = "plot", kind = "scatter", size = "md", points = points,
			xUnit = "$", yUnit = "K", xLabel = "cost to next reply", yLabel = "context after" }) }, "plot"))
	end
	local text: { string } = { "Each cost runs through your next reply: the method's own call, then the send of what it leaves. A smaller context also costs less on every later turn." }
	local marks = "≈ is an estimate from measured omp sessions."
	for _, r in v.rows do
		if r.bound then
			marks ..= " ≤ is a ceiling."
			break
		end
	end
	table.insert(text, marks)
	if f.cf ~= nil and (f.cf :: Cold.Facts).summary ~= nil and v.mode == "send" then
		table.insert(text, "omp summarised this context while it was idle. Keep the summary, restore the full context, or restore it and keep the old turns as images.")
	else
		local turns: { string } = {}
		if find_row(v.rows, "snapcompact") ~= nil then table.insert(turns, "Snapcompact keeps every old turn, as images.") end
		if find_row(v.rows, "shake") ~= nil then table.insert(turns, "Shake moves big tool output to files the agent can read back.") end
		table.insert(text, table.concat(turns, " ") .. " No model call.")
		local message: { string } = {}
		if find_row(v.rows, "spotlight") ~= nil then table.insert(message, "Spotlight keeps what matches your message.") end
		if find_row(v.rows, "smolscan") ~= nil then
			table.insert(message, "Smolscan asks your smol model" .. (if f.smol ~= nil then " (" .. f.smol .. ")" else "")
				.. " which turns your message needs. How much it keeps, and how well, depends on that model.")
		end
		if #message > 0 then table.insert(text, table.concat(message, " ")) end
		local summary = find_row(v.rows, "summary")
		if summary ~= nil then
			table.insert(text, "Summary puts a text of about 50K in place of the old turns."
				.. (if summary.cost_to ~= nil then " On a warm cache its read can miss the cache: that is the top of its price range." else ""))
		end
	end
	for i, p in text do table.insert(kids, U.text("cpx-about-p", p, "p" .. i)) end
	return U.div("cpx-about", kids, "about")
end

local function body(ctx: any, v: View, f: Facts, open: boolean): { any }
	local info = Info.open(ctx.ui_root or ctx.ui, INFO)
	local says: { any } = { U.text("cpx-v-h", v.head, "h") }
	if v.sub ~= nil then table.insert(says, U.text("cpx-v-s", v.sub, "s")) end
	for i, note in v.notes do table.insert(says, U.text("cpx-v-n", note, "n" .. i)) end
	local kids: { any } = { U.div("cpx-verdict", says, "verdict"), foot(v, open) }
	-- The ⓘ's panel goes first: under the choices it would open out of sight.
	if info then table.insert(kids, about(v, f)) end
	if open then for _, node in choices(v) do table.insert(kids, node) end end
	return {
		U.div("ar-cold-head", { U.text("ar-cold-title", v.title, "t"),
			U.el("button", { key = "info", class = "ar-info-b" .. (if info then " is-on" else ""), title = "About these choices",
				attrs = { ["aria-label"] = "About these choices", ["aria-expanded"] = tostring(info) }, actions = { click = "info=" .. INFO } }, { U.icon("info") }) }, "head"),
		U.div("cpx-scroll", kids, "scroll"),
	}
end

-- The sheet in the roster's layer, its pane and, for "Before your message",
-- the send it asks about, or nil. `open`: the open card's agent. A send that
-- Simul holds to ask (V.popped) opens it before your message. Nil also clears
-- a sheet whose agent has gone.
function M.layer(ctx: any, open: any): (any?, number?, any?)
	local ui = ctx.ui_root or ctx.ui
	local s = state(ui)
	local sheet = s.sheet
	-- A send held to ask takes the place of the open card's other sheet:
	-- Return answers it (lib/v_cold.luau V.key).
	if open ~= nil and VCold.popped(ui, open.pane) and (sheet == nil or sheet.pane == open.pane) then
		s.sheet, sheet = nil, { pane = open.pane, mode = "send" }
	end
	-- No sheet: the next one starts with its choices closed (a held send can
	-- end with no act of the sheet's: lib/v_cold.luau V.sync).
	if sheet == nil then
		if next(s.more) ~= nil then s.more = {} end
		return nil
	end
	local agent = agent_of(ctx.list, sheet.pane)
	local v: View?, f: Facts? = nil, nil
	if agent ~= nil and Menus.takes_compact(agent) then v, f = view_of(ctx, agent, sheet.mode) end
	if v == nil or f == nil then
		s.sheet, s.more[sheet.pane] = nil, nil
		return nil
	end
	local view, known = v :: View, f :: Facts
	if view.mode == "send" then
		VCold.drew(ui, sheet.pane, view.rows, s.more[sheet.pane] == true or Info.open(ui, INFO))
		local refused = VCold.refused(ui, sheet.pane)
		if refused ~= nil then table.insert(view.notes, 1, refused) end
	end
	local props: any = { key = "compactsheet", role = "ar.coldpop", anchor = "center", size = "md", head = "", modal = true, actions = { outside = "compact-close=" .. sheet.pane } }
	return U.node("col", nil, { U.div("ar-cold-layer", { U.node("overlay", props, { U.div("ar-cold-pop cpx-pop", body(ctx, view, known, s.more[sheet.pane] == true), "pop") }) }, "scrim") }), sheet.pane, if view.mode == "send" then VCold.asking(ui, sheet.pane) else nil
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
	local id = VCold.choice(ctx.ui_root or ctx.ui, agent) or (if f.omp_runs then f.plan[1] else nil)
	if id == nil then return node end
	local name = NAME[id] or id
	node.p.role = (string.gsub(node.p.role or "ar.context", "%.model", ""))
	node.p.total = "before send: " .. string.lower(name)
	if string.sub(node.p.title or "", 1, #"Cold ·") ~= "Cold ·" then node.p.title = "Cold · before send: " .. name end
	node.p.actions = { click = "compact-open=" .. tostring(agent.pane) .. ":auto" }
	return node
end

-- `compact-open=<pane>:<now|auto>`, `compact-close=<pane>`,
-- `compact-more=<pane>` (shows or hides the choices),
-- `compact-go=<pane>:<method>` (runs now, through the roster's `cmd` or,
-- with the reply field's text as the focus, its `send`) and
-- `compact-pick=<pane>:<choice>` (before the send: lib/v_cold.luau's
-- `cold-pick`). True when the act was the sheet's.
function M.act(roster: any, act: string, value: string?, run: (string, string?) -> ()): boolean
	if act ~= "compact-open" and act ~= "compact-close" and act ~= "compact-more" and act ~= "compact-go" and act ~= "compact-pick" then return false end
	local ui = roster.ui
	local s = state(ui)
	local pane_text, rest_text = string.match(value or "", "^(%d+):?(.*)$")
	local pane = tonumber(pane_text)
	if pane == nil then return true end
	if act == "compact-more" then
		s.more[pane] = if s.more[pane] then nil else true
		return true
	end
	-- The choices close with the sheet.
	local was_open = s.more[pane]
	s.more[pane] = nil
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
		-- A refused pick: the send still asks, its choices open as before.
		if VCold.popped(ui, pane) then s.more[pane] = was_open end
	end
	return true
end

-- The pane whose sheet is up, or due for a send held to ask.
local function shown(ui: any): number?
	local s = state(ui)
	if s.sheet ~= nil then return s.sheet.pane end
	local pane = C.open_pane(ui)
	return if pane ~= nil and VCold.popped(ui, pane) then pane else nil
end

-- Whether `M.layer` has a sheet to draw, if no other layer takes its place.
function M.up(ui: any, list: any): boolean
	local pane = shown(ui)
	local agent = if pane ~= nil then agent_of(list, pane) else nil
	return agent ~= nil and Menus.takes_compact(agent)
end

-- Esc closes the sheet on the screen (and a send held to ask). True when it did.
function M.key(roster: any, key: any, run: (string, string?) -> ()): boolean
	if type(key) ~= "table" or key.name ~= "escape" then return false end
	local pane: number? = roster.compact_drawn
	-- A sheet closed since that draw takes no key.
	return pane ~= nil and pane == shown(roster.ui) and M.act(roster, "compact-close", tostring(pane), run)
end

return M
