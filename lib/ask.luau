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
--         editor (`text`); row omp.actions > buttons external, cancel, submit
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
-- Each answer is one call of one to a few events: omp opens its own field
-- only after the select of `other` arrived, so an answer of your own takes two
-- answers from the card (`pick = "other"`, then `text`).

local C = require("./contracts")
local radar = require("../radar")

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
	detail: string?,
}

-- One read of the dialog, with the node ids an answer needs. `question` is the
-- whole text (the review: the questions' names joined with " · ");
-- `buttons` and `labels` are by act (the dialog's, or omp's own field's).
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

-- The dialog's root: the first node, depth first, with one of the roles below.
local ROOTS: { [string]: C.AskStep } = {
	["omp.editor.ask"] = "question",
	["omp.editor.ask.hidden"] = "hidden",
	["omp.overlay.hook-editor"] = "custom",
}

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
			if type(p) == "table" and type(p.role) == "string" and ROOTS[p.role] ~= nil then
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
		local detail = trim(spans_text(p.detail))
		table.insert(read.items, {
			id = node.id,
			kind = (if other then "other" else "option") :: "option" | "other",
			n = if n ~= nil then n + 1 else nil,
			label = trim(spans_text(p.label)),
			picked = p.tone == "accent" or p.icon == "check",
			recommended = string.find(spans_text(p.value), "Recommended", 1, true) ~= nil,
			detail = if detail ~= "" then detail else nil,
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
			for _, item in (if type(p.items) == "table" then p.items else {}) :: { any } do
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

-- omp's own field for an answer of your own. The same field also takes a
-- note on an answer ("Note for …") and other prompts: only the one whose
-- eyebrow says "Custom answer" and that shows the ask's question counts.
local function read_custom(root: any, budget: { n: number }): Read?
	local read = new_read("custom")
	local custom = false
	each(root, budget, function(node: any): boolean?
		local p = node.p
		if type(p) ~= "table" then
			return nil
		end
		local role = str(p.role) or ""
		if string.sub(role, -8) == ".eyebrow" then
			custom = trim(spans_text(p.spans)) == "Custom answer"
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
	if not custom or read.question == "" or read.field == nil or read.buttons.submit == nil then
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
	if step == "hidden" then
		return read_hidden(root, budget)
	elseif step == "custom" then
		return read_custom(root, budget)
	end
	return read_ask(root, budget)
end

-- What the list publishes: the question and options clipped as every card
-- shows them, and what the dialog shows now (C.Live).
function Ask.dialog(read: Read): C.Dialog
	local options: { string } = {}
	local picked: { boolean } = {}
	local recommended: number? = nil
	local other, own, more = false, nil :: string?, 0
	for _, item in read.items do
		if item.kind == "other" then
			other = true
			if item.picked and item.detail ~= nil then
				own = radar.clip(item.detail, LIMIT.question)
			end
		elseif #options < LIMIT.options then
			table.insert(options, radar.clip(item.label, LIMIT.option))
			table.insert(picked, item.picked)
			if item.recommended then
				recommended = #options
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
		more = if more > 0 then more else nil,
	}
	if read.step == "question" then
		if #read.tabs > 1 and read.active ~= nil then
			live.at, live.of = read.active, #read.tabs
			live.tab = radar.clip(read.tabs[read.active] or "", LIMIT.answer)
		end
		if read.multi then
			live.submit = read.labels.submit
		end
	elseif read.step == "review" then
		live.submit = read.labels.submit
		live.notice = if read.notice ~= nil then radar.clip(read.notice, LIMIT.answer) else nil
		local answers: { { k: string, v: string } } = {}
		for i, row in read.answers do
			if i > LIMIT.answers then
				break
			end
			table.insert(answers, { k = radar.clip(row.k, LIMIT.answer), v = radar.clip(row.v, LIMIT.answer) })
		end
		live.answers = answers
	elseif read.step == "custom" then
		live.text = radar.clip(read.text or "", LIMIT.question)
	end
	return { question = radar.clip(read.question, LIMIT.question), options = options, live = live }
end

-- The steps that show the same question: an answer made on one may find the
-- other (Other… opened omp's own field in between).
local FAMILY: { [string]: string } = { question = "q", custom = "q", review = "r", hidden = "h" }

-- Whether the pane still shows the question a card showed (as the list
-- clipped it) in a step of the same family.
function Ask.same(read: Read, question: any, step: any): boolean
	return type(question) == "string"
		and type(step) == "string"
		and FAMILY[step] ~= nil
		and FAMILY[step] == FAMILY[read.step]
		and radar.clip(read.question, LIMIT.question) == question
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
	return { ev = "select", id = read.list, item = item.id }
end

local function action(read: Read, act: string): Event?
	local id = read.buttons[act]
	if id == nil then
		return nil
	end
	return { ev = "action", id = id, act = act }
end

-- The events that answer the dialog of `read` as the card asked, or nil and
-- why not. The payload names the question and step the card showed, and one
-- of:
--   pick = n       option n of a single-select question: it answers it
--   pick = "other" opens omp's own field for an answer of your own
--   picks = { n }  the options a multi-select question should have checked
--                  (`count`: how many options the card showed): the checks
--                  that differ are toggled, then its button (Next, Submit)
--   text           the answer of your own, into omp's open field, then sent
--   submit = true  the review's Submit
--   show = true    a hidden dialog back into view
--   back = true    omp's own field closed, back to the options
-- `label` names the option a pick saw; a different label refuses.
function Ask.plan(read: Read, payload: any): ({ Event }?, string?)
	if type(payload) ~= "table" then
		return nil, "nothing to answer"
	end
	if not Ask.same(read, payload.question, payload.step) then
		return nil, "the question changed"
	end
	local step = read.step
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
		local back = if step == "custom" then action(read, "cancel") else nil
		if back == nil then
			return nil, "omp's own field is not open"
		end
		return { back }, nil
	end
	if type(payload.text) == "string" then
		if step ~= "custom" or read.field == nil then
			return nil, "omp's own field is not open"
		end
		if string.find(payload.text, "%S") == nil then
			return nil, "nothing to send"
		end
		local submit = action(read, "submit")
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
		if item == nil or radar.clip(item.label, LIMIT.option) ~= payload.label then
			return nil, "the options changed"
		end
		return { select(read, item) }, nil
	end
	return nil, "nothing to answer"
end

return Ask
