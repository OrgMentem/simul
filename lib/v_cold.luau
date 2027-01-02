--!strict
-- The cold choices: the context line's note, the choices, the plan for the
-- next send, the held send and its steps. Runtime state belongs to one
-- roster UI and never survives a reload as a send.
--
-- The choices themselves are lib/compact_sheet.luau's sheet (user,
-- 2026-12-13, design A of the compaction prototype). They run nothing: a
-- pick is the plan for the next send (`cold-pick`). The context line names
-- it; Send runs it in order (the step, then the message) and asks nothing.
-- With omp's idle summary, a send with no plan, while the full context is
-- still cached, asks with the cost and room recommendation
-- (Cold.decide_warm); otherwise the judge decides and the `ask` setting says
-- whether Simul asks (every time, when unsure, never) or follows the
-- recommendation. A cold card without the summary sends as omp would
-- (omp's own cold step runs first) unless a pick says otherwise (V.hold,
-- `run_choice`). The reply field shows a held send (V.step, V.waiting).
local Cold = require("./cold")
local U = require("./ui")
local Reply = require("./reply")
local Kv = require("./kv")
local Bridge = require("./cold_window")
local Gone = require("./gone")
local Moves = require("./moves")
local ReturnKey = require("./return_key")
local C = require("./contracts")
local ModelRole = require("./model_role")
local SendFold = require("./send_fold")
local require = require("./once")(function(path: string): any return (require(path)) end)
local V = {}
local states: { [any]: any } = setmetatable({}, { __mode = "k" }) :: any

local function state(ui: any): any
	if states[ui] == nil then states[ui] = { pop = {}, held = {}, bypass = {}, full_failed = {}, plan = {}, choice = {}, prices = {}, sequence = 0 } end
	return states[ui]
end

-- The state a view reads: the roster's own `ui` (`ctx.ui_root`), so a crew
-- tab, which draws its member with a copy of `ui` (Crew.card), reads the
-- state the roster's acts (V.act) write, as lib/v_drawer.luau does.
local function view_state(ctx: any): any
	return state(ctx.ui_root or ctx.ui)
end

local function get(key: string): any
	if tern == nil then return nil end
	local ok, value = pcall(tern.kv.get, key)
	return if ok then value else nil
end

local function data(ctx: any): any
	if ctx.cold == nil then
		ctx.cold = { settings = Cold.settings(get(Cold.SETTINGS_KEY)), catalog = get(Cold.CATALOG_KEY) }
	end
	return ctx.cold
end

local function facts(ctx: any, agent: any): Cold.Facts?
	return Cold.facts(agent, ctx.now, data(ctx).catalog)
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
	local command = 'umask 077; mkdir -p "$HOME/.local/share/simul" && cat >> "$HOME/.local/share/simul/cold-offers.jsonl"'
	if sandbox then
		local path = tern.plugin.data .. "/cold-offers.jsonl"
		command = "umask 077; cat >> '" .. string.gsub(path, "'", "'\\''") .. "'"
	end
	local ok = pcall(tern.process.run, { "/bin/sh", "-c", command }, { stdin = line, timeout_ms = 3000 }, function(result: any)
		if result.status ~= 0 then tern.log.warn("simul: cannot append cold-return event") end
	end)
	if not ok then tern.log.warn("simul: cannot start cold-return log append") end
end

-- The counters in Settings › Replies (Cold cache): sends with the idle summary and no
-- plan, the ones Simul asked about, and the recommendations taken.
local function count(shown: number, accepted: number, sends: number)
	local function n(v: any): number return if type(v) == "number" then v else 0 end
	local stored, why = Kv.change(tern, Cold.COUNTS_KEY, function(raw: any): any
		local before = if type(raw) == "table" then raw else {}
		return { shown = n(before.shown) + shown, accepted = n(before.accepted) + accepted, sends = n(before.sends) + sends }
	end)
	if not stored then tern.log.warn("simul: cannot count a cold return", tostring(why)) end
end

local function restore_text(roster: any, pane: number, text: string)
	local draft = roster.ui.drafts[tostring(pane)]
	if draft ~= nil and draft.buf.text == "" then Reply.replace(draft, text) end
end

-- Whether the field's own message waits there.
function V.own(ui: any, pane: number): boolean
	local pending = state(ui).held[pane]
	return pending ~= nil and pending.own == true
end

-- Whether a send of `pane`'s card waits on the cold cache.
function V.pending(ui: any, pane: number): boolean
	return state(ui).held[pane] ~= nil
end

-- `why`: a quick reply that waited and is not in the field says it did not go.
function V.cancel(roster: any, pane: number, why: string?)
	local s = state(roster.ui)
	local pending = s.held[pane]
	if pending ~= nil and pending.offer ~= nil and not pending.chosen then log(roster, pending.offer, "choice", "cancel") end
	if pending ~= nil then
		-- A send drawn for a turn the card no longer asks (`still`: a quick
		-- reply's option or a sign-in's done) leaves no text behind.
		if pending.still == nil or pending.still() then restore_text(roster, pane, pending.text) end
		local draft = roster.ui.drafts[tostring(pane)]
		if why ~= nil and not pending.own and (draft == nil or draft.buf.text ~= pending.text) then
			roster.ui.notice = { text = Reply.lost(pending.text, why, roster.ui.drafts[tostring(pane)]), expires = os.time() + 4 }
		end
		if draft ~= nil and roster.list ~= nil and agent_of(roster, pane) == nil and not Reply.in_flight(draft) then Reply.unhold(draft, nil, Reply.absent(roster.list, pane)) end
		local request = get(Bridge.request_key(roster.pane))
		if type(request) == "table" and request.id == pending.id then Kv.set(tern, Bridge.request_key(roster.pane), nil) end
		-- The drawer that held the message closes with it.
		if pending.stage == "offer" then s.pop[pane] = nil end
		SendFold.release(roster, pane, false)
	end
	s.held[pane], s.bypass[pane] = nil, nil
end

local function draft_text(ui: any, pane: number): string
	local draft = ui.drafts[tostring(pane)]
	return if draft ~= nil then Reply.typed(draft) else ""
end

