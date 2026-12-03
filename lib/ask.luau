--!strict
-- omp's ask dialog, read from the agent's pane and answered from the roster.
-- Pure: window.luau reads the pane's dock (`cx.session:surface(pane, { root =
-- "dock" })`), publishes `Ask.dialog` of what `Ask.read` found, and sends the
-- events `Ask.plan` returns (`cx.session:event`).
--
-- What omp 18.15 draws (Tern 0.9.9; read and answered from a probe plugin in a
-- sandbox with real omps, 2026-11-02). An open ask sits in the dock, in the
-- composer's place, as TSP nodes (`id`, `k`, `p`, `c`):
--   col  role omp.editor.ask              the dialog; its id ("n", "1p") is new
--                                         for each ask
--     row role omp.ask.head > tabs role omp.ask.questions: several questions,
--         or one multi-select question; items { id = "0".."n-1" | "submit",
--         label spans } (a success "✓ " span marks an answered question) and
--         `active`, which is "submit" on the Review tab
--     md role omp.ask.question, `text`      the question
--     list role omp.ask.options             keyed q<i>; its items are
--         <list>/<key> with key option:<i> or other, role omp.ask.option,
--         omp.ask.check, omp.ask.other or omp.ask.other.check, `label` and
--         `detail` spans and `value` spans "Recommended"; tone accent marks the
--         answer given (a check also has icon check)
--     text role omp.ask.notice, kv role omp.ask.answers   the Review tab
--     row role omp.actions > buttons with act hide, note, cancel (Skip) and
--         submit (Next, or Submit)
--   col  role omp.editor.ask.hidden       after Hide: row omp.actions > text
--         role omp.ask.summary ("Question  ", the question, "  +N more"),
--         buttons cancel and show
--   col  role omp.overlay.hook-editor     Other… opened omp's own field: head >
--         text eyebrow "Custom answer" and md role omp.ask.question; col >
--         editor (`text`); row omp.actions > buttons external, cancel, submit.
--         Note opens the same field with the eyebrow "Note for <label>"
-- A note shows in its row's `detail`, after the option's description: a dim
-- "✎ " span (with two spaces before it after a description), then the note in
-- an em span. omp keeps one note per question and sends it only while its
-- option is picked.
-- The events, which omp routes by node id (also to a node a hidden dialog left
-- out: a show and a select in one call both worked):
--   select { id = list, item = item id }   a single-select option answers its
--       question (the last one sends the dialog, an earlier one shows the
--       next question); a check toggles; `other` opens omp's own field
--   action { id = button, act }            submit (Next; Submit on the Review
--       tab sends), cancel, show
--   edit { id = editor, from, to, text, cursor, len }   replaces the field's
--       text (`len`: its length now, in UTF-16 units); the field's submit then
--       sends it as the answer
--   keys { text }                          typed into the pane (`cx:run`), as
--       keys on omp's dialog: the Note button notes the highlighted row, and
--       no event moves the highlight without answering a single-select
--       question, so the arrow keys move it (they stop at the ends) and `n`
--       opens the note's field. One write, so the keys arrive in order.
-- Each answer is one call of one to a few events: omp opens its own field
-- only after the select of `other` (or the keys of a note) arrived, so an
-- answer of your own or a note takes two answers from the card (`pick =
-- "other"` or `note = n`, then `text`).
--
-- omp 18.18 asks with an HTML form instead (the `ask` tool's `html`; read and
-- answered from a probe plugin in a Tern 0.9.12 sandbox with a real omp,
-- 2026-11-10; tests/samples/forms.luau). The same root role, but:
--   tabs role omp.ask.questions          one tab per top-level fieldset (the
--       fields outside them share one), items t0..tn-1 and `review`; only a
--       form of two or more questions has them
--   list role omp.ask.options > col role omp.ask.form   the shown tab
--     text role omp.ask.text|heading     context before the first question
--     section role omp.ask.section, `head` spans: a fieldset's legend
--     col role omp.ask.field            one field each:
--       text role omp.ask.label          its label (a fieldset's field has none)
--       list role omp.ask.options        a choice: items <list>/o<i> and
--           <list>/other, role omp.ask.option (one answer) or omp.ask.check;
--           tone accent marks a pick; Other's label is "Other: <typed>"
--       text role omp.ask.well[.multi]   a text field, its value in `spans`,
--           `actions.click` "edit:<field>" focuses it
--       editor (a textarea) or input     the focused text field, or Other's
--           typed answer: omp draws its live editor only for the focus
--   row role omp.actions > buttons hide, cancel, next (a question tab before
--       the last) and submit; Review has kv role omp.ask.answers
-- Events: select { id = list, item } picks (a check toggles; other focuses
-- its input), select { id = tabs, item } shows a tab, action { act =
-- "edit:<i>" } on a well focuses it, edit on the live editor sets the text,
-- action next / submit. Nothing is sent before Submit: the card mirrors the
-- form and each tap changes it in the pane.
--
-- omp 19 draws the form as one card in the transcript, not the dock (read and
-- answered from a probe plugin in a Tern 0.9.27 sandbox with a real omp
-- 19.0.0, 2026-11-19; tests/samples/cards.luau). The window finds it as the
-- last child of the `main` region and reads it alone. No tabs and no Review:
--   col role omp.ask.card                its id is new for each ask
--     col role omp.ask.card.body
--       col role omp.ask.intro > text role omp.ask.text|heading   context
--       one node per top-level fieldset, and per field outside them (`g<i>`):
--         omp.ask.open    the group that holds the open field: text role
--             omp.ask.legend, then its fields, one open and the rest folded
--         omp.ask.group   a fieldset of several fields, all folded
--         omp.ask.fold    one folded field (a fieldset of one, or a field)
--       col role omp.ask.field  the open field, motionKey q<i> (`i` its place
--           in the whole form, from 0): text role omp.ask.label (a required
--           field's " *" in an error span), list role omp.ask.options with
--           items <list>/o<i> and <list>/other as in 18.18, the live input
--           or editor (a text field's, Other's typed answer), and text role
--           omp.ask.error after a refused Submit
--       col role omp.ask.fold   a folded field, `actions.click` "open:<i>":
--           text role omp.ask.fold.question, then a choice's row role
--           omp.ask.pills (buttons role omp.ask.pill, `actions.click`
--           "pick:<i>:<option>" from 0, `on` for a pick; Other's typed
--           answer as a picked pill "Other: <text>" that opens the field;
--           omp.ask.pill.more "+N" when it shows only the first options,
--           and while a pill is on, text role omp.ask.fold.note: "✎ " dim,
--           then the note em, from the first picked option that has one,
--           whitespace collapsed), or a text field's text role
--           omp.ask.fold.well (empty) or omp.ask.fold.answer (its text,
--           whitespace collapsed)
--     row role omp.actions > buttons cancel, note and submit
-- Events: a pill's action picks (a check toggles) without opening the field;
-- `open:<i>` on a fold opens that field and folds the open one, keeping its
-- value; select and edit on an open field as in 18.18; a note as in 18.20
-- (text role omp.ask.note "Note for <label>", editor, Keep and Save).
--
-- omp's selector (omp 19.4.1, Tern 0.9.42; probed from a plugin with a real
-- omp on 2026-12-03; tests/samples/selectors.luau) asks one question of one
-- answer: an extension's `ctx.ui.select` and `ctx.ui.confirm`, and the
-- approval of the agent's `cfg://` write ("💾 Your agent wants to save `x` to
-- your config." over "old → new"; Always for this session, Allow once, Deny).
-- Tern lists the agent as waiting for input, as it does for an ask. omp
-- draws it in one of two shapes, in the composer's place:
--   no timeout (omp's default)  in the `layer` region, a `picker` with no
--       role and an id under dock/composer/ (omp's /model picker is
--       layer/<n>): `title` the question's first line, `subtitle` the rest,
--       `items` { id = "0".."n-1", label, detail?, disabled? }, `selected`
--       the highlighted row (not an answer). activate { id = picker, item }
--       answers it; action { act = "cancel" } on it cancels.
--   a timeout (`ask.timeout`)  in the dock, card role
--       omp.overlay.hook-select: `head` the id of a row with the question's
--       first line (a text) and its countdown, text <card>/detail the rest,
--       list <card>/list of items <list>/<i>. select { id = list, item }
--       answers it.

local C = require("./contracts")
local simul = require("./simul")
local Progress = require("./progress")

local Ask = {}

local LIMIT = C.LIMIT

-- Nodes looked at for one read: the dock holds the HUDs, the status rows and
-- the dialog (about 45 nodes with a dialog of four options).
Ask.MAX_NODES = 600

export type Item = {
	id: string,
	kind: "option" | "other",
	n: number?, -- an option's number (1-based), from its key option:<n - 1>
	label: string,
	picked: boolean,
	recommended: boolean,
	detail: string?, -- the description, or the answer of your own given
	note: string?, -- the question's note, on this row
	act: string?, -- omp 19's pill: the action that picks it ("pick:<i>:<o>")
}

-- One field of an omp 18.18 form (see the header): a choice (`list`,
-- `items`, `multi`) or a text field (`well`, `act`); `editor` and `text` while
-- omp's live editor is on it (a text field's, or Other's typed answer);
-- `error`: what omp says is wrong with it after a Submit (role
-- omp.ask.error, "Enter a number").
export type Field = {
	label: string,
	kind: "choice" | "text",
	list: string?,
	items: { Item },
	multi: boolean,
	well: string?,
	act: string?,
	value: string?,
	editor: string?,
	text: string?,
	error: string?,
	-- omp 19's folded field (see the header): the fold's id and its
	-- "open:<i>"; `partial` when its pills leave options out. A folded
	-- choice's `multi` is unknown (false).
	fold: string?,
	open_act: string?,
	partial: boolean?,
}

-- One read of the dialog, with the node ids an answer needs. `question` is the
-- whole text (the review: the questions' names joined with " · ");
-- `buttons` and `labels` are by act (the dialog's, or omp's own field's);
-- `note_for`: the label of the option whose note omp's field takes. `form`:
-- an omp 18.18 form, its shown tab's `fields`.
export type Read = {
	step: C.AskStep,
	question: string,
	list: string?,
	items: { Item },
	multi: boolean,
	tabs: { string },
	active: number?,
	notice: string?,
	answers: { { k: string, v: string } },
	buttons: { [string]: string },
	labels: { [string]: string },
	field: string?,
	text: string?,
	note_for: string?,
	form: boolean?,
	fields: { Field }?,
	-- omp 19's ask card: `fields` holds every field of the form, in order.
	card: boolean?,
	-- The questions' tabs node and its item ids in order, the Review's last
	-- (plain asks: "0".."n-1", "submit"; forms: "t0".."tn-1", "review").
	tabs_id: string?,
	tab_ids: { string },
	-- The dialog's root node as the pane drew it (`Ask.dialog` copies it into
	-- the list's `tree`).
	root: any?,
	-- The id of the surface the read came from (the read's `surface.id`),
	-- which every event to the dialog names (`Ask.stamp`).
	sf: string?,
	-- omp 19.4's swipe deck (`read_deck`): the card on top (from 1) of `of`,
	-- and `done` once every card has its verdict.
	deck: C.Deck?,
	-- omp's selector (`read_selector`): "picker" (answered by activate) or
	-- "card" (answered by select).
	selector: ("picker" | "card")?,
}

export type Event = { [string]: any }

local function str(value: any): string?
	return if type(value) == "string" then value else nil
end

-- The text of TSP spans (`{ { t, s } }`), all of them or only those that are
-- not in style `skip`.
local function spans_text(spans: any, skip: string?): string
	if type(spans) == "string" then
		return spans
	end
	if type(spans) ~= "table" then
		return ""
	end
	local parts: { string } = {}
	for _, span in spans do
		if type(span) == "table" and type(span.t) == "string" and (skip == nil or span.s ~= skip) then
			table.insert(parts, span.t)
		end
	end
	return table.concat(parts)
end

local function trim(text: string): string
	return string.match(text, "^%s*(.-)%s*$") or text
end

-- The dialog's root: the first node, depth first, with one of the roles below,
-- or omp's selector without a timeout (`is_picker`).
local ROOTS: { [string]: C.AskStep } = {
	["omp.editor.ask"] = "question",
	["omp.editor.ask.hidden"] = "hidden",
	["omp.overlay.hook-editor"] = "custom",
	["omp.ask.card"] = "question",
	["omp.overlay.hook-select"] = "question",
}

-- omp's selector without a timeout: a picker in the composer's place. A
-- picker the user opened (/model) has another id.
local function is_picker(node: any): boolean
	return node.k == "picker" and type(node.id) == "string" and string.sub(node.id, 1, 14) == "dock/composer/"
end

local function children(node: any): { any }
	local kids = node.c
	return if type(kids) == "table" then kids else {}
end

-- Every node under `root` (itself first), depth first, within the budget,
-- until `visit` returns true.
local function each(root: any, budget: { n: number }, visit: (node: any) -> boolean?)
	local stack: { any } = { root }
	while #stack > 0 and budget.n > 0 do
		local node = table.remove(stack)
		budget.n -= 1
		if type(node) == "table" then
			if visit(node) == true then
				return
			end
			local kids = children(node)
			for i = #kids, 1, -1 do
				table.insert(stack, kids[i])
			end
		end
	end
end

local function find_root(tree: any, budget: { n: number }): any?
	if type(tree) ~= "table" then
		return nil
	end
	local regions: { any } = {}
	if type(tree.k) == "string" then
		regions = { tree }
	else
		for _, region in { tree.main, tree.dock, tree.layer } do
			if type(region) == "table" then
				table.insert(regions, region)
			end
		end
	end
	local found: any? = nil
	for _, region in regions do
		each(region, budget, function(node: any): boolean?
			local p = node.p
			if type(p) == "table" and ((type(p.role) == "string" and ROOTS[p.role] ~= nil) or is_picker(node)) then
				found = node
				return true
			end
			return nil
		end)
		if found ~= nil then
			break
		end
	end
	return found
end

local function new_read(step: C.AskStep): Read
	return { step = step, question = "", items = {}, multi = false, tabs = {}, tab_ids = {}, answers = {}, buttons = {}, labels = {} }
end

local function button(read: Read, node: any)
	local p = node.p
	local actions = if type(p) == "table" then p.actions else nil
	local act = if type(actions) == "table" then str(actions.click) else nil
	if act ~= nil and type(node.id) == "string" and read.buttons[act] == nil then
		read.buttons[act] = node.id
		read.labels[act] = str(p.text) or act
	end
end

-- A row's detail split at omp's note mark: the description (or the answer of
-- your own) before it, the note after it.
local function detail_and_note(spans: any): (string?, string?)
	if type(spans) ~= "table" then
		local whole = trim(spans_text(spans))
		return if whole ~= "" then whole else nil, nil
	end
	local before: { string } = {}
	local after: { string }? = nil
	for _, span in spans do
		if type(span) ~= "table" or type(span.t) ~= "string" then
			continue
		end
		if after == nil and span.s == "dim" and string.sub(trim(span.t), 1, 3) == "✎" then
			after = {}
		elseif after ~= nil then
			table.insert(after, span.t)
		else
			table.insert(before, span.t)
		end
	end
	local detail = trim(table.concat(before))
	local note = if after ~= nil then trim(table.concat(after)) else ""
	return if detail ~= "" then detail else nil, if note ~= "" then note else nil
end

local function read_items(read: Read, list: any)
	for _, node in children(list) do
		if type(node) ~= "table" or node.k ~= "item" or type(node.id) ~= "string" or type(node.p) ~= "table" then
			continue
		end
		local p = node.p
		local role = str(p.role) or ""
		local key = string.match(node.id, "/([^/]+)$") or ""
		local other = role == "omp.ask.other" or role == "omp.ask.other.check" or key == "other"
		if role == "omp.ask.check" or role == "omp.ask.other.check" then
			read.multi = true
		end
		local n = tonumber(string.match(key, "^option:(%d+)$"))
		if not other and n == nil then
			continue
		end
		local detail, note = detail_and_note(p.detail)
		table.insert(read.items, {
			id = node.id,
			kind = (if other then "other" else "option") :: "option" | "other",
			n = if n ~= nil then n + 1 else nil,
			label = trim(spans_text(p.label)),
			picked = p.tone == "accent" or p.icon == "check",
			recommended = string.find(spans_text(p.value), "Recommended", 1, true) ~= nil,
			detail = detail,
			note = note,
		})
	end
end

local function read_ask(root: any, budget: { n: number }): Read?
	local read = new_read("question")
	local review = false
	each(root, budget, function(node: any): boolean?
		local p = node.p
		if type(p) ~= "table" then
			return nil
		end
		local role = str(p.role)
		local kind = node.k
		if kind == "tabs" and role == "omp.ask.questions" then
			read.tabs_id = str(node.id)
			for _, item in (if type(p.items) == "table" then p.items else {}) :: { any } do
				if type(item) == "table" and str(item.id) ~= nil then
					table.insert(read.tab_ids, item.id)
				end
				if type(item) == "table" and item.id ~= "submit" then
					table.insert(read.tabs, trim(spans_text(item.label, "success")))
				end
			end
			if p.active == "submit" then
				review = true
			else
				local active = tonumber(p.active)
				read.active = if active ~= nil then active + 1 else nil
			end
		elseif kind == "md" and role == "omp.ask.question" then
			read.question = str(p.text) or ""
		elseif kind == "list" and role == "omp.ask.options" and read.list == nil then
			read.list = str(node.id)
			read_items(read, node)
		elseif role == "omp.ask.notice" then
			read.notice = trim(spans_text(p.spans))
		elseif kind == "kv" and role == "omp.ask.answers" then
			for _, item in (if type(p.items) == "table" then p.items else {}) :: { any } do
				if type(item) == "table" then
					table.insert(read.answers, { k = trim(spans_text(item.k)), v = trim(spans_text(item.v)) })
				end
			end
		elseif kind == "button" then
			button(read, node)
		end
		return nil
	end)
	if review then
		read.step = "review"
		read.question = table.concat(read.tabs, " · ")
		read.list, read.items, read.multi = nil, {}, false
		return if read.buttons.submit ~= nil then read else nil
	end
	if read.list == nil or #read.items == 0 or read.question == "" then
		return nil
	end
	return read
end

-- A form row's 1-based option number from its key o<i>, or "other".
local function form_item(node: any): Item?
	if type(node) ~= "table" or node.k ~= "item" or type(node.id) ~= "string" or type(node.p) ~= "table" then
		return nil
	end
	local p = node.p
	local key = string.match(node.id, "/([^/]+)$") or node.id
	local n = tonumber(string.match(key, "^o(%d+)$"))
	if key ~= "other" and n == nil then
		return nil
	end
	-- Other's label is "Other…", or the muted "Other: " and the typed answer.
	local typed = if key == "other" and type(p.label) == "table" and type(p.label[1]) == "table" and p.label[1].s == "muted"
		then trim(spans_text(p.label, "muted")) else ""
	return {
		id = node.id,
		kind = (if key == "other" then "other" else "option") :: "option" | "other",
		n = if n ~= nil then n + 1 else nil,
		label = trim(spans_text(p.label)),
		picked = p.tone == "accent" or p.icon == "check",
		recommended = false,
		detail = if typed ~= "" then typed else nil,
		-- omp 18.20's note on the option: "  ✎ " (or "  ✎ draft · " while
		-- the option is not picked) and the note, in its detail.
		note = if n ~= nil then select(2, detail_and_note(p.detail)) else nil,
	}
end

-- omp 18.18's form (the header): the shown tab's fields, or its Review.
-- nil when the dialog is not a form.
local function read_form(root: any, budget: { n: number }): Read?
	local read = new_read("question")
	local fields: { Field } = {}
	local intro: { string } = {}
	local is_form, review = false, false
	-- omp 18.20's note on a form's option (`n`, or the Note button): the
	-- field shows text role omp.ask.note "Note for <label>" and the note's
	-- editor under its options, and the actions row only Keep and Save.
	local noting = false
	local function walk(node: any, head: string?, field: Field?)
		if type(node) ~= "table" or budget.n <= 0 then
			return
		end
		budget.n -= 1
		local p = if type(node.p) == "table" then node.p else {}
		local role = str(p.role) or ""
		local kind = node.k
		if kind == "tabs" and role == "omp.ask.questions" then
			read.tabs_id = str(node.id)
			for _, item in (if type(p.items) == "table" then p.items else {}) :: { any } do
				if type(item) == "table" and str(item.id) ~= nil then
					table.insert(read.tab_ids, item.id)
				end
				if type(item) == "table" and item.id ~= "review" then
					table.insert(read.tabs, trim(spans_text(item.label, "success")))
				end
			end
			if p.active == "review" then
				review, is_form = true, true
			else
				local active = tonumber(string.match(str(p.active) or "", "^t(%d+)$"))
				read.active = if active ~= nil then active + 1 else nil
			end
		elseif role == "omp.ask.form" then
			is_form = true
		elseif kind == "section" and role == "omp.ask.section" then
			head = trim(spans_text(p.head))
		elseif role == "omp.ask.field" then
			local made: Field = { label = head or "", kind = "text", items = {}, multi = false }
			table.insert(fields, made)
			for _, kid in children(node) do
				walk(kid, head, made)
			end
			return
		elseif field == nil and (role == "omp.ask.text" or role == "omp.ask.heading") then
			local line = trim(spans_text(p.spans))
			if line ~= "" then
				table.insert(intro, line)
			end
		elseif field ~= nil and role == "omp.ask.label" then
			field.label = trim(spans_text(p.spans))
		elseif field ~= nil and kind == "list" and role == "omp.ask.options" then
			field.kind, field.list = "choice", str(node.id)
			for _, kid in children(node) do
				local item = form_item(kid)
				if item ~= nil then
					table.insert(field.items, item)
					field.multi = field.multi or kid.p.role == "omp.ask.check"
				end
			end
			return
		elseif field ~= nil and (role == "omp.ask.well" or role == "omp.ask.well.multi") then
			local actions = p.actions
			field.well = str(node.id)
			field.act = if type(actions) == "table" then str(actions.click) else nil
			field.value = spans_text(p.spans, "dim")
		elseif field ~= nil and role == "omp.ask.note" then
			local said = trim(spans_text(p.spans))
			local label = string.match(if said ~= "" then said else str(p.text) or "", "^Note for (.+)$")
			if label ~= nil then
				noting, read.note_for = true, label
			end
		elseif field ~= nil and (kind == "editor" or kind == "input") and noting and read.field == nil then
			read.field, read.text = str(node.id), str(p.text) or ""
		elseif field ~= nil and (kind == "editor" or kind == "input") then
			field.editor, field.text = str(node.id), str(p.text) or ""
			if field.kind == "text" then
				field.value = field.text
			end
		elseif field ~= nil and role == "omp.ask.error" then
			local said = trim(spans_text(p.spans))
			field.error = if said ~= "" then said else nil
		elseif role == "omp.ask.notice" then
			read.notice = trim(spans_text(p.spans))
		elseif kind == "kv" and role == "omp.ask.answers" then
			for _, item in (if type(p.items) == "table" then p.items else {}) :: { any } do
				if type(item) == "table" then
					table.insert(read.answers, { k = trim(spans_text(item.k)), v = trim(spans_text(item.v)) })
				end
			end
		elseif kind == "button" then
			button(read, node)
		end
		for _, kid in children(node) do
			walk(kid, head, field)
		end
	end
	walk(root, nil, nil)
	if not is_form then
		return nil
	end
	read.form = true
	if review then
		read.step = "review"
		read.question = table.concat(read.tabs, " · ")
		return if read.buttons.submit ~= nil then read else nil
	end
	-- A field is complete only with a way to answer it.
	local kept: { Field } = {}
	for _, field in fields do
		if (field.kind == "choice" and field.list ~= nil and #field.items > 0) or (field.kind == "text" and (field.editor ~= nil or (field.well ~= nil and field.act ~= nil))) then
			table.insert(kept, field)
		end
	end
	local title = if read.active ~= nil then read.tabs[read.active] else nil
	if noting then
		-- The note's own step, as a plain ask's note: the same question (the
		-- card's field holds on to it), its editor, Save and Keep.
		if read.field == nil or read.buttons["save-note"] == nil or (title == nil and kept[1] == nil) then
			return nil
		end
		table.insert(intro, if title ~= nil and title ~= "" then title else kept[1].label)
		read.question = table.concat(intro, "\n")
		read.step, read.form = "note", nil
		return read
	end
	if #kept == 0 or (read.buttons.next == nil and read.buttons.submit == nil) then
		return nil
	end
	read.fields = kept
	-- The tab's name, else the first field's legend or label; the context
	-- before it leads.
	if title == nil or title == "" then
		title = kept[1].label
	end
	table.insert(intro, title)
	read.question = table.concat(intro, "\n")
	return read
end

-- An omp 19 pill's option: its number (1-based) from "pick:<i>:<o>", or
-- Other's typed answer from its text "Other: <text>".
local function pill_item(node: any): Item?
	local p = node.p
	local actions = p.actions
	local act = if type(actions) == "table" then str(actions.click) else nil
	if type(node.id) ~= "string" or act == nil then
		return nil
	end
	local label = trim(str(p.text) or "")
	local o = tonumber(string.match(act, "^pick:%d+:(%d+)$"))
	if o ~= nil then
		return { id = node.id, kind = "option", n = o + 1, label = label, picked = p.on == true, recommended = false, act = act }
	end
	local typed = string.match(label, "^Other: (.*)$")
	if typed ~= nil then
		return { id = node.id, kind = "other", label = label, picked = true, recommended = false, detail = trim(typed) }
	end
	return nil
end

-- omp 19's ask card (the header): every field of the form, the open one with
-- its node ids and the folded ones with their pills or text. nil when it is
-- not one, or a field cannot be read.
local function read_card(root: any, budget: { n: number }): Read?
	local read = new_read("question")
	read.form, read.card = true, true
	local fields: { [number]: Field } = {}
	local count = 0
	local intro: { string } = {}
	local noting = false
	local broken = false
	local function add(q: number?, field: Field)
		if q == nil or fields[q + 1] ~= nil then
			broken = true
			return
		end
		fields[q + 1] = field
		count += 1
	end
	-- The open field: as one of omp 18.18's (`read_form`).
	local function open_field(node: any, legend: string?)
		local made: Field = { label = legend or "", kind = "text", items = {}, multi = false }
		local q = tonumber(string.match(str(node.p.motionKey) or "", "^q(%d+)$"))
		local function walk(kid: any)
			if type(kid) ~= "table" or budget.n <= 0 then
				return
			end
			budget.n -= 1
			local p = if type(kid.p) == "table" then kid.p else {}
			local role = str(p.role) or ""
			local kind = kid.k
			if role == "omp.ask.label" then
				-- A required field's " *" is an error span.
				made.label = trim(spans_text(p.spans, "error"))
			elseif kind == "list" and role == "omp.ask.options" then
				made.kind, made.list = "choice", str(kid.id)
				for _, row in children(kid) do
					local item = form_item(row)
					if item ~= nil then
						table.insert(made.items, item)
						made.multi = made.multi or row.p.role == "omp.ask.check"
					end
				end
				return
			elseif role == "omp.ask.note" then
				local label = string.match(str(p.text) or trim(spans_text(p.spans)), "^Note for (.+)$")
				if label ~= nil then
					noting, read.note_for = true, label
				end
			elseif (kind == "editor" or kind == "input") and noting and read.field == nil then
				read.field, read.text = str(kid.id), str(p.text) or ""
			elseif kind == "editor" or kind == "input" then
				made.editor, made.text = str(kid.id), str(p.text) or ""
				if made.kind == "text" then
					made.value = made.text
				end
			elseif role == "omp.ask.error" then
				local said = trim(spans_text(p.spans))
				made.error = if said ~= "" then said else nil
			end
			for _, sub in children(kid) do
				walk(sub)
			end
		end
		for _, kid in children(node) do
			walk(kid)
		end
		if (made.kind == "choice" and #made.items == 0) or (made.kind == "text" and made.editor == nil) then
			broken = true
		end
		add(q, made)
	end
	local function folded_field(node: any)
		local actions = node.p.actions
		local act = if type(actions) == "table" then str(actions.click) else nil
		local q = tonumber(string.match(act or "", "^open:(%d+)$"))
		local made: Field = { label = "", kind = "text", items = {}, multi = false, fold = str(node.id), open_act = act }
		local seen = false
		each(node, budget, function(kid: any): boolean?
			local p = kid.p
			if type(p) ~= "table" then
				return nil
			end
			local role = str(p.role) or ""
			if role == "omp.ask.fold.question" then
				made.label = trim(spans_text(p.spans))
			elseif role == "omp.ask.pill" then
				local item = pill_item(kid)
				if item ~= nil then
					made.kind, seen = "choice", true
					table.insert(made.items, item)
				end
			elseif role == "omp.ask.pill.more" then
				made.kind, made.partial, seen = "choice", true, true
			elseif role == "omp.ask.fold.well" then
				made.value, seen = "", true
			elseif role == "omp.ask.fold.answer" then
				made.value, seen = trim(spans_text(p.spans)), true
			elseif role == "omp.ask.error" then
				local said = trim(spans_text(p.spans))
				made.error = if said ~= "" then said else nil
			end
			return nil
		end)
		if not seen or made.fold == nil or act == nil then
			broken = true
		end
		if made.kind == "text" then
			-- Opening it is how a text field takes its text (`field_steps`).
			made.well, made.act = made.fold, act
		end
		add(q, made)
	end
	local function walk(node: any, legend: string?)
		if type(node) ~= "table" or budget.n <= 0 then
			return
		end
		budget.n -= 1
		local p = if type(node.p) == "table" then node.p else {}
		local role = str(p.role) or ""
		if role == "omp.ask.field" then
			open_field(node, legend)
			return
		elseif role == "omp.ask.fold" then
			folded_field(node)
			return
		elseif role == "omp.ask.open" or role == "omp.ask.group" then
			legend = nil
			for _, kid in children(node) do
				local kp = if type(kid) == "table" and type(kid.p) == "table" then kid.p else {}
				if kp.role == "omp.ask.legend" then
					legend = trim(spans_text(kp.spans))
				end
			end
		elseif role == "omp.ask.intro" then
			each(node, budget, function(kid: any): boolean?
				local kp = kid.p
				local kr = if type(kp) == "table" then kp.role else nil
				if kr == "omp.ask.text" or kr == "omp.ask.heading" then
					local line = trim(spans_text(kp.spans))
					if line ~= "" then
						table.insert(intro, line)
					end
				end
				return nil
			end)
			return
		elseif node.k == "button" and role == "omp.btn" then
			button(read, node)
		end
		for _, kid in children(node) do
			walk(kid, legend)
		end
	end
	walk(root, nil)
	if broken or count == 0 then
		return nil
	end
	for i = 1, count do
		if fields[i] == nil then
			return nil
		end
	end
	read.fields = fields
	table.insert(intro, fields[1].label)
	read.question = table.concat(intro, "\n")
	if noting then
		-- The note's own step, as omp 18.20's (`read_form`).
		if read.field == nil or read.buttons["save-note"] == nil then
			return nil
		end
		read.step, read.form, read.fields = "note", nil, nil
		return read
	end
	return if read.buttons.submit ~= nil then read else nil
end

-- omp 19.4's swipe deck: an `ask` form of `<booldeck>` cards, one yes/no
-- question each (tests/samples/decks.luau, read from a real omp 19.4.0 in a
-- Tern 0.9.41 sandbox, 2026-12-01). The same card root as a form's:
--   col role omp.ask.card
--     row role omp.ask.card.head: tag "ask", progress "2 of 3"
--     col role omp.ask.card.body
--       col role omp.ask.intro           the form's text around the deck
--       col role omp.swipe.deck          the card on top, role omp.swipe.card
--           (key k<i>, from 0; `actions.swipe` left no, right yes, up skip),
--           the one under it (omp.swipe.next), a decided one flying off
--           (omp.swipe.gone, tone its verdict's), or once every card has a
--           verdict omp.swipe.done: title "That's every card", the tally
--           (omp.swipe.done.tally: "1 Fix · 1 Ignore · 1 skipped") and keys
--         a card: col omp.swipe.media (pictures), col omp.swipe.copy (text
--           role omp.swipe.title, then the card's other text, code and
--           tables), and three texts role omp.swipe.stamp, tone success, error
--           and muted: the yes label, the no label and "Skip"
--       text role omp.swipe.pips          a "●" per card: success, error or
--           muted once decided, accent for the card on top, dim the rest
--       row role omp.swipe.buttons         buttons undo, no, skip and yes
--           (`actions.click` each; disabled while none applies)
--     row role omp.actions                buttons cancel and submit ("Submit
--         the cards so far" before the last verdict)
-- An action yes, no or skip decides the card on top, undo takes the last
-- verdict back, submit sends the verdicts so far (an undecided card is
-- skipped). Simul shows the card on top as a question of three options (the
-- yes label, the no label, Skip), and the deck once done as a review.
local function read_deck(root: any, budget: { n: number }): Read?
	local intro: { string } = {}
	local deck: any? = nil
	local pips: any? = nil
	local read = new_read("question")
	-- One walk: the intro and the deck are read apart below, each once, so a
	-- long intro costs its nodes once against the budget.
	local function scan(node: any)
		if type(node) ~= "table" or budget.n <= 0 then
			return
		end
		budget.n -= 1
		local p = if type(node.p) == "table" then node.p else {}
		local role = str(p.role) or ""
		if role == "omp.ask.intro" then
			each(node, budget, function(kid: any): boolean?
				local kp = kid.p
				local kr = if type(kp) == "table" then kp.role else nil
				if kr == "omp.ask.text" or kr == "omp.ask.heading" or kr == "omp.ask.legend" then
					local line = trim(spans_text(kp.spans))
					if line ~= "" then
						table.insert(intro, line)
					end
				end
				return nil
			end)
			return
		elseif role == "omp.swipe.deck" then
			deck = node
			return
		elseif role == "omp.swipe.pips" then
			pips = p.spans
		elseif node.k == "button" and role == "omp.btn" then
			button(read, node)
		end
		for _, kid in children(node) do
			scan(kid)
		end
	end
	scan(root)
	if deck == nil or type(pips) ~= "table" or read.buttons.submit == nil or read.buttons.cancel == nil then
		return nil
	end
	local of, decided = 0, 0
	for _, span in pips do
		if type(span) == "table" and span.t == "●" then
			of += 1
			if span.s == "success" or span.s == "error" or span.s == "muted" then
				decided += 1
			end
		end
	end
	local top, done = nil :: any?, nil :: any?
	for _, kid in children(deck) do
		local kr = if type(kid) == "table" and type(kid.p) == "table" then kid.p.role else nil
		if kr == "omp.swipe.card" then
			top = kid
		elseif kr == "omp.swipe.done" then
			done = kid
		end
	end
	if done ~= nil then
		-- Every card has its verdict: the review of omp's tally, then Submit.
		local title = "That's every card"
		each(done, budget, function(node: any): boolean?
			local p = node.p
			local role = if type(p) == "table" then p.role else nil
			if role == "omp.swipe.done.title" then
				title = str(p.text) or trim(spans_text(p.spans))
			elseif role == "omp.swipe.done.tally" and type(p.spans) == "table" then
				for _, span in p.spans do
					local count, label = string.match(if type(span) == "table" then str(span.t) or "" else "", "^(%d+) (.+)$")
					if count ~= nil and label ~= nil then
						table.insert(read.answers, { k = label, v = count })
					end
				end
			end
			return nil
		end)
		-- The tally's title leads, so a long intro clipped off the end never
		-- makes the review read as a card's question.
		table.insert(intro, 1, title)
		read.step, read.question = "review", table.concat(intro, "\n")
		-- The tally is the place after the last card, so an act drawn for
		-- the last card (Undo there undoes the card before it) refuses here.
		read.deck = { at = of + 1, of = of, done = true }
		return read
	end
	if top == nil or type(top.id) ~= "string" or read.buttons.yes == nil or read.buttons.no == nil or read.buttons.skip == nil then
		return nil
	end
	local lines: { string } = {}
	local title: string? = nil
	local labels: { [string]: string } = {}
	each(top, budget, function(node: any): boolean?
		local p = node.p
		if type(p) ~= "table" then
			return nil
		end
		local role = str(p.role) or ""
		if role == "omp.swipe.title" then
			title = trim(spans_text(p.spans))
		elseif role == "omp.ask.text" or role == "omp.ask.heading" then
			local line = trim(spans_text(p.spans))
			if line ~= "" then
				table.insert(lines, line)
			end
		elseif role == "omp.swipe.stamp" then
			local text = str(p.text) or trim(spans_text(p.spans))
			local verdict = if p.tone == "success" then "yes" elseif p.tone == "error" then "no" else "skip"
			if text ~= "" then
				labels[verdict] = text
			end
		end
		return nil
	end)
	-- The card's place and title lead the question, its text and then the
	-- form's intro follow: two cards of the same text are two questions, an
	-- answer that crossed a verdict finds another one, and a long intro
	-- clipped off the end (LIMIT.question) leaves the card's line whole.
	local at = math.min(decided + 1, math.max(of, 1))
	local head: { string } = { string.format("%d of %d · %s", at, math.max(of, 1), title or lines[1] or "Card") }
	for i, line in lines do
		if title ~= nil or i > 1 then
			table.insert(head, line)
		end
	end
	table.move(intro, 1, #intro, #head + 1, head)
	read.question = table.concat(head, "\n")
	-- omp checks a verdict sent on the card's own node against the card on
	-- top (its key k<i>), so one sent for a card that is gone does nothing.
	read.deck = { at = at, of = math.max(of, 1), done = false, card = top.id }
	for n, verdict in { "yes", "no", "skip" } do
		table.insert(read.items, {
			id = verdict,
			kind = "option" :: "option" | "other",
			n = n,
			label = labels[verdict] or (if verdict == "yes" then "Yes" elseif verdict == "no" then "No" else "Skip"),
			picked = false,
			recommended = false,
		})
	end
	return read
end

local function read_hidden(root: any, budget: { n: number }): Read?
	local read = new_read("hidden")
	each(root, budget, function(node: any): boolean?
		local p = node.p
		if type(p) ~= "table" then
			return nil
		end
		if p.role == "omp.ask.summary" then
			-- "Question  " and "  +N more" are muted; the question is not.
			read.question = trim(spans_text(p.spans, "muted"))
		elseif node.k == "button" then
			button(read, node)
		end
		return nil
	end)
	if read.question == "" or read.buttons.show == nil then
		return nil
	end
	return read
end

-- omp's own field, for an answer of your own (eyebrow "Custom answer") or a
-- note on an answer ("Note for <label>"). It also takes other prompts: only one
-- with either eyebrow that shows the ask's question counts.
local function read_custom(root: any, budget: { n: number }): Read?
	local read = new_read("custom")
	local known = false
	each(root, budget, function(node: any): boolean?
		local p = node.p
		if type(p) ~= "table" then
			return nil
		end
		local role = str(p.role) or ""
		if string.sub(role, -8) == ".eyebrow" then
			local eyebrow = trim(spans_text(p.spans))
			local label = string.match(eyebrow, "^Note for (.+)$")
			if label ~= nil then
				read.step, read.note_for, known = "note", label, true
			else
				read.step, read.note_for, known = "custom", nil, eyebrow == "Custom answer"
			end
		elseif node.k == "md" and role == "omp.ask.question" then
			read.question = str(p.text) or ""
		elseif node.k == "editor" and read.field == nil then
			read.field = str(node.id)
			read.text = str(p.text) or ""
		elseif node.k == "button" then
			button(read, node)
		end
		return nil
	end)
	if not known or read.question == "" or read.field == nil or read.buttons.submit == nil then
		return nil
	end
	return read
end

-- omp's selector (see the header): one question, a row per option that is
-- not disabled, numbered in order; a pick answers it.
local function read_selector(root: any): Read?
	local read = new_read("question")
	local p = root.p
	local lines: { string } = {}
	local function line(spans: any)
		local text = trim(spans_text(spans))
		if text ~= "" then
			table.insert(lines, text)
		end
	end
	local function option(row: any, id: any)
		if type(row) ~= "table" or row.disabled == true or type(id) ~= "string" then
			return
		end
		local label = trim(spans_text(row.label))
		if label == "" then
			return
		end
		local detail = trim(spans_text(row.detail))
		table.insert(read.items, {
			id = id,
			kind = "option" :: "option" | "other",
			n = #read.items + 1,
			label = label,
			picked = false,
			recommended = false,
			detail = if detail ~= "" then detail else nil,
		})
	end
	if root.k == "picker" then
		read.selector = "picker"
		read.list = str(root.id)
		line(p.title)
		line(p.subtitle)
		for _, item in (if type(p.items) == "table" then p.items else {}) :: { any } do
			option(item, if type(item) == "table" then item.id else nil)
		end
	else
		read.selector = "card"
		-- `head`: the id of the row that holds the question's first line (a
		-- timeout's countdown beside it), else that line itself.
		local head_row = false
		for _, node in children(root) do
			if type(node) == "table" and node.id == p.head then
				head_row = true
			end
		end
		if not head_row then
			line(p.head)
		end
		for _, node in children(root) do
			if type(node) ~= "table" then
				continue
			end
			local np = if type(node.p) == "table" then node.p else {}
			if head_row and node.id == p.head then
				for _, kid in children(node) do
					if type(kid) == "table" and kid.k == "text" and type(kid.p) == "table" then
						line(kid.p.spans or kid.p.text)
					end
				end
			elseif node.k == "text" and type(node.id) == "string" and string.match(node.id, "/detail$") ~= nil then
				line(np.spans or np.text)
			elseif node.k == "list" and read.list == nil then
				read.list = str(node.id)
				for _, item in children(node) do
					if type(item) == "table" and item.k == "item" then
						option(item.p, item.id)
					end
				end
			end
		end
	end
	read.question = table.concat(lines, "\n")
	if read.list == nil or #read.items == 0 or read.question == "" then
		return nil
	end
	return read
end

-- The open ask dialog in a surface read (`cx.session:surface`'s answer, or one
-- node of it); nil when there is none.
function Ask.read(tree: any): Read?
	local budget = { n = Ask.MAX_NODES }
	local root = find_root(tree, budget)
	if root == nil then
		return nil
	end
	local step = ROOTS[root.p.role]
	local read: Read?
	if root.p.role == "omp.overlay.hook-select" or is_picker(root) then
		read = read_selector(root)
	elseif root.p.role == "omp.ask.card" then
		read = read_deck(root, { n = Ask.MAX_NODES }) or read_card(root, { n = Ask.MAX_NODES })
	elseif step == "hidden" then
		read = read_hidden(root, budget)
	elseif step == "custom" then
		read = read_custom(root, budget)
	else
		read = read_form(root, { n = Ask.MAX_NODES }) or read_ask(root, budget)
	end
	if read ~= nil then
		read.root = root
		read.sf = Ask.surface_id(tree)
	end
	return read
end

-- The id of the surface a read of a pane came from (`surface.id`), or nil.
function Ask.surface_id(tree: any): string?
	local surface = if type(tree) == "table" then tree.surface else nil
	local id = if type(surface) == "table" then surface.id else nil
	return if type(id) == "string" and id ~= "" then id else nil
end

-- `events` as omp takes them: each names surface `sf`. omp 19.2 drops a node
-- event without its surface's id, as Tern's own clicks carry it ("TSP:
-- ignored malformed or unknown event" in omp's log; 2026-11-26, omp 19.2.1,
-- Tern 0.9.35: every answer from a card did nothing).
function Ask.stamp(events: { Event }, sf: string?): { Event }
	if sf == nil then
		return events
	end
	local out: { Event } = {}
	for i, ev in events do
		local copy = table.clone(ev)
		copy.sf = copy.sf or sf
		out[i] = copy
	end
	return out
end

-- The id of omp 19's ask card in a read of a pane's `main` region one level
-- deep (the window then reads that node alone): its last child, while that is
-- the card. omp keeps the transcript's tail in `main` (65 children in a long
-- session, 2026-11-19), and the open ask's card is the newest node.
function Ask.card_id(tree: any): string?
	local main = if type(tree) == "table" then tree.main else nil
	local kids = if type(main) == "table" and type(main.c) == "table" then main.c else nil
	local last = if kids ~= nil then kids[#kids] else nil
	if type(last) ~= "table" or type(last.p) ~= "table" or last.p.role ~= "omp.ask.card" then
		return nil
	end
	return str(last.id)
end

-- omp 19's open ask card in a pane, through `surface` (the window's
-- `cx.session:surface` for that pane): one shallow read of `main` to find it,
-- then a read of the card alone. Nil when there is none or a read failed.
-- The shallow read takes as many nodes as Tern gives: a budget cuts `main`'s
-- children from the end, where the card is, and a long session holds more
-- than MAX_NODES of them (649 in one, 2026-11-25).
local MAIN_TOP = { root = "main", depth = 1, nodes = 5000 }
function Ask.read_card(surface: (opts: { [string]: any }) -> any): Read?
	local ok, top = pcall(surface, MAIN_TOP)
	local id = if ok then Ask.card_id(top) else nil
	if id == nil then
		return nil
	end
	local got, tree = pcall(surface, { root = id, nodes = Ask.MAX_NODES })
	if not got or type(tree) ~= "table" then
		return nil
	end
	return Ask.read(tree)
end

-- omp's selector without a timeout, in the pane's `layer` region (see the
-- header), through `surface` as for `Ask.read_card`. Nil when there is none.
local LAYER = { root = "layer", nodes = Ask.MAX_NODES }
function Ask.read_layer(surface: (opts: { [string]: any }) -> any): Read?
	local ok, tree = pcall(surface, LAYER)
	if not ok or type(tree) ~= "table" then
		return nil
	end
	return Ask.read(tree)
end

-- The nodes of omp's drawer as the pane drew them, which the open card draws
-- again (lib/v_drawer.luau): a copy of the dialog's root with each node's id,
-- kind, props and children; nil past TREE_NODES nodes, so a huge dialog keeps
-- the list small and the card falls back to its own rows (omp 18.22's drawer
-- of a long form is about 60 nodes).
local TREE_NODES = 500
function Ask.tree(root: any): any?
	local budget = TREE_NODES
	local function copy(node: any): any?
		if type(node) ~= "table" or budget <= 0 then
			return nil
		end
		budget -= 1
		local kids: { any }? = nil
		if type(node.c) == "table" then
			kids = {}
			for _, kid in node.c do
				local made = copy(kid)
				if made == nil then
					return nil
				end
				table.insert(kids :: { any }, made)
			end
		end
		return { id = node.id, k = node.k, p = node.p, c = kids }
	end
	return copy(root)
end

-- What the list publishes: the question and options clipped as every card
-- shows them, and what the dialog shows now (C.Live).
function Ask.dialog(read: Read): C.Dialog
	local options: { string } = {}
	local picked: { boolean } = {}
	local recommended: number? = nil
	local note: { n: number, text: string }? = nil
	local other, own, more = false, nil :: string?, 0
	for _, item in read.items do
		if item.kind == "other" then
			other = true
			if item.picked and item.detail ~= nil then
				own = simul.clip(item.detail, LIMIT.question)
			end
		elseif #options < LIMIT.options then
			table.insert(options, simul.clip(item.label, LIMIT.option))
			table.insert(picked, item.picked)
			if item.recommended then
				recommended = #options
			end
			if item.note ~= nil then
				note = { n = #options, text = simul.clip(item.note, LIMIT.question) }
			end
		else
			more += 1
		end
	end
	local live: C.Live = {
		step = read.step,
		multi = read.multi,
		picked = picked,
		recommended = recommended,
		other = other,
		own = own,
		note = note,
		more = if more > 0 then more else nil,
		deck = if read.deck ~= nil then table.clone(read.deck) else nil,
		bare = if read.selector ~= nil then true else nil,
	}
	if read.step == "question" then
		if #read.tabs > 1 and read.active ~= nil then
			live.at, live.of = read.active, #read.tabs
			live.tab = simul.clip(read.tabs[read.active] or "", LIMIT.answer)
		end
		if read.multi then
			live.submit = read.labels.submit
		end
		if read.form then
			live.form = true
			live.all = if read.card then true else nil
			live.submit = read.labels.next or read.labels.submit
			local fields: { C.FormField } = {}
			for i, field in read.fields or {} do
				if i > LIMIT.fields then
					live.more = (live.more or 0) + 1
					continue
				end
				local shown: C.FormField = {
					label = simul.clip(field.label, LIMIT.question),
					kind = if field.kind == "text" then "text" elseif field.multi then "many" else "one",
					options = {},
					picked = {},
					other = false,
					open = field.editor ~= nil,
					error = if field.error ~= nil then simul.clip(field.error, LIMIT.option) else nil,
					folded = if field.fold ~= nil then true else nil,
				}
				if field.kind == "text" then
					-- A textarea's lines stay: the card's field shows them.
					shown.value = Progress.clip(field.value or "", LIMIT.question)
				end
				for _, item in field.items do
					if item.kind == "other" then
						shown.other = true
						shown.other_on = if item.picked then true else nil
						-- While its input is open, what is typed there.
						local typed = if field.editor ~= nil then field.text else item.detail
						shown.own = if typed ~= nil and typed ~= "" then Progress.clip(typed, LIMIT.question) else nil
					elseif #shown.options < LIMIT.options then
						table.insert(shown.options, simul.clip(item.label, LIMIT.option))
						table.insert(shown.picked, item.picked)
						if item.note ~= nil then
							shown.notes = shown.notes or {};
							(shown.notes :: { [string]: string })[tostring(#shown.options)] = simul.clip(item.note, LIMIT.question)
						end
					end
				end
				table.insert(fields, shown)
			end
			live.fields = fields
		end
	elseif read.step == "review" then
		live.submit = read.labels.submit
		-- A form's Review (the card's own answers draw one: lib/form_answers.luau).
		live.form = if read.form then true else nil
		live.notice = if read.notice ~= nil then simul.clip(read.notice, LIMIT.answer) else nil
		local answers: { { k: string, v: string } } = {}
		for i, row in read.answers do
			if i > LIMIT.answers then
				break
			end
			table.insert(answers, { k = simul.clip(row.k, LIMIT.answer), v = simul.clip(row.v, LIMIT.answer) })
		end
		live.answers = answers
	elseif read.step == "custom" or read.step == "note" then
		live.text = simul.clip(read.text or "", LIMIT.question)
		if read.note_for ~= nil then
			live.note_for = simul.clip(read.note_for, LIMIT.option)
		end
	end
	-- omp's drawer (omp 19: its card), which the open card draws again. The
	-- card draws omp's selector with its own rows.
	local tree = if read.root ~= nil and read.selector == nil then Ask.tree(read.root) else nil
	return { question = simul.clip(read.question, LIMIT.question), options = options, live = live, tree = tree }
end

-- The steps that show the same question: an answer made on one may find the
-- other (Other… or a note opened omp's own field in between).
local FAMILY: { [string]: string } = { question = "q", custom = "q", note = "q", review = "r", hidden = "h" }

-- Whether the pane still shows the question a card showed (as the list
-- clipped it) in a step of the same family.
function Ask.same(read: Read, question: any, step: any): boolean
	return type(question) == "string"
		and type(step) == "string"
		and FAMILY[step] ~= nil
		and FAMILY[step] == FAMILY[read.step]
		and simul.clip(read.question, LIMIT.question) == question
end

-- `text`'s length in UTF-16 code units, as TSP counts the offsets of an edit.
function Ask.utf16_len(text: string): number
	local ok, count = pcall(function(): number
		local n = 0
		for _, code in utf8.codes(text) do
			n += if code >= 0x10000 then 2 else 1
		end
		return n
	end)
	return if ok then count else #text
end

local function option(read: Read, n: number): Item?
	for _, item in read.items do
		if item.kind == "option" and item.n == n then
			return item
		end
	end
	return nil
end

local function other_item(read: Read): Item?
	for _, item in read.items do
		if item.kind == "other" then
			return item
		end
	end
	return nil
end

local function option_count(read: Read): number
	local n = 0
	for _, item in read.items do
		if item.kind == "option" then
			n += 1
		end
	end
	return n
end

local function select(read: Read, item: Item): Event
	if read.selector == "picker" then
		return { ev = "activate", id = read.list, item = item.id }
	end
	return { ev = "select", id = read.list, item = item.id }
end

local function action(read: Read, act: string): Event?
	local id = read.buttons[act]
	if id == nil then
		return nil
	end
	return { ev = "action", id = id, act = act }
end

-- The keys omp reads from a terminal: the arrows that move its dialog's
-- highlight, and Note.
local UP, DOWN, NOTE = "\27[A", "\27[B", "n"

-- The keys that highlight `item` and open omp's field for its note: up past
-- the first row (the highlight stops there), down to the row, then Note.
local function note_keys(read: Read, item: Item): Event?
	local at: number? = nil
	for i, row in read.items do
		if row.id == item.id then
			at = i
			break
		end
	end
	if at == nil then
		return nil
	end
	return { ev = "keys", text = string.rep(UP, #read.items) .. string.rep(DOWN, at - 1) .. NOTE }
end

-- `text`'s edit into the editor `id` that holds `was` (TSP counts the
-- offsets in UTF-16 units).
local function edit(id: string, was: string, text: string): Event
	local len = Ask.utf16_len(was)
	return { ev = "edit", id = id, from = 0, to = len, text = text, cursor = Ask.utf16_len(text), len = len }
end

-- How far one form answer (lib/form_answers.luau `target`) got in the pane
-- (lib/actions.luau keeps one per record): the tabs whose fields omp shows as
-- the card has them, whether Submit went, and what omp said is wrong.
-- `settled`: omp 19's fields that were open once in this answer, by place,
-- whose notes and hidden options it brought to the card's then.
export type Progress = { done: { [number]: boolean }, submitted: boolean, settled: { [number]: boolean }? }

-- Whitespace collapsed and trimmed, as omp 19 shows a folded text field.
local function collapsed(text: string): string
	return trim((string.gsub(text, "%s+", " ")))
end

-- Whether a folded text field (omp 19) shows `text`: its text collapsed, or
-- as many dots as a password has characters.
local function fold_shows(value: string, text: string): boolean
	if value == collapsed(text) then
		return true
	end
	local _, dots = string.gsub(value, "•", "")
	return dots > 0 and value == string.rep("•", dots) and dots == (utf8.len(text) or #text)
end

-- omp 19's folded choice (see the header): its pills pick and check without
-- opening it. What they cannot show opens it: Other's text, notes, and options
-- past the pills (`settled`: it was open once, so only what they show counts).
local function fold_steps(have: Field, want: any, out: { edits: { Event }, picks: { Event }, open: Event? }, settled: boolean)
	local picks: { [number]: boolean } = {}
	for _, n in want.picks or {} do
		picks[n] = true
	end
	local own = if type(want.own) == "string" then want.own else ""
	local typed = ""
	for _, item in have.items do
		if item.kind == "other" then
			typed = item.detail or ""
		end
	end
	local open = typed ~= own
	if not settled then
		open = open or have.partial == true
		for _, note in (if type(want.notes) == "table" then want.notes else {}) :: { [string]: any } do
			if type(note) == "string" and string.find(note, "%S") ~= nil then
				open = true
			end
		end
	end
	if open then
		if out.open == nil and have.fold ~= nil and have.open_act ~= nil then
			out.open = { ev = "action", id = have.fold, act = have.open_act }
		end
		return
	end
	for _, item in have.items do
		if item.kind == "option" and item.n ~= nil and item.act ~= nil and (picks[item.n] == true) ~= item.picked then
			if want.multi or picks[item.n] then
				table.insert(out.picks, { ev = "action", id = item.id, act = item.act } :: Event)
			end
		end
	end
end

-- The events that bring field `want` of the shown tab (`have`, as read) one
-- step closer to the card's answer, added to `out`: an edit of the editor omp
-- has open on it first (a pick moves omp's focus away), then picks and
-- checks, which need nothing open; then at most one opening (a text field's
-- well, Other's input, a note), which the next read sees (an edit in the
-- same batch as the opening did nothing in omp 18.20). Returns whether it
-- added an opening.
local function field_steps(have: Field, want: any, out: { edits: { Event }, picks: { Event }, open: Event? }, settled: boolean)
	if want.kind == "text" then
		local text = if type(want.text) == "string" then want.text else ""
		if have.fold ~= nil then
			-- A summary can confirm an edit only after this action applied
			-- it or read an equal full value in the open editor.
			if settled and fold_shows(have.value or "", text) then
				return
			end
		elseif (have.value or "") == text then
			return
		end
		if have.editor ~= nil then
			table.insert(out.edits, edit(have.editor, have.text or "", text))
		elseif out.open == nil and have.well ~= nil and have.act ~= nil then
			-- Folded fields have no editor id. Open this one to apply its edit.
			out.open = { ev = "action", id = have.well, act = have.act }
		end
		return
	end
	if have.fold ~= nil then
		fold_steps(have, want, out, settled)
		return
	end
	local picks: { [number]: boolean } = {}
	for _, n in want.picks or {} do
		picks[n] = true
	end
	local own = if type(want.own) == "string" then want.own else ""
	local other: Item? = nil
	for _, item in have.items do
		if item.kind == "other" then
			other = item
		elseif item.n ~= nil and (picks[item.n] == true) ~= item.picked then
			-- A radio's pick replaces the others; a check toggles.
			if want.multi or picks[item.n] then
				table.insert(out.picks, { ev = "select", id = have.list, item = item.id } :: Event)
			end
		end
	end
	if other ~= nil then
		local typed = if other.picked then other.detail or "" else ""
		if typed ~= own then
			if have.editor ~= nil then
				-- Other's input is open: its text (blank takes Other back).
				table.insert(out.edits, edit(have.editor, have.text or "", own))
			elseif own ~= "" and out.open == nil then
				out.open = { ev = "select", id = have.list, item = other.id } :: Event
			elseif own == "" and want.multi and other.picked then
				table.insert(out.picks, { ev = "select", id = have.list, item = other.id } :: Event)
			end
		end
	end
	for _, item in have.items do
		if item.kind == "option" and item.n ~= nil and out.open == nil then
			local note = if type(want.notes) == "table" then want.notes[tostring(item.n)] else nil
			if (item.note or "") ~= trim(string.gsub(note or "", "%s+", " ")) then
				out.open = { ev = "action", id = item.id, act = "note" }
			end
		end
	end
end

-- One step of a form's one-shot answer (user, 2026-11-13; dev/research/
-- ask-one-shot/PLAN.md): the events that bring the pane's form (`read`, nil
-- when it shows none) closer to the card's answers (`target`, lib/
-- form_answers.luau), and whether to wait for the next read ("wait"), the
-- answer went ("done"), or it cannot ("refused", and why). Each read
-- decides afresh, so a slow redraw or a field the pane changed only costs a
-- step: on the shown tab, the fields that differ from the card's (edits,
-- picks, one opening); a tab whose fields all agree is done; then the next
-- tab that is not; then Submit (on the last tab, or the Review). omp's note
-- editor, once open, takes its text and Save (Keep for a note the card does
-- not change). After Submit, a pane with no dialog means the answer went;
-- omp's errors refuse it.
function Ask.converge(read: Read?, target: any, progress: Progress): ({ Event }, string, string?)
	if read == nil then
		if progress.submitted then
			return {}, "done", nil
		end
		return {}, "refused", "the question is gone"
	end
	if type(target) ~= "table" or type(target.fields) ~= "table" or type(target.tabs) ~= "table" then
		return {}, "refused", "nothing to answer"
	end
	if read.form ~= true and read.step ~= "note" then
		return {}, "refused", if progress.submitted then "omp did not take the form" else "the pane shows no form"
	end
	local tabs: { string } = target.tabs
	if #tabs > 1 and table.concat(read.tabs, "\1") ~= table.concat(tabs, "\1") then
		return {}, "refused", "the form changed"
	end
	local at = if read.step == "review" then #tabs + 1 else read.active or 1
	local mine: { any } = {}
	for _, want in target.fields do
		if type(want) == "table" and want.t == at then
			table.insert(mine, want)
		end
	end
	if read.step == "note" and not progress.submitted then
		-- omp's note editor: the card's note on that option, then Save.
		for _, want in mine do
			for n, label in want.labels or {} do
				if label == read.note_for and read.field ~= nil then
					local note = if type(want.notes) == "table" then want.notes[tostring(n)] or "" else ""
					local save = action(read, "save-note")
					if (read.text or "") ~= note and save ~= nil then
						return { edit(read.field, read.text or "", note), save }, "wait", nil
					end
				end
			end
		end
		local keep = action(read, "cancel")
		return if keep ~= nil then { keep } else {}, "wait", nil
	end
	if progress.submitted then
		local said: { string } = {}
		for _, field in read.fields or {} do
			if field.error ~= nil then
				table.insert(said, (if field.label ~= "" then field.label .. ": " else "") .. field.error)
			end
		end
		if #said > 0 then
			return {}, "refused", table.concat(said, "; ")
		end
		return {}, "wait", nil
	end
	if read.step == "question" and #mine > 0 and not progress.done[at] then
		local out: { edits: { Event }, picks: { Event }, open: Event? } = { edits = {}, picks = {}, open = nil }
		-- omp 19's open field first: what it still needs opened (Other's
		-- input, a note) goes before another field's opening folds it.
		local order = table.clone(mine)
		if read.card then
			table.sort(order, function(a: any, b: any): boolean
				local fa = read.fields ~= nil and read.fields[a.j] ~= nil and read.fields[a.j].fold == nil
				local fb = read.fields ~= nil and read.fields[b.j] ~= nil and read.fields[b.j].fold == nil
				if fa ~= fb then
					return fa
				end
				return a.j < b.j
			end)
		end
		local settled = progress.settled or {}
		progress.settled = settled
		for _, want in order do
			local have = if read.fields ~= nil then read.fields[want.j] else nil
			if have == nil or (have.kind == "text") ~= (want.kind == "text") then
				return {}, "refused", "the form changed"
			end
			local opened = out.open
			field_steps(have, want, out, settled[want.j] == true)
			-- Once an open field settles, a later fold can confirm its text,
			-- notes or picks that the folded summary does not show in full.
			if read.card and have.fold == nil and out.open == opened then
				settled[want.j] = true
			end
		end
		local events: { Event } = table.clone(out.edits)
		table.move(out.picks, 1, #out.picks, #events + 1, events)
		if out.open ~= nil then
			table.insert(events, out.open)
		end
		if #events > 0 then
			return events, "wait", nil
		end
		progress.done[at] = true
	end
	-- The next tab with the card's answers that omp does not show yet.
	for t = 1, math.max(#tabs, 1) do
		local waits = false
		for _, want in target.fields do
			if type(want) == "table" and want.t == t then
				waits = true
			end
		end
		if waits and not progress.done[t] then
			local item = read.tab_ids[t]
			if read.tabs_id == nil or item == nil then
				return {}, "refused", "the form changed"
			end
			return { { ev = "select", id = read.tabs_id, item = item } }, "wait", nil
		end
	end
	local submit = action(read, "submit")
	if submit ~= nil then
		progress.submitted = true
		return { submit }, "wait", nil
	end
	-- Submit is on the last tab and the Review: the Review.
	local review = read.tab_ids[#read.tab_ids]
	if read.tabs_id == nil or review == nil then
		return {}, "refused", "the form has no Submit"
	end
	return { { ev = "select", id = read.tabs_id, item = review } }, "wait", nil
end

-- What an answer can change in the dialog of `read`, as one string: the
-- step, the question, the open tab, omp's field and note, its notice, and
-- each option's pick, note and answer of your own. Every answer the card
-- sends changes one of them (a pick moves on or closes the dialog, a check
-- toggles, a note or Other opens omp's field, Show, Back, a tab and Submit
-- move the step or tab), so a dialog with the same signature some seconds
-- later did not take it (lib/actions.luau `check_answers`).
function Ask.signature(read: Read): string
	local parts: { string } = {
		read.step,
		read.question,
		tostring(read.active),
		read.text or "",
		read.note_for or "",
		read.notice or "",
		read.field or "",
	}
	for _, item in read.items do
		table.insert(parts, item.id .. (if item.picked then "+" else "-") .. (item.note or "") .. "|" .. (item.detail or ""))
	end
	-- A deck's card on top and whether it is done.
	if read.deck ~= nil then
		table.insert(parts, string.format("deck %d/%d%s", read.deck.at, read.deck.of, if read.deck.done then " done" else ""))
	end
	-- A form's shown fields: each one's picks, value, live text and error.
	for _, field in read.fields or {} do
		table.insert(parts, field.label .. "=" .. (field.value or "") .. "|" .. (field.text or "") .. "|" .. (field.error or ""))
		for _, item in field.items do
			table.insert(parts, item.id .. (if item.picked then "+" else "-"))
		end
	end
	return table.concat(parts, "\n")
end

-- The events that answer the dialog of `read` as the card asked, or nil and
-- why not. The payload names the question and step the card showed, and one
-- of:
--   pick = n       option n of a single-select question: it answers it
--   pick = "other" opens omp's own field for an answer of your own
--   note = n       opens omp's field for a note on option n (keys, see above)
--   picks = { n }  the options a multi-select question should have checked
--                  (`count`: how many options the card showed): the checks
--                  that differ are toggled, then its button (Next, Submit)
--   text           the answer of your own or the note, into omp's open
--                  field, then sent
--   submit = true  the review's Submit
--   show = true    a hidden dialog back into view
--   back = true    omp's own field closed, back to the options
--   tab = -1 | 1   the previous or next question's tab (the Review last)
-- `label` names the option a pick or a note saw; a different label refuses.
-- A form's question step takes no answer here: the card holds a form's
-- answers and sends them at Submit (`Ask.converge`).
-- A swipe deck (`read_deck`) takes, besides `cancel` and `submit` (the
-- verdicts so far, at any card):
--   verdict = "yes" | "no" | "skip"   on the card on top; `pick = n` is the
--                  same (its three options: yes, no, skip)
--   undo = true    takes the last verdict back
-- `at` names the card the card showed on top, `ask` the id of omp's card it
-- was drawn from (a new ask has another); either one changed refuses.
local function deck_plan(read: Read, payload: any): ({ Event }?, string?)
	local deck = read.deck :: C.Deck
	if payload.ask ~= nil and read.root ~= nil and payload.ask ~= tostring(read.root.id) then
		return nil, "the question changed"
	end
	if payload.cancel == true then
		local cancel = action(read, "cancel")
		return if cancel ~= nil then { cancel } else nil, if cancel == nil then "the deck cannot be cancelled now" else nil
	end
	if payload.at ~= nil and payload.at ~= deck.at then
		return nil, "the deck moved on"
	end
	if payload.submit == true then
		local submit = action(read, "submit")
		return if submit ~= nil then { submit } else nil, if submit == nil then "nothing to submit" else nil
	end
	if payload.undo == true then
		local undo = action(read, "undo")
		if undo == nil or (deck.at <= 1 and not deck.done) then
			return nil, "nothing to undo yet"
		end
		return { undo }, nil
	end
	local verdict = payload.verdict
	if type(payload.pick) == "number" then
		local item = option(read, payload.pick)
		if item == nil or (payload.label ~= nil and simul.clip(item.label, LIMIT.option) ~= payload.label) then
			return nil, "the options changed"
		end
		verdict = item.id
	end
	if verdict ~= "yes" and verdict ~= "no" and verdict ~= "skip" then
		return nil, "nothing to answer"
	end
	if deck.done then
		return nil, "every card is decided"
	end
	-- On the card's own node, as a swipe sends it: omp takes it only while
	-- that card is on top (swipe-model.ts `action`), so a verdict that
	-- crossed another one changes nothing and the check says so.
	local sent: Event? = if deck.card ~= nil then { ev = "action", id = deck.card, act = verdict } else action(read, verdict)
	if sent == nil then
		return nil, "the deck has no " .. verdict
	end
	return { sent :: Event }, nil
end

function Ask.plan(read: Read, payload: any): ({ Event }?, string?)
	if type(payload) ~= "table" then
		return nil, "nothing to answer"
	end
	if not Ask.same(read, payload.question, payload.step) then
		return nil, "the question changed"
	end
	if read.deck ~= nil then
		return deck_plan(read, payload)
	elseif payload.ask ~= nil then
		-- An answer drawn for a deck that the pane no longer shows.
		return nil, "the question changed"
	end
	local step = read.step
	local field_open = step == "custom" or step == "note"
	if payload.cancel == true then
		-- The drawer's Cancel, as omp's own: the agent hears that the user
		-- cancelled the question.
		local cancel = action(read, "cancel")
		if cancel == nil or field_open then
			return nil, "the question cannot be cancelled now"
		end
		return { cancel }, nil
	end
	if type(payload.tab_to) == "number" then
		-- A tab of the drawer by its place (the Review last), so omp draws the
		-- tab the card shows.
		local item = read.tab_ids[payload.tab_to]
		if field_open or read.tabs_id == nil or item == nil then
			return nil, "no such question"
		end
		return { { ev = "select", id = read.tabs_id, item = item } }, nil
	end
	if payload.show == true then
		local show = if step == "hidden" then action(read, "show") else nil
		if show == nil then
			return nil, "the question is not hidden"
		end
		return { show }, nil
	end
	if step == "hidden" then
		return nil, "the question is hidden in its pane"
	end
	if payload.back == true then
		local back = if field_open then action(read, "cancel") else nil
		if back == nil then
			return nil, "omp's own field is not open"
		end
		return { back }, nil
	end
	if type(payload.tab) == "number" then
		-- The previous or next question (`tab` -1 or 1), as omp's ← → (a
		-- form's ⇧⇥ ⇥) move: a select on its tabs, the Review last.
		if field_open or read.tabs_id == nil or #read.tab_ids < 2 then
			return nil, "no other question"
		end
		local at = if step == "review" then #read.tab_ids else read.active
		if at == nil then
			return nil, "no other question"
		end
		local to = at + (if payload.tab < 0 then -1 else 1)
		local item = read.tab_ids[to]
		if item == nil then
			return nil, "no other question"
		end
		return { { ev = "select", id = read.tabs_id, item = item } }, nil
	end
	if read.form and step == "question" then
		return nil, "the card sends a form's answers at Submit"
	end
	if type(payload.text) == "string" then
		if not field_open or read.field == nil then
			return nil, "omp's own field is not open"
		end
		if string.find(payload.text, "%S") == nil then
			return nil, "nothing to send"
		end
		-- A form's note saves with Save (`save-note`), a plain ask's field with Submit.
		local submit = action(read, "submit") or action(read, "save-note")
		if submit == nil then
			return nil, "omp's field has no submit"
		end
		local len = Ask.utf16_len(read.text or "")
		return {
			{ ev = "edit", id = read.field, from = 0, to = len, text = payload.text, cursor = Ask.utf16_len(payload.text), len = len },
			submit,
		}, nil
	end
	if payload.submit == true then
		local submit = if step == "review" then action(read, "submit") else nil
		if submit == nil then
			return nil, "nothing to submit"
		end
		return { submit }, nil
	end
	if step ~= "question" or read.list == nil then
		return nil, "omp's own field is open"
	end
	if type(payload.note) == "number" then
		local item = option(read, payload.note)
		if item == nil or simul.clip(item.label, LIMIT.option) ~= payload.label then
			return nil, "the options changed"
		end
		-- The Note button shows only while the dialog takes keys for its
		-- options (not while a typed prompt holds them).
		local keys = if read.buttons.note ~= nil then note_keys(read, item) else nil
		if keys == nil then
			return nil, "the question takes no note now"
		end
		return { keys }, nil
	end
	if type(payload.picks) == "table" then
		if not read.multi then
			return nil, "the question takes one answer"
		end
		local shown = math.min(option_count(read), LIMIT.options)
		if payload.count ~= shown then
			return nil, "the options changed"
		end
		local want: { [number]: boolean } = {}
		for _, n in payload.picks do
			if type(n) == "number" then
				want[n] = true
			end
		end
		local events: { Event } = {}
		for _, item in read.items do
			local n = item.n
			if item.kind == "option" and n ~= nil and n <= shown and (want[n] == true) ~= item.picked then
				table.insert(events, select(read, item))
			end
		end
		local submit = action(read, "submit")
		if submit == nil then
			return nil, "the question has no button"
		end
		table.insert(events, submit)
		return events, nil
	end
	local pick = payload.pick
	if pick == "other" then
		local item = other_item(read)
		if item == nil then
			return nil, "the question takes no answer of your own"
		end
		return { select(read, item) }, nil
	end
	if type(pick) == "number" then
		if read.multi then
			return nil, "check the answers, then send them"
		end
		local item = option(read, pick)
		if item == nil or simul.clip(item.label, LIMIT.option) ~= payload.label then
			return nil, "the options changed"
		end
		return { select(read, item) }, nil
	end
	return nil, "nothing to answer"
end

return Ask
