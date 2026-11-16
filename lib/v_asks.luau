--!strict
-- The open card's marks on what its reply asks, their pop-out, and the tray
-- over the field (lib/asks.luau says what each holds). Cards: lib/v_card.luau
-- (reply, tray, marked); the roster's layer: roster.luau (popover).

local Asks = require("./asks")
local C = require("./contracts")
local Reply = require("./reply")
local U = require("./ui")

local VAsks = {}

local function field_of(ctx: C.ViewCtx, agent: C.Agent): string
	local draft = ctx.ui.drafts[tostring(agent.pane)]
	return if draft ~= nil then Reply.typed(draft) else ""
end

-- The marks of the open card's reply, when it has any.
local function layout_of(ctx: C.ViewCtx, agent: C.Agent): (Asks.Layout?, { Asks.Item })
	if not Asks.on(ctx.settings) or C.open_pane(ctx.ui) ~= agent.pane then
		return nil, {}
	end
	local items = Asks.items(agent)
	local text = Asks.text(ctx.detail, agent)
	if #items == 0 or text == nil then
		return nil, items
	end
	return Asks.layout(items, text), items
end

-- Whether the open card's reply is drawn with marks (its text box then
-- takes no tap of its own, or it would take the marks').
function VAsks.marked(ctx: C.ViewCtx, agent: C.Agent): boolean
	return (layout_of(ctx, agent)) ~= nil
end

-- Whether the open card's reply marks request `n`, so a tap can open its
-- pop-out (else only the tray lists it).
function VAsks.has_mark(ctx: C.ViewCtx, agent: C.Agent, n: number): boolean
	local layout = layout_of(ctx, agent)
	return layout ~= nil and layout.paths[n] ~= nil
end

-- Whether the tray takes the place of the requests at the card's top.
function VAsks.active(ctx: C.ViewCtx, agent: C.Agent): boolean
	return Asks.on(ctx.settings) and C.open_pane(ctx.ui) == agent.pane and #Asks.items(agent) > 0
end

-- Inline markdown in a run, as elements: **strong**, `code`, a link as its
-- text; the rest plain.
local INLINE = {
	{ "%*%*(.-)%*%*", "strong" },
	{ "`([^`]+)`", "code" },
	{ "%[([^%]]+)%]%b()", "span" },
}

local function inline(text: string, out: { any })
	local i = 1
	while i <= #text do
		local best_s, best_e, best_c, best_tag = nil :: number?, 0, "", "span"
		for _, p in INLINE do
			local s, e, c = string.find(text, p[1], i)
			if s ~= nil and (best_s == nil or s < (best_s :: number)) then
				best_s, best_e, best_c, best_tag = s, e :: number, c :: string, p[2]
			end
		end
		if best_s == nil then
			table.insert(out, U.el("span", { text = string.sub(text, i) }))
			return
		end
		if (best_s :: number) > i then
			table.insert(out, U.el("span", { text = string.sub(text, i, (best_s :: number) - 1) }))
		end
		table.insert(out, U.el(best_tag, { text = best_c }))
		i = best_e + 1
	end
end

