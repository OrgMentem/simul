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

-- Inline Markdown in a marked line or cell (0.138.0): code, ***both***,
-- **strong** (also __strong__), ~~strike~~, *em* (also _em_), a link as its
-- text and a backslash escape. A span's content is read again, so marks
-- nest (`**bold _em_ inside**`). Each rule's pattern captures its content's
-- first byte, the content and the byte after it. `ok` refuses a match that
-- GFM would not read as emphasis: content that starts or ends with white
-- space (`2 * 3 * 4`), or `_` inside a word (`snake_case_name`).
type Rule = { pat: string, tags: { string }, flat: boolean?, ok: ((src: string, s: number, e: number, c: string) -> boolean)? }

local function flank(_src: string, _s: number, _e: number, c: string): boolean
	return string.match(c, "^%s") == nil and string.match(c, "%s$") == nil
end

local function word_edge(src: string, s: number, e: number, c: string): boolean
	return flank(src, s, e, c) and string.match(string.sub(src, s - 1, s - 1), "%w") == nil and string.match(string.sub(src, e + 1, e + 1), "%w") == nil
end

local INLINE: { Rule } = {
	{ pat = "\\()(%p)()", tags = {}, flat = true },
	{ pat = "`+()([^`]+)()`+", tags = { "code" }, flat = true },
	{ pat = "%*%*%*()([^%*\n]+)()%*%*%*", tags = { "strong", "em" }, ok = flank },
	{ pat = "%*%*()(.-)()%*%*", tags = { "strong" }, ok = flank },
	{ pat = "__()([^_\n]+)()__", tags = { "strong" }, ok = word_edge },
	{ pat = "~~()(.-)()~~", tags = { "s" }, ok = flank },
	{ pat = "%*()([^%*\n]+)()%*", tags = { "em" }, ok = flank },
	{ pat = "_()([^_\n]+)()_", tags = { "em" }, ok = word_edge },
	{ pat = "%[()([^%]]+)()%]%b()", tags = {} },
}

-- A piece of a line's text as drawn: bytes `s` to `e` of the source, inside
-- the elements `tags` (outermost first).
type Seg = { s: number, e: number, tags: { string } }

-- The visible pieces of bytes `from` to `to` of `src`, in order; the
-- Markdown marks themselves are in no piece.
local function parse(src: string, from: number, to: number, tags: { string }, out: { Seg })
	local i = from
	while i <= to do
		local best: { s: number, e: number, cs: number, ce: number, rule: Rule }? = nil
		for _, rule in INLINE do
			local at = i
			while true do
				local s, e, cs, c, ce = string.find(src, rule.pat, at)
				if s == nil or (e :: number) > to then
					break
				end
				if c ~= "" and (rule.ok == nil or (rule.ok :: any)(src, s, e, c)) then
					if best == nil or s < best.s then
						best = { s = s :: number, e = e :: number, cs = (cs :: any) :: number, ce = (ce :: any) - 1, rule = rule }
					end
					break
				end
				at = (s :: number) + 1
			end
		end
		if best == nil then
			break
		end
		local b = best :: { s: number, e: number, cs: number, ce: number, rule: Rule }
		if b.s > i then
			table.insert(out, { s = i, e = b.s - 1, tags = tags })
		end
		local inner = table.clone(tags)
		for _, t in b.rule.tags do
			table.insert(inner, t)
		end
		if b.rule.flat then
			table.insert(out, { s = b.cs, e = b.ce, tags = inner })
		else
			parse(src, b.cs, b.ce, inner, out)
		end
		i = b.e + 1
	end
	if i <= to then
		table.insert(out, { s = i, e = to, tags = tags })
	end
end

