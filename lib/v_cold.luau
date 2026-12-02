--!strict
-- The cold choices: the context line's note, the choices, the plan for the
-- next send, the held send and its steps. Runtime state belongs to one
-- roster UI and never survives a reload as a send.
--
-- With the idle summary the choices sit in the open card as omp's ask drawer
-- draws a question, in steps (user, 2026-11-17, prototype cold-ask B):
-- Context (only while the full context is still cached: it, or the summary;
-- it skips the rest), Role (when omp's Ctrl+P cycle has another role with a
-- price: any of them, Cold.alternatives), Method, Review. They run nothing:
-- Done makes them the plan for the next send. The context line names it;
-- Send runs it in order (role switch, step, message) and asks nothing. Send
-- with no plan, while the full context is still cached, asks with the cost
-- and room recommendation (Cold.decide_warm); otherwise the judge decides
-- and the `ask` setting says whether Simul asks (every time, when unsure,
-- never) or follows the recommendation. A cold card with no summary keeps
-- its choices in the overlay (VCold.popover), a tab per role, and a choice
-- there runs at once.
local Cold = require("./cold")
local U = require("./ui")
local Reply = require("./reply")
local Kv = require("./kv")
local Bridge = require("./cold_window")
local ReturnKey = require("./return_key")
local C = require("./contracts")
local ModelRole = require("./model_role")
local OmpKeys = require("./omp_keys")
local RoleSwitch = require("./role_switch")
local V = {}
local states: { [any]: any } = setmetatable({}, { __mode = "k" }) :: any

local function state(ui: any): any
	if states[ui] == nil then states[ui] = { pop = {}, alt = {}, held = {}, bypass = {}, full_failed = {}, plan = {}, ask = {}, sequence = 0 } end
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
		ctx.cold = { settings = Cold.settings(get(Cold.SETTINGS_KEY)), catalog = get(Cold.CATALOG_KEY), roles = get("model_roles"), order = ModelRole.order(get("model_cycle")), keys = OmpKeys.read(get("omp_keys")) }
	end
	return ctx.cold
end

-- The roles of this agent's omp: the global ones with its own selectors on
-- top (ModelRole.session_roles); every role decision here takes them.
local function roles_of(d: any, agent: any): { [string]: string }?
	return ModelRole.session_roles(if type(d.roles) == "table" then d.roles else nil, agent.role_overrides)
end

-- What the session runs as after a switch to `role` (`model:level`): the
-- level the presses on the way leave counts (RoleSwitch.passed), with the
-- agent's own chords when its feed names them.
local function after(d: any, agent: any, roles: { [string]: string }, role: string, selector: string): string
	local passed = RoleSwitch.passed(roles, agent.omp_keys or d.keys or OmpKeys.read(nil), agent.current_model, agent.model_role, role, d.order, agent.cycle_role)
	return ModelRole.after(selector, agent.effort, agent.effort_configured, passed)
end

-- A role choice's name and what it runs as (PRODUCT.md, What to Show 4):
-- nil for where the session stands (its role, omp's word for a pick with no
-- role, else its model; then `model:level`, or the level alone after a
-- model name), else the offered role and `model:level` after the switch.
local function role_names(d: any, agent: any, f: Cold.Facts, alt: Cold.Alt?): (string, string)
	local roles = roles_of(d, agent)
	if alt ~= nil then
		local selector = if roles ~= nil then roles[alt.role] else nil
		return alt.role, if type(selector) == "string" and roles ~= nil then after(d, agent, roles, alt.role, selector) else ModelRole.name(alt.prices.key)
	end
	local model = agent.current_model or f.here.key
	local level = ModelRole.level(agent.effort, agent.effort_configured)
	local word = ModelRole.word(roles, agent.current_model, agent.model_role, d.order)
	if word == nil then return ModelRole.name(model), level or "" end
	return word, ModelRole.name(model) .. (if level ~= nil then ":" .. level else "")
end

