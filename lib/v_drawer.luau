--!strict
-- omp's own ask drawer in the open card (0.153.0; user, 2026-11-17, of the
-- card beside omp's drawer: "this is a poor replacement for the original … is
-- there any way we can draw the real ask drawer? switching panes isn't a good
-- option for mobile"; then design A of branch prototype/ask-drawer: "build A").
--
-- The window half reads the agent's dialog from its pane and publishes the
-- drawer's nodes with it (`dialog.tree`, lib/ask.luau `Ask.tree`). The open
-- card draws those nodes again, with the same kinds, roles and spans, in the
-- place of its own question and rows: Tern's stylesheet styles omp's drawer by
-- role, not by pane, so the card shows omp's drawer (a probe plugin showed it
-- on 2026-11-17, Tern 0.9.26, omp 18.22.0): its tabs, its text with bold, code
-- and lists, every option in full, Other…, Hide, Cancel, Next, Note, Submit.
-- Over omp's nodes go the card's own answers (picks, checks, Other's text,
-- notes, text fields, errors, the tabs' ✓ and the Review's rows), and each
-- control does the card's act (lib/drawer.luau). Without a tree (an older
-- omp, a dialog past Ask.tree's size) the card draws its own rows.
--
-- omp draws only the tab it shows. A tab the card shows that omp does not draw
-- yet comes from the last copy of that tab, else omp's, dimmed, until the next
-- read; the roster moves omp's tab to the card's (lib/drawer.luau `after`).
--
-- Keys: the root is `drawer`; every other node of omp's takes `m` + omp's id
-- with its punctuation as `_` (unique in the drawer). Simul's own fields (a
-- text field, Other's answer, a note) sit in a group `g<field>` beside the
-- field's options (`g0`, inside the options' wrapper `opts`, for a plain ask),
-- so a field keeps its path from closed to open and through omp's own field
-- step, and the phone keeps its keyboard. Other… and Note lead straight to
-- typing: a transparent field over each takes the tap (roster.luau `on_focus`
-- keep-taps), since the iPhone raises its keyboard only for a tap that lands
-- on a field, and omp's rows and buttons take no field inside them.

local C = require("./contracts")
local Model = require("./model")
local AskKeys = require("./ask_keys")
local U = require("./ui")
local require = require("./once")(function(path: string): any return (require(path)) end)

local V = {}

-- What a drawn node is, for a select on it: a list (form field `field` of the
-- shown tab, or a plain ask's options), one of its rows (option `n`, or
-- Other…), or the tabs (their items' ids in order).
export type NodeInfo = {
	kind: string,
	field: number?,
	n: number?,
	other: boolean?,
	multi: boolean?,
	ids: { string }?,
	form: boolean?,
}

-- The card's field maker (lib/v_card.luau `dialog_field`).
export type FieldMaker = (ctx: C.ViewCtx, agent: C.Agent, key: string, placeholder: string, active: boolean, preview: string?, option: any?) -> any

type Cache = { sig: string, tabs: { [number]: any } }

-- What the drawer keeps by pane: each drawn node's info by its full path, the
-- full path of each of Simul's fields by key ("f2", "note1@2" for a note on
-- option 1 of field 2, "other", "note3"), the last copy of each tab, the ask
-- Hide folded (its root's id: omp keeps its own drawer open, and the next ask
-- shows open), the row a tap last touched in each field and the last of
-- them (omp's highlighted row; field 0 is a plain ask's list), the step and
-- tab it last drew, and the card's path it drew under.
type PaneState = {
	nodes: { [string]: NodeInfo },
	fields: { [string]: string },
	cache: Cache?,
	hidden: string?,
	touched: { [number]: number | string },
	last: { j: number, row: number | string }?,
	place: string?,
	card: string?,
}
-- By roster (its `ui`, a weak key: a roster that closes takes its state with
-- it), then by pane: two rosters may show the same agent, each under its own
-- card path.
local rosters: { [any]: { [number]: PaneState } } = setmetatable({}, { __mode = "k" }) :: any

local function panes_of(ui: any): { [number]: PaneState }
	local panes = rosters[ui]
	if panes == nil then
		local made: { [number]: PaneState } = {}
		rosters[ui] = made
		return made
	end
	return panes
end

local function pane_state(ui: any, pane: number): PaneState
	local panes = panes_of(ui)
	local s: PaneState? = panes[pane]
	if s == nil then
		local made: PaneState = { nodes = {}, fields = {}, cache = nil, hidden = nil, touched = {}, last = nil, place = nil, card = nil }
		panes[pane] = made
		return made
	end
	return s
end

-- The state of `pane` in the roster of `ui`, if the drawer drew it there.
local function state_of(ui: any, pane: number): PaneState?
	local panes = rosters[ui]
	return if panes ~= nil then panes[pane] else nil
end

-- Drops what the drawer kept for panes whose agent no longer shows a drawer.
local function prune(ui: any, list: C.List?)
	local panes = rosters[ui]
	if panes == nil or next(panes) == nil then
		return
	end
	local shown: { [number]: boolean } = {}
	for _, agent in (if list ~= nil then list.agents else {}) :: { C.Agent } do
		local dialog = Model.live(agent)
		if dialog ~= nil and dialog.tree ~= nil then
			shown[agent.pane] = true
		end
	end
	for pane in panes do
		if not shown[pane] then
			panes[pane] = nil
		end
	end
end

function V.key(id: string): string
	return "m" .. string.gsub(id, "[^%w]", "_")
end

local function walk(node: any, visit: (any) -> boolean): any?
	if type(node) ~= "table" then
		return nil
	end
	if visit(node) then
		return node
	end
	for _, kid in (if type(node.c) == "table" then node.c else {}) :: { any } do
		local found = walk(kid, visit)
		if found ~= nil then
			return found
		end
	end
	return nil
end

local function role_of(node: any): string
	return if type(node.p) == "table" and type(node.p.role) == "string" then node.p.role else ""
end

local function spans_text(spans: any): string
	local out: { string } = {}
	for _, span in (if type(spans) == "table" then spans else {}) :: { any } do
		if type(span) == "table" and type(span.t) == "string" and span.s ~= "success" then
			table.insert(out, span.t)
		end
	end
	return table.concat(out)
end

local function span(t: string, s: string?): any
	return if s ~= nil then { t = t, s = s } else { t = t }
end

-- Which tab (1-based, the Review last) the tree draws, and its tabs' items.
local function tree_tab(tree: any): (number?, { any })
	local tabs = walk(tree, function(node: any): boolean
		return node.k == "tabs" and role_of(node) == "omp.ask.questions"
	end)
	if tabs == nil then
		return nil, {}
	end
	local items: { any } = if type(tabs.p.items) == "table" then tabs.p.items else {}
	for i, item in items do
		if type(item) == "table" and item.id == tabs.p.active then
			return i, items
		end
	end
	return nil, items
end

-- The tab the card shows (1-based, the Review after the last question).
local function card_tab(live: C.Live, count: number): number?
	if live.step == "review" then
		return count
	end
	return live.at or (if count > 0 then 1 else nil)
end

local function signature(tree: any, items: { any }): string
	local parts: { string } = { tostring(tree.id) }
	for _, item in items do
		table.insert(parts, spans_text(if type(item) == "table" then item.label else nil))
	end
	return table.concat(parts, "\1")
end