-- The reply with each request marked where the agent wrote it, with a
-- numbered badge (✓ and the answer once the field has one); nil when there
-- is nothing to mark, and the card draws its markdown as before.
function VAsks.reply(ctx: C.ViewCtx, agent: C.Agent, key: string): any?
	local layout, items = layout_of(ctx, agent)
	if layout == nil then
		return nil
	end
	local picks, typed = Asks.read(items, field_of(ctx, agent))
	local done = Asks.answered(picks, typed)
	local pop = ctx.ui.ask_pop
	local open_n = if pop ~= nil and pop.pane == agent.pane then pop.n else nil
	-- A line's or a cell's runs into `out`: plain text, and each request's
	-- quote as a mark with its badge.
	local function draw_runs(runs: { Asks.Run }, out: { any })
		for _, run in runs do
			if run.mark == nil then
				inline(run.text, out)
			else
				local it = items[run.mark :: number]
				local pick = if done[it.n] then picks[it.n] else nil
				local said = if pick ~= nil then Asks.label(it, pick :: string, typed[it.n]) else nil
				local marked: { any } = {}
				inline(run.text, marked)
				table.insert(marked, U.el("span", {
					key = "badge",
					class = "ar-mk-n" .. (if pick ~= nil then " is-done" else ""),
					text = if pick ~= nil then nil else tostring(it.n),
				}, if pick ~= nil then { U.icon("check"), U.text("ar-mk-n-t", said :: string, "t") } else nil))
				local is_open = open_n == it.n
				table.insert(out, U.el("mark", {
					key = "m" .. it.n,
					class = "ar-mk is-" .. it.group .. (if pick ~= nil then " is-done" else "") .. (if is_open then " is-open" else "") .. (if not it.required then " is-optional" else ""),
					title = (if it.need ~= nil then (it.need :: string) .. " · " else "")
						.. (if pick ~= nil then "answered: " .. (said :: string) .. " · a tap changes it" else "a tap answers it"),
					actions = { click = string.format("ask-open=%d:%d", agent.pane, it.n) },
				}, marked))
			end
		end
	end
	-- A marked table as Tern's Markdown draws one (cards.css `.ar-mk-tbl`),
	-- with the node keys Asks.layout's paths name.
	local function draw_table(t: Asks.Table, pkey: string): any
		local function row(rkey: string, cells: { Asks.Cell }, tag: string): any
			local tds: { any } = {}
			for ci, cell in cells do
				local out: { any } = {}
				if cell.sev ~= nil then
					table.insert(out, U.el("span", { class = "ar-mk-sev is-" .. (cell.sev :: string) }, {
						U.el("span", { class = "ar-mk-sev-dot" }),
						U.el("span", { text = cell.runs[1].text }),
					}))
				else
					draw_runs(cell.runs, out)
				end
				local a = t.align[ci]
				table.insert(tds, U.el(tag, { key = cell.key, class = if a == "c" then "is-c" elseif a == "r" then "is-r" else nil }, out))
			end
			return U.el("tr", { key = rkey }, tds)
		end
		local body: { any } = {}
		for ri, cells in t.rows do
			table.insert(body, row("r" .. ri, cells, "td"))
		end
		return U.el("div", { key = pkey, class = "ar-mk-tbl" }, {
			U.el("table", { key = "t" }, {
				U.el("thead", { key = "hd" }, { row("r0", t.head, "th") }),
				U.el("tbody", { key = "bd" }, body),
			}),
		})
	end
	local kids: { any } = {}
	for _, part in layout.parts do
		if part.md ~= nil then
			table.insert(kids, U.md(part.md, part.key))
		elseif part.table ~= nil then
			table.insert(kids, draw_table(part.table :: Asks.Table, part.key))
		else
			local lines: { any } = {}
			for _, line in part.lines or {} do
				local out: { any } = {}
				if line.item then
					table.insert(out, U.el("span", { class = "ar-mk-dot", text = if line.num ~= nil then line.num .. " " else "• " }))
				end
				draw_runs(line.runs, out)
				table.insert(lines, U.el("p", { key = line.key, class = "ar-mk-line" .. (if line.head then " is-head" else "") }, out))
			end
			table.insert(kids, U.el("div", { key = part.key, class = "ar-mk-block" }, lines))
		end
	end
	return U.el("div", { key = key, class = "ar-mk-reply" }, kids)
end

-- One option as a chip, one line cut with … (its title holds every word);
-- the one the agent recommends carries a star, one of several that is on a
-- check.
local function option_node(c: Asks.Choice, on: boolean, act: string, title: string): any
	local kids: { any } = {}
	if c.rec then
		table.insert(kids, U.rec_star())
	elseif c.toggle and on then
		table.insert(kids, U.icon("check"))
	end
	table.insert(kids, U.text("ar-mk-pick-l ar-ao-l", c.label, "l"))
	return U.el("button", { key = c.id, class = "ar-mk-pick ar-ao-chip" .. (if on then " is-on" else "") .. (if c.rec then " is-rec" else ""), title = title, actions = { click = act } }, kids)
end

local function chips(agent: C.Agent, it: Asks.Item, picks: { [number]: string }, typed: { [number]: string }?): any
	local set = if picks[it.n] == "set" then Asks.members(it, (typed or {})[it.n] or "") or {} else {}
	local kids: { any } = {}
	for _, c in Asks.choices(it) do
		local on = if c.toggle then set[c.option :: number] == true else picks[it.n] == c.id
		local act = string.format("ask-pick=%d:%d:%s", agent.pane, it.n, c.id)
		local writes = c.id == "answer" or c.id == "fails"
		local title = (if on then "Picked: a tap takes it back · " else "Puts in the field: ") .. Asks.words(it) .. ": " .. (if c.id == "answer" then "(you write)" else Asks.word(it, c.id) or c.label)
			.. (if c.rec then " · the agent recommends it" else "")
		if c.option ~= nil then
			table.insert(kids, option_node(c, on, act, title))
		else
			-- Beside options, "your call", "advise me" and "write" are no
			-- options: they draw muted (`is-meta`).
			local node = U.el("button", {
				key = c.id,
				class = "ar-mk-pick" .. (if on then " is-on" else "") .. (if it.options ~= nil then " is-meta" else ""),
				title = title,
				actions = { click = act },
			}, if c.rec then { U.rec_star(), U.text("ar-mk-pick-l", c.label, "l") } else { U.text("ar-mk-pick-l", c.label, "l") })
			-- Write and answer give the field the keys: on the phone the tap must
			-- land on a field for the keyboard to come up (U.keep_tap).
			table.insert(kids, if writes and not on then U.keep_tap(node, act) else node)
		end
	end
	return U.div("ar-mk-picks", kids, "picks")
