--!strict
-- omp's questions as data (`questions/<pid>.json`, which omp's extension
-- writes), and what a card shows of them.
-- Pure: lib/questions.luau reads the file and gives its text here.
--
-- `QuestionView.read` takes the record whole or not at all. A form keeps the
-- shape of omp's own parse (its tools/html-form/parse.ts): sections of blocks,
-- a field's block naming the field by its place from 0. The card draws a form
-- from its `Form.Spec`, over a small tree that holds only the groups and the
-- intro (lib/v_drawer.luau `card_node`). A deck gets the tree that omp draws
-- (lib/ask.luau `read_deck`), for the verdicts the card holds. An approval gets
-- no tree: the card draws its own rows, as for one read from the pane.

local Ask = require("./ask")
local C = require("./contracts")
local Form = require("./form")
local J = require("./ojson")
local OmpWords = require("./omp_words")
local Progress = require("./progress")
local trim = require("./trim")

local QuestionView = {}

local LIMIT = C.LIMIT

-- The most bytes of a record: the extension keeps a question under 64 KiB.
QuestionView.MAX_BYTES = 1048576

-- `partial`: a part of the form that this Simul does not know or cannot place,
-- so the card would not show all of it.
export type Question = { id: string, at: number, kind: string, title: string, pane_only: string?, [string]: any }
export type Ended = { id: string, by: string, how: string, msg: string?, pane: { string }, replaced: { string }, fault: string?, at: number }
export type Refused = { msg: string, id: string?, why: string, fields: { [number]: string }, at: number }
export type Record = {
	pid: number,
	pane: number?,
	session: string?,
	listening: boolean,
	seam: { [string]: boolean },
	questions: { Question },
	ended: { Ended },
	refused: { Refused },
}

-- What `dialog` needs of lib/deck_answers.luau `State`.
type Verdicts = { id: string, to: { boolean | "skip" } }

type Span = { text: string, style: string? }
type Block = { kind: string, [string]: any }
type Section = { title: { Span }, blocks: { Block } }

-- Reading -----------------------------------------------------------------------

local STYLES: { [string]: boolean } = { code = true, strong = true, em = true, mark = true }

-- Each of these ends the read (`QuestionView.read`) on a wrong value.
local function need(ok: boolean)
	if not ok then
		error("not a record", 0)
	end
end

local function opt(value: any): any
	return if value == J.null then nil else value
end

local function str(value: any): string
	need(type(value) == "string")
	return value
end

local function opt_str(value: any): string?
	return if opt(value) == nil then nil else str(value)
end

local function bool(value: any): boolean
	need(type(value) == "boolean")
	return value
end

local function num(value: any): number
	local n = J.number(value)
	need(n ~= nil and math.abs(n) < math.huge)
	return n :: number
end

local function opt_num(value: any): number?
	return if opt(value) == nil then nil else num(value)
end

local function int(value: any): number
	local n = num(value)
	need(n >= 0 and n % 1 == 0)
	return n
end

local function list<T>(value: any, item: (any) -> T): { T }
	need(J.is_arr(value))
	local out: { T } = {}
	for _, entry in value.items do
		table.insert(out, item(entry))
	end
	return out
end

local function opt_list<T>(value: any, item: (any) -> T): { T }
	return if opt(value) == nil then {} else list(value, item)
end

