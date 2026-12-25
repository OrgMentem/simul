--!strict
-- The open card's marks on what its reply asks, their pop-out, and the tray
-- over the field (lib/asks.luau says what each holds). Cards: lib/v_card.luau
-- (reply, tray, marked); the roster's layer: roster.luau (popover).

local Asks = require("./asks")
local Bubble = require("./ask_bubble")
local C = require("./contracts")
local Code = require("./code")
local Palette = require("./palette")
local Reply = require("./reply")
local trim = require("./trim")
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

-- The reply field's placeholder for a turn whose one ask is an open
-- question (0.186.0): what it asks, since the bar holds no answer to it;
-- nil otherwise (lib/v_card.luau reply_area).
function VAsks.placeholder(agent: C.Agent): string?
	local asks = Asks.asks(Asks.items(agent))
	local q = asks[1]
	if #asks == 1 and q.group ~= "sign_in" and q.need ~= nil and (q.answer == "open" or (q.answer == "several" and q.options == nil)) then
		return (q.need :: string) .. "…"
	end
	return nil
end

-- Inline Markdown in a marked line or cell (0.138.0): code, ***both***,
-- **strong** (also __strong__), ~~strike~~, *em* (also _em_), a link, an
-- image as its alt text and a backslash escape. A span's content is read
-- again, so marks nest (`**bold _em_ inside**`). Each rule's pattern captures
-- its content's first byte, the content and the byte after it. `ok` refuses
-- a match that GFM would not read as emphasis: content that starts or ends
-- with white space (`2 * 3 * 4`), or `_` inside a word (`snake_case_name`).
--
-- What Tern's Markdown links stays a link: a `[text](dest)`, a `<url>`, a
-- bare URL or email, and a file path in prose or as a whole code span
-- (`Code.file_ref`). `href` gives a match's target (nil: none) and whether
-- it is a path; `fit` gives a bare token's end with its trailing punctuation
-- cut, or nil to refuse it.
type Rule = {
	pat: string, tags: { string }, flat: boolean?,
	ok: ((src: string, s: number, e: number, c: string) -> boolean)?,
	fit: ((src: string, s: number, e: number) -> number?)?,
	href: ((src: string, s: number, e: number, c: string, cwd: string?) -> (string?, boolean?))?,
}

local function flank(_src: string, _s: number, _e: number, c: string): boolean
	return string.match(c, "^%s") == nil and string.match(c, "%s$") == nil
end

local function word_edge(src: string, s: number, e: number, c: string): boolean
	return flank(src, s, e, c) and string.match(string.sub(src, s - 1, s - 1), "%w") == nil and string.match(string.sub(src, e + 1, e + 1), "%w") == nil
end

-- A link's or an image's destination, from `](` to its `)`: the `<…>` form
-- or the first word (a title after it is not part of it). Tern draws a
-- Markdown link as a link, a path in it too.
local function dest_href(src: string, s: number, e: number, _c: string, cwd: string?): (string?, boolean?)
	-- The text holds no `]`, so the first `](` after the start ends it.
	local open = string.find(src, "](", s, true) :: number
	local raw = trim(string.sub(src, open + 2, e - 1))
	local dest = if string.sub(raw, 1, 1) == "<" then string.match(raw, "^<([^>]*)>") else string.match(raw, "^%S+")
	return Code.href(dest or "", cwd), false
end

-- A bare URL, `www.` address, email or file path, as Tern's Markdown links
-- one in prose, and whether it is a path; nil for any other word.
local function token_href(t: string, cwd: string?): (string?, boolean)
	if string.find(t, "^https?://[^/]") ~= nil or string.find(t, "^file://") ~= nil then
		return t, false
	elseif string.find(t, "^www%.[%w%-]") ~= nil then
		return "http://" .. t, false
	elseif string.find(t, "^[%w%._%+%-]+@[%w%-]+%.[%w%.%-]*%w$") ~= nil then
		return "mailto:" .. t, false
	elseif Code.file_ref(t) then
		return Code.href(t, cwd), true
	end
	return nil, false
