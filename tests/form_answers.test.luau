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

local function start(): FormAnswers.State
	local choice = truth("choice")
	local state = FormAnswers.start(samples_spec(), choice, live_of(choice))
	assert(state ~= nil, "no store")
	return state :: FormAnswers.State
end

-- Starting: the store follows the tab the pane shows, or there is none.
do
	local state = start()
	check("start: on the pane's tab, with its pick (Redis)", state.tab == 1 and state.values[1].picks[2] == true and state.values[1].picks[1] == nil)
	local other = truth("other")
	check("start: a store needs the form's whole html", FormAnswers.start(nil, other, live_of(other)) == nil)
	local spec = samples_spec()
	spec.tabs[1].label = "Elsewhere"
	local choice = truth("choice")
	check("start: a form that is not the pane's gives none", FormAnswers.start(spec, choice, live_of(choice)) == nil)
end

-- Changes: on the card at once, as omp takes them; nothing marks the pane.
do
	local state = start()
	check("pick: a radio's pick replaces the other", FormAnswers.apply(state, { field = 1, pick = 1 }) == "changed"
		and state.values[1].picks[1] == true and state.values[1].picks[2] == nil and state.changed[1] == true)
	check("other: Other's text takes a radio's place", FormAnswers.apply(state, { field = 1, text = "Valkey" }) == "changed"
		and state.values[1].other and state.values[1].own == "Valkey" and next(state.values[1].picks) == nil)
	check("pick: a radio's pick takes Other back", FormAnswers.apply(state, { field = 1, pick = 2 }) == "changed"
		and not state.values[1].other and state.values[1].own == "")
	check("note: a note sits on its option", FormAnswers.apply(state, { field = 1, note = 2, text = "only on arm" }) == "changed"
		and state.values[1].notes["2"] == "only on arm")
	local view = FormAnswers.dialog(state)
	check("view: the card's dialog shows the pick and the note, marked as the card's", FormAnswers.mine(view)
		and live_of(view).fields ~= nil and (live_of(view).fields :: any)[1].picked[2] == true and (live_of(view).fields :: any)[1].notes["2"] == "only on arm")
	check("note: a blank note removes it", FormAnswers.apply(state, { field = 1, note = 2, text = "  " }) == "changed" and state.values[1].notes["2"] == nil)
	check("note: an option the field lacks changes nothing", FormAnswers.apply(state, { field = 1, note = 9, text = "x" }) == nil)
	check("tab: Next shows tab 2", FormAnswers.apply(state, { go = true }) == "changed" and state.tab == 2)
	check("check: a check toggles on, then off", FormAnswers.apply(state, { field = 1, pick = 1 }) == "changed" and state.values[2].picks[1] == true
		and FormAnswers.apply(state, { field = 1, pick = 1 }) == "changed" and state.values[2].picks[1] == nil)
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
		and state.tab == 3 and state.errors[4] == "Required")
	local view = FormAnswers.dialog(state)
	check("submit: the field says why on the card", (live_of(view).fields :: any)[2].error == "Required")
	FormAnswers.apply(state, { field = 2, text = "14" })
	check("submit: a change drops its error", state.errors[4] == nil)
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
	check("target: the tabs tell the form", table.concat(target.tabs, "|") == "Store|Targets|Notes")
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
	-- omp's note on a folded field (it names no option) shows from the pane
	-- as the pane shows it now, also once the store stands in for the pane.
	local noted_tree = json.decode(cards.pills)
	require("./helpers/fold_note")(noted_tree, "Tests", "only CI")
	local noted = Ask.dialog(Ask.read(noted_tree) :: Ask.Read)
	local noted_state = FormAnswers.start(Form.parse(html), noted, noted.live :: C.Live)
	if noted_state ~= nil then
		local before = ((FormAnswers.dialog(noted_state).live :: C.Live).fields or {})[2]
		check("card: the store shows omp's fold note and keeps it out of the card's notes",
			before ~= nil and before.fold_note == "only CI" and before.notes == nil, if before ~= nil then tostring(before.fold_note) else "no field")
		noted_state.truth = dialog
		local after = ((FormAnswers.dialog(noted_state).live :: C.Live).fields or {})[2]
		check("card: a fold note the pane no longer shows goes", after ~= nil and after.fold_note == nil)
	else
		check("card: a store starts from a card with a fold note", false)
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

if failures > 0 then
	error(failures .. " check(s) failed")
end
print("all checks passed")
