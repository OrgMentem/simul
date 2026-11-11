--!strict
-- Run with: luau tests/fixture_forms.test.luau
-- prototype/fixture.luau's `form` scenario: the dock omp 18.18 draws for its
-- HTML form (Channel, Checks, then Notes and Days), what lib/ask.luau reads
-- from it, and the events that answer it (a radio, a check, a text field and
-- the review) exactly as the roster sends them.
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
	plugin = { dir = "/tmp/ar-eager" },
}

local Ask = require("../lib/ask")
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

-- `payload` on the read the pane shows now, its events applied to the fixture
-- as the roster sends them (`fixture.verbs.event`); nil when the plan fails.
local function answer(payload: { [string]: any }): Ask.Read?
	local shown = must()
	local dialog = Ask.dialog(shown)
	payload.question = dialog.question
	payload.step = shown.step
	local events, why = Ask.plan(shown, payload)
	if events == nil then
		check("a form payload plans", false, why)
		return nil
	end
	for _, ev in events do
		local ok, err = fixture.verbs.event(PANE, ev)
		if ok ~= true then
			check("the form event applies", false, err)
			return nil
		end
	end
	return read()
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
	check("it has the form's three tabs", table.concat(shown.tabs, "|") == "Channel|Checks|Notes", table.concat(shown.tabs, "|"))
	check("it opens on tab 1, Channel", shown.active == 1 and dialog.live ~= nil and (dialog.live :: any).tab == "Channel")
	check("Channel's radios list Beta, Stable and Both at once, Beta picked", labels(shown.fields[1].items) == "*Beta| Stable| Both at once| Other…", labels(shown.fields[1].items))
	check("its context leads the question", string.find(dialog.question, "Plan the 2.5 release with me.", 1, true) ~= nil and string.find(dialog.question, "Channel", 1, true) ~= nil, dialog.question)
	check("ask_form parses the same html while the agent waits", fixture.ask_form(PANE) ~= nil)
	local facts = fixture.turns(os.time()).panes[tostring(PANE)]
	check("its transcript facts hold the form's first question", facts ~= nil and facts.dialog ~= nil and facts.dialog.question == "Channel"
		and table.concat(facts.dialog.options, "|") == "Beta|Stable|Both at once", if facts ~= nil and facts.dialog ~= nil then facts.dialog.question else "no dialog")
end

-- A radio pick and Next: tab 2, Checks, with its check already on.
do
	check("picking Stable is a select on Channel's list", answer({ field = 1, pick = 2, label = "Stable" }) ~= nil)
	local shown = must()
	check("Beta is off and Stable is on", labels(shown.fields[1].items) == " Beta|*Stable| Both at once| Other…", labels(shown.fields[1].items))
	check("the form does not move on by itself", shown.active == 1)
	shown = answer({ go = true }) or shown
	check("Next shows tab 2, Checks", shown.active == 2 and shown.tabs[2] == "Checks")
	check("Checks lists its three checks and Other, Lint checked", labels(shown.fields[1].items) == "*Lint| Docs build| Release notes| Other…", labels(shown.fields[1].items))
	check("Checks reads as a multi-select", shown.fields[1].multi == true and shown.fields[1].kind == "choice")
end

-- A check toggles; Lint stays on.
do
	local shown = answer({ field = 1, pick = 2, label = "Docs build" })
	check("toggling Docs build plans a select", shown ~= nil)
	shown = must()
	check("Lint and Docs build are both on", labels(shown.fields[1].items) == "*Lint|*Docs build| Release notes| Other…", labels(shown.fields[1].items))
end

-- Next: tab 3 has the two text fields, Notes' well empty and Days at 3.
do
	local shown = answer({ go = true })
	check("Next shows the third tab", shown ~= nil and shown.active == 3)
	shown = must()
	check("the third tab is the text fields", shown.fields[1].kind == "text" and shown.fields[1].label == "Notes"
		and shown.fields[2].kind == "text" and shown.fields[2].label == "Days", table.concat({ shown.fields[1].label, shown.fields[2].label }, "|"))
	check("Notes shows its well, not an editor", shown.fields[1].well ~= nil and shown.fields[1].editor == nil)
	check("Days shows 3 from the html", shown.fields[2].value == "3" and shown.fields[2].editor == nil)
	check("Next is still there and Submit joins it on the last tab", shown.labels.next == "Next" and shown.labels.submit == "Submit")
end

-- edit:<i> focuses Notes' own editor; an edit writes it.
do
	local shown = answer({ field = 1, focus = true })
	check("focusing Notes plans the well's edit action", shown ~= nil)
	shown = must()
	check("Notes' live editor is open with its value", shown.fields[1].editor ~= nil and shown.fields[1].text == "")
	check("Days keeps its well", shown.fields[2].well ~= nil)
	shown = answer({ field = 1, text = "Ship the beta first" })
	check("the edit writes the editor", shown ~= nil)
	shown = must()
	check("Notes now reads ship the beta first", shown.fields[1].value == "Ship the beta first", shown.fields[1].value)
end

-- Next reaches Review with every answer.
do
	local shown = answer({ go = true })
	check("Next shows Review", shown ~= nil and shown.step == "review")
	shown = must()
	local got: { [string]: string } = {}
	for _, row in shown.answers do
		got[row.k] = row.v
	end
	check("Review lists the four fields", #shown.answers == 4, tostring(#shown.answers))
	check("its answers are the radio, the check, the note and the days",
		got.Channel == "Stable" and got.Checks == "Lint, Docs build" and got.Notes == "Ship the beta first" and got.Days == "3",
		table.concat({ tostring(got.Channel), tostring(got.Checks), tostring(got.Notes), tostring(got.Days) }, " / "))
	check("Review offers Submit only", shown.labels.submit == "Submit" and shown.labels.next == nil)
end

-- Submit sends it: the dialog goes and the agent works.
do
	answer({ submit = true })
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
	check("Hide leaves a hidden dialog with its summary", hidden ~= nil and hidden.step == "hidden" and hidden.question == "Channel (+3 more)", if hidden then hidden.question else "nil")
	fixture.verbs.event(PANE, { ev = "action", id = "a9230.actions/show", act = "show" })
	again = must()
	check("Show brings the form back on its tab", again.active == 1 and again.step == "question")
end

if failures > 0 then
	print(string.format("%d failed", failures))
	error("fixture forms test failed")
end
print("all checks passed")