end

local function group_chip(it: Asks.Item): any
	return U.text("ar-mk-g is-" .. it.group, (C.GROUP_LABEL :: { [string]: string })[it.group] or it.group, "g")
end

-- A request the reply does not mark, in the tray: its words (a tap shows
-- the agent's), its answers, or once answered one line with its answer (a
-- tap on it takes it back).
local function item_node(agent: C.Agent, it: Asks.Item, st: Asks.AskUi, picks: { [number]: string }, done: { [number]: boolean }, typed: { [number]: string }): any
	local top: { any } = {
		U.text("ar-mk-i", tostring(it.n), "n"),
		group_chip(it),
		U.el("button", {
			key = "w",
			class = "ar-mk-need",
			title = "The agent's words",
			actions = { click = string.format("ask-quote=%d:%d", agent.pane, it.n) },
		}, { U.text("ar-mk-need-t", it.need or "The agent asks:", "t") }),
	}
	if not it.required then
		table.insert(top, U.text("ar-mk-opt", "Optional", "opt"))
	end
	local pick = picks[it.n]
	-- One of several keeps its toggles, so more can be picked.
	if pick ~= nil and done[it.n] and pick ~= "set" then
		table.insert(top, U.el("button", {
			key = "a",
			class = "ar-mk-pick is-on",
			title = "Take this answer back",
			actions = { click = string.format("ask-pick=%d:%d:%s", agent.pane, it.n, pick) },
		}, { U.icon("check"), U.text("ar-mk-pick-l", Asks.label(it, pick, typed[it.n]), "l") }))
		return U.div("ar-mk-item is-done", { U.div("ar-mk-top", top, "top") }, "i" .. it.n)
	end
	local kids: { any } = { U.div("ar-mk-top", top, "top") }
	if (st.quote == it.n or it.need == nil) and it.quote ~= "" then
		table.insert(kids, U.text("ar-mk-quote", it.quote, "q"))
	end
	table.insert(kids, chips(agent, it, picks, typed))
	return U.div("ar-mk-item", kids, "i" .. it.n)
end

-- The requests a card's tray lists and how many are answered; no items
-- when the card has no tray (the turn asks nothing, its one request is
-- marked in the reply, or the marks are off).
local function tray_items(ctx: C.ViewCtx, agent: C.Agent): (any?, { Asks.Item }, number, { [number]: boolean }, { [number]: string }, { [number]: string })
	if not VAsks.active(ctx, agent) then
		return nil, {}, 0, {}, {}, {}
	end
	local layout, items = layout_of(ctx, agent)
	-- One request marked in the reply: the mark is enough, and the bar's yes
	-- answers it.
	if #items == 1 and layout ~= nil and layout.paths[items[1].n] ~= nil then
		return nil, {}, 0, {}, {}, {}
	end
	local picks, typed = Asks.read(items, field_of(ctx, agent))
	local answered = Asks.answered(picks, typed)
	local done = 0
	for _, it in items do
		if answered[it.n] then
			done += 1
		end
	end
	return layout, items, done, answered, picks, typed
end

-- The requests not answered yet, for the quick row's ask button (a phone
-- shows it in place of the folded tray's row; user, 2026-11-14); nil when
-- the card has no tray.
function VAsks.open_count(ctx: C.ViewCtx, agent: C.Agent): number?
	local _, items, done = tray_items(ctx, agent)
	return if #items > 0 then #items - done else nil
end

