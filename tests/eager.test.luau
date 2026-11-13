--!strict
-- Run with: luau tests/eager.test.luau
-- lib/eager.luau: the card's copy of an omp 18.18 form, against the docks a
-- real omp drew for the same form (tests/samples/forms.luau): the copy starts
-- from what the pane shows, takes taps as omp does, and goes once the pane
-- shows the same, at once on a refusal, and after SETTLE_S otherwise.
local Ask = require("../lib/ask")
local C = require("../lib/contracts")
local Eager = require("../lib/eager")
local json = require("./helpers/json")
local forms = require("./samples/forms")

local failures = 0
local function check(name: string, ok: boolean, detail: string?)
	if ok then
		print("ok   " .. name)
	else
		failures += 1
		print("FAIL " .. name .. (if detail then ": " .. detail else ""))
	end
end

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
-- fieldsets, then Notes and Days on a third tab.
local function samples_spec(): any
	return {
		tabs = {
			{ label = "Store", fields = { 1 }, texts = { "Testing the radar card." } },
			{ label = "Targets", fields = { 2 }, texts = {} },
			{ label = "Notes", fields = { 3, 4 }, texts = {} },
		},
		fields = {
			field("store", "one", { question = "Store", section = "Store", options = { option("SQLite"), option("Redis") }, other = true }),
			field("targets", "many", { question = "Targets", section = "Targets", options = { option("npm"), option("GitHub") }, other = true }),
			field("notes", "text", { question = "Notes", label = "Notes", multiline = true }),
			field("days", "text", { question = "Days", label = "Days", value = "30" }),
		},
	}
end

local function live_of(dialog: C.Dialog): C.Live
	return dialog.live :: C.Live
end

local function list_with(dialog: C.Dialog?): (any, C.Agent)
	local agent: any = { pane = 5, state = "waiting_input", dialog = dialog }
	return { agents = { agent } }, agent
end

local function find(list: any, pane: number?): C.Agent?
	for _, agent in (if list ~= nil then list.agents else {}) :: { any } do
		if agent.pane == pane then
			return agent
		end
	end
	return nil
end

-- Starting: the copy follows the tab the pane shows, or there is none.
do
	local choice = truth("choice")
	local state = Eager.start(samples_spec(), choice, live_of(choice))
	check("start: the copy starts on the tab the pane shows, with its picks", state ~= nil and state.tab == 1 and state.values[1].picks[2] == true and state.values[1].picks[1] == nil)
	local other_spec = samples_spec()
	other_spec.tabs[1].label = "Database"
	check("start: a form whose tab is named otherwise gives no copy", Eager.start(other_spec, choice, live_of(choice)) == nil)
	local fewer = samples_spec()
	table.remove(fewer.fields[1].options, 2)
	check("start: a form whose options differ gives no copy", Eager.start(fewer, choice, live_of(choice)) == nil)
	check("start: no form gives no copy", Eager.start(nil, choice, live_of(choice)) == nil)
	local review = truth("review")
	local at_review = Eager.start(samples_spec(), review, live_of(review))
	check("start: on the Review, the copy is at the Review", at_review ~= nil and at_review.tab == 4)
end

local function deep_equal(a: any, b: any): boolean
	if type(a) ~= "table" or type(b) ~= "table" then
		return a == b
	end
	for k, v in a do
		if not deep_equal(v, b[k]) then
			return false
		end
	end
	for k in b do
		if a[k] == nil then
			return false
		end
	end
	return true
end

