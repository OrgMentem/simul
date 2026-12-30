--!strict
-- omp's ask dialog, read from the agent's pane and answered from the roster.
-- Pure: window.luau reads the pane's dock, last transcript card, or layer,
-- publishes what `Ask.dialog` makes of the read, and sends the events
-- `Ask.plan` or `Ask.converge` returns (`cx.session:event`).
--
-- omp 19 draws the form as one card. Up to omp 19.8 the card is the last child
-- of `main` (tests/samples/cards.luau), and the window reads it alone. omp 19.9
-- (read from a real omp 19.9.0 on 2026-12-30, tests/samples/asks_19_9.luau)
-- draws it in the composer's slot of the dock, as it does an approval, in a col
-- role omp.dock.dialog. It has the same parts, but no head: the count of answers
-- (omp.ask.card.progress) is in the actions row. Its id is `dock/composer/ask/0`
-- for every ask, so `docked_ask` tells them apart. omp 19.9 also opens such a form
-- after a reply that ends with a question (its setting features.yieldToAsk),
-- with no `ask` call in the transcript.
--   col role omp.ask.card                up to 19.8 its id is new for each ask
--     col role omp.ask.card.body
--       col role omp.ask.intro > text role omp.ask.text|heading   context
--       one node per top-level fieldset, and per field outside them (`g<i>`):
--         omp.ask.open    the group that holds the open field: text role
--             omp.ask.legend, then its fields, one open and the rest folded
--         omp.ask.group   a fieldset of several fields, all folded
--         omp.ask.fold    one folded field (a fieldset of one, or a field)
--       col role omp.ask.field  the open field, motionKey q<i> (`i` its place
--           in the whole form, from 0): text role omp.ask.label (a required
--           field's " *" in an error span), list role omp.ask.options (key
--           f<i>) with items <list>/o<i> and <list>/other, the live input or
--           editor (a text field's, or Other's typed answer), and text role
--           omp.ask.error after a refused Submit. omp 19.7 draws Other's
--           editor as a child of <list>/other, and a saved note as the
--           option's whole detail (em spans, no "✎" mark).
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
-- value; select on an open field picks an option or opens Other's input.
-- Edit on the live input sets its text. A note shows as omp.ask.note
-- "Note for <label>", its editor, and Keep and Save (omp 19.0 to 19.6).
-- omp 19.7 draws the note's editor in the list instead, right after the
-- option's row: col <list>/note<o> > editor <list>/note<o>/input, role
-- omp.ask.note.editor, title "Note for <label>", `actions.outside`
-- "save-note". The card then has no actions row: omp saves on action
-- save-note from that editor (it checks the editor's id) and keeps the old
-- note on action cancel.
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
-- omp 19.8 (probed with 19.8.11 in Tern 1.0.3 on 2026-12-23) draws both in
-- the dock, with or without a timeout:
--   omp.overlay.hook-select   col role omp.hook-select.head > texts role
--       omp.hook-select.title (the first line) and omp.hook-select.detail
--       (the rest), then the list as before.
--   omp.overlay.hook-confirm  (`ctx.ui.confirm`) the same head, and no list:
--       row role omp.actions of buttons, `actions.click` "pick:<i>", drawn
--       from the last option to the first. That action answers it.
--   A select with `selectionMarker` puts omp's radio or checkbox mark before
--       the label, in a span of its own (19.8.12: "accent icon", "dim icon",
--       "success icon"); the radio only follows the pane's cursor.
-- Its prompt for a pasted secret is a hook-select with a row role
-- omp.hook-select.field: it takes a typed name, so the card does not read it.
--
-- omp's approval of a tool call (approval mode; omp 19.8.12, Tern 1.0.3;
-- recorded from a real omp on 2026-12-24, tests/samples/approvals.luau), in the
-- composer's slot: col role omp.approval >
--   col omp.approval.term > row omp.approval.bar (text omp.approval.title, the
--       tool's name; button "expand" while omp shows only a summary, "Show
--       less" after it), text omp.approval.notes ("# Origin: …", "# Reason: …"),
--       and col omp.approval.details: a bash call is a `shell` node, whose
--       `presentation.rows` are omp's Pseudo view of the command (a segment's
--       `expanded` is the source its badge stands for, shown after it), then a text
--       omp.approval.segment per checked part; another tool a text per line.
--   list omp.approval.choices of items: "remember" (a toggle, its box in a span
--       of its own, "accent" when on), "grant<i>" and "session". select answers.
--   row omp.actions > buttons "deny" and "approve", each its own action.
-- omp drops an approval in the dialog's first 500 ms. The card shows what the
-- pane shows, which can be omp's own summary until Show all; when it cannot
-- show all of that, it offers no approval.
--
-- omp's console (omp 19.7.0, Tern 0.9.58; probed from a plugin with a real
-- omp on 2026-12-16; tests/samples/consoles.luau): a bash call with
-- `pty: true` runs its program in a console. While the program waits for
-- input (no output for 2 s, the cursor after text) omp reports itself
-- blocked, "Console: <command>", and Tern lists the agent as waiting for
-- input. The console is in one of two shapes:
--   shown (omp's start)  in the `layer` region, an overlay role
--       omp.overlay.console (head "Console") > col: a row `head` (text: the
--       command; text: "[running]"), ansi `screen` (`text`: the terminal's
--       rows, ANSI codes and blank rows at the end included), and while the
--       program runs a row role omp.actions `footer` with buttons
--       `minimize` and `kill` (`actions.click` "minimize", "kill"). Keys
--       typed into the pane (`cx:run`) go to the program: "overwrite" then
--       "\r" answered a `read`. action kill on the button kills it.
--       omp 19.8.11 names the parts: the command's text is head/command, role
--       omp.console.command, and the buttons are in head/actions, no footer.
--   minimized (Minimize)  in the dock, a row role omp.hud.job under col
--       role omp.hud.jobs, id …/console:<console id>, `actions.click`
--       "console.show=<console id>", its menu also "console.kill=<id>";
--       text role omp.hud.job.name the command, cut (`title` holds it
--       whole). Keys then go to omp's composer, not the program.
-- Keys typed into the pane go to whatever omp has in focus when they
-- arrive, and the console can close or minimize after a read, so an answer
-- typed as keys could reach omp's composer as a prompt (review,
-- 2026-12-16). The card types nothing. An omp whose shown console names
-- its id in its col's `ref` ("console-3") takes the answer as one action
-- on that col, act "input=<id>" with the text and "\r" as its `value`
-- (omp's PtyConsole): omp drops an event for a node that is gone, and only
-- a running console of that id takes the act, so the text never reaches
-- the composer or a dialog. Without `ref` the card shows the console only.
-- Show goes as an action on the job row of the console the card showed
-- (its `job` id).

local C = require("./contracts")
local simul = require("./simul")
local Progress = require("./progress")
local OmpWords = require("./omp_words")

local Ask = {}

local LIMIT = C.LIMIT

-- Node budget for one surface read.
Ask.MAX_NODES = 600

export type Item = {
	id: string,
	kind: "option" | "other",
	n: number?, -- an option's number (1-based)
	label: string,
	picked: boolean,
	disabled: boolean?,
	recommended: boolean,
	detail: string?, -- the description, or the answer of your own given
	note: string?, -- the question's note, on this row
	-- The action that picks it: omp 19's pill ("pick:<i>:<o>") or a confirm's
	-- button ("pick:<i>").
	act: string?,
	-- An option that changes the dialog and does not answer it.
	step: boolean?,
}

-- One field of an ask card: a choice or a text field. The open field has a
-- live editor for text or Other; a refused Submit can show a field error.
export type Field = {
	label: string,
	asks: string?, -- see C.FormField.asks
	kind: "choice" | "text",
	list: string?,
	items: { Item },
	multi: boolean,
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
	-- The card's own answers: see C.FormField.unseen.
	unseen: boolean?,
}

-- One read of an ask card, deck or selector, with the node ids an answer
-- needs. `buttons` and `labels` are by action. `note_for` names the option
-- with the open note editor. FormAnswers also uses this to draw local edits.
export type Read = {
	step: C.AskStep,
	question: string,
	about: string?, -- an ask card's: what tells it from another (`docked_ask`)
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
	-- omp 19.7's note editor: the field (from 0, as `edit:<f>`) and the option
	-- (from 1) it is for, from the editor's id.
	note_at: { f: number, n: number }?,
	-- The card's fields while its note editor is open.
	noted: { Field }?,
	form: boolean?,
	fields: { Field }?,
	-- omp 19's ask card: `fields` holds every field of the form, in order.
	card: boolean?,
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
	-- "card" (answered by select, or by a confirm button's own action).
	selector: ("picker" | "card")?,
	-- omp's console (`read_console`, `Ask.read_minimized`).
	console: Console?,
	-- omp's approval of a tool call (`read_approval`): a fingerprint of all of
	-- it, which an answer must name.
	key: string?,
}

-- omp's console waiting for input (see the header). `screen`: its last
-- rows as plain text, the prompt last (nil while minimized). A minimized
-- console's `job` (omp's console id), the job row `node` and its `show` act.
export type Console = {
	command: string,
	screen: string?,
	job: string?,
	node: string?,
	show: string?,
	-- A shown console that takes `input=<id>` (see the header): its id and
	-- the col that takes the act.
	input: string?,
	body: string?,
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
	if type(spans.t) == "string" then
		return spans.t
	end
	local parts: { string } = {}
	for _, span in spans do
		if type(span) == "table" and type(span.t) == "string" and (skip == nil or span.s ~= skip) then
			table.insert(parts, span.t)
		end
	end
	return table.concat(parts)
end

Ask.spans_text = spans_text

local function trim(text: string): string
	return string.match(text, "^%s*(.-)%s*$") or text
end

-- A label or a question as omp draws it: each run of spaces, of any kind that
-- JavaScript's `\s` knows, is one plain space.
local function drawn(text: string): string
	for _, space in { "\194\160", "\225\154\128", "\226\128[\128-\138\168\169\175]", "\226\129\159", "\227\128\128", "\239\187\191" } do
		text = string.gsub(text, space, " ")
	end
	return trim((string.gsub(text, "%s+", " ")))
end

-- The live dialog roots are an ask card, a selector or confirm card, or a
-- picker.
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

-- With `console`, omp's console overlay instead (see the header): looked
-- for only once no ask dialog is found, so it never hides one.
local function find_root(tree: any, budget: { n: number }, dock: boolean?, console: boolean?): any?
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
			local hit = if console then type(p) == "table" and p.role == "omp.overlay.console"
				else type(p) == "table" and (p.role == "omp.overlay.hook-select" or p.role == "omp.overlay.hook-confirm" or p.role == "omp.approval"
					or (not dock and (p.role == "omp.ask.card" or is_picker(node))))
			if hit then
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
	return { step = step, question = "", items = {}, multi = false, tabs = {}, answers = {}, buttons = {}, labels = {} }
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

-- A choice row's note: its detail after the dim note mark (OmpWords.note_mark,
-- omp 19.0 to 19.6), or its whole detail, which omp 19.7 draws for a note only.
local function option_note(spans: any): string?
	if type(spans) ~= "table" then
		return nil
	end
	local parts: { string } = {}
	for _, span in spans do
		if type(span) ~= "table" or type(span.t) ~= "string" then
			continue
		end
		if OmpWords.note_mark(span.t, span.s) then
			table.clear(parts)
		else
			table.insert(parts, span.t)
		end
	end
	local note = trim(table.concat(parts))
	return if note ~= "" then note else nil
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
		disabled = if p.disabled == true then true else nil,
		recommended = false,
		detail = if typed ~= "" then typed else nil,
		note = if n ~= nil then option_note(p.detail) else nil,
	}