-- The tree to draw for the card's tab: omp's when it draws that tab, else the
-- last copy of it, else omp's (stale: it draws dimmed and inert).
local function pick_tree(s: PaneState, tree: any, live: C.Live): (any, boolean)
	local at, items = tree_tab(tree)
	if at == nil then
		return tree, false
	end
	local sig = signature(tree, items)
	local held = s.cache
	if held == nil or held.sig ~= sig then
		held = { sig = sig, tabs = {} }
		s.cache = held
	end
	local tabs = (held :: Cache).tabs
	tabs[at] = tree
	local want = card_tab(live, #items)
	if want == nil or want == at then
		return tree, false
	end
	local copy = tabs[want]
	if copy ~= nil then
		return copy, false
	end
	return tree, true
end

-- The tab the card shows and the one omp draws (lib/drawer.luau moves omp's).
function V.wanted_tab(agent: C.Agent): (number?, number?)
	local dialog, live = Model.live(agent)
	local tree = if dialog ~= nil then dialog.tree else nil
	if tree == nil or live == nil then
		return nil, nil
	end
	local at, items = tree_tab(tree)
	return card_tab(live, #items), at
end

-- The ✓ of each tab whose every field has an answer in the card's store.
local function done_tabs(store: any): { [number]: boolean }?
	if type(store) ~= "table" or type(store.spec) ~= "table" then
		return nil
	end
	local out: { [number]: boolean } = {}
	for t, tab in store.spec.tabs do
		local done = #tab.fields > 0
		for _, fi in tab.fields do
			local field = store.spec.fields[fi]
			local entry = store.fields[fi]
			local value = require("./form_answers").value(field, entry)
			local answered = false
			if field.kind == "text" then
				answered = string.find(value.text, "%S") ~= nil
			elseif not entry.pending_other or field.kind == "many" then
				answered = next(value.picks) ~= nil or (value.other and string.find(value.own, "%S") ~= nil)
			end
			if not answered then
				done = false
			end
		end
		out[t] = done
	end
	return out
end

type Ctx = {
	ctx: C.ViewCtx,
	agent: C.Agent,
	dialog: C.Dialog,
	live: C.Live,
	pane: number,
	s: PaneState,
	store: any?,
	field: FieldMaker,
	stamp: string,
	stop: AskKeys.Stop?,
	busy: boolean,
	j: number,
	-- omp 19's card: the `ask` call's form, when its fields are the card's.
	spec: any?,
}

local function act(m: Ctx, value: string): any?
	return if m.busy then nil else { click = value }
end

-- A deck's acts name what they were drawn for: the card on top and the id of
-- omp's card (each ask has its own), after the pane (lib/drawer.luau).
local function deck_tail(m: Ctx): string
	local deck = m.live.deck
	if deck == nil then
		return ""
	end
	local tree = m.dialog.tree
	return ":" .. deck.at .. ":" .. (if tree ~= nil then tostring(tree.id) else "")
end

-- The key of the card's field open on this dialog, and a note's form field.
local function editing_key(m: Ctx): (string?, number?)
	local ui = m.ctx.ui
	if ui.editing ~= m.pane or not Model.answer_field(ui, m.agent) then
		return nil, nil
	end
	return Model.answer_input_key(ui, m.agent), Model.answer_input_group(ui, m.agent)
end

local function note_detail(note: string?, picked: boolean): any?
	if note == nil or note == "" then
		return nil
	end
	return { span(if picked then "  ✎ " else "  ✎ draft · ", "dim"), span((string.gsub(note, "%s+", " ")), "em") }
end

-- The highlighted row of form field `j` (0: a plain ask's list): the dialog
-- keys' cursor, else the row last touched.
local function highlight(m: Ctx, j: number): (number | string)?
	local stop = m.stop
	if stop ~= nil and stop.kind == "option" and (stop.fi or 0) == j then
		return stop.n
	end
	if stop ~= nil and stop.kind == "other" and j == 0 then
		return "other"
	end
	-- A choice's own answer in a form (lib/ask_keys.luau): its Other… row. A
	-- text field has no list; its group takes the mark.
	if stop ~= nil and stop.kind == "field" and stop.fi == j then
		return "other"
	end
	return m.s.touched[j]
end

-- Other…'s tap field, over the options' last row: its focus opens Simul's
-- field for the answer (`drawer-other`), so the phone's keyboard comes up with
-- it, as the card's own Other is a field. `tall`: the row has omp's hint line.
local function other_tap(value: string, tall: boolean): any
	return U.tap_field("ar-keep-tap ar-dw-other" .. (if tall then " is-tall" else ""), "keep-drawer-other=" .. value)
end

local convert: (node: any, m: Ctx, path: string, key: string?) -> any?

local function kids_of(node: any, m: Ctx, path: string): { any }
	local out: { any } = {}
	for _, kid in (if type(node.c) == "table" then node.c else {}) :: { any } do
		local made = convert(kid, m, path, nil)
		if made ~= nil then
			table.insert(out, made)
		end
	end
	return out
end

-- A form field's options (under the field node at `path`): the card's picks,
-- Other's text and notes over omp's rows, and Other…'s tap field, in the
-- wrapper `opts`.
local function form_options(node: any, m: Ctx, path: string, lf: C.FormField?, j: number): any
	local key = V.key(node.id) .. m.stamp
	local mine = path .. ".opts." .. key
	local p = table.clone(node.p or {})
	p.key = key
	local multi = lf ~= nil and lf.kind == "many"
	m.s.nodes[mine] = { kind = "list", field = j, multi = multi, form = true }
	local rows: { any } = {}
	local lit = highlight(m, j)
	local selected: string? = nil
	local tall = false
	for _, item in (if type(node.c) == "table" then node.c else {}) :: { any } do
		if type(item) ~= "table" or item.k ~= "item" then
			continue
		end
		local ikey = V.key(item.id)
		local ipath = mine .. "." .. ikey
		local ip = table.clone(item.p or {})
		ip.key = ikey
		local tail = string.match(item.id, "/([^/]+)$") or ""
		local at = tonumber(string.match(tail, "^o(%d+)$"))
		if at ~= nil then
			local i = at + 1
			local n = if lf ~= nil and lf.at ~= nil then lf.at[i] else i
			if lf ~= nil then
				if lf.disabled ~= nil and lf.disabled[n] then ip.disabled = true end
				local picked = lf.picked[i] == true
				ip.tone = if picked then "accent" else nil
				ip.icon = if picked and multi then "check" else nil
				local noted = note_detail(if lf.notes ~= nil then lf.notes[tostring(n)] else nil, picked)
				if noted ~= nil then
					ip.detail = noted
				end
			end
			ip.actions = if ip.disabled or m.busy then nil else { menu = { { id = string.format("answer-note=%d:%d:%d", m.pane, j, n) .. m.stamp, label = "Add a note", icon = "pen" } } }
			if not ip.disabled then
				m.s.nodes[ipath] = { kind = "row", field = j, n = n, multi = multi, form = true }
				if lit == n then selected = ipath end
			end
		elseif tail == "other" then
			m.s.nodes[ipath] = { kind = "row", field = j, other = true, multi = multi, form = true }
			if lf ~= nil then
				local own = lf.own or ""
				-- Picked from the tap that opened its field, before any text.
				local on = own ~= "" or lf.other_on == true
				ip.label = if own ~= "" then { span("Other: ", "muted"), span((string.gsub(own, "%s+", " "))) } else { span("Other…") }
				ip.tone = if on then "accent" else nil
				ip.icon = if on and multi then "check" else nil
			end
			ip.actions = nil
			tall = ip.detail ~= nil
			if lit == "other" then
				selected = ipath
			end
		end
		table.insert(rows, U.node("item", ip))
	end
	p.selected = selected
	-- The options take their taps while one of the card's fields is open (or
	-- the search): base.css `.ar-keep-active` leaves the finger only buttons,
	-- fields, links and Tern's clickable nodes (`sf-act`: a node with actions),
	-- and the transparent field behind the content takes every other tap
	-- (user, 2026-11-18: "failing to update radio/checkboxes on tap"). omp's
	-- question tabs take theirs the same way. A pick puts the open field's text
	-- into the card's answers first (lib/drawer.luau `select`); a busy drawer
	-- (an answer on its way, a stale tab) takes none. A drag that starts on a
	-- row still puts the phone's keyboard away (Tern's list), unlike one that
	-- starts on text, a tab or a button.
	p.actions = act(m, "select")
	local kids: { any } = { U.node("list", p, rows) }
	if lf ~= nil and lf.other and not m.busy and editing_key(m) ~= "f" .. j then
		table.insert(kids, other_tap(string.format("%d:%d", m.pane, j) .. m.stamp, tall))
	end
	return U.div("ar-dw-opts", kids, "opts")
end

-- One field of a form's shown tab (omp's `omp.ask.field` col), with the card's
-- answer over omp's: the options' picks, and Simul's own field for a text
-- field, for Other's answer while it is open, and for a note while it is open.
-- `at`: the field's place in the card's fields (omp 19's card), else the next.
local function form_field(node: any, m: Ctx, path: string, at: number?): any
	if at == nil then
		m.j += 1
	end
	local j = at or m.j
	local key = V.key(node.id)
	local mine = path .. "." .. key
	local lf = if m.live.fields ~= nil then m.live.fields[j] else nil
	local open, group = editing_key(m)
	local gkey, fkey = "g" .. j .. m.stamp, "f" .. j
	local fields = m.s.fields
	local kids: { any } = {}
	local had_error = false
	local text_drawn = false
	for _, kid in (if type(node.c) == "table" then node.c else {}) :: { any } do
		if type(kid) ~= "table" then
			continue
		end
		local role = role_of(kid)
		if kid.k == "list" and role == "omp.ask.options" then
			table.insert(kids, form_options(kid, m, mine, lf, j))
			-- Outside the options' wrapper: its tap field sits on its last row.
			local left = if lf ~= nil then require("./ask").more_line(lf) else nil
			if left ~= nil then
				table.insert(kids, U.text("ar-card-note", left, "more"))
			end
		elseif role == "omp.ask.label" then
			local made = convert(kid, m, mine, nil)
			if made ~= nil then
				table.insert(kids, made)
			end
		elseif role == "omp.ask.error" then
			had_error = true
			if lf ~= nil and lf.error ~= nil then
				local p = table.clone(kid.p or {})
				p.key = V.key(kid.id)
				p.spans = { span(lf.error, "error") }
				table.insert(kids, U.node(kid.k, p))
			end
		elseif lf ~= nil and lf.kind == "text" and not text_drawn then
			-- A text field's well or omp's live editor: Simul's own field in its
			-- place, once; a one-line field (omp's well, its live input) keeps
			-- one line's height.
			text_drawn = true
			local line = role == "omp.ask.well" or kid.k == "input"
			-- The form's placeholder, else its question (omp 19's label already
			-- shows a required field's mark), else the field's label.
			local sf = if m.spec ~= nil then m.spec.fields[j] else nil
			local hint = if sf ~= nil and sf.placeholder ~= "" then sf.placeholder
				elseif sf ~= nil then sf.question .. "…"
				elseif lf.label ~= "" then lf.label .. "…"
				else "Your answer…"
			table.insert(kids, U.div("ar-dw-group" .. (if line then " is-line" else "")
				.. (if m.stop ~= nil and m.stop.kind == "field" and m.stop.fi == j then " is-keyed" else ""), {
				m.field(m.ctx, m.agent, fkey, hint, open == fkey, lf.value),
			}, gkey))
		end
		-- Anything else (omp's own Other or note editor, its note line): the
		-- card's field stands in below while it is open.
	end
	if lf ~= nil and lf.kind == "text" then
		fields[fkey] = mine .. "." .. gkey .. "." .. fkey
	elseif lf ~= nil then
		-- Every field this one can open has its path known before it opens, so
		-- the roster's focus right after the tap finds it (it draws on the next
		-- render, which comes before the focus).
		if lf.other then
			fields[fkey] = mine .. "." .. gkey .. "." .. fkey
		end
		for n in lf.options do
			fields["note" .. n .. "@" .. j] = mine .. "." .. gkey .. ".note" .. n .. ".target"
		end
		local open_kids: { any } = {}
		if lf.other and open == fkey then
			table.insert(open_kids, m.field(m.ctx, m.agent, fkey, "Your own answer…", true, lf.own))
		end
		if open ~= nil and group == j and string.match(open, "^note%d+$") ~= nil then
			local n = tonumber(string.sub(open, 5)) :: number
			table.insert(open_kids, U.node("text", { key = "notefor", role = "omp.ask.note", spans = { span("Note for " .. (lf.options[n] or "the answer")) }, wrap = "word" }))
			table.insert(open_kids, m.field(m.ctx, m.agent, open, "Your note…", true, if lf.notes ~= nil then lf.notes[tostring(n)] else nil, nil))
		end
		if #open_kids > 0 then
			table.insert(kids, U.div("ar-dw-group", open_kids, gkey))
		end
	end
	if not had_error and lf ~= nil and lf.error ~= nil then
		table.insert(kids, U.node("text", { key = "err", role = "omp.ask.error", spans = { span(lf.error, "error") } }))
	end
	local p = table.clone(node.p or {})
	p.key = key
	return U.node(node.k, p, kids)
end

-- A plain ask's options (omp 18.15's shape; their parent at `path`): the
-- card's checks over omp's rows, Other…'s tap field, and Simul's field for
-- Other's answer or a note once it opens, before omp's own field step shows
-- (`g0`, the path that step's field keeps).
local function plain_options(node: any, m: Ctx, path: string): any
	-- omp's node ids may repeat from one question to the next: the key names the
	-- question too, so a late tap on an old row finds none (lib/drawer.luau).
	local key = V.key(node.id) .. m.stamp
	local mine = path .. ".opts." .. key
	local p = table.clone(node.p or {})
	p.key = key
	local live = m.live
	m.s.nodes[mine] = { kind = "list", multi = live.multi, form = false }
	local held = m.ctx.ui.checks
	local checks = if held ~= nil then held[tostring(m.pane)] else nil
	local picked = if live.multi and checks ~= nil and checks.question == m.dialog.question then checks.picked else live.picked
	local lit = highlight(m, 0)
	local selected: string? = nil
	local tall = false
	local rows: { any } = {}
	for _, item in (if type(node.c) == "table" then node.c else {}) :: { any } do
		if type(item) ~= "table" or item.k ~= "item" then
			continue
		end
		local ikey = V.key(item.id)
		local ipath = mine .. "." .. ikey
		local ip = table.clone(item.p or {})
		ip.key = ikey
		local tail = string.match(item.id, "/([^/]+)$") or ""
		local at = tonumber(string.match(tail, "^option:(%d+)$"))
		if at ~= nil then
			local n = at + 1
			m.s.nodes[ipath] = { kind = "row", n = n, multi = live.multi, form = false }
			local on = picked[n] == true
			ip.tone = if on then "accent" else nil
			ip.icon = if on and live.multi then "check" else nil
			ip.actions = if m.busy then nil else { menu = { { id = string.format("answer-note=%d:%d", m.pane, n) .. m.stamp, label = "Add a note", icon = "pen" } } }
			if lit == n then
				selected = ipath
			end
		elseif tail == "other" then
			m.s.nodes[ipath] = { kind = "row", other = true, form = false }
			ip.actions = nil
			tall = ip.detail ~= nil
			if lit == "other" then
				selected = ipath
			end
		end
		table.insert(rows, U.node("item", ip))
	end
	p.selected = selected
	-- The options take their taps while a field is open (`form_options`).
	p.actions = act(m, "select")
	local fields = m.s.fields
	fields["other"] = path .. ".opts.g0.other"
	for n in m.dialog.options do
		fields["note" .. n] = path .. ".opts.g0.note" .. n .. ".target"
	end
	local kids: { any } = { U.node("list", p, rows) }
	local open = editing_key(m)
	if open == "other" or (open ~= nil and string.match(open, "^note%d+$") ~= nil) then
		local note = open ~= "other"
		table.insert(kids, U.div("ar-dw-group", { m.field(m.ctx, m.agent, open :: string, if note then "Your note…" else "Your answer…", true, nil) }, "g0"))
	elseif live.other and not m.busy then
		table.insert(kids, other_tap(tostring(m.pane) .. m.stamp, tall))
	end
	return U.div("ar-dw-opts", kids, "opts")
end

-- The tabs: the card's tab active, a ✓ on each tab before it that the card's
-- answers fill (omp marks the tabs it has left).
local function tabs_node(node: any, m: Ctx, path: string): any
	local key = V.key(node.id)
	local p = table.clone(node.p or {})
	p.key = key
	local items: { any } = {}
	local ids: { string } = {}
	local done = done_tabs(m.store)
	local count = if type(node.p.items) == "table" then #node.p.items else 0
	local want = card_tab(m.live, count)
	for i, item in (if type(node.p.items) == "table" then node.p.items else {}) :: { any } do
		local copy = table.clone(item)
		table.insert(ids, tostring(item.id))
		if done ~= nil and i < count then
			local label = spans_text(item.label)
			copy.label = if done[i] and want ~= nil and i < want then { span("✓ ", "success"), span(label) } else { span(label) }
		end
		table.insert(items, copy)
		if want == i then
			p.active = item.id
		end
	end
	p.items = items
	p.title = nil
	p.actions = if m.busy then nil else { click = "select" }
	m.s.nodes[path .. "." .. key] = { kind = "tabs", ids = ids, form = m.live.form == true }
	return U.node("tabs", p)
end

-- The Review's rows and line from the card's answers.
local function review_node(node: any, m: Ctx): any
	local p = table.clone(node.p or {})
	p.key = V.key(node.id)
	local role = role_of(node)
	if role == "omp.ask.notice" and m.live.notice ~= nil then
		local notice = m.live.notice :: string
		local cut = string.find(notice, " · ", 1, true)
		if string.find(notice, "a fix", 1, true) ~= nil and cut ~= nil then
			p.spans = { span(string.sub(notice, 1, cut - 1), "warning"), span(string.sub(notice, cut)) }
		else
			p.spans = { span(notice) }
		end
	elseif role == "omp.ask.answers" and m.live.answers ~= nil then
		local items: { any } = {}
		for _, row in m.live.answers :: { { k: string, v: string } } do
			table.insert(items, { k = row.k, v = if row.v ~= "" then { span(row.v) } else { span("—", "dim") } })
		end
		p.items = items
	end
	return U.node(node.k, p)
end

-- omp's buttons by their action, and the card's act for each.
local BUTTON_ACT: { [string]: string } = {
	hide = "drawer-hide",
	cancel = "drawer-cancel",
	next = "drawer-next",
	submit = "drawer-submit",
	note = "drawer-note",
	show = "answer-go",
}

-- A swipe deck's buttons (lib/ask.luau `read_deck`): its verdicts, Undo,
-- Cancel and Submit, each at once in the pane, or for a deck of omp's record on
-- the card until Submit (lib/drawer.luau), and the card's own Start over
-- (`restart_button`).
local DECK_ACT: { [string]: string } = {
	yes = "drawer-yes",
	no = "drawer-no",
	skip = "drawer-skip",
	undo = "drawer-undo",
	cancel = "drawer-cancel",
	submit = "drawer-submit",
}

-- The deck's undos on their way that the list has not caught up with
-- (lib/drawer.luau `send_undos`), or nil.
local function deck_undo(m: Ctx): { ask: string, next: number, all: boolean?, at: number }?
	local held = m.ctx.ui.deck_undo
	local entry = if held ~= nil then held[tostring(m.pane)] else nil
	local deck = m.live.deck
	local tree = m.dialog.tree
	if entry == nil or deck == nil or tree == nil or entry.ask ~= tostring(tree.id) or deck.at <= entry.next then
		return nil
	end
	return entry
end

-- Start over: every card's verdict taken back, the first card on top again
-- (user, 2026-12-09: "restart (forget state)"). Only once a card has a
-- verdict, or one is on its way; it waits for that one as Undo does, so it
-- takes a tap while busy too. Tern's `button` takes no class: the wrapper
-- holds it to the row's left, away from Cancel, and fades it while it waits.
local function restart_button(m: Ctx): any
	local held = deck_undo(m)
	return U.div("ar-dw-restart" .. (if held ~= nil and held.all then " is-pending" else ""), {
		U.node("button", {
			key = "b",
			role = "omp.btn",
			text = "Start over",
			title = "Take back every card's answer and start from the first card",
			actions = { click = "drawer-restart=" .. m.pane .. deck_tail(m) },
		}),
	}, "restart")
end

local function button_node(node: any, m: Ctx): any?
	local p = table.clone(node.p or {})
	local key = V.key(node.id)
	p.key = key
	p.keys = nil
	local click = if type(p.actions) == "table" then p.actions.click else nil
	local step = m.live.step
	if step == "custom" or step == "note" then
		-- omp's own field (Other…, a note on a plain ask, or a form's note):
		-- the card's field sends (Submit, a form note's Save), Back closes it,
		-- and omp's external editor has no place here.
		if click == "submit" or click == "save-note" then
			p.actions = act(m, "send=" .. m.pane)
		elseif click == "cancel" then
			p.actions = act(m, "answer-back=" .. m.pane)
		else
			return nil
		end
		return U.node("button", p)
	end
	local acts = if m.live.deck ~= nil then DECK_ACT else BUTTON_ACT
	local mapped = if type(click) == "string" then acts[click] else nil
	if mapped == nil then
		return nil
	end
	if click == "note" then
		-- Note leads straight to typing: a transparent field over it takes the
		-- tap (roster.luau `on_focus` keep-taps), so the phone's keyboard comes
		-- up with the note's field. No click as well: a Mac click fires both.
		p.actions = nil
		if m.busy then
			return U.node("button", p)
		end
		return U.div("ar-keep-control ar-dw-tapped ar-press", {
			U.node("button", p),
			U.tap_field("ar-keep-tap", "keep-" .. mapped .. "=" .. m.pane .. m.stamp),
		}, key)
	end
	-- Hide carries an icon: the phone draws it icon-only so omp's five
	-- buttons fit in one row (drawer.css), the Mac keeps the word.
	if click == "hide" then
		p.icon = "eye-off"
	end
	-- A deck's act names the card and the ask it was drawn for (lib/drawer.luau).
	-- Undo takes a tap while an answer is on its way, even on the card it
	-- went from (omp's Undo is off there): the taps wait for it and go as
	-- one (lib/drawer.luau), so quick undos do not need a wait each
	-- (user, 2026-12-09: "faster undos").
	if m.live.deck ~= nil and click == "undo" then
		if m.busy then
			p.disabled = nil
		end
		p.actions = { click = mapped .. "=" .. m.pane .. deck_tail(m) }
		local held = deck_undo(m)
		if held ~= nil and not held.all then
			-- Held taps: the button fades in place (drawer.css `ar-dw-held`).
			return U.div("ar-dw-held", { U.node("button", p) }, key)
		end
		return U.node("button", p)
	end
	local tail = deck_tail(m)
	-- What answers names its question, as the card's own rows do.
	if tail == "" and (click == "next" or click == "submit" or click == "cancel") then
		tail = ":" .. AskKeys.button_id(m.agent, m.dialog, m.live, m.stamp)
	end
	p.actions = act(m, mapped .. "=" .. m.pane .. tail)
	return U.node("button", p)
end

-- omp's own field step (Other… or a note on a plain ask): the card's field,
-- open as long as omp's is (with the draft, as the card's own), under `path`
-- (the drawer's root) at the place the question step gave it (`opts.g0`), so
-- the focus and the phone's keyboard stay through the switch.
local function field_slot(m: Ctx, path: string): any
	local open = Model.answer_input_key(m.ctx.ui, m.agent)
	local note = m.live.step == "note" or string.match(open, "^note%d+$") ~= nil
	-- The card's field wraps its editor in `target` for a note's key only
	-- (lib/v_card.luau `dialog_field`), whatever the step.
	m.s.fields[open] = path .. ".opts.g0." .. open .. (if string.match(open, "^note%d+$") ~= nil then ".target" else "")
	return U.div("ar-dw-opts", {
		U.div("ar-dw-group", { m.field(m.ctx, m.agent, open, if note then "Your note…" else "Your answer…", true, nil) }, "g0"),
	}, "opts")
end

local function holds_editor(node: any): boolean
	return walk(node, function(kid: any): boolean
		return kid.k == "editor" or kid.k == "input"
	end) ~= nil
end

-- omp 19's ask card (lib/ask.luau's header) -------------------------------
--
-- omp draws one field open and folds the rest. The card draws every field
-- open, from the card's own answers (every field is in `live.fields`, in
-- order): one style for every question, and a tap changes one row only
-- (user, 2026-11-20: "do the all open radios, no fold, no auto advance",
-- after 0.187.7–0.189.1's copy of omp's fold showed the same choices twice,
-- as radios and as pills, and a pick that opened the next field changed the
-- whole card). The groups (a fieldset, or a field outside one) come from
-- omp's tree; the fields are drawn in omp's roles, so Tern styles them as
-- omp's (a sandbox showed the copied card styled as in its pane,
-- 2026-11-19, Tern 0.9.27, omp 19.0.0). Its legends, the context around
-- each field (text, lists, code, tables, diagrams: `lead_node`; omp 19.4
-- draws loose content in the next field's group, not in the intro), labels,
-- required marks and textareas come from the `ask` call's form
-- (lib/form_answers.luau `source`) when the transcript has it; else omp's
-- tree gives the legend and the content nodes of the one group it shows
-- open.

export type CardGroup = { qs: { number }, legend: string?, nodes: { any } }

-- omp's groups in its card's body, each with its fields' places (from 1),
-- its legend and omp's nodes above its first field when omp shows them; and
-- the intro node.
local function card_groups(body: any): ({ CardGroup }, any?)
	local groups: { CardGroup } = {}
	local intro: any? = nil
	local function q_of(node: any): number?
		local p = if type(node.p) == "table" then node.p else {}
		if p.role == "omp.ask.field" then
			local q = tonumber(string.match(tostring(p.motionKey or ""), "^q(%d+)$"))
			return if q ~= nil then q + 1 else nil
		end
		local click = if type(p.actions) == "table" then p.actions.click else nil
		local q = tonumber(string.match(tostring(click or ""), "^open:(%d+)$"))
		return if q ~= nil then q + 1 else nil
	end
	for _, kid in (if type(body.c) == "table" then body.c else {}) :: { any } do
		if type(kid) ~= "table" then
			continue
		end
		local role = role_of(kid)
		if role == "omp.ask.intro" then
			intro = kid
		elseif role == "omp.ask.open" or role == "omp.ask.group" then
			local group: CardGroup = { qs = {}, nodes = {} }
			for _, sub in (if type(kid.c) == "table" then kid.c else {}) :: { any } do
				local sr = role_of(sub)
				if sr == "omp.ask.legend" then
					group.legend = spans_text(sub.p.spans)
				elseif sr == "omp.ask.field" or sr == "omp.ask.fold" then
					local q = q_of(sub)
					if q ~= nil then
						table.insert(group.qs, q)
					end
				elseif #group.qs == 0 and type(sub) == "table" then
					table.insert(group.nodes, sub)
				end
			end
			table.insert(groups, group)
		elseif role == "omp.ask.fold" then
			local q = q_of(kid)
			if q ~= nil then
				table.insert(groups, { qs = { q }, nodes = {} })
			end
		end
	end
	return groups, intro
end

-- A picture's alt text, as omp draws it while the picture is not there.
local function alt_node(alt: string?, key: string): any
	return U.node("text", { key = key, role = "omp.ask.text", truncate = "end", spans = { span("▣ " .. (if alt ~= nil and alt ~= "" then alt else "picture"), "muted") } })
end

-- A picture of omp's record (lib/question_view.luau `block_node`), which names
-- its file where omp's own node has a blob. The roster reads the file
-- (`ctx.picture`); without one the alt text shows.
local function picture_node(node: any, m: Ctx, key: string): any
	local p = node.p
	local load = m.ctx.picture
	local shown = if load ~= nil and p.path ~= nil then load(p.path, C.ask_id(m.dialog)) else nil
	if shown == nil then
		return alt_node(p.alt, key)
	end
	return U.node("image", { key = key, alt = p.alt, blob = shown.blob, max = p.max })
end

-- One block of a field's `lead` (lib/form.luau `Lead`) as omp 19.4 draws it
-- in its card (html-form.tsx `Z`): text, bullets (or numbers), a code block,
-- a Mermaid diagram through Markdown, a table with its header rows on top,
-- and a picture's alt text (its picture is omp's blob). The table is the
-- one a reply's marked table draws (cards.css `.ar-mk-tbl`): its cells wrap
-- and its widest column shrinks first. Tern's `table` node hid every column
-- that did not fit on one line (2026-12-04: a phone card showed a
-- three-column table as its Port column alone).
local function lead_node(entry: any, key: string): any?
	local kind = entry.kind
	if kind == "text" then
		return U.node("text", { key = key, role = "omp.ask.text", spans = { span(entry.text or "") }, wrap = "word" })
	elseif kind == "list" then
		local items: { any } = {}
		for i, item in entry.items or {} do
			table.insert(items, U.node("text", { key = "i" .. i, role = "omp.ask.text", wrap = "word", spans = { span(if entry.ordered then i .. "." else "•", "muted"), span(" "), span(item) } }))
		end
		return U.node("col", { key = key, role = "omp.ask.bullets", gap = "xs" }, items)
	elseif kind == "pre" then
		return U.node("code", { key = key, role = "omp.ask.pre", text = string.gsub(entry.text or "", "\t", "   ") })
	elseif kind == "mermaid" then
		return U.node("md", { key = key, role = "omp.ask.figure", text = "```mermaid\n" .. (entry.text or "") .. "\n```" })
	elseif kind == "table" then
		local rows: { { string } } = entry.rows or {}
		local head = entry.head or 0
		local width = 0
		for _, row in rows do
			width = math.max(width, #row)
		end
		local function row_el(r: number, tag: string): any
			local cells: { any } = {}
			for c = 1, width do
				table.insert(cells, U.el(tag, { key = "c" .. (c - 1), text = rows[r][c] or "" }))
			end
			return U.el("tr", { key = "r" .. (r - 1) }, cells)
		end
		local thead: { any } = {}
		for r = 1, head do
			table.insert(thead, row_el(r, "th"))
		end
		local tbody: { any } = {}
		for r = head + 1, #rows do
			table.insert(tbody, row_el(r, "td"))
		end
		return U.el("div", { key = key, role = "omp.ask.table", class = "ar-mk-tbl" }, {
			U.el("table", { key = "t" }, {
				U.el("thead", { key = "hd" }, thead),
				U.el("tbody", { key = "bd" }, tbody),
			}),
		})
	elseif kind == "picture" then
		return alt_node(entry.text, key)
	end
	return nil
end

-- Whether field `lf` holds an answer omp would take (omp's `#Ct`): some
-- text that passes the field's checks (`sf`, the `ask` call's field, when
-- known), a pick, or Other's text.
local function answered(lf: C.FormField, sf: any?): boolean
	if lf.kind == "text" then
		local value = lf.value or ""
		if string.find(value, "%S") == nil then
			return false
		end
		if lf.folded then
			return lf.error == nil -- only omp can judge its folded summary
		end
		return sf == nil or sf.kind ~= "text" or require("./form_answers").text_error(sf, value) == nil
	end
	-- A tick past the card's options, or one it cannot see, counts as the
	-- pane counts it.
	if lf.unseen or lf.beyond ~= nil then
		return true
	end
	for i, on in lf.picked do
		local n = if lf.at ~= nil then lf.at[i] else i
		if on and not (lf.disabled ~= nil and lf.disabled[n]) and not (sf ~= nil and sf.options[n] ~= nil and sf.options[n].disabled) then
			return true
		end
	end
	return lf.own ~= nil and string.find(lf.own, "%S") ~= nil
end

-- Field `j`'s option labels: the `ask` call's form has them all (omp folds a
-- choice to its first pills), else the card's; at most LIMIT.field_options, as the
-- list keeps the card's picks and notes.
local function card_options(m: Ctx, j: number, lf: C.FormField): { string }
	local sf = if m.spec ~= nil then m.spec.fields[j] else nil
	if sf == nil or sf.kind == "text" or #sf.options < #lf.options then
		return lf.options
	end
	local out: { string } = {}
	for _, option in sf.options do
		if #out >= C.LIMIT.field_options then
			break
		end
		table.insert(out, option.label)
	end
	return out
end

-- Field `j` open: an omp 18.18-shaped field node built from the card's
-- answers (its label, its options or its line), which `form_field` draws.
local function card_field(m: Ctx, path: string, j: number, spec: any?, labelled: boolean): any
	local lf = (m.live.fields :: { C.FormField })[j]
	local sf = if spec ~= nil then spec.fields[j] else nil
	local id = "q" .. (j - 1)
	local kids: { any } = {}
	if labelled then
		local spans = { span(if sf ~= nil and sf.label ~= "" then sf.label else lf.label) }
		if sf ~= nil and sf.required then
			table.insert(spans, span(" *", "error"))
		end
		table.insert(kids, { id = id .. "/label", k = "text", p = { role = "omp.ask.label", spans = spans, wrap = "word" } })
	end
	if lf.kind == "text" then
		local multiline = sf ~= nil and sf.multiline == true
		table.insert(kids, { id = id .. "/input", k = if multiline then "editor" else "input", p = {} })
	else
		local multi = if sf ~= nil then sf.kind == "many" else lf.kind == "many"
		local role = if multi then "omp.ask.check" else "omp.ask.option"
		local items: { any } = {}
		for n, label in lf.options do
			local option = if sf ~= nil then sf.options[n] else nil
			local disabled = if option ~= nil and option.disabled then true else nil
			table.insert(items, { id = id .. "/f/o" .. (n - 1), k = "item", p = { role = role, label = { span(label) }, disabled = disabled } })
		end
		-- The form has Other; omp's tree shows it only once it holds an answer.
		if (if sf ~= nil then sf.other else lf.other) then
			table.insert(items, { id = id .. "/f/other", k = "item", p = { role = role, label = { span("Other…") } } })
		end
		table.insert(kids, { id = id .. "/f", k = "list", p = { role = "omp.ask.options" }, c = items })
	end
	return form_field({ id = id, k = "col", p = { role = "omp.ask.field", gap = "xs" }, c = kids }, m, path, j)
end

-- The card: omp's head with the card's count of answers, its intro, every
-- group with all its fields open, and its buttons.
local function card_node(node: any, m: Ctx, path: string, key: string): any?
	local fields = m.live.fields
	if fields == nil or #fields == 0 then
		return nil
	end
	local body = walk(node, function(kid: any): boolean
		return role_of(kid) == "omp.ask.card.body"
	end)
	if body == nil then
		return nil
	end
	local groups, intro = card_groups(body)
	-- Answers held for the form the pane shows go with that form alone.
	local spec = if m.store ~= nil and m.store.of_pane then nil else require("./form_answers").source_of(m.pane, m.dialog)
	-- The list keeps a form's first LIMIT.fields fields (Live.more).
	if spec ~= nil and #fields ~= math.min(#spec.fields, C.LIMIT.fields) then
		spec = nil
	end
	m.spec = spec
	if spec ~= nil then
		-- omp's tree has a folded field's first options only, no sign of
		-- checkboxes and no Other until it holds an answer: the form has
		-- them, so the card draws every field in full.
		local whole: { C.FormField } = {}
		for j, lf in fields do
			local sf = spec.fields[j]
			local copy = table.clone(lf)
			if sf.kind ~= "text" and lf.kind ~= "text" then
				local at = lf.at
				if at ~= nil then
					-- Pills, by their places; the card's rows go by number.
					local picked: { boolean } = {}
					for n = 1, math.min(#sf.options, C.LIMIT.field_options) do
						picked[n] = false
					end
					for i, n in at do
						picked[n] = lf.picked[i]
					end
					copy.picked, copy.at = picked, nil
				end
				copy.kind = sf.kind
				copy.other = sf.other
				copy.options = card_options(m, j, lf)
				if #sf.options > #copy.options then
					copy.more = #sf.options - #copy.options
				end
			end
			whole[j] = copy
		end
		local live = table.clone(m.live)
		live.fields = whole
		m.live = live
		fields = whole
	end
	local mine = path .. "." .. key
	-- omp's `#wt`: "N of M answered" over the named fields, from two on.
	local done, named = 0, 0
	for j, lf in fields do
		local sf = if spec ~= nil then spec.fields[j] else nil
		if sf == nil or sf.name ~= "" then
			named += 1
			if answered(lf, sf) then
				done += 1
			end
		end
	end
	local body_kids: { any } = {}
	if intro ~= nil then
		local made = convert(intro, m, mine .. ".body", nil)
		if made ~= nil then
			table.insert(body_kids, made)
		end
	end
	for gi, group in groups do
		local gkey = "g" .. gi
		local first = if spec ~= nil and group.qs[1] ~= nil then spec.fields[group.qs[1]] else nil
		-- Its legend (a fieldset's), then its fields, each under the
		-- context that comes before it and over the context after it (a
		-- group's last field); a field shows its label unless it is a
		-- fieldset's only one.
		local legend = if first ~= nil then (if first.section ~= "" then first.section else nil) else group.legend
		local kids: { any } = {}
		if legend ~= nil and legend ~= "" then
			table.insert(kids, U.node("text", { key = "legend", role = "omp.ask.legend", spans = { span(legend) }, wrap = "word" }))
		end
		for qi, q in group.qs do
			if fields[q] ~= nil then
				local sf = if spec ~= nil then spec.fields[q] else nil
				if sf ~= nil then
					for li, entry in sf.lead do
						local made = lead_node(entry, "t" .. q .. "-" .. li)
						if made ~= nil then
							table.insert(kids, made)
						end
					end
				elseif qi == 1 then
					-- omp's own nodes of the fieldset it shows open.
					for _, node in group.nodes do
						local made = convert(node, m, mine .. ".body." .. gkey, nil)
						if made ~= nil then
							table.insert(kids, made)
						end
					end
				end
				local labelled = if sf ~= nil then sf.label ~= "" else (#group.qs > 1 or legend == nil)
				table.insert(kids, card_field(m, mine .. ".body." .. gkey, q, spec, labelled))
				if sf ~= nil then
					for li, entry in sf.after do
						local made = lead_node(entry, "a" .. q .. "-" .. li)
						if made ~= nil then
							table.insert(kids, made)
						end
					end
				end
			end
		end
		table.insert(body_kids, U.node("col", { key = gkey, role = "omp.ask.open", gap = "sm" }, kids))
	end
	local kids: { any } = {
		U.node("row", { key = "head", role = "omp.ask.card.head", align = "baseline", gap = "sm", justify = "between" }, {
			U.node("text", { key = "tag", role = "omp.ask.card.tag", spans = { span("ask", "accent") } }),
			if named >= 2 then U.node("text", { key = "progress", role = "omp.ask.card.progress", spans = { span(string.format("%d of %d answered", done, named), "muted") } }) else nil,
		}),
		U.node("col", { key = "body", role = "omp.ask.card.body", gap = "lg" }, body_kids),
	}
	-- The card's buttons: Note only while a field is a choice (it notes the
	-- row a tap touched last, lib/drawer.luau `note_target`), and no Cancel
	-- while the pane shows omp's own note step (its Keep is no Cancel, and
	-- omp takes no cancel there).
	local choice = false
	for _, lf in fields do
		choice = choice or lf.kind ~= "text"
	end
	local truth = if m.store ~= nil and m.store.truth ~= nil then m.store.truth.live else nil
	local LABELS: { [string]: string } = { cancel = "Cancel", note = "Note", submit = "Submit" }
	local buttons: { any } = { U.node("spacer", { key = "fill", grow = 1 }) }
	for _, click in { "cancel", "note", "submit" } do
		if click == "note" and not choice then
			continue
		end
		if click == "cancel" and truth ~= nil and truth.step ~= "question" then
			continue
		end
		local given = {
			id = "actions/" .. click,
			k = "button",
			p = {
				role = "omp.btn",
				text = LABELS[click],
				title = LABELS[click],
				actions = { click = click },
				tone = if click == "submit" then "accent" else nil,
				variant = if click == "submit" then "primary" else nil,
			},
		}
		local made = button_node(given, m)
		if made ~= nil then
			table.insert(buttons, made)
		end
	end
	table.insert(kids, U.node("row", { key = "actions", role = "omp.actions", align = "center", gap = "sm" }, buttons))
	local p = table.clone(node.p or {})
	p.key = key
	return U.node(node.k, p, kids)
end

convert = function(node: any, m: Ctx, path: string, key: string?): any?
	if type(node) ~= "table" or type(node.k) ~= "string" then
		return nil
	end
	local role = role_of(node)
	if role == "omp.ask.card" and m.live.deck == nil then
		-- omp 19's card, drawn only for its question step (omp's own note
		-- editor: the card draws its own rows). A swipe deck's card is
		-- omp's as it is (below).
		return if m.live.all == true and m.live.step == "question" then card_node(node, m, path, key or V.key(node.id)) else nil
	elseif role == "omp.swipe.card" then
		-- The deck's card on top swipes as in the pane: right its yes, left
		-- its no. Not up (omp's Skip): a card that takes a vertical drag
		-- holds the roster's scroll, so up stays the Skip button's. Kept
		-- while an answer is on its way, so the thrown card stays gone until
		-- the next read (Tern springs a changed node back); a second swipe
		-- names the card it saw and finds another (lib/ask.luau `deck_plan`).
		local own = key or V.key(node.id)
		local p = table.clone(node.p or {})
		p.key = own
		local tail = deck_tail(m)
		p.actions = { swipe = { left = "drawer-no=" .. m.pane .. tail, right = "drawer-yes=" .. m.pane .. tail } }
		return U.node(node.k, p, kids_of(node, m, path .. "." .. own))
	elseif role == "omp.swipe.done.keys" then
		-- omp's keys (⏎ sends, ↺ changes the last one): the pane's, not the card's.
		return nil
	elseif role == "omp.actions" and m.live.deck ~= nil then
		-- The deck's Cancel and Submit, after Start over once a card has a verdict.
		local own = key or V.key(node.id)
		local p = table.clone(node.p or {})
		p.key = own
		local kids = kids_of(node, m, path .. "." .. own)
		if (m.live.deck :: C.Deck).at > 1 or m.busy then
			table.insert(kids, 1, restart_button(m))
		end
		return U.node(node.k, p, kids)
	elseif node.k == "tabs" and role == "omp.ask.questions" then
		return tabs_node(node, m, path)
	elseif role == "omp.ask.field" then
		return form_field(node, m, path)
	elseif node.k == "list" and role == "omp.ask.options" and not m.live.form and m.live.step == "question" then
		return plain_options(node, m, path)
	elseif role == "omp.ask.notice" or role == "omp.ask.answers" then
		return review_node(node, m)
	elseif node.k == "button" then
		return button_node(node, m)
	elseif node.k == "image" and type(node.p) == "table" and node.p.blob == nil then
		return picture_node(node, m, key or V.key(node.id))
	end
	local own = key or V.key(node.id)
	local p = table.clone(node.p or {})
	p.key = own
	-- The drawer's own role, not omp's `omp.editor.ask`: on the phone a tap in
	-- an `omp.editor*` col on anything but a list row raised the keyboard
	-- (drawer.css `ar.dw.ask`; user, 2026-12-02).
	if key == "drawer" and p.role == "omp.editor.ask" then p.role = "ar.dw.ask" end
	local mine = path .. "." .. own
	if key ~= "drawer" or (m.live.step ~= "custom" and m.live.step ~= "note") then
		return U.node(node.k, p, kids_of(node, m, mine))
	end
	-- The root of omp's own field step: the part that holds omp's editor
	-- becomes the card's field.
	local kids: { any } = {}
	local placed = false
	for _, kid in (if type(node.c) == "table" then node.c else {}) :: { any } do
		if not placed and holds_editor(kid) then
			placed = true
			table.insert(kids, field_slot(m, mine))
		else
			local made = convert(kid, m, mine, nil)
			if made ~= nil then
				table.insert(kids, made)
			end
		end
	end
	return U.node(node.k, p, kids)
end

-- The drawer folded: omp's own hidden look, its summary the tab the card
-- shows. `show`: the act of its Show; `cancel`: whether omp's Cancel shows
-- (not on a closed card, where a stray tap would cancel the question).
local function hidden(dialog: C.Dialog, live: C.Live, tree: any, agent: C.Agent, busy: boolean, show: string, cancel: boolean): any
	local pane = agent.pane
	local title = dialog.question
	local _, items = tree_tab(tree)
	local at = card_tab(live, #items)
	if at ~= nil and items[at] ~= nil then
		title = spans_text(items[at].label)
	end
	local kids: { any } = {
		U.node("text", { key = "sum", role = "omp.ask.summary", spans = { span("Question  ", "muted"), span(title) }, truncate = "end" }),
	}
	if cancel then
		local tail = if live.deck ~= nil then ":" .. live.deck.at .. ":" .. tostring(tree.id) else ":" .. AskKeys.button_id(agent, dialog, live)
		table.insert(kids, U.node("button", { key = "cancel", role = "omp.btn", text = "Cancel", actions = if busy then nil else { click = "drawer-cancel=" .. pane .. tail } }))
	end
	table.insert(kids, U.node("button", { key = "show", role = "omp.btn", text = "Show", tone = "accent", actions = if busy then nil else { click = show .. "=" .. pane } }))
	return U.node("col", { key = "drawer", role = "omp.editor.ask.hidden", gap = "md" }, {
		U.node("row", { key = "acts", role = "omp.actions", align = "center", gap = "sm" }, kids),
	})
end

-- The dialog an agent's drawer draws, and its live state. The card's own
-- answers (roster.forms) draw over omp's whenever they exist, not only when
-- the agent this render holds carries them (lib/form_answers.luau `show`):
-- on the user's iPhone (2026-11-20, 0.186.4 probe) the store held Beta, omp got
-- Beta on Submit, and the rows drew omp's Stable.
local function current(ctx: C.ViewCtx, agent: C.Agent): (C.Dialog?, C.Live?)
	local dialog, live = Model.live(agent)
	local store = if ctx.forms ~= nil then ctx.forms[agent.pane] else nil
	if store ~= nil and dialog ~= nil and live ~= nil then
		local FormAnswers = require("./form_answers")
		if not FormAnswers.mine(dialog) then
			dialog = FormAnswers.dialog(store)
			live = dialog.live
		end
	end
	return dialog, live
end

-- An agent whose card is not drawn now keeps the tab omp draws in its
-- drawer's cache (pick_tree): a crew's tabs you are not on (Crew.card), so a
-- form tab omp drew while you were on another tab is still there when you
-- come back.
function V.remember(ctx: C.ViewCtx, agent: C.Agent)
	local dialog, live = current(ctx, agent)
	local tree = if dialog ~= nil then dialog.tree else nil
	if dialog ~= nil and live ~= nil and type(tree) == "table" then
		pick_tree(pane_state(ctx.ui_root or ctx.ui, agent.pane), tree, live)
	end
end

-- The open card's drawer: the `ask` node in the place of the card's question
-- and rows, or nil when the list has no drawer for the agent's dialog (the
-- card then draws its own). Its paths start at the card's own path, as the
-- roster finds the card (`ctx.card_path`, roster.luau `card_path`); its state
-- goes by the roster's own `ui` (a crew member draws with a copy of it).
function V.card(ctx: C.ViewCtx, agent: C.Agent, field: FieldMaker): any?
	local dialog, live = current(ctx, agent)
	local tree = if dialog ~= nil then dialog.tree else nil
	local owner = ctx.ui_root or ctx.ui
	if dialog == nil or live == nil or type(tree) ~= "table" then
		-- The card draws its own rows: none of the drawer's paths hold.
		local panes = rosters[owner]
		if panes ~= nil then
			panes[agent.pane] = nil
		end
		return nil
	end
	prune(owner, ctx.raw_list or ctx.list)
	local pane = agent.pane
	local s = pane_state(owner, pane)
	s.nodes, s.fields = {}, {}
	local drawn, stale = pick_tree(s, tree, live)
	-- A row touched on one tab, or of another ask, is no row of this one:
	-- omp's cursor starts again on each tab and each ask.
	local place = tostring(tree.id) .. ":" .. live.step .. ":" .. tostring(live.at)
	if s.place ~= place then
		s.place, s.touched, s.last = place, {}, nil
	end
	local at = AskKeys.at(ctx.ui, agent, dialog, live)
	local card = if ctx.card_path ~= nil then ctx.card_path(agent) else C.path_card(agent.lane, agent.pane)
	s.card = card
	local m: Ctx = {
		ctx = ctx,
		agent = agent,
		dialog = dialog,
		live = live,
		pane = pane,
		s = s,
		store = if ctx.forms ~= nil then ctx.forms[pane] else nil,
		field = field,
		stamp = if live.step == "question" or live.form then AskKeys.field_id(agent, dialog, live) else "",
		stop = if at ~= nil then AskKeys.stops(dialog, live)[at] else nil,
		busy = Model.answering(ctx.ui, agent) ~= nil or stale,
		j = 0,
	}
	local node: any?
	if V.question_folded(owner, pane, dialog, live) then
		node = hidden(m.dialog, m.live, drawn, m.agent, m.busy, "drawer-show", true)
	else
		node = convert(drawn, m, card .. "." .. C.ask_box(owner, pane) .. ".inner." .. C.ask_key(agent), "drawer")
		if node ~= nil and stale then
			node.p.class = if node.p.class ~= nil then node.p.class .. " ar-dw-stale" else "ar-dw-stale"
		end
	end
	if node == nil then
		return nil
	end
	-- A tap the card could not take (roster `form_store`): the failure line
	-- sits above the drawer's buttons, as a send's sits above its field.
	local refused = ctx.ui.form_refused
	if refused ~= nil and refused.pane == pane and refused.question == dialog.question and refused.id == tostring(tree.id) and m.store == nil and s.hidden ~= tostring(tree.id) then
		local line = U.el("div", { class = "ar-draft-state is-bad ar-dw-refused", key = "refused" }, {
			U.fail_glyph(U.fresh(ctx.now, refused.at), refused.at),
			U.text("ar-draft-text", "Answer this form in its pane", "t"),
		})
		local holder = walk(node, function(n: any): boolean
			for _, kid in (if type(n.c) == "table" then n.c else {}) :: { any } do
				if role_of(kid) == "omp.actions" then
					return true
				end
			end
			return false
		end)
		if holder ~= nil then
			local at = 1
			for i, kid in holder.c do
				if role_of(kid) == "omp.actions" then
					at = i
				end
			end
			table.insert(holder.c, at, line)
		else
			return U.div("ar-dw", { node, line }, C.ask_key(agent))
		end
	end
	return U.div("ar-dw", { node }, C.ask_key(agent))
end

-- A closed card's ask when omp's drawer has its nodes: the drawer folded, as
-- omp hides it (user, 2026-11-18: a tap on the open card's header showed
-- the card's old form; "A: omp's folded drawer"). Show opens the card (the
-- header's tap, `head`); no Cancel (the user: "Show only. Cancel is available
-- when the card is open"); nil without a drawer (the card's own rows).
function V.folded(ctx: C.ViewCtx, agent: C.Agent): any?
	local dialog, live = current(ctx, agent)
	local tree = if dialog ~= nil then dialog.tree else nil
	if dialog == nil or live == nil or type(tree) ~= "table" then
		return nil
	end
	local busy = Model.answering(ctx.ui, agent) ~= nil
	return U.div("ar-dw", { hidden(dialog, live, tree, agent, busy, "head", false) }, C.ask_key(agent))
end

-- Hide folds the agent's drawer (the ask whose root id it names); Show opens it.
function V.hide(ui: C.Ui, pane: number, id: string?)
	pane_state(ui, pane).hidden = id
end

-- Whether a Hide folded the question the card shows now.
function V.question_folded(ui: C.Ui, pane: number, dialog: C.Dialog, live: C.Live): boolean
	local s = state_of(ui, pane)
	local tree = dialog.tree
	return s ~= nil and s.hidden ~= nil and tree ~= nil and s.hidden == tostring(tree.id)
		and (live.step == "question" or live.step == "review")
end

-- Whether a Hide folded the agent's drawer (any ask: one folded for an
-- earlier ask counts too), so the card does not show its fields' errors.
function V.folded_by_hide(ui: C.Ui, pane: number): boolean
	local s = state_of(ui, pane)
	return s ~= nil and s.hidden ~= nil
end

-- The row a tap touched in form field `j` (0: a plain ask's list).
function V.touch(ui: C.Ui, pane: number, j: number, row: number | string)
	local s = pane_state(ui, pane)
	s.touched[j] = row
	s.last = { j = j, row = row }
end

function V.touched(ui: C.Ui, pane: number, j: number): (number | string)?
	local s = state_of(ui, pane)
	return if s ~= nil then s.touched[j] else nil
end

-- The field and row a tap touched last on the tab shown (omp's highlighted
-- row, which its Note notes).
function V.last_touched(ui: C.Ui, pane: number): (number?, (number | string)?)
	local s = state_of(ui, pane)
	local last = if s ~= nil then s.last else nil
	if last == nil then
		return nil, nil
	end
	return last.j, last.row
end

-- The focus to send for the card being edited: a field of its dialog queued
-- before omp's drawer drew the card (a click on a field of a closed card opens
-- the card, and the drawer takes its rows' place) becomes the drawer's field
-- for the same answer (roster.luau `queue_frame`). Only a wide window draws
-- a closed card's fields where they take a click: in the phone's carousel the
-- cards around the open one show their headers (sandbox, 2026-11-18).
function V.focus_now(ui: C.Ui, agent: C.Agent?, focus: string): string
	local s = if agent ~= nil then state_of(ui, agent.pane) else nil
	if agent == nil or s == nil or s.card == nil then
		return focus
	end
	local base = V.field_base(ui, agent)
	-- (In the box of the last draw, or in this one's: a step to an old turn makes another.)
	local card = (s.card :: string) .. "."
	local ask = if string.sub(focus, 1, #card) == card then string.match(string.sub(focus, #card + 1), "^scroll[%w%-]*%.inner%.ask[%-%d]*%.") else nil
	if base == nil or focus == base .. ".editor" or ask == nil then
		return focus
	end
	return base .. ".editor"
end

-- The node path of the card's open field when the drawer draws it (without
-- `.editor`), for the roster's focus and reveal; nil when it does not.
function V.field_base(ui: C.Ui, agent: C.Agent): string?
	local s = state_of(ui, agent.pane)
	if s == nil or not Model.answer_field(ui, agent) then
		return nil
	end
	local key = Model.answer_input_key(ui, agent)
	local group = Model.answer_input_group(ui, agent)
	return if group ~= nil then s.fields[key .. "@" .. group] or s.fields[key] else s.fields[key]
end

-- The node path of the dialog keys' stop in the card at `card`, for the
-- roster's reveal: the drawer's row or field, else the card's own row.
function V.stop_path(ui: C.Ui, agent: C.Agent, live: C.Live, stop: AskKeys.Stop, card: string): string?
	local s = state_of(ui, agent.pane)
	if s ~= nil and s.card ~= nil and next(s.nodes) ~= nil then
		for path, node in s.nodes do
			if node.kind == "row" and node.field == stop.fi and (if stop.n ~= nil then node.n == stop.n else node.other == true) then
				return path
			end
		end
		return if stop.fi ~= nil then s.fields["f" .. stop.fi] else nil
	end
	local ask = card .. "." .. C.ask_box(ui, agent.pane) .. ".inner." .. C.ask_key(agent) .. "."
	if stop.fi ~= nil then
		return ask .. "g" .. stop.fi .. AskKeys.field_id(agent, agent.dialog :: C.Dialog, live) .. (if stop.n ~= nil then ".note" .. stop.n else ".f" .. stop.fi)
	end
	return ask .. (if stop.n == nil then "other" elseif live.bare then "o" .. stop.n else "note" .. stop.n)
end

-- What a focus on `id` in the roster of `ui` opens: the pane, the card's field
-- key and a note's form field, when `id` is one of the drawer's fields.
function V.focus_target(ui: C.Ui, id: string): (number?, string?, number?)
	for pane, s in rosters[ui] or {} do
		for key, path in s.fields do
			if path .. ".editor" == id then
				local plain, group = string.match(key, "^(.-)@(%d+)$")
				if plain ~= nil then
					return pane, plain, tonumber(group)
				end
				return pane, key, tonumber(string.match(key, "^f(%d+)$"))
			end
		end
	end
	return nil, nil, nil
end

-- What a `select` on `id` in the roster of `ui` is (a list, with its row
-- `item`; or the tabs).
function V.target(ui: C.Ui, id: string, item: string?): (number?, NodeInfo?, NodeInfo?)
	for pane, s in rosters[ui] or {} do
		local node = s.nodes[id]
		if node ~= nil then
			local row = if node.kind == "list" and type(item) == "string" then s.nodes[item] else nil
			return pane, node, row
		end
	end
	return nil, nil, nil
end

return V
