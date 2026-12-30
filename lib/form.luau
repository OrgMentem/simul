--!strict
-- omp 18.18's HTML ask form, parsed the way omp parses it.
-- Pure: `Form.parse(html)` returns what omp draws for the `ask` tool's `html`:
-- the tabs (`at` in omp's pages), each tab's fields and text lines, and the
-- fields in document order. It mirrors omp 18.18.8's own tree walk
-- (`packages/tui/src/html-form/parse.ts`, class `FormBuilder`) and page
-- builder, not a browser:
--   - the first `<form>` is the scope, else the whole document;
--   - tags omp skips (button, head, iframe, link, meta, noscript, script,
--     style, template, title) contribute nothing, not even their text;
--   - block tags and headings split text into blocks; `<br>` is a hard line
--     break and `<hr>` ends a block;
--   - a top-level `<fieldset>` starts a section titled by its first child
--     `<legend>`; a nested fieldset's legend becomes heading text and its
--     fields stay in the outer section;
--   - controls take their label from a wrapping `<label>` (whose text skips
--     the controls), else `<label for>` by id, else `aria-label`/`title`; a
--     text control with none falls back to its name with `_`/`-` as spaces;
--   - radio/checkbox controls group by type and name, in first-seen order;
--   - a single `<select>` with nothing selected picks its first enabled
--     option; input types button, file, image, reset and submit are ignored,
--     as are hidden inputs;
--   - a tab label is its section title, else the question name (`Ou`) of its
--     first field, else `Question N`, cut to 28 display columns with "…";
--     sections without fields fold into the next tab, trailing ones into the
--     last tab;
--   - a tab's `texts` are the lines of its text/heading blocks and its
--     ordered/unordered list items, whitespace collapsed; a table of controls
--     (a decision matrix) adds a line per row and names its unlabeled controls
--     from their column headers;
--   - as omp 19.4 does, a `<pre>` keeps its text (a Mermaid diagram its
--     source), a table of no controls its cells and header rows, and an
--     `<img>` or `<svg>` its alt text: a field's `lead` and `after` hold
--     them.
-- The HTML is read by a small tolerant tokenizer, not a browser: comments,
-- doctype, quoted/unquoted/valueless attributes, void and raw-text elements,
-- entity references (&amp; &lt; &gt; &quot; &apos; &nbsp; and numeric decimal
-- or hex; others stay as written), and the implied closes for `<p>`, `<li>`,
-- `<option>`, `<tr>` and `<td>`/`<th>`.
-- Not mirrored: an image's or a diagram's picture (omp draws it from a blob
-- the card cannot reach). `<p>` closes only when it is the innermost open
-- element, and unknown nesting shapes are tolerated.
--
-- The types are the contract the card uses; `value` is a text field's
-- default and "" for choices, and `options` holds choices only.

export type Option = { label: string, value: string, picked: boolean, disabled: boolean }

export type Field = {
	name: string,
	label: string,
	question: string,
	section: string,
	kind: "one" | "many" | "text",
	select: boolean,
	options: { Option },
	other: boolean,
	value: string,
	multiline: boolean,
	password: boolean,
	-- A text field's `placeholder` ("" for none): omp 19's card shows it in
	-- the field's fold while it is empty.
	placeholder: string,
	required: boolean,
	-- A text field's checks, as omp reads them (`type` lower case, "textarea"
	-- for a textarea; the numbers from `min`, `max`, `minlength`,
	-- `maxlength`; `pattern` as written). lib/form_answers.luau checks with them.
	type: string,
	min: number?,
	max: number?,
	minlength: number?,
	maxlength: number?,
	pattern: string?,
	-- The context omp 19.4's card shows above it in its question group
	-- (html-form/layout.ts `formLayout`): the blocks between the field
	-- before it (or its legend, or the section's start) and itself, in a
	-- `<fieldset>` and in loose content alike. Sections of context alone
	-- before the form's first field are omp's intro, not a field's.
	lead: { Lead },
	-- The context after it, up to the next section that holds a field: a
	-- section's blocks after its last field, then the sections of context
	-- alone that follow (omp draws them in the group before or after; the
	-- card shows the groups in one column, so the order is the same).
	after: { Lead },
}

-- One block of a field's `lead`: a line of text, a list's items (bullets, or
-- numbers when `ordered`), a `<pre>`'s text, a Mermaid diagram's source, a
-- table's cells by row (`head`: its header rows), or a picture's alt text.
export type Lead = {
	kind: string, -- "text", "list", "pre", "mermaid", "table" or "picture"
	text: string?,
	items: { string }?,
	ordered: boolean?,
	rows: { { string } }?,
	head: number?,
}

-- `Form.parse_parts` includes the section titles and content blocks. The
-- fixture uses them to draw the ask card's intro with its inline styles.
export type PartSpan = { text: string, style: string? }
export type PartBlock = { kind: string, spans: { PartSpan }, items: { { PartSpan } }, ordered: boolean?, heading: boolean?, field: number? }
-- `start`: the part's first block in its section, from 0 (omp keys a part
-- `s<index>`, or `s<index>.<start>` when it starts past the first block).
export type Part = { index: number, start: number, title: { PartSpan }, blocks: { PartBlock } }

export type Tab = {
	label: string,
	fields: { number },
	texts: { string },
	parts: { Part }?,
}

-- `closing`: omp made it of a reply's closing question (lib/transcript.luau `ask_form`).
export type Spec = { tabs: { Tab }, fields: { Field }, closing: boolean? }

local trim = require("./trim")

local TAB_COLUMNS = 28
local NBSP = "\194\160"

-- Tree -------------------------------------------------------------------

type Attrs = { [string]: string }

type Node = {
	element: boolean,
	name: string,
	text: string,
	attrs: Attrs,
	kids: { Node },
	parent: Node?,
}

local function new_element(name: string, attrs: Attrs): Node
	return { element = true, name = name, text = "", attrs = attrs, kids = {}, parent = nil }
end

local function new_text(text: string): Node
	return { element = false, name = "", text = text, attrs = {}, kids = {}, parent = nil }
end

local function is_space_byte(b: number): boolean
	return b == 32 or b == 9 or b == 10 or b == 11 or b == 12 or b == 13
end

-- Text ------------------------------------------------------------------