local function valid(roster: any, pane: number, pending: any): boolean
	if state(roster.ui).held[pane] ~= pending then return false end
	if pending.still ~= nil and not pending.still() then return false end
	local agent = agent_of(roster, pane)
	local summary = if agent ~= nil then Cold.summary(agent.compaction) else nil
	local draft = roster.ui.drafts[tostring(pane)]
	if (if draft ~= nil then Reply.typed(draft) else "") ~= pending.draft_text then return false end
	return agent ~= nil and agent.omp_session == pending.session and summary ~= nil and summary.id == pending.compaction
		and agent.state == "idle" and Cold.cold(agent, os.time())
end

-- `stop` without the card's fold.
local function ended(roster: any, pane: number, reason: string?)
	local pending = state(roster.ui).held[pane]
	local told = pending ~= nil and (pending.still == nil or pending.still()) and draft_text(roster.ui, pane) == pending.draft_text
	V.cancel(roster, pane, if pending ~= nil and draft_text(roster.ui, pane) ~= pending.draft_text then "the draft changed" else nil)
	local draft = roster.ui.drafts[tostring(pane)]
	if told and agent_of(roster, pane) == nil then
		-- Its card is gone too.
		roster.ui.notice = { text = Reply.lost(pending.text, Reply.absent(roster.list, pane), draft), expires = os.time() + 4 }
		if draft ~= nil and draft.buf.text == pending.text then draft.told = pending.text end
		return
	end
	if not told or draft == nil or Reply.in_flight(draft) then return end
	local warned = draft.state ~= "draft" and draft.state ~= "sent" and draft.state ~= "done"
	if warned and draft.id ~= pending.last then return end
	local why = reason or "the session changed or could not be read"
	if draft.buf.text == pending.text or (pending.own and draft.predicted == nil and Reply.text(draft) ~= "") then
		-- One that may have arrived still asks before another send.
		if draft.state == "unconfirmed" then return end
		Reply.keep_guess(draft)
		draft.state, draft.detail, draft.failed_at = "failed", "Not sent: " .. why .. ". Send it again", os.time()
		-- The message that goes first leaves this said (Reply.action).
		if reason ~= nil then Reply.doubt(draft) end
	else
		roster.ui.notice = { text = Reply.lost(pending.text, why, roster.ui.drafts[tostring(pane)]), expires = os.time() + 4 }
	end
end

-- Ends a held send that its agent's session no longer fits (or for `reason`),
-- and says so: on the field when it holds the message, else in a notice. Your
-- own edit of the field, or a turn that asks no more (`still`), ends it with
-- no word; the outcome of a step's command (another send than `last`) says its
-- own. A card that folded at its step shows again; when you are on another
-- card by then, a notice says why.
local function stop(roster: any, pane: number, reason: string?)
	local unseen = SendFold.release(roster, pane, true)
	ended(roster, pane, reason)
	if unseen then SendFold.tell(roster, pane) end
end

-- The agent's last turn's calls (a lower bound of the work ahead), wired by
-- the roster (the transcript, or the fixture); nil when unknown.
V.calls = function(_pane: number): number? return nil end

-- A way's price for the next send, or nil.
local function price_of(f: Cold.Facts, way: string): number?
	if way == "keep" then return f.here.price end
	for _, w in f.here.ways do if w.id == way then return w.price end end
	return nil
end

-- Apply the same limit as the Full context row, including on an old press.
local function full_fits(f: Cold.Facts): boolean
	for _, way in f.here.ways do
		if way.id == "full" then return not way.off end
	end
	return false
end

-- A fork can keep the same summary id in a different session on this pane.
local function same_summary(saved: any, session: string?, id: string?): boolean
	return saved ~= nil and id ~= nil and saved.session == session and saved.summary == id
end

-- What a send held to ask recommends at these facts: by cost and room while
-- the full context is cached (Cold.decide_warm; not once a restore of this
-- summary went unconfirmed), else the judge's verdict or the plain rule.
local function recommend(s: any, pane: number, f: Cold.Facts, pending: any): Cold.Decision
	local summary = f.summary :: Cold.Compaction
	local warm = if not same_summary(s.full_failed[pane], pending.session, summary.id) then Cold.decide_warm(f, pending.text, V.calls(pane)) else nil
	local decision = warm or pending.judged or Cold.decide(summary, pending.text, nil)
	if pending.lapsed then
		decision = table.clone(decision)
		decision.reason = pending.lapsed .. " " .. decision.reason
	end
	return decision
end

-- The words of a held send's verdict: its recommendation and the reason.
local function said(offer: any): string
	return offer.rule .. "\1" .. offer.reason
end

local function money(n: number?): string
	return if n ~= nil then Cold.money(n) else "?"
end