-- The parser's form (lib/form.luau) of the HTML behind the samples gives a
-- copy that starts on every tab omp drew, and whose Review is omp's.
do
	local Form = require("../lib/form")
	local spec = Form.parse([[
<form>
	<p>Testing the radar card.</p>
	<fieldset>
		<legend>Store</legend>
		<label><input type="radio" name="store" value="sqlite"> SQLite</label>
		<label><input type="radio" name="store" value="redis"> Redis</label>
	</fieldset>
	<fieldset>
		<legend>Targets</legend>
		<label><input type="checkbox" name="targets" value="npm"> npm</label>
		<label><input type="checkbox" name="targets" value="github"> GitHub</label>
	</fieldset>
	<label for="notes">Notes</label>
	<textarea id="notes" name="notes" rows="4"></textarea>
	<label for="days">Days</label>
	<input id="days" name="days" type="number" value="30" min="1" max="90">
</form>
]])
	for _, name in { "choice", "other", "text", "text_days", "review" } do
		local shown = truth(name)
		check("parsed form: a copy starts on the sample " .. name, Eager.start(spec, shown, live_of(shown)) ~= nil)
	end
	local choice = truth("choice")
	local state = Eager.start(spec, choice, live_of(choice)) :: Eager.State
	check("parsed form: the copy's first tab is omp's, word for word", Eager.dialog(state).question == choice.question and deep_equal(live_of(Eager.dialog(state)), live_of(choice)))
end

-- Taps: the copy changes as omp would, and each names the step it was made on.
do
	local choice = truth("choice")
	local state = Eager.start(samples_spec(), choice, live_of(choice)) :: Eager.State
	check("copy: the copy of an untouched form shows what the pane shows", Eager.dialog(state).live ~= nil and live_of(Eager.dialog(state)).at == 1
		and live_of(Eager.dialog(state)).tab == "Store" and live_of(Eager.dialog(state)).submit == "Next")
	check("expect: a tap on tab 1 names tab 1", Eager.expect(state).tab == 1)
	check("pick: a radio takes the tapped option only", Eager.apply(state, { field = 1, pick = 1, label = "SQLite" })
		and live_of(Eager.dialog(state)).fields ~= nil and table.concat({ tostring((live_of(Eager.dialog(state)).fields :: any)[1].picked[1]), tostring((live_of(Eager.dialog(state)).fields :: any)[1].picked[2]) }, ",") == "true,false")
	Eager.apply(state, { field = 1, pick = 2, label = "Redis" })
	check("next: Next shows the next tab at once", Eager.apply(state, { go = true }) and state.tab == 2 and live_of(Eager.dialog(state)).tab == "Targets" and Eager.expect(state).tab == 2)
	Eager.apply(state, { field = 1, pick = 1, label = "npm" })
	Eager.apply(state, { field = 1, pick = 2, label = "GitHub" })
	local fields = live_of(Eager.dialog(state)).fields :: { C.FormField }
	check("checks: each tap toggles its check", fields[1].kind == "many" and fields[1].picked[1] == true and fields[1].picked[2] == true)
	Eager.apply(state, { field = 1, pick = 2, label = "GitHub" })
	fields = live_of(Eager.dialog(state)).fields :: { C.FormField }
	check("checks: a second tap unchecks", fields[1].picked[2] == false)
	Eager.apply(state, { field = 1, pick = 2, label = "GitHub" })
	check("other: Other… opens its input", Eager.apply(state, { field = 1, focus = true }) and (live_of(Eager.dialog(state)).fields :: any)[1].open == true)
	Eager.apply(state, { field = 1, text = "Docker" })
	check("other: its text is the field's own answer, the checks stay", (live_of(Eager.dialog(state)).fields :: any)[1].own == "Docker" and (live_of(Eager.dialog(state)).fields :: any)[1].picked[1] == true)
	Eager.apply(state, { go = true })
	check("next: the last question tab", state.tab == 3 and live_of(Eager.dialog(state)).tab == "Notes" and live_of(Eager.dialog(state)).submit == "Next")
	Eager.apply(state, { field = 1, focus = true })
	Eager.apply(state, { field = 1, text = "ship it\nfriday" })
	Eager.apply(state, { field = 2, focus = true })
	Eager.apply(state, { field = 2, text = "14" })
	fields = live_of(Eager.dialog(state)).fields :: { C.FormField }
	check("text: a text field takes its text, and one editor is open", fields[1].value == "ship it\nfriday" and fields[1].open == false and fields[2].value == "14" and fields[2].open == true)
	check("next: Next on the last tab opens the Review", Eager.apply(state, { go = true }) and state.tab == 4 and live_of(Eager.dialog(state)).step == "review" and Eager.expect(state).review == true)
	check("tab: ← on the Review shows the last tab, → the Review again, and no further", Eager.apply(state, { tab = -1 }) and state.tab == 3
		and Eager.apply(state, { tab = 1 }) and state.tab == 4 and not Eager.apply(state, { tab = 1 }) and state.tab == 4)

	-- The copy's Review against the Review omp drew for the same answers.
	local review = truth("review")
	local mine = Eager.dialog(state)
	local function rows(d: C.Dialog): string
		local out: { string } = {}
		for _, row in live_of(d).answers or {} do
			table.insert(out, row.k .. "=" .. row.v)
		end
		return table.concat(out, "; ")
	end
	check("review: the copy's answers are omp's", rows(mine) == rows(review), rows(mine) .. " / " .. rows(review))
	check("review: the copy's notice and button are omp's", live_of(mine).notice == live_of(review).notice and live_of(mine).submit == live_of(review).submit)
	check("review: the copy's question is omp's", mine.question == review.question, mine.question .. " / " .. review.question)
	check("submit: Submit from the Review sends the form", Eager.apply(state, { submit = true }) and state.sent)
	check("submit: nothing applies after the form went", not Eager.apply(state, { go = true }))