-- omp's own table (its packages/utils/src/dom/parser.ts, omp 19.9.0): the card's
-- text and names must be what omp draws.
local NAMED_ENTITIES: { [string]: string } = {
	AElig = "Æ", Aacute = "Á", Acirc = "Â", Agrave = "À", Aring = "Å", Atilde = "Ã", Auml = "Ä", Ccedil = "Ç",
	ETH = "Ð", Eacute = "É", Ecirc = "Ê", Egrave = "È", Euml = "Ë", Iacute = "Í", Icirc = "Î", Igrave = "Ì", Iuml = "Ï",
	Ntilde = "Ñ", Oacute = "Ó", Ocirc = "Ô", Ograve = "Ò", Oslash = "Ø", Otilde = "Õ", Ouml = "Ö", THORN = "Þ",
	Uacute = "Ú", Ucirc = "Û", Ugrave = "Ù", Uuml = "Ü", Yacute = "Ý", aacute = "á", acirc = "â", aelig = "æ",
	agrave = "à", aring = "å", atilde = "ã", auml = "ä", amp = "&", apos = "'", bull = "•", brvbar = "¦", ccedil = "ç",
	cedil = "¸", cent = "¢", copy = "©", deg = "°", curren = "¤", divide = "÷", emsp = "\226\128\131",
	ensp = "\226\128\130", euro = "€", eacute = "é", ecirc = "ê", egrave = "è", eth = "ð", euml = "ë", frac12 = "½",
	frac14 = "¼", frac34 = "¾", gt = ">", iacute = "í", icirc = "î", iexcl = "¡", igrave = "ì", iquest = "¿",
	iuml = "ï", hellip = "…", laquo = "«", ldquo = "“", lsquo = "‘", lt = "<", mdash = "—", macr = "¯", micro = "µ",
	middot = "·", nbsp = "\194\160", ndash = "–", ntilde = "ñ", oacute = "ó", ocirc = "ô", ograve = "ò", ordf = "ª",
	ordm = "º", oslash = "ø", otilde = "õ", ouml = "ö", para = "¶", pound = "£", plusmn = "±", quot = "\"", raquo = "»",
	rdquo = "”", reg = "®", rsquo = "’", sect = "§", shy = "\194\173", szlig = "ß", thorn = "þ", sup1 = "¹", sup2 = "²",
	sup3 = "³", thinsp = "\226\128\137", times = "×", trade = "™", uacute = "ú", ucirc = "û", ugrave = "ù", uml = "¨",
	uuml = "ü", yacute = "ý", yuml = "ÿ", yen = "¥",
}

local function decode_entities(s: string): string
	if not string.find(s, "&", 1, true) then
		return s
	end
	local out: { string } = {}
	local i = 1
	local n = #s
	while i <= n do
		local amp = string.find(s, "&", i, true)
		if amp == nil then
			table.insert(out, string.sub(s, i))
			break
		end
		if amp > i then
			table.insert(out, string.sub(s, i, amp - 1))
		end
		local decoded: string? = nil
		local next_i = amp + 1
		local semi = string.find(s, ";", amp + 1, true)
		if semi ~= nil and semi - amp <= 12 then
			local body = string.sub(s, amp + 1, semi - 1)
			if string.sub(body, 1, 1) == "#" then
				local code: number? = nil
				local first = string.sub(body, 2, 2)
				if first == "x" or first == "X" then
					local hex = string.sub(body, 3)
					if hex ~= "" and string.match(hex, "^%x+$") ~= nil then
						code = tonumber(hex, 16)
					end
				else
					local dec = string.sub(body, 2)
					if dec ~= "" and string.match(dec, "^%d+$") ~= nil then
						code = tonumber(dec, 10)
					end
				end
				if code ~= nil and code > 0 and code <= 0x10FFFF and not (code >= 0xD800 and code <= 0xDFFF) then
					decoded = utf8.char(code)
				elseif code == 0 then
					decoded = "\239\191\189"
				end
			else
				decoded = NAMED_ENTITIES[body] or NAMED_ENTITIES[string.lower(body)]
			end
			if decoded ~= nil then
				next_i = semi + 1
			end
		end
		if decoded ~= nil then
			table.insert(out, decoded)
		else
			table.insert(out, "&")
		end
		i = next_i
	end
	return table.concat(out)
end

-- Tokenizer -------------------------------------------------------------

local VOID: { [string]: boolean } = {
	area = true,
	base = true,
	br = true,
	col = true,
	embed = true,
	hr = true,
	img = true,
	input = true,
	link = true,
	meta = true,
	param = true,
	source = true,
	track = true,
	wbr = true,
}

local RAWTEXT: { [string]: boolean } = { script = true, style = true, textarea = true, title = true }

local P_ONLY: { [string]: boolean } = { p = true }
local LI_ONLY: { [string]: boolean } = { li = true }
local OPTION_ONLY: { [string]: boolean } = { option = true }
local OPTGROUP_ONLY: { [string]: boolean } = { option = true, optgroup = true }
local ROW_ONLY: { [string]: boolean } = { td = true, th = true, tr = true }
local CELL_ONLY: { [string]: boolean } = { td = true, th = true }
local SECTION_ROWS: { [string]: boolean } = {
	td = true,
	th = true,
	tr = true,
	thead = true,
	tbody = true,
	tfoot = true,
}
local CELL_PAIR: { [string]: boolean } = { dt = true, dd = true }
local HEADINGS_ONLY: { [string]: boolean } = {
	h1 = true,
	h2 = true,
	h3 = true,
	h4 = true,
	h5 = true,
	h6 = true,
}

-- A start tag that ends an open paragraph, as HTML does.
local CLOSES_P: { [string]: boolean } = {
	address = true,
	article = true,
	aside = true,
	blockquote = true,
	details = true,
	div = true,
	dl = true,
	fieldset = true,
	figcaption = true,
	figure = true,
	footer = true,
	form = true,
	h1 = true,
	h2 = true,
	h3 = true,
	h4 = true,
	h5 = true,
	h6 = true,
	header = true,
	hr = true,
	main = true,
	nav = true,
	ol = true,
	p = true,
	pre = true,
	section = true,
	table = true,
	ul = true,
}

