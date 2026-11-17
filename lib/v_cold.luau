--!strict
-- Design S: the context line, model tabs and the held-send choice. Runtime
-- state belongs to one roster UI and never survives a reload as a send.
local Cold = require("./cold")
local U = require("./ui")
local Reply = require("./reply")
local Kv = require("./kv")
local Bridge = require("./cold_window")
local ReturnKey = require("./return_key")
local C = require("./contracts")
local ModelRole = require("./model_role")
local V = {}
local states: { [any]: any } = setmetatable({}, { __mode = "k" }) :: any

local function state(ui: any): any
	if states[ui] == nil then states[ui] = { pop = {}, alt = {}, held = {}, bypass = {}, full_failed = {}, sequence = 0 } end
	return states[ui]
end

local function get(key: string): any
	if tern == nil then return nil end
	local ok, value = pcall(tern.kv.get, key)
	return if ok then value else nil
end

local function data(ctx: any): any
	if ctx.cold == nil then
		ctx.cold = { settings = Cold.settings(get(Cold.SETTINGS_KEY)), catalog = get(Cold.CATALOG_KEY), roles = get("model_roles"), order = ModelRole.order(get("model_cycle")) }
	end
	return ctx.cold
end

local function facts(ctx: any, agent: any): Cold.Facts?
	local d = data(ctx)
	return Cold.facts(agent, ctx.now, d.catalog, d.roles, d.settings, d.order)
end

local function agent_of(roster: any, pane: number): any
	for _, agent in if roster.list ~= nil then roster.list.agents else {} do if agent.pane == pane then return agent end end
	return nil
end

local function context(roster: any): any
	return { ui = roster.ui, now = os.time() }
end

local function redraw(roster: any)
	pcall(function() roster.cx:render() end)
end

local function log(roster: any, offer: any, event: string, choice: string?)
	local line = tern.json.encode(Cold.log(offer, event, choice, os.time(), tern.json.null)) .. "\n"
	local sandbox = string.match(tern.getenv("TERN_CONFIG_DIR") or "", "^/tmp/tern%-sandbox/") ~= nil
	local command = 'umask 077; mkdir -p "$HOME/.local/share/agent-radar" && cat >> "$HOME/.local/share/agent-radar/cold-offers.jsonl"'
	if sandbox then
		local path = tern.plugin.data .. "/cold-offers.jsonl"
		command = "umask 077; cat >> '" .. string.gsub(path, "'", "'\\''") .. "'"
	end
	local ok = pcall(tern.process.run, { "/bin/sh", "-c", command }, { stdin = line, timeout_ms = 3000 }, function(result: any)
		if result.status ~= 0 then tern.log.warn("agent-radar: cannot append cold-return event") end
	end)
	if not ok then tern.log.warn("agent-radar: cannot start cold-return log append") end
end

local function count(shown: number, accepted: number)
	local raw = get(Cold.COUNTS_KEY)
	local before = if type(raw) == "table" then raw else {}
	Kv.shared(tern, Cold.COUNTS_KEY, {
		shown = (if type(before.shown) == "number" then before.shown else 0) + shown,
		accepted = (if type(before.accepted) == "number" then before.accepted else 0) + accepted,
	})
end

local function restore_text(roster: any, pane: number, text: string)
	local draft = roster.ui.drafts[tostring(pane)]
	if draft ~= nil and draft.buf.text == "" then Reply.replace(draft, text) end
end

function V.cancel(roster: any, pane: number)
	local s = state(roster.ui)
	local pending = s.held[pane]
	if pending ~= nil and pending.offer ~= nil and not pending.chosen then log(roster, pending.offer, "choice", "cancel") end
	if pending ~= nil then
		restore_text(roster, pane, pending.text)
		local request = get(Bridge.request_key(roster.pane))
		if type(request) == "table" and request.id == pending.id then Kv.set(tern, Bridge.request_key(roster.pane), nil) end
	end
	s.held[pane], s.bypass[pane] = nil, nil
end

local function draft_text(ui: any, pane: number): string
	local draft = ui.drafts[tostring(pane)]
	return if draft ~= nil then Reply.typed(draft) else ""
end