end

-- A bare token starts a word (after a space, an opening bracket or quote, or
-- emphasis) and loses its trailing punctuation, and a `)` or `]` it does not
-- open (`(see src/a.rs).` links `src/a.rs`). A word with no `/`, `:` or `@`
-- and no `www.` start links nothing, so it costs one search.
local function token_end(src: string, s: number, e: number): number?
	local word = string.sub(src, s, e)
	if string.find(word, "[/:@]") == nil and string.sub(word, 1, 4) ~= "www." then
		return nil
	end
	if s > 1 and string.find(string.sub(src, s - 1, s - 1), "^[%s%(%[{\"'%*_~]") == nil then
		return nil
	end
	-- Closing brackets without an opening one, counted once per kind.
	local round: number?, square: number? = nil, nil
	while e >= s do
		local last = string.sub(src, e, e)
		local unopened = false
		if last == ")" then
			local n = round or select(2, string.gsub(word, "%)", "")) - select(2, string.gsub(word, "%(", ""))
			unopened, round = n > 0, n - 1
		elseif last == "]" then
			local n = square or select(2, string.gsub(word, "%]", "")) - select(2, string.gsub(word, "%[", ""))
			unopened, square = n > 0, n - 1
		end
		if unopened or string.find(last, "[%.,;:!%?\"']") ~= nil then
			e -= 1
		else
			break
		end
	end
	return if e >= s then e else nil
end

local INLINE: { Rule } = {
	{ pat = "\\()(%p)()", tags = {}, flat = true },
	{ pat = "`+()([^`]+)()`+", tags = { "code" }, flat = true, href = function(_src, _s, _e, c, cwd)
		if Code.file_ref(c) then
			return Code.href(c, cwd), true
		end
		return nil, false
	end },
	{ pat = "<()(%a[%w+.%-]*:[^%s<>]+)()>", tags = {}, flat = true, href = function(_src, _s, _e, c, _cwd)
		return c, false
	end },
	{ pat = "%*%*%*()([^%*\n]+)()%*%*%*", tags = { "strong", "em" }, ok = flank },
	{ pat = "%*%*()(.-)()%*%*", tags = { "strong" }, ok = flank },
	{ pat = "__()([^_\n]+)()__", tags = { "strong" }, ok = word_edge },
	{ pat = "~~()(.-)()~~", tags = { "s" }, ok = flank },
	{ pat = "%*()([^%*\n]+)()%*", tags = { "em" }, ok = flank },
	{ pat = "_()([^_\n]+)()_", tags = { "em" }, ok = word_edge },
	{ pat = "!%[()([^%]]+)()%]%b()", tags = {}, href = dest_href },
	{ pat = "%[()([^%]]+)()%]%b()", tags = {}, href = dest_href },
	-- Last, so emphasis around a token wins a tie and the token is read inside it.
	{ pat = "()([%w~/%.][^%s<>%*`]*)()", tags = {}, flat = true, fit = token_end, href = function(src, s, e, _c, cwd)
		return token_href(string.sub(src, s, e), cwd)
	end },
}

-- A piece of a line's text as drawn: bytes `s` to `e` of the source, inside
-- the elements `tags` (outermost first), a link to `href` when it has one,
-- drawn as a file's path when `path`.
type Seg = { s: number, e: number, tags: { string }, href: string?, path: boolean? }
-- A match of a rule that stands: its first and last byte and its content's.
-- `href` and `path` are the rule's target, read once (`linked`).
type Hit = { s: number, e: number, cs: number, ce: number, c: string, rule: Rule, linked: boolean, href: string?, path: boolean }
-- One rule's search over a text, shared by all its pieces: the first match at
-- or after byte `from` (`s` is math.huge: none), and by a match's first byte
-- the first one from there on that stands (false: none). So a long line is
-- searched once, not once per piece.
type Scan = { from: number, s: number, e: number, cs: any, c: any, ce: any, hits: { [number]: Hit | false } }

