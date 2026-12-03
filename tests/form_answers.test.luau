--!strict
-- Run with: luau tests/form_answers.test.luau
-- lib/form_answers.luau: the card's own answers to an omp 18.18 form, against
-- the docks a real omp drew for the same form (tests/samples/forms.luau): the
-- store starts from what the pane shows, takes the card's changes as omp
-- would, checks Submit as omp does, sends only what the card changed, and
-- stands in for the pane's dialog while the pane shows that form.
local Ask = require("../lib/ask")
local C = require("../lib/contracts")
local FormAnswers = require("../lib/form_answers")
local json = require("./helpers/json")
local forms = require("./samples/forms")

local T = require("./helpers/check")
local check = T.check

local function truth(name: string): C.Dialog
	local read = Ask.read(json.decode((forms :: any)[name]))
	assert(read ~= nil, "no dialog in " .. name)
	return Ask.dialog(read)
end

local function option(label: string, picked: boolean?): any
	return { label = label, value = string.lower(label), picked = picked == true, disabled = false }
end

local function field(name: string, kind: string, extra: any?): any
	local f: any = {
		name = name, label = "", question = name, section = "", kind = kind, select = false,
		options = {}, other = false, value = "", multiline = false, password = false, required = false,
	}
	for k, v in extra or {} do
		f[k] = v
	end
	return f
end

-- The form behind the samples: Store (radios) and Targets (checks) in their
-- fieldsets, then Notes and Days (required) on a third tab.
local function samples_spec(): any
	return {
		tabs = {
			{ label = "Store", fields = { 1 }, texts = { "Testing the Simul card." } },
			{ label = "Targets", fields = { 2 }, texts = {} },
			{ label = "Notes", fields = { 3, 4 }, texts = {} },
		},
		fields = {
			field("store", "one", { question = "Store", section = "Store", options = { option("SQLite"), option("Redis") }, other = true }),
			field("targets", "many", { question = "Targets", section = "Targets", options = { option("npm"), option("GitHub") }, other = true }),
			field("notes", "text", { question = "Notes", label = "Notes", multiline = true }),
			field("days", "text", { question = "Days", label = "Days", value = "30", required = true }),
		},
	}
end

local function live_of(dialog: C.Dialog): C.Live
	return dialog.live :: C.Live
end

local function card_field(state: FormAnswers.State, j: number): C.FormField
	return (live_of(FormAnswers.dialog(state)).fields :: { C.FormField })[j]
end

local function start(): FormAnswers.State
	local choice = truth("choice")
	local state = FormAnswers.start(samples_spec(), choice, live_of(choice))
	assert(state ~= nil, "no store")
	return state :: FormAnswers.State
end

-- Starting: the store follows the tab the pane shows, or there is none.
do
	local state = start()
	local choice = card_field(state, 1)
	check("start: on the pane's tab, with its pick (Redis)", state.tab == 1 and choice.picked[2] and not choice.picked[1])
	local other = truth("other")
	check("start: a store needs the form's whole html", FormAnswers.start(nil, other, live_of(other)) == nil)
	local spec = samples_spec()
	spec.tabs[1].label = "Elsewhere"
	local pane = truth("choice")
	check("start: a form that is not the pane's gives none", FormAnswers.start(spec, pane, live_of(pane)) == nil)
end