local function valid(roster: any, pane: number, pending: any): boolean
	if state(roster.ui).held[pane] ~= pending then return false end
	local agent = agent_of(roster, pane)
	local summary = if agent ~= nil then Cold.summary(agent.compaction) else nil
	local draft = roster.ui.drafts[tostring(pane)]
	if (if draft ~= nil then Reply.typed(draft) else "") ~= pending.draft_text then return false end
	return agent ~= nil and agent.omp_session == pending.session and summary ~= nil and summary.id == pending.compaction
		and agent.state == "idle" and Cold.cold(agent, os.time())
end

function V.sync(roster: any)
	for pane, pending in state(roster.ui).held do
		if pending.stage == "offer" and not valid(roster, pane, pending) then V.cancel(roster, pane) end
	end
end

local function deliver(roster: any, pane: number, pending: any)
	local s = state(roster.ui)
	if s.held[pane] ~= pending then return end
	s.held[pane], s.bypass[pane] = nil, pending.text
	restore_text(roster, pane, pending.text)
	pending.send(pending.text)
	redraw(roster)
end

-- Keep the draft intact. Require both the command receipt and fresh feed facts
-- before a second command or the held message can follow it.
local function command(roster: any, pane: number, text: string, run: (string) -> (), ready: (any) -> boolean, done: () -> (), failed: () -> (), timeout_ms: number?, timeout_detail: string?)
	local before = roster.ui.drafts[tostring(pane)]
	if before ~= nil and Reply.in_flight(before) then failed(); return end
	run(text)
	local draft = roster.ui.drafts[tostring(pane)]
	local id = if draft ~= nil then draft.id else nil
	if id == nil then failed(); return end
	local start = tern.now()
	local function look()
		local current = roster.ui.drafts[tostring(pane)]
		if current == nil or current.id ~= id then failed(); return end
		if not Reply.in_flight(current) and current.state ~= "sent" then failed(); return end
		if tern.now() - start >= (timeout_ms or 30000) then
			current.state, current.detail = "unconfirmed", timeout_detail or "Context change not confirmed; the message stays in the field"
			failed()
			return
		end
		if current.state == "sent" and current.last_sent == "/" .. text and ready(agent_of(roster, pane)) then done(); return end
		tern.timer(150, look)
	end
	tern.timer(150, look)
end

-- What `/radar-uncompact snapcompact` did to summary `from`, once it finished:
-- a new snapcompact on the branch is `done` even from an older feed writer
-- without `restore`; `refused` leaves the full context, and Radar shakes it.
local function restored(agent: any, session: string?, from: string): string?
	if agent == nil or agent.omp_session ~= session then return nil end
	local c = Cold.compaction(agent.compaction)
	if c ~= nil and c.id ~= from and c.method == "snapcompact" and c.user_since == 0 then return "done" end
	local r = agent.restore
	if r ~= nil and r.from == from and r.outcome ~= "running" then return r.outcome end
	return nil
end

-- Snapcompact first; when it refuses, `/shake` (no model call) before `done`.
local function snap_or_shake(roster: any, pane: number, session: string?, from: string, run: (string) -> (), live: () -> boolean, done: () -> (), failed: () -> (), detail: string?)
	command(roster, pane, "radar-uncompact snapcompact", run, function(agent: any): boolean
		return live() and restored(agent, session, from) ~= nil
	end, function()
		if restored(agent_of(roster, pane), session, from) ~= "refused" then done(); return end
		command(roster, pane, "shake", run, function(agent: any): boolean
			return live() and agent ~= nil and agent.omp_session == session
		end, done, failed, nil, detail)
	end, failed, nil, detail)
end

function V.choose(roster: any, pane: number, choice: string)
	local s = state(roster.ui)
	local pending = s.held[pane]
	if pending == nil or pending.stage ~= "offer" then return end
	if choice ~= "keep" and choice ~= "snap" then return end
	if not valid(roster, pane, pending) then V.cancel(roster, pane); redraw(roster); return end
	pending.chosen = true
	log(roster, pending.offer, "choice", choice)
	if choice == "keep" then deliver(roster, pane, pending); return end
	if choice ~= "snap" then return end
	count(0, 1)
	pending.stage = "compacting"
	snap_or_shake(roster, pane, pending.session, pending.compaction, pending.command, function(): boolean
		return s.held[pane] == pending
	end, function()
		deliver(roster, pane, pending)
	end, function()
		if s.held[pane] == pending then
			V.cancel(roster, pane)
			redraw(roster)
		end
	end)
	redraw(roster)