-- The sheet drew `rows` (lib/compact_sheet.luau), their prices on screen
-- while `priced`. A plan keeps the price drawn here; a held send's press
-- answers this drawing, and a change in it starts the pause before one acts.
function V.drew(ui: any, pane: number, rows: { any }, priced: boolean)
	local s = state(ui)
	local prices: { [string]: number } = {}
	for _, r in rows do prices[r.id] = r.cost end
	s.prices[pane] = prices
	local pending = s.held[pane]
	if pending == nil or pending.stage ~= "offer" then return end
	local words = said(pending.offer)
	-- No words yet: the sheet appears by itself (the judge's late answer), so
	-- its first drawing starts the pause, as a change does.
	local changed = words ~= pending.words
	pending.appeared = pending.words == nil or pending.appeared and not changed
	if priced and pending.seen ~= nil then
		for id, price in prices do changed = changed or money(price) ~= money(pending.seen[id]) end
	end
	if changed then pending.changed_at = tern.now() end
	pending.words, pending.seen = words, if priced then prices else nil
end

-- Why a press of the held send's sheet was refused: the sheet says so.
function V.refused(ui: any, pane: number): string?
	local pending = state(ui).held[pane]
	return if pending ~= nil then pending.refused else nil
end

-- A held send's sheet can stay open while the cache expires or the model
-- changes: its recommendation follows the facts.
local function refresh(s: any, pane: number, f: Cold.Facts, agent: any, pending: any)
	local offer = Cold.offer(f, agent, recommend(s, pane, f, pending))
	offer.offer_shown = true
	pending.offer = offer
end

function V.sync(roster: any)
	local s = state(roster.ui)
	for pane, pending in s.held do
		if pending.stage ~= "offer" then continue end
		-- A pane the list lacks keeps its hold until it is gone, or until its
		-- agent has another pane: its draft moves only with no hold.
		if agent_of(roster, pane) == nil then
			local ok, raw = pcall(tern.kv.get, Moves.KEY)
			local moved = ok and (Moves.read(raw, os.time()))[pane] ~= nil
			if not moved and not Gone.is(roster.absent, roster.list, pane, os.time(), tern) then continue end
		end
		if not valid(roster, pane, pending) then stop(roster, pane); continue end
		local agent = agent_of(roster, pane)
		local f = facts(context(roster), agent)
		if f ~= nil and f.summary ~= nil then refresh(s, pane, f, agent, pending) end
	end
end

local function deliver(roster: any, pane: number, pending: any)
	local s = state(roster.ui)
	if s.held[pane] ~= pending then return end
	-- Never to another omp session, also after a wait.
	local agent = agent_of(roster, pane)
	if agent == nil or agent.omp_session ~= pending.session then
		stop(roster, pane)
		redraw(roster)
		return
	end
	-- It asks now: the message is no answer. It stays in the reply field.
	if agent.state == "waiting_input" then
		stop(roster, pane, "the agent asks something now")
		redraw(roster)
		return
	end
	-- The card asks something else now (`still`): the send goes nowhere and
	-- leaves neither its text nor a bypass behind. So does a field that
	-- changed with no key of V.key's (an image, a long paste, a quote): it
	-- ends the hold as your own edit does, and keeps all.
	local draft = roster.ui.drafts[tostring(pane)]
	-- An image on its way into the field: it ends the hold if it comes
	-- (roster.luau `attach_token`).
	if draft ~= nil and roster.pasting ~= nil and roster.pasting[draft.buf] ~= nil then
		tern.timer(150, function() deliver(roster, pane, pending) end)
		return
	end
	local changed = draft_text(roster.ui, pane) ~= pending.draft_text
	if changed or pending.still ~= nil and not pending.still() then
		V.cancel(roster, pane, if changed then "the draft changed" else nil)
		redraw(roster)
		return
	end
	s.held[pane], s.bypass[pane] = nil, pending.text
	restore_text(roster, pane, pending.text)
	-- You confirmed your own message before its step: its warning asks no more.
	local own = roster.ui.drafts[tostring(pane)]
	if pending.own and own ~= nil then own.doubt = nil end
	pending.send(pending.text)
	-- The roster kept the message (the agent works now, or its list is old):
	-- the card that folded at the step shows it. A send that went, or that
	-- still waits for its move note, has the fold.
	local now_draft = roster.ui.drafts[tostring(pane)]
	if (now_draft == nil or not Reply.in_flight(now_draft)) and SendFold.release(roster, pane, true) then SendFold.tell(roster, pane) end
	redraw(roster)
end

-- Keep the draft intact. Require both the command receipt and fresh feed facts
-- before a second command or the held message can follow it. Once the hold has
-- ended (`live`), the wait ends too and says nothing: the command's own
-- receipt settles the draft.
local function command(roster: any, pane: number, text: string, run: (string) -> (), live: () -> boolean, ready: (any) -> boolean, done: () -> (), failed: () -> (), timeout_ms: number?, timeout_detail: string?)
	local before, agent = roster.ui.drafts[tostring(pane)], agent_of(roster, pane)
	local session = if agent ~= nil then agent.omp_session else nil
	if before ~= nil and Reply.in_flight(before) then failed(); return end
	run(text)
	local draft = roster.ui.drafts[tostring(pane)]
	local id = if draft ~= nil then draft.id else nil
	if id == nil then failed(); return end
	-- The step goes as a prompt: its `sent` leaves a warning kept for the
	-- field's text alone (Reply.on_ack), or it would end this wait.
	(draft :: any).stepping = id
	local start = tern.now()
	local function look()
		local current = roster.ui.drafts[tostring(pane)]
		if not live() then
			if current ~= nil and current.stepping == id then current.stepping = nil end
			return
		end
		if current == nil or current.id ~= id then failed(); return end
		if not Reply.in_flight(current) and current.state ~= "sent" then failed(); return end
		if tern.now() - start >= (timeout_ms or 30000) then
			current.state, current.detail = "unconfirmed", timeout_detail or "Context change not confirmed; the message stays in the field"
			failed()
			return
		end
		if current.state == "sent" and current.last_sent == "/" .. text then
			local now_agent = agent_of(roster, pane)
			if ready(now_agent) then done(); return end
			-- Another session never gets the message: no wait for the timeout.
			if now_agent ~= nil and now_agent.omp_session ~= nil and now_agent.omp_session ~= session then failed(); return end
		end
		tern.timer(150, look)
	end
	tern.timer(150, look)
end

-- The outcome of restoring summary `from` and running snapcompact:
-- a new snapcompact on the branch is `done` even from an older feed writer
-- without `restore`; `refused` leaves the full context, and Simul shakes it.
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
	command(roster, pane, Cold.UNCOMPACT_SNAP, run, live, function(agent: any): boolean
		return restored(agent, session, from) ~= nil
	end, function()
		if restored(agent_of(roster, pane), session, from) ~= "refused" then done(); return end
		command(roster, pane, "shake", run, live, function(agent: any): boolean
			return agent ~= nil and agent.omp_session == session
		end, done, failed, nil, detail)
	end, failed, nil, detail)
end

-- The plan picked in the drawer for the next send on this summary, or nil
-- (a plan for another summary goes).
local function plan_of(s: any, agent: any, f: Cold.Facts): any?
	local pl = s.plan[agent.pane]
	if pl ~= nil and not same_summary(pl, agent.omp_session, if f.summary then f.summary.id else nil) then
		s.plan[agent.pane] = nil
		return nil
	end
	return pl
end
-- Runs a plan for a held message, in order: the step, then the message. A
-- failure cancels and the message stays in the field.
local function run_plan(roster: any, pane: number, pending: any, plan: any)
	local s = state(roster.ui)
	pending.stage, pending.plan, pending.chosen = "compacting", plan, true
	local function live(): boolean return s.held[pane] == pending end
	local function fail() if live() then stop(roster, pane); redraw(roster) end end
	do
		if not live() then return end
		-- The step belongs to the summary it was picked for: another branch's cancels.
		local current = agent_of(roster, pane)
		local summary = if current ~= nil then Cold.summary(current.compaction) else nil
		if current == nil or current.omp_session ~= pending.session or summary == nil or summary.id ~= pending.compaction then fail(); return end
		pending.doing = plan.way
		redraw(roster)
		if plan.way == "keep" then deliver(roster, pane, pending)
		elseif plan.way == "snap" then
			snap_or_shake(roster, pane, pending.session, pending.compaction, pending.command, live, function() deliver(roster, pane, pending) end, fail)
		elseif plan.way == "full" then
			-- An unconfirmed restore of this summary sends the next try down
			-- the ordinary path, as V.hold's own restore does: its resend would
			-- wait on a confirmation.
			command(roster, pane, Cold.UNCOMPACT_FULL, pending.command, live, function(a: any): boolean
				return restored(a, pending.session, pending.compaction) ~= nil
			end, function() deliver(roster, pane, pending) end, function()
				s.full_failed[pane] = { session = pending.session, summary = pending.compaction }
				fail()
			end, nil, "Full context not confirmed; the message stays in the field")
		elseif plan.cmd ~= nil then
			-- A summary with no size before it offers the steps of a card with
			-- none (Cold.prices): the step's own command, then the message.
			command(roster, pane, plan.cmd, pending.command, live, function(a: any): boolean
				return a ~= nil and a.omp_session == pending.session
			end, function() deliver(roster, pane, pending) end, fail)
		else fail() end
	end
end

-- A choice's plan: the way, its summary, and the command of a way other
-- than keep, snap and full.
-- `drawn`: the way's price as the sheet showed it.
local function plan_for(f: Cold.Facts, way: string, drawn: number?): any
	local cmd = nil
	for _, w in f.here.ways do if w.id == way then cmd = w.cmd end end
	return { way = way, summary = (f.summary :: Cold.Compaction).id, cmd = cmd, price = drawn or price_of(f, way) }
end

-- A pick before the send of a cold card without the idle summary
-- (lib/compact_sheet.luau), and the command it runs first: `none` runs none.
-- omp 19.5 compacts such a card itself before a person's send (its idle
-- order's cold step); after the pick's own step, Simul cancels that through
-- omp's composer chip (`cold-skip`, lib/actions.luau), so only the pick runs.
-- The summary is `/compact remote`, which omp turns into its local summary
-- where the provider has no server compaction (a cold card never gets a
-- handoff: lib/compact_sheet.luau `summary_route`).
local CHOICE: { [string]: string } = {
	none = "", summary = "compact remote", spotlight = "compact spotlight", smolscan = "compact smolscan",
	snapcompact = "compact snapcompact", shake = "compact shake",
}

-- Runs a pick for a held message: its command, omp's cancel of its own
-- step, then the message. A failure cancels and the message stays in the
-- field.
local function run_choice(roster: any, pane: number, pending: any)
	local s = state(roster.ui)
	local function live(): boolean return s.held[pane] == pending end
	local function fail() if live() then stop(roster, pane); redraw(roster) end end
	local function send()
		if not live() then return end
		if s.perform ~= nil then s.perform("cold-skip", tostring(pane)) end
		deliver(roster, pane, pending)
	end
	local cmd = CHOICE[pending.plan.way]
	if cmd == nil or cmd == "" then send(); return end
	-- The command's outcome comes from omp's own run (lib/actions.luau); a
	-- compaction can take minutes.
	command(roster, pane, cmd, pending.command, live, function(a: any): boolean
		return a ~= nil and a.omp_session == pending.session
	end, send, fail, 300000, "Compaction not confirmed; the message stays in the field")
end

-- A choice for the message the drawer holds: it runs now, with the role tab.
local function pick_held(roster: any, pane: number, way: string)
	local s = state(roster.ui)
	local pending = s.held[pane]
	if pending == nil or pending.stage ~= "offer" then return end
	if not valid(roster, pane, pending) then stop(roster, pane); redraw(roster); return end
	local agent = agent_of(roster, pane)
	local f = if agent ~= nil then facts(context(roster), agent) else nil
	if f == nil or f.summary == nil then stop(roster, pane); redraw(roster); return end
	refresh(s, pane, f, agent, pending)
	if way == "full" and not full_fits(f) then
		pending.refused = "The full context no longer fits. Nothing was sent."
		redraw(roster)
		return
	end
	-- A press never runs words or a price the sheet has not shown, nor ones it
	-- changed to a moment ago: the press was for those before.
	local seen = if pending.seen ~= nil then pending.seen[way] else nil
	if pending.words ~= said(pending.offer) or seen ~= nil and money(seen) ~= money(price_of(f, way))
		or pending.changed_at ~= nil and tern.now() - pending.changed_at < C.LIMIT.approval_arm_ms then
		pending.refused = if pending.appeared then "This just appeared. Nothing was sent."
			else "The price or recommendation changed. Nothing was sent."
		redraw(roster)
		return
	end
	log(roster, pending.offer, "choice", way)
	if not pending.lapsed and way == pending.offer.rule then count(0, 1, 0) end
	s.pop[pane], s.plan[pane] = nil, nil
	run_plan(roster, pane, pending, plan_for(f, way))
end

-- The picked role or level (lib/role_switch.luau) that a message to `agent`
-- waits for, or nil when it can go. Once the switch is done, omp's feed says
-- where the session is some seconds before the list does. Only an idle summary
-- or a pick for the cold cache needs the list: the hold below asks by the cache of
-- the model there.
function V.switching(api: any, ui: any, agent: any, now: number): any?
	local RoleSwitch = require("./role_switch")
	local to, c = RoleSwitch.pending(agent, agent.pane), Cold.compaction(agent.compaction)
	if to == nil then
		-- No pick stands (omp refused it), but the list does not show its wake
		-- yet: nothing to be on, only the list to wait for.
		local woke = { level = false, session = agent.omp_session, woken = RoleSwitch.woken(agent.pane) }
		return if V.waking(api, ui, agent, woke, now) then woke else nil
	end
	if to.till == nil or agent.sleep == "asleep" or V.waking(api, ui, agent, to, now) or (c ~= nil and c.reason == "idle") or V.choice(ui, agent) ~= nil then return to end
	local live, idle = require("./feed").live(api, agent, now, RoleSwitch.since(agent, to.woken))
	return if RoleSwitch.on(live, to) and not idle then nil else to
end

-- Whether a message that waited for the switch `to` waits for this block's list
-- after the switch's wake, also when another Simul block already saw the pick
-- land. The send needs the awake row, not one from before the sleep (which can
-- lack the model too: its feed had ended), and the hold below the row's model
-- when there is an idle summary or a pick for the cold cache.
function V.waking(api: any, ui: any, agent: any, to: any, now: number): boolean
	if not require("./role_switch").behind(agent, to.woken) then return false end
	-- The first awake row can lack the session too, which the choice is for.
	local live, idle = require("./feed").live(api, agent, now, to.woken)
	return agent.sleep == "asleep" or agent.current_model ~= nil or (agent.listed_at ~= nil and agent.listed_at <= to.woken) or idle or V.choice(ui, live) ~= nil
end

-- Called before Reply.action creates a send record. The recommender runs in
-- the window, not the block that the phone shares with the Mac.
-- `still`: the send was drawn for one turn (roster.luau do_send); it is
-- checked again before the held message goes or comes back to the field.
-- `own`: the message is the field's own text, not a quick reply beside it.
-- `later`: no press of yours starts it now, so its sheet appears by itself.
function V.hold(roster: any, agent: any, text: string, send: (string) -> (), run: (string) -> (), still: (() -> boolean)?, own: boolean?, later: boolean?): boolean
	local s, pane = state(roster.ui), agent.pane
	if s.bypass[pane] == text then s.bypass[pane] = nil; return false end
	if C.is_command(text) or string.find(text, "%S") == nil or agent.state ~= "idle" then return false end
	-- The draft's last send: a step's command has another.
	local now_draft = roster.ui.drafts[tostring(pane)]
	local last = if now_draft ~= nil then now_draft.id else nil
	local pending = s.held[pane]
	if pending ~= nil then
		if pending.text ~= text then
			if pending.own and not own then stop(roster, pane, "another message went first") else V.cancel(roster, pane, "another message went first") end
		elseif pending.stage == "offer" then pick_held(roster, pane, pending.offer.default); return true
		else return true end
	end
	local f = facts(context(roster), agent)
	-- A pick for a cold card without the summary (cold-pick) runs with this
	-- send, then goes; one for another session or a warm card goes unused.
	local choice = s.choice[pane]
	if choice ~= nil then
		s.choice[pane] = nil
		if f ~= nil and f.summary == nil and choice.session == agent.omp_session then
			pending = { text = text, session = agent.omp_session, send = send, command = run, own = own, last = last, draft_text = draft_text(roster.ui, pane),
				still = still, stage = "compacting", plan = { way = choice.way }, chosen = true, doing = choice.way }
			s.held[pane], s.pop[pane] = pending, nil
			run_choice(roster, pane, pending)
			redraw(roster)
			return true
		end
	end
	if f == nil or f.summary == nil or agent.omp_session == nil or agent.session_file == nil then return false end
	-- A plan picked in the drawer runs now, with no question.
	local plan = plan_of(s, agent, f)
	-- Ask again if the model cannot fit the full context or the price rose.
	local lapsed: string? = nil
	if plan ~= nil and plan.way == "full" and not full_fits(f) then
		lapsed = "The full context no longer fits."
	elseif plan ~= nil and plan.price ~= nil then
		local price = price_of(f, plan.way)
		if price ~= nil and price > plan.price * 1.5 then lapsed = "Your pick costs more now than when you made it." end
	end
	if lapsed then plan, s.plan[pane] = nil, nil end
	if plan ~= nil then
		s.plan[pane], s.pop[pane] = nil, nil
		pending = { text = text, session = agent.omp_session, compaction = (f.summary :: Cold.Compaction).id, send = send, command = run,
			own = own, last = last, draft_text = draft_text(roster.ui, pane), still = still }
		pending.offer = Cold.offer(f, agent, Cold.decide(f.summary :: Cold.Compaction, text, nil))
		s.held[pane] = pending
		log(roster, pending.offer, "choice", plan.way)
		run_plan(roster, pane, pending, plan)
		return true
	end
	-- With no plan, the context from before the summary is still cached: ask,
	-- with the cost and room recommendation (Cold.decide_warm; user,
	-- 2026-11-18, after the warm-window benchmark: "ask"). No judge, no wait.
	-- "Never" follows it. Once a restore of this summary went unconfirmed, a
	-- retry takes the ordinary path: the restore's own resend would wait on a
	-- confirmation.
	local warm = if not same_summary(s.full_failed[pane], agent.omp_session, f.summary.id) then Cold.decide_warm(f, text, V.calls(pane)) else nil
	if lapsed or warm ~= nil then
		local summary = f.summary :: Cold.Compaction
		pending = { text = text, session = agent.omp_session, compaction = summary.id, send = send, command = run,
			own = own, last = last, draft_text = draft_text(roster.ui, pane), still = still, lapsed = lapsed }
		pending.offer = Cold.offer(f, agent, recommend(s, pane, f, pending))
		s.held[pane] = pending
		local follow = data(context(roster)).settings.ask == "follow" and not lapsed
		pending.offer.offer_shown = not follow
		log(roster, pending.offer, "offer", nil)
		if not lapsed then count(0, 0, 1) end
		if not follow then
			if not lapsed then count(1, 0, 0) end
			if not later then pending.words = said(pending.offer) end
			pending.stage = "offer"
			s.pop[pane] = true
		elseif pending.offer.rule == "keep" then
			log(roster, pending.offer, "choice", "keep")
			deliver(roster, pane, pending)
		else
			pending.stage, pending.chosen, pending.followed = "restoring", true, true
			s.pop[pane] = nil
			log(roster, pending.offer, "choice", "full")
			command(roster, pane, Cold.UNCOMPACT_FULL, run, function(): boolean
				return s.held[pane] == pending
			end, function(current: any): boolean
				return restored(current, pending.session, summary.id) ~= nil
			end, function()
				deliver(roster, pane, pending)
			end, function()
				s.full_failed[pane] = { session = pending.session, summary = summary.id }
				if s.held[pane] == pending then
					stop(roster, pane)
					redraw(roster)
				end
			end, nil, "Full context not confirmed; the message stays in the field")
		end
		redraw(roster)
		return true
	end
	s.sequence += 1
	local id = tostring(roster.pane) .. ":" .. tostring(tern.now()) .. ":" .. tostring(s.sequence)
	pending = { id = id, text = text, session = agent.omp_session, compaction = f.summary.id,
		stage = "waiting", send = send, command = run, own = own, last = last, draft_text = draft_text(roster.ui, pane),
		model = agent.current_model, role = agent.model_role, still = still }
	s.held[pane], s.pop[pane] = pending, nil
	Kv.set(tern, Bridge.request_key(roster.pane), { id = id, at = os.time(), pane = pane,
		window = agent.window or (if roster.list ~= nil then roster.list.window else "main"),
		session_id = agent.omp_session, session_file = agent.session_file, compaction_id = f.summary.id,
		compaction = f.summary, message = text })
	require("./jump").wake_window(roster, agent.window)
	local started = tern.now()
	local function look()
		if s.held[pane] ~= pending then return end
		local result = get(Bridge.result_key(roster.pane))
		if not valid(roster, pane, pending) or (type(result) == "table" and result.id == id and result.cancelled) then
			stop(roster, pane)
			redraw(roster)
			return
		end
		local decision = if type(result) == "table" and result.id == id then result.decision else nil
		if decision == nil and tern.now() - started < 8000 then tern.timer(100, look); return end
		-- A paused window must not strand the draft. This is the same pure rule,
		-- without Jev; the normal verdict and its eight-second timer are window-side.
		-- A send to another cold agent meanwhile took the roster's one request:
		-- the window answers that one, and this send goes by the rule.
		decision = decision or Cold.decide(f.summary :: Cold.Compaction, text, nil)
		local request = get(Bridge.request_key(roster.pane))
		if type(request) == "table" and request.id == id then Kv.set(tern, Bridge.request_key(roster.pane), nil) end
		-- The judge took a while: price it on the card as it is now.
		local now_agent = agent_of(roster, pane)
		local now_facts = facts(context(roster), now_agent) or f
		pending.judged = decision
		pending.offer = Cold.offer(now_facts, now_agent, decision)
		s.last = { pane = pane, compaction = pending.compaction, text = text, decision = decision }
		-- The setting (Cold.Settings `ask`): ask every time; ask only when
		-- the recommendation is unsure (the judge's grey band or no verdict);
		-- or follow it.
		local mode = data(context(roster)).settings.ask
		-- A model or role changed during the judge's wait: the verdict was
		-- priced for the old one, so Simul asks rather than follows.
		local moved = now_agent.current_model ~= pending.model or now_agent.model_role ~= pending.role
		local ask = mode == "always" or moved or (mode == "unsure" and Cold.unsure(decision))
		pending.offer.offer_shown = ask
		log(roster, pending.offer, "offer", nil)
		count(0, 0, 1)
		if not ask and decision.rule == "keep" then
			log(roster, pending.offer, "choice", "keep")
			deliver(roster, pane, pending)
		elseif not ask then
			-- The recommended step, then the message.
			log(roster, pending.offer, "choice", decision.rule)
			pending.followed = true
			run_plan(roster, pane, pending, plan_for(now_facts, decision.rule))
		else
			count(1, 0, 0)
			pending.stage = "offer"
			s.pop[pane] = true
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

-- The context line's word for each compaction method (the feed's
-- `compaction.method`; nil is omp's summary by the model).
local METHODS: { [string]: string } = { remote = "server compaction", snapcompact = "snapcompact", handoff = "handoff", soft = "soft compaction" }

-- The open card's context line (user, 2026-11-17, round 4 of the idle
-- compaction prototype: the words go here, not in the header, which keeps
-- its room for the title). Its note on the right says what Simul knows about
-- the context beyond its size:
--   what the config does not tell of the role, model and level
--   (ModelRole.identity: `slow · off`, `xhigh(auto)`), as before;
--   after a compaction that was not omp's idle one (a slash command, a
--   choice in the drawer, omp at its context limit), until the next prompt:
--     "✦ snapcompact 74K→36K" (user, 2026-11-27: "show the success on the
--     ctx line like idle compaction", not as words under the field);
--   in the cache's last quarter, before omp compacts it while idle, when:
--     "✦ compacts in 9m";
--   after the compaction, while the full context is still cached behind the
--   summary, grey ("make it grey while cached"): "✦ compacted 420K→37K ·
--   full context 5m"; a tap opens the choices;
--   once a send pays for the cache, the cold note in the warning colour
--   (cold.css), as before: "summary 420K→37K", "cold 369K".
function V.line(ctx: any, agent: any): any
	local node = U.context_line(agent.context, agent.context_total, ModelRole.identity(ctx.model_roles, agent.role_overrides, agent.current_model, agent.model_role, agent.effort, agent.effort_configured, ctx.model_cycle), agent.context_thresholds)
	if agent.omp ~= nil and agent.omp.bare == true then
		node.p.title = (if node.p.title ~= nil then node.p.title .. " · " else "") .. require("./bare_omp").WORDS
			.. (if agent.omp.no_extension == false then ": restart it for live details" else ": check the install guide in the card menu")
	end
	local neutral = if string.sub(node.p.role, -8) == ".neutral" then ".neutral" else ""
	-- A compaction that was not omp's idle one, before the next prompt.
	local c = agent.compaction
	local ran: string? = nil
	local sizes = ""
	if c ~= nil and c.reason ~= "idle" and c.user_since == 0 and c.after ~= nil and not c.unread then
		local before = Cold.before(c.method, c.before, c.after)
		sizes = (if before ~= nil then Cold.short(before) .. "→" else "") .. Cold.short(c.after)
		ran = COMPACT_GLYPH .. " " .. (if c.method ~= nil then METHODS[c.method] or c.method else "compaction") .. " " .. sizes
	end
	local f = facts(ctx, agent)
	if f ~= nil and warns(ctx, agent, f) then
		local summary = f.summary
		if summary ~= nil and f.undo ~= nil then
			node.p.role = "ar.context.model" .. neutral
			node.p.total = COMPACT_GLYPH .. " compacted " .. Cold.short(summary.before) .. "→" .. Cold.short(summary.after) .. " · full context " .. cached_for(f, ctx.now)
		else
			-- The cold note takes the right end as before, so the line drops its
			-- model role; after a compaction you ran it names that compaction,
			-- in the same warning colour (its price is in the title).
			node.p.role = "ar.context" .. neutral
			node.p.total = if summary ~= nil then "summary " .. Cold.short(summary.before) .. "→" .. Cold.short(summary.after) else ran or "cold " .. Cold.short(f.tokens)
		end
		-- The plan picked in the sheet takes the note's words (the side and
		-- colour stay): "on send: snapcompact".
		local plan = if ctx.ui ~= nil then plan_of(view_state(ctx), agent, f) else nil
		if plan ~= nil then
			node.p.total = "on send: " .. (if plan.way == "keep" then "keep summary" elseif plan.way == "snap" then "snapcompact" elseif plan.way == "full" then "full context" else plan.way)
		end
		-- cold.css keys the warning colour and the tap on the two prefixes
		-- ("Summary ·", "Cold ·").
		node.p.title = (if summary ~= nil then "Summary · from idle compaction, no turn since · next send " else "Cold · next send ")
			.. Cold.short(f.tokens) .. (if f.here.price ~= nil then " ≈ " .. Cold.money(f.here.price) else " tokens")
			.. (if f.undo ~= nil then " · full context cached " .. cached_for(f, ctx.now) .. " more" else "")
		return node
	end
	if ran ~= nil then
		node.p.role = "ar.context.model" .. neutral
		node.p.total = ran
		node.p.title = "Compacted: " .. sizes .. " tokens; no prompt since"
		return node
	end
	local cache = agent.cache
	local at = if type(cache) == "table" then cache.compacts_at else nil
	local deadline = if type(cache) == "table" then cache.deadline else nil
	local ttl = if type(cache) == "table" then cache.ttl else nil
	local left_s = if deadline ~= nil then deadline - ctx.now else 0
	if at ~= nil and deadline ~= nil and ttl ~= nil and at < deadline and left_s > 0 and left_s <= ttl / 4 then
		local until_s = at - ctx.now
		node.p.role = "ar.context.model" .. neutral
		-- Past its point omp has not compacted yet (it waits while a draft sits in its editor).
		node.p.total = COMPACT_GLYPH .. (if until_s >= 60 then " compacts in " .. tostring(math.floor(until_s / 60)) .. "m"
			elseif until_s > 0 then " compacts in under a minute" else " compaction due")
		local with = if type(cache) == "table" then cache.compacts_with else nil
		if with ~= nil then
			node.p.title = "omp runs " .. require("./commands").method_label(with) .. " if the agent is still idle then"
		end
	end
	return node