-- The match of `rule` as it stands, or nil when `fit` or `ok` refuses it.
local function judge(rule: Rule, src: string, s: number, e: number, cs: number, c: string, ce: number, cwd: string?): Hit?
	local fit = rule.fit
	if fit ~= nil then
		-- A bare token is one only as a link.
		local cut = fit(src, s, e)
		if cut == nil then
			return nil
		end
		local link, path = (rule.href :: any)(src, s, cut, c, cwd)
		if link == nil then
			return nil
		end
		return { s = s, e = cut, cs = s, ce = cut, c = c, rule = rule, linked = true, href = link, path = path == true }
	end
	if c == "" or (rule.ok ~= nil and not (rule.ok :: any)(src, s, e, c)) then
		return nil
	end
	return { s = s, e = e, cs = cs, ce = ce - 1, c = c, rule = rule, linked = false, path = false }
end

-- The first match of `rule` from byte `at` that stands. A refused bare token
-- is skipped whole (no word starts inside it), another match by one byte.
local function next_hit(scan: Scan, rule: Rule, src: string, at: number, cwd: string?): Hit?
	if at < scan.from or at > scan.s then
		local s, e, cs, c, ce = string.find(src, rule.pat, at)
		scan.from, scan.s, scan.e, scan.cs, scan.c, scan.ce = at, s or math.huge, (e or 0) :: number, cs, c, ce
	end
	if scan.s == math.huge then
		return nil
	end
	local known = scan.hits[scan.s]
	if known ~= nil then
		return known or nil
	end
	local s: number?, e: any, cs: any, c: any, ce: any = scan.s, scan.e, scan.cs, scan.c, scan.ce
	local passed: { number } = {}
	local hit: Hit | false = false
	while s ~= nil do
		local seen = scan.hits[s]
		if seen ~= nil then
			hit = seen
			break
		end
		table.insert(passed, s)
		local stands = judge(rule, src, s, e, cs, c, ce, cwd)
		if stands ~= nil then
			hit = stands
			break
		end
		s, e, cs, c, ce = string.find(src, rule.pat, if rule.fit ~= nil then e + 1 else s + 1)
	end
	for _, p in passed do
		scan.hits[p] = hit
	end
	return hit or nil
end

-- The visible pieces of bytes `from` to `to` of `src`, in order; the
-- Markdown marks themselves are in no piece. Text inside a link keeps to
-- that link (`href`), as in Tern's Markdown: no bare word in it links.
-- `scans`: the rules' searches over `src`, made by the outermost call.
local function parse(src: string, from: number, to: number, tags: { string }, out: { Seg }, cwd: string?, href: string?, scans: { Scan }?)
	local searches: { Scan } = scans or {}
	if scans == nil then
		for k in INLINE do
			searches[k] = { from = 1, s = 0, e = 0, hits = {} } :: Scan
		end
	end
	local i = from
	while i <= to do
		local best: Hit? = nil
		for k, rule in INLINE do
			if rule.fit ~= nil and href ~= nil then
				continue
			end
			local hit = next_hit(searches[k], rule, src, i, cwd)
			if hit ~= nil and hit.e <= to and (best == nil or hit.s < best.s) then
				best = hit
			end
		end
		if best == nil then
			break
		end
		local b = best :: Hit
		local link, path = href, false
		if link == nil then
			if not b.linked then
				b.linked = true
				if b.rule.href ~= nil then
					local target, is_path = (b.rule.href :: any)(src, b.s, b.e, b.c, cwd)
					b.href, b.path = target, is_path == true
				end
			end
			link, path = b.href, b.path
		end
		if b.s > i then
			table.insert(out, { s = i, e = b.s - 1, tags = tags, href = href })
		end
		local inner = table.clone(tags)
		for _, t in b.rule.tags do
			table.insert(inner, t)
		end
		if b.rule.flat then
			table.insert(out, { s = b.cs, e = b.ce, tags = inner, href = link, path = path })
		else
			parse(src, b.cs, b.ce, inner, out, cwd, link, searches)
		end
		i = b.e + 1
	end
	if i <= to then
		table.insert(out, { s = i, e = to, tags = tags, href = href })
	end
