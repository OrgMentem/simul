--!strict
-- The card's own answers to an omp 18.18+ HTML form (lib/ask.luau's header),
-- sent to omp in one go at Submit (dev/research/ask-one-shot/PLAN.md; user,
-- 2026-11-13: "pass the whole ask … do the validation in Simul, then pass
-- responses back in one shot").
--
-- A store per pane (`State`) holds every field of the form as the `ask`
-- call's `html` sets it (lib/form.luau), the shown tab's fields as the pane
-- showed them at the first change, and every change the card made since:
-- picks, Other's text, a text field's text, the note on each option, the tab.
-- The card shows the store (`FormAnswers.dialog`) in place of the dialog the
-- list read, and nothing goes to omp per change. At Submit the card checks
-- the form as omp does (`check`); with no error it sends the fields it
-- changed (`target`) as one `answer` record, and the window brings omp's form
-- to them and presses Submit (lib/ask.luau `Ask.converge`). omp's Submit is
-- the last check: a refusal drops the store, and the card shows omp's form,
-- which then holds the card's answers and omp's errors.
--
-- Pure apart from `FormAnswers.source`, which the roster sets: the whole form
-- of the pane's open ask (lib/transcript.luau `Transcript.ask_form`, or the
-- fixture's).

local C = require("./contracts")
local Ask = require("./ask")
local Form = require("./form")
local simul = require("../simul")

local FormAnswers = {}

local LIMIT = C.LIMIT

-- What a field holds: the picked options (by number), Other's typed answer
-- and whether Other is picked, a text field's text, and the note on each
-- option (by option number as a string, as C.FormField's). `held`: a radio
-- field's picks from before a tap picked Other, back if Other's field
-- closes with no text.
export type Value = { picks: { [number]: boolean }, other: boolean, own: string, text: string, notes: { [string]: string }, held: { [number]: boolean }? }

export type State = {
	spec: Form.Spec,
	tab: number, -- 1..#tabs; #tabs + 1 is the Review
	values: { [number]: Value }, -- by the spec's field index
	-- The fields whose value the store knows: the pane showed them, or the
	-- card set them (the others hold the form's defaults).
	known: { [number]: boolean },
	-- The fields the card changed: the only ones Submit sends.
	changed: { [number]: boolean },
	-- What omp would say is wrong with each field at Submit (`check`); a
	-- change to the field drops it, as omp does.
	errors: { [number]: string },
	-- The Review's rows and line as the pane showed them, while the card
	-- changed nothing since (the store may not know every tab's answers).
	review: { answers: { { k: string, v: string } }, notice: string? }?,
	truth: C.Dialog?, -- the dialog the list read from the pane
	key: string, -- the form's key (`key_of`): a new ask's form has another
	-- omp 19's card: `spec` holds every field in one tab (`FormAnswers.start`).
	flat: boolean?,
}

-- The fields of the Submit record (`FormAnswers.target`), one per field the
-- card changed. `t`: its tab; `j`: its place in the tab; `f`: its index in the
-- whole form (0-based, as omp's `edit:<f>`); `picks`: the option numbers;
-- `own`: Other's text ("" for none); `text`: a text field's; `notes`: by
-- option number as a string; `labels`: the options' labels (omp's note says
-- "Note for <label>").
export type TargetField = {
	t: number,
	j: number,
	f: number,
	kind: string,
	multi: boolean,
	picks: { number },
	own: string,
	text: string,
	notes: { [string]: string },
	labels: { string },
}
export type Target = { tabs: { string }, fields: { TargetField } }

-- The whole form of a pane's open ask, or nil (set by the roster).
FormAnswers.source = function(_pane: number): Form.Spec?
	return nil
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

-- The answer omp's Review shows for a field (omp's `Xye` over its data).
local function answer_text(field: Form.Field, value: Value): string
	if field.kind == "text" then
		if field.password then
			return string.rep("•", utf8.len(value.text) or #value.text)
		end
		return (string.gsub(value.text, "%s+", " "))
	end
	local parts: { string } = {}
	for i, option in field.options do
		if value.picks[i] and not option.disabled then
			table.insert(parts, option.label)
		end
	end
	local own = trim(value.own)
	if field.other and own ~= "" then
		if field.kind == "one" then
			return "Other: " .. own
		end
		table.insert(parts, "Other: " .. own)
	end
	if field.kind == "one" then
		return parts[1] or ""
	end
	return table.concat(parts, ", ")
end

-- A number as JavaScript writes it in omp's messages ("Must be at least 1").
local function js_number(n: number): string
	if n == math.floor(n) and math.abs(n) < 1e15 then
		return string.format("%d", n)
	end
	return tostring(n)
end

-- What omp says is wrong with a field as it is (omp's `z_`), and whether the
-- store can tell: a `pattern` is a JavaScript regular expression the store
-- does not run, so a field that has one and some text cannot be judged.
local function check(field: Form.Field, value: Value): (string?, boolean)
	if field.kind ~= "text" then
		if not field.required or answer_text(field, value) ~= "" then
			return nil, true
		end
		return if field.kind == "many" and #field.options > 1 then "Select at least one" else "Required", true
	end
	local text = value.text
	if string.find(text, "%S") == nil then
		return if field.required then "Required" else nil, true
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

-- omp's Submit: every field's check, by spec field index. A field the store
-- cannot judge (a required one it does not know the value of, from a tab the
-- pane never showed, or a pattern) is left to omp's own Submit.
local function submit_errors(state: State): { [number]: string }
	local errors: { [number]: string } = {}
	for fi, field in state.spec.fields do
		if not field.required or state.known[fi] then
			local said, judged = check(field, state.values[fi])
			if judged and said ~= nil then
				errors[fi] = said
			end
		end
	end
	return errors
end

-- A read of the store as lib/ask.luau's `read_form` would read omp's dock, so
-- `Ask.dialog` clips and shapes it as it does a real one.
local function read_of(state: State): Ask.Read
	local spec = state.spec
	local n = tab_count(state)
	local read: Ask.Read = {
		step = "question",
		question = "",
		items = {},
		multi = false,
		tabs = {},
		tab_ids = {},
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
			return read
		end
		local fixes = 0
		for fi, field in spec.fields do
			if (check(field, state.values[fi])) ~= nil then
				fixes += 1
			end
			if field.name ~= "" then
				local answer = answer_text(field, state.values[fi])
				table.insert(read.answers, { k = field.question, v = if answer ~= "" then answer else "—" })
			end
		end
		read.notice = if fixes > 0
			then string.format("%d %s a fix · Submit opens the first", fixes, if fixes == 1 then "answer needs" else "answers need")
			else "All set · Submit sends these answers"
		return read
	end
	local tab = spec.tabs[state.tab]
	read.active = if n > 1 then state.tab else nil
	local fields: { Ask.Field } = {}
	-- omp 19's card: what the pane shows now for each folded field (its note).
	local live = if state.flat and state.truth ~= nil then state.truth.live else nil
	local shown = if live ~= nil then live.fields else nil
	for j, fi in tab.fields do
		local field = spec.fields[fi]
		local value = state.values[fi]
		if field.kind == "text" then
			table.insert(fields, {
				label = field_label(field),
				kind = "text",
				items = {},
				multi = false,
				value = value.text,
				well = "card",
				act = "card",
				error = state.errors[fi],
			} :: Ask.Field)
		else
			local items: { Ask.Item } = {}
			for i, option in field.options do
				table.insert(items, {
					id = "card/o" .. tostring(i - 1),
					kind = "option",
					n = i,
					label = option.label,
					picked = value.picks[i] == true,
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
					picked = value.other,
					recommended = false,
					detail = if typed ~= "" then typed else nil,
				} :: Ask.Item)
			end
			-- omp's note on a folded field names no option (C.FormField), so
			-- it stays omp's: the pane's, as the pane shows it now.
			local omp = if shown ~= nil then shown[j] else nil
			table.insert(fields, {
				label = field_label(field),
				kind = "choice",
				list = "card",
				items = items,
				multi = field.kind == "many",
				error = state.errors[fi],
				fold_note = if omp ~= nil and omp.folded then omp.fold_note else nil,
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

-- Whether a dialog is the card's own (`FormAnswers.dialog`).
function FormAnswers.mine(dialog: C.Dialog?): boolean
	return dialog ~= nil and (dialog :: any).answers == true
end

-- The dialog the card shows for the store, marked as the card's own.
function FormAnswers.dialog(state: State): C.Dialog
	local dialog = Ask.dialog(read_of(state));
	(dialog :: any).answers = true
	-- omp's drawer as the pane last drew it (lib/v_drawer.luau).
	dialog.tree = if state.truth ~= nil then state.truth.tree else nil
	-- omp 19's card keeps every field in one tab (`start`), as the card shows.
	if state.flat and dialog.live ~= nil then
		dialog.live.all = true
	end
	return dialog
end

-- Whether omp 19's pill `shown` is option `label`: omp clips a long pill
-- itself, to its first characters and "…", shorter than the card's own clip
-- (2026-11-19: "No, every pick stayed" showed as "No, every pick stay…",
-- the store was refused and every native pick in the card reverted).
local function pill_of(label: string, shown: string): boolean
	local head = string.match(shown, "^(.-)…$")
	return head ~= nil and head ~= "" and string.sub(label, 1, #head) == head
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
	local count = math.min(#field.options, LIMIT.options)
	if folded then
		if #shown.options > count or (shown.other and not field.other) then
			return false
		end
		count = #shown.options
	elseif #shown.options ~= count or shown.other ~= field.other then
		return false
	end
	for i = 1, count do
		local label = field.options[i].label
		if clip_option(label) ~= shown.options[i] and not (folded and pill_of(label, shown.options[i])) then
			return false
		end
	end
	return true
end

-- Takes what the pane shows (`dialog`, as the list read it) into the store:
-- its tab, the shown tab's fields as the pane shows them, and on the Review
-- its rows. False when the pane's form is not the store's (another ask, a
-- form the parse reads otherwise, a dialog that is not a form).
local function seed(state: State, dialog: C.Dialog, live: C.Live): boolean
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
		state.tab = n + 1
		state.review = { answers = live.answers or {}, notice = live.notice }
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
	if #shown ~= math.min(#tab.fields, LIMIT.options) then
		return false
	end
	for j, fi in tab.fields do
		if j > LIMIT.options then
			break
		end
		if not same_field(spec.fields[fi], shown[j]) then
			return false
		end
	end
	state.tab, state.review = tab_at, nil
	for j, fi in tab.fields do
		if j > LIMIT.options then
			break
		end
		local seen = shown[j]
		local value = state.values[fi]
		state.known[fi] = true
		if spec.fields[fi].kind == "text" then
			value.text = seen.value or ""
		else
			value.picks = {}
			for i, picked in seen.picked do
				if picked then
					value.picks[i] = true
				end
			end
			value.own = seen.own or ""
			value.other = value.own ~= ""
			value.notes = if seen.notes ~= nil then table.clone(seen.notes) else {}
		end
		state.errors[fi] = seen.error
	end
	return true
end

-- What tells one form from another: its tabs, and each field's name, kind and
-- options (a parse of the same `html` gives the same key).
local function key_of(spec: Form.Spec): string
	local parts: { string } = {}
	for _, tab in spec.tabs do
		table.insert(parts, tab.label)
	end
	for _, field in spec.fields do
		local options: { string } = {}
		for _, option in field.options do
			table.insert(options, option.label)
		end
		table.insert(parts, table.concat({ field.name, field.kind, table.concat(options, "\3") }, "\2"))
	end
	return table.concat(parts, "\1")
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
	local state: State = { spec = spec :: Form.Spec, key = key, flat = live.all == true or nil, tab = 1, values = {}, known = {}, changed = {}, errors = {}, truth = dialog }
	for fi, field in (spec :: Form.Spec).fields do
		state.values[fi] = new_value(field)
	end
	return if seed(state, dialog, live) then state else nil
end

-- Submit, as omp's: every field is checked; with no error the form may go
-- ("ready"), else each failing field says why and its tab shows ("errors").
local function submit(state: State): string
	-- An Other a tap picked whose field closed some other way (the card
	-- left, another field opened), still blank: the earlier pick comes
	-- back, as a blank close does, so no blank Other is sent.
	for _, value in state.values do
		if value.other and string.find(value.own, "%S") == nil then
			value.other = false
			if value.held ~= nil then
				value.picks = value.held
			end
			value.held = nil
		end
	end
	local errors = submit_errors(state)
	state.errors = errors
	for t, tab in state.spec.tabs do
		for _, fi in tab.fields do
			if errors[fi] ~= nil then
				state.tab, state.review = t, nil
				return "errors"
			end
		end
	end
	return "ready"
end

-- One change the card makes (roster.luau, lib/form_answers' callers):
--   tab = -1 | 1          the previous or next tab (the Review last)
--   go = true             Next, or Submit on a form of one tab
--   submit = true         the Review's Submit
--   field = j and …       field j of the shown tab:
--     pick = n            option n (a radio's replaces the others and Other;
--                         a check toggles)
--     text = s            a text field's text, or Other's (non-blank: Other is
--                         picked, and a radio's options are not; blank: a
--                         radio's picks from before Other come back)
--     other = true        a tap on Other: picked at once, with no text yet
--     other = false       Other's field closed: unpicked again if blank
--     note = n, text = s  the note on option n (blank removes it)
-- Returns "changed", "ready" (Submit may send), "errors" (Submit found some),
-- or nil when the change does not apply.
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
	local value = state.values[fi]
	if type(change.note) == "number" and type(change.text) == "string" then
		if field.kind == "text" or field.options[change.note] == nil then
			return nil
		end
		local note = trim(change.text)
		value.notes[tostring(change.note)] = if note ~= "" then change.text else nil
	elseif type(change.text) == "string" then
		if field.kind == "text" then
			value.text = change.text
		elseif field.other then
			value.own = change.text
			value.other = string.find(change.text, "%S") ~= nil
			if field.kind == "one" and value.other then
				value.picks = {}
			elseif field.kind == "one" and value.held ~= nil then
				value.picks = value.held
			end
			value.held = nil
		else
			return nil
		end
	elseif type(change.other) == "boolean" and field.kind ~= "text" and field.other then
		-- A tap on Other picks it at once, before any text (a radio leaves
		-- its pick, kept in `held`); its field closing with no text
		-- (`other = false`) puts the pick back.
		if change.other and not value.other then
			value.held = if field.kind == "one" then value.picks else nil
			if field.kind == "one" then
				value.picks = {}
			end
			value.other = true
		elseif not change.other and string.find(value.own, "%S") == nil then
			value.other = false
			if value.held ~= nil then
				value.picks = value.held
			end
			value.held = nil
		else
			return nil
		end
	elseif type(change.pick) == "number" and field.kind ~= "text" and field.options[change.pick] ~= nil then
		local pick = change.pick
		if field.kind == "one" then
			value.picks = { [pick] = true }
			value.other, value.own, value.held = false, "", nil
		else
			value.picks[pick] = if value.picks[pick] then nil else true
		end
	else
		return nil
	end
	state.changed[fi], state.known[fi] = true, true
	state.errors[fi], state.review = nil, nil
	return "changed"
end

-- The fields the card changed, for the Submit record (lib/ask.luau
-- `Ask.converge`), and the tabs' labels to tell the form by.
function FormAnswers.target(state: State): Target
	local spec = state.spec
	local tabs: { string } = {}
	for _, tab in spec.tabs do
		table.insert(tabs, tab.label)
	end
	local fields: { TargetField } = {}
	for t, tab in spec.tabs do
		for j, fi in tab.fields do
			if state.changed[fi] then
				local field = spec.fields[fi]
				local value = state.values[fi]
				local picks: { number } = {}
				local labels: { string } = {}
				for i, option in field.options do
					table.insert(labels, option.label)
					if value.picks[i] then
						table.insert(picks, i)
					end
				end
				table.insert(fields, {
					t = t,
					j = j,
					f = fi - 1,
					kind = field.kind,
					multi = field.kind == "many",
					picks = picks,
					own = if field.other and value.other then trim(value.own) else "",
					text = value.text,
					notes = table.clone(value.notes),
					labels = labels,
				})
			end
		end
	end
	return { tabs = tabs, fields = fields }
end

-- The card shows the store on `agent`'s card now (after a change).
function FormAnswers.show(state: State, agent: C.Agent)
	if not FormAnswers.mine(agent.dialog) then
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
-- card's (lib/ask.luau `read_card`).
function FormAnswers.kinds(list: C.List)
	for _, agent in list.agents do
		local dialog = agent.dialog
		local live = if dialog ~= nil then dialog.live else nil
		local fields = if live ~= nil and live.all == true then live.fields else nil
		local spec = if fields ~= nil then FormAnswers.source(agent.pane) else nil
		if fields ~= nil and spec ~= nil and #spec.fields == #fields then
			for i, shown in fields do
				local kind = spec.fields[i].kind
				if shown.folded and shown.kind ~= "text" and kind ~= "text" then
					shown.kind = kind
				end
			end
		end
	end
end

-- After each list: each store stands in for its pane's dialog while the pane
-- still shows its form (also omp's note on it, or its Review); it goes once
-- the agent no longer waits, the pane shows no dialog or another one, or the
-- ask's form is a new one. True when a card changed.
function FormAnswers.sync(states: { [number]: State }, list: C.List?, find: (C.List?, number?) -> C.Agent?): boolean
	local changed = false
	for pane, state in table.clone(states) do
		local agent = find(list, pane)
		local shown = if agent ~= nil then agent.dialog else nil
		local truth = if FormAnswers.mine(shown) then state.truth else shown
		local live = if truth ~= nil then truth.live else nil
		local source = FormAnswers.source(pane)
		local same = live ~= nil
			and (live.form == true or live.step == "note")
			and (live.of == nil or live.of == tab_count(state))
			and source ~= nil and (source == state.spec or key_of(source) == state.key)
		if agent == nil or agent.state ~= "waiting_input" or not same then
			-- PROBE (0.186.3): why a store goes (the user's iPhone: picks taken,
			-- not shown). Goes once the cause is known.
			pcall(function()
				(tern :: any).log.warn("simul probe: store dropped", tostring(pane), "agent=" .. tostring(agent ~= nil),
					"state=" .. tostring(agent and agent.state), "live=" .. tostring(live ~= nil),
					"form=" .. tostring(live and live.form), "step=" .. tostring(live and live.step),
					"of=" .. tostring(live and live.of), "source=" .. tostring(source ~= nil),
					"key=" .. tostring(source ~= nil and key_of(source) == state.key))
			end)
			states[pane] = nil
			if agent ~= nil and FormAnswers.mine(shown) then
				agent.dialog = truth
			end
			changed = true
		else
			state.truth = truth
			agent.dialog = FormAnswers.dialog(state)
		end
	end
	return changed
end

return FormAnswers