end

-- Called before Reply.action creates a send record. The recommender runs in
-- the window, not the block that the phone shares with the Mac.
function V.hold(roster: any, agent: any, text: string, send: (string) -> (), run: (string) -> ()): boolean
	local s, pane = state(roster.ui), agent.pane
	if s.bypass[pane] == text then s.bypass[pane] = nil; return false end
	if C.is_command(text) or string.find(text, "%S") == nil or agent.state ~= "idle" then return false end
	local pending = s.held[pane]
	if pending ~= nil then
		if pending.text ~= text then V.cancel(roster, pane)
		elseif pending.stage == "offer" then V.choose(roster, pane, pending.offer.default); return true
		else return true end
	end
	local f = facts(context(roster), agent)
	if f == nil or f.summary == nil or agent.omp_session == nil or agent.session_file == nil then return false end
	for other, held in s.held do if held.stage == "waiting" then V.cancel(roster, other) end end
	-- The context from before the summary is still cached: restore it, then
	-- send (Cold.decide_full). No recommender, no question, no field-test arm.
	-- Once a restore of this summary went unconfirmed, a retry takes the
	-- ordinary path: the restore's own resend would wait on a confirmation.
	local full = if s.full_failed[pane] ~= (f.summary :: Cold.Compaction).id then Cold.decide_full(f, text) else nil
	if full ~= nil then
		local summary = f.summary :: Cold.Compaction
		pending = { text = text, session = agent.omp_session, compaction = summary.id, stage = "restoring", send = send, command = run,
			draft_text = draft_text(roster.ui, pane), chosen = true }
		pending.offer = Cold.offer(f, agent, full)
		s.held[pane], s.pop[pane] = pending, nil
		log(roster, pending.offer, "offer", nil)
		log(roster, pending.offer, "choice", "full")
		command(roster, pane, "radar-uncompact full", run, function(current: any): boolean
			return s.held[pane] == pending and restored(current, pending.session, summary.id) ~= nil
		end, function()
			deliver(roster, pane, pending)
		end, function()
			s.full_failed[pane] = summary.id
			if s.held[pane] == pending then
				V.cancel(roster, pane)
				redraw(roster)
			end
		end, nil, "Full context not confirmed; the message stays in the field")
		redraw(roster)
		return true
	end
	s.sequence += 1
	local id = tostring(roster.pane) .. ":" .. tostring(tern.now()) .. ":" .. tostring(s.sequence)
	pending = { id = id, text = text, session = agent.omp_session, compaction = f.summary.id,
		stage = "waiting", send = send, command = run, draft_text = draft_text(roster.ui, pane) }
	s.held[pane], s.pop[pane] = pending, nil
	Kv.set(tern, Bridge.request_key(roster.pane), { id = id, at = os.time(), pane = pane,
		window = agent.window or (if roster.list ~= nil then roster.list.window else "main"),
		session_id = agent.omp_session, session_file = agent.session_file, compaction_id = f.summary.id,
		compaction = f.summary, message = text })
	pcall(function() roster.cx:open(C.act_url(roster.pane)) end)
	local started = tern.now()
	local function look()
		if s.held[pane] ~= pending then return end
		if not valid(roster, pane, pending) then V.cancel(roster, pane); redraw(roster); return end
		local result = get(Bridge.result_key(roster.pane))
		if type(result) == "table" and result.id == id and result.cancelled then V.cancel(roster, pane); redraw(roster); return end
		local decision = if type(result) == "table" and result.id == id then result.decision else nil
		if decision == nil and tern.now() - started < 8000 then tern.timer(100, look); return end
		-- A paused window must not strand the draft. This is the same pure rule,
		-- without Jev; the normal verdict and its eight-second timer are window-side.
		decision = decision or Cold.decide(f.summary :: Cold.Compaction, text, nil)
		Kv.set(tern, Bridge.request_key(roster.pane), nil)
		pending.offer = Cold.offer(f, agent, decision)
		s.last = { pane = pane, compaction = pending.compaction, text = text, decision = decision }
		log(roster, pending.offer, "offer", nil)
		if not pending.offer.offer_shown then
			log(roster, pending.offer, "choice", "keep")
			deliver(roster, pane, pending)
		else
			count(1, 0)
			pending.stage = "offer"
			redraw(roster)
		end
	end
	tern.timer(100, look)
	redraw(roster)
	return true