end

-- A held send's words name its step (V.step).
local NAMES = { snap = "Snapcompact", full = "Full context", shake = "Shake", snapcompact = "Snapcompact", compact = "Compact",
	handoff = "Hand off", summary = "Summary", smolscan = "Smolscan", spotlight = "Spotlight" }

-- The step a held send runs, for the reply field (lib/composer_mark.luau):
-- its glyph, and words that name the whole sequence. `ui`: the roster's own,
-- which V.act writes (`view_state`). `id` tells one held send from the next.
function V.step(ui: any, pane: number): { glyph: string, label: string, id: string }?
	local pending = state(ui).held[pane]
	if pending == nil then return nil end
	if pending.stage == "restoring" then
		-- The cached full context comes back before the send ("Never" followed Cold.decide_warm).
		return { glyph = "revert", label = "Restoring the full context, then sending · " .. pending.offer.reason, id = tostring(pending) }
	end
	if pending.stage ~= "compacting" or pending.plan == nil then return nil end
	local way = pending.plan.way
	local plain = way == "keep" or way == "none"
	local label = if plain then "Sending your message" else (NAMES[way] or way) .. ", then your message"
	-- Simul followed the recommendation without asking (the setting).
	if pending.followed then label ..= " · Recommended: " .. pending.offer.reason end
	return { glyph = if way == "full" then "revert" elseif plain then "send" else "shrink", label = label, id = tostring(pending) }
