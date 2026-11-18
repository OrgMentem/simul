--!strict
-- Run with: luau tests/fixture_forms.test.luau
-- prototype/fixture.luau's `form` scenario: the dock omp 18.18 draws for its
-- HTML form (Channel, Checks, then Notes and Days), what lib/ask.luau reads
-- from it, and the card's own answers (lib/form_answers.luau) brought into
-- it in one go and submitted (Ask.converge), as the window does.
--
-- The fixture reads its host through the `tern` global. Under the luau CLI
-- each module has its own environment, so the stub goes into the fixture
-- module's own (the env of one of its functions), after the require; the
-- module loads with `fixture.enabled` off and the test turns it on.
local store: { [string]: any } = {}
local env: { [string]: string } = {
	AGENT_RADAR_FIXTURE = "1",
	TERN_CONFIG_DIR = "/tmp/tern-sandbox/agent-radar/fixture-forms-test",
}
local globals = getfenv(0) :: any
globals.tern = {
	getenv = function(name: string): string?
		return env[name]
	end,
	kv = {
		get = function(key: string): any
			return store[key]
		end,
		set = function(key: string, value: any)
			store[key] = value
		end,
	},
	plugin = { dir = "/tmp/ar-forms" },
}

local Ask = require("../lib/ask")
local FormAnswers = require("../lib/form_answers")
local fixture = require("../prototype/fixture")
-- The module's own environment is where its `tern` global lives (each module
-- has its own under the luau CLI), and its `enabled` was computed before the
-- stub existed.
getfenv(fixture.set).tern = globals.tern
fixture.enabled = true

local failures = 0
local function check(name: string, ok: boolean, detail: string?)
	if ok then
		print("ok   " .. name)
	else
		failures += 1
		print("FAIL " .. name .. (if detail then ": " .. detail else ""))
	end
end

local PANE = 9230

check("the fixture turns on under its sandbox env", fixture.enabled)
check("the form scenario switches on, and resets the verbs' state", fixture.set("form") and fixture.scenario() == "form")

-- One read of the pane's dock, as the roster reads it.
local function read(): Ask.Read?
	return Ask.read(fixture.verbs.dialog(PANE))
end

local function must(): Ask.Read
	local found = read()
	assert(found ~= nil, "the form dialog is gone")
	return found
end

-- The steps of the card's answers in one go (lib/actions.luau `act_form`):
-- each read, the events Ask.converge plans, applied as the window sends them
-- (`fixture.verbs.event`), until omp took Submit or refused it. `before` sees
-- each event before it goes.
local function converge(target: any, before: ((Ask.Event) -> ())?): (string, string?, number)
	local progress: Ask.Progress = { done = {}, submitted = false }
	for step = 1, 40 do
		local events, status, why = Ask.converge(read(), target, progress)
		if status ~= "wait" then
			return status, why, step
		end
		for _, ev in events do
			if before ~= nil then
				before(ev)
			end
			local ok, err = fixture.verbs.event(PANE, ev)
			if ok ~= true then
				return "failed", err, step
			end
		end
	end
	return "stuck", nil, 40
end

local function labels(items: { Ask.Item }): string
	local out: { string } = {}
	for _, item in items do
		table.insert(out, (if item.picked then "*" else " ") .. item.label)
	end
	return table.concat(out, "|")
end

-- The form opens on its first tab, with the fieldset's checked radio.
do
	local shown = must()
	local dialog = Ask.dialog(shown)
	check("the dock reads as an omp 18.18 form question", shown.form == true and shown.step == "question")
	check("it has the form's four tabs (Notes and Days each their own, as omp 18.18.9 on)", table.concat(shown.tabs, "|") == "Channel|Checks|Notes|Days", table.concat(shown.tabs, "|"))
	check("it opens on tab 1, Channel", shown.active == 1 and dialog.live ~= nil and (dialog.live :: any).tab == "Channel")
	check("Channel's radios list Beta, Stable and Both at once, Beta picked", labels(shown.fields[1].items) == "*Beta| Stable| Both at once| Other…", labels(shown.fields[1].items))
	check("its context leads the question", string.find(dialog.question, "Plan the 2.5 release with me.", 1, true) ~= nil and string.find(dialog.question, "Channel", 1, true) ~= nil, dialog.question)
	check("ask_form parses the same html while the agent waits", fixture.ask_form(PANE) ~= nil)
	local facts = fixture.turns(os.time()).panes[tostring(PANE)]
	check("its transcript facts hold the form's first question", facts ~= nil and facts.dialog ~= nil and facts.dialog.question == "Channel"
		and table.concat(facts.dialog.options, "|") == "Beta|Stable|Both at once", if facts ~= nil and facts.dialog ~= nil then facts.dialog.question else "no dialog")