local function question_id(value: any): string
	need(type(value) == "string" and #value == 16 and string.find(value, "^%x+$") ~= nil)
	return value
end

local function read_span(value: any): Span
	local style = opt_str(J.get(value, "style"))
	return { text = str(J.get(value, "text")), style = if style ~= nil and STYLES[style] then style else nil }
end

local function read_spans(value: any): { Span }
	return list(value, read_span)
end

local function read_block(value: any): Block
	local kind = str(J.get(value, "kind"))
	if kind == "text" then
		return { kind = kind, spans = read_spans(J.get(value, "spans")), heading = bool(J.get(value, "heading")) }
	elseif kind == "list" then
		return { kind = kind, items = list(J.get(value, "items"), read_spans), ordered = bool(J.get(value, "ordered")) }
	elseif kind == "pre" then
		return { kind = kind, text = str(J.get(value, "text")) }
	elseif kind == "mermaid" then
		return { kind = kind, source = str(J.get(value, "source")) }
	elseif kind == "table" then
		return { kind = kind, headerRows = int(J.get(value, "headerRows")), rows = list(J.get(value, "rows"), function(row: any): { { Span } }
			return list(row, read_spans)
		end) }
	elseif kind == "image" then
		-- Without a sound path the alt text shows; that is no reason to lose the record.
		local path = J.get(value, "path")
		local sound = type(path) == "string" and string.sub(path, 1, 1) == "/"
		return { kind = kind, alt = str(J.get(value, "alt")), path = if sound then path else nil }
	elseif kind == "svg" then
		return { kind = kind, alt = str(J.get(value, "alt")) }
	elseif kind == "field" then
		return { kind = kind, field = int(J.get(value, "field")) }
	end
	return { kind = "unknown" }
end

local function read_blocks(value: any): { Block }
	return list(value, read_block)
end

local function read_section(value: any): Section
	return { title = read_spans(J.get(value, "title")), blocks = read_blocks(J.get(value, "blocks")) }
end

local function read_field(value: any): any
	local kind = str(J.get(value, "kind"))
	need(kind == "choice" or kind == "text")
	local field: any = {
		kind = kind,
		name = str(J.get(value, "name")),
		label = read_spans(J.get(value, "label")),
		question = str(J.get(value, "question")),
		required = bool(J.get(value, "required")),
	}
	if kind == "choice" then
		field.multi = bool(J.get(value, "multi"))
		field.select = bool(J.get(value, "select"))
		field.other = bool(J.get(value, "other"))
		field.options = list(J.get(value, "options"), function(option: any): any
			return {
				value = str(J.get(option, "value")),
				label = read_spans(J.get(option, "label")),
				checked = bool(J.get(option, "checked")),
				disabled = bool(J.get(option, "disabled")),
			}
		end)
	else
		field.type = str(J.get(value, "type"))
		field.multiline = bool(J.get(value, "multiline"))
		field.value = str(J.get(value, "value"))
		field.placeholder = str(J.get(value, "placeholder"))
		field.min, field.max = opt_num(J.get(value, "min")), opt_num(J.get(value, "max"))
		field.minLength, field.maxLength = opt_num(J.get(value, "minLength")), opt_num(J.get(value, "maxLength"))
		field.pattern = opt_str(J.get(value, "pattern"))
	end
	return field
end

local function read_card(value: any): any
	return {
		name = str(J.get(value, "name")),
		question = str(J.get(value, "question")),
		yes = str(J.get(value, "yes")),
		no = str(J.get(value, "no")),
		blocks = read_blocks(J.get(value, "blocks")),
	}
end

-- Spans as one line of plain text.
local function line_of(spans: { Span }): string
	local parts: { string } = {}
	for _, span in spans do
		table.insert(parts, span.text)
	end
	return trim((string.gsub(string.gsub(table.concat(parts), "\194\160", " "), "%s+", " ")))
end

-- omp reports pane edits by name, picks by value and notes by label, without
-- their indexes. Keep the pane's indexed controls when these keys collide.
local function ambiguous(fields: { any }): boolean
	local names = {}
	for _, field in fields do
		if names[field.name] then return true end
		names[field.name] = true
		if field.kind ~= "choice" then continue end
		local values, labels = {}, {}
		for _, option in field.options do
			local label = line_of(option.label)
			if values[option.value] or labels[label] then return true end
			values[option.value], labels[label] = true, true
		end
	end
	return false
end

local function read_form(value: any, q: Question)
	q.declinable = bool(J.get(value, "declinable"))
	q.sections = list(J.get(value, "sections"), read_section)
	q.fields = list(J.get(value, "fields"), read_field)
	q.cards = list(J.get(value, "cards"), read_card)
	local placed: { [number]: boolean } = {}
	local count = 0
	for _, section in q.sections :: { Section } do
		for _, block in section.blocks do
			if block.kind == "field" then
				need(q.fields[block.field + 1] ~= nil and not placed[block.field])
				placed[block.field] = true
				count += 1
			elseif block.kind == "unknown" then
				q.partial = true
			end
		end
	end
	if count < #q.fields or ambiguous(q.fields) then
		q.partial = true
	end
	for _, card in q.cards do
		for _, block in card.blocks do
			if block.kind == "field" or block.kind == "unknown" then
				q.partial = true
			end
		end
	end
end

local function read_approval(value: any, q: Question)
	q.tool = str(J.get(value, "tool"))
	q.text = str(J.get(value, "text"))
	q.rest = opt_str(J.get(value, "rest"))
	q.rest_chars = opt_num(J.get(value, "rest_chars"))
	local masked = opt(J.get(value, "masked"))
	q.masked = masked ~= nil and bool(masked)
	q.session = opt_str(J.get(value, "session"))
	-- An answer names a grant by its scope alone.
	local scopes: { [string]: boolean } = {}
	q.grants = opt_list(J.get(value, "grants"), function(grant: any): any
		local scope = str(J.get(grant, "scope"))
		need((scope == "folder" or scope == "target") and not scopes[scope])
		scopes[scope] = true
		return { scope = scope, label = str(J.get(grant, "label")), alwaysLabel = str(J.get(grant, "alwaysLabel")) }
	end)
end

local function read_question(value: any): Question
	local q: Question = {
		id = question_id(J.get(value, "id")),
		at = num(J.get(value, "at")),
		kind = str(J.get(value, "kind")),
		title = opt_str(J.get(value, "title")) or "",
		pane_only = opt_str(J.get(value, "pane_only")),
	}
	-- The card draws no other kind, and one for the pane alone holds no data.
	if q.pane_only == nil then
		if q.kind == "form" then
			read_form(value, q)
		elseif q.kind == "approval" then
			read_approval(value, q)
		end
	end
	return q
end

local function read_ended(value: any): Ended
	return {
		id = str(J.get(value, "id")),
		by = str(J.get(value, "by")),
		how = str(J.get(value, "how")),
		msg = opt_str(J.get(value, "msg")),
		pane = opt_list(J.get(value, "pane"), str),
		replaced = opt_list(J.get(value, "replaced"), str),
		fault = opt_str(J.get(value, "fault")),
		at = num(J.get(value, "at")),
	}
end

local function read_refused(value: any): { Refused }
	need(J.is_arr(value))
	local out: { Refused } = {}
	for _, entry in value.items do
		-- Any paste with the prefix gets an entry, also one with no sound names:
		-- no answer of a card waits for that one.
		local msg, id = J.get(entry, "msg"), J.get(entry, "id")
		if type(msg) ~= "string" then
			continue
		end
		local fields: { [number]: string } = {}
		local errors = opt(J.get(entry, "fields"))
		if errors ~= nil then
			need(J.is_obj(errors))
			for _, key in errors.keys do
				need(string.find(key, "^%d%d?%d?%d?$") ~= nil)
				fields[(tonumber(key) :: number) + 1] = str(errors.map[key])
			end
		end
		table.insert(out, {
			msg = msg,
			id = if type(id) == "string" then id else nil,
			why = str(J.get(entry, "why")),
			fields = fields,
			at = num(J.get(entry, "at")),
		})
	end
	return out
end

local function read_record(json: string): Record
	-- Text that is not UTF-8 would pass `Ask.visible` as it is.
	need(#json <= QuestionView.MAX_BYTES and utf8.len(json) ~= nil)
	local root = J.decode(json)
	need(J.is_obj(root) and num(J.get(root, "v")) == 1)
	local seam: { [string]: boolean } = {}
	for _, name in list(J.get(root, "seam"), str) do
		seam[name] = true
	end
	local pane = opt(J.get(root, "pane"))
	return {
		pid = int(J.get(root, "pid")),
		pane = if pane ~= nil then int(pane) else nil,
		session = opt_str(J.get(root, "session")),
		listening = bool(J.get(root, "listening")),
		seam = seam,
		questions = list(J.get(root, "questions"), read_question),
		ended = list(J.get(root, "ended"), read_ended),
		refused = read_refused(J.get(root, "refused")),
	}
end

-- The record of `json`, or nil when a part of it is wrong. A question of a kind
-- that the card does not draw keeps its id, kind and title only.
function QuestionView.read(json: string): Record?
	local ok, record = pcall(read_record, json)
	return if ok then record else nil
end

-- Text ---------------------------------------------------------------------------

local function tsp(spans: { Span }): { any }
	local out: { any } = {}
	for _, span in spans do
		table.insert(out, { t = span.text, s = span.style })
	end
	return out
end

local function holds_field(section: Section): boolean
	for _, block in section.blocks do
		if block.kind == "field" then
			return true
		end
	end
	return false
end

-- The sections before the form's first field: omp draws them above every
-- question. A deck's are all of them.
local function intro_of(q: Question): { Section }
	local out: { Section } = {}
	for _, section in q.sections :: { Section } do
		if holds_field(section) then
			break
		end
		table.insert(out, section)
	end
	return out
end

-- Limits ------------------------------------------------------------------------

-- `Ask.tree` copies at most 500 nodes. A form's frame has 3 and a deck's 17.
local NODES = 480

local function block_nodes(blocks: { Block }): number
	local count = 0
	for _, block in blocks do
		count += if block.kind == "list" then 1 + #block.items else 1
	end
	return count
end

-- The nodes of the intro, or nil when it has an `<svg>`: the record has only its
-- alt text, and the pane's own drawing (today's path) has the picture.
local function intro_nodes(q: Question): number?
	local count = 0
	for _, section in intro_of(q) do
		for _, block in section.blocks do
			if block.kind == "svg" then
				return nil
			end
		end
		count += 1 + block_nodes(section.blocks)
	end
	return count
end

local function deck_fits(q: Question, intro: number): boolean
	local under = 0
	for _, card in q.cards do
		for _, block in card.blocks do
			if block.kind == "svg" then
				return false
			end
		end
		-- The card, its pictures, its copy, a title of its own and three stamps;
		-- the one on top of it shows with it.
		local own = 7 + block_nodes(card.blocks)
		if intro + under + own > NODES then
			return false
		end
		under = own
	end
	return true
end

-- Whether the card can show all of `q` and take its answer.
function QuestionView.supported(q: Question): boolean
	if q.pane_only ~= nil or q.partial then
		return false
	elseif q.kind == "approval" then
		return true
	elseif q.kind ~= "form" then
		return false
	end
	local intro = intro_nodes(q)
	if intro == nil then
		return false
	elseif #q.cards > 0 then
		return #q.fields == 0 and deck_fits(q, intro)
	end
	-- A field takes its node and at most one group.
	if #q.fields == 0 or #q.fields > LIMIT.fields or intro + 2 * #q.fields > NODES then
		return false
	end
	for _, field in q.fields do
		if field.kind == "choice" and #field.options > LIMIT.field_options then
			return false
		end
	end
	return true
end

-- Forms ---------------------------------------------------------------------------

-- One block above or below a field; nil for one that shows nothing.
local function lead_of(block: Block): Form.Lead?
	local kind = block.kind
	if kind == "text" then
		local line = line_of(block.spans)
		return if line ~= "" then { kind = "text", text = line } else nil
	elseif kind == "list" then
		local items: { string } = {}
		for _, spans in block.items do
			local line = line_of(spans)
			if line ~= "" then
				table.insert(items, line)
			end
		end
		return if #items > 0 then { kind = "list", items = items, ordered = block.ordered } else nil
	elseif kind == "pre" then
		return { kind = "pre", text = block.text }
	elseif kind == "mermaid" then
		return { kind = "mermaid", text = block.source }
	elseif kind == "table" then
		local rows: { { string } } = {}
		for _, row in block.rows do
			local cells: { string } = {}
			for _, cell in row do
				table.insert(cells, line_of(cell))
			end
			table.insert(rows, cells)
		end
		return { kind = "table", rows = rows, head = math.min(block.headerRows, #rows) }
	end
	return { kind = "picture", text = block.alt }
end

local function spec_field(field: any): Form.Field
	local text = field.kind == "text"
	local options: { Form.Option } = {}
	for _, option in field.options or {} do
		table.insert(options, { label = line_of(option.label), value = option.value, picked = option.checked, disabled = option.disabled })
	end
	return {
		name = field.name,
		label = line_of(field.label),
		question = field.question,
		section = "",
		kind = if text then "text" elseif field.multi then "many" else "one",
		select = field.select == true,
		options = options,
		other = field.other == true,
		value = field.value or "",
		multiline = field.multiline == true,
		password = field.type == "password",
		placeholder = field.placeholder or "",
		required = field.required,
		type = field.type or "",
		min = field.min,
		max = field.max,
		minlength = field.minLength,
		maxlength = field.maxLength,
		pattern = field.pattern,
		lead = {},
		after = {},
	}
end

-- The text lines of `leads`, as a form's question and its folded text show them.
local function add_lines(out: { string }, leads: { Form.Lead })
	for _, lead in leads do
		if lead.kind == "text" then
			table.insert(out, lead.text :: string)
		elseif lead.kind == "list" then
			for _, item in lead.items :: { string } do
				table.insert(out, item)
			end
		end
	end
end

local function build_spec(q: Question): Form.Spec
	local fields: { Form.Field } = {}
	local all: { number } = {}
	for i, field in q.fields do
		fields[i], all[i] = spec_field(field), i
	end
	local texts: { string } = {}
	local last: Form.Field? = nil
	for _, section in q.sections :: { Section } do
		local title = line_of(section.title)
		local lead: { Form.Lead } = {}
		-- A section of context alone shows its legend as a line; one with a field
		-- shows it as the group's (lib/form.luau `fill_questions`).
		if title ~= "" and not holds_field(section) then
			table.insert(lead, { kind = "text", text = title })
		end
		for _, block in section.blocks do
			if block.kind == "field" then
				local field = fields[block.field + 1]
				field.section, field.lead = title, lead
				last, lead = field, {}
			else
				local entry = lead_of(block)
				if entry ~= nil then
					table.insert(lead, entry)
				end
			end
		end
		if last ~= nil then
			table.move(lead, 1, #lead, #last.after + 1, last.after)
		else
			add_lines(texts, lead)
		end
	end
	-- What stands above the first question is part of what the form asks. A
	-- caption that is that question shows once.
	add_lines(texts, fields[1].lead)
	if texts[#texts] == fields[1].question then
		table.remove(texts)
	end
	return { tabs = { { label = "", fields = all, texts = texts } }, fields = fields }
end

-- The specs of the newest questions: the card's store tells a form by its table
-- (lib/form_answers.luau `key_of`), and each read of the record makes new ones.
local SPECS = 64
local specs: { [string]: Form.Spec } = {}
local spec_ids: { string } = {}

-- The form that `q` asks, the same table for the same id; nil for a deck, an
-- approval and a form that the card does not show.
function QuestionView.spec(q: Question): Form.Spec?
	if q.kind ~= "form" or not QuestionView.supported(q) or #q.cards > 0 then
		return nil
	end
	local spec = specs[q.id]
	if spec == nil then
		spec = build_spec(q)
		specs[q.id] = spec
		table.insert(spec_ids, q.id)
		if #spec_ids > SPECS then
			specs[table.remove(spec_ids, 1) :: string] = nil
		end
	end
	return spec
end

-- Trees ---------------------------------------------------------------------------

local function node(id: string, kind: string, role: string?, props: { [string]: any }?, kids: { any }?): any
	local p: { [string]: any } = props or {}
	p.role = role
	return { id = id, k = kind, p = p, c = kids }
end

-- A block as omp draws it (its html-form.tsx `Block`).
local function block_node(id: string, block: Block): any
	local kind = block.kind
	if kind == "text" then
		return node(id, "text", if block.heading then "omp.ask.heading" else "omp.ask.text", { wrap = "word", spans = tsp(block.spans) })
	elseif kind == "list" then
		local rows: { any } = {}
		for i, item in block.items do
			local spans = tsp(item)
			table.insert(spans, 1, { t = if block.ordered then i .. "." else "•", s = "muted" })
			table.insert(spans, 2, { t = " " })
			table.insert(rows, node(id .. "/" .. (i - 1), "text", "omp.ask.text", { wrap = "word", spans = spans }))
		end
		return node(id, "col", "omp.ask.bullets", { gap = "xs" }, rows)
	elseif kind == "pre" then
		return node(id, "code", "omp.ask.pre", { text = string.gsub(block.text, "\t", "   "), wrap = true })
	elseif kind == "mermaid" then
		return node(id, "md", "omp.ask.figure", { text = "```mermaid\n" .. block.source .. "\n```" })
	elseif kind == "image" then
		-- No blob yet: the card reads the file (lib/v_drawer.luau `picture_node`).
		return node(id, "image", nil, { alt = block.alt, path = block.path, max = { h = "14lines" } })
	end
	-- A table: Tern's node takes one header row, so any others lead the body.
	local head = math.min(block.headerRows, 1, #block.rows)
	local width = 0
	for _, row in block.rows do
		width = math.max(width, #row)
	end
	local cols: { any } = {}
	for c = 1, width do
		cols[c] = { id = "c" .. (c - 1), head = tsp(if head == 1 then block.rows[1][c] or {} else {}) }
	end
	local rows: { any } = {}
	for r = head + 1, #block.rows do
		local cells: { [string]: any } = {}
		for c, cell in block.rows[r] do
			cells["c" .. (c - 1)] = tsp(cell)
		end
		table.insert(rows, { id = "r" .. #rows, cells = cells })
	end
	return node(id, "table", "omp.ask.table", { cols = cols, rows = rows })
end

local function intro_node(id: string, q: Question): any?
	local kids: { any } = {}
	for s, section in intro_of(q) do
		if #section.title > 0 then
			table.insert(kids, node(id .. "/l" .. (s - 1), "text", "omp.ask.legend", { wrap = "word", spans = tsp(section.title) }))
		end
		for b, block in section.blocks do
			table.insert(kids, block_node(string.format("%s/c%d.%d", id, s - 1, b - 1), block))
		end
	end
	return if #kids > 0 then node(id, "col", "omp.ask.intro", { gap = "md" }, kids) else nil
end

-- omp's question groups (its html-form/layout.ts `formLayout`): a fieldset is
-- one, and so is each field outside one. A field with nothing to choose is no
-- question of its own: it goes with the next one, or the last. The record does
-- not mark a fieldset, whose legend tells it; without one its fields stand
-- apart, and nothing else changes.
local function group_fields(q: Question): { { number } }
	local groups: { { number } } = {}
	for _, section in q.sections :: { Section } do
		local own: { { number } } = {}
		local open: { number } = {}
		for _, block in section.blocks do
			if block.kind ~= "field" then
				continue
			end
			table.insert(open, block.field)
			local field = q.fields[block.field + 1]
			local reachable = field.kind == "text" or field.other
			for _, option in field.options or {} do
				reachable = reachable or not option.disabled
			end
			if reachable and #section.title == 0 then
				table.insert(own, open)
				open = {}
			end
		end
		if #open > 0 and #own > 0 then
			table.move(open, 1, #open, #own[#own] + 1, own[#own])
		elseif #open > 0 then
			table.insert(own, open)
		end
		table.move(own, 1, #own, #groups + 1, groups)
	end
	return groups
end

local function form_tree(q: Question): any
	local body = q.id .. "/body"
	local kids: { any } = {}
	local intro = intro_node(body .. "/intro", q)
	if intro ~= nil then
		table.insert(kids, intro)
	end
	for g, group in group_fields(q) do
		local id = body .. "/g" .. (g - 1)
		local fields: { any } = {}
		for _, at in group do
			table.insert(fields, node(id .. "/q" .. at, "col", "omp.ask.field", { motionKey = "q" .. at }))
		end
		table.insert(kids, node(id, "col", "omp.ask.open", { gap = "sm" }, fields))
	end
	return node(q.id, "col", "omp.ask.card", { gap = "md" }, { node(body, "col", "omp.ask.card.body", { gap = "lg" }, kids) })
end

local function verdict_of(to: boolean | "skip"): string
	return if to == "skip" then "skip" elseif to then "yes" else "no"
end

local VERDICT_TONE: { [string]: string } = { yes = "success", no = "error", skip = "muted" }

local function verdict_label(card: any, verdict: string): string
	if verdict == "skip" then
		return "Skip"
	end
	local label = trim(card[verdict])
	return if label ~= "" then label elseif verdict == "yes" then "Yes" else "No"
end

-- Card `i` of the deck: its pictures stand above its words. Its first text is
-- its title (omp's `cardTitle`); a card with no text goes by its name.
local function deck_card(id: string, card: any, i: number, role: string): any
	local key = "k" .. (i - 1)
	id ..= "/" .. key
	local media: { any } = {}
	local copy: { any } = {}
	local titled = false
	for b, block in card.blocks :: { Block } do
		if block.kind == "image" or block.kind == "mermaid" then
			table.insert(media, block_node(string.format("%s/media/%s.%d", id, key, b - 1), block))
			continue
		end
		local made = block_node(string.format("%s/copy/%s.%d", id, key, b - 1), block)
		if block.kind == "text" and not titled then
			titled = true
			made.p.role = "omp.swipe.title"
		end
		table.insert(copy, made)
	end
	if not titled and card.question ~= "" then
		table.insert(copy, 1, node(id .. "/copy/title", "text", "omp.swipe.title", { wrap = "word", spans = { { t = card.question } } }))
	end
	local kids: { any } = { node(id .. "/copy", "col", "omp.swipe.copy", { gap = "xs" }, copy) }
	if #media > 0 then
		table.insert(kids, 1, node(id .. "/media", "col", "omp.swipe.media", { gap = "sm" }, media))
	end
	for _, verdict in { "yes", "no", "skip" } do
		table.insert(kids, node(id .. "/" .. verdict, "text", "omp.swipe.stamp", { tone = VERDICT_TONE[verdict], text = verdict_label(card, verdict) }))
	end
	return node(id, "col", role, nil, kids)
end

-- omp's tally of a decided deck, "2 Fix · 1 skipped", by the words of each
-- card's own sides.
local function tally_spans(cards: { any }, to: { boolean | "skip" }): { any }
	local spans: { any } = {}
	for _, verdict in { "yes", "no", "skip" } do
		local counts: { [string]: number } = {}
		local labels: { string } = {}
		for i, given in to do
			if verdict_of(given) == verdict then
				local label = if verdict == "skip" then "skipped" else verdict_label(cards[i], verdict)
				if counts[label] == nil then
					table.insert(labels, label)
				end
				counts[label] = (counts[label] or 0) + 1
			end
		end
		for _, label in labels do
			if #spans > 0 then
				table.insert(spans, { t = " · ", s = "muted" })
			end
			table.insert(spans, { t = counts[label] .. " " .. label, s = VERDICT_TONE[verdict] })
		end
	end
	return spans
end

-- The deck as omp draws it (lib/ask.luau `read_deck`) with the verdicts `to`:
-- the card on top over the next one, or the tally once every card has one.
function QuestionView.deck_tree(q: Question, to: { boolean | "skip" }): any
	local cards = q.cards
	local body, deck = q.id .. "/body", q.id .. "/body/deck"
	local at = #to + 1
	local top = cards[at]
	local stack: { any } = {}
	if top == nil then
		table.insert(stack, node(deck .. "/done", "col", "omp.swipe.done", { gap = "sm", align = "center" }, {
			node(deck .. "/done/0", "text", "omp.swipe.done.title", { text = "That's every card" }),
			node(deck .. "/done/1", "text", "omp.swipe.done.tally", { spans = tally_spans(cards, to) }),
		}))
	else
		if cards[at + 1] ~= nil then
			table.insert(stack, deck_card(deck, cards[at + 1], at + 1, "omp.swipe.next"))
		end
		table.insert(stack, deck_card(deck, top, at, "omp.swipe.card"))
	end
	local pips: { any } = {}
	for i in cards do
		if i > 1 then
			table.insert(pips, { t = " " })
		end
		local given = to[i]
		table.insert(pips, { t = OmpWords.DECK_PIP, s = if given ~= nil then VERDICT_TONE[verdict_of(given)] elseif i == at then "accent" else "dim" })
	end
	local function button(row: string, act: string, text: string, title: string, tone: string?, disabled: string?): any
		return node(row .. "/" .. act, "button", "omp.btn", {
			actions = { click = act }, text = text, title = title, tone = if disabled ~= nil then "muted" else tone, disabled = disabled,
		})
	end
	local decided = if top == nil then "Every card is decided" else nil
	local buttons, actions = body .. "/buttons", q.id .. "/actions"
	local kids: { any } = {
		node(deck, "col", "omp.swipe.deck", nil, stack),
		node(body .. "/pips", "text", "omp.swipe.pips", { spans = pips }),
		node(buttons, "row", "omp.swipe.buttons", { align = "center", gap = "md" }, {
			button(buttons, "undo", "↺", "Undo", "warning", if at == 1 then "Nothing to undo yet" else nil),
			button(buttons, "no", "✕", if top ~= nil then verdict_label(top, "no") else "No", "error", decided),
			button(buttons, "skip", "↑", "Skip", "info", decided),
			button(buttons, "yes", "♥", if top ~= nil then verdict_label(top, "yes") else "Yes", "success", decided),
		}),
	}
	local intro = intro_node(body .. "/intro", q)
	if intro ~= nil then
		table.insert(kids, 1, intro)
	end
	return node(q.id, "col", "omp.ask.card", { gap = "md" }, {
		node(q.id .. "/head", "row", "omp.ask.card.head", { align = "baseline", gap = "sm", justify = "between" }, {
			node(q.id .. "/head/0", "text", "omp.ask.card.tag", { spans = { { t = "ask", s = "accent" } } }),
			node(q.id .. "/head/1", "text", "omp.ask.card.progress", { spans = { { t = string.format("%d of %d", math.min(at, #cards), #cards), s = "muted" } } }),
		}),
		node(body, "col", "omp.ask.card.body", { gap = "lg" }, kids),
		node(actions, "row", "omp.actions", { align = "center", gap = "sm" }, {
			node(actions .. "/0", "spacer", nil, { grow = 1 }),
			button(actions, "cancel", "Cancel", "Cancel"),
			button(actions, "submit", "Submit", if top == nil then "Submit" else "Submit the cards so far", if top == nil then "accent" else nil),
		}),
	})
end

-- Dialogs --------------------------------------------------------------------------

local function new_read(): Ask.Read
	return { step = "question", question = "", items = {}, multi = false, tabs = {}, answers = {}, buttons = {}, labels = {} }
end

local function option_item(id: string, n: number, label: string, picked: boolean, disabled: boolean?): Ask.Item
	return { id = id, kind = "option", n = n, label = label, picked = picked, disabled = disabled, recommended = false }
end

-- The labels and the question are those of the card's own answers
-- (lib/form_answers.luau `read_of`), so its first change moves no row.
local function form_dialog(q: Question, spec: Form.Spec): C.Dialog
	local read = new_read()
	read.form, read.card = true, true
	read.buttons.submit, read.labels.submit = "card", "Submit"
	local lines = table.clone(spec.tabs[1].texts)
	table.insert(lines, spec.fields[1].question)
	read.question = table.concat(lines, "\n")
	local fields: { Ask.Field } = {}
	for _, field in spec.fields do
		local text = field.kind == "text"
		local items: { Ask.Item } = {}
		for n, option in field.options do
			table.insert(items, option_item("card/o" .. (n - 1), n, option.label, option.picked, if option.disabled then true else nil))
		end
		if field.other then
			table.insert(items, { id = "card/other", kind = "other", label = "Other…", picked = false, recommended = false })
		end
		table.insert(fields, {
			label = if field.label == "" then field.section elseif field.required then field.label .. " *" else field.label,
			kind = if text then "text" else "choice",
			items = items,
			multi = field.kind == "many",
			value = if text then field.value else nil,
		})
	end
	read.fields = fields
	read.root = form_tree(q)
	return Ask.dialog(read)
end

-- An approval as the card shows it: the call's text, why it is not all of it, and
-- its options, each with the answer it gives and the words omp has for it.
type Option = { label: string, raw: string, answer: { [string]: any } }
type Approval = { question: string, text: string, notice: string?, options: { Option } }

local function chars(text: string): number
	return utf8.len(text) or math.huge
end

local function approval_view(q: Question): Approval
	local question = "Allow " .. string.gsub(trim(Ask.visible(q.tool)), "%s+", " ") .. "?"
	local text: string = q.text
	local first, after = string.match(text, "^([^\n]*)\n?(.*)$")
	if first == "Allow tool: " .. q.tool then
		text = after :: string
	end
	text = Ask.visible(text)
	-- `Ask.dialog` clips a longer question, and it names the tool.
	local fits = chars(text) <= LIMIT.approval and chars(question) <= LIMIT.question
	local notices: { string } = {}
	if not fits then
		table.insert(notices, "Too long for the card to show it all")
	else
		local whole = if q.rest ~= nil then text .. "\nNot in omp's prompt:\n" .. Ask.visible(q.rest) else nil
		if whole ~= nil and chars(whole) <= LIMIT.approval then
			text = whole
		elseif whole ~= nil or q.rest_chars ~= nil then
			table.insert(notices, "omp shows only a part of this call here and in its pane")
		end
	end
	if q.masked then
		table.insert(notices, "Named secrets show as placeholders")
	end
	local options: { Option } = {}
	local function add(raw: string, answer: { [string]: any })
		local label = trim(Ask.visible(raw))
		-- `Ask.dialog` clips a longer label, and what it approves must show whole.
		if label ~= "" and chars(label) <= LIMIT.option then
			table.insert(options, { label = label, raw = raw, answer = answer })
		end
	end
	if fits then
		add("Approve", { approve = "once" })
	end
	add("Deny", { deny = true })
	if fits then
		if q.session ~= nil then
			add(q.session, { approve = "session" })
		end
		for _, grant in q.grants do
			add(grant.label, { approve = grant.scope, always = false })
			add(grant.alwaysLabel, { approve = grant.scope, always = true })
		end
	end
	return { question = question, text = text, notice = if #notices > 0 then table.concat(notices, " · ") else nil, options = options }
end

local function approval_dialog(q: Question): C.Dialog
	local view = approval_view(q)
	local read = new_read()
	read.selector, read.key = "card", q.id
	read.question, read.text, read.notice = view.question, Progress.clip(view.text, LIMIT.approval), view.notice
	for n, option in view.options do
		table.insert(read.items, option_item("card/o" .. (n - 1), n, option.label, false))
	end
	-- `Ask.dialog` takes the id from a tree, which an approval has none of.
	local dialog = Ask.dialog(read)
	dialog.ask = q.id
	return dialog
end

-- What the card shows of `q`, with a deck's verdicts so far; nil when the card
-- does not show it.
function QuestionView.dialog(q: Question, deck: Verdicts?): C.Dialog?
	if not QuestionView.supported(q) then
		return nil
	elseif q.kind == "approval" then
		return approval_dialog(q)
	elseif #q.cards > 0 then
		local to = if deck ~= nil and deck.id == q.id then deck.to else {}
		local read = Ask.read({ main = QuestionView.deck_tree(q, to) })
		return if read ~= nil then Ask.dialog(read) else nil
	end
	return form_dialog(q, QuestionView.spec(q) :: Form.Spec)
end

-- The answer for option `pick` (from 1) of an approval's dialog, or nil. One that
-- approves carries the sum of what the card showed, which omp's extension checks
-- against the call it holds. `sha256`: `tern.sha256`.
function QuestionView.approval(q: Question, pick: number, sha256: (string) -> string): any?
	if q.kind ~= "approval" or not QuestionView.supported(q) then
		return nil
	end
	local option = approval_view(q).options[pick]
	if option == nil then
		return nil
	end
	local answer = option.answer
	if answer.approve ~= nil then
		answer.seen = string.lower(sha256(q.text .. "\0" .. (q.rest or "") .. "\0" .. option.raw))
	end
	return answer
end

return QuestionView
