--!strict
-- The open card's body: its parts laid out by the `card_style` setting (user,
-- 2026-11-06, after the card-overhaul prototype: "i actually like all of
-- them ... a three way toggle for the user to select? (C as default)").
-- Tern's agent view folds a stretch of work into one quiet line ("Worked for
-- 4.5s · Read ×2 · Bash ×3 · Grep · 2 thoughts ›"); every style folds the
-- turn's calls the same way and differs in how it shows the parts:
--   tabs    (default) a tab strip under the header: Now (a working agent) or
--           Message, Plan, Calls, Agents with their counts; the body shows
--           the chosen tab alone
--   stream  Tern's transcript: folded lines (the calls, the plan, the
--           subagents, the loop), then what it says or its message, then the
--           call it runs now; a tap opens a line, several may be open
--   rows    a label column (now, running, plan, calls, agents, loop,
--           context), one line each; a tap opens one row at a time; the
--           context is a row, so the card has no context line
-- `[` and `]` step through the parts (Body.step): the tab, the open row, or
-- the one open line. Taps act `part=<pane>:<part>` (Body.tap).
--
-- The parts:
--   calls   the turn's calls folded (C.Work; from the last C.LIMIT.tools
--           calls when the whole turn was not read: its counts then read
--           as a floor, `8+`), opening to the calls themselves, oldest
--           first, the running one with a spinner; a tap on a call shows
--           its whole input (the card's own `tool=` act)
--   plan    the to-do list by phase (v_card's todo rows)
--   agents  the subagents (v_card's subagent rows)
-- The card's own builders come in as a Kit, so this module never requires
-- v_card.luau.

local C = require("./contracts")
local U = require("./ui")

local Body = {}

export type Kit = {
	todo_nodes: ({ C.Task }) -> any,
	sub_nodes: ({ C.Subagent }) -> any,
	tool_summary: (C.Tool) -> (string, string),
}

-- The style the settings hold (CHOICES.card_style; tabs by default).
function Body.style(ctx: C.ViewCtx): string
	return C.read_choice("card_style", ctx.settings.card_style) :: string
end

-- Whether the card keeps its context line under the body (rows shows a row).
function Body.context_line(ctx: C.ViewCtx): boolean
	return Body.style(ctx) ~= "rows"
end

-- The turn ------------------------------------------------------------------------

-- A tool's name as the card writes it: omp's name in lower case, as every
-- label of the roster is (`read`, `bash`, `web search`); to-dos and asks have
-- their own places.
local SKIP: { [string]: boolean } = { todo = true, ask = true }

local function label_of(name: string): string
	local label = string.gsub(name, "_", " ")
	return label
end

-- The work of the open card's turn: the detail's whole-turn tally, else one
-- made from the calls it holds (not whole).
local function work_of(detail: C.Detail): C.Work?
	if detail.work ~= nil and detail.work.calls > 0 then
		return detail.work
	end
	local tools = detail.tools
	if tools == nil or #tools == 0 then
		return nil
	end
	local kinds: { C.Tally } = {}
	local by: { [string]: C.Tally } = {}
	local calls, failed = 0, 0
	for _, tool in tools do
		local name = string.lower(tool.name)
		if SKIP[name] then
			continue
		end
		calls += 1
		local tally = by[name]
		if tally == nil then
			tally = { name = name, n = 0 }
			by[name] = tally
			table.insert(kinds, tally)
		end
		tally.n += 1
		if tool.failed then
			failed += 1
		end
	end
	if calls == 0 then
		return nil
	end
	local work = detail.work
	return {
		kinds = kinds,
		calls = calls,
		failed = failed,
		thoughts = nil,
		started = if work ~= nil then work.started else nil,
		ended = if work ~= nil then work.ended else nil,
		whole = false,
	}
end

local function plural(n: number, one: string, many: string): string
	return tostring(n) .. " " .. (if n == 1 then one else many)
end

local function count_text(work: C.Work): string
	return tostring(work.calls) .. (if work.whole then "" else "+")
end

-- "read ×4 · grep · bash ×3"; a non-breaking space keeps a count by its name.
local function kinds_text(work: C.Work): string
	local parts: { string } = {}
	for _, tally in work.kinds do
		local label = label_of(tally.name)
		table.insert(parts, if tally.n > 1 then label .. "\u{a0}×" .. tostring(tally.n) .. (if work.whole then "" else "+") else label)
	end
	return table.concat(parts, " · ")
end

local function span(secs: number): string
	if secs < 60 then
		return string.format("%ds", math.floor(secs))
	elseif secs < 3600 then
		return string.format("%dm", math.floor(secs / 60))
	end
	return string.format("%dh %dm", math.floor(secs / 3600), math.floor(secs % 3600 / 60))
end

-- "working for 14m" or "worked for 4m"; without a start, the bare verb.
local function lead_text(ctx: C.ViewCtx, agent: C.Agent, work: C.Work): string
	local working = agent.state == "working"
	local lead = if working then "working" else "worked"
	local started = work.started or (if working then agent.since else nil)
	local ended = if working then ctx.now else work.ended
	if started ~= nil and ended ~= nil and ended >= started then
		lead ..= " for " .. span(ended - started)
	end
	return lead
end

local function thoughts_text(work: C.Work): string?
	return if work.thoughts ~= nil and work.thoughts > 0 then plural(work.thoughts, "thought", "thoughts") else nil
end

local function failed_node(work: C.Work): any?
	if work.failed == 0 then
		return nil
	end
	return U.text("ar-part-bad", tostring(work.failed) .. "\u{a0}failed", "bad")
end

-- The parts ------------------------------------------------------------------------

type Parts = {
	agent: C.Agent,
	detail: C.Detail?,
	work: C.Work?,
	tasks: { C.Task }?,
	subs: { C.Subagent }?,
	say: string?,
	loop: string?,
	text: { any }, -- the card's message nodes (needs-you, idle)
	where: any?, -- an idle card's folder line
}

local function parts_of(ctx: C.ViewCtx, agent: C.Agent, text: { any }, where: any?): Parts
	local detail = if ctx.detail ~= nil and ctx.detail.pane == agent.pane then ctx.detail else nil
	local loop: string? = nil
	if agent.loop ~= nil and agent.loop.holds then
		local partner = string.match(agent.loop.partner_title, "(%u[%u%d_%-]+):") or agent.loop.partner_title
		loop = string.format("⇄ %s · %d handoffs/h", partner, math.floor(agent.loop.handoffs_hour))
	end
	return {
		agent = agent,
		detail = detail,
		work = if detail ~= nil then work_of(detail) else nil,
		tasks = if detail ~= nil and detail.tasks ~= nil and #detail.tasks > 0 then detail.tasks else nil,
		subs = if detail ~= nil and detail.subagents ~= nil and #detail.subagents > 0 then detail.subagents else nil,
		say = if detail ~= nil and agent.state == "working" then detail.say else nil,
		loop = loop,
		text = text,
		where = where,
	}
end

-- The parts a card has, in order: what `[` `]` step through and the tabs.
local function ids_of(p: Parts): { string }
	local ids: { string } = { if p.agent.state == "working" then "now" else "message" }
	if p.tasks ~= nil then
		table.insert(ids, "plan")
	end
	if p.work ~= nil then
		table.insert(ids, "calls")
	end
	if p.subs ~= nil then
		table.insert(ids, "agents")
	end
	return ids
end

local function plan_text(agent: C.Agent, tasks: { C.Task }): string
	local progress = agent.progress
	if progress == nil or progress.total <= 0 or progress.unavailable then
		return plural(#tasks, "to-do", "to-dos")
	end
	local text = string.format("%d of %d done", progress.done, progress.total)
	if progress.phase_i ~= nil and progress.phase_n ~= nil then
		text ..= string.format(" · phase %d of %d", progress.phase_i, progress.phase_n)
	end
	return text
end

local function subs_text(subs: { C.Subagent }): string
	local running, done = 0, 0
	for _, sub in subs do
		if sub.state == "running" then
			running += 1
		else
			done += 1
		end
	end
	local parts: { string } = {}
	if running > 0 then
		table.insert(parts, tostring(running) .. " running")
	end
	if done > 0 then
		table.insert(parts, tostring(done) .. " done")
	end
	return table.concat(parts, " · ")
end

local function spinner(): any
	return U.el("span", { class = "ar-part-spin" }, { U.node("spinner", { style = "braille", tone = "accent" }) })
end

-- The calls the card holds, oldest first as a transcript reads; a call the
-- feed saw start and not end (C.Tool.running) has the spinner. The card holds the last
-- C.LIMIT.tools calls: when the turn made more (or only part of it was
-- read), a note over them says so.
local function call_rows(ctx: C.ViewCtx, p: Parts, kit: Kit): any
	local rows: { any } = {}
	local listed = 0
	local tools = if p.detail ~= nil and p.detail.tools ~= nil then p.detail.tools else {}
	local working = p.agent.state == "working"
	for i, tool in tools do
		if SKIP[string.lower(tool.name)] then
			continue
		end
		listed += 1
		local id = tostring(p.agent.pane) .. ":" .. (tool.id or tostring(i))
		local open = ctx.ui.tool_open == id and tool.full ~= nil
		local icon, line = kit.tool_summary(tool)
		local live = working and tool.running == true
		local kids: { any } = {
			if live then spinner() else U.el("span", { class = "ar-tool-i" }, { U.icon(icon) }),
			U.text("ar-tool-t", line, "t"),
		}
		if tool.failed then
			table.insert(kids, U.text("ar-tool-x", "failed", "x"))
		end
		table.insert(rows, U.el("button", {
			key = "l" .. tostring(i),
			class = "ar-tool" .. (if tool.failed then " is-failed" else "") .. (if open then " is-open" else "") .. (if live then " is-live" else ""),
			title = tool.full or line,
			actions = if tool.full ~= nil then { click = "tool=" .. id } else nil,
		}, kids))
		if open then
			table.insert(rows, U.text("ar-tool-full", tool.full :: string, "f" .. tostring(i)))
		end
	end
	local work = p.work
	if work ~= nil and listed > 0 and (not work.whole or listed < work.calls) then
		local note = if work.whole
			then string.format("the last %d of %d calls", listed, work.calls)
			else "the last " .. plural(listed, "call", "calls")
		table.insert(rows, 1, U.text("ar-part-note", note, "last"))
	end
	return U.div("ar-calls", rows, "calls")
end

-- The call running now, alone: the last one the feed saw start and not end.
-- Nothing without that evidence: a call that ended while omp writes its next
-- reply is not running (the header's step still names the last call).
local function live_line(p: Parts, kit: Kit): any?
	local tools = if p.detail ~= nil then p.detail.tools else nil
	if p.agent.state ~= "working" or tools == nil then
		return nil
	end
	for i = #tools, 1, -1 do
		if tools[i].running == true then
			local _, line = kit.tool_summary(tools[i])
			return U.div("ar-live", { spinner(), U.text("ar-live-t", line, "t") }, "live")
		end
	end
	return nil
end

local function chev(open: boolean): any
	return U.el("span", { class = "ar-chev", key = "chev" }, { U.icon(if open then "chev" else "chev-r") })
end

-- A part that opens: a button with its own act (Tern gives a click to the
-- innermost act, so the body's jump does not fire).
local function opener(pane: number, id: string, open: boolean, class: string, kids: { any }): any
	local all = table.clone(kids)
	table.insert(all, chev(open))
	return U.el("button", {
		key = "o-" .. id,
		class = class .. (if open then " is-open" else ""),
		actions = { click = "part=" .. tostring(pane) .. ":" .. id },
	}, all)
end

local function body(agent: C.Agent, class: string, kids: { any }): any
	return U.el("div", {
		key = "body",
		class = "ar-card-body ar-parts " .. class,
		actions = { click = "card=" .. tostring(agent.pane) },
	}, kids)
end

local function mini_meter(done: number, total: number, tone: string?): any
	return U.el("span", { class = "ar-mini" .. (if tone ~= nil then " " .. tone else ""), key = "mini" }, { U.meter(done, total) })
end

-- Stream -------------------------------------------------------------------------

local function stream(ctx: C.ViewCtx, p: Parts, kit: Kit): any
	local pane = p.agent.pane
	local folds = ctx.ui.folds or {}
	local function is_open(id: string): boolean
		return folds[tostring(pane) .. ":" .. id] == true
	end
	local lines: { any } = {}
	local work = p.work
	if work ~= nil then
		local open = is_open("calls")
		local kids: { any } = { U.text("ar-fold-t", lead_text(ctx, p.agent, work), "lead") }
		local kinds = kinds_text(work)
		if kinds ~= "" then
			table.insert(kids, U.text("ar-fold-t", "· " .. kinds, "kinds"))
		end
		local thoughts = thoughts_text(work)
		if thoughts ~= nil then
			table.insert(kids, U.text("ar-fold-t", "· " .. thoughts, "th"))
		end
		local bad = failed_node(work)
		if bad ~= nil then
			table.insert(kids, U.text("ar-fold-t", "·", "dot"))
			table.insert(kids, bad)
		end
		table.insert(lines, opener(pane, "calls", open, "ar-fold", kids))
		if open then
			table.insert(lines, U.div("ar-fold-open", { call_rows(ctx, p, kit) }, "calls-open"))
		end
	end
	if p.tasks ~= nil then
		local open = is_open("plan")
		table.insert(lines, opener(pane, "plan", open, "ar-fold", {
			U.text("ar-fold-t", "plan", "lead"),
			U.text("ar-fold-t", "· " .. plan_text(p.agent, p.tasks), "kinds"),
		}))
		if open then
			table.insert(lines, U.div("ar-fold-open", { kit.todo_nodes(p.tasks) }, "plan-open"))
		end
	end
	if p.subs ~= nil then
		local open = is_open("agents")
		table.insert(lines, opener(pane, "agents", open, "ar-fold", {
			U.text("ar-fold-t", plural(#p.subs, "subagent", "subagents"), "lead"),
			U.text("ar-fold-t", "· " .. subs_text(p.subs), "kinds"),
		}))
		if open then
			table.insert(lines, U.div("ar-fold-open", { kit.sub_nodes(p.subs) }, "agents-open"))
		end
	end
	if p.loop ~= nil then
		table.insert(lines, U.div("ar-fold is-static", { U.text("ar-fold-t", p.loop, "lead") }, "loop"))
	end
	local kids: { any } = {}
	if #lines > 0 then
		table.insert(kids, U.div("ar-folds", lines, "folds"))
	end
	if p.where ~= nil then
		table.insert(kids, p.where)
	end
	if p.say ~= nil then
		table.insert(kids, U.text("ar-part-say", p.say, "say"))
	end
	for _, node in p.text do
		table.insert(kids, node)
	end
	local live = live_line(p, kit)
	if live ~= nil then
		table.insert(kids, live)
	end
	return body(p.agent, "is-stream", kids)
end

-- Rows ----------------------------------------------------------------------------

local function rows(ctx: C.ViewCtx, p: Parts, kit: Kit): any
	local pane = p.agent.pane
	local opened = if ctx.ui.picks ~= nil then ctx.ui.picks[pane] else nil
	local grid: { any } = {}
	local function add(id: string, label: string, value: { any }, content: (() -> any)?)
		local kids: { any } = { U.text("ar-part-k", label, "k"), U.div("ar-part-v", value, "v") }
		if content == nil then
			table.insert(grid, U.div("ar-part-row", kids, "r-" .. id))
			return
		end
		local open = opened == id
		table.insert(grid, opener(pane, id, open, "ar-part-row is-opener", kids))
		if open then
			table.insert(grid, U.div("ar-part-open", { content() }, "x-" .. id))
		end
	end
	local agent = p.agent
	if p.say ~= nil then
		add("now", "now", { U.text("ar-part-say", p.say, "t") })
	end
	local live = live_line(p, kit)
	if live ~= nil then
		add("running", "running", { live })
	end
	local tasks = p.tasks
	if tasks ~= nil then
		local value: { any } = { U.text("ar-part-t", plan_text(agent, tasks), "t") }
		local progress = agent.progress
		if progress ~= nil and progress.total > 0 and not progress.unavailable then
			table.insert(value, mini_meter(progress.done, progress.total))
		end
		add("plan", "plan", value, function()
			return kit.todo_nodes(tasks)
		end)
	end
	local work = p.work
	if work ~= nil then
		local value: { any } = { U.text("ar-part-t", kinds_text(work), "t") }
		local bad = failed_node(work)
		if bad ~= nil then
			table.insert(value, bad)
		end
		local time = lead_text(ctx, agent, work)
		local thoughts = thoughts_text(work)
		if thoughts ~= nil then
			time ..= " · " .. thoughts
		end
		table.insert(value, U.text("ar-part-t is-mute", time, "time"))
		add("calls", (if work.calls == 1 and work.whole then "1 call" else count_text(work) .. " calls"), value, function()
			return call_rows(ctx, p, kit)
		end)
	end
	local subs = p.subs
	if subs ~= nil then
		add("agents", "agents", { U.text("ar-part-t", plural(#subs, "subagent", "subagents") .. " · " .. subs_text(subs), "t") }, function()
			return kit.sub_nodes(subs)
		end)
	end
	if p.loop ~= nil then
		add("loop", "loop", { U.text("ar-part-t", p.loop, "t") })
	end
	if agent.context ~= nil then
		local share = math.clamp(agent.context, 0, 1)
		local percent = math.floor(share * 100 + 0.5)
		local tone = if share >= C.THRESHOLD.context_bad then "is-bad" elseif share >= C.THRESHOLD.context_warn then "is-warn" else nil
		local text = if agent.context_total ~= nil then string.format("%d%% of %s", percent, agent.context_total) else string.format("%d%%", percent)
		add("context", "context", {
			U.text("ar-part-t" .. (if tone ~= nil then " " .. tone else ""), text, "t"),
			mini_meter(percent, 100, tone),
		})
	end
	local kids: { any } = {}
	if p.where ~= nil then
		table.insert(kids, p.where)
	end
	if #grid > 0 then
		table.insert(kids, U.div("ar-part-rows", grid, "grid"))
	end
	if #p.text > 0 then
		table.insert(kids, U.div("ar-parts-text" .. (if #grid > 0 then " is-after" else ""), p.text, "text"))
	end
	return body(agent, "is-rows", kids)
end

-- Tabs ----------------------------------------------------------------------------

local TAB_LABEL: { [string]: string } = { now = "now", message = "message", plan = "plan", calls = "calls", agents = "agents" }

-- The tab a card shows: the one picked, while the card still has it, else its
-- first.
local function chosen_tab(ctx: C.ViewCtx, ids: { string }, pane: number): string
	local picked = if ctx.ui.picks ~= nil then ctx.ui.picks[pane] else nil
	if picked ~= nil and table.find(ids, picked) ~= nil then
		return picked
	end
	return ids[1]
end

local function tabs(ctx: C.ViewCtx, p: Parts, kit: Kit, out: { any })
	local agent = p.agent
	local pane = agent.pane
	local ids = ids_of(p)
	local chosen = chosen_tab(ctx, ids, pane)
	if #ids > 1 then
		local strip: { any } = {}
		for _, id in ids do
			local kids: { any } = { U.text("ar-ptab-l", TAB_LABEL[id], "l") }
			local count: string? = nil
			local bad = false
			local progress = agent.progress
			if id == "plan" and p.tasks ~= nil then
				count = if progress ~= nil and progress.total > 0 and not progress.unavailable
					then string.format("%d/%d", progress.done, progress.total)
					else tostring(#p.tasks)
			elseif id == "calls" and p.work ~= nil then
				count = count_text(p.work)
				bad = p.work.failed > 0
			elseif id == "agents" and p.subs ~= nil then
				count = tostring(#p.subs)
			end
			if count ~= nil then
				table.insert(kids, U.text("ar-ptab-n" .. (if bad then " is-bad" else ""), count, "n"))
			end
			table.insert(strip, U.el("button", {
				key = "t-" .. id,
				class = "ar-ptab" .. (if id == chosen then " is-on" else ""),
				title = if bad and p.work ~= nil then plural(p.work.failed, "call", "calls") .. " failed" else nil,
				actions = { click = "part=" .. tostring(pane) .. ":" .. id },
			}, kids))
		end
		table.insert(out, U.div("ar-ptabs", strip, "tabs"))
	end
	local kids: { any } = {}
	if chosen == "now" or chosen == "message" then
		if p.where ~= nil then
			table.insert(kids, p.where)
		end
		if p.say ~= nil then
			table.insert(kids, U.text("ar-part-say", p.say, "say"))
		end
		for _, node in p.text do
			table.insert(kids, node)
		end
		if p.loop ~= nil then
			table.insert(kids, U.text("ar-part-note", p.loop, "loop"))
		end
		local live = live_line(p, kit)
		if live ~= nil then
			table.insert(kids, live)
		end
	elseif chosen == "plan" and p.tasks ~= nil then
		table.insert(kids, U.text("ar-part-note", plan_text(agent, p.tasks), "sum"))
		table.insert(kids, kit.todo_nodes(p.tasks))
	elseif chosen == "calls" and p.work ~= nil then
		local work = p.work
		local sum = lead_text(ctx, agent, work) .. " · " .. kinds_text(work)
		local thoughts = thoughts_text(work)
		if thoughts ~= nil then
			sum ..= " · " .. thoughts
		end
		local line: { any } = { U.text("ar-part-note", sum, "t") }
		local bad = failed_node(work)
		if bad ~= nil then
			table.insert(line, U.text("ar-part-note", "·", "dot"))
			table.insert(line, bad)
		end
		table.insert(kids, U.div("ar-part-sum", line, "sum"))
		table.insert(kids, call_rows(ctx, p, kit))
	elseif chosen == "agents" and p.subs ~= nil then
		table.insert(kids, U.text("ar-part-note", subs_text(p.subs), "sum"))
		table.insert(kids, kit.sub_nodes(p.subs))
	end
	table.insert(out, body(agent, "is-tabs", kids))
end

-- Entry points ----------------------------------------------------------------------

-- Adds the open card's body to `out` (after its header): `text` is its
-- message (needs-you, idle), `where` an idle card's folder line. Returns
-- whether it added anything: a working card with nothing read yet has no
-- parts, and the caller fills the room as before.
function Body.render(ctx: C.ViewCtx, agent: C.Agent, kit: Kit, out: { any }, text: { any }, where: any?): boolean
	local p = parts_of(ctx, agent, text, where)
	if p.work == nil and p.tasks == nil and p.subs == nil and p.say == nil and p.loop == nil and #p.text == 0 and where == nil then
		return false
	end
	local style = Body.style(ctx)
	if style == "stream" then
		table.insert(out, stream(ctx, p, kit))
	elseif style == "rows" then
		table.insert(out, rows(ctx, p, kit))
	else
		tabs(ctx, p, kit, out)
	end
	return true
end

-- The parts `[` and `]` step through, in order: rows and stream leave out the
-- parts that do not open (now, message).
function Body.ids(ctx: C.ViewCtx, agent: C.Agent): { string }
	local ids = ids_of(parts_of(ctx, agent, {}, nil))
	if Body.style(ctx) == "tabs" then
		return ids
	end
	local out: { string } = {}
	for _, id in ids do
		if id ~= "now" and id ~= "message" then
			table.insert(out, id)
		end
	end
	return out
end

-- A tap on a part (`part=<pane>:<id>`): tabs picks the tab; rows opens the
-- row, or closes it when open; stream opens or closes the line.
function Body.tap(ctx: C.ViewCtx, ui: C.Ui, value: string?)
	local pane_text, id = string.match(value or "", "^(%d+):([%w_]+)$")
	local pane = tonumber(pane_text)
	if pane == nil or id == nil then
		return
	end
	local style = Body.style(ctx)
	if style == "stream" then
		local folds = ui.folds or {}
		local key = tostring(pane) .. ":" .. id
		folds[key] = if folds[key] then nil else true
		ui.folds = folds
	else
		local picks = ui.picks or {}
		picks[pane] = if style == "rows" and picks[pane] == id then nil else id
		ui.picks = picks
	end
end

-- `[` (-1) and `]` (1) on the open card: the previous or next tab; the row
-- above or below opens; in stream the line above or below opens and the
-- others close. From none open, `]` opens the first and `[` the last.
function Body.step(ctx: C.ViewCtx, ui: C.Ui, agent: C.Agent, n: number)
	local ids = Body.ids(ctx, agent)
	if #ids == 0 then
		return
	end
	local style = Body.style(ctx)
	local pane = agent.pane
	local at: number? = nil
	if style == "stream" then
		for i, id in ids do
			if ui.folds ~= nil and ui.folds[tostring(pane) .. ":" .. id] then
				at = at or i
			end
		end
	elseif style == "tabs" then
		at = table.find(ids, chosen_tab(ctx, ids, pane))
	elseif ui.picks ~= nil and ui.picks[pane] ~= nil then
		at = table.find(ids, ui.picks[pane] :: string)
	end
	local next_at = if at == nil then (if n > 0 then 1 else #ids) else ((at - 1 + n) % #ids + #ids) % #ids + 1
	local id = ids[next_at]
	if style == "stream" then
		local folds = ui.folds or {}
		for _, other in ids do
			folds[tostring(pane) .. ":" .. other] = nil
		end
		folds[tostring(pane) .. ":" .. id] = true
		ui.folds = folds
	else
		local picks = ui.picks or {}
		picks[pane] = id
		ui.picks = picks
	end
end

return Body