end

-- A held send with no step yet: it waits for the judge, or for your pick in
-- the sheet.
function V.waiting(ui: any, pane: number): boolean
	local pending = state(ui).held[pane]
	return pending ~= nil and (pending.stage == "waiting" or pending.stage == "offer")
end

local function segments(name: string, current: any, options: { { any } }): any
	local kids = {}
	for _, option in options do table.insert(kids, U.button(tostring(option[1]), option[2], "cold-set=" .. name .. ":" .. tostring(option[1]), { class = "ar-choice" .. (if current == option[1] then " is-on" else "") })) end
	return U.div("ar-choice-segments", kids, "segments")
end

function V.settings_rows(ctx: any): { any }
	local settings = data(ctx).settings
	local raw = get(Cold.COUNTS_KEY)
	local counts = if type(raw) == "table" then raw else {}
	-- When Send asks (Cold.Settings `ask`). The hint says it is a guess; the
	-- ⓘ says what the judge reads and where the chat goes, with no model
	-- names or thresholds that go stale (user, 2026-11-17); its text hangs
	-- from it (lib/info.luau). Its last line is the ask rate (user,
	-- 2026-11-18: "log the ask rate"): sends with the summary and no plan,
	-- the ones Simul asked about, the recommendations taken. It sat on its
	-- own line over the rows until 0.291.0: a count, not a setting.
	local ask = { U.div("ar-set-top", { U.text("ar-set-l", "Ask about the summary"),
		require("./info").mark(ctx.ui, "cold-ask", "About the recommendation", {
			"The judge role in omp checks if your message needs details the agent cannot recover. The recommendation can be wrong.",
			"When unsure asks if the judge is uncertain or gives no answer. Without an answer, Simul checks which names and paths the summary keeps. If a cached copy is available, Simul weighs cost and room and asks unless you choose Never. A model or role change during the check makes Simul ask.",
			"Without a plan or a cache-only choice, the judge runs in every mode. Simul sends the earlier chat, summary, last reply and your message to a TypeSafe model through OpenRouter. With another judge model it sends nothing and uses its own check.",
			"So far Simul asked on " .. tostring(counts.shown or 0) .. " of " .. U.plural(counts.sends or 0, "send", "sends") .. " without a plan, and you took its recommendation " .. U.plural(counts.accepted or 0, "time", "times") .. ".",
		}) }, "top"),
		U.text("ar-set-h", "Ask before keeping the summary or restoring more context", "h") }
	return {
		U.div("ar-set ar-choice-setting ar-cold-setting", {
			U.div("ar-set-b", { U.text("ar-set-l", "Cold cache warning"), U.text("ar-set-h", "Warns when the next send reaches this estimated cost") }, "b"),
			U.div("ar-set-r", { segments("cost", settings.cost, { { 0, "Off" }, { 0.5, "$0.50" }, { 1, "$1" }, { 2, "$2" }, { 5, "$5" } }) }, "r"),
		}, "cold-cost"),
		U.div("ar-set ar-choice-setting ar-cold-setting", {
			U.div("ar-set-b", ask, "b"),
			U.div("ar-set-r", { segments("ask", settings.ask, { { "always", "Always" }, { "unsure", "When unsure" }, { "follow", "Never" } }) }, "r"),
		}, "cold-ask") }