-- Changes: on the card at once, as omp takes them; nothing marks the pane.
do
	local state = start()
	check("pick: a radio's pick replaces the other", FormAnswers.apply(state, { field = 1, pick = 1 }) == "changed"
		and card_field(state, 1).picked[1] and not card_field(state, 1).picked[2] and #FormAnswers.target(state).fields == 1)
	check("other: Other's text takes a radio's place", FormAnswers.apply(state, { field = 1, text = "Valkey" }) == "changed"
		and card_field(state, 1).other_on == true and card_field(state, 1).own == "Valkey" and not card_field(state, 1).picked[1])
	check("pick: a radio's pick takes Other back", FormAnswers.apply(state, { field = 1, pick = 2 }) == "changed"
		and not card_field(state, 1).other_on and card_field(state, 1).own == nil)
	local noted = FormAnswers.apply(state, { field = 1, note = 2, text = "only on arm" })
	local notes = card_field(state, 1).notes
	check("note: a note sits on its option", noted == "changed" and notes ~= nil and notes["2"] == "only on arm")
	local view = FormAnswers.dialog(state)
	check("view: the card's dialog shows the pick and the note, marked as the card's", FormAnswers.mine(view)
		and live_of(view).fields ~= nil and (live_of(view).fields :: any)[1].picked[2] == true and (live_of(view).fields :: any)[1].notes["2"] == "only on arm")
	check("note: a blank note removes it", FormAnswers.apply(state, { field = 1, note = 2, text = "  " }) == "changed"
		and card_field(state, 1).notes == nil)
	check("note: an option the field lacks changes nothing", FormAnswers.apply(state, { field = 1, note = 9, text = "x" }) == nil)
	check("tab: Next shows tab 2", FormAnswers.apply(state, { go = true }) == "changed" and state.tab == 2)
	check("check: a check toggles on, then off", FormAnswers.apply(state, { field = 1, pick = 1 }) == "changed" and card_field(state, 1).picked[1]
		and FormAnswers.apply(state, { field = 1, pick = 1 }) == "changed" and not card_field(state, 1).picked[1])
	check("tab: ← and → move one tab, and stop at the ends", FormAnswers.apply(state, { tab = -1 }) == "changed" and state.tab == 1
		and FormAnswers.apply(state, { tab = -1 }) == nil and state.tab == 1)
	check("field: a field the tab lacks changes nothing", FormAnswers.apply(state, { field = 3, pick = 1 }) == nil)
end

-- Submit: omp's checks first; with an error the card opens its tab.
do
	local state = start()
	state.tab = 3
	FormAnswers.apply(state, { field = 2, text = "" })
	state.tab = 4
	check("submit: a required field left empty stops it, and its tab shows", FormAnswers.apply(state, { submit = true }) == "errors"
		and state.tab == 3)
	local view = FormAnswers.dialog(state)
	check("submit: the field says why on the card", (live_of(view).fields :: any)[2].error == "Required")
	FormAnswers.apply(state, { field = 2, text = "14" })
	check("submit: a change drops its error", card_field(state, 2).error == nil)
	state.tab = 4
	check("submit: with nothing wrong it may send", FormAnswers.apply(state, { submit = true }) == "ready")
end

-- Target: only what the card changed, with what the window needs to find it.
do
	local state = start()
	FormAnswers.apply(state, { field = 1, pick = 1 })
	FormAnswers.apply(state, { field = 1, note = 1, text = "for now" })
	state.tab = 3
	FormAnswers.apply(state, { field = 2, text = "7" })
	local target = FormAnswers.target(state)
	check("target: the ask id and tabs identify the pane's form", target.ask == "v" and table.concat(target.tabs, "|") == "Store|Targets|Notes")
	check("target: only the fields the card changed", #target.fields == 2, tostring(#target.fields))
	local store, days = target.fields[1], target.fields[2]
	check("target: a radio by its tab, place, index, picks, note and labels", store.t == 1 and store.j == 1 and store.f == 0 and store.kind == "one"
		and #store.picks == 1 and store.picks[1] == 1 and store.notes["1"] == "for now" and table.concat(store.labels, "|") == "SQLite|Redis")
	check("target: a text field by its tab, place and index (omp's edit:<i>)", days.t == 3 and days.j == 2 and days.f == 3 and days.kind == "text" and days.text == "7")
end

-- Sync: the store stands in while the pane shows its form, and goes after.
do
	local spec = samples_spec()
	FormAnswers.source = function(_pane: number): any
		return spec
	end
	local choice = truth("choice")
	local state = FormAnswers.start(spec, choice, live_of(choice)) :: FormAnswers.State
	FormAnswers.apply(state, { field = 1, pick = 1 })
	local agent: any = { pane = 5, state = "waiting_input", dialog = choice }
	local list: any = { agents = { agent } }
	local function find(l: any, pane: number?): C.Agent?
		for _, a in (if l ~= nil then l.agents else {}) :: { any } do
			if a.pane == pane then
				return a
			end
		end
		return nil
	end
	local states: { [number]: FormAnswers.State } = { [5] = state }
	FormAnswers.sync(states, list, find)
	check("sync: over the pane's form, the card's answers show", FormAnswers.mine(agent.dialog) and states[5] ~= nil)
	-- The same html parsed again: the same form.
	FormAnswers.source = function(_pane: number): any
		return samples_spec()
	end
	agent.dialog = truth("other")
	FormAnswers.sync(states, list, find)
	check("sync: the same form parsed again keeps the store", states[5] ~= nil and FormAnswers.mine(agent.dialog))
	agent.dialog = nil
	FormAnswers.sync(states, list, find)
	check("sync: a pane with no dialog drops it", states[5] == nil and agent.dialog == nil)
	states[5] = state
	agent.dialog = choice
	FormAnswers.source = function(_pane: number): any
		local other = samples_spec()
		other.fields[1].options[1].label = "Postgres"
		return other
	end
	FormAnswers.sync(states, list, find)
	check("sync: a new ask's form drops it, and the pane's dialog shows", states[5] == nil and agent.dialog == choice)
	states[5] = state
	agent.state = "working"
	FormAnswers.source = function(_pane: number): any
		return spec
	end
	FormAnswers.sync(states, list, find)
	check("sync: an agent that no longer asks drops it", states[5] == nil)
	states[5] = state
	agent.state, agent.dialog = "waiting_input", FormAnswers.dialog(state)
	FormAnswers.drop(states, 5, agent)
	check("drop: the card shows the pane's dialog again", states[5] == nil and not FormAnswers.mine(agent.dialog))
	local before = truth("text")
	local notes = FormAnswers.start(spec, before, live_of(before)) :: FormAnswers.State
	FormAnswers.apply(notes, { field = 1, text = "from the card" })
	states[5] = notes
	local after = truth("text_days")
	local pane_fields = live_of(after).fields :: { C.FormField }
	pane_fields[1].error = "Pane error on Notes"
	pane_fields[2].error = "Pane error on Days"
	agent.dialog = after
	FormAnswers.sync(states, list, find)
	local fields = live_of(agent.dialog).fields :: { C.FormField }
	check("sync: untouched Days takes the pane's value and error", fields[2].value == "14" and fields[2].error == "Pane error on Days",
		tostring(fields[2].value) .. " / " .. tostring(fields[2].error))
	check("sync: edited Notes keeps the card's value and error", fields[1].value == "from the card" and fields[1].error == nil)
	check("sync: only the edited field goes to Submit", #FormAnswers.target(notes).fields == 1 and FormAnswers.target(notes).fields[1].f == 2)

	FormAnswers.apply(notes, { tab = -1 })
	agent.dialog = truth("text_days")
	FormAnswers.sync(states, list, find)
	check("sync: a pane update on a different tab leaves the card on its tab", live_of(agent.dialog).at == 2)
	FormAnswers.apply(notes, { tab = 1 })
	fields = live_of(FormAnswers.dialog(notes)).fields :: { C.FormField }
	check("sync: the untouched field clears its error when the pane clears it", fields[2].value == "14" and fields[2].error == nil)

	states[5] = FormAnswers.start(spec, choice, live_of(choice)) :: FormAnswers.State
	agent.dialog = truth("other")
	FormAnswers.sync(states, list, find)
	FormAnswers.apply(states[5], { tab = 1 })
	fields = live_of(FormAnswers.dialog(states[5])).fields :: { C.FormField }
	check("sync: visiting a tab first in the pane brings its picks to the card", fields[1].picked[1] and fields[1].picked[2])

	local blank = truth("text_days")
	local blank_fields = live_of(blank).fields :: { C.FormField }
	blank_fields[2].value = ""
	local checked = FormAnswers.start(spec, blank, live_of(blank)) :: FormAnswers.State
	states[5] = checked
	FormAnswers.apply(checked, { go = true })
	assert(FormAnswers.apply(checked, { submit = true }) == "errors")
	agent.dialog = table.clone(blank)
	FormAnswers.sync(states, list, find)
	fields = live_of(agent.dialog).fields :: { C.FormField }
	check("sync: an unchanged pane snapshot does not hide the card's required error", fields[2].error == "Required")
	agent.dialog = truth("text_days")
	FormAnswers.sync(states, list, find)
	fields = live_of(agent.dialog).fields :: { C.FormField }
	check("sync: a valid pane edit clears the card's required error", fields[2].value == "14" and fields[2].error == nil)

	local review = truth("review")
	local reviewing = FormAnswers.start(spec, review, live_of(review)) :: FormAnswers.State
	states[5] = reviewing
	agent.dialog = truth("text_days")
	pane_fields = live_of(agent.dialog).fields :: { C.FormField }
	pane_fields[2].value = "21"
	FormAnswers.sync(states, list, find)
	local answers = live_of(agent.dialog).answers or {}
	check("sync: Review keeps other tabs' answers and refreshes only the pane's tab",
		answers[1].v == "Redis" and answers[2].v == "npm, GitHub, Other: Docker" and answers[4].v == "21",
		string.format("%s / %s / %s", answers[1].v, answers[2].v, answers[4].v))
	FormAnswers.apply(reviewing, { tab = -1 })
	FormAnswers.apply(reviewing, { field = 2, text = "28" })
	FormAnswers.apply(reviewing, { go = true })
	agent.dialog = review
	FormAnswers.sync(states, list, find)
	answers = live_of(agent.dialog).answers or {}
	check("sync: a later pane Review keeps the card's edit and the other tabs' answers",
		answers[1].v == "Redis" and answers[2].v == "npm, GitHub, Other: Docker" and answers[4].v == "28",
		string.format("%s / %s / %s", answers[1].v, answers[2].v, answers[4].v))
	FormAnswers.apply(reviewing, { tab = -1 })
	FormAnswers.apply(reviewing, { field = 2, text = "" })
	FormAnswers.apply(reviewing, { go = true })
	local invalid = live_of(FormAnswers.dialog(reviewing))
	check("Review still reports a card edit that needs a fix", invalid.notice == "1 answer needs a fix · Submit opens the first", invalid.notice)

	local blank_review = truth("review")
	local blank_review_live = live_of(blank_review)
	local blank_answers = blank_review_live.answers :: { { k: string, v: string } }
	blank_answers[4].v = "—"
	blank_review_live.notice = "1 answer needs a fix · Submit opens the first"
	local fixed = FormAnswers.start(spec, blank_review, blank_review_live) :: FormAnswers.State
	FormAnswers.apply(fixed, { tab = -1 })
	FormAnswers.apply(fixed, { field = 2, text = "14" })
	FormAnswers.apply(fixed, { go = true })
	local corrected = live_of(FormAnswers.dialog(fixed))
	check("Review clears the pane's warning after the card fixes its last error",
		corrected.notice == "All set · Submit sends these answers", corrected.notice)
	check("Review can send the corrected Days answer", FormAnswers.apply(fixed, { submit = true }) == "ready")

	local uncertain_spec = samples_spec()
	uncertain_spec.fields[1].required = true
	local uncertain_review = truth("review")
	local uncertain_live = live_of(uncertain_review)
	local uncertain_rows = uncertain_live.answers :: { { k: string, v: string } }
	uncertain_rows[1].v = "—"
	uncertain_live.notice = blank_review_live.notice
	local uncertain = FormAnswers.start(uncertain_spec, uncertain_review, uncertain_live) :: FormAnswers.State
	FormAnswers.apply(uncertain, { tab = -1 })
	FormAnswers.apply(uncertain, { field = 2, text = "14" })
	FormAnswers.apply(uncertain, { go = true })
	local remaining = live_of(FormAnswers.dialog(uncertain))
	check("Review keeps the pane's warning when another required field remains unknown",
		remaining.notice == uncertain_live.notice and remaining.answers ~= nil and remaining.answers[1].v == "—", remaining.notice)

	local prior = truth("text_days")
	local on_review = FormAnswers.start(spec, prior, live_of(prior)) :: FormAnswers.State
	FormAnswers.apply(on_review, { go = true })
	states[5] = on_review
	agent.dialog = blank_review
	FormAnswers.sync(states, list, find)
	check("Review does not validate a stale full value once the pane shows a different answer",
		live_of(agent.dialog).notice == blank_review_live.notice, live_of(agent.dialog).notice)

	local sqlite = truth("choice")
	pane_fields = live_of(sqlite).fields :: { C.FormField }
	pane_fields[1].picked = { true, false }
	local noop = FormAnswers.start(spec, choice, live_of(choice)) :: FormAnswers.State
	states[5] = noop
	FormAnswers.apply(noop, { field = 1, pick = 2 })
	agent.dialog = sqlite
	FormAnswers.sync(states, list, find)
	fields = live_of(agent.dialog).fields :: { C.FormField }
	check("sync: tapping the selected radio neither blocks the pane's next pick nor submits a field",
		fields[1].picked[1] and not fields[1].picked[2] and #FormAnswers.target(noop).fields == 0,
		tostring(fields[1].picked[1]) .. " / " .. tostring(#FormAnswers.target(noop).fields))
	local reverted = FormAnswers.start(spec, choice, live_of(choice)) :: FormAnswers.State
	states[5] = reverted
	FormAnswers.apply(reverted, { field = 1, pick = 1 })
	FormAnswers.apply(reverted, { field = 1, pick = 2 })
	agent.dialog = sqlite
	FormAnswers.sync(states, list, find)
	fields = live_of(agent.dialog).fields :: { C.FormField }
	check("sync: a real edit followed by a deliberate revert keeps the card's pick", fields[1].picked[2] and #FormAnswers.target(reverted).fields == 1)

	local flat_spec: any = { tabs = { { label = "", fields = { 1 }, texts = {} } },
		fields = { field("notes", "text", { multiline = true, minlength = 6 }) } }
	FormAnswers.source = function(_pane: number): any return flat_spec end
	local unfolded = truth("text")
	local unfolded_live = live_of(unfolded)
	pane_fields = unfolded_live.fields :: { C.FormField }
	pane_fields[1].value = "hello\n\n"
	unfolded_live.all, unfolded_live.at, unfolded_live.of, unfolded_live.tab = true, nil, nil, nil
	unfolded_live.fields = { pane_fields[1] }
	local flat = FormAnswers.start(flat_spec, unfolded, unfolded_live) :: FormAnswers.State
	states[5] = flat
	local folded = table.clone(unfolded)
	local summary = table.clone(pane_fields[1])
	summary.folded, summary.value = true, "hello"
	local folded_live = table.clone(unfolded_live)
	folded_live.fields = { summary }
	folded.live = folded_live
	agent.dialog = folded
	FormAnswers.sync(states, list, find)
	fields = live_of(agent.dialog).fields :: { C.FormField }
	local submit = FormAnswers.apply(flat, { submit = true })
	check("sync: a folded text summary keeps the full answer for validation", fields[1].value == "hello\n\n" and submit == "ready", submit)
	-- omp has "world\n\n", but Simul sees only its summary before Submit.
	summary.value = "world"
	agent.dialog = folded
	FormAnswers.sync(states, list, find)
	fields = live_of(agent.dialog).fields :: { C.FormField }
	check("sync: a different folded summary updates the untouched text without marking it as full",
		fields[1].value == "world" and fields[1].folded == true)
	local partial_submit = FormAnswers.apply(flat, { submit = true })
	local target = FormAnswers.target(flat)
	check("sync: Submit leaves a changed folded summary for omp to validate and does not send it back",
		partial_submit == "ready" and #target.fields == 0, string.format("%s / %d fields", tostring(partial_submit), #target.fields))
	-- The same five characters now come from the full editor.
	pane_fields[1].value = "world"
	agent.dialog = unfolded
	FormAnswers.sync(states, list, find)
	check("sync: reopening the editor restores validation of its full text", FormAnswers.apply(flat, { submit = true }) == "errors")
	FormAnswers.apply(flat, { field = 1, text = "world\n\n" })
	target = FormAnswers.target(flat)
	check("sync: Submit can send an explicit full edit after seeing a summary",
		FormAnswers.apply(flat, { submit = true }) == "ready" and #target.fields == 1 and target.fields[1].text == "world\n\n")

	summary.value = "line one line two"
	local same_summary = FormAnswers.start(flat_spec, folded, folded_live) :: FormAnswers.State
	states[5] = same_summary
	FormAnswers.apply(same_summary, { field = 1, text = "line one line two" })
	pane_fields[1].value = "line one\nline two"
	agent.dialog = unfolded
	FormAnswers.sync(states, list, find)
	target = FormAnswers.target(same_summary)
	check("sync: an explicit edit equal to the folded summary wins when the pane opens the full text",
		FormAnswers.apply(same_summary, { submit = true }) == "ready" and #target.fields == 1 and target.fields[1].text == "line one line two",
		tostring(#target.fields) .. " fields")
	local same_full = FormAnswers.start(flat_spec, unfolded, unfolded_live) :: FormAnswers.State
	FormAnswers.apply(same_full, { field = 1, text = "line one\nline two" })
	target = FormAnswers.target(same_full)
	check("an explicit text edit equal to the pane's full value is still sent",
		#target.fields == 1 and target.fields[1].text == "line one\nline two", tostring(#target.fields) .. " fields")
end

-- omp 19's card (tests/samples/cards.luau): no tabs, so the store holds every
-- field in one, seeded from the open field and the folded ones' pills, and
-- Submit sends each changed field by its place in the whole form.
do
	local Form = require("../lib/form")
	local cards = require("./samples/cards")
	local html = '<form><p>Context line before the questions.</p><fieldset><legend>Pick one channel</legend><label><input type="radio" name="channel" value="stable" checked> Stable</label><label><input type="radio" name="channel" value="beta"> Beta</label></fieldset><fieldset><legend>Checks to run</legend><label><input type="checkbox" name="checks" value="lint"> Lint</label><label><input type="checkbox" name="checks" value="tests"> Tests</label></fieldset><fieldset><legend>Text</legend><label>Comment <input type="text" name="comment"></label><label>Tier <select name="tier"><option value="free">Free</option><option value="pro">Pro</option></select></label></fieldset></form>'
	local read = Ask.read(json.decode(cards.pills))
	assert(read ~= nil, "no card")
	local dialog = Ask.dialog(read)
	local required_html = string.gsub(html, 'name="comment"', 'name="comment" required')
	local required_comment = FormAnswers.start(Form.parse(required_html), dialog, live_of(dialog)) :: FormAnswers.State
	FormAnswers.apply(required_comment, { field = 1, pick = 2 })
	local needs_comment = FormAnswers.apply(required_comment, { submit = true })
	local required_fields = live_of(FormAnswers.dialog(required_comment)).fields :: { C.FormField }
	check("Submit stops before sending the radio edit when the folded required Comment is empty",
		needs_comment == "errors" and required_fields[3].error == "Required",
		string.format("%s / %s", tostring(needs_comment), tostring(required_fields[3].error)))
	local state = FormAnswers.start(Form.parse(html), dialog, dialog.live :: C.Live)
	check("card: a store starts from a card whose folded checks look like radios", state ~= nil)
	if state ~= nil then
		local shown = FormAnswers.dialog(state)
		local fields = (shown.live :: C.Live).fields or {}
		check("card: one tab of every field, the pills' picks seeded", #fields == 4 and (shown.live :: C.Live).at == nil
			and fields[2].kind == "many" and fields[2].picked[2] and fields[4].picked[2], tostring(#fields))
		check("card: the store's question is the card's", shown.question == dialog.question, shown.question)
		FormAnswers.apply(state, { field = 3, text = "hi" })
		local target = FormAnswers.target(state)
		check("card: Submit sends a changed field by its place in the whole form",
			#target.fields == 1 and target.fields[1].t == 1 and target.fields[1].j == 3 and target.fields[1].f == 2)
	end
	-- omp clips a long pill itself, shorter than the card's clip: the store
	-- still starts (2026-11-19: it did not, and every pick reverted).
	local long_html = string.gsub(html, "> Tests</label>", "> Tests that run on every push to main</label>")
	local clipped = table.clone(dialog)
	local clipped_live = table.clone(dialog.live :: C.Live)
	clipped_live.fields = table.clone(clipped_live.fields or {})
	local pills = table.clone(clipped_live.fields[2])
	pills.options = table.clone(pills.options)
	pills.options[2] = "Tests that run on e…"
	clipped_live.fields[2] = pills
	clipped.live = clipped_live
	check("card: a store starts when omp clips a pill", pills.folded == true and FormAnswers.start(Form.parse(long_html), clipped, clipped_live) ~= nil)
	check("card: a clipped pill of another option is no match", FormAnswers.start(Form.parse(html), clipped, clipped_live) == nil)
	-- A tap on Other picks it at once (the radio leaves Stable); its field
	-- closing blank puts Stable back; typed text keeps Other.
	local other_state = FormAnswers.start(Form.parse(html), dialog, dialog.live :: C.Live)
	if other_state ~= nil then
		local function channel(): C.FormField
			return ((FormAnswers.dialog(other_state).live :: C.Live).fields or {})[1]
		end
		check("other: Stable is picked to start", channel().picked[1] == true and channel().other_on == nil)
		check("other: a tap picks it with no text yet, and Stable goes",
			FormAnswers.apply(other_state, { field = 1, other = true }) == "changed" and channel().other_on == true and channel().picked[1] ~= true and channel().own == nil)
		check("other: a second tap changes nothing", FormAnswers.apply(other_state, { field = 1, other = true }) == nil)
		FormAnswers.apply(other_state, { field = 1, other = false })
		check("other: its field closing blank puts Stable back", channel().picked[1] == true and channel().other_on == nil)
		check("other: previewing and closing Other stages no Submit edit", #FormAnswers.target(other_state).fields == 0)
		FormAnswers.apply(other_state, { field = 1, other = true })
		FormAnswers.apply(other_state, { field = 1, text = "  " })
		check("other: blank text sent puts Stable back too", channel().picked[1] == true and channel().other_on == nil)
		FormAnswers.apply(other_state, { field = 1, other = true })
		FormAnswers.apply(other_state, { field = 1, text = "canary" })
		check("other: typed text keeps Other and its text", channel().own == "canary" and channel().other_on == true and channel().picked[1] ~= true)
		check("other: closing a field with text keeps it", FormAnswers.apply(other_state, { field = 1, other = false }) == nil and channel().own == "canary")
		check("other: a check field's Other is checked beside its picks",
			FormAnswers.apply(other_state, { field = 2, other = true }) == "changed" and ((FormAnswers.dialog(other_state).live :: C.Live).fields or {})[2].picked[2] == true)
		FormAnswers.apply(other_state, { field = 1, pick = 1 })
		FormAnswers.apply(other_state, { field = 1, other = true })
		FormAnswers.apply(other_state, { submit = true })
		check("other: Submit with Other still blank puts Stable back", channel().picked[1] == true and channel().other_on == nil)
	else
		check("other: a store starts", false)
	end
end

T.done()