end

-- A path's text as Tern's Markdown draws a path: its folders and its
-- position (`:12`, `#L3`) quiet, the name strong.
local function path_parts(text: string): { any }
	local dir, rest = string.match(text, "^(.*/)(.*)$")
	local name, at = string.match(rest or text, "^(.-)([:#]L?%d[%d:%-LC]*)$")
	local parts: { any } = {}
	if dir ~= nil and dir ~= "" then
		table.insert(parts, U.el("span", { class = "ar-mk-dir", text = dir }))
	end
	table.insert(parts, U.el("span", { class = "ar-mk-name", text = name or rest or text }))
	if at ~= nil then
		table.insert(parts, U.el("span", { class = "ar-mk-dir", text = at }))
	end
	return parts
end

-- `text` inside the elements `tags` (a plain span with none), the outermost
-- a link to `href` when it has one. The link takes its own click, Tern's
-- `open` action, which opens the `href` as a Markdown link opens: a click on
-- the Mac and a tap on the phone open it, and the mark around it keeps every
-- other tap. An `href` alone opened only on a ⌘-click, and a tap on the phone
-- did nothing (Tern 0.9.43 sandbox and phone shell, 2026-12-09). Tern draws
-- an `s` element as a block with no line, so strike is a span with a class.
local function styled(text: string, tags: { string }, href: string?, path: boolean?): any
	local function el(k: number, props: { [string]: any }, kids: { any }?): any
		local tag = tags[k] or "span"
		local classes: { string } = {}
		if k == 1 and href ~= nil then
			props.href, props.title = href, href
			props.actions = { click = "open" }
			table.insert(classes, if path then "ar-mk-href is-path" else "ar-mk-href")
		end
		if tag == "s" then
			table.insert(classes, "ar-mk-strike")
			tag = "span"
		end
		props.class = if #classes > 0 then table.concat(classes, " ") else nil
		return U.el(tag, props, kids)
	end
	local n = math.max(#tags, 1)
	local node = if path and href ~= nil then el(n, {}, path_parts(text)) else el(n, { text = text })
	for k = n - 1, 1, -1 do
		node = el(k, {}, { node })
	end
	return node
end

-- The reply with each request marked where the agent wrote it; nil when
-- there is nothing to mark, and the card draws its markdown as before. Each
-- mark takes its group's palette tone, as the header's pill does (0.186.0):
-- an ask is a highlight, numbered when the turn has two or more (✓ and the
-- answer once the field has one); a step a quiet underline with no number.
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
		parse(src, 1, #src, {}, segs, agent.cwd)
		-- Each piece split where a mark starts or ends.
		local pieces: { { text: string, tags: { string }, href: string?, path: boolean?, mark: number? } } = {}
		for _, sg in segs do
			local a = sg.s
			while a <= sg.e do
				local m = mark_at(a)
				local z = a
				while z < sg.e and mark_at(z + 1) == m do
					z += 1
				end
				table.insert(pieces, { text = string.sub(src, a, z), tags = sg.tags, href = sg.href, path = sg.path, mark = m })
				a = z + 1
			end
		end
		local i = 1
		while i <= #pieces do
			local m = pieces[i].mark
			if m == nil then
				table.insert(out, styled(pieces[i].text, pieces[i].tags, pieces[i].href, pieces[i].path))
				i += 1
			else
				local marked: { any } = {}
				while i <= #pieces and pieces[i].mark == m do
					table.insert(marked, styled(pieces[i].text, pieces[i].tags, pieces[i].href, pieces[i].path))
					i += 1
				end
				local it = items[m :: number]
				local pick = if done[it.n] then picks[it.n] else nil
				local said = if pick ~= nil then Asks.label(it, pick :: string, typed[it.n]) else nil
				local k, asks = Asks.ask_index(items, it)
				local number = if k ~= nil and asks > 1 then tostring(k) else nil
				if pick ~= nil or number ~= nil then
					table.insert(marked, U.el("span", {
						key = "badge",
						class = "ar-mk-n" .. (if pick ~= nil then " is-done" else ""),
						text = if pick ~= nil then nil else number,
					}, if pick ~= nil then { U.icon("check"), U.text("ar-mk-n-t", said :: string, "t") } else nil))
				end
				table.insert(out, U.el("mark", {
					key = "m" .. it.n,
					class = "ar-mk is-" .. it.group .. (if pick ~= nil then " is-done" else "") .. (if open_n == it.n then " is-open" else "")
						.. " is-t-" .. Palette.tone(ctx.settings.palette, "asks", it.group) .. (if k == nil then " is-quiet" else ""),
					title = (if it.need ~= nil then (it.need :: string) .. " · " else "")
						.. (if pick ~= nil then "answered: " .. (said :: string) .. " · a tap changes it" else "a tap opens the answers"),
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
	-- Without matching detail the list supplies only a preview.
	local detail = ctx.detail
	local cut = detail == nil or detail.pane ~= agent.pane or detail.cut == true
	for _, part in layout.parts do
		if part.md ~= nil then
			table.insert(kids, U.agent_md(agent, part.md, part.key, cut))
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
	local turn = Asks.turn_key(agent)
	for _, c in Asks.choices(it) do
		local on = if c.toggle then set[c.option :: number] == true else picks[it.n] == c.id
		local act = string.format("ask-pick=%d:%d:%s:%s", agent.pane, it.n, c.id, turn)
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

-- A request's group in its palette tone (`is-t-<tone>`, rail.css).
local function group_chip(ctx: C.ViewCtx, it: Asks.Item): any
	local tone = Palette.tone(ctx.settings.palette, "asks", it.group)
	return U.text("ar-mk-g is-" .. it.group .. " is-t-" .. tone, (C.GROUP_LABEL :: { [string]: string })[it.group] or it.group, "g")
end

-- An ask's group, with its number (`num`, its place among the asks) when
-- the tray lists several. The first listed ask's chip sits on the bubble's
-- top edge (VAsks.tray); the others' head their own lines.
local function kind_chip(ctx: C.ViewCtx, it: Asks.Item, many: boolean, num: number?): any
	if not many then
		return group_chip(ctx, it)
	end
	return U.el("span", { key = "g", class = "ar-mk-kind" }, { U.text("ar-mk-kind-n", tostring(num), "n"), group_chip(ctx, it) })
end

-- A request the reply does not mark, in the tray: its words (a tap shows
-- the agent's), its answers, or once answered one line with its answer (a
-- tap on it takes it back). `chip`: its kind chip, unless the bubble's edge
-- holds it. The words take the whole width: no "Optional" (user,
-- 2026-11-17).
local function item_node(agent: C.Agent, it: Asks.Item, st: Asks.AskUi, picks: { [number]: string }, done: { [number]: boolean }, typed: { [number]: string }, chip: any?): any
	local top: { any } = {
		U.el("button", {
			key = "w",
			class = "ar-mk-need",
			title = "The agent's words",
			actions = { click = string.format("ask-quote=%d:%d", agent.pane, it.n) },
		}, { U.text("ar-mk-need-t", it.need or "The agent asks:", "t") }),
	}
	local kids: { any } = {}
	if chip ~= nil then
		table.insert(kids, U.div("ar-mk-kinds", { chip }, "k"))
	end
	local pick = picks[it.n]
	-- One of several keeps its toggles, so more can be picked.
	if pick ~= nil and done[it.n] and pick ~= "set" then
		table.insert(top, U.el("button", {
			key = "a",
			class = "ar-mk-pick is-on",
			title = "Take this answer back",
			actions = { click = string.format("ask-pick=%d:%d:%s:%s", agent.pane, it.n, pick, Asks.turn_key(agent)) },
		}, { U.icon("check"), U.text("ar-mk-pick-l", Asks.label(it, pick, typed[it.n]), "l") }))
		table.insert(kids, U.div("ar-mk-top", top, "top"))
		return U.div("ar-mk-item is-done", kids, "i" .. it.n)
	end
	table.insert(kids, U.div("ar-mk-top", top, "top"))
	if (st.quote == it.n or it.need == nil) and it.quote ~= "" then
		table.insert(kids, U.text("ar-mk-quote", it.quote, "q"))
	end
	table.insert(kids, chips(agent, it, picks, typed))
	return U.div("ar-mk-item", kids, "i" .. it.n)
end

-- The asks a card's tray lists and how many are answered; no items when
-- the card has no tray: the turn asks nothing, its one ask is marked in the
-- reply (the bar or the mark's pop-out answers it; a step never counts), or
-- the marks are off. One ask the reply does not mark keeps the tray, the
-- home of its answers.
local function tray_items(ctx: C.ViewCtx, agent: C.Agent): (any?, { Asks.Item }, number, { [number]: boolean }, { [number]: string }, { [number]: string })
	if not VAsks.active(ctx, agent) then
		return nil, {}, 0, {}, {}, {}
	end
	local layout, all = layout_of(ctx, agent)
	local items = Asks.asks(all)
	if #items == 0 or (#items == 1 and layout ~= nil and layout.paths[items[1].n] ~= nil) then
		return nil, {}, 0, {}, {}, {}
	end
	-- The field's lines read back against every request: a step's line
	-- keeps its own prefix.
	local picks, typed = Asks.read(all, field_of(ctx, agent))
	local answered = Asks.answered(picks, typed)
	local done = 0
	for _, it in items do
		if answered[it.n] then
			done += 1
		end
	end
	return layout, items, done, answered, picks, typed
end

-- The quick row's ask button (lib/v_quick.luau): the one control on the row
-- that opens a picker, so every button left of it sends (user, 2026-11-26:
-- the bar's "Pick some…" went into it). With a tray it counts the asks not
-- answered yet and opens or folds the tray (on every screen; user,
-- 2026-11-17). With none, one "which of these" the reply marks gets it too,
-- and a tap opens that mark's pop-out. Nil otherwise: the bar answers the
-- turn. `label` names it for the title and screen readers.
export type AskButton = { open: number, act: string, label: string }
function VAsks.ask_button(ctx: C.ViewCtx, agent: C.Agent): AskButton?
	local _, items, done = tray_items(ctx, agent)
	local act = "ask-tray=" .. agent.pane
	if #items == 0 then
		local layout, all = layout_of(ctx, agent)
		local asked = Asks.asks(all)
		local it = asked[1]
		if layout == nil or #asked ~= 1 or it.answer ~= "several" or it.options == nil or layout.paths[it.n] == nil then
			return nil
		end
		local picks, typed = Asks.read(all, field_of(ctx, agent))
		items, done = asked, if Asks.answered(picks, typed)[it.n] then 1 else 0
		act = string.format("ask-open=%d:%d", agent.pane, it.n)
	end
	local open = #items - done
	local pick = #items == 1 and items[1].answer == "several" and items[1].options ~= nil
	local label: string = if pick then (if open > 0 then "Pick the items" else "Items picked")
		elseif open == 1 then "1 question open"
		else open .. " questions open"
	return { open = open, act = act, label = label }
end

-- The tray: a speech bubble over the quick row whose tail points at the ask
-- button (user, 2026-11-17, prototype ask-emerge A): the asks the reply
-- does not mark, then "Next ›" (the first marked ask with no answer) and
-- "Your call on all" at its foot. No head row: the ask button folds it.
-- Folded until the button or a mark opens it; hidden while folded or opened
-- only by a mark (`is-auto`), when the mark's pop-out answers. While it opens
-- or closes (lib/ask_bubble.luau) it carries the phase's class, and a
-- closing bubble draws on until its motion ends. Nil when the card has no
-- tray. It takes the asks' palette tone, as their marks.
function VAsks.tray(ctx: C.ViewCtx, agent: C.Agent): any?
	local layout, items, done, answered, picks, typed = tray_items(ctx, agent)
	if #items == 0 then
		return nil
	end
	-- The turn's state is keyed by all its requests (Asks.act's).
	local st = Asks.state(ctx.ui, agent, Asks.items(agent))
	local phase = Bubble.phase(agent.pane)
	local hidden = Asks.folded(st) or st.auto == true
	if hidden and phase ~= "closing" then
		return U.div("ar-mk-tray" .. (if st.auto then " is-auto" else " is-folded"), {}, "asks")
	end
	local kids: { any } = {}
	local list: { any } = {}
	local many = #items > 1
	for k, it in items do
		if layout == nil or layout.paths[it.n] == nil then
			local chip = kind_chip(ctx, it, many, k)
			if #list == 0 then
				-- The first one's kind on the bubble's top edge.
				table.insert(kids, U.div("ar-mk-edge", { chip }, "edge"))
				chip = nil
			end
			table.insert(list, item_node(agent, it, st, picks, answered, typed, chip))
		end
	end
	if #list > 0 then
		table.insert(kids, U.div("ar-mk-items", list, "items"))
	else
		table.insert(kids, U.text("ar-mk-sub", "Tap a marked question to answer it", "sub"))
	end
	local links: { any } = {}
	if layout ~= nil and Asks.next_open(layout, answered, nil) ~= nil then
		table.insert(links, U.el("button", { key = "next", class = "ar-mk-link", title = "Answer the first marked question with no answer", actions = { click = "ask-next=" .. agent.pane } }, { U.text("ar-mk-link-t", "Next unanswered ›", "t") }))
	end
	if many and done < #items and Asks.bulk_left(items, answered) then
		table.insert(links, U.el("button", { key = "all", class = "ar-mk-link", title = "Your call on every question not answered yet", actions = { click = "ask-all=" .. agent.pane } }, { U.text("ar-mk-link-t", "Your call on the rest", "t") }))
	end
	if #links > 0 then
		table.insert(kids, U.div("ar-mk-foot", links, "foot"))
	end
	local tone = Palette.tone(ctx.settings.palette, "asks", "decide")
	return U.div("ar-mk-tray" .. (if phase ~= nil then " is-" .. phase else "") .. " is-t-" .. tone, kids, "asks")
end

-- The pop-out of the mark that is open, for the roster's layer: the
-- request's group and words, its answers, and ← n of N → for an ask of two
-- or more (a step is in no sequence); nil when none is open.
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
	local at = table.find(layout.order, pop.n)
	local top: { any } = { group_chip(ctx, it), U.text("ar-mk-pop-need", it.need or "The agent asks this", "need") }
	-- The phone's sheet hides the × (cards.css): its pull sends esc.
	table.insert(top, U.ibutton("x", "x", "Close · esc", "ask-close=" .. agent.pane, "ar-mk-x"))
	local nav: any? = nil
	if at ~= nil and #layout.order > 1 then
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
	local pop = U.div("ar-mk-pop is-t-" .. Palette.tone(ctx.settings.palette, "asks", it.group), kids, "pop")
	-- On a touch screen (the settings sheet's rule) a bottom sheet with no
	-- scrim, so the card behind it keeps its scroll (user, 2026-11-25: "no
	-- blur/dim behind the Marked-request pop-out"). Tern draws no node-anchored
	-- overlay as a phone sheet, so the size decides here; a Mac beside a phone
	-- that holds the pane shows a small card at the foot, not a drawer.
	if (ctx.ui.settings_cols or 100) <= 60 or (ctx.ui.settings_rows or 40) <= 22 then
		pop.p.class ..= " is-drawer"
		return U.node("col", nil, { U.node("overlay", { key = "askpop", anchor = "bottom", size = "sm", head = "" }, { pop }) })
	end
	return U.node("col", nil, {
		U.node("overlay", {
			key = "askpop",
			anchor = { node = Bubble.ctx_path(path, agent.pane), side = "below" },
			size = "sm",
			head = "",
		}, { pop }),
	})
end

return VAsks