-- `text` inside the elements `tags` (a plain span with none). Tern draws an
-- `s` element as a block with no line, so strike is a span with a class.
local function styled(text: string, tags: { string }): any
	local function el(tag: string, props: { [string]: any }, kids: { any }?): any
		if tag == "s" then
			props.class = "ar-mk-strike"
			return U.el("span", props, kids)
		end
		return U.el(tag, props, kids)
	end
	local node = el(tags[#tags] or "span", { text = text })
	for k = #tags - 1, 1, -1 do
		node = el(tags[k], {}, { node })
	end
	return node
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
	-- A line's or a cell's runs into `out`. The runs are read as one text, so
	-- Markdown that a mark cuts through (`*please approve this today*`, the
	-- quote `approve this`) still draws; each request's quote is a mark
	-- around its pieces, with its badge.
	local function draw_runs(runs: { Asks.Run }, out: { any })
		local texts: { string } = {}
		local ranges: { { s: number, e: number, n: number } } = {}
		local pos = 1
		for _, run in runs do
			table.insert(texts, run.text)
			if run.mark ~= nil then
				table.insert(ranges, { s = pos, e = pos + #run.text - 1, n = run.mark :: number })
			end
			pos += #run.text
		end
		local src = table.concat(texts)
		local function mark_at(p: number): number?
			for _, r in ranges do
				if p >= r.s and p <= r.e then
					return r.n
				end
			end
			return nil
		end
		local segs: { Seg } = {}
		parse(src, 1, #src, {}, segs)
		-- Each piece split where a mark starts or ends.
		local pieces: { { text: string, tags: { string }, mark: number? } } = {}
		for _, sg in segs do
			local a = sg.s
			while a <= sg.e do
				local m = mark_at(a)
				local z = a
				while z < sg.e and mark_at(z + 1) == m do
					z += 1
				end
				table.insert(pieces, { text = string.sub(src, a, z), tags = sg.tags, mark = m })
				a = z + 1
			end
		end
		local i = 1
		while i <= #pieces do
			local m = pieces[i].mark
			if m == nil then
				table.insert(out, styled(pieces[i].text, pieces[i].tags))
				i += 1
			else
				local marked: { any } = {}
				while i <= #pieces and pieces[i].mark == m do
					table.insert(marked, styled(pieces[i].text, pieces[i].tags))
					i += 1
				end
				local it = items[m :: number]
				local pick = if done[it.n] then picks[it.n] else nil
				local said = if pick ~= nil then Asks.label(it, pick :: string, typed[it.n]) else nil
				table.insert(marked, U.el("span", {
					key = "badge",
					class = "ar-mk-n" .. (if pick ~= nil then " is-done" else ""),
					text = if pick ~= nil then nil else tostring(it.n),
				}, if pick ~= nil then { U.icon("check"), U.text("ar-mk-n-t", said :: string, "t") } else nil))
				table.insert(out, U.el("mark", {
					key = "m" .. it.n,
					class = "ar-mk is-" .. it.group .. (if pick ~= nil then " is-done" else "") .. (if open_n == it.n then " is-open" else "") .. (if not it.required then " is-optional" else ""),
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
				if line.task ~= nil then
					table.insert(out, U.el("span", { class = "ar-mk-task" .. (if line.task == "done" then " is-done" else "") }, if line.task == "done" then { U.icon("check") } else nil))
				elseif line.item then
					table.insert(out, U.el("span", { class = "ar-mk-dot", text = if line.num ~= nil then line.num .. " " else "• " }))
				end
				draw_runs(line.runs, out)
				local depth = math.min(line.depth or 0, 4)
				table.insert(lines, U.el("p", { key = line.key, class = "ar-mk-line" .. (if line.head then " is-head" else "")
					.. (if depth > 0 then " is-d" .. depth else "") .. (if line.cont then " is-cont" else "") .. (if line.task == "done" then " is-done" else "") }, out))
			end
			table.insert(kids, U.el("div", { key = part.key, class = "ar-mk-block" .. (if part.quote then " is-quote" else "") }, lines))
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
local function item_node(agent: C.Agent, it: Asks.Item, st: Asks.AskUi, picks: { [number]: string }, done: { [number]: boolean }, typed: { [number]: string }, many: boolean?): any
	local em = require("../prototype/emerge/proto").on() -- PROTOTYPE (ask-emerge)
	local top: { any } = if em then {} else { U.text("ar-mk-i", tostring(it.n), "n"), group_chip(it) }
	table.insert(top, U.el("button", {
		key = "w",
		class = "ar-mk-need",
		title = "The agent's words",
		actions = { click = string.format("ask-quote=%d:%d", agent.pane, it.n) },
	}, { U.text("ar-mk-need-t", it.need or "The agent asks:", "t") }))
	if not it.required and not em then
		table.insert(top, U.text("ar-mk-opt", "Optional", "opt"))
	end
	local edge: any? = if em then require("../prototype/emerge/proto").edge_chip(group_chip(it), it.n, many == true) else nil
	local pick = picks[it.n]
	-- One of several keeps its toggles, so more can be picked.
	if pick ~= nil and done[it.n] and pick ~= "set" then
		table.insert(top, U.el("button", {
			key = "a",
			class = "ar-mk-pick is-on",
			title = "Take this answer back",
			actions = { click = string.format("ask-pick=%d:%d:%s", agent.pane, it.n, pick) },
		}, { U.icon("check"), U.text("ar-mk-pick-l", Asks.label(it, pick, typed[it.n]), "l") }))
		local row: { any } = { U.div("ar-mk-top", top, "top") }
		if edge ~= nil then table.insert(row, 1, edge) end
		return U.div("ar-mk-item is-done", row, "i" .. it.n)
	end
	local kids: { any } = { U.div("ar-mk-top", top, "top") }
	if edge ~= nil then table.insert(kids, 1, edge) end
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
	-- PROTOTYPE (ask-emerge): a closing bubble draws on while it shrinks.
	local em_phase = require("../prototype/emerge/proto").phase(agent.pane)
	if em_phase == "closing" and (folded or st.auto == true) then folded = false end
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
	local em_on = require("../prototype/emerge/proto").on() -- PROTOTYPE (ask-emerge): no head row
	local kids: { any } = if em_on then {} else { U.div("ar-mk-bar", head, "head") }
	if not folded then
		local list: { any } = {}
		for _, it in items do
			if layout == nil or layout.paths[it.n] == nil then
				table.insert(list, item_node(agent, it, st, picks, answered, typed, #items > 1))
			end
		end
		if #list > 0 then
			table.insert(kids, U.div("ar-mk-items", list, "items"))
		else
			table.insert(kids, U.text("ar-mk-sub", "Each one is marked in the reply: a tap on it answers it", "sub"))
		end
	end
	-- PROTOTYPE (ask-emerge): no head row; its links go to the bubble's foot.
	local P = require("../prototype/emerge/proto")
	local em = P.on()
	if em and not folded and #head > 1 then
		table.insert(kids, U.div("ar-em-foot", { table.unpack(head, 2) }, "foot"))
	end
	return U.div("ar-mk-tray" .. (if folded then " is-folded" elseif st.auto then " is-auto" else "") .. (if em then P.tray_class(agent.pane) else ""), kids, "asks")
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