end

function V.act(roster: any, act: string, value: string?, run: (string, string?) -> ()): boolean
	local s = state(roster.ui)
	-- A pick's steps go through the roster's acts (omp's cancel of its own
	-- step: `cold-skip`); a pick is only ever made with a tap, so this is set
	-- by then.
	s.perform = run
	if act == "cold-pop" then
		-- The sheet that holds a message closes (lib/compact_sheet.luau): the send is cancelled.
		local pane = tonumber(value)
		if pane ~= nil then
			if s.held[pane] ~= nil and s.held[pane].stage == "offer" then V.cancel(roster, pane) end
			s.pop[pane] = nil
		end
	elseif act == "cold-pick" then
		-- A pick in the sheet before your message (lib/compact_sheet.luau).
		local pane_text, way = string.match(value or "", "^(%d+):(%a+)$")
		local pane = tonumber(pane_text)
		local agent = if pane ~= nil then agent_of(roster, pane) else nil
		local f = if agent ~= nil then facts(context(roster), agent) else nil
		if pane == nil or way == nil or f == nil then return true end
		-- The newest pick stands alone: a switch of model can make a summary
		-- unread or read again, and must not bring an older one back.
		s.plan[pane], s.choice[pane] = nil, nil
		if f.summary == nil then
			-- A cold card without the summary: the pick waits for the send
			-- (V.hold); `default` is omp's own step, which needs no pick.
			s.choice[pane] = if way ~= "default" and CHOICE[way] ~= nil then { way = way, session = agent.omp_session } else nil
			return true
		end
		if s.held[pane] ~= nil and s.held[pane].stage == "offer" then pick_held(roster, pane, way); return true end
		-- A send still waiting for the judge gives way to the plan: its message
		-- goes back to the field, to be sent with the plan.
		if s.held[pane] ~= nil and s.held[pane].stage == "waiting" then V.cancel(roster, pane, "you picked a step") end
		local plan = plan_for(f, way, (s.prices[pane] or {})[way])
		plan.session = agent.omp_session
		s.plan[pane] = plan
		s.pop[pane] = nil
	elseif act == "cold-set" then
		local name, choice = string.match(value or "", "^(%a+):(.+)$")
		local stored = Kv.change(tern, Cold.SETTINGS_KEY, function(raw: any): any
			local settings = Cold.settings(raw)
			if name ~= nil then (settings :: any)[name] = tonumber(choice) or choice end
			return Cold.settings(settings)
		end)
		if not stored then roster.ui.notice = { text = "Could not save the cold cache setting, try again.", expires = os.time() + 4 } end
	else return false end
	return true
