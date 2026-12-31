--!strict
-- The card's answers to an omp 19 ask form (lib/ask.luau).
-- Simul validates the answers locally and sends them together at Submit.
--
-- A store per pane (`State`) holds every field of the form as the `ask`
-- call's `html` sets it (lib/form.luau). Each field keeps the pane's latest
-- read and, apart from it, only what you changed on the card (`Changes`): per
-- option on or off, per note, Other's text, a text field's text. The card
-- shows the changes on the read.
-- The card shows the store (`FormAnswers.dialog`) in place of the dialog the
-- list read, and nothing goes to omp per change. At Submit the card checks
-- the form as omp does (`check`); with no error it sends your changes
-- (`target`) as one `answer` record, and the window applies them to omp's
-- form as it then is, touches nothing else, and presses Submit (lib/ask.luau `Ask.converge`). omp's Submit is
-- the last check: a refusal with errors on omp's fields drops the store, and
-- the card shows omp's form, which then holds the card's answers. Any other
-- refusal keeps the store for another Submit.
--
-- A question from omp's record (`recorded`) needs no such read: the record
-- gives the form whole, and Submit sends every field as the card shows it
-- (`answer`), with `set` on those the person touched. omp keeps the pane's own
-- answer for the rest. As in omp's dialog, a broken rule stops only the first
-- Submit: the pane may hold what the card misses.
--
-- Pure apart from `FormAnswers.source`, which the roster sets: the whole form
-- of the pane's open ask (lib/transcript.luau `Transcript.ask_form`, or the
-- fixture's). Without one, the form is the one the pane shows, when that is
-- whole (`of_pane`).

local C = require("./contracts")
local Ask = require("./ask")
local Form = require("./form")
local simul = require("./simul")
local Progress = require("./progress")
local OmpWords = require("./omp_words")

local FormAnswers = {}

local LIMIT = C.LIMIT