-- Offset of the `</name` that ends a raw-text element, or nil.
local function find_raw_end(html: string, name: string, from: number): number?
	local at = from
	while true do
		local hit = string.find(html, "</", at, true)
		if hit == nil then
			return nil
		end
		local after = hit + 2
		local candidate = string.lower(string.sub(html, after, after + #name - 1))
		local boundary = string.byte(html, after + #name)
		if candidate == name and (boundary == nil or is_space_byte(boundary) or boundary == 62) then
			return hit
		end
		at = hit + 2
	end
end

local function read_raw_text(html: string, name: string, from: number): (string, number)
	local n = #html
	local close_at = find_raw_end(html, name, from)
	if close_at == nil then
		return string.sub(html, from), n + 1
	end
	local gt = string.find(html, ">", close_at, true)
	return string.sub(html, from, close_at - 1), (gt or n) + 1
end

local function parse_html(html: string): Node
	local root = new_element("#document", {})
	local stack: { Node } = { root }
	local n = #html
	local i = 1
	local text_start = 1

	local function top(): Node
		return stack[#stack]
	end

	local function push_text(raw: string)
		if raw == "" then
			return
		end
		local node = new_text(decode_entities(raw))
		node.parent = top()
		table.insert(top().kids, node)
	end

	local function flush_text(upto: number)
		if upto > text_start then
			push_text(string.sub(html, text_start, upto - 1))
		end
	end

	local function append_element(node: Node)
		node.parent = top()
		table.insert(top().kids, node)
	end

	local function close_top(names: { [string]: boolean })
		while #stack > 1 and names[top().name] do
			table.remove(stack)
		end
	end

	local function close_name(name: string)
		local found: number? = nil
		for k = #stack, 2, -1 do
			if stack[k].name == name then
				found = k
				break
			end
		end
		if found ~= nil then
			for _ = #stack, found :: number, -1 do
				table.remove(stack)
			end
		end
	end

	while i <= n do
		local lt = string.find(html, "<", i, true)
		if lt == nil then
			break
		end
		if string.sub(html, lt, lt + 3) == "<!--" then
			flush_text(lt)
			local close = string.find(html, "-->", lt + 4, true)
			i = if close == nil then n + 1 else close + 3
			text_start = i
		elseif string.sub(html, lt, lt + 1) == "<!" or string.sub(html, lt, lt + 1) == "<?" then
			flush_text(lt)
			local gt = string.find(html, ">", lt + 2, true)
			i = (gt or n) + 1
			text_start = i
		elseif string.sub(html, lt, lt + 1) == "</" then
			flush_text(lt)
			local j = lt + 2
			local start = j
			while j <= n do
				local b = string.byte(html, j)
				if is_space_byte(b) or b == 62 then
					break
				end
				j += 1
			end
			local name = string.lower(string.sub(html, start, j - 1))
			local gt = string.find(html, ">", j, true)
			i = (gt or n) + 1
			text_start = i
			if name ~= "" then
				close_name(name)
			end
		else
			local first = string.byte(html, lt + 1)
			if first ~= nil and ((first >= 65 and first <= 90) or (first >= 97 and first <= 122)) then
				flush_text(lt)
				local j = lt + 1
				local start = j
				while j <= n do
					local b = string.byte(html, j)
					if is_space_byte(b) or b == 62 or b == 47 then
						break
					end
					j += 1
				end
				local name = string.lower(string.sub(html, start, j - 1))
				local attrs: Attrs = {}
				local self_closing = false
				while j <= n do
					local b = string.byte(html, j)
					if is_space_byte(b) then
						j += 1
					elseif b == 62 then
						j += 1
						break
					elseif b == 47 then
						if string.byte(html, j + 1) == 62 then
							self_closing = true
							j += 2
							break
						end
						j += 1
					else
						local name_start = j
						while j <= n do
							local c = string.byte(html, j)
							if is_space_byte(c) or c == 61 or c == 62 or c == 47 then
								break
							end
							j += 1
						end
						local attr_name = string.lower(string.sub(html, name_start, j - 1))
						while j <= n and is_space_byte(string.byte(html, j)) do
							j += 1
						end
						local value = ""
						if j <= n and string.byte(html, j) == 61 then
							j += 1
							while j <= n and is_space_byte(string.byte(html, j)) do
								j += 1
							end
							local quote = if j <= n then string.byte(html, j) else 0
							if quote == 34 or quote == 39 then
								local close = string.find(html, string.char(quote), j + 1, true)
								value = string.sub(html, j + 1, (close or n + 1) - 1)
								j = (close or n) + 1
							else
								local value_start = j
								while j <= n do
									local c = string.byte(html, j)
									if is_space_byte(c) or c == 62 then
										break
									end
									j += 1
								end
								value = string.sub(html, value_start, j - 1)
							end
						end
						if attr_name ~= "" and attrs[attr_name] == nil then
							attrs[attr_name] = decode_entities(value)
						end
					end
				end
				-- Implied closes for the common cases.
				if CLOSES_P[name] then
					close_top(P_ONLY)
				end
				if name == "li" then
					close_top(LI_ONLY)
				elseif name == "option" then
					close_top(OPTION_ONLY)
				elseif name == "optgroup" then
					close_top(OPTGROUP_ONLY)
				elseif name == "tr" then
					close_top(ROW_ONLY)
				elseif name == "td" or name == "th" then
					close_top(CELL_ONLY)
				elseif name == "thead" or name == "tbody" or name == "tfoot" then
					close_top(SECTION_ROWS)
				elseif name == "dt" or name == "dd" then
					close_top(CELL_PAIR)
				elseif HEADINGS_ONLY[name] then
					close_top(HEADINGS_ONLY)
				end
				local node = new_element(name, attrs)
				if VOID[name] or self_closing then
					append_element(node)
					i = j
				elseif RAWTEXT[name] then
					append_element(node)
					local content, after = read_raw_text(html, name, j)
					if name == "textarea" or name == "title" then
						content = decode_entities(content)
					end
					if content ~= "" then
						local text_node = new_text(content)
						text_node.parent = node
						table.insert(node.kids, text_node)
					end
					i = after
				else
					append_element(node)
					table.insert(stack, node)
					i = j
				end
				text_start = i
			else
				i = lt + 1
			end
		end
	end
	flush_text(n + 1)
	return root
end

-- Elements --------------------------------------------------------------

local function each_element(node: Node, visit: (Node) -> ())
	for _, kid in node.kids do
		if kid.element then
			visit(kid)
			if kid.name ~= "template" then
				each_element(kid, visit)
			end
		end
	end
end

local function text_content(node: Node): string
	if not node.element then
		return node.text
	end
	local parts: { string } = {}
	for _, kid in node.kids do
		table.insert(parts, text_content(kid))
	end
	return table.concat(parts)
end

local function is_control(node: Node): boolean
	return node.element and (node.name == "input" or node.name == "select" or node.name == "textarea")
end

local function has_control(node: Node): boolean
	local found = false
	each_element(node, function(child)
		if not found and is_control(child) then
			found = true
		end
	end)
	return found
end

local function closest(node: Node, name: string): Node?
	local cur = node.parent
	while cur ~= nil do
		if cur.element and cur.name == name then
			return cur
		end
		cur = cur.parent
	end
	return nil
end

local function contains(ancestor: Node, node: Node): boolean
	local cur: Node? = node
	while cur ~= nil do
		if cur == ancestor then
			return true
		end
		cur = cur.parent
	end
	return false
end

-- Spans -----------------------------------------------------------------

type Span = { text: string, style: string? }

local function append_span(spans: { Span }, text: string, style: string?)
	if text == "" then
		return
	end
	local last = spans[#spans]
	if last ~= nil and last.style == style then
		last.text = last.text .. text
	else
		table.insert(spans, { text = text, style = style })
	end
end

-- Collapse whitespace like HTML layout: runs become one space, spaces next to
-- a hard break vanish, and the ends are trimmed.
local function collapse_spans(spans: { Span }): { Span }
	local out: { Span } = {}
	for _, span in spans do
		local text = string.gsub(span.text, NBSP, " ")
		text = string.gsub(text, "[\t\v\f\r ]+", " ")
		text = string.gsub(text, " \n", "\n")
		text = string.gsub(text, "\n ", "\n")
		append_span(out, text, span.style)
	end
	local first = out[1]
	if first ~= nil then
		first.text = string.gsub(first.text, "^[ \t\n\v\f\r]+", "")
	end
	local last = out[#out]
	if last ~= nil then
		last.text = string.gsub(last.text, "[ \t\n\v\f\r]+$", "")
	end
	local kept: { Span } = {}
	for _, span in out do
		if span.text ~= "" then
			table.insert(kept, span)
		end
	end
	return kept
end

local function spans_text(spans: { Span }): string
	local parts: { string } = {}
	for _, span in spans do
		table.insert(parts, span.text)
	end
	return table.concat(parts)
end

-- Whitespace collapsed to single spaces and trimmed (`IG` in omp).
local function collapse_text(text: string): string
	local compact = string.gsub(string.gsub(text, NBSP, " "), "[\t\n\v\f\r ]+", " ")
	local lead = string.gsub(compact, "^ ", "")
	local trimmed = string.gsub(lead, " $", "")
	return trimmed
end

-- Display columns -------------------------------------------------------

-- The code point at `i` and the bytes it takes; a byte that is not UTF-8
-- counts as a one-column character of its own.
local function decode_char(text: string, i: number): (number, number)
	local b = string.byte(text, i)
	if b < 0x80 then
		return b, 1
	end
	local size: number
	if b >= 0xC2 and b <= 0xDF then
		size = 2
	elseif b >= 0xE0 and b <= 0xEF then
		size = 3
	elseif b >= 0xF0 and b <= 0xF4 then
		size = 4
	else
		return -1, 1
	end
	if i + size - 1 > #text then
		return -1, 1
	end
	local code = b - (if size == 2 then 0xC0 elseif size == 3 then 0xE0 else 0xF0)
	for k = 1, size - 1 do
		local c = string.byte(text, i + k)
		if c < 0x80 or c > 0xBF then
			return -1, 1
		end
		code = code * 64 + (c - 0x80)
	end
	return code, size
end

-- Wide (East Asian, emoji) characters count as two columns.
local function char_width(code: number): number
	if code >= 0x1100 then
		if
			code <= 0x115F
			or (code >= 0x2E80 and code <= 0xA4CF)
			or (code >= 0xAC00 and code <= 0xD7A3)
			or (code >= 0xF900 and code <= 0xFAFF)
			or (code >= 0xFE30 and code <= 0xFE4F)
			or (code >= 0xFF00 and code <= 0xFF60)
			or (code >= 0xFFE0 and code <= 0xFFE6)
			or (code >= 0x1F300 and code <= 0x1FAFF)
			or (code >= 0x20000 and code <= 0x3FFFD)
		then
			return 2
		end
	end
	return 1
end

local function display_width(text: string): number
	local width = 0
	local i = 1
	while i <= #text do
		local code, size = decode_char(text, i)
		width += char_width(code)
		i += size
	end
	return width
end

-- Cut to `columns` display columns, with "…" as the last one.
local function truncate(text: string, columns: number): string
	if display_width(text) <= columns then
		return text
	end
	local out: { string } = {}
	local width = 0
	local limit = columns - 1
	local i = 1
	while i <= #text do
		local code, size = decode_char(text, i)
		local w = char_width(code)
		if width + w > limit then
			break
		end
		table.insert(out, string.sub(text, i, i + size - 1))
		width += w
		i += size
	end
	return table.concat(out) .. "…"
end

-- Parser ----------------------------------------------------------------

local SKIPPED: { [string]: boolean } = {
	button = true,
	head = true,
	iframe = true,
	link = true,
	meta = true,
	noscript = true,
	script = true,
	style = true,
	template = true,
	title = true,
}

local BLOCK: { [string]: boolean } = {
	address = true,
	article = true,
	aside = true,
	blockquote = true,
	dd = true,
	details = true,
	div = true,
	dl = true,
	dt = true,
	figure = true,
	figcaption = true,
	footer = true,
	header = true,
	li = true,
	main = true,
	nav = true,
	p = true,
	section = true,
}

local HEADING: { [string]: boolean } = {
	h1 = true,
	h2 = true,
	h3 = true,
	h4 = true,
	h5 = true,
	h6 = true,
	summary = true,
}

local STYLE_OF: { [string]: string } = {
	b = "strong",
	code = "code",
	em = "em",
	i = "em",
	kbd = "code",
	samp = "code",
	strong = "strong",
	tt = "code",
}

local IGNORED_INPUTS: { [string]: boolean } = {
	button = true,
	file = true,
	image = true,
	reset = true,
	submit = true,
}

type Block = {
	kind: string,
	spans: { Span },
	items: { { Span } },
	field: Field?,
	ordered: boolean?, -- an `<ol>` list
	heading: boolean?, -- a heading's text
	-- A `<pre>`'s text ("pre"), a Mermaid diagram's source ("mermaid"), a
	-- plain table's cells by row ("table", `head`: its header rows) and a
	-- picture's alt text ("picture": an `<img>` or `<svg>`).
	text: string?,
	rows: { { string } }?,
	head: number?,
	alt: string?,
	-- A radio or checkbox group whose later options come after other blocks
	-- of its section (text between options): the index just past the last.
	options_end: number?,
}

-- `fieldset`: a top-level `<fieldset>`, legend or not; false for the loose
-- content between fieldsets.
type Section = { title: { Span }, blocks: { Block }, fieldset: boolean }

type Ctx = {
	sections: { Section },
	fields: { Field },
	index_of: { [Field]: number },
	label_for: { [string]: Node },
	groups: { [string]: Field },
	-- Each group's section and field block, for `options_end`.
	group_at: { [string]: { section: Section, block: Block } },
	inline: { Span },
	section: Section,
	depth: number,
}

local function text_block(spans: { Span }): Block
	return { kind = "text", spans = spans, items = {}, field = nil }
end

local function list_block(items: { { Span } }, ordered: boolean?): Block
	return { kind = "list", spans = {}, items = items, field = nil, ordered = ordered }
end

-- omp 19.4's blocks for content beside the fields (its html-form `#h`):
-- a `<pre>` (a Mermaid diagram when it, or its one `<code>`, has the class
-- `mermaid` or `language-mermaid`), a picture, and a table of no controls.
local function pre_block(node: Node): Block
	local code: Node? = nil
	local elements = 0
	for _, kid in node.kids do
		if kid.element then
			elements += 1
			code = kid
		end
	end
	local classes = (node.attrs["class"] or "") .. " " .. (if elements == 1 and code ~= nil and code.name == "code" then code.attrs["class"] or "" else "")
	local text = text_content(node)
	for word in string.gmatch(string.lower(classes), "%S+") do
		if word == "mermaid" or word == "language-mermaid" then
			return { kind = "mermaid", spans = {}, items = {}, field = nil, text = trim(text) }
		end
	end
	text = string.gsub(text, "^\n", "")
	text = string.match(text, "^.*%S") or ""
	return { kind = "pre", spans = {}, items = {}, field = nil, text = text }
end

local function picture_block(alt: string): Block
	return { kind = "picture", spans = {}, items = {}, field = nil, alt = collapse_text(alt) }
end

local function flush(ctx: Ctx, heading: boolean?)
	local spans = collapse_spans(ctx.inline)
	ctx.inline = {}
	if #spans > 0 then
		local block = text_block(spans)
		block.heading = heading
		table.insert(ctx.section.blocks, block)
	end
end

local function start_section(ctx: Ctx, title: { Span }, is_fieldset: boolean)
	if #ctx.section.blocks == 0 and #ctx.section.title == 0 then
		ctx.section.title = title
		ctx.section.fieldset = is_fieldset
		return
	end
	local section: Section = { title = title, blocks = {}, fieldset = is_fieldset }
	ctx.section = section
	table.insert(ctx.sections, section)
end

local function name_label(name: string): { Span }
	if name == "" then
		return {}
	end
	return { { text = string.gsub(name, "[_%-]+", " "), style = nil } }
end

local function spans_of(node: Node): { Span }
	local spans: { Span } = {}

	local function visit(current: Node, style: string?)
		if not current.element then
			append_span(spans, current.text, style)
			return
		end
		local tag = current.name
		if SKIPPED[tag] or tag == "input" or tag == "select" or tag == "textarea" or tag == "svg" then
			return
		end
		if tag == "br" then
			append_span(spans, "\n", nil)
			return
		end
		if tag == "img" then
			append_span(spans, current.attrs["alt"] or "", style)
			return
		end
		if BLOCK[tag] or HEADING[tag] then
			append_span(spans, " ", nil)
		end
		local next_style = STYLE_OF[tag] or style
		for _, kid in current.kids do
			visit(kid, next_style)
		end
	end

	for _, kid in node.kids do
		visit(kid, nil)
	end
	return collapse_spans(spans)
end

local function add_field(ctx: Ctx, field: Field): Block
	table.insert(ctx.fields, field)
	ctx.index_of[field] = #ctx.fields
	local block: Block = { kind = "field", spans = {}, items = {}, field = field }
	table.insert(ctx.section.blocks, block)
	return block
end

local function new_field(kind: "one" | "many" | "text"): Field
	return {
		name = "",
		label = "",
		question = "",
		section = "",
		kind = kind,
		select = false,
		options = {},
		other = false,
		value = "",
		multiline = false,
		password = false,
		placeholder = "",
		required = false,
		type = "",
		lead = {},
		after = {},
	}
end

-- A numeric attribute as omp reads it (`yu`): nil when absent, blank or not
-- a finite number.
local function number_attr(node: Node, name: string): number?
	local raw = node.attrs[name]
	if raw == nil or string.find(raw, "%S") == nil then
		return nil
	end
	local n = tonumber(trim(raw))
	if n == nil or n ~= n or n == math.huge or n == -math.huge then
		return nil
	end
	return n
end

local function detached_label(ctx: Ctx, control: Node): { Span }
	local id = control.attrs["id"]
	if id ~= nil and id ~= "" then
		local found = ctx.label_for[id]
		if found ~= nil then
			return spans_of(found)
		end
	end
	local text = control.attrs["aria-label"]
	if text == nil then
		text = control.attrs["title"]
	end
	if text ~= nil and text ~= "" then
		return collapse_spans({ { text = text, style = nil } })
	end
	return {}
end

local walk: (Ctx, Node, string?) -> () = nil :: any
local children: (Ctx, Node, string?) -> () = nil :: any

local function control(ctx: Ctx, node: Node, wrapping: { Span }?)
	flush(ctx)
	local label: { Span } = if wrapping ~= nil and #wrapping > 0 then wrapping else detached_label(ctx, node)
	local name = node.attrs["name"] or ""
	local required = node.attrs["required"] ~= nil
	local tag = node.name
	if tag == "select" then
		local multi = node.attrs["multiple"] ~= nil
		local options: { Option } = {}
		each_element(node, function(option)
			if option.name == "option" then
				local text = collapse_text(text_content(option))
				local raw = option.attrs["value"]
				table.insert(
					options,
					{
						label = text,
						value = if raw ~= nil then raw else text,
						picked = option.attrs["selected"] ~= nil,
						disabled = option.attrs["disabled"] ~= nil,
					}
				)
			end
		end)
		-- A single select always has a selection: the first enabled option.
		if not multi then
			local picked = false
			for _, option in options do
				if option.picked then
					picked = true
					break
				end
			end
			if not picked then
				for _, option in options do
					if not option.disabled then
						option.picked = true
						break
					end
				end
			end
		end
		local field = new_field(if multi then "many" else "one")
		field.name = name
		field.label = spans_text(label)
		field.select = true
		field.options = options
		field.required = required
		add_field(ctx, field)
		return
	end
	if tag == "textarea" then
		local value = text_content(node)
		if string.sub(value, 1, 2) == "\r\n" then
			value = string.sub(value, 3)
		elseif string.sub(value, 1, 1) == "\n" then
			value = string.sub(value, 2)
		end
		local field = new_field("text")
		field.name = name
		field.label = spans_text(if #label > 0 then label else name_label(name))
		field.value = value
		field.multiline = true
		field.placeholder = node.attrs["placeholder"] or ""
		field.required = required
		field.type = "textarea"
		field.minlength = number_attr(node, "minlength")
		field.maxlength = number_attr(node, "maxlength")
		add_field(ctx, field)
		return
	end
	local input_type = string.lower(node.attrs["type"] or "text")
	if IGNORED_INPUTS[input_type] then
		return
	end
	local raw_value = node.attrs["value"]
	if input_type == "hidden" then
		return
	end
	if input_type == "radio" or input_type == "checkbox" then
		local option: Option = {
			label = if #label > 0 then spans_text(label) else (if raw_value ~= nil then raw_value else name),
			value = if raw_value ~= nil then raw_value else "on",
			picked = node.attrs["checked"] ~= nil,
			disabled = node.attrs["disabled"] ~= nil,
		}
		local key = input_type .. "\0" .. name
		local group = ctx.groups[key]
		if group ~= nil then
			table.insert(group.options, option)
			group.required = group.required or required
			-- Text between a group's options stays on the group's tab (omp
			-- 18.18.9's `optionsEnd`).
			local at = ctx.group_at[key]
			local blocks = ctx.section.blocks
			if at ~= nil and at.section == ctx.section and blocks[#blocks] ~= at.block then
				at.block.options_end = #blocks
			end
			return
		end
		local created = new_field(if input_type == "checkbox" then "many" else "one")
		created.name = name
		created.options = { option }
		created.required = required
		ctx.groups[key] = created
		ctx.group_at[key] = { section = ctx.section, block = add_field(ctx, created) }
		return
	end
	local field = new_field("text")
	field.name = name
	field.label = spans_text(if #label > 0 then label else name_label(name))
	field.value = raw_value or ""
	field.password = input_type == "password"
	field.placeholder = node.attrs["placeholder"] or ""
	field.required = required
	field.type = input_type
	field.min = number_attr(node, "min")
	field.max = number_attr(node, "max")
	field.minlength = number_attr(node, "minlength")
	field.maxlength = number_attr(node, "maxlength")
	field.pattern = node.attrs["pattern"]
	add_field(ctx, field)
end

local function label_el(ctx: Ctx, node: Node, style: string?)
	local target = node.attrs["for"]
	if target ~= nil and target ~= "" and ctx.label_for[target] == node then
		return
	end
	local controls: { Node } = {}
	each_element(node, function(child)
		if is_control(child) then
			table.insert(controls, child)
		end
	end)
	if #controls == 0 then
		children(ctx, node, style)
		return
	end
	flush(ctx)
	local spans = spans_of(node)
	for _, child in controls do
		control(ctx, child, spans)
	end
end

local function fieldset(ctx: Ctx, node: Node)
	flush(ctx)
	local legend: Node? = nil
	for _, kid in node.kids do
		if kid.element and kid.name == "legend" then
			legend = kid
			break
		end
	end
	if ctx.depth > 0 then
		-- A nested fieldset stays in the outer section; its legend is a heading.
		if legend ~= nil then
			walk(ctx, legend, nil)
		end
	else
		start_section(ctx, if legend ~= nil then spans_of(legend) else {}, true)
	end
	ctx.depth += 1
	for _, kid in node.kids do
		if kid ~= legend then
			walk(ctx, kid, nil)
		end
	end
	flush(ctx)
	ctx.depth -= 1
	if ctx.depth == 0 then
		start_section(ctx, {}, false)
	end
end

local function list_el(ctx: Ctx, node: Node)
	flush(ctx)
	if has_control(node) then
		-- A list of controls is layout, not content: walk it as flow.
		children(ctx, node, nil)
		flush(ctx)
		return
	end
	local items: { { Span } } = {}
	for _, kid in node.kids do
		if kid.element and kid.name == "li" then
			local spans = spans_of(kid)
			if #spans > 0 then
				table.insert(items, spans)
			end
		end
	end
	if #items > 0 then
		table.insert(ctx.section.blocks, list_block(items, node.name == "ol"))
	end
end

local function table_rows(node: Node): { Node }
	local rows: { Node } = {}
	local function scan(current: Node)
		for _, kid in current.kids do
			if kid.element and kid.name ~= "table" then
				if kid.name == "tr" then
					table.insert(rows, kid)
				end
				scan(kid)
			end
		end
	end
	scan(node)
	return rows
end

local function row_cells(row: Node): { Node }
	local cells: { Node } = {}
	for _, kid in row.kids do
		if kid.element and (kid.name == "td" or kid.name == "th") then
			table.insert(cells, kid)
		end
	end
	return cells
end

local function all_th(cells: { Node }): boolean
	for _, cell in cells do
		if cell.name ~= "th" then
			return false
		end
	end
	return true
end

local function table_el(ctx: Ctx, node: Node)
	flush(ctx)
	if not has_control(node) then
		-- A table of content: its cells' text by row; its header rows are
		-- the leading ones in a `<thead>` or of `<th>` cells only.
		local rows = table_rows(node)
		local cells: { { string } } = {}
		local any = false
		for _, row in rows do
			local line: { string } = {}
			for _, cell in row_cells(row) do
				table.insert(line, collapse_text(spans_text(spans_of(cell))))
			end
			any = any or #line > 0
			table.insert(cells, line)
		end
		local head = 0
		while head < #rows and (closest(rows[head + 1], "thead") ~= nil or all_th(row_cells(rows[head + 1]))) do
			head += 1
		end
		if any then
			table.insert(ctx.section.blocks, { kind = "table", spans = {}, items = {}, field = nil, rows = cells, head = head })
		else
			-- An empty table draws nothing, but it still ends the text a
			-- field after it takes its name from, as before omp 19.4 (an
			-- older omp's tab labels; lib/form_answers.luau matches them).
			table.insert(ctx.section.blocks, { kind = "other", spans = {}, items = {}, field = nil })
		end
		return
	end
	local rows = table_rows(node)
	-- A table of controls (a decision matrix): each row's text becomes a line
	-- and each unlabeled control borrows its column header as its label.
	local header: { { Span } } = {}
	for _, row in rows do
		local cells = row_cells(row)
		if all_th(cells) and not has_control(row) then
			local spans: { { Span } } = {}
			for _, cell in cells do
				table.insert(spans, spans_of(cell))
			end
			header = spans
		else
			local text: { Span } = {}
			for _, cell in cells do
				if not has_control(cell) then
					local spans = spans_of(cell)
					if #spans > 0 then
						if #text > 0 then
							append_span(text, " · ", nil)
						end
						for _, span in spans do
							append_span(text, span.text, span.style)
						end
					end
				end
			end
			if #text > 0 then
				table.insert(ctx.section.blocks, text_block(text))
			end
			for column, cell in cells do
				each_element(cell, function(child)
					if is_control(child) then
						local own = closest(child, "label")
						local spans: { Span }
						if own ~= nil and contains(cell, own) then
							spans = spans_of(own)
						else
							spans = spans_of(cell)
						end
						control(ctx, child, if #spans > 0 then spans else (header[column] or {}))
					end
				end)
			end
		end
	end
end

walk = function(ctx: Ctx, node: Node, style: string?)
	if not node.element then
		append_span(ctx.inline, node.text, style)
		return
	end
	local tag = node.name
	if SKIPPED[tag] then
		return
	end
	if tag == "br" then
		append_span(ctx.inline, "\n", nil)
		return
	end
	if tag == "hr" then
		flush(ctx)
		return
	end
	if tag == "input" or tag == "select" or tag == "textarea" then
		control(ctx, node, nil)
		return
	end
	if tag == "label" then
		label_el(ctx, node, style)
		return
	end
	if tag == "fieldset" then
		fieldset(ctx, node)
		return
	end
	if tag == "legend" then
		flush(ctx)
		children(ctx, node, style)
		flush(ctx)
		return
	end
	if tag == "ul" or tag == "ol" then
		list_el(ctx, node)
		return
	end
	if tag == "pre" then
		flush(ctx)
		table.insert(ctx.section.blocks, pre_block(node))
		return
	end
	if tag == "table" then
		table_el(ctx, node)
		return
	end
	if tag == "img" then
		local src = node.attrs["src"]
		if src == nil then
			return
		end
		local trimmed = string.gsub(src, "^[ \t\n\v\f\r]+", "")
		trimmed = string.gsub(trimmed, "[ \t\n\v\f\r]+$", "")
		if trimmed == "" then
			return
		end
		flush(ctx)
		table.insert(ctx.section.blocks, picture_block(node.attrs["alt"] or ""))
		return
	end
	if tag == "svg" then
		flush(ctx)
		local alt = node.attrs["aria-label"]
		if alt == nil or string.find(alt, "%S") == nil then
			alt = ""
			for _, kid in node.kids do
				if kid.element and kid.name == "title" then
					alt = text_content(kid)
					break
				end
			end
		end
		table.insert(ctx.section.blocks, picture_block(alt :: string))
		return
	end
	if HEADING[tag] then
		flush(ctx)
		children(ctx, node, style)
		flush(ctx, true)
		return
	end
	if BLOCK[tag] then
		flush(ctx)
		children(ctx, node, style)
		flush(ctx)
		return
	end
	children(ctx, node, STYLE_OF[tag] or style)
end

children = function(ctx: Ctx, node: Node, style: string?)
	for _, kid in node.kids do
		walk(ctx, kid, style)
	end
end

-- omp's `Other` rule: a choice of two or more options, not a select, with no
-- option of its own whose label starts with "other".
local function starts_with_other(text: string): boolean
	local i = 1
	while i <= #text do
		local b = string.byte(text, i)
		if is_space_byte(b) then
			i += 1
		elseif string.sub(text, i, i + 1) == NBSP then
			i += 2
		else
			break
		end
	end
	if string.lower(string.sub(text, i, i + 4)) ~= "other" then
		return false
	end
	local next_byte = string.byte(text, i + 5)
	if next_byte == nil then
		return true
	end
	return string.match(string.char(next_byte), "[%w_]") == nil
end

local function find_first(node: Node, name: string): Node?
	for _, kid in node.kids do
		if kid.element then
			if kid.name == name then
				return kid
			end
			if kid.name ~= "template" then
				local found = find_first(kid, name)
				if found ~= nil then
					return found
				end
			end
		end
	end
	return nil
end

type Built = { sections: { Section }, fields: { Field }, index_of: { [Field]: number } }

local function build(root: Node): Built
	local ids: { [string]: boolean } = {}
	each_element(root, function(node)
		if is_control(node) then
			local id = node.attrs["id"]
			if id ~= nil and id ~= "" then
				ids[id] = true
			end
		end
	end)
	local label_for: { [string]: Node } = {}
	each_element(root, function(node)
		if node.name ~= "label" then
			return
		end
		local target = node.attrs["for"]
		if target ~= nil and target ~= "" and ids[target] and label_for[target] == nil then
			label_for[target] = node
		end
	end)
	local section: Section = { title = {}, blocks = {}, fieldset = false }
	local ctx: Ctx = {
		sections = { section },
		fields = {},
		index_of = {},
		label_for = label_for,
		groups = {},
		group_at = {},
		inline = {},
		section = section,
		depth = 0,
	}
	children(ctx, root, nil)
	flush(ctx)
	for _, field in ctx.fields do
		if field.kind ~= "text" and not field.select and #field.options >= 2 then
			local found = false
			for _, option in field.options do
				if starts_with_other(option.label) then
					found = true
					break
				end
			end
			field.other = not found
		end
	end
	local kept: { Section } = {}
	for _, item in ctx.sections do
		if #item.blocks > 0 or #item.title > 0 then
			table.insert(kept, item)
		end
	end
	return { sections = kept, fields = ctx.fields, index_of = ctx.index_of }
end

-- One block of context as a field's `lead` or `after` shows it; nil for a
-- block that shows nothing (a blank line, an empty list).
local function lead_of(block: Block): Lead?
	if block.kind == "text" then
		local line = collapse_text(spans_text(block.spans))
		return if line ~= "" then { kind = "text", text = line } else nil
	elseif block.kind == "list" then
		local items: { string } = {}
		for _, spans in block.items do
			local line = collapse_text(spans_text(spans))
			if line ~= "" then
				table.insert(items, line)
			end
		end
		return if #items > 0 then { kind = "list", items = items, ordered = block.ordered } else nil
	elseif block.kind == "pre" or block.kind == "mermaid" then
		return { kind = block.kind, text = block.text }
	elseif block.kind == "table" then
		return { kind = "table", rows = block.rows, head = block.head }
	elseif block.kind == "picture" then
		return { kind = "picture", text = block.alt }
	end
	return nil
end

-- omp's `Ou`: each field's question name; and each field's `lead` and
-- `after`.
local function fill_questions(sections: { Section })
	local last: Field? = nil
	for _, section in sections do
		local title = spans_text(section.title)
		local previous = ""
		local lead: { Lead } = {}
		local holds = false
		for _, block in section.blocks do
			if block.kind == "field" then
				holds = true
				break
			end
		end
		-- A section of context alone after a field: its legend comes first
		-- (a section that holds a field shows its legend as the group's).
		local heading = collapse_text(title)
		if last ~= nil and not holds and heading ~= "" then
			table.insert(lead, { kind = "text", text = heading })
		end
		for _, block in section.blocks do
			local field = block.field
			if block.kind == "field" and field ~= nil then
				local lone = ""
				if field.kind ~= "text" and #field.options == 1 then
					lone = field.options[1].label
				end
				field.section = title
				field.lead = lead
				lead = {}
				last = field
				local name = field.label
				if name == "" then
					name = previous
				end
				if name == "" then
					name = title
				end
				if name == "" then
					name = lone
				end
				if name == "" then
					name = field.name
				end
				field.question = collapse_text(name)
				previous = ""
			else
				previous = if block.kind == "text" then spans_text(block.spans) else ""
				local entry = lead_of(block)
				if entry ~= nil then
					table.insert(lead, entry)
				end
			end
		end
		-- Context left after a section's last field, or a whole section of
		-- context alone after one, follows the field before it. Before the
		-- form's first field it is omp's intro, which the card reads from
		-- omp's own tree.
		if last ~= nil then
			for _, entry in lead do
				table.insert(last.after, entry)
			end
		end
	end
end

-- omp's `at` (its `buildTabs`): sections split into tabs at each section
-- that holds a field; sections of text alone join the next tab, or the last.
-- In a form with two or more sections that hold fields, the loose content
-- between fieldsets gets one tab per field, each with the text before it
-- (omp 18.18.9, "give ask questions outside a fieldset their own Tern tab";
-- a probe on omp 18.22.2, 2026-11-18, drew two loose text fields after three
-- fieldsets as two tabs). A part is blocks `first` to `last` of a section.
type TabPart = { section: number, first: number, last: number }
type PendingTab = { label: string, parts: { TabPart }, fields: { number } }

local function build_tabs(sections: { Section }, fields: { Field }, index_of: { [Field]: number }, with_parts: boolean): { Tab }
	local holding = 0
	for _, section in sections do
		for _, block in section.blocks do
			if block.kind == "field" then
				holding += 1
				break
			end
		end
	end
	local tabbed = holding > 1
	local tabs: { PendingTab } = {}
	local pending: { TabPart } = {}
	for index, section in sections do
		local count = #section.blocks
		-- The field blocks, each with the last block its tab takes.
		local field_at: { { at: number, through: number } } = {}
		for at, block in section.blocks do
			if block.kind == "field" and block.field ~= nil then
				table.insert(field_at, { at = at, through = math.max(at, block.options_end or 0) })
			end
		end
		if #field_at == 0 then
			table.insert(pending, { section = index, first = 1, last = count })
			continue
		end
		-- Where each tab of this section ends: after each loose field (and the
		-- text between a group's options), never past the next field; the
		-- last one at the section's end.
		local cuts: { number } = {}
		if tabbed and not section.fieldset then
			for nth, item in field_at do
				local next_field = field_at[nth + 1]
				table.insert(cuts, if next_field ~= nil then math.min(item.through, next_field.at - 1) else item.through)
			end
		end
		if #cuts == 0 then
			table.insert(cuts, count)
		end
		cuts[#cuts] = count
		local title = collapse_text(spans_text(section.title))
		local first = 1
		for _, cut in cuts do
			local field_indexes: { number } = {}
			for at = first, cut do
				local field = section.blocks[at].field
				if section.blocks[at].kind == "field" and field ~= nil then
					table.insert(field_indexes, index_of[field])
				end
			end
			local label = title
			if label == "" and #field_indexes > 0 then
				label = fields[field_indexes[1]].question
			end
			if label == "" then
				label = "Question " .. tostring(#tabs + 1)
			end
			local parts: { TabPart } = pending
			table.insert(parts, { section = index, first = first, last = cut })
			table.insert(tabs, { label = truncate(label, TAB_COLUMNS), parts = parts, fields = field_indexes })
			pending = {}
			first = cut + 1
		end
	end
	if #pending > 0 then
		if #tabs > 0 then
			for _, item in pending do
				table.insert(tabs[#tabs].parts, item)
			end
		else
			local only: PendingTab = { label = "", parts = pending, fields = {} }
			table.insert(tabs, only)
		end
	end
	local out: { Tab } = {}
	for _, tab in tabs do
		local texts: { string } = {}
		local parts: { Part }? = if with_parts then {} else nil
		for _, slice in tab.parts do
			local index = slice.section
			local part: Part? = nil
			if parts ~= nil then
				part = { index = index, start = slice.first - 1, title = sections[index].title, blocks = {} }
				table.insert(parts, part :: Part)
			end
			for at = slice.first, slice.last do
				local block = sections[index].blocks[at]
				if part ~= nil then
					local field = block.field
					table.insert(part.blocks, {
						kind = block.kind,
						spans = block.spans,
						items = block.items,
						ordered = block.ordered,
						heading = block.heading,
						field = if field ~= nil then index_of[field] else nil,
					})
				end
				if block.kind == "text" then
					local line = collapse_text(spans_text(block.spans))
					if line ~= "" then
						table.insert(texts, line)
					end
				elseif block.kind == "list" then
					for _, item in block.items do
						local line = collapse_text(spans_text(item))
						if line ~= "" then
							table.insert(texts, line)
						end
					end
				end
			end
		end
		table.insert(out, { label = tab.label, fields = tab.fields, texts = texts, parts = parts })
	end
	return out
end

local Form = {}

local function parse(html: string, with_parts: boolean): Spec?
	local root = parse_html(html)
	local scope = find_first(root, "form") or root
	local built = build(scope)
	if #built.fields == 0 then
		return nil
	end
	fill_questions(built.sections)
	return { tabs = build_tabs(built.sections, built.fields, built.index_of, with_parts), fields = built.fields }
end

-- What omp draws for `html`: the first `<form>`'s tabs and fields, or nil when
-- it holds no field.
function Form.parse(html: string): Spec?
	return parse(html, false)
end

-- `Form.parse` with the section blocks for the fixture's ask card.
function Form.parse_parts(html: string): Spec?
	return parse(html, true)
end

-- How many bytes of prose a form needs before it counts as holding its own
-- context: a `<p>Pick one.</p>` does not, `<p>Sessions live in memory and
-- are lost on restart.</p>` does.
local CONTEXT_BYTES = 40

local function has_block(leads: { Lead }): boolean
	for _, block in leads do
		if block.kind ~= "text" and block.kind ~= "list" then
			return true
		end
	end
	return false
end

-- Whether `spec` (Form.parse) says more than its questions: its tabs' text
-- lines (paragraphs, headings, list items) reach CONTEXT_BYTES, or a field
-- has a table, a `<pre>`, a diagram or a picture above or below it. The
-- asking card then folds the agent's text before the ask (lib/v_ask_posts.luau).
function Form.has_context(spec: Spec): boolean
	local bytes = 0
	for _, tab in spec.tabs do
		for _, line in tab.texts do
			bytes += #line
		end
	end
	if bytes >= CONTEXT_BYTES then
		return true
	end
	for _, field in spec.fields do
		if has_block(field.lead) or has_block(field.after) then
			return true
		end
	end
	return false
end

return Form