end

-- The card's answers: a radio, a check, a text field and the Review, all on
-- the card; nothing reaches the pane until Submit.
local state: any = nil
do
	local shown = must()
	state = FormAnswers.start(fixture.ask_form(PANE), Ask.dialog(shown), Ask.dialog(shown).live :: any)
	check("the card's answers start from the form the pane shows", state ~= nil)
	check("picking Stable changes the card's answer", FormAnswers.apply(state, { field = 1, pick = 2 }) == "changed")
	check("Next shows tab 2 on the card", FormAnswers.apply(state, { go = true }) == "changed" and state.tab == 2)
	check("Docs build toggles on; Lint stays", FormAnswers.apply(state, { field = 1, pick = 2 }) == "changed")
	check("Next shows tab 3", FormAnswers.apply(state, { go = true }) == "changed" and state.tab == 3)
	check("Notes takes its text", FormAnswers.apply(state, { field = 1, text = "Ship the beta first" }) == "changed")
	check("Next shows tab 4, Days", FormAnswers.apply(state, { go = true }) == "changed" and state.tab == 4)
	check("Next shows the card's Review", FormAnswers.apply(state, { go = true }) == "changed" and state.tab == 5)
	local review = (FormAnswers.dialog(state).live :: any).answers or {}
	local got: { [string]: string } = {}
	for _, row in review do
		got[row.k] = row.v
	end
	check("the card's Review lists the radio, the checks, the note and the days",
		got.Channel == "Stable" and got.Checks == "Lint, Docs build" and got.Notes == "Ship the beta first" and got.Days == "3",
		table.concat({ tostring(got.Channel), tostring(got.Checks), tostring(got.Notes), tostring(got.Days) }, " / "))
	check("Submit with nothing wrong may send", FormAnswers.apply(state, { submit = true }) == "ready")
	local pane = must()
	check("the pane still shows tab 1 and Beta: nothing went yet", pane.active == 1 and labels(pane.fields[1].items) == "*Beta| Stable| Both at once| Other…", labels(pane.fields[1].items))
end

-- The answers in one go: the window's steps bring the pane's form to them,
-- then Submit sends it; the agent works.
do
	local target = FormAnswers.target(state)
	check("only the fields the card changed go", #target.fields == 3, tostring(#target.fields))
	local review: { [string]: string }? = nil
	local status, why, steps = converge(target, function(ev: Ask.Event)
		if ev.act == "submit" then
			-- What omp holds as Submit goes: its Review's rows.
			fixture.verbs.event(PANE, { ev = "select", id = "a" .. PANE .. ".head/tabs", item = "review" })
			local shown = read()
			review = {}
			for _, row in (if shown ~= nil then shown.answers else {}) do
				(review :: any)[row.k] = row.v
			end
		end
	end)
	check("the answers went", status == "done", tostring(why))
	check("in a few steps", steps <= 12, tostring(steps))
	local got = review or {}
	check("omp held the card's answers at Submit",
		got.Channel == "Stable" and got.Checks == "Lint, Docs build" and got.Notes == "Ship the beta first" and got.Days == "3",
		table.concat({ tostring(got.Channel), tostring(got.Checks), tostring(got.Notes), tostring(got.Days) }, " / "))
	check("the form dialog is gone", fixture.verbs.dialog(PANE) == nil)
	check("ask_form is nil once submitted", fixture.ask_form(PANE) == nil)
	local working = false
	for _, agent in fixture.agents(os.time()) do
		if agent.pane == PANE then
			working = agent.state == "working"
		end
	end
	check("the agent works, as an 18.15 answer leaves it", working)
end

-- A scenario reset puts the form back, and Hide/Show read as omp draws them.
do
	check("a scenario reset clears the form state", fixture.set("form") and read() ~= nil)
	local again = must()
	check("the reset form shows its defaults again", labels(again.fields[1].items) == "*Beta| Stable| Both at once| Other…", labels(again.fields[1].items))
	fixture.verbs.event(PANE, { ev = "action", id = "a9230.actions/hide", act = "hide" })
	local hidden = read()
	check("Hide leaves a hidden dialog with its summary", hidden ~= nil and hidden.step == "hidden" and hidden.question == "Channel (+4 more)", if hidden then hidden.question else "nil")
	fixture.verbs.event(PANE, { ev = "action", id = "a9230.actions/show", act = "show" })
	again = must()
	check("Show brings the form back on its tab", again.active == 1 and again.step == "question")
end

if failures > 0 then
	print(string.format("%d failed", failures))
	error("fixture forms test failed")
end
print("all checks passed")