-- The tray over the bar and the field: what the turn asks and how much is
-- answered, "next" (the first marked request with no answer), "your call
-- on all", and the requests the reply does not mark. Folded until the first
-- tap on a mark. Nil when the card has no tray. A phone hides it while it
-- is folded or a mark unfolded it (`is-auto`): the quick row's ask button
-- stands in for it (quick.css).
function VAsks.tray(ctx: C.ViewCtx, agent: C.Agent): any?
	local layout, items, done, answered, picks, typed = tray_items(ctx, agent)
	if #items == 0 then
		return nil
	end
	local st = Asks.state(ctx.ui, agent, items)
	local folded = Asks.folded(st)
	local head: { any } = {
		U.el("button", {
			key = "fold",
			class = "ar-mk-fold",
			title = if folded then "Show what it asks" else "Fold it away",
			actions = { click = "ask-fold=" .. agent.pane },
		}, {
			U.icon(if folded then "chev" else "chev-up"),
			U.text("ar-mk-head", #items .. (if #items == 1 then " question" else " questions") .. (if done > 0 then " (" .. done .. " answered)" else "") .. ":", "t"),
		}),
	}
	if layout ~= nil and Asks.next_open(layout, answered, nil) ~= nil then
		table.insert(head, U.el("button", { key = "next", class = "ar-mk-link", title = "Answer the first marked request with no answer", actions = { click = "ask-next=" .. agent.pane } }, { U.text("ar-mk-link-t", "Next ›", "t") }))
	end
	if #items > 1 and done < #items then
		table.insert(head, U.el("button", { key = "all", class = "ar-mk-link", title = "Your call on every request not answered yet", actions = { click = "ask-all=" .. agent.pane } }, { U.text("ar-mk-link-t", "Your call on all", "t") }))
	end
	local kids: { any } = { U.div("ar-mk-bar", head, "head") }
	if not folded then
		local list: { any } = {}
		for _, it in items do
			if layout == nil or layout.paths[it.n] == nil then
				table.insert(list, item_node(agent, it, st, picks, answered, typed))
			end
		end
		if #list > 0 then
			table.insert(kids, U.div("ar-mk-items", list, "items"))
		else
			table.insert(kids, U.text("ar-mk-sub", "Each one is marked in the reply: a tap on it answers it", "sub"))
		end
	end
	return U.div("ar-mk-tray" .. (if folded then " is-folded" elseif st.auto then " is-auto" else ""), kids, "asks")
end

-- The pop-out of the mark that is open, for the roster's layer: the
-- request's kind and words, its answers, ← n of N →; nil when none is open.
-- `path`: the open card's node path. It hangs from the card's context line
-- (`.ctx`, v_card.luau) over the quick replies and the field, which the
-- pop-out's own answers stand in for, so the reply and its marks stay in
-- sight. Not by the mark: a pop-out by the mark rode the text as it
-- scrolled, past the screen's edge, then flipped to the mark's other side
-- (user, 2026-11-15: "scroll down off the screen when the user scrolls up,
-- then jump back up"). The mark shows it is open (`is-open`).
function VAsks.popover(ctx: C.ViewCtx, agent: C.Agent?, path: string?): any?
	local pop = ctx.ui.ask_pop
	if pop == nil or agent == nil or path == nil or agent.pane ~= pop.pane then
		return nil
	end
	local layout, items = layout_of(ctx, agent)
	local it = items[pop.n]
	-- Only for the turn it opened on.
	if layout == nil or it == nil or layout.paths[pop.n] == nil or Asks.state(ctx.ui, agent, items).key ~= pop.turn then
		return nil
	end
	local picks, typed = Asks.read(items, field_of(ctx, agent))
	local at = table.find(layout.order, pop.n) or 1
	local top: { any } = { group_chip(it), U.text("ar-mk-pop-need", it.need or "The agent asks this", "need") }
	if not it.required then
		table.insert(top, U.text("ar-mk-opt", "Optional", "opt"))
	end
	table.insert(top, U.ibutton("x", "x", "Close · esc", "ask-close=" .. agent.pane, "ar-mk-x"))
	local nav: any? = nil
	if #layout.order > 1 then
		local prev, nxt = layout.order[at - 1], layout.order[at + 1]
		nav = U.div("ar-mk-steps", {
			U.ibutton("prev", "arrow-left", "The request before", if prev ~= nil then string.format("ask-open=%d:%d", agent.pane, prev) else nil, "ar-mk-step" .. (if prev ~= nil then "" else " is-off")),
			U.text("ar-mk-pos", at .. " of " .. #layout.order, "pos"),
			U.ibutton("next", "arrow-right", "The next request", if nxt ~= nil then string.format("ask-open=%d:%d", agent.pane, nxt) else nil, "ar-mk-step" .. (if nxt ~= nil then "" else " is-off")),
		}, "nav")
	end
	local kids: { any } = { U.div("ar-mk-top", top, "top"), chips(agent, it, picks, typed) }
	if nav ~= nil then
		table.insert(kids, nav)
	end
	return U.node("col", nil, {
		U.node("overlay", {
			key = "askpop",
			anchor = { node = path .. ".ctx", side = "below" },
			size = "sm",
			head = "",
		}, { U.div("ar-mk-pop", kids, "pop") }),
	})
end

return VAsks