end

local function warns(ctx: any, agent: any, f: Cold.Facts): boolean
	return Cold.warns(f, data(ctx).settings)
end

-- "4m": how long the full context stays cached (Facts.undo).
local function cached_for(f: Cold.Facts, now: number): string
	return tostring(math.max(1, math.floor(((f.undo :: number) - now) / 60))) .. "m"
end

-- omp's compaction icon (`context.compaction`, the wand on omp's composer
-- meter) as its nerd-font glyph: the context line's note is text.
local COMPACT_GLYPH = "\u{f0068}"

-- The note takes the model's place, on the side of the line with more room
-- (cards.css `ar.context.model`): grey, never the cold warning's colour.
local function note_role(node: any): string
	return if (node.p.value or 0) > 0.5 then "ar.context.model.left" else "ar.context.model"
end

-- The agent's own cache: a crew lead's row carries its most urgent worker's
-- (lib/links.luau) and keeps its own as `own_cache`, as Cold.facts reads it.
local function own_cache(agent: any): any
	return if agent.own_lane ~= nil then agent.own_cache else agent.cache
end

-- The open card's context line (user, 2026-11-17, round 4 of the idle
-- compaction prototype: the words go here, not in the header, which keeps
-- its room for the title). Its note on the right says what Radar knows about
-- the context beyond its size:
--   the model, as before;
--   in the cache's last quarter, before omp compacts it while idle, when:
--     "✦ compacts in 9m";
--   after the compaction, while the full context is still cached behind the
--   summary, grey ("make it grey while cached"): "✦ compacted 420K→37K ·
--   full context 5m"; a tap opens the choices;
--   once a send pays for the cache, the cold note in the warning colour
--   (cold.css), as before: "summary 420K→37K", "cold 369K".
function V.line(ctx: any, agent: any): any
	local node = U.context_line(agent.context, agent.context_total, ModelRole.label(ctx.model_roles, agent.current_model, agent.model_role, ctx.model_cycle))
	local f = facts(ctx, agent)
	if f ~= nil and warns(ctx, agent, f) then
		local summary = f.summary
		if summary ~= nil and f.undo ~= nil then
			node.p.role = note_role(node)
			node.p.total = COMPACT_GLYPH .. " compacted " .. Cold.short(summary.before) .. "→" .. Cold.short(summary.after) .. " · full context " .. cached_for(f, ctx.now)
		else
			-- The cold note takes the right end as before, so the line drops its model role.
			node.p.role = "ar.context"
			node.p.total = if summary ~= nil then "summary " .. Cold.short(summary.before) .. "→" .. Cold.short(summary.after) else "cold " .. Cold.short(f.tokens)
		end
		node.p.title = (if summary ~= nil then "summary · idle remote compaction, no turn since · " else "cold · next send ")
			.. Cold.short(f.tokens) .. (if f.here.price ~= nil then " ≈ " .. Cold.money(f.here.price) else " tokens")
			.. (if f.undo ~= nil then " · full context cached for " .. cached_for(f, ctx.now) else "")
		node.p.actions = { click = "cold-pop=" .. tostring(agent.pane) }
		return node
	end
	local cache = own_cache(agent)
	local at = if type(cache) == "table" then cache.compacts_at else nil
	local deadline = if type(cache) == "table" then cache.deadline else nil
	local ttl = if type(cache) == "table" then cache.ttl else nil
	if at ~= nil and deadline ~= nil and ttl ~= nil and at < deadline and deadline - ctx.now <= ttl / 4 then
		local until_s = at - ctx.now
		node.p.role = note_role(node)
		-- Past its point omp has not compacted yet (it waits while a draft sits in its editor).
		node.p.total = COMPACT_GLYPH .. (if until_s >= 60 then " compacts in " .. tostring(math.floor(until_s / 60)) .. "m"
			elseif until_s > 0 then " compacts in under a minute" else " compaction due")
	end
	return node
