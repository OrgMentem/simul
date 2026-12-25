--!strict
-- Run with: luau tests/fixture_forms.test.luau
-- The fixture's omp 19 ask card (Channel, Checks, Notes and Days). Simul
-- keeps local edits, then brings the pane's form to them on Submit.
--
-- The fixture reads its host through the `tern` global. Under the luau CLI
-- each module has its own environment, so the stub goes into the fixture
-- module's own (the env of one of its functions), after the require; the
-- module loads with `fixture.enabled` off and the test turns it on.
local store: { [string]: any } = {}
local env: { [string]: string } = {
	SIMUL_FIXTURE = "1",
	TERN_CONFIG_DIR = "/tmp/tern-sandbox/simul/fixture-forms-test",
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

local T = require("./helpers/check")
local check = T.check

local PANE = 9230

check("the fixture turns on under its sandbox env", fixture.enabled)
check("the form scenario switches on, and resets the verbs' state", fixture.set("form") and fixture.scenario() == "form")

-- Read the fixture's surface as the window does.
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
	local progress: Ask.Progress = { submitted = false }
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

-- The form opens with Channel expanded and the rest folded.
do
	local shown = must()
	local dialog = Ask.dialog(shown)
	check("the transcript card shows the whole form", shown.card == true and shown.step == "question"
		and dialog.live ~= nil and dialog.live.all == true and #shown.fields == 4)
	check("only the first field opens in the pane", shown.fields[1].fold == nil and shown.fields[2].fold ~= nil
		and shown.fields[3].fold ~= nil and shown.fields[4].fold ~= nil)
	check("Channel's radios list Beta, Stable and Both at once, Beta picked", labels(shown.fields[1].items) == "*Beta| Stable| Both at once| Other…", labels(shown.fields[1].items))
	check("its context leads the question", string.find(dialog.question, "Plan the 2.5 release with me.", 1, true) ~= nil and string.find(dialog.question, "Channel", 1, true) ~= nil, dialog.question)
	check("ask_form parses the same html while the agent waits", fixture.ask_form(PANE) ~= nil)
	local facts = fixture.turns(os.time()).panes[tostring(PANE)]
	check("its transcript facts hold the form's first question", facts ~= nil and facts.dialog ~= nil and facts.dialog.question == "Channel"
		and table.concat(facts.dialog.options, "|") == "Beta|Stable|Both at once", if facts ~= nil and facts.dialog ~= nil then facts.dialog.question else "no dialog")
end

-- The card keeps a radio, a check and a text edit until Submit.
local state: any = nil
do
	local shown = must()
	state = FormAnswers.start(fixture.ask_form(PANE), Ask.dialog(shown), Ask.dialog(shown).live :: any)
	check("the card's answers start from the form the pane shows", state ~= nil)
	check("picking Stable changes the card's answer", FormAnswers.apply(state, { field = 1, pick = 2 }) == "changed")
	check("Docs build toggles on; Lint stays", FormAnswers.apply(state, { field = 2, pick = 2 }) == "changed")
	check("Notes takes its text", FormAnswers.apply(state, { field = 3, text = "Ship the beta first" }) == "changed")
	local fields = (FormAnswers.dialog(state).live :: C.Live).fields :: { C.FormField }
	check("the card keeps both checks", fields[2].picked[1] and fields[2].picked[2] and not fields[2].picked[3])
	check("the card holds the radio, the text edit and the untouched default",
		fields[1].picked[2] and not fields[1].picked[1] and fields[3].value == "Ship the beta first" and fields[4].value == "3")
	check("Submit with nothing wrong may send", FormAnswers.apply(state, { submit = true }) == "ready")
	local pane = must()
	check("the pane still shows Beta: nothing went yet", labels(pane.fields[1].items) == "*Beta| Stable| Both at once| Other…", labels(pane.fields[1].items))
end

-- The answers in one go: the window's steps bring the pane's form to them,
-- then Submit sends it; the agent works.
do
	local target = FormAnswers.target(state)
	check("only the fields the card changed go", #target.changes == 3, tostring(#target.changes))
	local review: { [string]: string }? = nil
	local status, why, steps = converge(target, function(ev: Ask.Event)
		if ev.act == "submit" then
			local shown = must()
			local channel, checks, notes, days = table.unpack(shown.fields)
			review = {
				Channel = if channel.items[2].picked then channel.items[2].label else "",
				Checks = if checks.items[1].picked and checks.items[2].picked and not checks.items[3].picked
					then checks.items[1].label .. ", " .. checks.items[2].label else "",
				Notes = notes.value or "",
				Days = days.value or "",
			}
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
	check("the agent works after Submit", working)
end

-- A scenario reset puts the form back.
do
	check("a scenario reset clears the form state", fixture.set("form") and read() ~= nil)
	local again = must()
	check("the reset form shows its defaults again", labels(again.fields[1].items) == "*Beta| Stable| Both at once| Other…", labels(again.fields[1].items))
end

T.done()