-- What a field holds: the picked options (by number), Other's typed answer
-- and whether Other is picked, a text field's text, and the note on each
-- option (by option number as a string, as C.FormField's).
export type Value = {
	picks: { [number]: boolean },
	other: boolean,
	own: string,
	text: string,
	notes: { [string]: string },
}

-- What you changed on the card: `picks` by option number (true on, false
-- off), Other's text ("" turns Other off), a text field's text, and notes by
-- option number as a string ("" removes one). A change you take back (the
-- card then shows what the pane has) is dropped.
type Changes = {
	picks: { [number]: boolean },
	own: string?,
	text: string?,
	notes: { [string]: string },
}

type FieldState = {
	pane: Value, -- the pane's latest read
	disabled: { boolean }?, -- by option number, including folded pills
	known: boolean,
	summary: boolean?, -- the pane showed folded text instead of its full value
	unseen: boolean?, -- so many ticks that omp's pills may leave one out
	pane_error: string?,
	ch: Changes?,
	error: string?, -- the card's own Submit check
	pending_other: boolean?, -- opening Other previews a pick, but is not a change
}

type Review = {
	answers: { { k: string, v: string } },
	notice: string?,
	rows: { [number]: number }, -- where each known field appears in `answers`
}

export type State = {
	spec: Form.Spec,
	tab: number, -- 1..#tabs; #tabs + 1 is the Review
	fields: { [number]: FieldState }, -- by the spec's field index
	-- The pane's Review, with newer field answers over its rows.
	review: Review?,
	truth: C.Dialog?, -- the dialog the list read from the pane
	key: string, -- the form's key (`key_of`): a new ask's form has another
	-- The agent's omp session and when its wait began, and whether a list
	-- lacked its pane since (`sync`).
	session: string?,
	feed: string?,
	since: number?,
	missed: boolean?,
	path_session: string?, -- the session mark on this store's first draw
	-- A Submit went out: the pane may hold what it sent before a list shows
	-- it, so a change taken back is sent, not dropped.
	sent: boolean?,
	-- The record of a Submit or Cancel with no outcome yet, and whether one went
	-- through (lib/field.luau `form_ended`).
	sent_id: string?,
	went: boolean?,
	-- A Submit was on its way at a reload, which forgets its record.
	unsure: boolean?,
	-- omp 19's card: `spec` holds every field in one tab (`FormAnswers.start`).
	flat: boolean?,
	-- `spec` is the form as the pane shows it (`of_pane`).
	of_pane: boolean?,
	-- The question came from omp's record. `flagged`: its errors were shown and
	-- nothing changed since, so the next Submit goes out with them.
	recorded: boolean?,
	flagged: boolean?,
}

-- One changed field of the Submit record (`FormAnswers.target`). `t`: its
-- tab; `j`: its place in the tab; `f`: its index in the whole form (0-based,
-- as omp's `edit:<f>`); `picks` and `off`: the option numbers to tick and to
-- untick; `own`, `text`, `notes`: as `Changes`; `labels`: the options' labels
-- (omp's note says "Note for <label>").
export type TargetField = {
	t: number,
	j: number,
	f: number,
	kind: string,
	multi: boolean,
	picks: { number },
	off: { number },
	own: string?,
	text: string?,
	notes: { [string]: string },
	labels: { string },
}
-- `changes`, not `fields`: a window or roster from before a reload finds no
-- list it knows and refuses.
export type Target = { ask: string?, tabs: { string }, changes: { TargetField } }

-- The whole form of a pane's open ask, or nil (set by the roster). `ask`: the id
-- of the ask the pane shows (C.ask_id), so another ask's form does not stand in.
FormAnswers.source = function(_pane: number, _ask: string?): Form.Spec?
	return nil
end

-- What a required field without an answer says on a recorded question's card.
local EMPTY_HERE = "Empty here. If the pane has an answer, Submit again sends it."

-- Only a record's id is 16 hex characters; the roots omp draws have names.
local function from_record(dialog: C.Dialog?): boolean
	local id = C.ask_id(dialog)
	return id ~= nil and #id == 16 and string.find(id, "^%x+$") ~= nil
end

function FormAnswers.recorded(state: State): boolean
	return state.recorded == true
end

local function clip_option(text: string): string
	return simul.clip(text, LIMIT.option)
end

local function tab_count(state: State): number
	return #state.spec.tabs
end

local function field_label(field: Form.Field): string
	if field.label ~= "" then
		-- omp marks a required field's label with " *".
		return if field.required then field.label .. " *" else field.label
	end
	return field.section
end

local function new_value(field: Form.Field): Value
	local picks: { [number]: boolean } = {}
	for i, option in field.options do
		if option.picked then
			picks[i] = true
		end
	end
	return { picks = picks, other = false, own = "", text = field.value, notes = {} }
end

local function trim(text: string): string
	return string.match(text, "^%s*(.-)%s*$") or text
end

-- The answer omp's Review shows for a field (omp's `Xye` over its data), in
-- omp's words (OmpWords.mask, OmpWords.OTHER).
local function answer_text(field: Form.Field, value: Value, disabled: { boolean }?): string
	if field.kind == "text" then
		if field.password then
			return OmpWords.mask(value.text)
		end
		return (string.gsub(value.text, "%s+", " "))
	end
	local parts: { string } = {}
	for i, option in field.options do
		if value.picks[i] and not option.disabled and not (disabled ~= nil and disabled[i]) then
			table.insert(parts, option.label)
		end
	end
	local own = trim(value.own)
	if field.other and own ~= "" then
		if field.kind == "one" then
			return OmpWords.OTHER .. own
		end
		table.insert(parts, OmpWords.OTHER .. own)
	end
	if field.kind == "one" then
		return parts[1] or ""
	end
	return table.concat(parts, ", ")
end

-- What the card shows of a field: your changes on the pane's read.
local function view(field: Form.Field, entry: FieldState): Value
	local ch, pane = entry.ch, entry.pane
	if ch == nil then
		return pane
	end
	local one = field.kind == "one"
	local picked = next(ch.picks) ~= nil
	local picks = if one and picked then {} else table.clone(pane.picks)
	for n, on in ch.picks do
		picks[n] = on or nil
	end
	local own, other = pane.own, pane.other
	if ch.own ~= nil then
		own = ch.own
		other = string.find(own, "%S") ~= nil
		if one and other then
			table.clear(picks)
		end
	elseif one and picked then
		own, other = "", false
	end
	local notes = table.clone(pane.notes)
	for i, note in ch.notes do
		notes[i] = if note == "" then nil else note
	end
	return { picks = picks, other = other, own = own, text = ch.text or pane.text, notes = notes }
end

FormAnswers.value = view

local function review_answer(field: Form.Field, value: Value, disabled: { boolean }?): string
	local answer = trim(answer_text(field, value, disabled))
	return if answer == "" then "—" else simul.clip(answer, LIMIT.answer)
end

local function update_review(state: State, fi: number)
	local review = state.review
	if review == nil then
		return
	end
	local i = review.rows[fi]
	if i ~= nil then
		local row = review.answers[i]
		local entry = state.fields[fi]
		local shown = review_answer(state.spec.fields[fi], view(state.spec.fields[fi], entry), entry.disabled)
		if row.v ~= shown then
			review.answers[i] = { k = row.k, v = shown }
		end
	end
end

local function read_review(state: State, live: C.Live)
	local answers = table.clone(live.answers or {})
	local rows: { [number]: number } = {}
	local i = 0
	for fi, field in state.spec.fields do
		if field.name ~= "" then
			i += 1
			local row = answers[i]
			if row == nil then
				break
			end
			local label = if field.question ~= "" then field.question else field.name
			if row.k == simul.clip(trim(label), LIMIT.answer) then
				rows[fi] = i
				local entry = state.fields[fi]
				if entry.known and row.v ~= review_answer(field, entry.pane, entry.disabled) then
					-- The pane has a newer answer, but Review has no full value.
					entry.known = false
					if entry.ch == nil then
						entry.error = nil
					end
				end
			end
		end
	end
	state.review = { answers = answers, notice = live.notice, rows = rows }
	for fi, entry in state.fields do
		if entry.ch ~= nil then
			update_review(state, fi)
		end
	end
end

-- A number as JavaScript writes it in omp's messages ("Must be at least 1").
local function js_number(n: number): string
	if n == math.floor(n) and math.abs(n) < 1e15 then
		return string.format("%d", n)
	end
	return tostring(n)
end

local function needs_check(field: Form.Field): boolean
	if field.required then
		return true
	end
	return field.kind == "text" and (
		field.type == "number" or field.type == "range" or field.type == "email" or field.type == "url"
		or field.minlength ~= nil or field.maxlength ~= nil or (field.pattern ~= nil and field.pattern ~= "")
	)
end

-- What omp says is wrong with a field as it is (omp's `z_`), and whether the
-- store can tell: a `pattern` is a JavaScript regular expression the store
-- does not run, so a field that has one and some text cannot be judged.
local function check(field: Form.Field, value: Value, summary: boolean?, disabled: { boolean }?): (string?, boolean)
	if field.kind ~= "text" then
		if not field.required or answer_text(field, value, disabled) ~= "" then
			return nil, true
		end
		return if field.kind == "many" and #field.options > 1 then "Select at least one" else "Required", true
	end
	local text = value.text
	-- omp's required check treats whitespace-only text as empty (the
	-- fixture mirrors it in `form_answered`). Folding preserves emptiness.
	if string.find(text, "%S") == nil then
		return if field.required then "Required" else nil, true
	end
	if summary then
		return nil, false
	end
	if field.type == "number" or field.type == "range" then
		local n = tonumber(trim(text))
		if n == nil or n ~= n or n == math.huge or n == -math.huge then
			return "Enter a number", true
		end
		if field.min ~= nil and n < field.min then
			return "Must be at least " .. js_number(field.min), true
		end
		if field.max ~= nil and n > field.max then
			return "Must be at most " .. js_number(field.max), true
		end
	end
	local length = Ask.utf16_len(text)
	if field.minlength ~= nil and length < field.minlength then
		return "Needs at least " .. js_number(field.minlength) .. " characters", true
	end
	if field.maxlength ~= nil and length > field.maxlength then
		return "At most " .. js_number(field.maxlength) .. " characters", true
	end
	if field.type == "email" and string.match(text, "^[^%s@]+@[^%s@]+$") == nil then
		return "Enter an email address", true
	end
	-- omp asks `URL.canParse`; a scheme and something after it is close.
	if field.type == "url" and string.match(text, "^%a[%w+.%-]*:%S") == nil then
		return "Enter a full URL", true
	end
	if field.pattern ~= nil and field.pattern ~= "" then
		return nil, false
	end
	return nil, true
end

-- What omp says is wrong with text field `field` holding `text`; nil when
-- nothing is, or when the store cannot tell (a `pattern`). omp 19's card
-- marks a field answered only when its answer passes (lib/v_drawer.luau
-- `answered`).
function FormAnswers.text_error(field: Form.Field, text: string): string?
	return (check(field, { picks = {}, other = false, own = "", text = text, notes = {} }, nil))
end

-- Check the pane's value with your changes on it. A tick the card cannot see
-- counts as an answer; omp checks what the card cannot tell.
local function check_entry(field: Form.Field, entry: FieldState): (string?, boolean)
	local ch = entry.ch
	if field.kind ~= "text" then
		if entry.unseen then
			return nil, true
		end
	elseif ch == nil or ch.text == nil then
		if entry.known then
			return check(field, entry.pane, entry.summary)
		end
		return nil, false
	end
	if ch == nil and not entry.known then
		return nil, false
	end
	return check(field, view(field, entry), nil, entry.disabled)
end

local function enabled(field: Form.Field, entry: FieldState, n: number): boolean
	local option = field.options[n]
	return option ~= nil and not option.disabled and not (entry.disabled ~= nil and entry.disabled[n])
end

-- Drops a field's changes once none is left.
local function tidy(entry: FieldState)
	local ch = entry.ch
	if ch ~= nil and next(ch.picks) == nil and next(ch.notes) == nil and ch.own == nil and ch.text == nil then
		entry.ch = nil
	end
end

-- An older card could save a disabled pick. A new pane read can also
-- disable an option after an edit. Keep the other edits on the field.
local function drop_disabled(field: Form.Field, entry: FieldState)
	local ch = entry.ch
	if ch == nil then return end
	for n in ch.picks do
		if not enabled(field, entry, n) then ch.picks[n] = nil end
	end
	for key in ch.notes do
		local n = tonumber(key)
		if n == nil or not enabled(field, entry, n) then ch.notes[key] = nil end
	end
	tidy(entry)
end

-- Shape local edits with Ask.dialog, the same way it shapes the pane's read.
local function read_of(state: State): Ask.Read
	local spec = state.spec
	local n = tab_count(state)
	local read: Ask.Read = {
		step = "question",
		question = "",
		items = {},
		multi = false,
		tabs = {},
		answers = {},
		buttons = {},
		labels = {},
		form = true,
	}
	if n > 1 then
		for _, tab in spec.tabs do
			table.insert(read.tabs, tab.label)
		end
	end
	if state.tab > n then
		read.step = "review"
		read.question = table.concat(read.tabs, " · ")
		read.buttons.submit, read.labels.submit = "card", "Submit"
		local seen = state.review
		if seen ~= nil then
			read.answers, read.notice = seen.answers, seen.notice
		end
		local fixes = 0
		local complete = true
		for fi, field in spec.fields do
			local entry = state.fields[fi]
			if needs_check(field) then
				local said, judged = check_entry(field, entry)
				complete = complete and judged
				if said ~= nil then
					fixes += 1
				end
			end
			if seen == nil and field.name ~= "" then
				local answer = answer_text(field, view(field, entry), entry.disabled)
				table.insert(read.answers, { k = field.question, v = if answer ~= "" then answer else "—" })
			end
		end
		if fixes > 0 then
			read.notice = string.format("%d %s a fix · Submit opens the first", fixes, if fixes == 1 then "answer needs" else "answers need")
		elseif complete then
			read.notice = "All set · Submit sends these answers"
		end
		return read
	end
	local tab = spec.tabs[state.tab]
	read.active = if n > 1 then state.tab else nil
	local fields: { Ask.Field } = {}
	for _, fi in tab.fields do
		local field = spec.fields[fi]
		local entry = state.fields[fi]
		local value = view(field, entry)
		local error = (if entry.ch == nil then entry.pane_error else nil) or entry.error
		if field.kind == "text" then
			table.insert(fields, {
				label = field_label(field),
				kind = "text",
				items = {},
				multi = false,
				value = value.text,
				fold = if (entry.ch == nil or entry.ch.text == nil) and entry.summary then "card" else nil,
				error = error,
			} :: Ask.Field)
		else
			local items: { Ask.Item } = {}
			local pending = entry.pending_other == true
			for i, option in field.options do
				table.insert(items, {
					id = "card/o" .. tostring(i - 1),
					kind = "option",
					n = i,
					label = option.label,
					picked = value.picks[i] == true and (not pending or field.kind ~= "one"),
					disabled = if enabled(field, entry, i) then nil else true,
					recommended = false,
					note = value.notes[tostring(i)],
				} :: Ask.Item)
			end
			if field.other then
				local typed = value.own
				table.insert(items, {
					id = "card/other",
					kind = "other",
					label = if typed ~= "" then "Other: " .. typed else "Other…",
					picked = pending or value.other,
					recommended = false,
					detail = if typed ~= "" then typed else nil,
				} :: Ask.Item)
			end
			table.insert(fields, {
				label = field_label(field),
				kind = "choice",
				list = "card",
				items = items,
				multi = field.kind == "many",
				error = error,
				unseen = entry.unseen,
			} :: Ask.Field)
		end
	end
	read.fields = fields
	local title = if read.active ~= nil then tab.label else nil
	if state.flat and tab.fields[1] ~= nil then
		-- As omp 19's card names its first field (lib/ask.luau `read_card`).
		title = spec.fields[tab.fields[1]].question
	elseif title == nil or title == "" then
		title = if fields[1] ~= nil then fields[1].label else ""
	end
	local lines = table.clone(tab.texts)
	table.insert(lines, title)
	read.question = table.concat(lines, "\n")
	if n > 1 then
		read.buttons.next, read.labels.next = "card", "Next"
	end
	if n <= 1 or state.tab == n then
		read.buttons.submit, read.labels.submit = "card", "Submit"
	end
	return read
end

-- The two sources can name different sessions while one catches up. A
-- second copy of the same name is not a new session.
local function session_mark(session: string?, feed: string?): string
	if feed ~= nil and feed ~= session then return (session or "") .. "\0" .. feed end
	return session or ""
end

-- Whether a dialog is the card's own (`FormAnswers.dialog`).
function FormAnswers.mine(dialog: C.Dialog?): boolean
	return dialog ~= nil and dialog.form_session ~= nil
end

-- The dialog the card shows for the store, marked as the card's own.
function FormAnswers.dialog(state: State): C.Dialog
	local dialog = Ask.dialog(read_of(state))
	-- `bind` checks later evidence and ends the store on a switch. Until
	-- then, keep the path that native edits already in flight address.
	state.path_session = state.path_session or session_mark(state.session, state.feed)
	dialog.form_session = state.path_session
	-- omp's drawer as the pane last drew it (lib/v_drawer.luau).
	dialog.tree = if state.truth ~= nil then state.truth.tree else nil
	dialog.ask = if state.truth ~= nil then state.truth.ask else nil
	if state.of_pane and state.truth ~= nil then dialog.question = state.truth.question end
	dialog.form = state.key
	-- omp 19's card keeps every field in one tab (`start`), as the card shows.
	if state.flat and dialog.live ~= nil then
		dialog.live.all = true
	end
	return dialog
end

-- Whether omp 19's pill `shown` is option `label`: omp clips a long pill
-- itself (OmpWords.cut_head), shorter than the card's own clip (2026-11-19:
-- the store was refused and every native pick in the card reverted).
local function pill_of(label: string, shown: string): boolean
	local head = OmpWords.cut_head(shown)
	return head ~= nil and string.sub(label, 1, #head) == head
end

-- Whether a field of the form matches one the card shows from the pane.
local function same_field(field: Form.Field, shown: C.FormField): boolean
	-- omp 19's folded choice shows no sign of checkboxes, only its first
	-- options, and Other only once it holds an answer.
	local folded = shown.folded == true and shown.kind ~= "text"
	if field.kind ~= shown.kind and not (folded and field.kind ~= "text") then
		return false
	end
	if field.kind == "text" then
		return true
	end
	local count = math.min(#field.options, LIMIT.field_options)
	if folded then
		-- Each pill's option number tells which option it is; with none (a
		-- window from before a reload) it is not guessed.
		local at = shown.at
		if #shown.options > count or (shown.other and not field.other) or (#shown.options > 0 and (at == nil or #at ~= #shown.options)) then
			return false
		end
		count = #shown.options
	elseif #shown.options ~= count or shown.other ~= field.other then
		return false
	end
	for i = 1, count do
		local option = field.options[if folded then (shown.at :: { number })[i] else i]
		if option == nil then
			return false
		end
		local label = option.label
		if clip_option(label) ~= shown.options[i] and not (folded and pill_of(label, shown.options[i])) then
			return false
		end
	end
	return true
end

-- Whether the form asks what the card shows, for an ask whose id can stand for
-- two forms (lib/ask.luau `Ask.shared`). An open field may not show its question
-- after another field: omp draws a legend only above its section's first field,
-- and the text of a section with no field above the next one.
local function same_questions(spec: Form.Spec, dialog: C.Dialog?): boolean
	local live = if dialog ~= nil then dialog.live else nil
	if not Ask.shared(C.ask_id(dialog)) or live == nil or live.all ~= true or live.fields == nil then
		return true
	end
	for i, shown in live.fields do
		local field, previous = spec.fields[i], spec.fields[i - 1]
		local unsure = not shown.folded and field ~= nil and field.label == "" and previous ~= nil
			and (previous.section == field.section or #previous.after > 0)
		-- A field with no words at all goes by its control's name once folded.
		local asks = shown.asks or shown.label
		if field == nil or not (unsure or Ask.alike(field.question, asks) or (asks == "" and field.question == field.name)) then
			return false
		end
	end
	return true
end

-- The source's form for the ask that `dialog` shows. The form of a closing
-- question names no call, so the last one's could stand in for the next: its
-- legends and options must be those the pane shows. omp puts each question of
-- such a form in a legend, with nothing before it, so it shows the same open or
-- folded.
function FormAnswers.source_of(pane: number, dialog: C.Dialog?): Form.Spec?
	local spec = FormAnswers.source(pane, C.ask_id(dialog))
	local live = if dialog ~= nil then dialog.live else nil
	-- The card's own dialog came from the form, with its own names.
	if spec ~= nil and not FormAnswers.mine(dialog) and not same_questions(spec, dialog) then
		return nil
	elseif spec == nil or spec.closing ~= true or live == nil or live.fields == nil then
		return spec
	end
	for i, shown in live.fields do
		local field = spec.fields[i]
		if field == nil or simul.clip(field.section, LIMIT.question) ~= shown.label or not same_field(field, shown) then
			return nil
		end
	end
	return spec
end

-- Takes what the pane shows into the store. Only the initial read follows the
-- pane's tab; later reads refresh untouched fields on whichever tab omp shows.
-- False when the snapshot cannot be matched to the store's form.
local function read_pane(state: State, dialog: C.Dialog, live: C.Live, initial: boolean): boolean
	local spec = state.spec
	if live.form ~= true or (live.step ~= "question" and live.step ~= "review") then
		return false
	end
	local n = #spec.tabs
	if live.step == "review" then
		if n < 2 then
			return false
		end
		local labels: { string } = {}
		for _, tab in spec.tabs do
			table.insert(labels, tab.label)
		end
		if simul.clip(table.concat(labels, " · "), LIMIT.question) ~= dialog.question then
			return false
		end
		if initial then
			state.tab = n + 1
		end
		read_review(state, live)
		return true
	end
	local tab_at = 1
	if n > 1 then
		local at = live.at
		if at == nil or live.of ~= n or spec.tabs[at] == nil or simul.clip(spec.tabs[at].label, LIMIT.answer) ~= live.tab then
			return false
		end
		tab_at = at
	elseif live.of ~= nil then
		return false
	end
	local shown = live.fields or {}
	local tab = spec.tabs[tab_at]
	if #shown ~= math.min(#tab.fields, LIMIT.fields) then
		return false
	end
	for j, fi in tab.fields do
		if j > LIMIT.fields then
			break
		end
		if not same_field(spec.fields[fi], shown[j]) then
			return false
		end
	end
	if initial then
		state.tab = tab_at
	end
	for j, fi in tab.fields do
		if j > LIMIT.fields then
			break
		end
		local field = spec.fields[fi]
		local seen = shown[j]
		local entry = state.fields[fi]
		local value = entry.pane
		local was_known = entry.known
		entry.known = true
		if field.kind == "text" then
			local text = seen.value or ""
			-- A folded field shows a summary, not its full editor text.
			if not seen.folded then
				value.text, entry.summary = text, nil
			elseif not was_known or (text ~= value.text and text ~= Progress.clip(trim(answer_text(field, value)), LIMIT.question)) then
				value.text, entry.summary = text, true
			end
		else
			entry.disabled = seen.disabled
			if entry.disabled ~= nil then drop_disabled(field, entry) end
			local picks: { boolean } = seen.picked
			local at = if seen.folded then seen.at else nil
			table.clear(value.picks)
			local ticked = (if seen.beyond ~= nil then #seen.beyond else 0) + (if seen.own ~= nil then 1 else 0)
			for i, picked in picks do
				if picked then
					value.picks[if at ~= nil then at[i] else i] = true
					ticked += 1
				end
			end
			-- The pane's picks past the card's options count as answers.
			for _, i in seen.beyond or {} do
				value.picks[i] = true
			end
			-- omp keeps room for every ticked pill up to LIMIT.pills: with
			-- fewer ticked, or no "+N", every tick shows.
			entry.unseen = if field.kind == "many" and seen.folded and seen.partial and ticked >= LIMIT.pills then true else nil
			value.own = seen.own or ""
			value.other = value.own ~= ""
			entry.summary = if seen.folded and seen.own ~= nil then true else nil
			if not seen.folded then
				table.clear(value.notes)
				local notes: { [string]: string }? = seen.notes
				if notes ~= nil then
					for option, note in notes do
						value.notes[option] = note
					end
				end
			end
		end
		entry.pane_error = seen.error
		-- A fresh read must not erase a card validation error while the
		-- pane's value still fails the same check.
		if entry.error ~= nil and entry.ch == nil then
			entry.error = (check_entry(field, entry))
		end
		update_review(state, fi)
	end
	return true
end

-- The transcript parses each form once. Its spec does not change with the
-- answers, so a redraw need not hash the whole form again.
local keys: { [Form.Spec]: string } = setmetatable({}, { __mode = "k" }) :: any

-- What tells one form from another: its tabs and their text, and each field's
-- name, words, context, kind and options (a parse of the same `html` gives the same
-- key).
local function key_of(spec: Form.Spec): string
	local known = keys[spec]
	if known ~= nil then return known end
	local parts: { string } = {}
	local function context(blocks: { Form.Lead }?)
		for _, block in blocks or {} do
			table.insert(parts, block.kind)
			table.insert(parts, block.text or "")
			table.insert(parts, table.concat(block.items or {}, "\3"))
			for _, row in block.rows or {} do
				table.insert(parts, table.concat(row, "\3"))
			end
		end
	end
	for _, tab in spec.tabs do
		table.insert(parts, tab.label)
		table.insert(parts, table.concat(tab.texts, "\3"))
	end
	for _, field in spec.fields do
		local options: { string } = {}
		for _, option in field.options do
			table.insert(options, option.label)
		end
		table.insert(parts, table.concat({ field.name, field.label, field.question, field.kind, table.concat(options, "\3") }, "\2"))
		context(field.lead)
		context(field.after)
	end
	-- Two sums stand for the text: the open field's mark is saved with the view.
	local text = table.concat(parts, "\1")
	local a, b = 0, 0
	for i = 1, #text do
		local c = string.byte(text, i)
		a = (a * 31 + c) % 4294967296
		b = (b * 131 + c) % 4294967291
	end
	local key = string.format("%08x%08x", a, b)
	keys[spec] = key
	return key
end

-- A store of the form the pane shows (`dialog`, as the list read it), from the
-- whole form; nil when the form does not match what the pane shows. The shown
-- tab's fields start as the pane shows them, the others as the form sets them.
function FormAnswers.start(spec: Form.Spec?, dialog: C.Dialog, live: C.Live): State?
	if spec == nil or #spec.tabs == 0 then
		return nil
	end
	local key = key_of(spec)
	if live.all == true then
		-- omp 19's card has no tabs: every field in one, which the card
		-- shows as omp does (its first tab's text, then the fields).
		local all: { number } = {}
		for fi in spec.fields do
			table.insert(all, fi)
		end
		spec = { tabs = { { label = "", fields = all, texts = spec.tabs[1].texts } }, fields = spec.fields }
	end
	local recorded = from_record(dialog)
	local state: State = { spec = spec :: Form.Spec, key = key, flat = live.all == true or nil, tab = 1, fields = {}, truth = dialog, recorded = recorded or nil }
	for fi, field in (spec :: Form.Spec).fields do
		state.fields[fi] = { pane = new_value(field), known = recorded }
	end
	-- The card's dialog came from this form and clips its texts: nothing to read.
	return if recorded or read_pane(state, dialog, live, true) then state else nil
end

-- The form as the pane shows it, for an ask whose form nothing else gives: omp
-- 19.9 makes one of a reply that ends with a question (lib/ask.luau's header),
-- which the feed gives (omp/FEED.md §4.10) unless the omp still runs an older
-- extension. Nil unless the pane shows all of it: a folded choice does not say
-- whether it takes one answer or many, nor all its options, and a text field not
-- what it checks. omp folds every field but one, so this serves one question.
local function of_pane(dialog: C.Dialog?, live: C.Live?): Form.Spec?
	local shown = if live ~= nil and live.all == true and live.step == "question" and live.more == nil then live.fields else nil
	if dialog == nil or shown == nil or #shown == 0 then
		return nil
	end
	local fields: { Form.Field } = {}
	local all: { number } = {}
	for i, field in shown do
		if field.kind == "text" or field.folded or field.partial or field.more ~= nil then
			return nil
		end
		local options: { Form.Option } = {}
		for n, label in field.options do
			table.insert(options, { label = label, value = label, picked = field.picked[n] == true, disabled = false })
		end
		table.insert(all, i)
		table.insert(fields, {
			name = field.label, label = field.label, question = field.label, section = "",
			kind = field.kind, select = false, options = options, other = field.other,
			value = "", multiline = false, password = false, placeholder = "", required = false, type = "",
			lead = {}, after = {},
		} :: Form.Field)
	end
	-- The question whole, its context included, tells the form from another. The
	-- card shows it as the pane has it (`FormAnswers.dialog`).
	return { tabs = { { label = "", fields = all, texts = { dialog.question } } :: Form.Tab }, fields = fields }
end

-- Whether a saved form (`FormAnswers.dump`) is of the ask `ask`. Simul 0.511.2
-- and before (no `asks`) told two forms of one reply apart in another way,
-- after the "#": the form's key tells those.
local function same_ask(item: any, ask: string?): boolean
	if item.ask == ask then
		return true
	end
	return item.asks == nil and type(item.ask) == "string" and ask ~= nil and Ask.shared(ask)
		and string.gsub(item.ask, "#[^#]*$", "") == string.gsub(ask, "#[^#]*$", "")
end

-- A store for the form that `pane` shows: from its `ask` call, else from the
-- pane; nil when neither gives the whole form. `saved`: the answers a reload
-- has not put back yet (`restore`). Those of a call's form wait for that form,
-- and a store from the pane would take their place.
function FormAnswers.open(pane: number, dialog: C.Dialog, live: C.Live, saved: { any }?): State?
	local ask = C.ask_id(dialog)
	local spec = FormAnswers.source_of(pane, dialog)
	if spec ~= nil then
		return FormAnswers.start(spec, dialog, live)
	end
	-- An answer to a record names its fields, which the dialog does not.
	if from_record(dialog) then
		return nil
	end
	for _, item in saved or {} do
		if item.pane == pane and item.edits ~= nil and not item.of_pane and (same_ask(item, ask) or (item.ask == nil and dialog.tree == nil)) then
			return nil
		end
	end
	local state = FormAnswers.start(of_pane(dialog, live), dialog, live)
	if state ~= nil then
		state.of_pane = true
	end
	return state
end

-- What a recorded field says for `said`, omp's or the card's own check. A text
-- that you emptied yourself goes out empty, so the pane's cannot stand in.
local function recorded_error(field: Form.Field, entry: FieldState, said: string?): string?
	local emptied = entry.ch ~= nil and entry.ch.text ~= nil
	if said ~= nil and field.required and not emptied and string.find(answer_text(field, view(field, entry), entry.disabled), "%S") == nil then
		return EMPTY_HERE
	end
	return said
end

-- Submit, as omp's: every field is checked; with no error the form may go
-- ("ready"), else each failing field says why and its tab shows ("errors").
-- A flagged one goes as it is.
local function submit(state: State): string
	for fi, field in state.spec.fields do
		local entry = state.fields[fi]
		entry.pending_other = nil
		if not state.flagged then
			local said = check_entry(field, entry)
			entry.error = if state.recorded then recorded_error(field, entry, said) else said
		end
	end
	if state.flagged then
		return "ready"
	end
	for t, tab in state.spec.tabs do
		for _, fi in tab.fields do
			if state.fields[fi].error ~= nil then
				state.tab = t
				state.flagged = state.recorded
				return "errors"
			end
		end
	end
	state.sent = true
	return "ready"
end

local function changes_of(entry: FieldState): Changes
	local ch: Changes = entry.ch or { picks = {}, notes = {} }
	entry.ch = ch
	return ch
end

-- One change the card makes (roster.luau, lib/form_answers' callers):
--   tab = -1 | 1          the previous or next tab (the Review last)
--   go = true             Next, or Submit on a form of one tab
--   submit = true         the Review's Submit
--   field = j and …       field j of the shown tab:
--     pick = n            option n (a radio's replaces the others and Other;
--                         a check toggles)
--     text = s            an explicit save of a text field or Other's answer
--     other = true        preview a pick while Other's editor is open
--     other = false       close the editor and drop the preview
--     note = n, text = s  the note on option n (blank removes it)
-- Returns "changed", "unchanged" (a valid no-op), "ready" (Submit may
-- send), "errors" (Submit found some), or nil when the change does not apply.
function FormAnswers.apply(state: State, change: { [string]: any }): string?
	local n = tab_count(state)
	if change.submit == true then
		return if state.tab > n or n < 2 then submit(state) else nil
	end
	if type(change.tab) == "number" then
		local to = state.tab + (if change.tab < 0 then -1 else 1)
		if n < 2 or to < 1 or to > n + 1 then
			return nil
		end
		state.tab = to
		return "changed"
	end
	if state.tab > n then
		return nil
	end
	if change.go == true then
		if n > 1 then
			-- Next, also on the last tab (the Review comes after it).
			state.tab += 1
			return "changed"
		end
		return submit(state)
	end
	local tab = state.spec.tabs[state.tab]
	local fi = if type(change.field) == "number" then tab.fields[change.field] else nil
	if fi == nil then
		return nil
	end
	local field = state.spec.fields[fi]
	local entry = state.fields[fi]
	local before = view(field, entry)
	local pane = entry.pane
	-- A recorded store has no pane's read to compare with: what you give counts
	-- also when it equals the form's default.
	local read = entry.known and not state.recorded
	-- Whether the pane's read can stand for a change (`State.sent`).
	local known = read and not state.sent
	if type(change.note) == "number" and type(change.text) == "string" then
		if field.kind == "text" or not enabled(field, entry, change.note) then
			return nil
		end
		local key = tostring(change.note)
		local note = if trim(change.text) ~= "" then change.text else ""
		changes_of(entry).notes[key] = if not state.sent and note == (pane.notes[key] or "") then nil else note
	elseif type(change.text) == "string" then
		if field.kind == "text" then
			-- The pane's own text is no change, unless it takes one of yours
			-- back after a Submit (`State.sent`).
			local mine = state.sent and entry.ch ~= nil and entry.ch.text ~= nil
			local back = read and not mine and not entry.summary and change.text == pane.text
			changes_of(entry).text = if back then nil else change.text
		elseif field.other then
			local other = string.find(change.text, "%S") ~= nil
			entry.pending_other = nil
			if not other and not before.other then
				return "unchanged" -- closing an empty Other editor is not an answer
			end
			local mine = state.sent and entry.ch ~= nil and (entry.ch.own ~= nil or (field.kind == "one" and next(entry.ch.picks) ~= nil))
			local ch = changes_of(entry)
			local own = if other then change.text else ""
			local same = read and not mine and not entry.summary and own == pane.own
			if field.kind == "one" then
				-- omp cannot clear a radio: a blank takes your change back.
				table.clear(ch.picks)
				ch.own = if other and not (same and pane.other) then own else nil
				if state.recorded and not other then
					-- The default shows again, now as your answer.
					for i in pane.picks do
						if enabled(field, entry, i) then ch.picks[i] = true end
					end
				end
			else
				ch.own = if same then nil else own
			end
		else
			return nil
		end
	elseif type(change.other) == "boolean" and field.kind ~= "text" and field.other then
		if change.other and not before.other and not entry.pending_other then
			entry.pending_other = true
		elseif not change.other and entry.pending_other then
			entry.pending_other = nil
		else
			return nil
		end
		return "changed"
	elseif type(change.pick) == "number" and field.kind ~= "text" and enabled(field, entry, change.pick) then
		local pick = change.pick
		entry.pending_other = nil
		if field.kind == "one" then
			local given = not state.recorded or (entry.ch ~= nil and entry.ch.picks[pick] == true)
			if given and before.picks[pick] and not before.other and before.own == "" then
				return "unchanged"
			end
			local ch = changes_of(entry)
			table.clear(ch.picks)
			ch.own = nil
			if not (known and pane.picks[pick] and not pane.other) then
				ch.picks[pick] = true
			end
		else
			local on = not before.picks[pick]
			changes_of(entry).picks[pick] = if known and on == (pane.picks[pick] == true) then nil else on
		end
	else
		return nil
	end
	tidy(entry)
	entry.error = nil
	state.flagged = nil
	update_review(state, fi)
	return "changed"
end

-- omp refused a recorded store's answer for these fields (by the spec's index):
-- each says why, the draft stays, and the next Submit sends it all the same.
function FormAnswers.flag(state: State, errors: { [number]: string })
	for fi, field in state.spec.fields do
		local entry = state.fields[fi]
		entry.error = recorded_error(field, entry, errors[fi])
	end
	state.flagged = true
end

-- The whole answer of a recorded store: every field as the card shows it, by
-- position, counted from 0. `set` marks what you gave, in a checkbox group
-- option by option; omp takes the rest from the pane. `json`: `tern.json`, whose
-- `array` keeps an empty list a list.
function FormAnswers.answer(state: State, json: any): any
	local fields: { any } = {}
	local notes: { any } = {}
	for fi, field in state.spec.fields do
		local entry = state.fields[fi]
		local value, ch = view(field, entry), entry.ch
		local out: { [string]: any } = { name = field.name }
		if field.kind == "text" then
			out.text = value.text
			if ch ~= nil and ch.text ~= nil then out.set = true end
		else
			local many = field.kind == "many"
			local own = trim(value.own)
			local on: { number } = {}
			local set: { any } = {}
			for i in field.options do
				-- Radios can come with two marked: omp takes the first.
				if value.picks[i] and enabled(field, entry, i) and (many or (#on == 0 and own == "")) then
					table.insert(on, i - 1)
				end
				if ch ~= nil and ch.picks[i] ~= nil then table.insert(set, i - 1) end
				local note = if ch ~= nil then ch.notes[tostring(i)] else nil
				-- A removed note is "": omp takes no blank one.
				if note ~= nil and note ~= "" then
					table.insert(notes, { field = fi - 1, option = i - 1, text = note })
				end
			end
			if ch ~= nil and ch.own ~= nil then table.insert(set, "other") end
			out.on = json.array(on)
			if own ~= "" then out.other = own end
			if #set > 0 then out.set = if many then set else true end
		end
		table.insert(fields, out)
	end
	return {
		fields = json.array(fields),
		cards = json.array({}),
		notes = if #notes > 0 then notes else nil,
		flagged = state.flagged,
	}
end

-- What you changed, for the Submit record (lib/ask.luau `Ask.converge`), and
-- the tabs' labels to tell the form by.
function FormAnswers.target(state: State): Target
	local spec = state.spec
	local tabs: { string } = {}
	for _, tab in spec.tabs do
		table.insert(tabs, tab.label)
	end
	local changes: { TargetField } = {}
	for t, tab in spec.tabs do
		for j, fi in tab.fields do
			local ch = state.fields[fi].ch
			if ch ~= nil then
				local field = spec.fields[fi]
				local picks: { number } = {}
				local off: { number } = {}
				local labels: { string } = {}
				for i, option in field.options do
					table.insert(labels, option.label)
					local on = ch.picks[i]
					if on ~= nil then
						table.insert(if on then picks else off, i)
					end
				end
				table.insert(changes, {
					t = t,
					j = j,
					f = fi - 1,
					kind = field.kind,
					multi = field.kind == "many",
					picks = picks,
					off = off,
					own = if ch.own ~= nil then trim(ch.own) else nil,
					text = ch.text,
					notes = table.clone(ch.notes),
					labels = labels,
				})
			end
		end
	end
	return { ask = C.ask_id(state.truth), tabs = tabs, changes = changes }
end

local function session_of(agent: C.Agent): (string?, string?)
	local feed = if not agent.guessed then agent.omp_session else nil
	return agent.exact_session or feed, feed
end

-- A tap can arrive before the first edit starts a store. Include the form
-- behind the pane's folded fields, not just the options that fit on screen.
function FormAnswers.scope(agent: C.Agent, dialog: C.Dialog): (string, string)
	local spec = if dialog.form == nil then FormAnswers.source_of(agent.pane, dialog) else nil
	return dialog.form_session or session_mark(session_of(agent)), dialog.form or (if spec ~= nil then key_of(spec) else "")
end

-- Whether `session` is the one `held` began in. While Tern still named the
-- old session, the feed could already name this one. Tern then catches up
-- with a feed that stays: when the two swap their names, neither did.
local function same_session(held: { session: string?, feed: string? }, session: string?, feed: string?): boolean
	return held.session == session or (session ~= nil and held.feed == session and (feed == nil or feed == session))
end

-- A new wait can reuse the same root and question. Tern and the feed can
-- report a session switch in either order. Remember the feed too, so its
-- first change counts even while Tern still names the old session. A missing
-- name filling in, or either source catching up, does not end an edit.
function FormAnswers.bind(held: { since: number?, session: string?, feed: string? }, agent: C.Agent, restoring: boolean?): boolean
	local session, feed = session_of(agent)
	local since = agent.wait_since or agent.since
	if held.feed ~= nil and feed ~= nil and held.feed ~= feed and feed ~= held.session then return false end
	-- Across a reload there were no intervening looks. Require the saved
	-- identity, and never write into the block's saved table.
	if restoring then return held.since == since and same_session(held, session, feed) end
	if (held.since ~= nil and held.since ~= since)
		or (held.session ~= nil and session ~= nil and not same_session(held, session, feed)) then
		return false
	end
	held.since, held.session, held.feed = since, session or held.session, feed or held.feed
	return true
end

-- The card shows the store on `agent`'s card now (after a change).
function FormAnswers.show(state: State, agent: C.Agent)
	-- A look that could not read the question changes nothing of it.
	if agent.dialog ~= nil and not FormAnswers.mine(agent.dialog) then
		state.truth = agent.dialog
	end
	agent.dialog = FormAnswers.dialog(state)
end

-- Drops the store of `pane`; the card shows the list's dialog again.
function FormAnswers.drop(states: { [number]: State }, pane: number, agent: C.Agent?)
	local state = states[pane]
	states[pane] = nil
	if state ~= nil and agent ~= nil and FormAnswers.mine(agent.dialog) then
		agent.dialog = state.truth
	end
end

-- After each list: omp 19's folded choices show no sign of checkboxes, so
-- each takes its kind from the ask's form, while the form's fields match the
-- card's (lib/ask.luau `read_card`). A store of the pane's own form (`states`)
-- takes nothing from another form.
function FormAnswers.kinds(list: C.List, states: { [number]: State }?)
	for _, agent in list.agents do
		local dialog = agent.dialog
		local live = if dialog ~= nil then dialog.live else nil
		local fields = if live ~= nil and live.all == true then live.fields else nil
		local held = if states ~= nil then states[agent.pane] else nil
		local spec = if fields ~= nil and not (held ~= nil and held.of_pane) then FormAnswers.source_of(agent.pane, dialog) else nil
		-- The list keeps a form's first LIMIT.fields fields (Live.more).
		if fields ~= nil and spec ~= nil and #fields == math.min(#spec.fields, LIMIT.fields) then
			for i, shown in fields do
				local field = spec.fields[i]
				if shown.kind ~= "text" and field.kind ~= "text" then
					if shown.folded then shown.kind = field.kind end
					-- Keyboard stops and cards without a drawer use the list too.
					for n = 1, math.min(#field.options, LIMIT.field_options) do
						if field.options[n].disabled then C.disable_option(shown, n) end
					end
				end
			end
		end
	end
end

-- What you typed on a form's card: the texts, own answers and notes of the
-- fields' changes, a line each. Nil for none.
local function words_of(changes: { any }): string?
	local out: { string } = {}
	local function add(text: any)
		if type(text) == "string" and string.find(text, "%S") ~= nil then table.insert(out, text) end
	end
	for _, ch in changes do
		add(ch.text)
		add(ch.own)
		local at: { string } = {}
		for n in if type(ch.notes) == "table" then ch.notes else {} do table.insert(at, n) end
		table.sort(at)
		for _, n in at do add(ch.notes[n]) end
	end
	return if out[1] ~= nil then table.concat(out, "\n") else nil
end

-- The same for this form; no password.
function FormAnswers.words(state: State): string?
	local changes: { any } = {}
	for fi, field in state.spec.fields do
		local ch = state.fields[fi].ch
		if ch ~= nil and not field.password then table.insert(changes, ch) end
	end
	return words_of(changes)
end

-- After each list: each store stands in for its pane's dialog while the pane
-- still shows its form (also omp's note on it, or its Review); it goes once
-- the agent no longer waits, the pane shows no dialog or another one, or the
-- ask's form is a new one. A store whose pane the list lacks stays until
-- `gone` (lib/gone.luau; absent: at once). True when a store goes.
function FormAnswers.sync(states: { [number]: State }, list: C.List?, find: (C.List?, number?) -> C.Agent?, gone: ((number) -> boolean)?, ended: ((pane: number, state: State, agent: C.Agent?) -> ())?): boolean
	local changed = false
	for pane, state in table.clone(states) do
		local agent = find(list, pane)
		if agent == nil and gone ~= nil and not gone(pane) then
			state.missed = true
			continue
		end
		local shown = if agent ~= nil then agent.dialog else nil
		local truth = if FormAnswers.mine(shown) then state.truth else shown
		local live = if truth ~= nil then truth.live else nil
		local session, feed = nil, nil
		if agent ~= nil then session, feed = session_of(agent) end
		local was, now = C.ask_id(state.truth), C.ask_id(truth)
		-- A record's id never comes twice: the same one is the same question,
		-- whatever the sources now say of the wait.
		if state.recorded and agent ~= nil and was == now then
			state.since, state.session, state.feed = agent.wait_since or agent.since, session or state.session, feed or state.feed
		end
		local known = agent ~= nil and (agent.wait_since or agent.since) == state.since and same_session(state, session, feed)
		local waiting = agent ~= nil and agent.state == "waiting_input" and (not state.missed or known) and FormAnswers.bind(state, agent)
		-- A look without a readable question cannot end the same wait.
		if live == nil and waiting then
			continue
		end
		-- omp's own note step shows no fields, and a folded field not all of its
		-- options: the ask's id tells it is the same.
		local source = if not state.of_pane then FormAnswers.source_of(pane, truth)
			elseif live ~= nil and (live.step == "note" or (was ~= nil and was == now and live.fields ~= nil and live.fields[1] ~= nil and live.fields[1].folded)) then state.spec
			else of_pane(truth, live)
		local same = waiting and live ~= nil
			and (was == nil or now == nil or was == now)
			and (live.form == true or live.step == "note")
			and (live.of == nil or live.of == tab_count(state))
			-- A lost feed takes the form of a closing question away, not the ask:
			-- the same id in the same wait of the same session. The pane's own
			-- form must still show.
			and (if source ~= nil then source == state.spec or key_of(source) == state.key
				else not state.of_pane and was ~= nil and was == now and known and session ~= nil)
		-- Two questions in one reply can share a root and a legend. A
		-- different option list is not a lost feed: these picks no longer fit.
		if state.recorded then
			same = waiting and was == now
		elseif same and truth ~= nil and live ~= nil and shown == truth and live.step ~= "note" then
			same = read_pane(state, truth, live, false)
		end
		if agent == nil or not same then
			states[pane] = nil
			if agent ~= nil and FormAnswers.mine(shown) then
				agent.dialog = truth
			end
			if ended ~= nil then ended(pane, state, agent) end
			changed = true
		else
			state.truth, state.missed = truth, nil
			agent.dialog = FormAnswers.dialog(state)
		end
	end
	return changed
end

-- The answers you gave and did not send, as the block saves them for a
-- reload, after the ones an earlier reload gave back that no list has shown
-- yet (`waiting`). Each names its ask (the drawer's root id, the omp session
-- and when the wait began): a root id repeats after omp restarts. A password
-- field's answer is never saved. `sent`: the panes whose Submit went through.
function FormAnswers.dump(states: { [number]: State }, waiting: { any }, list: C.List?, find: (C.List?, number?) -> C.Agent?, sent: { [string]: C.Answering }?, outbox: { C.Action }?, held: { [string]: any }?): { any }
	local out: { any } = table.clone(waiting)
	-- Cancel never sends the edits. Keep its receipt address until the reload
	-- checks it, even if the question ended before the receipt arrived.
	local cancels: { [string]: C.Action }? = nil
	if outbox ~= nil then
		for _, record in outbox do
			if record.act ~= "answer" or record.payload == nil or record.payload.cancel ~= true then continue end
			local ended = if held ~= nil then held[record.id] else nil
			if ended ~= nil then
				table.insert(out, { pane = ended.pane, words = ended.words, cancel_id = record.id, cancel_window = record.window })
			else
				cancels = cancels or {}
				cancels[record.id] = record
			end
		end
	end
	for pane, state in states do
		local agent = find(list, pane)
		local answer = if sent ~= nil then sent[tostring(pane)] else nil
		local session, since = state.session, state.since
		if agent ~= nil then session, since = session or session_of(agent), since or agent.wait_since or agent.since end
		if (since == nil and not state.recorded) or (answer ~= nil and answer.done and (answer.ask == nil or answer.ask == C.ask_id(state.truth))) then continue end
		local edits: { any } = {}
		for fi, field in state.spec.fields do
			local ch = state.fields[fi].ch
			if ch == nil or field.password then continue end
			-- String keys: the saved JSON loses a sparse array's.
			local picks: { [string]: boolean } = {}
			for n, on in ch.picks do
				picks[tostring(n)] = on
			end
			table.insert(edits, { f = fi, changes = { picks = picks, own = ch.own, text = ch.text, notes = table.clone(ch.notes) } })
		end
		if #edits > 0 or state.flagged then
			-- What a flagged store says at its fields; string keys, as above.
			local errors: { [string]: string }? = nil
			if state.flagged then
				local said: { [string]: string } = {}
				for fi, entry in state.fields do
					if entry.error ~= nil then said[tostring(fi)] = entry.error end
				end
				errors = said
			end
			-- `pictures`: the files its texts name, so a Submit after a reload
			-- still knows them.
			local cancel = if cancels ~= nil and state.sent_id ~= nil then cancels[state.sent_id] else nil
			table.insert(out, {
				pane = pane, key = state.key, ask = C.ask_id(state.truth), asks = 3, session = session, feed = state.feed, since = since,
				tab = state.tab, sent = state.sent, edits = edits, pictures = (state :: any).pictures, of_pane = state.of_pane,
				recorded = state.recorded, errors = errors,
				unsure = if (state.sent_id ~= nil and cancel == nil) or state.unsure then true else nil,
				cancel_id = if cancel ~= nil then cancel.id else nil,
				cancel_window = if cancel ~= nil then cancel.window else nil,
			})
		end
	end
	return out
end

-- The saved answers that have the shape `dump` writes.
function FormAnswers.saved(raw: any): { any }
	local out: { any } = {}
	for _, item in if type(raw) == "table" then raw else {} do
		if type(item) == "table" and type(item.pane) == "number"
			and ((type(item.key) == "string" and type(item.edits) == "table") or type(item.words) == "string") then
			table.insert(out, item)
		end
	end
	return out
end

-- Puts saved answers back on the forms `list` shows; returns those whose form
-- it cannot read yet. Answers to another ask, and of an agent that is gone or
-- no longer waits, go; a pane the list lacks keeps its answers until `gone`.
function FormAnswers.restore(states: { [number]: State }, waiting: { any }, list: C.List, find: (C.List?, number?) -> C.Agent?, gone: (number) -> boolean, ended: ((pane: number, form: any, agent: C.Agent?) -> ())?): { any }
	local left: { any } = {}
	-- Their question ended: what you typed is told of (a saved form holds no
	-- password).
	local function over(item: any, agent: C.Agent?)
		local changes: { any } = {}
		for _, edit in item.edits do
			if type(edit) == "table" and type(edit.changes) == "table" then table.insert(changes, edit.changes) end
		end
		local words = words_of(changes)
		if ended ~= nil and words ~= nil then ended(item.pane, { words = words, unsure = item.unsure == true }, agent) end
	end
	for _, item in waiting do
		local agent = find(list, item.pane)
		if type(item.words) == "string" then
			if ended ~= nil then ended(item.pane, { words = item.words }, agent) end
			continue
		end
		if states[item.pane] ~= nil then
			over(item, agent)
			continue
		end
		if agent == nil then
			if gone(item.pane) then over(item, nil) else table.insert(left, item) end
			continue
		end
		-- A save before version 3 names the feed's session and the shown wait.
		local older = item.asks ~= 3
		-- A record's id, checked below, names one question for good (`sync`).
		if agent.state ~= "waiting_input" or not (if item.recorded == true then true
			elseif older then item.session == agent.omp_session and item.since == agent.since
			else FormAnswers.bind(item, agent, true)) then
			over(item, agent)
			continue
		end
		local dialog = agent.dialog
		local live = if dialog ~= nil then dialog.live else nil
		if dialog == nil or live == nil then
			table.insert(left, item)
			continue
		end
		-- Older saves of oversized cards have no root. Keep the previous
		-- session, wait and form-key checks for those saves only.
		if not same_ask(item, C.ask_id(dialog)) and not (item.ask == nil and dialog.tree == nil) then
			over(item, agent)
			continue
		end
		-- Each store goes back on the form it was made from: until the call's
		-- form is read, the pane's own has another key.
		local spec = if item.of_pane == true then of_pane(dialog, live) else FormAnswers.source_of(item.pane, dialog)
		if spec == nil then
			table.insert(left, item)
			continue
		end
		local state = FormAnswers.start(spec, dialog, live)
		if state == nil then
			-- The same ask on a step the store cannot start from (a note).
			table.insert(left, item)
			continue
		end
		if state.key ~= item.key then
			over(item, agent)
			continue
		end
		for _, edit in item.edits do
			local field = if type(edit) == "table" then state.spec.fields[edit.f] else nil
			if field == nil or field.password then continue end
			local entry = state.fields[edit.f]
			local saved = edit.changes
			local ch: Changes = { picks = {}, notes = {} }
			if type(saved) == "table" then
				for n, on in if type(saved.picks) == "table" then saved.picks else {} do
					local at = tonumber(n)
					if at ~= nil and field.options[at] ~= nil and type(on) == "boolean" then ch.picks[at] = on end
				end
				ch.own = if type(saved.own) == "string" then saved.own else nil
				ch.text = if type(saved.text) == "string" then saved.text else nil
			else
				-- Answers an earlier Simul saved as whole values: take only what
				-- they add to the pane, and untick only an option you changed.
				saved = edit
				for n, on in if field.kind == "many" and type(edit.touched) == "table" and type(edit.picks) == "table" then edit.touched else {} do
					local at = tonumber(n)
					if on == true and at ~= nil and entry.pane.picks[at] and table.find(edit.picks, at) == nil then ch.picks[at] = false end
				end
				for _, i in if type(edit.picks) == "table" then edit.picks else {} do
					if field.options[i] ~= nil and not entry.pane.picks[i] then ch.picks[i] = true end
				end
				-- A cut pill's text ("…") is no answer to send.
				if edit.other == true and type(edit.own) == "string" and edit.own ~= entry.pane.own and OmpWords.cut_head(edit.own) == nil then ch.own = edit.own end
				if field.kind == "text" and type(edit.text) == "string" and edit.text ~= entry.pane.text then ch.text = edit.text end
			end
			for i, note in if type(saved.notes) == "table" then saved.notes else {} do
				if type(note) == "string" then ch.notes[tostring(i)] = note end
			end
			entry.ch = ch
			drop_disabled(field, entry)
			update_review(state, edit.f)
		end
		if state.recorded and type(item.errors) == "table" then
			state.flagged = true
			for fi, entry in state.fields do
				local said = item.errors[tostring(fi)]
				entry.error = if type(said) == "string" then said else nil
			end
		end
		if older or state.recorded then
			FormAnswers.bind(state, agent)
		else
			state.session, state.feed, state.since = item.session, item.feed, item.since
		end
		state.sent = item.sent == true or nil
		state.unsure = item.unsure == true or nil
		state.of_pane = item.of_pane == true or nil
		if type(item.pictures) == "table" then (state :: any).pictures = item.pictures end
		if type(item.tab) == "number" and item.tab >= 1 and item.tab <= tab_count(state) + 1 then state.tab = item.tab end
		states[item.pane] = state
	end
	return left
end

return FormAnswers