end

local function price(p: Cold.Prices, n: number?, tokens: number): string
	return if n ~= nil then Cold.money(n) else Cold.short(tokens) .. " tokens"
end

-- Each choice's name and what the agent keeps after it. After a summary the
-- rewinds sit under "Replace the summary:" (user, 2026-11-17: design A2 of
-- the cold-pop prototype; benchmark 9 in prototype/cold/NOTES.md for why shake
-- is only the fallback when snapcompact refuses).
local NAMES = { snap = "Snapcompact", full = "Full context", shake = "Shake", snapcompact = "Snapcompact", compact = "Compact", handoff = "Hand off" }
local KEEPS = { snap = "Retains most detail", full = "Retains everything" }

local function option(pane: number, way: any, p: Cold.Prices, move: boolean, decision: Cold.Decision?, sub: string?): any
	local best = decision ~= nil and way.id == decision.rule
	local top = { U.text("ar-cold-opt-l", way.label, "l") }
	if best then table.insert(top, U.text("ar-cold-tag", "Recommended", "tag")) end
	local left = { U.div("ar-cold-opt-top", top, "top") }
	if sub ~= nil then table.insert(left, U.text("ar-cold-opt-s", sub, "s")) end
	if best and decision ~= nil then table.insert(left, U.text("ar-cold-opt-why", decision.reason, "why")) end
	return U.el("button", { key = "w-" .. way.id, class = "ar-cold-opt" .. (if best then " is-best" else "") .. (if way.off then " is-off" else ""),
		title = Cold.short(way.after) .. " after" .. (if way.estimate then " (estimate)" else ""), disabled = way.off,
		actions = if not way.off then { click = "cold-go=" .. pane .. ":" .. way.id .. ":" .. (if move then "move" else "stay") } else nil }, {
		U.icon(way.icon), U.div("ar-cold-opt-b", left, "b"),
		U.div("ar-cold-opt-r", { U.text("ar-cold-now", (if way.estimate and way.price ~= nil then "≈" else "") .. price(p, way.price, way.after), "now"),
			-- The context the next send carries (user, 2026-11-17: "more important than room").
			U.text("ar-cold-after", (if way.estimate then "≈" else "") .. Cold.short(way.after) .. " after", "after") }, "r"),
	})
end

local function decision_of(ctx: any, agent: any, f: Cold.Facts): Cold.Decision?
	local s, pane = state(ctx.ui), agent.pane
	local text = draft_text(ctx.ui, pane)
	if s.last ~= nil and s.last.pane == pane and s.last.compaction == (if f.summary ~= nil then f.summary.id else "") and s.last.text == text then return s.last.decision end
	return if f.summary ~= nil then Cold.decide(f.summary, text, nil) else nil
end