end

-- A tab's question and fields as omp draws them, and a single-tab form.
do
	local choice = truth("choice")
	local state = Eager.start(samples_spec(), choice, live_of(choice)) :: Eager.State
	check("words: the copy's question on the first tab is omp's", Eager.dialog(state).question == choice.question, Eager.dialog(state).question .. " / " .. choice.question)
	local one: any = {
		tabs = { { label = "Name", fields = { 1 }, texts = {} } },
		fields = { field("name", "text", { label = "Name", required = true }) },
	}
	local live: C.Live = { step = "question", multi = false, picked = {}, other = false, form = true, submit = "Submit",
		fields = { { label = "Name *", kind = "text", options = {}, picked = {}, other = false, value = "", open = false } } }
	local single = Eager.start(one, { question = "Name *", options = {}, live = live }, live)
	check("single: a one-tab form starts with no tabs", single ~= nil and Eager.expect(single :: Eager.State).tab == 1 and live_of(Eager.dialog(single :: Eager.State)).at == nil)
	local s = single :: Eager.State
	check("single: Submit with a required field empty keeps the form open", Eager.apply(s, { go = true }) and not s.sent and s.tab == 1)
	Eager.apply(s, { field = 1, text = "The user" })
	check("single: Submit with it filled sends the form", Eager.apply(s, { go = true }) and s.sent)
end

-- Other's text on a radio goes with a pick of an option; a Submit the copy
-- cannot judge (a required field on a tab the pane never showed, a Review
-- whose notice asks for a fix) is not taken.
do
	local choice = truth("choice")
	local state = Eager.start(samples_spec(), choice, live_of(choice)) :: Eager.State
	Eager.apply(state, { field = 1, focus = true })
	Eager.apply(state, { field = 1, text = "Postgres" })
	Eager.apply(state, { field = 1, pick = 1, label = "SQLite" })
	local fields = live_of(Eager.dialog(state)).fields :: { C.FormField }
	check("radio: a pick after Other's text drops that text", fields[1].own == nil and fields[1].picked[1] == true and state.values[1].own == "")

	local spec = samples_spec()
	spec.fields[4].required = true
	local unknown = Eager.start(spec, choice, live_of(choice)) :: Eager.State
	Eager.apply(unknown, { go = true })
	Eager.apply(unknown, { go = true })
	Eager.apply(unknown, { go = true })
	check("submit: with a required field the pane never showed, the copy does not take Submit", unknown.tab == 4 and not Eager.apply(unknown, { submit = true }) and not unknown.sent)

	local review = truth("review")
	local at_review = Eager.start(spec, review, live_of(review)) :: Eager.State
	check("submit: on a Review the pane showed all set, Submit sends", Eager.apply(at_review, { submit = true }) and at_review.sent)
	local fixes = truth("review")
	;(live_of(fixes) :: any).notice = "1 answer needs a fix · Submit opens the first"
	local at_fixes = Eager.start(spec, fixes, live_of(fixes)) :: Eager.State
	check("submit: on a Review that asks for a fix, the copy does not take Submit", not Eager.apply(at_fixes, { submit = true }) and not at_fixes.sent)
