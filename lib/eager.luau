--!strict
-- Eager answers to an omp 18.18 form (lib/ask.luau's header): the card shows
-- what a tap does at once, from the whole form the ask call holds (its
-- `html`, lib/form.luau), and checks omp after.
--
-- A tap on a form (a pick, a check, Other…, a text field's text, Next, the
-- Review's Submit) changes this module's copy of the form (a `State`) and goes
-- to the window as an `answer` record that names the step it was made on
-- (`payload.expect`: the tab, or the Review). The card shows the copy
-- (`Eager.dialog`) in place of the dialog the list read from the pane, so
-- the next tab, a tick or the Review shows before omp drew it. The window
-- sends each record's events in order and waits for omp to reach the step
-- each one names (lib/actions.luau `act_answer`).
--
-- The copy goes, and the card shows omp's own dialog again (the check), once
-- every record of it was acked and the list's dialog shows what the copy
-- shows (the step, tab, picks, typed text and open editor: not the words,
-- which the copy may word otherwise), or SETTLE_S after the last ack when it
-- does not (omp's dialog then corrects the card); at once when a record was
-- refused or failed, or when the agent no longer waits for input. omp's
-- dialog wins every time: the copy is a guess of what omp will draw.
--
-- Pure apart from `Eager.source`, which the roster sets: the whole form of
-- the pane's open ask (lib/transcript.luau `Transcript.ask_form`, or the
-- fixture's).

local C = require("./contracts")
local Ask = require("./ask")
local Form = require("./form")
local radar = require("../radar")

local Eager = {}

local LIMIT = C.LIMIT

-- With every record acked and the pane's dialog still showing something
-- else, the copy goes after this long (whole seconds of `os.time()`, so 4 to
-- 5 s). Longer than the window's reads after an answer (about 2.4 s,
-- `Cross.chase_dialog`), so a list that is merely late never flips a tick
-- back; only a dialog omp drew otherwise corrects the card.
Eager.SETTLE_S = 5

-- What a field holds in the copy: the picked options (by number), Other's
-- typed answer and whether Other is picked, a text field's text.
-- `notes`: omp's note on each option, as the pane last showed them (by
-- option number as a string, as C.FormField's).
export type Value = { picks: { [number]: boolean }, other: boolean, own: string, text: string, notes: { [string]: string }? }

export type State = {
	spec: Form.Spec,
	tab: number, -- 1..#tabs; #tabs + 1 is the Review
	values: { [number]: Value }, -- by the spec's field index
	-- The fields whose value the copy knows: the pane showed them, or a tap
	-- set them (the others hold the form's defaults).
	known: { [number]: boolean },
	-- The copy's id on its answers (`payload.chain`): the window refuses the
	-- rest of a chain once one of its answers did not go (lib/actions.luau).
	chain: string,
	focus: number?, -- the spec field whose editor (or Other's input) is open
	pending: { [string]: boolean }, -- the record ids with no final ack yet
	acked_at: number?, -- os.time() of the newest final ack
	sent: boolean, -- Submit went: the form closes in the pane
	failed: boolean, -- a record was refused or failed: the next sync drops the copy
	at: number, -- os.time() of the last tap
	truth: C.Dialog?, -- the dialog the list read from the pane, which the copy stands in for
	-- The card shows the copy (taps on their way, or omp not caught up yet);
	-- else it shows the pane's dialog and the copy only keeps what the pane
	-- showed of each tab, for the next tap (`seed`).
	shown: boolean,
	-- The Review's rows as the pane showed them, while no tap changed a field
	-- since (the copy may not know every tab's answers).
	review: { answers: { { k: string, v: string } }, notice: string? }?,
	-- What omp says is wrong with each field after a Submit (by spec field
	-- index): the pane's, or the copy's own Submit (`check`). A change to the
	-- field drops it, as omp does.
	errors: { [number]: string },
}

-- The whole form of a pane's open ask, or nil (set by the roster).
Eager.source = function(_pane: number): Form.Spec?
	return nil
end

local function clip_option(text: string): string
	return radar.clip(text, LIMIT.option)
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

local function kind_of(field: Form.Field): string
	return field.kind
end

local function new_value(field: Form.Field): Value
	local picks: { [number]: boolean } = {}
	for i, option in field.options do
		if option.picked then
			picks[i] = true
		end
	end
	return { picks = picks, other = false, own = "", text = field.value }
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
	local own = string.match(value.own, "^%s*(.-)%s*$") or ""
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

local function trim(text: string): string
	return string.match(text, "^%s*(.-)%s*$") or text
end

-- A number as JavaScript writes it in omp's messages ("Must be at least 1").
local function js_number(n: number): string
	if n == math.floor(n) and math.abs(n) < 1e15 then
		return string.format("%d", n)
	end
	return tostring(n)
end

-- What omp says is wrong with a field as it is (omp's `z_`), and whether the
-- copy can tell: a `pattern` is a JavaScript regular expression the copy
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

-- Whether omp would refuse to send the field as it is.
local function needs_fix(field: Form.Field, value: Value): boolean
	return (check(field, value)) ~= nil
end

-- omp's Submit: every field's check, by spec field index; nil when the
-- copy cannot tell (a required field it does not know the value of, from a
-- tab the pane never showed it, or a pattern it cannot run).
local function submit_errors(state: State): { [number]: string }?
	local errors: { [number]: string } = {}
	for fi, field in state.spec.fields do
		if field.required and not state.known[fi] then
			return nil
		end
		local said, judged = check(field, state.values[fi])
		if not judged then
			return nil
		end
		if said ~= nil then
			errors[fi] = said
		end
	end
	return errors
end

-- A read of the copy as lib/ask.luau's `read_form` would read omp's dock, so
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
		read.buttons.submit, read.labels.submit = "eager", "Submit"
		local seen = state.review
		if seen ~= nil then
			read.answers, read.notice = seen.answers, seen.notice
			return read
		end
		local fixes = 0
		for fi, field in spec.fields do
			if needs_fix(field, state.values[fi]) then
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
	for _, fi in tab.fields do
		local field = spec.fields[fi]
		local value = state.values[fi]
		local open = state.focus == fi
		if field.kind == "text" then
			table.insert(fields, {
				label = field_label(field),
				kind = "text",
				items = {},
				multi = false,
				value = value.text,
				well = if open then nil else "eager",
				act = if open then nil else "eager",
				editor = if open then "eager" else nil,
				text = if open then value.text else nil,
				error = state.errors[fi],
			})
		else
			local items: { Ask.Item } = {}
			for i, option in field.options do
				table.insert(items, {
					id = "eager/o" .. tostring(i - 1),
					kind = "option",
					n = i,
					label = option.label,
					picked = value.picks[i] == true,
					recommended = false,
					note = if value.notes ~= nil then value.notes[tostring(i)] else nil,
				})
			end
			if field.other then
				local typed = value.own
				table.insert(items, {
					id = "eager/other",
					kind = "other",
					label = if typed ~= "" then "Other: " .. typed else "Other…",
					picked = value.other,
					recommended = false,
					detail = if typed ~= "" then typed else nil,
				})
			end
			table.insert(fields, {
				label = field_label(field),
				kind = "choice",
				list = "eager",
				items = items,
				multi = field.kind == "many",
				editor = if open then "eager" else nil,
				text = if open then value.own else nil,
				error = state.errors[fi],
			})
		end
	end
	read.fields = fields
	local title = if read.active ~= nil then tab.label else nil
	if title == nil or title == "" then
		title = if fields[1] ~= nil then fields[1].label else ""
	end
	local lines = table.clone(tab.texts)
	table.insert(lines, title)
	read.question = table.concat(lines, "\n")
	if n > 1 then
		read.buttons.next, read.labels.next = "eager", "Next"
	end
	if n <= 1 or state.tab == n then
		read.buttons.submit, read.labels.submit = "eager", "Submit"
	end
	return read
end

-- The dialog the card shows for the copy: `Ask.dialog` of its read, marked as
-- the copy's (`eager`) and with its `chain`. On the step and tab the pane
-- shows, the question in the pane's words (cards key a field's draft on
-- them, lib/model.luau).
function Eager.dialog(state: State): C.Dialog
	local dialog = Ask.dialog(read_of(state))
	local truth = state.truth
	local mine, theirs = dialog.live, if truth ~= nil then truth.live else nil
	if truth ~= nil and mine ~= nil and theirs ~= nil and mine.step == theirs.step and mine.at == theirs.at then
		dialog.question = truth.question
	end
	local extra = dialog :: any
	extra.eager, extra.chain = true, state.chain
	return dialog
end

-- Marks the pane's own dialog (the list's, roster-side) as the same form as
-- the copy: a field the card opened on the copy's tab stays open on omp's
-- (lib/model.luau `holds` matches by chain, tab number and name).
local function mark(state: State, truth: C.Dialog?)
	if truth ~= nil and state.chain ~= "" then
		(truth :: any).chain = state.chain
	end
end

-- Whether a field of the form matches one the card shows from the pane.
local function same_field(field: Form.Field, shown: C.FormField): boolean
	if kind_of(field) ~= shown.kind then
		return false
	end
	if field.kind == "text" then
		return true
	end
	local count = math.min(#field.options, LIMIT.options)
	if #shown.options ~= count or shown.other ~= field.other then
		return false
	end
	for i = 1, count do
		if clip_option(field.options[i].label) ~= shown.options[i] then
			return false
		end
	end
	return true
end

-- Takes what the pane shows (`dialog`, as the list read it) into the copy:
-- its step and tab, the shown tab's fields as the pane shows them, and on
-- the Review its rows. False when the pane's form is not the copy's (another
-- ask, a form the parse reads otherwise, a dialog that is not a form).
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
		if radar.clip(table.concat(labels, " · "), LIMIT.question) ~= dialog.question then
			return false
		end
		state.tab, state.focus = n + 1, nil
		state.review = { answers = live.answers or {}, notice = live.notice }
		return true
	end
	local tab_at = 1
	if n > 1 then
		local at = live.at
		if at == nil or live.of ~= n or spec.tabs[at] == nil or radar.clip(spec.tabs[at].label, LIMIT.answer) ~= live.tab then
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
	state.tab, state.focus, state.review = tab_at, nil, nil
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
			value.notes = if seen.notes ~= nil then table.clone(seen.notes) else nil
		end
		if seen.open then
			state.focus = fi
		end
		state.errors[fi] = seen.error
	end
	return true
end

-- A copy of the form the pane shows (`dialog`, as the list read it), from the
-- whole form; nil when the form does not match what the pane shows. The
-- shown tab's fields start as the pane shows them, the others as the form
-- sets them (until the pane shows them: `seed` while the copy is idle).
function Eager.start(spec: Form.Spec?, dialog: C.Dialog, live: C.Live): State?
	if spec == nil or #spec.tabs == 0 then
		return nil
	end
	local state: State = {
		spec = spec,
		tab = 1,
		values = {},
		known = {},
		errors = {},
		chain = "",
		pending = {},
		sent = false,
		failed = false,
		shown = false,
		at = os.time(),
	}
	for fi, field in spec.fields do
		state.values[fi] = new_value(field)
	end
	return if seed(state, dialog, live) then state else nil
end

-- The step a record made on the copy now is for: the tab, or the Review.
function Eager.expect(state: State): { tab: number?, review: boolean? }
	if state.tab > tab_count(state) then
		return { review = true }
	end
	return { tab = state.tab }
end

-- The copy a card's answer (`payload`, roster.luau `send_answer` or a field's
-- text) goes eager on, from `states` or a new one of the pane's form; nil
-- when the answer waits for omp as before (no form, a step the copy cannot
-- tell, a copy that failed or sent the form). An idle copy first takes what
-- the pane shows (`dialog` is then the list's). Names the step the answer is
-- for in `payload.expect`. The caller stores the copy once its record went.
function Eager.prepare(states: { [number]: State }, agent: C.Agent, dialog: C.Dialog, live: C.Live, payload: { [string]: any }): State?
	if payload.show == true or payload.back == true then
		return nil
	end
	if live.form ~= true or (live.step ~= "question" and live.step ~= "review") then
		return nil
	end
	local state = states[agent.pane]
	if state ~= nil and (state.failed or state.sent) then
		return nil
	end
	if state ~= nil and not state.shown and not seed(state, dialog, live) then
		states[agent.pane] = nil
		state = nil
	end
	if state == nil then
		state = Eager.start(Eager.source(agent.pane), dialog, live)
		if state == nil then
			return nil
		end
		-- Unique enough for one window half's records of one pane.
		state.chain = string.format("%d.%d.%d", agent.pane, os.time(), math.random(1, 1e9))
	end
	payload.expect, payload.chain = Eager.expect(state), state.chain
	return state
end

-- Submit, as omp's (`#kt`): every field is checked; with no error the form
-- goes, else each failing field says why and the first one opens (its tab,
-- and a text field's editor). On a Review the pane showed and no tap changed
-- since, omp's notice must agree. False when the copy cannot tell.
local function submit(state: State): boolean
	local errors = submit_errors(state)
	local seen = state.review
	local all_set = seen ~= nil and string.find(seen.notice or "", "^All set") ~= nil
	if errors == nil then
		if not all_set then
			return false
		end
		errors = {}
	end
	local found = errors :: { [number]: string }
	if seen ~= nil and (next(found) == nil) ~= all_set then
		return false
	end
	state.errors = found
	for t, tab in state.spec.tabs do
		for _, fi in tab.fields do
			if found[fi] ~= nil then
				state.tab, state.review = t, nil
				state.focus = if state.spec.fields[fi].kind == "text" then fi else nil
				return true
			end
		end
	end
	state.sent, state.focus = true, nil
	return true
end

-- Applies one answer payload (roster.luau `send_answer`, lib/reply.luau's
-- `text`) to the copy as omp applies its events. False when the copy cannot
-- tell what omp would show (the copy then goes, and the list shows omp's).
function Eager.apply(state: State, payload: { [string]: any }): boolean
	if state.sent then
		return false
	end
	state.at = os.time()
	local n = tab_count(state)
	if payload.submit == true then
		if state.tab <= n then
			return false
		end
		return submit(state)
	end
	if type(payload.tab) == "number" then
		-- The previous or next tab (the Review is #tabs + 1), as Ask.plan selects it.
		local to = state.tab + (if payload.tab < 0 then -1 else 1)
		if n < 2 or to < 1 or to > n + 1 then
			return false
		end
		state.tab, state.focus = to, nil
		return true
	end
	if state.tab > n then
		return false
	end
	if payload.go == true then
		if n > 1 then
			-- Next, also on the last tab (the Review comes after it).
			state.tab += 1
			state.focus = nil
			return true
		end
		return submit(state)
	end
	local tab = state.spec.tabs[state.tab]
	local fi = if type(payload.field) == "number" then tab.fields[payload.field] else nil
	if fi == nil then
		return false
	end
	local field = state.spec.fields[fi]
	local value = state.values[fi]
	if type(payload.text) == "string" then
		if field.kind == "text" then
			value.text = payload.text
		elseif field.other then
			value.own = payload.text
			value.other = string.find(payload.text, "%S") ~= nil
			if field.kind == "one" and value.other then
				value.picks = {}
			end
		else
			return false
		end
		state.focus, state.review = fi, nil
		state.errors[fi] = nil
		state.known[fi] = true
		return true
	end
	if payload.focus == true then
		if field.kind ~= "text" and not field.other then
			return false
		end
		state.focus = fi
		-- Other… on a radio takes the place of its options (omp clears them).
		if field.kind ~= "text" then
			if field.kind == "one" then
				value.picks = {}
			end
			state.errors[fi], state.review = nil, nil
		end
		return true
	end
	local pick = payload.pick
	if type(pick) == "number" and field.kind ~= "text" and field.options[pick] ~= nil then
		if field.kind == "one" then
			-- A radio's option replaces Other's answer too.
			value.picks = { [pick] = true }
			value.other, value.own = false, ""
		else
			value.picks[pick] = if value.picks[pick] then nil else true
		end
		state.focus, state.review = nil, nil
		state.errors[fi] = nil
		state.known[fi] = true
		return true
	end
	return false
end

-- A tap that went as record `id`: the copy takes it (Eager.apply) and waits
-- for its ack. False when the copy could not take it.
function Eager.tap(state: State, id: string, payload: { [string]: any }): boolean
	if not Eager.apply(state, payload) then
		return false
	end
	state.pending[id] = true
	return true
end

-- An ack of record `id`. True when the card changes: a refusal or failure
-- drops the copy at the next sync.
function Eager.on_ack(states: { [number]: State }, pane: number, id: string, status: string): boolean
	local state = states[pane]
	if state == nil or state.pending[id] == nil then
		return false
	end
	state.pending[id] = nil
	state.acked_at = os.time()
	if status ~= "done" then
		state.failed = true
		return true
	end
	return false
end

-- What a dialog shows that a tap changes: the step and tab, each field's
-- picks, typed text, open editor and whether it has an error, the Review's
-- answers. Not the words of the question, labels and errors, which the copy
-- may word otherwise than omp.
local function signature(dialog: C.Dialog?): string
	local live = if dialog ~= nil then dialog.live else nil
	if live == nil then
		return ""
	end
	local parts: { string } = { live.step, tostring(live.at), tostring(live.of) }
	for _, field in live.fields or {} do
		local marks: { string } = {}
		for i, on in field.picked do
			marks[i] = if on then "1" else "0"
		end
		table.insert(parts, table.concat({ field.kind, table.concat(marks), field.own or "", field.value or "", tostring(field.open), tostring(field.error ~= nil) }, "\2"))
	end
	for _, row in live.answers or {} do
		table.insert(parts, row.v)
	end
	return table.concat(parts, "\1")
end

-- Whether the copy may go: every record acked, and the pane shows what the
-- copy shows, or the wait for that is over (the pane's dialog wins).
local function settled(state: State, truth: C.Dialog?, now: number): boolean
	if next(state.pending) ~= nil then
		return false
	end
	if truth ~= nil and signature(truth) == signature(Eager.dialog(state)) then
		return true
	end
	return now - (state.acked_at or state.at) >= Eager.SETTLE_S
end

-- After each look and tap. A shown copy stands in for the dialog the list
-- read (`State.truth`) until it may go (`settled`): the card then shows the
-- pane's dialog again and the copy turns idle, keeping what it knows of each
-- tab for the next tap, and takes in what the pane shows from then on
-- (`seed`). A copy goes for good when its agent no longer waits for input,
-- its pane shows no dialog with nothing on its way, a record failed, or the
-- pane's form is not the copy's. `find` finds a listed agent. True when a
-- card changed.
function Eager.sync(states: { [number]: State }, list: C.List?, find: (C.List?, number?) -> C.Agent?, now: number): boolean
	local changed = false
	for pane, state in states do
		local agent = find(list, pane)
		local shown = if agent ~= nil then agent.dialog else nil
		-- The list in hand may still hold the copy (no new list came).
		local mine = shown ~= nil and (shown :: any).eager == true
		local truth = if mine then state.truth else shown
		local quiet = next(state.pending) == nil
		if agent == nil or agent.state ~= "waiting_input" or state.failed or (truth == nil and quiet and not state.sent) then
			states[pane] = nil
			if agent ~= nil and mine then
				agent.dialog = truth
			end
			changed = true
		elseif state.shown and settled(state, truth, now) then
			state.shown = false
			if mine then
				agent.dialog = truth
			end
			mark(state, truth)
			changed = true
		elseif state.shown and not mine then
			state.truth = truth
			mark(state, truth)
			agent.dialog = Eager.dialog(state)
			changed = true
		elseif not state.shown and not mine and truth ~= nil and truth.live ~= nil then
			-- The pane still shows the form: a Submit it took did not send it.
			state.sent = false
			if seed(state, truth, truth.live) then
				mark(state, truth)
			else
				states[pane] = nil
			end
		end
	end
	return changed
end

-- Shows the copy on its agent's card now (after a tap).
function Eager.show(state: State, agent: C.Agent)
	local shown = agent.dialog
	if shown == nil or (shown :: any).eager ~= true then
		state.truth = shown
		mark(state, shown)
	end
	state.shown = true
	agent.dialog = Eager.dialog(state)
end

return Eager