local function popup(ctx: any, agent: any, f: Cold.Facts): { any }
	local s, pane = state(ctx.ui), agent.pane
	local move = s.alt[pane] == true and f.cheaper ~= nil
	local p = if move and f.cheaper ~= nil then f.cheaper else f.here
	-- The cached full context is the agent's own model's: not on the cheaper tab.
	local decision = (if not move then Cold.decide_full(f, draft_text(ctx.ui, pane)) else nil) or decision_of(ctx, agent, f)
	local title = if f.undo ~= nil and not move then "Idle summary: the full context is cached for " .. cached_for(f, ctx.now) else "Cold cache: pick what to send"
	local out: { any } = { U.div("ar-cold-head", { U.text("ar-cold-title", title, "t"),
		U.el("button", { key = "close", class = "ar-cold-x", title = "Close", actions = { click = "cold-pop=" .. pane } }, { U.icon("x") }) }, "head") }
	-- omp's goal list ends with the current task ("**Done earlier …**" comes first).
	local goals = if f.summary ~= nil then f.summary.goals else {}
	if #goals > 0 then table.insert(out, U.div("ar-cold-goal", { U.md(goals[#goals], "md") }, "goal")) end
	if f.cheaper ~= nil then
		-- Role first; the move tab discloses its model, another than the
		-- agent's (user, 2026-11-17: "role first, and disclose model when
		-- relevant").
		local d = data(ctx)
		local here = ModelRole.label(if type(d.roles) == "table" then d.roles else nil, agent.current_model, agent.model_role, d.order) or f.here.model.name
		local tabs = {}
		for _, alt in { false, true } do
			local q = if alt then f.cheaper else f.here
			if q ~= nil then
				local label = if alt then f.role or q.model.name else here
				local selector = if alt and f.role ~= nil and type(d.roles) == "table" then d.roles[f.role] else nil
				local sub = if alt then (if type(selector) == "string" then ModelRole.runs(selector) else ModelRole.name(q.key))
					else ModelRole.name(agent.current_model or q.key) .. (if agent.effort ~= nil then ":" .. agent.effort else "")
				table.insert(tabs, U.el("button", { key = if alt then "move" else "stay", class = "ar-cold-tab" .. (if alt == move then " is-on" else ""),
					title = if alt then "Switch to " .. label .. " (" .. sub .. ") before the step" else "The agent's role and model now",
					actions = { click = "cold-alt=" .. pane .. ":" .. (if alt then "1" else "0") } }, {
					U.text("ar-cold-tab-l", label, "l"), U.text("ar-cold-tab-s", sub, "s"),
				}))
			end
		end
		table.insert(out, U.div("ar-cold-tabs", tabs, "tabs"))
	end
	local keep = { id = "keep", label = if f.summary ~= nil then "Keep the summary" elseif move then "Switch to " .. (f.role or "it") else "Send as is",
		icon = "check", after = f.tokens, price = p.price, estimate = false, off = not p.fits }
	local keep_sub = nil
	if f.summary ~= nil then
		keep_sub = "Goal, progress, next steps"
		if f.summary.cover ~= nil then keep_sub ..= " · " .. math.floor(f.summary.cover * 100 + 0.5) .. "% of recent names and paths" end
	end
	local opts = { option(pane, keep, p, move, decision, keep_sub) }
	if f.summary ~= nil and #p.ways > 0 then table.insert(opts, U.text("ar-cold-group", "Replace the summary:", "group")) end
	for _, way in p.ways do
		local sub = KEEPS[way.id]
		if sub == nil and way.later ~= nil then sub = "Then " .. Cold.money(way.later) .. " to send" end
		table.insert(opts, option(pane, { id = way.id, label = NAMES[way.id] or way.label, icon = way.icon, after = way.after, price = way.price, estimate = way.estimate, off = way.off }, p, move, decision, sub))
	end
	table.insert(out, U.div("ar-cold-opts", opts, "opts"))
	return out
end

local function find(nodes: { any }, key: string): (any, number?)
	for i, node in nodes do if type(node) == "table" and node.p ~= nil and node.p.key == key then return node, i end end
	return nil, nil
end