end

-- Submit checks every field as omp does (`z_`): text in a number field
-- sends the copy back to its tab, with omp's words under the field, and a
-- change to the field drops them (user, 2026-11-11: "the ask reverts to q2
-- of 3 after i tap submit": omp's own Submit did that, for text in a number
-- field, and the card did not say why).
do
	local spec = samples_spec()
	local days = spec.fields[4]
	days.type, days.min, days.max = "number", 1, 90
	local choice = truth("choice")
	local state = Eager.start(spec, choice, live_of(choice)) :: Eager.State
	Eager.apply(state, { go = true })
	Eager.apply(state, { go = true })
	Eager.apply(state, { field = 2, focus = true })
	Eager.apply(state, { field = 2, text = "set a pretty high bar" })
	Eager.apply(state, { go = true })
	check("validate: the Review says an answer needs a fix", live_of(Eager.dialog(state)).notice == "1 answer needs a fix · Submit opens the first",
		tostring(live_of(Eager.dialog(state)).notice))
	check("validate: Submit opens the field that needs a fix, as omp does", Eager.apply(state, { submit = true }) and not state.sent and state.tab == 3 and state.focus == 4)
	local fields = live_of(Eager.dialog(state)).fields :: { C.FormField }
	check("validate: the field says what omp says", fields[2].error == "Enter a number" and fields[2].open and fields[1].error == nil, tostring(fields[2].error))
	Eager.apply(state, { field = 2, text = "0.5" })
	fields = live_of(Eager.dialog(state)).fields :: { C.FormField }
	check("validate: a change to the field drops its error", fields[2].error == nil)
	Eager.apply(state, { go = true })
	Eager.apply(state, { submit = true })
	fields = live_of(Eager.dialog(state)).fields :: { C.FormField }
	check("validate: below min says so", state.tab == 3 and fields[2].error == "Must be at least 1", tostring(fields[2].error))
	Eager.apply(state, { field = 2, text = "14" })
	Eager.apply(state, { go = true })
	check("validate: with every field right, Submit sends", Eager.apply(state, { submit = true }) and state.sent)

	local patterned = samples_spec()
	patterned.fields[3].pattern = "[a-z ]+"
	local unknown = Eager.start(patterned, choice, live_of(choice)) :: Eager.State
	Eager.apply(unknown, { go = true })
	Eager.apply(unknown, { go = true })
	Eager.apply(unknown, { field = 1, text = "ship it" })
	Eager.apply(unknown, { go = true })
	check("validate: a pattern the copy cannot run leaves Submit to omp", not Eager.apply(unknown, { submit = true }) and not unknown.sent)

	local shown = truth("text_days")
	;((live_of(shown).fields :: any)[2]).error = "Enter a number"
	local seeded = Eager.start(spec, shown, live_of(shown)) :: Eager.State
	check("validate: the copy takes the pane's error", seeded.errors[4] == "Enter a number"
		and (live_of(Eager.dialog(seeded)).fields :: any)[2].error == "Enter a number")