end

-- The pick for the next send of the agent: a plan's way after the idle
-- summary, else the way picked for a cold card without it (`none`, a method),
-- else nil (omp's own step, or the recommendation). A plan for a summary the
-- card no longer has or its model cannot read, or a pick made in another
-- session, is not one.
function V.choice(ui: any, agent: any): string?
	local s = state(ui)
	local plan = s.plan[agent.pane]
	local summary = Cold.summary(agent.compaction)
	if not same_summary(plan, agent.omp_session, if summary ~= nil then summary.id else nil) then plan = nil end
	if plan == nil then
		local pick = s.choice[agent.pane]
		if pick ~= nil and pick.session == agent.omp_session then plan = pick end
	end
	return if plan ~= nil then plan.way else nil
end

-- Whether a send that Simul holds asks in the sheet (lib/compact_sheet.luau).
function V.popped(ui: any, pane: number): boolean
	return state(ui).pop[pane] == true
end

-- The send that asks now, or nil: what a sheet "Before your message" shows.
function V.asking(ui: any, pane: number): any?
	local pending = state(ui).held[pane]
	return if pending ~= nil and pending.stage == "offer" then pending else nil
end

-- Whether a restore of this summary went unconfirmed: then neither the send
-- nor the sheet weighs the full context again.
function V.restore_failed(ui: any, agent: any, summary: string): boolean
	return same_summary(state(ui).full_failed[agent.pane], agent.omp_session, summary)
end

-- The recommendation for a send Simul holds to ask (Cold.offer's
-- `default`, the judge's verdict when it gave one) and its reason, else nil.
function V.recommended(ui: any, pane: number): (string?, string?)
	local pending = state(ui).held[pane]
	if pending == nil or pending.stage ~= "offer" or pending.offer == nil then return nil, nil end
	return pending.offer.default, pending.offer.reason
end

function V.key(roster: any, key: any, edit: (number) -> ()): boolean
	if type(key) ~= "table" or roster.ui.sheet ~= nil then return false end
	local s, pane = state(roster.ui), C.open_pane(roster.ui)
	local pending = if pane ~= nil then s.held[pane] else nil
	if pending ~= nil and pane ~= nil then
		-- A send held to ask takes esc only while a sheet of its card is on the
		-- screen, and Return only while that sheet asks about it (roster.luau
		-- `view`). In its own field Return then does nothing: the send would
		-- take the recommendation (V.hold).
		if pending.stage == "offer" then
			if key.name == "escape" and roster.compact_drawn ~= pane then return false end
			if ReturnKey.submit(key, true) and roster.compact_asks ~= pending then return roster.ui.editing == pane end
		end
		if key.name == "escape" then V.cancel(roster, pane); edit(pane); redraw(roster); return true end
		-- Return with the drawer holding the message takes the recommendation.
		if ReturnKey.submit(key, true) then
			if pending.stage == "offer" then pick_held(roster, pane, pending.offer.default) end
			return true
		end
		if roster.ui.editing == pane and (key.text ~= nil or key.name == "backspace" or key.name == "delete" or key.name == "paste") then V.cancel(roster, pane, "the draft changed") end
	end
	return false
end

-- A held send runs its steps (the card's quick replies wait, inert).
function V.held(ui: any, pane: number): boolean
	local pending = state(ui).held[pane]
	return pending ~= nil and (pending.stage == "compacting" or pending.stage == "restoring")
end

return V