-- Another role switch of this pane runs (the card's menu): a cold choice's
-- switch would not start, and that one may pass the role and go on, so the
-- choice runs nothing and the card says why, as for a refused switch (C17;
-- roster.luau draws `role_refused` until the session's role changes).
local function switch_busy(roster: any, pane: number, agent: any): boolean
	if not RoleSwitch.busy(pane) then return false end
	roster.ui.role_refused = { pane = pane, text = "Role not switched: another role switch is running", at = os.time(), seen = RoleSwitch.seen(agent) }
	return true
end

local function facts(ctx: any, agent: any): Cold.Facts?
	local d = data(ctx)
	return Cold.facts(agent, ctx.now, d.catalog, roles_of(d, agent), d.settings, d.order)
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
	local raw = get(Cold.COUNTS_KEY)
	local before = if type(raw) == "table" then raw else {}
	local function n(v: any): number return if type(v) == "number" then v else 0 end
	Kv.shared(tern, Cold.COUNTS_KEY, {
		shown = n(before.shown) + shown, accepted = n(before.accepted) + accepted, sends = n(before.sends) + sends,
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
		-- A send drawn for a turn the card no longer asks (`still`: a quick
		-- reply's option or a sign-in's done) leaves no text behind.
		if pending.still == nil or pending.still() then restore_text(roster, pane, pending.text) end
		local request = get(Bridge.request_key(roster.pane))
		if type(request) == "table" and request.id == pending.id then Kv.set(tern, Bridge.request_key(roster.pane), nil) end
		-- The drawer that held the message closes with it.
		if pending.stage == "offer" then s.pop[pane] = nil end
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

function V.sync(roster: any)
	for pane, pending in state(roster.ui).held do
		if pending.stage == "offer" and not valid(roster, pane, pending) then V.cancel(roster, pane) end
	end
end

local function deliver(roster: any, pane: number, pending: any)
	local s = state(roster.ui)
	if s.held[pane] ~= pending then return end
	-- The card asks something else now (`still`): the send goes nowhere and
	-- leaves neither its text nor a bypass behind.
	if pending.still ~= nil and not pending.still() then
		V.cancel(roster, pane)
		redraw(roster)
		return
	end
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
	command(roster, pane, Cold.UNCOMPACT_SNAP, run, function(agent: any): boolean
		return live() and restored(agent, session, from) ~= nil
	end, function()
		if restored(agent_of(roster, pane), session, from) ~= "refused" then done(); return end
		command(roster, pane, "shake", run, function(agent: any): boolean
			return live() and agent ~= nil and agent.omp_session == session
		end, done, failed, nil, detail)
	end, failed, nil, detail)
end

-- The plan picked in the drawer for the next send on this summary, or nil
-- (a plan for another summary goes).
local function plan_of(s: any, pane: number, f: Cold.Facts): any?
	local pl = s.plan[pane]
	if pl ~= nil and (f.summary == nil or pl.summary ~= (f.summary :: Cold.Compaction).id) then s.plan[pane] = nil; return nil end
	return pl
end
-- Runs a plan for a held message, in order: the role switch (omp's Ctrl+P,
-- as the menu's, lib/role_switch.luau), the step, then the message. A
-- failure cancels and the message stays in the field.
local function run_plan(roster: any, pane: number, pending: any, plan: any)
	local s = state(roster.ui)
	pending.stage, pending.plan, pending.chosen = "compacting", plan, true
	local function live(): boolean return s.held[pane] == pending end
	local function fail() if live() then V.cancel(roster, pane); redraw(roster) end end
	local function step()
		if not live() then return end
		-- The step belongs to the summary it was picked for: another branch's
		-- (navigated to during the role switch) cancels.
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
			command(roster, pane, Cold.UNCOMPACT_FULL, pending.command, function(a: any): boolean
				return live() and restored(a, pending.session, pending.compaction) ~= nil
			end, function() deliver(roster, pane, pending) end, function()
				s.full_failed[pane] = pending.compaction
				fail()
			end, nil, "Full context not confirmed; the message stays in the field")
		elseif plan.cmd ~= nil then
			-- A summary with no size before it offers the steps of a card with
			-- none (Cold.prices): the step's own command, then the message.
			command(roster, pane, plan.cmd, pending.command, function(a: any): boolean
				return live() and a ~= nil and a.omp_session == pending.session
			end, function() deliver(roster, pane, pending) end, fail)
		else fail() end
	end
	if plan.role == nil or s.perform == nil then step(); return end
	local d = data(context(roster))
	local now_agent = agent_of(roster, pane)
	-- A switch from the card's menu runs: it may pass the role and go on.
	if now_agent == nil or switch_busy(roster, pane, now_agent) then fail(); return end
	-- Already on the role (a switch from the card's menu got there first).
	if ModelRole.current(roles_of(d, now_agent), now_agent.current_model, now_agent.model_role, d.order) == plan.role then step(); return end
	pending.doing = "role"
	s.perform("role-switch", pane .. ":" .. plan.role)
	-- The step follows once the session is on the role. The switch bounds
	-- the wait (RoleSwitch.busy): when it ends short of the role, its reason
	-- shows on the card (C17) and the message goes back to the field.
	local function look()
		if not live() then return end
		local current = agent_of(roster, pane)
		if current == nil or current.omp_session ~= pending.session then fail(); return end
		if ModelRole.current(roles_of(d, current), current.current_model, current.model_role, d.order) == plan.role then step(); return end
		if not RoleSwitch.busy(pane) then fail(); return end
		tern.timer(300, look)
	end
	tern.timer(300, look)
	redraw(roster)
end

-- The role picked for the next send (`s.alt`), while the facts offer it;
-- nil is the session's own.
local function picked(s: any, pane: number, f: Cold.Facts): Cold.Alt?
	return Cold.alt(f, s.alt[pane])
end

-- A choice's plan: the way, the role picked, its summary, and the command
-- of a way other than keep, snap and full.
local function plan_for(s: any, pane: number, f: Cold.Facts, way: string): any
	local alt = picked(s, pane, f)
	local p = if alt ~= nil then alt.prices else f.here
	local cmd = nil
	for _, w in p.ways do if w.id == way then cmd = w.cmd end end
	return { way = way, role = if alt ~= nil then alt.role else nil, summary = (f.summary :: Cold.Compaction).id, cmd = cmd }
end

-- A choice for the message the drawer holds: it runs now, with the role tab.
local function pick_held(roster: any, pane: number, way: string)
	local s = state(roster.ui)
	local pending = s.held[pane]
	if pending == nil or pending.stage ~= "offer" then return end
	if not valid(roster, pane, pending) then V.cancel(roster, pane); redraw(roster); return end
	local agent = agent_of(roster, pane)
	local f = if agent ~= nil then facts(context(roster), agent) else nil
	if f == nil or f.summary == nil then V.cancel(roster, pane); redraw(roster); return end
	log(roster, pending.offer, "choice", way)
	if pending.offer ~= nil and way == pending.offer.rule then count(0, 1, 0) end
	s.pop[pane], s.plan[pane] = nil, nil
	run_plan(roster, pane, pending, plan_for(s, pane, f, way))
end

-- The agent's last turn's calls (a lower bound of the work ahead), wired by
-- the roster (the transcript, or the fixture); nil when unknown.
V.calls = function(_pane: number): number? return nil end

-- Called before Reply.action creates a send record. The recommender runs in
-- the window, not the block that the phone shares with the Mac.
-- `still`: the send was drawn for one turn (roster.luau do_send); it is
-- checked again before the held message goes or comes back to the field.
function V.hold(roster: any, agent: any, text: string, send: (string) -> (), run: (string) -> (), still: (() -> boolean)?): boolean
	local s, pane = state(roster.ui), agent.pane
	if s.bypass[pane] == text then s.bypass[pane] = nil; return false end
	if C.is_command(text) or string.find(text, "%S") == nil or agent.state ~= "idle" then return false end
	local pending = s.held[pane]
	if pending ~= nil then
		if pending.text ~= text then V.cancel(roster, pane)
		elseif pending.stage == "offer" then pick_held(roster, pane, pending.offer.default); return true
		else return true end
	end
	local f = facts(context(roster), agent)
	if f == nil or f.summary == nil or agent.omp_session == nil or agent.session_file == nil then return false end
	for other, held in s.held do if held.stage == "waiting" then V.cancel(roster, other) end end
	-- A plan picked in the drawer runs now, with no question.
	local plan = plan_of(s, pane, f)
	if plan ~= nil then
		s.plan[pane], s.pop[pane] = nil, nil
		pending = { text = text, session = agent.omp_session, compaction = (f.summary :: Cold.Compaction).id, send = send, command = run,
			draft_text = draft_text(roster.ui, pane), still = still }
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
	local warm = if s.full_failed[pane] ~= (f.summary :: Cold.Compaction).id then Cold.decide_warm(f, text, V.calls(pane)) else nil
	if warm ~= nil then
		local summary = f.summary :: Cold.Compaction
		pending = { text = text, session = agent.omp_session, compaction = summary.id, send = send, command = run,
			draft_text = draft_text(roster.ui, pane), still = still }
		pending.offer = Cold.offer(f, agent, warm)
		s.held[pane] = pending
		local follow = data(context(roster)).settings.ask == "follow"
		pending.offer.offer_shown = not follow
		log(roster, pending.offer, "offer", nil)
		count(0, 0, 1)
		if not follow then
			count(1, 0, 0)
			pending.stage = "offer"
			s.pop[pane], s.ask[pane] = true, nil
		elseif warm.rule == "keep" then
			log(roster, pending.offer, "choice", "keep")
			deliver(roster, pane, pending)
		else
			pending.stage, pending.chosen, pending.followed = "restoring", true, true
			s.pop[pane] = nil
			log(roster, pending.offer, "choice", "full")
			command(roster, pane, Cold.UNCOMPACT_FULL, run, function(current: any): boolean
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
		end
		redraw(roster)
		return true
	end
	s.sequence += 1
	local id = tostring(roster.pane) .. ":" .. tostring(tern.now()) .. ":" .. tostring(s.sequence)
	pending = { id = id, text = text, session = agent.omp_session, compaction = f.summary.id,
		stage = "waiting", send = send, command = run, draft_text = draft_text(roster.ui, pane),
		model = agent.current_model, role = agent.model_role, still = still }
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
		-- The setting (Cold.Settings `ask`): ask every time; ask only when
		-- the recommendation is unsure (the judge's grey band or no verdict);
		-- or follow it.
		local mode = data(context(roster)).settings.ask
		-- A model or role changed during the judge's wait: the verdict was
		-- priced for the old one, so Simul asks rather than follows.
		local now_agent = agent_of(roster, pane)
		local moved = now_agent == nil or now_agent.current_model ~= pending.model or now_agent.model_role ~= pending.role
		local ask = mode == "always" or moved or (mode == "unsure" and Cold.unsure(decision))
		pending.offer.offer_shown = ask
		log(roster, pending.offer, "offer", nil)
		count(0, 0, 1)
		if not ask and decision.rule == "keep" then
			log(roster, pending.offer, "choice", "keep")
			deliver(roster, pane, pending)
		elseif not ask then
			-- The recommended step runs on the agent's own role, then the message.
			s.alt[pane] = nil
			log(roster, pending.offer, "choice", decision.rule)
			pending.followed = true
			run_plan(roster, pane, pending, plan_for(s, pane, f, decision.rule))
		else
			count(1, 0, 0)
			pending.stage = "offer"
			s.pop[pane], s.ask[pane] = true, nil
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
	local neutral = if string.sub(node.p.role, -8) == ".neutral" then ".neutral" else ""
	-- A compaction that was not omp's idle one, before the next prompt.
	local c = agent.compaction
	local ran: string? = nil
	if c ~= nil and c.reason ~= "idle" and c.user_since == 0 and c.before ~= nil and c.after ~= nil then
		ran = COMPACT_GLYPH .. " " .. (if c.method ~= nil then METHODS[c.method] or c.method else "compaction") .. " "
			.. Cold.short(c.before) .. "→" .. Cold.short(c.after)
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
		-- The plan picked in the drawer takes the note's words (the side and
		-- colour stay): "on send: snapcompact · smol".
		local plan = if ctx.ui ~= nil then plan_of(view_state(ctx), agent.pane, f) else nil
		if plan ~= nil then
			node.p.total = "on send: " .. (if plan.way == "keep" then "keep summary" elseif plan.way == "snap" then "snapcompact" elseif plan.way == "full" then "full context" else plan.way)
				.. (if plan.role ~= nil then " · " .. plan.role else "")
		end
		-- cold.css keys the warning colour and the tap on the two prefixes
		-- ("Summary ·", "Cold ·").
		node.p.title = (if summary ~= nil then "Summary · from idle compaction, no turn since · next send " else "Cold · next send ")
			.. Cold.short(f.tokens) .. (if f.here.price ~= nil then " ≈ " .. Cold.money(f.here.price) else " tokens")
			.. (if f.undo ~= nil then " · full context cached " .. cached_for(f, ctx.now) .. " more" else "")
		node.p.actions = { click = "cold-pop=" .. tostring(agent.pane) }
		return node
	end
	if ran ~= nil then
		node.p.role = "ar.context.model" .. neutral
		node.p.total = ran
		node.p.title = "Compacted " .. Cold.short(c.before) .. " → " .. Cold.short(c.after) .. " tokens; no prompt since"
		return node
	end
	local cache = agent.cache
	local at = if type(cache) == "table" then cache.compacts_at else nil
	local deadline = if type(cache) == "table" then cache.deadline else nil
	local ttl = if type(cache) == "table" then cache.ttl else nil
	if at ~= nil and deadline ~= nil and ttl ~= nil and at < deadline and deadline - ctx.now <= ttl / 4 then
		local until_s = at - ctx.now
		node.p.role = "ar.context.model" .. neutral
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
local KEEPS = { snap = "Keeps most detail", full = "Keeps everything" }
local FULL_CACHED = "Full context (cached)"

-- A step that calls the model: its price holds the next send's, named here.
local function with_send(later: number): string
	return "Includes the next send, " .. Cold.money(later)
end

-- One choice of the overlay (a cold card with no summary): a tap runs it,
-- after a switch to `role` when that is not nil.
local function option(pane: number, way: any, p: Cold.Prices, role: string?, sub: string?): any
	local left = { U.div("ar-cold-opt-top", { U.text("ar-cold-opt-l", way.label, "l") }, "top") }
	if sub ~= nil then table.insert(left, U.text("ar-cold-opt-s", sub, "s")) end
	return U.el("button", { key = "w-" .. way.id, class = "ar-cold-opt" .. (if way.off then " is-off" else ""),
		title = if way.off then "Larger than the model's " .. Cold.short(p.model.window) .. " window" elseif way.estimate then "An estimate; results vary" else nil,
		disabled = way.off,
		actions = if not way.off then { click = "cold-go=" .. pane .. ":" .. way.id .. (if role ~= nil then ":" .. role else "") } else nil }, {
		U.icon(way.icon), U.div("ar-cold-opt-b", left, "b"),
		U.div("ar-cold-opt-r", { U.text("ar-cold-now", (if way.estimate and way.price ~= nil then "≈" else "") .. price(p, way.price, way.after), "now"),
			-- The context the next send carries (user, 2026-11-17: "more important than room").
			U.text("ar-cold-after", (if way.estimate then "≈" else "") .. Cold.short(way.after) .. " after", "after") }, "r"),
	})
end

-- The recommendation for `text`: the judge's verdict when it judged this
-- text on this summary, else the rule without it.
local function decision_of(ctx: any, agent: any, f: Cold.Facts, text: string): Cold.Decision?
	local s, pane = view_state(ctx), agent.pane
	if s.last ~= nil and s.last.pane == pane and s.last.compaction == (if f.summary ~= nil then f.summary.id else "") and s.last.text == text then return s.last.decision end
	return if f.summary ~= nil then Cold.decide(f.summary, text, nil) else nil
end

-- The overlay's choices (a cold card with no summary): a tab per role (the
-- session's own first, then Cold.alternatives), then the steps on the
-- tab's role; a tap runs one at once.
local function popup(ctx: any, agent: any, f: Cold.Facts): { any }
	local s, pane = view_state(ctx), agent.pane
	local alt = picked(s, pane, f)
	local p = if alt ~= nil then alt.prices else f.here
	local out: { any } = { U.div("ar-cold-head", { U.text("ar-cold-title", if #f.roles > 0 then "Cold cache: choose a role and a step" else "Cold cache: choose a step", "t"),
		U.el("button", { key = "close", class = "ar-cold-x", title = "Close", actions = { click = "cold-pop=" .. pane } }, { U.icon("x") }) }, "head") }
	local d = data(ctx)
	if #f.roles > 0 then
		-- Role first, then what it runs as (user, 2026-11-17: "role first,
		-- and disclose model when relevant"); every role of omp's cycle
		-- (user, 2026-11-29).
		local tabs = {}
		local function tab(a: Cold.Alt?)
			local label, sub = role_names(d, agent, f, a)
			local on = if a == nil then alt == nil else alt ~= nil and alt.role == a.role
			table.insert(tabs, U.el("button", { key = if a ~= nil then "r-" .. a.role else "here", class = "ar-cold-tab" .. (if on then " is-on" else ""),
				title = if a ~= nil then "Switch to " .. a.role .. " first; the agent stays on it" else "Stay on " .. label,
				actions = { click = "cold-alt=" .. pane .. ":" .. (if a ~= nil then a.role else "") } }, {
				U.text("ar-cold-tab-l", label, "l"), U.text("ar-cold-tab-s", sub, "s"),
			}))
		end
		tab(nil)
		for _, a in f.roles do tab(a) end
		table.insert(out, U.div("ar-cold-tabs", tabs, "tabs"))
		-- What a step on another role does first, and after (PRODUCT.md,
		-- What to Show 6 and 7); the rows hold the prices.
		if alt ~= nil then
			table.insert(out, U.div("ar-cold-advice", { U.icon("repeat"), U.text("ar-cold-advice-t", "Switches to " .. alt.role .. " first; the agent stays on it.", "t") }, "advice"))
		end
	end
	local role = if alt ~= nil then alt.role else nil
	local keep = { id = "keep", label = if alt ~= nil then "Switch only" else "Keep as is",
		icon = if alt ~= nil then "repeat" else "check", after = f.tokens, price = p.price, estimate = false, off = not p.fits }
	local opts = { option(pane, keep, p, role, nil) }
	for _, way in p.ways do
		local sub = KEEPS[way.id] or (if way.later ~= nil then with_send(way.later) else nil)
		table.insert(opts, option(pane, { id = way.id, label = NAMES[way.id] or way.label, icon = way.icon, after = way.after, price = way.price, estimate = way.estimate, off = way.off }, p, role, sub))
	end
	table.insert(out, U.div("ar-cold-opts", opts, "opts"))
	return out
end

-- The choices of a card with the idle summary, in the open card as omp's ask
-- drawer draws a question: its node kinds and roles (`omp.ask.questions`,
-- `omp.ask.option`, `omp.ask.answers`, `omp.btn`, …), so Tern draws its
-- parts as omp's. The drawer's own role is `ar.cold.ask`, not omp's
-- `omp.editor.ask`: on the phone a tap in an `omp.editor.ask` (a tab, the
-- question, a button; not a list row) raised the keyboard (cold.css). Its
-- steps:
--   warm    only while the full context is still cached (Facts.undo, the
--           cache line's dotted stretch): it, or the summary. The full
--           context ends the choice: no role, no method.
--   role    when omp's cycle has another role with a price: the session's
--           own first, "(current)", then every other (Cold.alternatives).
--   method  keep the summary, snapcompact, full context, on the role picked
--           (no full context while it is still cached: that is warm's).
--   review  what runs, on which role, the room and the cost.
-- Per pane (`s.ask`): the step shown, the answers (`model`: the role step's
-- row), and the row the keys stand on; the role picked is also `s.alt`.
local function ask_span(t: string, s: string?): any
	return if s ~= nil then { t = t, s = s } else { t = t }
end

local function ask_button(key: string, text: string, act: string?, accent: boolean?): any
	return U.node("button", { key = key, role = "omp.btn", text = text, tone = if accent then "accent" else nil,
		disabled = act == nil, actions = if act ~= nil then { click = act } else nil })
end

-- The steps for the answers so far.
local function ask_steps(f: Cold.Facts, st: any): { string }
	local steps: { string } = {}
	if f.undo ~= nil then table.insert(steps, "warm") end
	if st.warm ~= true then
		if #f.roles > 0 then table.insert(steps, "role") end
		table.insert(steps, "method")
	end
	table.insert(steps, "review")
	return steps
end

-- The rows of a step, in order (the drawer, its taps and its keys). `alt`:
-- the role picked (nil: the session's own).
local function ask_rows(f: Cold.Facts, step: string, alt: Cold.Alt?): { string }
	if step == "warm" then return { "warm-full", "warm-summary" } end
	if step == "role" then
		local rows = { "m-here" }
		for _, a in f.roles do table.insert(rows, "r-" .. a.role) end
		return rows
	end
	if step ~= "method" then return {} end
	local p = if alt ~= nil then alt.prices else f.here
	local rows = { "w-keep" }
	for _, w in p.ways do if not (w.id == "full" and f.undo ~= nil and alt == nil) then table.insert(rows, "w-" .. w.id) end end
	return rows
end

-- The row the keys stand on: the step's answer, else the first row.
local function ask_cursor(st: any, step: string, rows: { string }): number
	if st.cursor == nil or st.cursor_step ~= step then
		local answer = if step == "warm" then (if st.warm == true then "warm-full" elseif st.warm == false then "warm-summary" else nil)
			elseif step == "role" then st.model
			elseif step == "method" then (if st.way ~= nil then "w-" .. st.way else nil) else nil
		st.cursor, st.cursor_step = (if answer ~= nil then table.find(rows, answer) else nil) or 1, step
	end
	return math.clamp(st.cursor, 1, math.max(1, #rows))
end

-- The drawer's state for a pane; it starts from the plan, its role too
-- (answers hidden unfinished leave no role behind).
local function ask_state(s: any, pane: number, f: Cold.Facts): any
	local st = s.ask[pane]
	if st ~= nil then return st end
	local plan = plan_of(s, pane, f)
	st = { tab = 1, fresh = true }
	if plan ~= nil and f.undo ~= nil and plan.way == "full" and plan.role == nil then st.warm, st.way = true, "full"
	elseif plan ~= nil then
		st.warm, st.way = if f.undo ~= nil then false else nil, plan.way
		st.model = if plan.role ~= nil then "r-" .. plan.role else "m-here"
	end
	s.alt[pane] = if plan ~= nil then plan.role else nil
	s.ask[pane] = st
	return st
end

-- A row that cannot be taken: a way that does not fit the window, or none.
local function ask_off(f: Cold.Facts, item: string, alt: Cold.Alt?): boolean
	local id = if item == "warm-full" then "full" elseif string.sub(item, 1, 2) == "w-" then string.sub(item, 3) else nil
	if id == nil then return false end
	local p = if alt ~= nil and item ~= "warm-full" then alt.prices else f.here
	if id == "keep" then return not p.fits end
	for _, w in p.ways do if w.id == id then return w.off == true end end
	return true
end

-- The answers are complete and can run: the way they make, else nil.
local function ask_ready(f: Cold.Facts, st: any, alt: Cold.Alt?): string?
	local way = if st.warm == true then "full" elseif st.way ~= nil and (#f.roles == 0 or st.model ~= nil) then st.way else nil
	if way == nil or ask_off(f, if st.warm == true then "warm-full" else "w-" .. way, alt) then return nil end
	return way
end

local function ask_drawer(ctx: any, agent: any, f: Cold.Facts): any
	local s, pane = view_state(ctx), agent.pane
	local held = s.held[pane] ~= nil and s.held[pane].stage == "offer"
	-- A held send's own message, else the field's.
	local text = if held then s.held[pane].text else draft_text(ctx.ui, pane)
	local st = ask_state(s, pane, f)
	-- The cached full context's recommendation (cost and room; no message
	-- needed), else none.
	local warm_decision = Cold.decide_warm(f, text, V.calls(pane))
	-- A held send opens answered with the recommendation (user, 2026-11-18,
	-- prototype cold-rec B): on the Review, one tap sends it; while the full
	-- context is still cached, on the Context step, the keys on the
	-- recommended row (the user: "ask, the drawer, Context step").
	if st.fresh then
		st.fresh = nil
		local offer = if held then s.held[pane].offer else nil
		local rule = if offer ~= nil then offer.rule else nil
		if rule ~= nil and f.undo ~= nil then
			st.tab, st.cursor, st.cursor_step = 1, if rule == "full" then 1 else 2, "warm"
		elseif rule ~= nil and not ask_off(f, "w-" .. rule, nil) then
			st.warm, st.way = nil, rule
			if #f.roles > 0 then st.model = "m-here" end
			s.alt[pane] = nil
			st.tab = #ask_steps(f, st)
		end
	end
	local alt = if st.warm ~= true then picked(s, pane, f) else nil
	local p = if alt ~= nil then alt.prices else f.here
	-- No judge's recommendation without the message (user, 2026-11-17: "I
	-- don't think we should give a recommendation if we don't know the
	-- user's prompt").
	local decision = if string.find(text, "%S") ~= nil then decision_of(ctx, agent, f, text) else nil
	local steps = ask_steps(f, st)
	st.tab = math.clamp(st.tab, 1, #steps)
	local tab = st.tab
	local step = steps[tab]
	local rows = ask_rows(f, step, alt)
	-- A list's `selected` is a row's full node path: under the card as the
	-- roster finds it (`ctx.card_path`: a crew tab's parts sit in the crew's
	-- card, a projects card in its project card), as lib/v_drawer.luau does.
	local lit_row = rows[ask_cursor(st, step, rows)]
	local card = if ctx.card_path ~= nil then ctx.card_path(agent) else C.path_card(agent.lane, agent.pane)
	-- Where the drawer sits, for the reveal of a step's picked row (show_row).
	st.base = card .. ".quick.drawer"
	local lit = if lit_row ~= nil then st.base .. "." .. step .. "." .. lit_row else nil
	local function way_of(q: Cold.Prices, id: string): any?
		if id == "keep" then return { id = "keep", price = q.price, after = f.tokens, estimate = false, off = not q.fits } end
		for _, w in q.ways do if w.id == id then return w end end
		return nil
	end
	local function cost(q: Cold.Prices, id: string): string
		local w = way_of(q, id)
		if w == nil then return "" end
		return (if w.estimate and w.price ~= nil then "≈" else "") .. price(q, w.price, w.after)
	end
	-- "≈$0.07", or "<$0.01" where a cent would round to nothing.
	local function turn_money(n: number): string
		return if n < 0.005 then "<$0.01" else "≈" .. Cold.money(n)
	end
	-- The cached full context against the summary: their first sends, each
	-- turn after, and the turns after which the summary's cheaper turns win
	-- back its dearer first send.
	local full = way_of(f.here, "full")
	local full_tokens = if full ~= nil then full.after else f.tokens
	local full_now, keep_now = if full ~= nil then full.price else nil, f.here.price
	local full_turn, keep_turn = Cold.per_turn(f.here, full_tokens), Cold.per_turn(f.here, f.tokens)
	local even = Cold.break_even(f)
	-- The recommended way and its reason: the cached full context's
	-- (Cold.decide_warm: "full", or the summary as "keep"), else the judge's.
	local rec_way, rec_reason = nil, nil
	if warm_decision ~= nil then rec_way, rec_reason = warm_decision.rule, warm_decision.reason
	elseif decision ~= nil then rec_way, rec_reason = decision.rule, decision.reason end
	local d = data(ctx)
	local here, here_runs = role_names(d, agent, f, nil)
	-- A role and what it runs as, in one line: `smol · gpt-6.1-terra:auto`.
	local function named(a: Cold.Alt?): string
		local label, runs = role_names(d, agent, f, a)
		return if runs == "" then label else label .. " · " .. runs
	end
	local names = { warm = "Context", role = "Role", method = "Method", review = "Review" }
	local function answered(name: string): boolean
		if name == "warm" then return st.warm ~= nil end
		if name == "role" then return st.model ~= nil end
		if name == "method" then return st.way ~= nil end
		return false
	end
	local items: { any } = {}
	for i, name in steps do
		table.insert(items, { id = name, label = if answered(name) and i ~= tab then { ask_span("✓ ", "success"), ask_span(names[name]) } else { ask_span(names[name]) } })
	end
	local kids: { any } = { U.node("row", { key = "head", role = "omp.ask.head" }, {
		U.node("tabs", { key = "tabs", role = "omp.ask.questions", active = step, items = items, actions = { click = "select" } }),
	}) }
	local lead = if held then "Your message waits. " else ""
	-- A recommended row: a "Recommended" badge after its label (an accent
	-- span, cold.css), its reason first in the detail.
	local function row(key: string, label: string, detail: { any }?, value: { any }?, on: boolean, off: boolean?, rec: string?): any
		local spans = { ask_span(label) }
		if rec ~= nil then
			table.insert(spans, ask_span("Recommended", "accent"))
			detail = detail or {}
			table.insert(detail :: { any }, 1, ask_span(rec .. " · ", "accent"))
		end
		return U.node("item", { key = key, role = "omp.ask.option", label = spans, detail = detail, value = value,
			tone = if on then "accent" else nil, disabled = off })
	end
	if step == "warm" then
		-- Both ways at full worth (user, 2026-11-17: "if ctx is near full and
		-- the next task needs headroom, summary may be a better choice. and
		-- the true cost is broader than simply the first cache write"): the
		-- room each leaves, the first send, each turn after it, and when the
		-- summary's cheaper turns win back its dearer first send.
		table.insert(kids, U.node("md", { key = "q", role = "omp.ask.question", run = false,
			text = lead .. "The full context is cached for " .. cached_for(f, ctx.now) .. " more. Continue from it or from the summary?" }))
		local window = f.here.model.window
		local function used(tokens: number): string
			return Cold.short(tokens) .. " of " .. Cold.short(window) .. " (" .. math.floor(tokens / window * 100 + 0.5) .. "%)"
		end
		local priced = keep_now ~= nil and full_now ~= nil
		local full_detail: { any } = { ask_span(used(full_tokens)) }
		if priced then table.insert(full_detail, ask_span(" · then " .. turn_money(full_turn) .. " a turn")) end
		if Cold.near_window(f) then
			table.insert(full_detail, ask_span(" · Near the window: little room left", "warning"))
		end
		local sum_detail: { any } = { ask_span(used(f.tokens)) }
		if priced then table.insert(sum_detail, ask_span(" · then " .. turn_money(keep_turn) .. " a turn")) end
		if even ~= nil and even > 0 and not (warm_decision ~= nil and rec_way == "keep") then
			table.insert(sum_detail, ask_span(" · cheaper than the full context after " .. even .. (if even == 1 then " turn" else " turns"), "accent"))
		end
		table.insert(sum_detail, ask_span(if #f.roles > 0 then " · next: role and method" else " · next: method", "dim"))
		table.insert(kids, U.node("list", { key = "warm", role = "omp.ask.options", selected = lit }, {
			row("warm-full", FULL_CACHED, full_detail, { ask_span(cost(f.here, "full") .. " now") }, st.warm == true, full == nil or full.off,
				if rec_way == "full" then rec_reason else nil),
			row("warm-summary", "Summary", sum_detail, if keep_now ~= nil then { ask_span(cost(f.here, "keep") .. " now") } else nil, st.warm == false, nil,
				if warm_decision ~= nil and rec_way == "keep" then rec_reason else nil),
		}))
	elseif step == "role" then
		-- One line on a phone (user, 2026-11-29: "give the menu more
		-- height on mobile"): that the role stays after the send is the
		-- Review's.
		table.insert(kids, U.node("md", { key = "q", role = "omp.ask.question", run = false, text = lead .. "Which role should continue?" }))
		-- Each role's model and level after the switch, and on the right
		-- the summary's price on it: one line under the role, so a phone
		-- shows every role of a short cycle (the Method step prices the rest).
		local function detail(runs: string): { any }?
			return if runs ~= "" then { ask_span(runs) } else nil
		end
		local function value(q: Cold.Prices): { any }
			return { ask_span("summary " .. cost(q, "keep")) }
		end
		-- The session's own role first (user, 2026-11-17: "put the current
		-- model at top with "<role> (current)""), then every other role of
		-- omp's cycle (user, 2026-11-29).
		local list: { any } = { row("m-here", here .. " (current)", detail(here_runs), value(f.here), st.model == "m-here") }
		for _, a in f.roles do
			local label, runs = role_names(d, agent, f, a)
			table.insert(list, row("r-" .. a.role, label, detail(runs), value(a.prices), st.model == "r-" .. a.role))
		end
		table.insert(kids, U.node("list", { key = "role", role = "omp.ask.options", selected = lit }, list))
	elseif step == "method" then
		table.insert(kids, U.node("md", { key = "q", role = "omp.ask.question", run = false,
			text = lead .. "Continue from which context" .. (if alt ~= nil then " on **" .. alt.role .. "**" else "") .. "?" }))
		local list: { any } = {}
		for _, key in rows do
			local id = string.sub(key, 3)
			local w = way_of(p, id)
			if w == nil then continue end
			-- Keep the summary: cheapest and roomiest only when no other way
			-- that fits costs less or leaves less behind.
			local sub: string? = nil
			if id == "keep" then
				local cheapest, roomiest = p.price ~= nil, true
				for _, other in p.ways do
					if not other.off and other.price ~= nil and p.price ~= nil and other.price < p.price then cheapest = false end
					if not other.off and other.after < f.tokens then roomiest = false end
				end
				sub = if cheapest and roomiest then "Cheapest, most room" elseif cheapest then "Cheapest" elseif roomiest then "Most room" else nil
			else
				sub = KEEPS[id] or (if w.later ~= nil then with_send(w.later) else nil)
			end
			local detail = { ask_span((if sub ~= nil then sub .. " · " else "") .. (if w.estimate then "≈" else "") .. Cold.short(w.after) .. " after") }
			table.insert(list, row(key, if id == "keep" then "Keep the summary" else NAMES[id] or id, detail,
				{ ask_span(cost(p, id)) }, st.way == id, w.off, if decision ~= nil and decision.rule == id then decision.reason else nil))
		end
		table.insert(kids, U.node("list", { key = "method", role = "omp.ask.options", selected = lit }, list))
	else
		-- The Review: what runs, the room it leaves, what it costs now and on
		-- each turn after.
		local way = if st.warm == true then "full" else st.way
		local q = if st.warm == true then f.here else p
		local w = if way ~= nil then way_of(q, way) else nil
		-- After a role switch the agent stays on the role.
		local note = (if held then "Send runs these, then your message" else "Nothing runs until you send")
			.. (if alt ~= nil then ". The agent then stays on " .. alt.role .. "." else "")
		table.insert(kids, U.node("text", { key = "notice", role = "omp.ask.notice", spans = { ask_span(note) } }))
		local answers = {
			{ k = "Context", v = { ask_span(if st.warm == true then FULL_CACHED elseif way == nil then "—" elseif way == "keep" then "Keep the summary" else NAMES[way] or way) } },
			{ k = "Role", v = { ask_span(named(alt)) } },
			{ k = "Room", v = if w ~= nil then { ask_span((if w.estimate then "≈" else "") .. Cold.short(w.after) .. " of " .. Cold.short(q.model.window) .. " used") } else { ask_span("—", "dim") } },
			{ k = "Cost", v = if w ~= nil and way ~= nil then { ask_span(cost(q, way) .. " now, then " .. turn_money(Cold.per_turn(q, w.after)) .. " a turn") } else { ask_span("—", "dim") } },
		}
		-- The recommendation beside your answers, ✓ when it is yours.
		local follow = rec_way ~= nil and not ask_off(f, if rec_way == "full" and f.undo ~= nil then "warm-full" else "w-" .. rec_way, nil)
		if follow and rec_way ~= nil and rec_reason ~= nil then
			local name = if rec_way == "keep" then "Keep the summary" elseif rec_way == "full" and f.undo ~= nil then FULL_CACHED else NAMES[rec_way] or rec_way
			local yours = way == rec_way and alt == nil
			table.insert(answers, 1, { k = "Recommended", v = if yours
				then { ask_span("✓ ", "success"), ask_span(name), ask_span(" — " .. rec_reason, "dim") }
				else { ask_span(name, "accent"), ask_span(" — " .. rec_reason, "dim") } })
		end
		table.insert(kids, U.node("kv", { key = "answers", role = "omp.ask.answers", items = answers }))
		-- Take it now, and from now on send without asking (Cold.Settings `ask`).
		if follow and rec_way ~= nil and data(ctx).settings.ask ~= "follow" then
			table.insert(kids, U.el("button", { key = "follow", class = "ar-cold-follow",
				title = "Take the recommendation now, and from now on send without asking (Settings › Replies)",
				actions = { click = "cold-follow=" .. pane .. ":" .. rec_way } }, { U.text("ar-cold-follow-t", "Always follow the recommendation", "t") }))
		end
	end
	local acts: { any } = { ask_button("hide", if held then "Cancel" else "Hide", "cold-pop=" .. pane) }
	if tab < #steps then
		table.insert(acts, ask_button("next", "Next", if step == "review" or answered(step) then "cold-next=" .. pane else nil, true))
	else
		local ready = ask_ready(f, st, alt)
		table.insert(acts, ask_button("done", if held then "Send" else "Done", if ready ~= nil then "cold-pick=" .. pane .. ":" .. ready else nil, true))
	end
	table.insert(kids, U.node("row", { key = "actions", role = "omp.actions" }, acts))
	return U.div("ar-cold-ask", { U.node("col", { key = "drawer", role = "ar.cold.ask" }, kids) }, "quick")
end

-- An answer, from a tap or the keys; it moves on to the next step, as omp's
-- ask does. A row that cannot be taken is no answer.
local function ask_pick(s: any, pane: number, st: any, item: string, f: Cold.Facts)
	if ask_off(f, item, if st.warm ~= true then picked(s, pane, f) else nil) then return end
	if item == "warm-full" then
		st.warm, st.way = true, "full"
		s.alt[pane] = nil
	elseif item == "warm-summary" then
		st.warm = false
		if st.way == "full" then st.way = nil end
	elseif item == "m-here" then
		st.model, s.alt[pane] = item, nil
	elseif string.sub(item, 1, 2) == "r-" then
		local a = Cold.alt(f, string.sub(item, 3))
		if a == nil then return end
		st.model, s.alt[pane] = item, a.role
	elseif string.sub(item, 1, 2) == "w-" then
		st.way = string.sub(item, 3)
	else
		return
	end
	st.tab += 1
	st.cursor = nil
end

-- The roster's reveal (roster.luau `queue_frame`, "nearest"); wired there.
V.reveal = function(_roster: any, _path: string) end

-- After a step or a row changes, the step's picked row comes into sight. A
-- short card (a phone with its keyboard up) has room for the tabs, the
-- question and the buttons, and a step taken again kept its rows out of
-- sight under the buttons (user, 2026-12-02: "space gets lost so i cant see
-- the response options"). The drawer's bottom scroll padding (cold.css)
-- keeps the row above them. The Review has no rows: its scroll stays.
local function show_row(roster: any, pane: number)
	local s = state(roster.ui)
	local st = s.ask[pane]
	local agent = agent_of(roster, pane)
	local f = if agent ~= nil then facts(context(roster), agent) else nil
	if st == nil or st.base == nil or f == nil or f.summary == nil then return end
	local steps = ask_steps(f, st)
	local step = steps[math.clamp(st.tab, 1, #steps)]
	local rows = ask_rows(f, step, if st.warm ~= true then picked(s, pane, f) else nil)
	local row = rows[ask_cursor(st, step, rows)]
	if row ~= nil then V.reveal(roster, st.base .. "." .. step .. "." .. row) end
end

-- A `select` on the drawer: a step's tab or a row. False when it is not the
-- drawer's. Its path names the card it sits in; an open crew card in the
-- agents view draws its picked tab's parts (Crew.card), so there the agent
-- is that tab's (`ui.crew_active`), not the lead the card's key names.
function V.select(roster: any, ev: any): boolean
	if type(ev.id) ~= "string" then return false end
	local pane = tonumber(string.match(ev.id, "%.a(%d+)%.quick%.drawer%."))
	local ui = roster.ui
	if pane ~= nil and ui.view == "agents" and pane == ui.open and ui.crew_active ~= nil then
		pane = ui.crew_active
	end
	local list = string.match(ev.id, "([^%.]+)$")
	local s = state(roster.ui)
	local st = if pane ~= nil then s.ask[pane] else nil
	if pane == nil or st == nil or list == nil then return false end
	local agent = agent_of(roster, pane)
	local f = if agent ~= nil then facts(context(roster), agent) else nil
	if f == nil then return true end
	local item = string.match(tostring(ev.item or ""), "([^%.]+)$") or ""
	if list == "tabs" then
		local at = table.find(ask_steps(f, st), item)
		if at ~= nil then st.tab, st.cursor = at, nil end
	else
		ask_pick(s, pane, st, item, f)
	end
	redraw(roster)
	show_row(roster, pane)
	return true
end

-- The drawer's keys, as omp's ask takes them: ↑↓ move over the rows, ⏎ or a
-- row's number answers and moves on, ⏎ on the Review is Done (Send), ←→ go
-- between the steps. Esc is V.key's: it hides, and cancels a held send.
local function ask_key(roster: any, key: any): boolean
	local s, pane = state(roster.ui), C.open_pane(roster.ui)
	local st = if pane ~= nil then s.ask[pane] else nil
	-- Not while a field takes the keys: the reply's or the search's.
	if pane == nil or st == nil or not s.pop[pane] or roster.ui.editing ~= nil or roster.ui.search_open then return false end
	local agent = agent_of(roster, pane)
	local f = if agent ~= nil then facts(context(roster), agent) else nil
	if f == nil or f.summary == nil then return false end
	local steps = ask_steps(f, st)
	local tab = math.clamp(st.tab, 1, #steps)
	local alt = if st.warm ~= true then picked(s, pane, f) else nil
	local rows = ask_rows(f, steps[tab], alt)
	local cur = ask_cursor(st, steps[tab], rows)
	local digit = if type(key.text) == "string" then tonumber(string.match(key.text, "^([1-9])$")) else nil
	if key.name == "up" or key.name == "down" then
		if #rows > 0 then st.cursor = math.clamp(cur + (if key.name == "up" then -1 else 1), 1, #rows) end
	elseif key.name == "left" or key.name == "right" then
		st.tab, st.cursor = math.clamp(tab + (if key.name == "left" then -1 else 1), 1, #steps), nil
	elseif digit ~= nil and rows[digit] ~= nil then
		ask_pick(s, pane, st, rows[digit], f)
	elseif ReturnKey.submit(key, true) or key.name == "enter" then
		local ready = ask_ready(f, st, alt)
		if rows[cur] ~= nil then ask_pick(s, pane, st, rows[cur], f)
		elseif ready ~= nil then V.act(roster, "cold-pick", pane .. ":" .. ready, s.perform or function() end) end
	else
		return false
	end
	show_row(roster, pane)
	return true
end

local function find(nodes: { any }, key: string): (any, number?)
	for i, node in nodes do if type(node) == "table" and node.p ~= nil and node.p.key == key then return node, i end end
	return nil, nil
end

function V.decorate(ctx: any, agent: any, out: { any })
	local s, pane = view_state(ctx), agent.pane
	local pending = s.held[pane]
	if pending ~= nil then
		-- The row shows the current step; its title names the whole sequence.
		local label: string? = nil
		local glyph = "shrink"
		if pending.stage == "restoring" then
			-- The cached full context comes back before the send ("Never" followed Cold.decide_warm).
			label, glyph = "Restoring the full context, then sending · " .. pending.offer.reason, "revert"
		elseif pending.stage == "compacting" and pending.plan ~= nil then
			local pl = pending.plan
			local name = NAMES[pl.way] or pl.way
			local then_send = if pl.way == "keep" then "your message" else string.lower(name) .. ", then your message"
			label = if pending.doing == "role" then "Switching to " .. pl.role .. ", then " .. then_send
				elseif pl.way == "keep" then "Sending your message"
				else name .. ", then your message"
			-- Simul followed the recommendation without asking (the setting).
			if pending.followed then label ..= " · Recommended: " .. pending.offer.reason end
			if pending.doing == "role" then glyph = "repeat"
			elseif pl.way == "full" then glyph = "revert"
			elseif pl.way == "keep" then glyph = "send" end
		end
		local reply = find(out, "reply")
		local send = if reply ~= nil then find(reply.c or {}, "send") else nil
		if send ~= nil then
			-- Only one glyph moves, and the reply cannot send twice.
			send.p.class = (send.p.class or "") .. (if label == nil then " is-flying" else " is-off")
			send.p.actions = nil
		end
		if label ~= nil then
			local row = U.div("ar-cold-held", { U.wait_glyph(glyph, label, "g") }, "quick")
			local _, at = find(out, "quick")
			if at ~= nil then out[at] = row else local _, before = find(out, "reply"); table.insert(out, before or (#out + 1), row) end
		end
	end
	local f = facts(ctx, agent)
	if f == nil or not warns(ctx, agent, f) then return end
	local _, at = find(out, "ctx")
	if at ~= nil then
		local kids = { U.el("button", { key = "hit", class = "ar-cold-hit", title = "Cold cache choices", actions = { click = "cold-pop=" .. pane } }) }
		table.insert(out, at + 1, U.div("ar-cold-anchor", kids, "cold"))
	end
	-- With the summary the choices are a drawer in the card, in the place of
	-- the ask's row.
	if s.pop[pane] and f.summary ~= nil then
		local node = ask_drawer(ctx, agent, f)
		local _, q = find(out, "quick")
		if q ~= nil then out[q] = node else local _, before = find(out, "reply"); table.insert(out, before or (#out + 1), node) end
	end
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
			"Without a plan or a cache-only choice, the judge runs in every mode. It sends the earlier chat, summary, last reply and your message to its provider.",
			"So far Simul asked on " .. tostring(counts.shown or 0) .. " of " .. tostring(counts.sends or 0) .. " sends without a plan, and you took its recommendation " .. tostring(counts.accepted or 0) .. " times.",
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
	-- A planned send's role switch goes through the roster's act (a role is
	-- only ever picked with a tap, so this is set by then).
	s.perform = run
	if act == "cold-pop" then
		local pane = tonumber(value)
		if pane ~= nil then
			-- Closing the drawer that holds a message cancels the send.
			if s.pop[pane] and s.held[pane] ~= nil and s.held[pane].stage == "offer" then V.cancel(roster, pane)
			else s.pop[pane] = not s.pop[pane] or nil end
			-- Each opening starts at the first step.
			s.ask[pane] = nil
		end
	elseif act == "cold-next" then
		local st = s.ask[tonumber(value) or -1]
		if st ~= nil then
			st.tab, st.cursor = st.tab + 1, nil
			show_row(roster, tonumber(value) :: number)
		end
	elseif act == "cold-pick" then
		-- The drawer's Done (or Send): its answers, with the role of the model step.
		local pane_text, way = string.match(value or "", "^(%d+):(%a+)$")
		local pane = tonumber(pane_text)
		local agent = if pane ~= nil then agent_of(roster, pane) else nil
		local f = if agent ~= nil then facts(context(roster), agent) else nil
		if pane == nil or way == nil or f == nil or f.summary == nil then return true end
		s.ask[pane] = nil
		if s.held[pane] ~= nil and s.held[pane].stage == "offer" then pick_held(roster, pane, way); return true end
		-- A send still waiting for the judge gives way to the plan: its message
		-- goes back to the field, to be sent with the plan.
		if s.held[pane] ~= nil and s.held[pane].stage == "waiting" then V.cancel(roster, pane) end
		s.plan[pane] = plan_for(s, pane, f, way)
		s.pop[pane] = nil
	elseif act == "cold-alt" then
		-- The overlay's role tab (a cold card with no summary): a role, or
		-- none for the session's own.
		local pane_text, role = string.match(value or "", "^(%d+):([%w_%-]*)$")
		local pane = tonumber(pane_text)
		if pane ~= nil then s.alt[pane] = if role ~= "" then role else nil end
	elseif act == "cold-follow" then
		-- "Always follow the recommendation": from now on Simul sends without
		-- asking (Settings › Replies undoes it), and takes it now, on the
		-- agent's own role.
		local settings = Cold.settings(get(Cold.SETTINGS_KEY))
		settings.ask = "follow"
		Kv.shared(tern, Cold.SETTINGS_KEY, settings)
		local pane = tonumber(string.match(value or "", "^(%d+):"))
		if pane ~= nil then s.alt[pane] = nil end
		return V.act(roster, "cold-pick", value, run)
	elseif act == "cold-set" then
		local settings = Cold.settings(get(Cold.SETTINGS_KEY))
		local name, choice = string.match(value or "", "^(%a+):(.+)$")
		if name ~= nil then (settings :: any)[name] = tonumber(choice) or choice end
		Kv.shared(tern, Cold.SETTINGS_KEY, Cold.settings(settings))
	elseif act == "cold-go" then
		-- A cold card with no summary: the step runs at once, on the tab's
		-- role (`<pane>:<way>:<role>`) or the session's own (`<pane>:<way>`).
		local pane_text, way_id, role = string.match(value or "", "^(%d+):(%a+):?([%w_%-]*)$")
		local pane = tonumber(pane_text)
		local agent = if pane ~= nil then agent_of(roster, pane) else nil
		local f = if agent ~= nil then facts(context(roster), agent) else nil
		if f == nil or pane == nil then return true end
		-- The tab's role, unless the session got there meanwhile (then the
		-- step runs on it as the session's own); a role no longer offered
		-- runs nothing, and the overlay draws again.
		local d = data(context(roster))
		local on = ModelRole.current(roles_of(d, agent), agent.current_model, agent.model_role, d.order)
		local wanted = if role ~= nil and role ~= "" and role ~= on then role else nil
		local alt = Cold.alt(f, wanted)
		if wanted ~= nil and alt == nil then return true end
		if alt ~= nil and switch_busy(roster, pane, agent) then s.pop[pane] = nil; return true end
		V.cancel(roster, pane)
		local p = if alt ~= nil then alt.prices else f.here
		local chosen = nil
		for _, way in p.ways do if way.id == way_id and not way.off then chosen = way end end
		if way_id ~= "keep" and chosen == nil then return true end
		local session = agent.omp_session
		local function apply()
			local current = agent_of(roster, pane)
			if current == nil or current.omp_session ~= session then return end
			if chosen ~= nil then run("cmd", pane .. ":" .. chosen.cmd) end
		end
		if alt ~= nil then
			-- The switch goes as the menu's does: omp's Ctrl+P, so omp records
			-- the role (lib/role_switch.luau). The step follows once the
			-- session is on the role; the switch bounds the wait
			-- (RoleSwitch.busy) and says on the card why it stopped short.
			local target = alt.role
			run("role-switch", pane .. ":" .. target)
			local function look()
				local current = agent_of(roster, pane)
				if current == nil or current.omp_session ~= session then redraw(roster); return end
				if ModelRole.current(roles_of(d, current), current.current_model, current.model_role, d.order) == target then apply(); return end
				if not RoleSwitch.busy(pane) then redraw(roster); return end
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
	if ask_key(roster, key) then redraw(roster); return true end
	local pending = if pane ~= nil then s.held[pane] else nil
	if pending ~= nil and pane ~= nil then
		if key.name == "escape" then V.cancel(roster, pane); edit(pane); redraw(roster); return true end
		-- Return with the drawer holding the message takes the recommendation.
		if ReturnKey.submit(key, true) then
			if pending.stage == "offer" then pick_held(roster, pane, pending.offer.default) end
			return true
		end
		if roster.ui.editing == pane and (key.text ~= nil or key.name == "backspace" or key.name == "delete" or key.name == "paste") then V.cancel(roster, pane) end
	end
	if key.name == "escape" and next(s.pop) ~= nil then
		-- A drawer that holds a message cancels its send as it closes.
		for open in s.pop do
			local held = s.held[open]
			if held ~= nil and held.stage == "offer" then V.cancel(roster, open) end
		end
		s.pop, s.ask = {}, {}
		redraw(roster)
		return true
	end
	return false
end

-- A held send runs its steps (the card keeps the room for their row).
function V.held(ui: any, pane: number): boolean
	local pending = state(ui).held[pane]
	return pending ~= nil and (pending.stage == "compacting" or pending.stage == "restoring")
end

-- The choices of a cold card with no summary in the roster's layer (user,
-- 2026-11-17, prototype cold-sep C: "better separation from the other UI
-- when open, esp mobile"): Tern's modal backdrop dims the block and
-- closes on a tap. On a phone (the settings sheet's rule: ≤ 60 columns
-- or ≤ 22 rows) a bottom drawer; elsewhere anchored on the context line,
-- opening above it, as the ask pop-out. `path`: the open card's node path.
-- Nil when they do not show (with the summary they are in the card).
function V.popover(ctx: any, agent: any, path: string?): any?
	if agent == nil or path == nil or not view_state(ctx).pop[agent.pane] then return nil end
	local f = facts(ctx, agent)
	if f == nil or f.summary ~= nil or not warns(ctx, agent, f) then return nil end
	local pane = agent.pane
	local body = U.div("ar-cold-pop", popup(ctx, agent, f), "pop")
	local drawer = (ctx.ui.settings_cols or 100) <= 60 or (ctx.ui.settings_rows or 40) <= 22
	local props: any = {
		key = "coldpop", role = "ar.coldpop", size = "md", head = "",
		modal = true, actions = { outside = "cold-pop=" .. pane },
	}
	if drawer then props.side = "bottom"
	else props.anchor = { node = require("./ask_bubble").ctx_path(path, pane), side = "above" } end
	return U.node("col", nil, { U.div("ar-cold-layer", { U.node("overlay", props, { body }) }, "scrim") })
end

return V