end

-- Settling: the copy stands in for the pane's dialog until every record is
-- acked and the pane shows the same, or SETTLE_S after the last ack; a
-- refusal drops it at once.
do
	local choice = truth("choice")
	local state = Eager.start(samples_spec(), choice, live_of(choice)) :: Eager.State
	local states: { [number]: Eager.State } = { [5] = state }
	local list, agent = list_with(choice)
	Eager.tap(state, "r1", { field = 1, pick = 1, label = "SQLite" })
	Eager.show(state, agent)
	check("sync: while a record is on its way the card shows the copy", not Eager.sync(states, list, find, 100) and states[5] ~= nil and (agent.dialog :: any).eager == true)
	Eager.on_ack(states, 5, "r1", "done")
	check("sync: acked, the pane still showing the old pick, the copy stays", not Eager.sync(states, list, find, state.acked_at :: number) and states[5] ~= nil)
	local list2, agent2 = list_with(choice)
	Eager.sync(states, list2, find, state.acked_at :: number)
	check("sync: a new list's dialog gets the copy in its place", (agent2.dialog :: any).eager == true and state.truth == choice)
	check("sync: SETTLE_S after the last ack the pane's dialog wins, and the copy turns idle", Eager.sync(states, list2, find, (state.acked_at :: number) + Eager.SETTLE_S)
		and states[5] == state and not state.shown and agent2.dialog == choice)

	local review = truth("review")
	local at_review = Eager.start(samples_spec(), review, live_of(review)) :: Eager.State
	states = { [5] = at_review }
	local list3, agent3 = list_with(review)
	Eager.show(at_review, agent3)
	check("review: a copy that starts on the Review shows the pane's rows", (agent3.dialog :: C.Dialog).live ~= nil and live_of(agent3.dialog :: C.Dialog).answers ~= nil
		and (live_of(agent3.dialog :: C.Dialog).answers :: any)[2].v == "npm, GitHub, Other: Docker")
	check("sync: with nothing on its way and the pane showing the same, the copy turns idle at once", Eager.sync(states, list3, find, at_review.at) and not at_review.shown and agent3.dialog == review)

	-- An idle copy keeps the tabs the pane showed: the choice tab's pick
	-- shows on the Review it reaches later from the third tab.
	local idle = Eager.start(samples_spec(), choice, live_of(choice)) :: Eager.State
	states = { [5] = idle }
	local text = truth("text_days")
	local list6 = list_with(text)
	Eager.sync(states, list6, find, idle.at)
	check("idle: the copy follows the pane to its third tab", states[5] == idle and idle.tab == 3 and idle.values[4].text == "14" and idle.values[1].picks[2] == true)
	local mismatch = truth("choice")
	mismatch.question = "Something else"
	;(live_of(mismatch) :: any).tab = "Elsewhere"
	Eager.sync(states, list_with(mismatch), find, idle.at)
	check("idle: a pane whose form is not the copy's drops it", states[5] == nil)

	state = Eager.start(samples_spec(), choice, live_of(choice)) :: Eager.State
	states = { [5] = state }
	local list4, agent4 = list_with(choice)
	Eager.tap(state, "r2", { go = true })
	Eager.show(state, agent4)
	check("refused: an ack that refuses says the card changes", Eager.on_ack(states, 5, "r2", "refused"))
	check("refused: the next sync drops the copy and shows the pane's dialog", Eager.sync(states, list4, find, state.at) and states[5] == nil and agent4.dialog == choice)

	state = Eager.start(samples_spec(), choice, live_of(choice)) :: Eager.State
	states = { [5] = state }
	local list5, agent5 = list_with(choice)
	agent5.state = "working"
	check("gone: an agent that works again drops the copy", Eager.sync(states, list5, find, state.at) and states[5] == nil)
end

if failures > 0 then
	error(string.format("%d check(s) failed", failures))
end
print("all checks passed")