function V.decorate(ctx: any, agent: any, out: { any })
	local s, pane = state(ctx.ui), agent.pane
	local pending = s.held[pane]
	if pending ~= nil then
		local reply = find(out, "reply")
		local send = if reply ~= nil then find(reply.c or {}, "send") else nil
		if send ~= nil then
			if pending.stage == "offer" then send.p.actions = { click = "cold-default=" .. pane }
			else send.p.class = (send.p.class or "") .. " is-flying"; send.p.actions = nil end
		end
		if pending.stage == "offer" or pending.stage == "compacting" then
			local offer = pending.offer
			local extra = math.max(0, (offer.price.snap or 0) - (offer.price.keep or 0))
			local busy = pending.stage == "compacting"
			local row = U.div("ar-cold-held", {
				U.div("ar-cold-held-question", { if busy then U.wait_glyph("shrink", "Snapcompact before the held send", "g") else U.icon("sparkle"),
					U.text("ar-cold-held-t", (if offer.arm == "flip" and offer.rule == "keep" then offer.reason else "Replace the summary with snapcompact? " .. offer.reason) .. " · +" .. Cold.money(extra) .. (if offer.snap_est ~= nil then " · ≈" .. Cold.short(offer.snap_est) .. " after" else ""), "t") }, "question"),
				U.div("ar-cold-held-actions", {
					U.el("button", { key = "snap", class = "ar-cold-held-button" .. (if offer.default == "snap" then " is-default" else ""), disabled = busy, actions = if not busy then { click = "cold-choice=" .. pane .. ":snap" } else nil }, { U.text("ar-cold-held-label", "replace, then send") }),
					U.el("button", { key = "keep", class = "ar-cold-held-button" .. (if offer.default == "keep" then " is-default" else ""), disabled = busy, actions = if not busy then { click = "cold-choice=" .. pane .. ":keep" } else nil }, { U.text("ar-cold-held-label", "keep the summary") }),
				}, "actions"),
			}, "quick")
			local _, at = find(out, "quick")
			if at ~= nil then out[at] = row else local _, before = find(out, "reply"); table.insert(out, before or (#out + 1), row) end
		end
		if pending.stage == "restoring" then
			-- The cached full context comes back before the send (Cold.decide_full).
			local row = U.div("ar-cold-held", {
				U.div("ar-cold-held-question", { U.wait_glyph("revert", "Restoring the full context before the held send", "g"),
					U.text("ar-cold-held-t", "Restoring the full context, then sending · " .. pending.offer.reason, "t") }, "question"),
			}, "quick")
			local _, at = find(out, "quick")
			if at ~= nil then out[at] = row else local _, before = find(out, "reply"); table.insert(out, before or (#out + 1), row) end
		end
	end
	local f = facts(ctx, agent)
	if f == nil or not warns(ctx, agent, f) then return end
	local _, at = find(out, "ctx")
	if at ~= nil then
		local kids = { U.el("button", { key = "hit", class = "ar-cold-hit", title = "Context choices", actions = { click = "cold-pop=" .. pane } }) }
		table.insert(out, at + 1, U.div("ar-cold-anchor", kids, "cold"))
		if s.pop[pane] then table.insert(out, at + 2, U.div("ar-cold-pop" .. (if f.summary ~= nil then " has-summary" else ""), popup(ctx, agent, f), "cold-pop")) end
	end
end

local function segments(name: string, current: any, options: { { any } }): any
	local kids = {}
	for _, option in options do table.insert(kids, U.button(tostring(option[1]), option[2], "cold-set=" .. name .. ":" .. tostring(option[1]), { class = "ar-choice" .. (if current == option[1] then " is-primary" else "") })) end
	return U.div("ar-choice-segments", kids, "segments")
end

function V.settings_rows(ctx: any): { any }
	local settings = data(ctx).settings
	local raw = get(Cold.COUNTS_KEY)
	local counts = if type(raw) == "table" then raw else {}
	return { U.text("ar-cold-learning", "Recommendations: " .. tostring(counts.shown or 0) .. " shown · " .. tostring(counts.accepted or 0) .. " accepted", "cold-counts"),
		U.div("ar-set ar-choice-setting ar-cold-setting", {
			U.div("ar-set-b", { U.text("ar-set-l", "Cold cache warning"), U.text("ar-set-h", "Warn when the next send costs this much; cards with a summary always show their choices") }, "b"),
			U.div("ar-set-r", { segments("cost", settings.cost, { { 0, "Off" }, { 0.5, "$0.50" }, { 1, "$1" }, { 2, "$2" }, { 5, "$5" } }) }, "r"),
		}, "cold-cost") }
end

function V.act(roster: any, act: string, value: string?, run: (string, string?) -> ()): boolean
	local s = state(roster.ui)
	if act == "cold-choice" then
		local pane, choice = string.match(value or "", "^(%d+):(%a+)$")
		if pane ~= nil and choice ~= nil then V.choose(roster, tonumber(pane) :: number, choice) end
	elseif act == "cold-default" then
		local pane = tonumber(value)
		if pane ~= nil and s.held[pane] ~= nil and s.held[pane].offer ~= nil then V.choose(roster, pane, s.held[pane].offer.default) end
	elseif act == "cold-pop" then
		local pane = tonumber(value)
		if pane ~= nil then s.pop[pane] = not s.pop[pane] or nil end
	elseif act == "cold-alt" then
		local pane, alt = string.match(value or "", "^(%d+):([01])$")
		if pane ~= nil then s.alt[tonumber(pane)] = alt == "1" end
	elseif act == "cold-set" then
		local settings = Cold.settings(get(Cold.SETTINGS_KEY))
		local name, choice = string.match(value or "", "^(%a+):(.+)$")
		if name ~= nil then (settings :: any)[name] = tonumber(choice) or choice end
		Kv.shared(tern, Cold.SETTINGS_KEY, Cold.settings(settings))
	elseif act == "cold-go" then
		local pane_text, way_id, where = string.match(value or "", "^(%d+):(%a+):(%a+)$")
		local pane = tonumber(pane_text)
		local agent = if pane ~= nil then agent_of(roster, pane) else nil
		local f = if agent ~= nil then facts(context(roster), agent) else nil
		if f == nil or pane == nil then return true end
		V.cancel(roster, pane)
		local p = if where == "move" and f.cheaper ~= nil then f.cheaper else f.here
		local chosen = nil
		for _, way in p.ways do if way.id == way_id and not way.off then chosen = way end end
		if way_id ~= "keep" and chosen == nil then return true end
		local session, cid = agent.omp_session, if f.summary ~= nil then f.summary.id else nil
		local function apply()
			local current = agent_of(roster, pane)
			if current == nil or current.omp_session ~= session then return end
			if cid ~= nil then
				local summary = Cold.summary(current.compaction)
				if summary == nil or summary.id ~= cid then return end
				local logged = Cold.offer({ tokens = f.tokens, summary = f.summary, here = p }, agent, Cold.decide(f.summary :: Cold.Compaction, draft_text(roster.ui, pane), nil))
				logged.offer_shown = false
				log(roster, logged, "popup", way_id)
			end
			if chosen ~= nil and chosen.id == "snap" and cid ~= nil then
				snap_or_shake(roster, pane, session, cid, function(text) run("cmd", pane .. ":" .. text) end, function(): boolean return true end,
					function() redraw(roster) end, function() redraw(roster) end, "Snapcompact not confirmed")
			elseif chosen ~= nil then run("cmd", pane .. ":" .. chosen.cmd) end
		end
		if p ~= f.here and f.role ~= nil then
			-- The move goes as the menu's role switch does: omp's Ctrl+P, so
			-- omp records the role (lib/role_switch.luau); the step follows
			-- once the session is on the role.
			local role, d = f.role :: string, data(context(roster))
			run("role-switch", pane .. ":" .. role)
			local start = tern.now()
			local function look()
				local current = agent_of(roster, pane)
				if current == nil or current.omp_session ~= session then redraw(roster); return end
				if ModelRole.current(if type(d.roles) == "table" then d.roles else nil, current.current_model, current.model_role, d.order) == role then apply(); return end
				if tern.now() - start > 30000 then redraw(roster); return end
				tern.timer(300, look)
			end
			tern.timer(300, look)
		else apply() end
		s.pop[pane] = nil
	else return false end
	return true
end

function V.key(roster: any, key: any, edit: (number) -> ()): boolean
	if type(key) ~= "table" or roster.ui.sheet ~= nil then return false end
	local s, pane = state(roster.ui), C.open_pane(roster.ui)
	local pending = if pane ~= nil then s.held[pane] else nil
	if pending ~= nil and pane ~= nil then
		if key.name == "escape" then V.cancel(roster, pane); edit(pane); redraw(roster); return true end
		if ReturnKey.submit(key, true) then
			if pending.stage == "offer" then V.choose(roster, pane, pending.offer.default) end
			return true
		end
		if roster.ui.editing == pane and (key.text ~= nil or key.name == "backspace" or key.name == "delete" or key.name == "paste") then V.cancel(roster, pane) end
	end
	if key.name == "escape" and next(s.pop) ~= nil then s.pop = {}; redraw(roster); return true end
	return false
end

function V.held(ui: any, pane: number): boolean
	local pending = state(ui).held[pane]
	return pending ~= nil and pending.stage ~= "waiting"
end

-- The choices show over this open card: its text dims behind them (cold.css).
function V.popped(ctx: any, agent: any): boolean
	if not state(ctx.ui).pop[agent.pane] then return false end
	local f = facts(ctx, agent)
	return f ~= nil and warns(ctx, agent, f)
end

return V