end

-- An omp 19 pill's option: its number (1-based) from "pick:<i>:<o>", or
-- Other's typed answer from its text (OmpWords.other_typed).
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
		return { id = node.id, kind = "option", n = o + 1, label = label, picked = p.on == true, disabled = if p.disabled == true then true else nil, recommended = false, act = act }
	end
	local typed = OmpWords.other_typed(label)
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
	local before: string? = nil -- the text right above the next node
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
				made.asks = if made.label ~= "" then made.label else nil
			elseif kind == "list" and role == "omp.ask.options" then
				made.kind, made.list = "choice", str(kid.id)
				for _, row in children(kid) do
					local item = form_item(row)
					if item ~= nil then
						table.insert(made.items, item)
						made.multi = made.multi or row.p.role == "omp.ask.check"
					end
					-- omp 19.7: Other's editor in its row, a note's after the
					-- option's row (the header).
					if type(row) == "table" then
						for _, sub in children(row) do
							walk(sub)
						end
					end
				end
				return
			elseif role == "omp.ask.note.editor" then
				local id = str(kid.id)
				local label = OmpWords.note_for(str(p.title) or "")
				if id ~= nil and label ~= nil then
					noting, read.note_for = true, label
					read.field, read.text = id, str(p.text) or ""
					local f, o = string.match(id, "f(%d+)/note(%d+)/input$")
					if f ~= nil and o ~= nil then
						read.note_at = { f = tonumber(f) :: number, n = (tonumber(o) :: number) + 1 }
					end
					-- No buttons: Save and Keep are actions from the editor.
					read.buttons["save-note"], read.labels["save-note"] = id, "Save"
					read.buttons.cancel, read.labels.cancel = id, "Keep"
				end
			elseif role == "omp.ask.note" then
				local label = OmpWords.note_for(str(p.text) or trim(spans_text(p.spans)))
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
		-- omp's rule (its html-form/data.ts `fieldQuestions`).
		local lone = made.items[1]
		made.asks = made.asks or before or (if made.label ~= "" then made.label
			elseif lone ~= nil and (made.items[2] == nil or made.items[2].kind ~= "option") then lone.label else nil)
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
				made.asks = made.label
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
		add(q, made)
	end
	local function walk(node: any, legend: string?)
		if type(node) ~= "table" or budget.n <= 0 then
			return
		end
		budget.n -= 1
		local p = if type(node.p) == "table" then node.p else {}
		local role = str(p.role) or ""
		if role == "omp.ask.text" or role == "omp.ask.heading" then
			-- "▣" starts the text omp draws for a picture, which is no question.
			local text = trim(spans_text(p.spans))
			before = if text ~= "" and string.sub(text, 1, #"▣") ~= "▣" then text else nil
			return
		elseif role == "omp.ask.field" then
			open_field(node, legend)
			before = nil
			return
		end
		before = nil
		if role == "omp.ask.fold" then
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
		before = nil -- a list's last line is not the text above the field after it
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
	-- What stays the same while the form is open: its questions. A folded choice
	-- shows only some options, and not whether it takes one or many.
	local about: { string } = { tostring(count) }
	for _, field in fields do
		table.insert(about, simul.clip(drawn(field.asks or ""), LIMIT.question))
	end
	read.about = table.concat(about, "\n")
	if noting then
		if read.field == nil or read.buttons["save-note"] == nil then
			return nil
		end
		read.step, read.form, read.fields, read.noted = "note", nil, nil, fields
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
--           muted once decided, accent for the card on top, dim the rest.
--           omp 19.4.0 draws one such text with a span per card; omp 19.5.1
--           draws one text per card (ids <card>/body/pips/0/p0, p1, ... under
--           a col <card>/body/pips), each with one span, so read_deck takes
--           the spans of every pips text in order.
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
	local pips: { any } = {}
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
			if type(p.spans) == "table" then
				for _, span in p.spans do
					table.insert(pips, span)
				end
			end
		elseif node.k == "button" and role == "omp.btn" then
			button(read, node)
		end
		for _, kid in children(node) do
			scan(kid)
		end
	end
	scan(root)
	if deck == nil or #pips == 0 or read.buttons.submit == nil or read.buttons.cancel == nil then
		return nil
	end
	local of, decided = 0, 0
	for _, span in pips do
		if type(span) == "table" and span.t == OmpWords.DECK_PIP then
			of += 1
			if span.s == "success" or span.s == "error" or span.s == "muted" then
				decided += 1
			end
		end
	end
	read.about = "deck " .. of .. "\n" .. table.concat(intro, "\n")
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

-- A selector row's label without omp's radio or checkbox mark, and the mark's
-- style: "success" is a checked box.
local function unmarked(label: any): (any, string?)
	local first = if type(label) == "table" and #label > 1 then label[1] else nil
	local style = if type(first) == "table" and type(first.s) == "string" then string.match(first.s, "^(%l+) icon$") else nil
	if style ~= "accent" and style ~= "success" and style ~= "dim" then
		return label, nil
	end
	return table.move(label, 2, #label, 1, {}), style
end

-- Characters with no ink outside the ranges `Ask.visible` names: the soft
-- hyphen, the joiners and the blank letters.
local INVISIBLE: { [number]: boolean } = {
	[0x00AD] = true, [0x034F] = true, [0x115F] = true, [0x1160] = true, [0x17B4] = true, [0x17B5] = true,
	[0x180B] = true, [0x180C] = true, [0x180D] = true, [0x180E] = true, [0x180F] = true, [0x2800] = true, [0x3164] = true, [0xFFA0] = true,
}

-- `text` with each character that hides or reorders text written as its code:
-- controls, zero-width characters and direction marks.
function Ask.visible(text: string): string
	if string.find(text, "[^\t\n\32-\126]") == nil or utf8.len(text) == nil then
		return text
	end
	local made = string.gsub(text, utf8.charpattern, function(char: string): string?
		local code = utf8.codepoint(char)
		if (code < 0x20 and code ~= 0x0A and code ~= 0x09) or (code >= 0x7F and code < 0xA0) or code == 0x061C
			or (code >= 0x200B and code <= 0x200F) or (code >= 0x2028 and code <= 0x202E)
			or (code >= 0x2060 and code <= 0x206F) or code == 0xFEFF or (code >= 0xFFF0 and code <= 0xFFFB)
			or (code >= 0xE0000 and code <= 0xE0FFF) or INVISIBLE[code] then
			return string.format("‹U+%04X›", code)
		end
		return nil
	end)
	return made
end

local function row_text(row: any): string
	local parts: { string } = {}
	for _, seg in row.segments do
		if type(seg) == "table" and type(seg.text) == "string" then
			table.insert(parts, seg.text)
		end
	end
	return table.concat(parts)
end

-- omp's Pseudo view of a command as lines of text, or nil when a part of it
-- cannot be read.
local function shell_text(presentation: any): string?
	local rows = if type(presentation) == "table" then presentation.rows else nil
	if type(rows) ~= "table" or #rows == 0 then
		return nil
	end
	local lines: { string } = {}
	-- Whether the deeper rows after row `at` show every line of `source` (an
	-- inline script under its command), so its badge need not repeat it.
	local function shown_below(at: number, source: string): boolean
		local below: { [string]: boolean } = {}
		local depth = rows[at].depth or 0
		for i = at + 1, #rows do
			local row = rows[i]
			if type(row) ~= "table" or type(row.segments) ~= "table" or (row.depth or 0) <= depth then
				break
			end
			below[trim(row_text(row))] = true
		end
		-- The badge's source has its quotes, the rows do not.
		local inner = string.match(source, "^'(.*)'$") or string.match(source, '^"(.*)"$') or source
		for _, line in string.split(inner, "\n") do
			if trim(line) ~= "" and not below[trim(line)] then
				return false
			end
		end
		return next(below) ~= nil
	end
	for at, row in rows do
		if type(row) ~= "table" or type(row.segments) ~= "table" then
			return nil
		end
		local parts: { string } = {}
		for _, effect in (if type(row.effects) == "table" then row.effects else {}) :: { any } do
			if type(effect) == "table" and type(effect.glyph) == "string" then
				table.insert(parts, effect.glyph .. " ")
			end
		end
		for _, seg in row.segments do
			if type(seg) ~= "table" or type(seg.text) ~= "string" then
				return nil
			end
			table.insert(parts, seg.text)
			if type(seg.expanded) == "string" and seg.expanded ~= "" and not shown_below(at, seg.expanded) then
				table.insert(parts, " ‹" .. string.gsub(seg.expanded, "\n", " ⏎ ") .. "›")
			end
		end
		local line = string.gsub(table.concat(parts), "\r?\n$", "")
		table.insert(lines, string.rep("  ", if type(row.depth) == "number" then row.depth else 0) .. line)
	end
	return table.concat(lines, "\n")
end

-- A fingerprint of `text`: two hashes of 31 bits.
local function fingerprint(text: string): string
	local a, b = 5381, 52711
	for i = 1, #text do
		local byte = string.byte(text, i)
		a = (a * 33 + byte) % 2147483647
		b = (b * 131 + byte) % 2147483629
	end
	return string.format("%x-%x-%x", #text, a, b)
end

-- omp's approval of a tool call (see the header). Approve and Deny come first,
-- then what approves more than this call. Nil when a part of the call or a
-- button cannot be read.
local function read_approval(root: any): Read?
	if simul.cut({ main = root }) then
		return nil
	end
	local read = new_read("question")
	read.selector = "card"
	local title: string? = nil
	local lines: { string } = {}
	local buttons: { [string]: any } = {}
	local choices: { any } = {}
	local whole, details = true, false
	-- Only this layout is read: a part Simul does not know may matter.
	local function role(node: any): string?
		return if type(node) == "table" and type(node.p) == "table" then str(node.p.role) else nil
	end
	local function take_button(node: any): boolean
		local act = if type(node) == "table" and node.k == "button" and type(node.p) == "table" and type(node.p.actions) == "table" then str(node.p.actions.click) else nil
		if act == nil or type(node.id) ~= "string" then
			return false
		end
		buttons[act] = node
		return true
	end
	local function take_details(node: any)
		details = true
		for _, kid in children(node) do
			-- A bash call: "$", then the command.
			if role(kid) == "omp.approval.cmd" then
				local parts = children(kid)
				whole = whole and #parts == 2 and role(parts[1]) == "omp.approval.ps1"
				kid = parts[2]
			end
			local p = if type(kid) == "table" and type(kid.p) == "table" then kid.p else {}
			local text = if type(kid) ~= "table" then nil elseif kid.k == "shell" then shell_text(p.presentation) elseif kid.k == "text" then spans_text(p.spans or p.text) else nil
			whole = whole and text ~= nil
			table.insert(lines, text or "")
		end
	end
	for _, part in children(root) do
		local r = role(part)
		if r == "omp.approval.term" then
			for _, node in children(part) do
				local nr = role(node)
				if nr == "omp.approval.bar" then
					for _, kid in children(node) do
						local kr = role(kid)
						if kr == "omp.approval.title" then
							title = trim(spans_text(kid.p.spans or kid.p.text))
						elseif kr ~= "omp.approval.icon" and kr ~= "omp.approval.timer" then
							whole = take_button(kid) and whole
						end
					end
				elseif nr == "omp.approval.notes" then
					table.insert(lines, (string.gsub(string.gsub(spans_text(node.p.spans or node.p.text), "^# ", ""), "\n# ", "\n")))
				elseif nr == "omp.approval.code" then
					for _, kid in children(node) do
						if role(kid) == "omp.approval.details" then take_details(kid) else whole = false end
					end
				else
					whole = false
				end
			end
		elseif r == "omp.approval.choices" then
			read.list = str(part.id)
			choices = children(part)
		elseif r == "omp.actions" then
			for _, node in children(part) do
				if node.k == "button" then
					whole = take_button(node) and whole
				elseif node.k ~= "spacer" and node.k ~= "elapsed" and role(node) ~= "omp.approval.hint" then
					whole = false
				end
			end
		else
			whole = false
		end
	end
	local approve, deny = buttons.approve, buttons.deny
	if title == nil or title == "" or approve == nil or deny == nil or not details or not whole then
		return nil
	end
	local text = Ask.visible(table.concat(lines, "\n"))
	local fits = (utf8.len(text) or math.huge) <= LIMIT.approval
	title = Ask.visible(title)
	read.question = if string.find(title, "%s") == nil then "Allow " .. title .. "?" else title
	read.text = Progress.clip(text, LIMIT.approval)
	if not fits then
		read.notice = "Too long for the card to show it all"
	end
	local function add(id: any, label: any, act: string?, picked: boolean, step: boolean)
		local name = trim(Ask.visible(spans_text(label)))
		if type(id) == "string" and name ~= "" then
			table.insert(read.items, {
				id = id,
				kind = "option" :: "option" | "other",
				n = #read.items + 1,
				label = name,
				picked = picked,
				recommended = false,
				act = act,
				step = if step then true else nil,
			})
		end
	end
	if fits then
		add(approve.id, approve.p.text, "approve", false, false)
	end
	add(deny.id, deny.p.text, "deny", false, false)
	local expand = buttons.expand
	if expand ~= nil then
		add(expand.id, expand.p.text, "expand", false, true)
	end
	if fits and read.list ~= nil then
		for _, item in choices do
			local p = if type(item) == "table" then item.p else nil
			if type(p) == "table" and type(item.id) == "string" and p.disabled ~= true then
				local spans, mark = unmarked(p.label)
				add(item.id, spans, nil, mark == "accent", string.match(item.id, "/remember$") ~= nil)
			end
		end
	end
	local parts = { Ask.signature(read), text }
	for _, item in read.items do
		table.insert(parts, item.label)
	end
	read.key = fingerprint(table.concat(parts, "\1"))
	return read
end

-- omp's selector (see the header): one question, a row per option that is
-- not disabled, numbered in order; a pick answers it.
local function read_selector(root: any): Read?
	local p = root.p
	if p.role == "omp.approval" then
		return read_approval(root)
	end
	local read = new_read("question")
	local lines: { string } = {}
	local function line(spans: any)
		local text = trim(spans_text(spans))
		if text ~= "" then
			table.insert(lines, text)
		end
	end
	local function option(row: any, id: any, act: string?)
		-- omp disables a button with the reason, a text.
		if type(row) ~= "table" or (row.disabled ~= nil and row.disabled ~= false) or type(id) ~= "string" then
			return
		end
		local spans, mark = unmarked(row.label)
		local label = trim(spans_text(spans))
		if label == "" then
			return
		end
		local detail = trim(spans_text(row.detail))
		table.insert(read.items, {
			id = id,
			kind = "option" :: "option" | "other",
			n = #read.items + 1,
			label = label,
			picked = mark == "success",
			recommended = false,
			detail = if detail ~= "" then detail else nil,
			act = act,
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
		-- A read that left nodes out may lack an option, and must not look whole.
		if simul.cut({ main = root }) then
			return nil
		end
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
			if np.role == "omp.hook-select.field" then
				return nil
			elseif np.role == "omp.hook-select.head" then
				each(node, { n = Ask.MAX_NODES }, function(kid: any): boolean?
					local kp = kid.p
					if type(kp) == "table" and (kp.role == "omp.hook-select.title" or kp.role == "omp.hook-select.detail") then
						line(kp.spans or kp.text)
					end
					return nil
				end)
			elseif np.role == "omp.actions" and p.role == "omp.overlay.hook-confirm" then
				-- The buttons run from the last option to the first.
				local buttons = children(node)
				for i = #buttons, 1, -1 do
					local kid = buttons[i]
					local kp = if type(kid) == "table" then kid.p else nil
					local act = if type(kp) == "table" and type(kp.actions) == "table" then str(kp.actions.click) else nil
					if act ~= nil and string.match(act, "^pick:%d+$") ~= nil then
						option({ label = kp.text, disabled = kp.disabled }, kid.id, act)
					end
				end
			elseif head_row and node.id == p.head then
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
	if #read.items == 0 or read.question == "" or (read.list == nil and read.items[1].act == nil) then
		return nil
	end
	return read
end

-- omp's ask card, a swipe deck or a form.
local function read_ask(root: any): Read?
	return read_deck(root, { n = Ask.MAX_NODES }) or read_card(root, { n = Ask.MAX_NODES })
end

-- The ask card in a read of the dock (omp 19.9), readable or not.
local function dock_card(tree: any): any?
	local root = find_root(tree, { n = Ask.MAX_NODES })
	return if root ~= nil and type(root.p) == "table" and root.p.role == "omp.ask.card" then root else nil
end

-- A terminal's rows as plain text: ANSI codes and carriage returns go,
-- trailing spaces and blank rows at the end go, and the last
-- LIMIT.console_lines rows stay, each cut at LIMIT.console_line.
function Ask.screen_text(text: string): string
	local plain = string.gsub(text, "\27%][^\7\27]*\7", "")
	plain = string.gsub(plain, "\27%][^\7\27]*\27\\", "")
	plain = string.gsub(plain, "\27%[[0-?]*[ -/]*[@-~]", "")
	plain = string.gsub(plain, "\27[@-_]", "")
	plain = string.gsub(plain, "[\r\7]", "")
	local rows: { string } = {}
	for row in string.gmatch(plain .. "\n", "([^\n]*)\n") do
		table.insert(rows, (string.gsub(row, "%s+$", "")))
	end
	while #rows > 0 and rows[#rows] == "" do
		table.remove(rows)
	end
	local first = math.max(1, #rows - LIMIT.console_lines + 1)
	local kept: { string } = {}
	for i = first, #rows do
		table.insert(kept, Progress.clip(rows[i], LIMIT.console_line))
	end
	return table.concat(kept, "\n")
end

local function console_read(console: Console): Read
	local read = new_read("console")
	read.question = "Console: " .. console.command
	read.text = console.screen
	read.console = console
	return read
end

-- omp's shown console (see the header), while its program runs: nil once
-- it finished (no Force kill).
local function read_console(root: any): Read?
	local command: string? = nil
	local screen: string? = nil
	local kill: string? = nil
	local input: string?, body: string? = nil, nil
	each(root, { n = Ask.MAX_NODES }, function(node: any): boolean?
		local p = node.p
		if type(p) ~= "table" or type(node.id) ~= "string" then
			return nil
		end
		if input == nil and node.k == "col" and type(p.ref) == "string" and string.match(p.ref, "^console%-%d+$") ~= nil then
			input, body = p.ref, node.id
		elseif command == nil and node.k == "text" and (p.role == "omp.console.command" or string.match(node.id, "/head/0$") ~= nil) then
			command = trim(spans_text(p.spans or p.text))
		elseif screen == nil and node.k == "ansi" then
			screen = Ask.screen_text(str(p.text) or "")
		elseif node.k == "button" and type(p.actions) == "table" and p.actions.click == "kill" then
			kill = node.id
		end
		return nil
	end)
	if command == nil or command == "" or kill == nil then
		return nil
	end
	return console_read({ command = command, screen = if screen ~= nil and screen ~= "" then screen else nil, input = input, body = body })
end

-- omp's minimized console in a read of the pane's dock (see the header): the
-- first running job row whose click shows a console. Nil when there is none.
function Ask.read_minimized(tree: any): Read?
	if type(tree) ~= "table" or type(tree.main) ~= "table" then
		return nil
	end
	local found: Read? = nil
	each(tree.main, { n = Ask.MAX_NODES }, function(node: any): boolean?
		local p = node.p
		if type(p) ~= "table" or p.role ~= "omp.hud.job" or type(node.id) ~= "string" or type(p.actions) ~= "table" then
			return nil
		end
		local show = str(p.actions.click)
		local id = if show ~= nil then string.match(show, "^console%.show=(.+)$") else nil
		if id == nil or (p.status ~= nil and p.status ~= "running") then
			return nil
		end
		local command = ""
		for _, kid in children(node) do
			local kp = if type(kid) == "table" then kid.p else nil
			if type(kp) == "table" and kp.role == "omp.hud.job.name" then
				command = trim(str(kp.title) or spans_text(kp.spans or kp.text))
			end
		end
		if command == "" then
			return nil
		end
		found = console_read({ command = command, job = id, node = node.id, show = show })
		return true
	end)
	if found ~= nil then
		found.sf = Ask.surface_id(tree)
	end
	return found
end

-- The open ask dialog in a surface read (`cx.session:surface`'s answer, or one
-- node of it); nil when there is none.
function Ask.read(tree: any): Read?
	local budget = { n = Ask.MAX_NODES }
	local root = find_root(tree, budget)
	local console = false
	if root == nil then
		root, console = find_root(tree, { n = Ask.MAX_NODES }, false, true), true
	end
	if root == nil then
		return nil
	end
	local read = if console then read_console(root)
		elseif root.p.role == "omp.ask.card" then read_ask(root)
		else read_selector(root)
	if read ~= nil then
		read.root = root
		read.sf = Ask.surface_id(tree)
	end
	return read
end

-- The dialog in the dock (see the header): a selector or an approval, else omp
-- 19.9's ask card. A read that left out a part of the card may lack a field.
function Ask.read_dock(tree: any): Read?
	local root = find_root(tree, { n = Ask.MAX_NODES }, true)
	local read: Read? = nil
	if root ~= nil then
		read = read_selector(root)
	else
		root = dock_card(tree)
		read = if root ~= nil and not simul.cut({ main = root }) then read_ask(root) else nil
	end
	if read ~= nil then
		read.root, read.sf = root, Ask.surface_id(tree)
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

-- The top of a pane's transcript, or nil when the read failed or is cut.
-- It takes as many nodes as Tern gives: a budget cuts `main`'s children from
-- the end, where the open ask is, and a long session holds more than MAX_NODES
-- of them (649 in one, 2026-11-25).
local MAIN_TOP = { root = "main", depth = 1, nodes = 5000 }
local function transcript_top(surface: (opts: { [string]: any }) -> any): any?
	local ok, top = pcall(surface, MAIN_TOP)
	if not ok or type(top) ~= "table" or type(top.main) ~= "table"
		or (type(top.main.more) == "number" and top.main.more > 0) then
		return nil
	end
	return top
end

-- What asks in a pane now, from its transcript: `@call/` and the call id of the
-- first `ask` that runs (the slot shows one form at a time), else `@reply/` and
-- the newest reply (a form omp made of its question, or an extension's). While
-- an `eval` cell runs, the card can be that cell's: `@cell/` and the first one's
-- call id, which stays when omp moves the cell to the background and the agent
-- goes on (its newest reply does not). An `ask` waits for the calls before it in
-- its batch, so it owns the card unless a cell runs before it, not in the
-- background. Nil when the transcript did not read.
local function asker(surface: (opts: { [string]: any }) -> any): string?
	local top = transcript_top(surface)
	if top == nil then
		return nil
	end
	local reply = ""
	local cell: string?, holds = nil, false
	for _, node in children(top.main) do
		local p = if type(node) == "table" and type(node.p) == "table" then node.p else {}
		if p.role == "omp.tool.ask" and p.status == "running" then
			if not holds then
				return if str(p.key) ~= nil then "@call/" .. p.key else "@row/" .. (str(node.id) or "")
			end
			break
		elseif p.role == "omp.tool.eval" and p.status == "running" and str(p.key) ~= nil then
			local behind = false
			for _, badge in if type(p.badges) == "table" then p.badges else {} do
				behind = behind or (type(badge) == "table" and badge.text == OmpWords.BACKGROUND)
			end
			cell = cell or p.key
			holds = holds or not behind
		elseif p.role == "omp.assistant" then
			reply = str(node.id) or ""
		end
	end
	return if cell ~= nil then "@cell/" .. cell else "@reply/" .. reply
end

-- The ask card in the dock (`opts`: the read that holds it), with a root id of
-- its own. omp 19.9 gives every ask there the same node id, and an answer or a
-- Cancel drawn for one ask must not reach the next. The id takes what asks
-- (`asker`), read before and after the card: only one that is the same both
-- times asked this card. An extension can ask twice after one reply, and a cell
-- while it runs, so those ids also take the card's questions; two asks in a row
-- with equal questions have nothing that tells them apart. lib/transcript.luau `ask_form` reads which of them it is. The
-- events name the read's own nodes, never this id. A card that cannot be named
-- is a failed read, as in `Ask.read_card`.
local function docked_ask(surface: (opts: { [string]: any }) -> any, opts: { [string]: any }): (Read?, boolean?)
	local by = asker(surface)
	local ok, tree = pcall(surface, opts)
	local read = if ok then Ask.read_dock(tree) else nil
	if by == nil or read == nil or by ~= asker(surface) then
		return nil, true
	elseif read.selector ~= nil then
		return read, nil
	end
	local root = table.clone(read.root)
	root.id = tostring(root.id) .. by .. (if Ask.shared(by) then "#" .. fingerprint(read.about or "") else "")
	read.root = root
	return read, nil
end

-- omp 19.0 to 19.8's open ask card in a pane, through `surface` (the window's
-- `cx.session:surface` for that pane): one shallow read of `main` to find it,
-- then a read of the card alone. A second result of true means the read
-- failed: only a readable transcript without the card proves it went away.
function Ask.read_card(surface: (opts: { [string]: any }) -> any): (Read?, boolean?)
	local top = transcript_top(surface)
	if top == nil then
		return nil, true
	end
	local id = Ask.card_id(top)
	if id == nil then
		return nil, nil
	end
	local got, tree = pcall(surface, { root = id, nodes = Ask.MAX_NODES })
	local read = if got then Ask.read(tree) else nil
	return read, read == nil
end

-- omp's selector without a timeout, in the pane's `layer` region (see the
-- header), through `surface` as for `Ask.read_card`. Nil when there is none;
-- a true second result when a failed read could have hidden it.
local LAYER = { root = "layer", nodes = Ask.MAX_NODES }
function Ask.read_layer(surface: (opts: { [string]: any }) -> any): (Read?, boolean?)
	local ok, tree = pcall(surface, LAYER)
	if not ok then return nil, true end
	if type(tree) ~= "table" then return nil, nil end
	local read = Ask.read(tree)
	return read, if read == nil and simul.cut(tree) then true else nil
end

-- The composer's slot of the dock, which holds omp's selector while one is
-- open (25 nodes, omp 19.8.12), its approval of a tool call, which has a
-- node for each line of the call, and from omp 19.9 its ask card. The whole
-- dock is no safe read for it: omp draws its subagent tray first, and 42
-- subagents fill MAX_NODES (lib/simul.luau `COMPOSER_READ`).
Ask.SLOT_READ = { as = "table", root = "dock/composer", nodes = simul.DOCK_NODES } :: { [string]: any }
Ask.DOCK_READ = { as = "table", root = "dock", nodes = Ask.MAX_NODES } :: { [string]: any }

-- The dialog a pane shows, through `surface` as for `Ask.read_card`: a selector
-- or an ask card in the composer's slot, an older omp's ask card in the
-- transcript, its untimed selector or omp's console in the layer, and last a
-- console omp minimized into the dock's jobs row. `tree`: a SLOT_READ or
-- DOCK_READ the caller already has (`docked_ask` reads a card in it again). A failed
-- card read is passed on, also with a dialog found after it: that one does not
-- prove the card went away. Nor does a slot whose read raised or was cut, or
-- that holds a card Simul cannot read. A missing region (the layer, for example)
-- is normal even on a readable surface.
function Ask.read_pane(surface: (opts: { [string]: any }) -> any, tree: any?): (Read?, boolean?)
	local lost = false -- a read of the dock or its slot raised
	local function get(opts: { [string]: any }): any
		local ok, got = pcall(surface, opts)
		lost = lost or not ok
		return if ok then got else nil
	end
	if tree == nil then
		tree = get(Ask.SLOT_READ)
	end
	local docked = Ask.read_dock(tree)
	if docked ~= nil then
		if docked.selector ~= nil then
			return docked, nil
		end
		return docked_ask(surface, if tree.main ~= nil and tree.main.id == "dock" then Ask.DOCK_READ else Ask.SLOT_READ)
	end
	local card, failed = Ask.read_card(surface)
	if card ~= nil then
		return card, nil
	end
	if lost or simul.cut(tree) or dock_card(tree) ~= nil then
		failed = true
	end
	local read, layer_failed = Ask.read_layer(surface)
	-- An unreadable layer cannot prove that a selector closed.
	if layer_failed then failed = true end
	if read ~= nil then
		return read, failed
	end
	local main = if type(tree) == "table" then tree.main else nil
	local dock = if type(main) == "table" and main.id == "dock" then tree else get(Ask.DOCK_READ)
	docked = Ask.read_dock(dock)
	if docked ~= nil and docked.selector == nil then
		return docked_ask(surface, Ask.DOCK_READ)
	end
	-- Without the slot, the dock is the only proof. Its tray can cut it beside a
	-- slot read whole, which proves enough.
	if type(tree) ~= "table" and (lost or simul.cut(dock) or dock_card(dock) ~= nil) then
		failed = true
	end
	return docked or Ask.read_minimized(dock), failed
end

-- Copy the card's nodes for lib/v_drawer.luau. Past TREE_NODES, the list
-- keeps only the dialog data and draws its own rows.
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

-- What a form field's card says of the options it leaves out; nil with none.
function Ask.more_line(field: C.FormField): string?
	local more = field.more
	local unseen = if field.unseen then "More may be ticked in its pane" else nil
	if more == nil then
		return unseen
	end
	local line = string.format("%d more option%s in its pane", more, if more == 1 then "" else "s")
	local held = if field.beyond ~= nil then #field.beyond else 0
	if held > 0 then
		line = string.format("%s, %d %s", line, held, if field.kind == "many" then "ticked" else "picked")
	end
	return if unseen ~= nil then line .. " · " .. unseen else line
end

-- Each ask card gets a new root id, even for an identical question (`docked_ask`).
function Ask.root_id(read: Read): string?
	local id = if type(read.root) == "table" then read.root.id else nil
	return if type(id) == "string" and id ~= "" then id else nil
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
		bare = if read.selector ~= nil or read.console ~= nil then true else nil,
	}
	if read.key ~= nil then
		live.key, live.screen, live.notice = read.key, read.text, read.notice
		local steps: { boolean } = {}
		for i = 1, #options do
			steps[i] = read.items[i].step == true
		end
		live.steps = steps
	end
	local console = read.console
	if console ~= nil then
		live.screen = console.screen
		live.job = console.job
		live.input = console.input
	end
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
					asks = if field.asks ~= nil and field.asks ~= field.label then simul.clip(field.asks, LIMIT.question) else nil,
					kind = if field.kind == "text" then "text" elseif field.multi then "many" else "one",
					options = {},
					picked = {},
					other = false,
					open = field.editor ~= nil,
					error = if field.error ~= nil then simul.clip(field.error, LIMIT.option) else nil,
					folded = if field.fold ~= nil then true else nil,
					partial = field.partial,
				}
				local ticked = 0
				if field.kind == "text" then
					-- A textarea's lines stay: the card's field shows them.
					shown.value = Progress.clip(field.value or "", LIMIT.question)
				end
				for _, item in field.items do
					if item.picked then
						ticked += 1
					end
					if item.kind == "other" then
						shown.other = true
						shown.other_on = if item.picked then true else nil
						-- While its input is open, what is typed there.
						local typed = if field.editor ~= nil then field.text else item.detail
						shown.own = if typed ~= nil and typed ~= "" then Progress.clip(typed, LIMIT.question) else nil
					elseif item.n ~= nil and item.n > LIMIT.field_options then
						shown.more = (shown.more or 0) + 1
						if item.picked then
							shown.beyond = shown.beyond or {}
							table.insert(shown.beyond :: { number }, item.n)
						end
					elseif #shown.options < LIMIT.field_options then
						table.insert(shown.options, simul.clip(item.label, LIMIT.option))
						table.insert(shown.picked, item.picked)
						if item.disabled then
							C.disable_option(shown, item.n or #shown.options)
						end
						if field.fold ~= nil and item.n ~= nil then
							shown.at = shown.at or {}
							table.insert(shown.at :: { number }, item.n)
						end
						if item.note ~= nil then
							shown.notes = shown.notes or {};
							(shown.notes :: { [string]: string })[tostring(#shown.options)] = simul.clip(item.note, LIMIT.question)
						end
					end
				end
				shown.unseen = if field.unseen or (field.partial and ticked >= LIMIT.pills) then true else nil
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
	elseif read.step == "note" then
		live.text = simul.clip(read.text or "", LIMIT.question)
		if read.note_for ~= nil then
			live.note_for = simul.clip(read.note_for, LIMIT.option)
		end
	end
	-- The roster redraws the ask card. A selector and a console use the
	-- roster's own rows.
	local card = read.root ~= nil and read.selector == nil and console == nil
	local tree = if card then Ask.tree(read.root) else nil
	local ask = if card and tree == nil then Ask.root_id(read) else nil
	return { question = simul.clip(read.question, LIMIT.question), options = options, live = live, tree = tree, ask = ask }
end

-- The event that gives `text` to shown console `input` (see the header):
-- nil unless the read is that console and it takes input.
function Ask.console_input(read: Read, input: any, text: string): Event?
	local console = read.console
	if console == nil or console.input == nil or console.input ~= input or console.body == nil or text == "" then
		return nil
	end
	return { ev = "action", id = console.body, act = "input=" .. console.input, value = text }
end

-- The event that shows minimized console `job` again: nil unless the read is
-- that console, minimized.
function Ask.console_show(read: Read, job: any): Event?
	local console = read.console
	if console == nil or console.job == nil or console.job ~= job or console.node == nil or console.show == nil then
		return nil
	end
	return { ev = "action", id = console.node, act = console.show }
end

-- A form can open its note editor while an answer is in flight.
local FAMILY: { [string]: string } = { question = "q", note = "q", review = "r" }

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

local function select(read: Read, item: Item): Event
	if read.selector == "picker" then
		return { ev = "activate", id = read.list, item = item.id }
	elseif item.act ~= nil then
		return { ev = "action", id = item.id, act = item.act }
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

-- `text`'s edit into the editor `id` that holds `was` (TSP counts the
-- offsets in UTF-16 units).
local function edit(id: string, was: string, text: string): Event
	local len = Ask.utf16_len(was)
	return { ev = "edit", id = id, from = 0, to = len, text = text, cursor = Ask.utf16_len(text), len = len }
end

-- Submit goes once. `settled` tracks fields this answer saw open, so it
-- can trust a folded summary after it applies the full answer.
export type Progress = { submitted: boolean, settled: { [number]: boolean }? }

-- Whether an ask's id can stand for two forms: it says only which reply or cell
-- asked (`docked_ask`).
function Ask.shared(id: string?): boolean
	local by = string.match(id or "", "^[^@]*@(%a+)/")
	return by == "reply" or by == "cell"
end

-- Whether two questions are the same as omp draws them and as a card clips them.
function Ask.alike(a: string, b: string): boolean
	return simul.clip(drawn(a), LIMIT.question) == simul.clip(drawn(b), LIMIT.question)
end

-- Whether a folded text field (omp 19) shows `text`: its text collapsed, or
-- a password's mask (OmpWords.mask).
local function fold_shows(value: string, text: string): boolean
	if value == drawn(text) then
		return true
	end
	return value ~= "" and value == OmpWords.mask(text)
end

-- Whether a folded choice's Other pill (omp 19, see the header) shows `own`:
-- omp shows it with whitespace collapsed and cuts a long pill
-- (OmpWords.cut_head). A cut pill confirms only a field that was open once
-- (`settled`), since its start cannot tell two answers apart.
local function pill_shows(typed: string, own: string, settled: boolean): boolean
	-- Even an equal pill may have lost line breaks, or the user may have
	-- typed the literal ellipsis at its end. Check an explicit edit once.
	if not settled then return own == "" and typed == "" end
	local full = drawn(own)
	if typed == own or typed == full then
		return true
	end
	local head = OmpWords.cut_head(typed)
	return head ~= nil
		and (string.sub(own, 1, #head) == head or string.sub(full, 1, #head) == head)
end

-- The card's changed picks, by option number: true to tick, false to untick.
local function changed(want: any): { [number]: boolean }
	local out: { [number]: boolean } = {}
	for _, n in want.off or {} do
		out[n] = false
	end
	for _, n in want.picks or {} do
		out[n] = true
	end
	return out
end

-- Whether an option's text `shown` is not `label`. "…" stands for a cut end only
-- where one can be: omp cuts a `folded` field's pills, a card a text of
-- LIMIT.option characters.
local function unlike(shown: string, label: string, folded: boolean): boolean
	local a, b = drawn(shown), drawn(label)
	if a == b then
		return false
	end
	local short = if folded then OmpWords.cut_head(a) else nil
	if short ~= nil and string.sub(b, 1, #short) == short then
		return false
	end
	short = if (utf8.len(b) or 0) >= LIMIT.option then OmpWords.cut_head(b) else nil
	return short == nil or string.sub(a, 1, #short) ~= short
end

-- Whether `item` shows another label than the option that the card changed by
-- its number.
local function other_option(item: Item, on: { [number]: boolean }, want: any, folded: boolean): boolean
	local n = item.n
	local label: any = if n ~= nil and type(want.labels) == "table" then want.labels[n] else nil
	return type(label) == "string" and (on[n :: number] ~= nil or (want.notes ~= nil and want.notes[tostring(n)] ~= nil))
		and unlike(item.label, label, folded)
end

-- `shared`: the ask's id can stand for two forms (`Ask.shared`), so a change
-- needs its field open each time: that shows each option's whole label, and
-- whether the field takes one or many.
type FieldSteps = { edits: { Event }, picks: { Event }, open: Event?, blocked: boolean?, missing: boolean?, shared: boolean }

-- An option may have become disabled after the card queued Submit.
local function blocked(item: Item, on: { [number]: boolean }, want: any): boolean
	local n = item.n
	if n == nil then return false end
	return (on[n] ~= nil and on[n] ~= item.picked) or (want.notes ~= nil and want.notes[tostring(n)] ~= nil)
end

-- omp 19's folded choice (see the header): its pills pick and check without
-- opening it. A change they cannot show opens it: Other's text, a note, and
-- an option past the pills (`settled`: it was open once, so only what they
-- show counts).
local function fold_steps(have: Field, want: any, out: FieldSteps, settled: boolean)
	local pills: { [number]: Item } = {}
	local typed, ticked = "", 0
	local on = changed(want)
	for _, item in have.items do
		if item.disabled and blocked(item, on, want) then
			out.blocked = true
			return
		elseif out.shared and other_option(item, on, want, true) then
			out.missing = true
			return
		end
		if item.picked then
			ticked += 1
		end
		if item.kind == "other" then
			typed = item.detail or ""
		elseif item.n ~= nil then
			pills[item.n] = item
		end
	end
	-- A tick that the pills leave out (lib/form_answers.luau `read_pane`).
	local hidden = have.partial == true and ticked >= LIMIT.pills
	local own: string? = want.own
	local open = (out.shared and not settled) or (own ~= nil and (not pill_shows(typed, own, settled) or (own == "" and hidden and not settled)))
	for n, tick in on do
		local pill = pills[n]
		open = open or (if pill == nil then not settled and (tick or hidden) else out.shared and pill.picked ~= tick)
	end
	open = open or (not settled and type(want.notes) == "table" and next(want.notes) ~= nil)
	if open then
		if out.open == nil and have.fold ~= nil and have.open_act ~= nil then
			out.open = { ev = "action", id = have.fold, act = have.open_act }
		end
		return
	end
	for _, item in have.items do
		local tick = if item.n ~= nil then on[item.n] else nil
		if item.kind == "option" and item.act ~= nil and tick ~= nil and tick ~= item.picked then
			table.insert(out.picks, { ev = "action", id = item.id, act = item.act } :: Event)
		end
	end
end

-- Apply edits before picks, then open at most one field or note. Its editor
-- only exists after the opening event draws it. Only what the card changed
-- (`want`) is touched.
local function field_steps(have: Field, want: any, out: FieldSteps, settled: boolean)
	if want.kind == "text" then
		local text: any = want.text
		if type(text) ~= "string" then
			return
		end
		if have.fold ~= nil then
			-- A summary can confirm an edit only after this action applied
			-- it or read an equal full value in the open editor.
			if settled and fold_shows(have.value or "", text) then
				return
			end
		elseif (have.value or "") == text or (settled and text ~= "" and have.value == OmpWords.mask(text)) then
			-- An open password field shows only its mask.
			return
		end
		if have.editor ~= nil then
			table.insert(out.edits, edit(have.editor, have.text or "", text))
		elseif out.open == nil and have.fold ~= nil and have.open_act ~= nil then
			out.open = { ev = "action", id = have.fold, act = have.open_act }
		end
		return
	end
	if have.fold ~= nil then
		fold_steps(have, want, out, settled)
		return
	end
	local on = changed(want)
	local other: Item? = nil
	local notes = 0
	for _ in want.notes or {} do notes += 1 end
	for _, item in have.items do
		if item.disabled and blocked(item, on, want) then
			out.blocked = true
			return
		elseif out.shared and other_option(item, on, want, false) then
			out.missing = true
			return
		elseif item.kind == "other" then
			other = item
		elseif item.n ~= nil then
			if on[item.n] ~= nil and on[item.n] ~= item.picked then
				-- A radio's pick replaces the others; a check toggles.
				table.insert(out.picks, { ev = "select", id = have.list, item = item.id } :: Event)
			end
			on[item.n] = nil
			if want.notes and want.notes[tostring(item.n)] ~= nil then notes -= 1 end
		end
	end
	-- Unlike folded pills, an open list must show every edited option.
	local own: string? = want.own
	if next(on) ~= nil or notes ~= 0 or (own ~= nil and other == nil) then
		out.missing = true
		return
	end
	if other ~= nil and own ~= nil then
		-- Other's open input holds omp's text as it is; its row's label shows
		-- that text trimmed, each line break as a space.
		local typed = if not other.picked then "" elseif have.editor ~= nil then have.text or "" else other.detail or ""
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
			local note: any = if type(want.notes) == "table" then want.notes[tostring(item.n)] else nil
			if note ~= nil and drawn(item.note or "") ~= drawn(note) then
				out.open = { ev = "action", id = item.id, act = "note" }
			end
		end
	end
end

-- One step of a form's one-shot answer. The events bring the pane's form
-- (`read`, nil when absent) closer to the card's answers (`target`, from
-- lib/form_answers.luau). The status says to read again ("wait"), stop on
-- success ("done"), or stop with a reason ("refused").
-- When all fields agree, submit. An absent dialog after Submit means the
-- answer went through. An omp error means it did not.
function Ask.converge(read: Read?, target: any, progress: Progress): ({ Event }, string, string?)
	if read == nil then
		if progress.submitted then
			return {}, "done", nil
		end
		return {}, "refused", "the question is gone"
	end
	if type(target) ~= "table" or type(target.changes) ~= "table" then
		-- A roster from before a reload sends whole fields: applied as
		-- changes, they would leave ticks you removed.
		return {}, "refused", "reload Simul, then send again"
	end
	if read.form ~= true and read.step ~= "note" then
		return {}, "refused", if progress.submitted then "omp did not take the form" else "the pane shows no form"
	end
	local shared = Ask.shared(Ask.root_id(read))
	-- Filter and sort the fields without reordering the caller's target.
	local mine: { any } = {}
	for _, want in target.changes do
		if type(want) == "table" then
			table.insert(mine, want)
		end
	end
	if read.step == "note" and not progress.submitted then
		-- omp's note editor: the card's note on that option, then Save.
		local at = read.note_at
		for _, want in mine do
			for n, label in want.labels or {} do
				local hit = if at ~= nil then want.f == at.f and n == at.n else label == read.note_for
				-- The place can be another form's: its option must be the card's.
				local noted = if hit and shared and at ~= nil and read.noted ~= nil then read.noted[at.f + 1] else nil
				for _, item in if noted ~= nil then noted.items else {} do
					if item.n == n and unlike(item.label, label, false) then
						return {}, "refused", "the form changed"
					end
				end
				if hit and read.field ~= nil then
					local note: any = if type(want.notes) == "table" then want.notes[tostring(n)] else nil
					local save = action(read, "save-note")
					if note ~= nil and save ~= nil then
						-- The editor can already hold the requested text without
						-- having saved it. Keep would restore the previous note.
						if (read.text or "") == note then return { save }, "wait", nil end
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
	if #mine > 0 then
		local out: FieldSteps = { edits = {}, picks = {}, open = nil, shared = shared }
		-- omp 19's open field first: what it still needs opened (Other's
		-- input, a note) goes before another field's opening folds it.
		table.sort(mine, function(a: any, b: any): boolean
			local fa = read.fields ~= nil and read.fields[a.j] ~= nil and read.fields[a.j].fold == nil
			local fb = read.fields ~= nil and read.fields[b.j] ~= nil and read.fields[b.j].fold == nil
			if fa ~= fb then
				return fa
			end
			return a.j < b.j
		end)
		local settled = progress.settled or {}
		progress.settled = settled
		for _, want in mine do
			local have = if read.fields ~= nil then read.fields[want.j] else nil
			if have == nil or (have.kind == "text") ~= (want.kind == "text")
				-- A folded choice does not show whether it takes one or many.
				or (shared and have.kind ~= "text" and have.fold == nil and want.multi ~= nil and have.multi ~= want.multi) then
				return {}, "refused", "the form changed"
			end
			local opened = out.open
			field_steps(have, want, out, settled[want.j] == true)
			if out.blocked then
				return {}, "refused", "the option is disabled"
			elseif out.missing then
				return {}, "refused", "the form changed"
			end
			-- Once an open field settles, a later fold can confirm its text,
			-- notes or picks that the folded summary does not show in full.
			if have.fold == nil and out.open == opened then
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
	end
	local submit = action(read, "submit")
	if submit ~= nil then
		progress.submitted = true
		return { submit }, "wait", nil
	end
	return {}, "refused", "the form has no Submit"
end

-- A selector answer or a note changes the dialog or closes it.
-- The delivery check compares this signature with the next read.
function Ask.signature(read: Read): string
	local parts: { string } = {
		read.step,
		read.question,
		read.text or "",
		read.note_for or "",
		read.field or "",
	}
	for _, item in read.items do
		table.insert(parts, item.id .. (if item.picked then "+" else "-") .. (item.note or "") .. "|" .. (item.detail or ""))
		-- Consecutive selectors can reuse the title and every row id.
		-- Approvals already include their labels in the call key.
		if read.selector ~= nil and read.text == nil then table.insert(parts, item.label) end
	end
	if read.key ~= nil then table.insert(parts, read.key) end
	-- An equal card at the same position in a new deck is a new question.
	if read.deck ~= nil then
		table.insert(parts, string.format("deck %s %d/%d%s", Ask.root_id(read) or "", read.deck.at, read.deck.of, if read.deck.done then " done" else ""))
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

-- Why a deck's queued Undo waits: the answer before it has not reached omp's
-- pane yet (lib/actions.luau `act_answer` reads the pane again soon).
Ask.NOT_YET = "the deck has not moved yet"

-- A deck takes a verdict (yes, no or skip), a pick by number, Undo, Cancel
-- or Submit. `at` names the card on top; `ask` names the deck's root id. An
-- Undo queued behind another answer to the deck (`after`) waits while omp
-- still shows a later card than its `at`: omp 19.4.9 dropped an Undo sent
-- before it drew the one before it (sandbox, 2026-12-09).
local function deck_plan(read: Read, payload: any): ({ Event }?, string?)
	local deck = read.deck :: C.Deck
	if payload.cancel == true then
		local cancel = action(read, "cancel")
		return if cancel ~= nil then { cancel } else nil, if cancel == nil then "the deck cannot be cancelled now" else nil
	end
	if payload.after == true and payload.undo == true and payload.at ~= nil and deck.at > payload.at then
		return nil, Ask.NOT_YET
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
	-- Check the root on every read, including a queued Undo. A form's Cancel
	-- has no card number; a deck's Cancel names its card as well as the root.
	if payload.ask ~= nil and (payload.ask ~= Ask.root_id(read)
		or (payload.cancel == true and (read.deck ~= nil) ~= (payload.at ~= nil))) then
		return nil, "the question changed"
	end
	-- A queued Undo's question is an older card's: the deck's own id (`ask`)
	-- and its card (`at`) name what it is for.
	local queued = read.deck ~= nil and payload.after == true and payload.undo == true and payload.ask ~= nil
	if not queued and not Ask.same(read, payload.question, payload.step) then
		return nil, "the question changed"
	end
	-- An approval is for the call the card showed, and no other.
	if read.key ~= payload.key then
		return nil, "the question changed"
	end
	if read.deck ~= nil then
		return deck_plan(read, payload)
	elseif payload.ask ~= nil and (payload.cancel ~= true or not read.form) then
		-- Only a form's Cancel can name a root outside a deck.
		return nil, "the question changed"
	end
	local step = read.step
	local field_open = step == "note"
	if payload.cancel == true then
		-- The drawer's Cancel, as omp's own: the agent hears that the user
		-- cancelled the question.
		local cancel = action(read, "cancel")
		if cancel == nil or field_open then
			return nil, "the question cannot be cancelled now"
		end
		return { cancel }, nil
	end
	if payload.back == true then
		local keep = if field_open then action(read, "cancel") else nil
		return if keep ~= nil then { keep } else nil, if keep == nil then "omp's own field is not open" else nil
	end
	if field_open and type(payload.text) ~= "string" then
		return nil, "omp's own field is open"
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
		local submit = action(read, "save-note")
		if submit == nil then
			return nil, "omp's field has no submit"
		end
		return { edit(read.field, read.text or "", payload.text), submit }, nil
	end
	if payload.note ~= nil then
		return nil, "the question takes no note now"
	end
	if payload.submit == true then
		return nil, "nothing to submit"
	end
	if read.selector == nil then
		return nil, "nothing to answer"
	end
	local pick = payload.pick
	if type(pick) == "number" then
		local item = option(read, pick)
		if item == nil or simul.clip(item.label, LIMIT.option) ~= payload.label then
			return nil, "the options changed"
		end
		return { select(read, item) }, nil
	end
	return nil, "nothing to answer"
end

return Ask
