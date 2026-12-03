--!strict
-- Run with: luau tests/ask.test.luau
-- lib/ask.luau on dock surfaces of real omp 18.15 ask dialogs
-- (tests/samples/surfaces.luau): what a card shows, and the events that answer
-- each step.
local Ask = require("../lib/ask")
local C = require("../lib/contracts")
local json = require("./helpers/json")
local samples = require("./samples/surfaces")

local T = require("./helpers/check")
local check = T.check

local function read(name: string): Ask.Read?
	return Ask.read(json.decode((samples :: any)[name]))
end

local function must(name: string): Ask.Read
	local found = read(name)
	assert(found ~= nil, "no dialog in " .. name)
	return found
end

-- Events as one comparable line each: "select <list> <item>", "action <id> <act>",
-- "edit <id> <from>-<to>/<len> <cursor> <text>", "keys <text>" (↑ and ↓ for
-- the arrows).
local function show(events: { Ask.Event }?): string
	if events == nil then
		return "nil"
	end
	local out: { string } = {}
	for _, ev in events do
		if ev.ev == "select" then
			table.insert(out, string.format("select %s %s", ev.id, ev.item))
		elseif ev.ev == "action" then
			table.insert(out, string.format("action %s %s", ev.id, ev.act))
		elseif ev.ev == "edit" then
			table.insert(out, string.format("edit %s %d-%d/%d %d %s", ev.id, ev.from, ev.to, ev.len, ev.cursor, ev.text))
		elseif ev.ev == "activate" then
			table.insert(out, string.format("activate %s %s", ev.id, ev.item))
		elseif ev.ev == "keys" then
			table.insert(out, "keys " .. string.gsub(string.gsub(ev.text, "\27%[A", "↑"), "\27%[B", "↓"))
		else
			table.insert(out, "? " .. tostring(ev.ev))
		end
	end
	return table.concat(out, " | ")
end

local function plan(found: Ask.Read, payload: { [string]: any }): (string, string?)
	local events, why = Ask.plan(found, payload)
	return show(events), why
end

-- One question, one answer: the shape of the user's own dialogs.
do
	local single = must("single")
	check("a single question is a question step", single.step == "question" and not single.multi and single.list == "20.q0")
	check("its question is the question's text", single.question == "How much of the parser should the rewrite cover?")
	local dialog = Ask.dialog(single)
	local live = dialog.live :: C.Live
	check(
		"the card gets the options in order, the recommended one and Other…",
		table.concat(dialog.options, "|") == "Own crate, publish later|Public crate now (B)|Drop-in package (C)|Narrow, as planned (A)"
			and live.recommended == 4
			and live.other
			and #live.picked == 4,
		table.concat(dialog.options, "|")
	)
	check("one question shows no place, and a tap answers it (no button)", live.at == nil and live.of == nil and live.submit == nil and not live.multi)

	local base = { question = dialog.question, step = "question" }
	local function with(extra: { [string]: any }): { [string]: any }
		local out = table.clone(base)
		for k, v in extra do
			out[k] = v
		end
		return out
	end
	local events = plan(single, with({ pick = 2, label = "Public crate now (B)" }))
	check("a pick selects that option in the list", events == "select 20.q0 20.q0/option:1", events)
	local _, why = plan(single, with({ pick = 2, label = "Drop-in package (C)" }))
	check("a pick whose label moved is refused", why == "the options changed", why)
	_, why = plan(single, with({ pick = 9, label = "x" }))
	check("a pick of an option the list lacks is refused", why == "the options changed", why)
	events = plan(single, with({ pick = "other" }))
	check("Other… selects the dialog's own row", events == "select 20.q0 20.q0/other", events)
	_, why = plan(single, { question = "Another question?", step = "question", pick = 1, label = "Own crate, publish later" })
	check("another question is refused", why == "the question changed", why)
	_, why = plan(single, with({ picks = { 1 }, count = 4 }))
	check("checks on a single-select question are refused", why == "the question takes one answer", why)
	_, why = plan(single, with({ text = "mine" }))
	check("own text while omp's field is closed is refused", why == "omp's own field is not open", why)
	_, why = plan(single, with({ submit = true }))
	check("a submit outside the review is refused", why == "nothing to submit", why)
	_, why = plan(single, with({}))
	check("a payload that chooses nothing is refused", why == "nothing to answer", why)
end

-- Two questions: a single-select one, then a multi-select one, then the review.
do
	local q0 = must("multi_q0")
	local dialog = Ask.dialog(q0)
	local live = dialog.live :: C.Live
	check("the first of two questions knows its place and name", live.at == 1 and live.of == 2 and live.tab == "route", tostring(live.tab))
	check("a single-select question among several still answers on a tap", live.submit == nil and not live.multi and live.recommended == 1)

	local q1 = must("multi_q1")
	local d1 = Ask.dialog(q1)
	local l1 = d1.live :: C.Live
	check("the second question is a multi-select one with Next", l1.multi and l1.submit == "Next" and l1.at == 2 and l1.of == 2 and l1.tab == "extras")
	check("its tab names lose the answered mark", table.concat(q1.tabs, ",") == "route,extras", table.concat(q1.tabs, ","))
	check("nothing is checked yet", not l1.picked[1] and not l1.picked[2] and not l1.picked[3])
	local base = { question = d1.question, step = "question" }
	local events = plan(q1, { question = base.question, step = base.step, picks = { 1, 3 }, count = 3 })
	check(
		"checks toggle the options that differ, then the button",
		events == "select 1p.q1 1p.q1/option:0 | select 1p.q1 1p.q1/option:2 | action 1p.actions/submit submit",
		events
	)
	events = plan(q1, { question = base.question, step = base.step, picks = {}, count = 3 })
	check("no checks only press the button", events == "action 1p.actions/submit submit", events)
	local _, why = plan(q1, { question = base.question, step = base.step, picks = { 1 }, count = 4 })
	check("checks made on another count of options are refused", why == "the options changed", why)
	_, why = plan(q1, { question = base.question, step = base.step, pick = 1, label = "Keys" })
	check("a single pick on a multi-select question is refused", why == "check the answers, then send them", why)

	local answered = must("multi_q0_answered")
	local la = Ask.dialog(answered).live :: C.Live
	check("an answer of your own already given shows as the question's own", la.own == "“Tap it from the card ✓”" and not la.picked[1] and not la.picked[2], tostring(la.own))

	local review = must("review")
	local dr = Ask.dialog(review)
	local lr = dr.live :: C.Live
	check("the review is its own step, named by its questions", review.step == "review" and dr.question == "route · extras", dr.question)
	check(
		"the review lists the answers and its line",
		lr.answers ~= nil and #lr.answers == 2 and lr.answers[1].k == "route" and lr.answers[1].v == "“Tap it from the card ✓”" and lr.answers[2].v == "Keys, Docs" and lr.notice == "All answered · Submit sends them" and lr.submit == "Submit"
	)
	events = plan(review, { question = dr.question, step = "review", submit = true })
	check("the review's submit presses Submit", events == "action 1p.actions/submit submit", events)
	_, why = plan(review, { question = d1.question, step = "question", picks = {}, count = 3 })
	check("an answer to a question the review replaced is refused", why == "the question changed", why)
	-- ← → (the card's h l): a select on the questions' tabs, the Review last.
	events = plan(q1, { question = base.question, step = base.step, tab = 1 })
	check("→ on the last question shows the Review", events == "select 1p.head/tabs submit", events)
	events = plan(q1, { question = base.question, step = base.step, tab = -1 })
	check("← shows the question before", events == "select 1p.head/tabs 0", events)
	events = plan(review, { question = dr.question, step = "review", tab = -1 })
	check("← on the Review shows the last question", events == "select 1p.head/tabs 1", events)
	_, why = plan(q0, { question = dialog.question, step = "question", tab = -1 })
	check("← on the first question is refused", why == "no other question", why)
end

-- omp's own field for an answer of your own.
do
	local custom = must("custom")
	check("an open field is the custom step with the question", custom.step == "custom" and custom.question == "How should Simul answer a dialog? Explain in one line." and custom.field == "1r.input" and custom.text == "")
	local dialog = Ask.dialog(custom)
	check("the card gets the field's text", (dialog.live :: C.Live).text == "")
	local q0 = Ask.dialog(must("multi_q0"))
	local events = plan(custom, { question = q0.question, step = "question", text = "Tap it ✓" })
	check(
		"text the card took as the question step goes into the field, then Submit",
		events == "edit 1r.input 0-0/0 8 Tap it ✓ | action 1q.actions/submit submit",
		events
	)
	events = plan(custom, { question = q0.question, step = "custom", back = true })
	check("back closes the field", events == "action 1q.actions/cancel cancel", events)
	local _, why = plan(custom, { question = q0.question, step = "custom", text = "  \n" })
	check("blank text is refused", why == "nothing to send", why)
	_, why = plan(custom, { question = q0.question, step = "question", pick = 1, label = "Direct tap" })
	check("a pick while the field is open is refused", why == "omp's own field is open", why)

	-- The field holding text already: the edit replaces all of it.
	local typed = table.clone(custom)
	typed.text = "a😀b"
	events = plan(typed, { question = q0.question, step = "custom", text = "x" })
	check("an edit replaces the field's text, counted in UTF-16", events == "edit 1r.input 0-4/4 1 x | action 1q.actions/submit submit", events)

	-- The same field shows other prompts too: only an ask's own answer or a
	-- note on one counts.
	local raw = json.decode(samples.custom)
	local function rename(node: any)
		if type(node) ~= "table" then
			return
		end
		if type(node.p) == "table" and node.p.role == "omp.hook-editor.eyebrow" then
			node.p.spans = { { t = "Rename session" } }
		end
		for _, kid in (if type(node.c) == "table" then node.c else {}) :: { any } do
			rename(kid)
		end
	end
	rename(raw.main)
	check("omp's field for another prompt is no dialog", Ask.read(raw) == nil)
end

-- A note on an option: omp's Note notes the highlighted row, so the keys
-- highlight it first; omp's field then takes the note.
do
	local noted = must("noted")
	local dialog = Ask.dialog(noted)
	local live = dialog.live :: C.Live
	check(
		"a note shows on its option, apart from the option's description",
		live.note ~= nil and live.note.n == 2 and live.note.text == "ripe, not hard" and noted.items[2].detail == "Soft and juicy" and noted.items[1].note == nil,
		if live.note ~= nil then live.note.text else "no note"
	)
	local base = { question = dialog.question, step = "question" }
	local events = plan(noted, { question = base.question, step = base.step, note = 1, label = "Apple" })
	check("a note goes up past the first row, down to its option, then Note", events == "keys ↑↑↑n", events)
	events = plan(noted, { question = base.question, step = base.step, note = 2, label = "Pear" })
	check("the second option is one row down", events == "keys ↑↑↑↓n", events)
	local _, why = plan(noted, { question = base.question, step = base.step, note = 2, label = "Apple" })
	check("a note whose option moved is refused", why == "the options changed", why)
	local guarded = table.clone(noted)
	guarded.buttons = table.clone(noted.buttons)
	guarded.buttons.note = nil
	_, why = plan(guarded, { question = base.question, step = base.step, note = 2, label = "Pear" })
	check("a dialog that shows no Note button takes no note", why == "the question takes no note now", why)
	local q1 = must("multi_q1")
	events = plan(q1, { question = Ask.dialog(q1).question, step = "question", note = 3, label = "Docs" })
	check("a check takes a note the same way", events == "keys ↑↑↑↑↓↓n", events)
	check("the first question's dialog has no note yet", Ask.dialog(must("single")).live.note == nil)

	local field = must("note")
	check("omp's field for a note is the note step, with its option", field.step == "note" and field.note_for == "Pear" and field.question == "Pick a fruit" and field.field == "1d.input")
	local fl = Ask.dialog(field).live :: C.Live
	check("the card gets the option the note is for and the field's text", fl.step == "note" and fl.note_for == "Pear" and fl.text == "")
	events = plan(field, { question = "Pick a fruit", step = "note", text = "ripe ✓" })
	check("the note goes into the field, then its Submit", events == "edit 1d.input 0-0/0 6 ripe ✓ | action 1c.actions/submit submit", events)
	events = plan(field, { question = "Pick a fruit", step = "question", text = "ripe" })
	check("a note typed while the card still showed the question goes in too", events == "edit 1d.input 0-0/0 4 ripe | action 1c.actions/submit submit", events)
	events = plan(field, { question = "Pick a fruit", step = "note", back = true })
	check("back closes the note's field", events == "action 1c.actions/cancel cancel", events)
	_, why = plan(field, { question = "Pick a fruit", step = "question", note = 1, label = "Apple" })
	check("a note while omp's field is open is refused", why == "omp's own field is open", why)
end

-- Hide in the pane.
do
	local hidden = must("hidden")
	check("a hidden dialog keeps its question", hidden.step == "hidden" and hidden.question == "Pick snacks", hidden.question)
	local dialog = Ask.dialog(hidden)
	local events = plan(hidden, { question = dialog.question, step = "hidden", show = true })
	check("show brings it back", events == "action 1i.actions/show show", events)
	local _, why = plan(hidden, { question = dialog.question, step = "hidden", pick = 1, label = "Chips" })
	check("a pick on a hidden dialog is refused", why == "the question is hidden in its pane", why)
	_, why = plan(must("single"), { question = Ask.dialog(must("single")).question, step = "question", show = true })
	check("show on a dialog in view is refused", why == "the question is not hidden", why)
end

-- omp 18.18's HTML form (tests/samples/forms.luau): the shown tab's fields,
-- and the steps that bring omp's form to the card's answers (Ask.converge).
do
	local forms = require("./samples/forms")
	local function form(name: string): Ask.Read
		local found = Ask.read(json.decode((forms :: any)[name]))
		assert(found ~= nil, "no form in " .. name)
		return found
	end
	local choice = form("choice")
	local dialog = Ask.dialog(choice)
	local live = dialog.live :: C.Live
	local fields = live.fields or {}
	check("a form's tab is a question step with its fields", choice.form == true and choice.step == "question" and live.form == true and #fields == 1)
	check("its question is the context, then the tab's name", dialog.question == "Testing the Simul card. Store", dialog.question)
	check("its place and button", live.at == 1 and live.of == 3 and live.tab == "Store" and live.submit == "Next", tostring(live.submit))
	check("a radio group: its options, the checked one (Redis, picked before the capture), and Other",
		fields[1].kind == "one" and table.concat(fields[1].options, "|") == "SQLite|Redis" and fields[1].picked[1] == false
			and fields[1].picked[2] == true and fields[1].other and fields[1].label == "Store")
	-- omp 18.20's note step as its form code draws it (`#ne`, `#Ge`): the field
	-- gains text role omp.ask.note and the note's editor, the actions row
	-- Keep and Save. Built from the capture; omp's source, not a capture.
	local tree = json.decode((forms :: any).choice)
	local function each(node: any, visit: (any) -> ())
		if type(node) ~= "table" then
			return
		end
		visit(node)
		for _, kid in node.c or {} do
			each(kid, visit)
		end
		if node.main ~= nil then
			each(node.main, visit)
		end
		for _, kid in node.dock or {} do
			each(kid, visit)
		end
	end
	each(tree, function(node: any)
		local p = node.p
		if type(p) == "table" and p.role == "omp.ask.field" then
			table.insert(node.c, { id = "v.notefor", k = "text", p = { role = "omp.ask.note", spans = { { t = "Note for Redis" } } } })
			table.insert(node.c, { id = "v.note", k = "editor", p = { text = "only on arm" } })
		elseif node.k == "button" and type(p) == "table" and type(p.actions) == "table" and p.actions.click == "next" then
			p.actions.click, p.text = "save-note", "Save"
		end
	end)
	local noting = Ask.read(tree)
	check("a form's open note is the note step on the same question", noting ~= nil and noting.step == "note" and noting.note_for == "Redis"
		and noting.field == "v.note" and noting.text == "only on arm" and Ask.dialog(noting :: Ask.Read).question == dialog.question)
	if noting ~= nil then
		local events = plan(noting, { question = dialog.question, step = "note", text = "arm only" })
		check("the note's text goes into its editor, then Save", events == "edit v.note 0-11/11 8 arm only | action v.actions/next save-note", events)
	end
	-- A saved note shows in its row's detail (omp's `#ne`): "  ✎ " and the
	-- note while the option is picked, "  ✎ draft · " while it is not.
	local noted = json.decode((forms :: any).choice)
	each(noted, function(node: any)
		if type(node.id) == "string" and string.match(node.id, "/f0/o1$") then
			node.p.detail = { { s = "dim", t = "  ✎ " }, { s = "em", t = "only on arm" } }
		elseif type(node.id) == "string" and string.match(node.id, "/f0/o0$") then
			node.p.detail = { { s = "dim", t = "  ✎ draft · " }, { s = "em", t = "maybe" } }
		end
	end)
	local nf = ((Ask.dialog(Ask.read(noted) :: Ask.Read).live :: C.Live).fields or {})[1]
	local notes = if nf ~= nil then nf.notes or {} else {}
	check("a form option's note and draft note reach the card by option number", notes["2"] == "only on arm" and notes["1"] == "maybe", tostring(notes["2"]))

	local other = form("other")
	local of = (Ask.dialog(other).live :: C.Live).fields or {}
	check("a check group with both checked and Other's input open",
		of[1].kind == "many" and of[1].picked[1] and of[1].picked[2] and of[1].open and of[1].label == "Targets")

	local text = form("text")
	local td = Ask.dialog(text)
	local tf = (td.live :: C.Live).fields or {}
	check("a tab of two text fields: the open textarea and a well with its value",
		#tf == 2 and tf[1].kind == "text" and tf[1].label == "Notes" and tf[1].open and tf[2].label == "Days" and tf[2].value == "30" and not tf[2].open)
	local days = form("text_days")
	local dd = Ask.dialog(days)
	local df = (dd.live :: C.Live).fields or {}
	check("the written textarea shows its value; Days is open with 14", df[1].value == "ship it\nfriday" and df[2].open and df[2].value == "14")
	-- omp's error under a field after a Submit (role omp.ask.error, as
	-- form-render.js `#oe` draws it): the card shows it under that field.
	local tree = json.decode((forms :: any).text_days)
	local function spans(list: any): string
		local out = {}
		for _, span in (if type(list) == "table" then list else {}) :: { any } do
			table.insert(out, tostring(span.t))
		end
		return table.concat(out)
	end
	local function add_error(node: any): boolean
		if type(node) ~= "table" then
			return false
		end
		if node.p ~= nil and node.p.role == "omp.ask.field" then
			for _, kid in node.c or {} do
				if kid.p ~= nil and kid.p.role == "omp.ask.label" and string.find(spans(kid.p.spans), "Days", 1, true) then
					table.insert(node.c, { id = "err", k = "text", p = { role = "omp.ask.error", spans = { { t = "Enter a number", s = "error" } } } })
					return true
				end
			end
		end
		for _, kid in node.c or {} do
			if add_error(kid) then
				return true
			end
		end
		return false
	end
	local added = add_error(tree.dock) or add_error(tree.main)
	local erred = ((Ask.dialog(Ask.read(tree) :: Ask.Read).live :: C.Live).fields or {})
	check("omp's error under a field reads into that field only", added and erred[2].error == "Enter a number" and erred[1].error == nil, tostring(erred[2] and erred[2].error))

	local review = form("review")
	local rd = Ask.dialog(review)
	local rl = rd.live :: C.Live
	check("Review lists every answer and its Submit", review.step == "review" and rl.submit == "Submit"
		and #(rl.answers or {}) == 4 and (rl.answers :: any)[2].v == "npm, GitHub, Other: Docker")
	local events = plan(review, { question = rd.question, step = "review", submit = true })
	check("Review's Submit sends", events == "action v.actions/submit submit", events)
	local hidden = form("hidden")
	check("a hidden form shows its summary", hidden.step == "hidden" and hidden.question == "Store (+3 more)", hidden.question)

	-- The card's answers in one go (Ask.converge): each read, the events that
	-- bring omp's form one step closer, then Submit.
	local function line(events: { Ask.Event }): string
		local out = {}
		for _, ev in events do
			if ev.ev == "select" then
				table.insert(out, "select " .. tostring(ev.id) .. " " .. tostring(ev.item))
			elseif ev.ev == "edit" then
				table.insert(out, string.format("edit %s %d-%d/%d %d %s", ev.id, ev.from, ev.to, ev.len, ev.cursor, ev.text))
			else
				table.insert(out, "action " .. tostring(ev.id) .. " " .. tostring(ev.act))
			end
		end
		return table.concat(out, " | ")
	end
	local function want(t: number, j: number, extra: { [string]: any }): { [string]: any }
		local out: { [string]: any } = { t = t, j = j, f = 0, kind = "one", multi = false, picks = {}, own = "", text = "", notes = {}, labels = {} }
		for k, v in extra do
			out[k] = v
		end
		return out
	end
	local tabs = choice.tabs
	local store = { labels = { "SQLite", "Redis" } }
	local function converge(read: Ask.Read?, fields: { any }, progress: Ask.Progress?): (string, string, string?, Ask.Progress)
		local p = progress or { done = {}, submitted = false }
		local ev, status, why = Ask.converge(read, { tabs = tabs, fields = fields }, p)
		return line(ev), status, why, p
	end
	local ev, status, why, p = converge(choice, { want(1, 1, { picks = { 1 }, labels = store.labels }) })
	check("converge: a radio the card picked otherwise is selected", ev == "select v.body0/0/s1/0/f0 v.body0/0/s1/0/f0/o0" and status == "wait", ev)
	ev, status = converge(choice, { want(1, 1, { picks = { 2 }, labels = store.labels }) }, p)
	check("converge: a tab that shows the card's answers is done; with no other tab to fill, the Review (Submit is there)",
		ev == "select v.head/tabs review" and status == "wait" and p.done[1] == true, ev)
	ev = converge(choice, { want(1, 1, { picks = { 2 }, notes = { ["2"] = "arm only" }, labels = store.labels }) })
	check("converge: a note the card wrote opens omp's note on that option", ev == "action v.body0/0/s1/0/f0/o1 note", ev)
	if noting ~= nil then
		ev = converge(noting, { want(1, 1, { picks = { 2 }, notes = { ["2"] = "arm only" }, labels = store.labels }) })
		check("converge: omp's open note takes the card's text, then Save", ev == "edit v.note 0-11/11 8 arm only | action v.actions/next save-note", ev)
		ev = converge(noting, { want(1, 1, { picks = { 2 }, labels = store.labels }) })
		check("converge: omp's note on an option the card's answer has no note for is cleared (blank removes)", ev == "edit v.note 0-11/11 0  | action v.actions/next save-note", ev)
		ev = converge(noting, { want(1, 1, { picks = { 2 }, notes = { ["2"] = "only on arm" }, labels = store.labels }) })
		check("converge: omp's note that already holds the card's text is kept (Keep)", ev == "action v.actions/cancel cancel", ev)
	end
	ev = converge(choice, { want(1, 1, { own = "Valkey", labels = store.labels }) })
	check("converge: Other's text opens Other's input first", ev == "select v.body0/0/s1/0/f0 v.body0/0/s1/0/f0/other", ev)
	ev = converge(choice, { want(2, 1, { kind = "many", multi = true, picks = { 1 } }) })
	check("converge: the first tab with the card's answers shows next", ev == "select v.head/tabs t1", ev)
	ev = converge(other, { want(2, 1, { kind = "many", multi = true, picks = { 1, 2 }, own = "Docker" }) })
	check("converge: text for Other's open input goes into it", ev == "edit x 0-0/0 6 Docker", ev)
	local text_at = text.active or 1
	ev = converge(text, { want(text_at, 1, { kind = "text", text = "ship it" }), want(text_at, 2, { kind = "text", text = "14" }) })
	check("converge: the open textarea takes its text, and the next text field's well opens",
		ev == "edit w.input 0-0/0 7 ship it | action v.body2/0/s3/1/1 edit:3", ev)
	ev = converge(days, { want(text_at, 1, { kind = "text", text = "ship it\nfriday" }), want(text_at, 2, { kind = "text", text = "7" }) })
	check("converge: an open input's whole text is replaced", ev == "edit y 0-2/2 1 7", ev)
	ev, status, why = converge(choice, { want(1, 2, { picks = { 1 } }) })
	check("converge: a field the tab lacks refuses", status == "refused" and why == "the form changed", why)
	local renamed = { tabs = { "Other", "Tabs", "Here" }, fields = { want(1, 1, { picks = { 1 } }) } }
	_, status, why = Ask.converge(choice, renamed, { done = {}, submitted = false })
	check("converge: another form's tabs refuse", status == "refused" and why == "the form changed", why)
	local submitted = { done = { [1] = true }, submitted = true }
	_, status = converge(nil, { want(1, 1, { picks = { 1 } }) }, submitted)
	check("converge: after Submit, a pane with no dialog means the answers went", status == "done")
	_, status, why = converge(Ask.read(tree), { want(text_at, 2, { kind = "text", text = "x" }) }, submitted)
	check("converge: after Submit, omp's errors refuse it, with the field's name", status == "refused" and why == "Days: Enter a number", why)
	_, status, why = converge(nil, { want(1, 1, { picks = { 1 } }) })
	check("converge: before Submit, a pane with no dialog refuses", status == "refused" and why == "the question is gone", why)
end

-- No dialog, and where to look.
do
	check("an idle omp's dock has no dialog", read("idle") == nil)
	local whole = read("full")
	check("a whole surface read finds the dialog in the dock", whole ~= nil and whole.step == "question" and whole.list == "20.q0")
	check("anything else reads as none", Ask.read(nil) == nil and Ask.read("x") == nil and Ask.read({}) == nil)
	-- A dock deeper than the budget is not walked to its end.
	local deep: any = { id = "dock", k = "col", c = {} }
	local at = deep
	for i = 1, Ask.MAX_NODES + 5 do
		local kid = { id = tostring(i), k = "col", c = {} }
		at.c = { kid }
		at = kid
	end
	at.c = { json.decode(samples.single).main }
	check("the walk stops at its budget", Ask.read({ main = deep }) == nil)
	check("UTF-16 lengths count astral characters twice", Ask.utf16_len("a😀") == 3 and Ask.utf16_len("✓") == 1 and Ask.utf16_len("") == 0)
end

-- omp 19's ask card (tests/samples/cards.luau): every field of the form, the
-- open one with its ids and the folded ones with their pills, and the steps
-- that bring it to the card's answers.
do
	local cards = require("./samples/cards")
	local function card(name: string): Ask.Read
		local found = Ask.read(json.decode((cards :: any)[name]))
		assert(found ~= nil, "no card in " .. name)
		return found
	end
	local start = card("start")
	local dialog = Ask.dialog(start)
	local live = dialog.live :: C.Live
	local fields = live.fields or {}
	check("a card is a form's question step with every field and no tabs, with its nodes",
		start.card == true and live.form == true and live.all == true and live.at == nil and #fields == 4 and dialog.tree ~= nil and dialog.tree.p.role == "omp.ask.card")
	check("its question is the context, then the first field's name", dialog.question == "Context line before the questions. Pick one channel", dialog.question)
	check("the open radio group: its options, the checked one and Other",
		fields[1].kind == "one" and table.concat(fields[1].options, "|") == "Stable|Beta" and fields[1].picked[1] and fields[1].other and not fields[1].folded)
	check("folded fields: pills and the select's pick, a text field's empty well",
		fields[2].folded and table.concat(fields[2].options, "|") == "Lint|Tests" and fields[4].picked[1]
			and fields[3].kind == "text" and fields[3].folded and fields[3].value == "")
	local more = (Ask.dialog(card("more")).live :: C.Live).fields or {}
	check("a required label loses its star; a long choice folds to its first pills", more[1].label == "First" and more[3].folded and #more[3].options == 4)
	local err = (Ask.dialog(card("error")).live :: C.Live).fields or {}
	check("omp's error after Submit is on its field", err[1].error == "Required", tostring(err[1].error))
	local long = (Ask.dialog(card("long")).live :: C.Live).fields or {}
	check("a folded text field shows its text with whitespace collapsed; folded, the error stays", long[2].value == "line one line two" and long[1].error == "Required")
	local checks = (Ask.dialog(card("checks")).live :: C.Live).fields or {}
	check("a folded Other answer is the group's own text", checks[1].own == "mine" and checks[2].kind == "many" and not checks[2].folded, tostring(checks[1].own))
	local note = card("note")
	check("omp's note on an option is the note step on the same question",
		note.step == "note" and note.note_for == "Lint" and note.field == "y.input" and note.buttons["save-note"] ~= nil
			and Ask.dialog(note).question == dialog.question)
	local main = { main = { id = "main", k = "col", c = { { id = "r", k = "card", p = { role = "omp.user" } }, { id = "v", k = "col", p = { role = "omp.ask.card" } } } } }
	check("the card is found as the last node of `main`", Ask.card_id(main) == "v")
	table.insert(main.main.c, { id = "w", k = "col", p = { role = "omp.assistant" } })
	check("a node after it is not an open ask", Ask.card_id(main) == nil)
	-- Tern cuts a read's children from the end at its node budget, and a long
	-- session's `main` holds more top-level nodes than Ask.MAX_NODES.
	local tail = json.decode((cards :: any).start)
	local function surface(opts: { [string]: any }): any
		if opts.root ~= "main" then
			return tail
		end
		local kids = {}
		for i = 1, math.min(649, opts.nodes - 1) do
			table.insert(kids, { id = "n" .. i, k = "col", p = { role = if i == 649 then "omp.ask.card" else "omp.assistant" } })
		end
		return { main = { id = "main", k = "col", c = kids } }
	end
	check("the card is found past 600 transcript nodes", Ask.read_card(surface) ~= nil)

	local function want(j: number, extra: any): any
		local f: any = { t = 1, j = j, f = j - 1, kind = "one", multi = false, picks = {}, own = "", text = "", notes = {}, labels = {} }
		for k, v in extra do
			f[k] = v
		end
		return f
	end
	local function step(read: Ask.Read?, fields: { any }, progress: Ask.Progress?): (string, string, string?, Ask.Progress)
		local p = progress or { done = {}, submitted = false }
		local ev, status, why = Ask.converge(read, { tabs = { "" }, fields = fields }, p)
		return show(ev), status, why, p
	end
	local ev, status = step(start, { want(4, { picks = { 2 } }), want(2, { kind = "many", multi = true, picks = { 1, 2 } }) })
	check("folded choices pick through their pills, the open field stays",
		ev == "action v.body/g1/g1.summary/p0 pick:1:0 | action v.body/g1/g1.summary/p1 pick:1:1 | action v.body/g2/q3/q3.summary/p1 pick:3:1" and status == "wait", ev)
	ev = step(start, { want(3, { kind = "text", text = "hi" }), want(1, { own = "mine" }) })
	check("the open field's Other goes before another field opens", ev == "select v.body/g0/q0/f0 v.body/g0/q0/f0/other", ev)
	ev = step(card("text"), { want(3, { kind = "text", text = "hi" }), want(1, { own = "mine" }) })
	check("the open text field's edit, then the folded Other's field opens", ev == "edit w 0-0/0 2 hi | action v.body/g0 open:0", ev)
	ev = step(card("pills"), { want(2, { kind = "many", multi = true, picks = { 2 }, notes = { ["2"] = "only CI" } }) })
	check("a folded field opens for a note its pills cannot show", ev == "action v.body/g1 open:1", ev)
	local settled: Ask.Progress = { done = {}, submitted = false, settled = { [2] = true } }
	ev = step(card("pills"), { want(2, { kind = "many", multi = true, picks = { 2 }, notes = { ["2"] = "only CI" } }) }, settled)
	check("once it was open, its pills are enough: Submit", ev == "action v.actions/submit submit", ev)
	local exact = want(2, { kind = "text", text = "line one line two" })
	local editing: Ask.Progress = { done = {}, submitted = false }
	ev = step(card("long"), { exact, want(3, { picks = { 6 } }) }, editing)
	check("a matching folded summary still opens to apply the explicit full-text edit after picks",
		ev == "select v.body/g2/q2/f2 v.body/g2/q2/f2/o5 | action v.body/g1 open:1", ev)
	local opened = card("long")
	local open_field = (opened.fields :: { Ask.Field })[2]
	open_field.fold, open_field.editor = nil, "opened"
	open_field.value, open_field.text = "line one\nline two", "line one\nline two"
	ev = step(opened, { exact }, editing)
	check("the open editor receives the exact replacement, even when the fold looked the same",
		ev == "edit opened 0-17/17 17 line one line two", ev)
	ev = step(card("long"), { exact }, editing)
	check("the same folded summary can confirm an edit once the open editor received it",
		ev == "action v.actions/submit submit", ev)
	ev = step(card("more"), { want(3, { picks = { 6 } }) })
	check("an option past a folded field's pills opens it", ev == "action v.body/g2 open:2", ev)
	local _, status2, why = step(card("error"), { want(2, { kind = "text", text = "x" }) }, { done = {}, submitted = true })
	check("omp's error after Submit refuses the answer", status2 == "refused" and why == "First: Required", why)
	ev, status = step(card("note"), { exact }, { done = {}, submitted = true })
	check("after Submit, a note editor that opens receives no action", ev == "" and status == "wait", ev)
end
-- A form of 19 questions (2026-11-26, ARENA's): the card lists them all.
do
	local fields = {}
	for i = 1, 19 do
		table.insert(fields, { label = "Verdict " .. i, kind = "choice", items = { { id = "o", kind = "option", label = "keep", picked = false, recommended = false } }, multi = false })
	end
	local big = { step = "question", question = "", items = {}, multi = false, tabs = {}, tab_ids = {}, answers = {}, buttons = { submit = "s" }, labels = { submit = "Submit" }, form = true, card = true, fields = fields }
	local live = Ask.dialog(big :: any).live :: C.Live
	check("a 19-question form keeps every question", #(live.fields :: { any }) == 19 and live.more == nil, tostring(#(live.fields or {})))
end

-- omp 19.4's swipe deck (tests/samples/decks.luau): the card on top as a
-- question of three options, the tally as a review, and each verdict, undo,
-- submit and cancel as omp's own button.
do
	local decks = require("./samples/decks")
	local function deck(name: string): Ask.Read
		local found = Ask.read(json.decode((decks :: any)[name]))
		assert(found ~= nil, "no deck in " .. name)
		return found
	end
	local start = deck("start")
	local dialog = Ask.dialog(start)
	local live = dialog.live :: C.Live
	check("a deck's card on top is a question of its yes, its no and Skip",
		start.step == "question" and not start.multi and start.form == nil and start.card == nil
			and table.concat(dialog.options, "|") == "Fix|Ignore|Skip" and live.deck ~= nil and live.deck.at == 1 and live.deck.of == 3 and not live.deck.done,
		table.concat(dialog.options, "|"))
	check("its question: the card's place and title, its text, then the form's text",
		start.question == "1 of 3 · N+1 queries in /orders\nEach order row loads its customer again.\nWhich findings should I fix?", start.question)
	check("the card keeps omp's nodes for the drawer", dialog.tree ~= nil and dialog.tree.p.role == "omp.ask.card")
	local yes = deck("yes")
	check("the next card has labels of its own", yes.deck ~= nil and yes.deck.at == 2 and yes.items[1].label == "Clear" and yes.items[2].label == "Keep", yes.question)
	check("a thrown card leaves the third on top", deck("swiped").deck.at == 3 and deck("undone").deck.at == 3)
	local done = deck("done")
	local tally: { string } = {}
	for _, row in done.answers do
		table.insert(tally, row.k .. "=" .. row.v)
	end
	check("every card decided: a review of omp's tally with Submit",
		done.step == "review" and done.deck ~= nil and done.deck.done and table.concat(tally, " ") == "Yes=1 No=1 skipped=1"
			and done.question == "That's every card\nWhich findings should I fix?" and (Ask.dialog(done).live :: C.Live).submit == "Submit",
		table.concat(tally, " "))
	check("each verdict changes what the check compares", Ask.signature(start) ~= Ask.signature(yes) and Ask.signature(deck("swiped")) ~= Ask.signature(done))

	local function asked(read: Ask.Read, extra: { [string]: any }): { [string]: any }
		local d = Ask.dialog(read)
		local payload: { [string]: any } = { question = d.question, step = (d.live :: C.Live).step }
		for k, v in extra do
			payload[k] = v
		end
		return payload
	end
	local ev, why = plan(start, asked(start, { pick = 1, label = "Fix" }))
	check("option 1 is yes, on the card's own node (omp checks it is on top)", ev == "action main/10/body/deck/k0 yes", ev .. " " .. tostring(why))
	ev = plan(start, asked(start, { verdict = "no", at = 1 }))
	check("a verdict goes on the card on top", ev == "action main/10/body/deck/k0 no", ev)
	ev = plan(start, asked(start, { pick = 3, label = "Skip" }))
	check("option 3 skips", ev == "action main/10/body/deck/k0 skip", ev)
	ev = plan(yes, asked(yes, { verdict = "yes", at = 2 }))
	check("the next card's verdict names its own node", ev == "action main/10/body/deck/k1 yes", ev)
	ev, why = plan(yes, asked(yes, { verdict = "yes", at = 1 }))
	check("a verdict for a card that is gone refuses", ev == "nil" and why == "the deck moved on", tostring(why))
	ev, why = plan(yes, asked(yes, { pick = 1, label = "Fix" }))
	check("a pick whose label changed refuses", ev == "nil" and why == "the options changed", tostring(why))
	ev, why = plan(start, asked(start, { undo = true }))
	check("nothing to undo on the first card", ev == "nil" and why == "nothing to undo yet", tostring(why))
	ev = plan(yes, asked(yes, { undo = true }))
	check("undo takes the last verdict back", ev == "action main/10/body/buttons/undo undo", ev)
	ev = plan(start, asked(start, { submit = true }))
	check("Submit sends the verdicts so far, at any card", ev == "action main/10/actions/submit submit", ev)
	ev = plan(start, asked(start, { cancel = true }))
	check("Cancel is omp's own", ev == "action main/10/actions/cancel cancel", ev)
	ev, why = plan(done, asked(done, { verdict = "yes" }))
	check("no verdict once every card is decided", ev == "nil" and why == "every card is decided", tostring(why))
	ev = plan(done, asked(done, { submit = true }))
	check("the review's Submit", ev == "action main/10/actions/submit submit", ev)
	ev = plan(done, asked(done, { undo = true }))
	check("undo from the review takes the last card back", ev == "action main/10/body/buttons/undo undo", ev)
	ev, why = plan(yes, asked(start, { verdict = "yes" }))
	check("an answer to another card's question refuses", ev == "nil" and why == "the question changed", tostring(why))
	check("a form card is still a form", Ask.read(json.decode(require("./samples/cards").start)).deck == nil)
	ev, why = plan(done, asked(done, { undo = true, at = 3 }))
	check("an Undo drawn on the last card refuses on the tally (its place is after the last card)", ev == "nil" and why == "the deck moved on", tostring(why))
	ev, why = plan(start, asked(start, { verdict = "yes", at = 1, ask = "main/99" }))
	check("an answer drawn for another ask refuses", ev == "nil" and why == "the question changed", tostring(why))
	ev = plan(start, asked(start, { verdict = "yes", at = 1, ask = "main/10" }))
	check("an answer drawn for this ask goes", ev == "action main/10/body/deck/k0 yes", ev)
	local form_card = Ask.read(json.decode(require("./samples/cards").start)) :: Ask.Read
	ev, why = plan(form_card, asked(form_card, { cancel = true, at = 1, ask = "main/10" }))
	check("a deck's Cancel that finds a form instead refuses", ev == "nil" and why == "the question changed", tostring(why))
	-- A long intro: the clipped question keeps the card's line whole, so each
	-- card is still another question.
	do
		local long = json.decode((decks :: any).start)
		local intro = long.main.c[2].c[1].c[1]
		intro.p.spans = { { t = string.rep("Context for the deck. ", 40) } }
		local d1 = Ask.dialog(Ask.read(long) :: Ask.Read)
		check("a long intro is clipped after the card's line", string.find(d1.question, "1 of 3 · N+1 queries in /orders", 1, true) == 1 and #d1.question < 1000, d1.question)
	end
	-- An intro of 300 nodes still reads: the walk counts each node once.
	do
		local big = json.decode((decks :: any).start)
		local intro = big.main.c[2].c[1]
		for i = 1, 300 do
			table.insert(intro.c, { id = "x" .. i, k = "text", p = { role = "omp.ask.text", spans = { { t = "line " .. i } } } })
		end
		check("a deck with a 300-node intro reads", Ask.read(big) ~= nil)
	end
end

-- omp's selector (tests/samples/selectors.luau): an extension's select or
-- confirm and a `cfg://` approval, as a question of one answer that a pick
-- answers, in both of omp's shapes.
do
	local selectors = require("./samples/selectors")
	local function sample(name: string): any
		return json.decode((selectors :: any)[name])
	end
	local function asked(read: Ask.Read, extra: { [string]: any }): { [string]: any }
		local d = Ask.dialog(read)
		local payload: { [string]: any } = { question = d.question, step = (d.live :: C.Live).step }
		for k, v in extra do
			payload[k] = v
		end
		return payload
	end
	local CFG = "Always for this session|Allow once|Deny"

	-- No timeout: a picker in the layer, read as the window reads it.
	local reads: { string } = {}
	local picker = Ask.read_layer(function(opts: { [string]: any }): any
		table.insert(reads, tostring(opts.root))
		return if opts.root == "layer" then sample("picker") else nil
	end)
	assert(picker ~= nil, "no selector in the layer")
	local dialog = Ask.dialog(picker)
	local live = dialog.live :: C.Live
	check("the window reads the layer for it", table.concat(reads, ",") == "layer", table.concat(reads, ","))
	check("a selector without a timeout is a question of one answer",
		picker.step == "question" and not picker.multi and picker.selector == "picker" and table.concat(dialog.options, "|") == CFG,
		table.concat(dialog.options, "|"))
	check("its question is the title, then the subtitle", picker.question == "💾 Probe wants to save probe.value to your config.\n\"smart\" → \"mechanical\"", picker.question)
	check("omp's highlight is no answer, and the card draws its own rows with no notes",
		live.bare == true and live.picked[1] == false and live.picked[2] == false and live.picked[3] == false and dialog.tree == nil and live.other == false)
	check("its answers name the surface", picker.sf == "s:1", tostring(picker.sf))
	local ev, why = plan(picker, asked(picker, { pick = 3, label = "Deny" }))
	check("a pick activates its row on the picker", ev == "activate dock/composer/0~1/^picker 2", ev .. " " .. tostring(why))
	ev, why = plan(picker, asked(picker, { note = 2, label = "Allow once" }))
	check("it takes no note", ev == "nil" and why == "the question takes no note now", tostring(why))
	ev, why = plan(picker, asked(picker, { pick = 3, label = "Allow once" }))
	check("a pick whose label changed refuses", ev == "nil" and why == "the options changed", tostring(why))

	-- A disabled row is left out, and the rows after it keep their own ids.
	local tree = sample("picker")
	tree.main.c[1].p.items[1].disabled = true
	local partial = Ask.read(tree) :: Ask.Read
	check("a disabled row is left out", table.concat(Ask.dialog(partial).options, "|") == "Allow once|Deny")
	ev = plan(partial, asked(partial, { pick = 1, label = "Allow once" }))
	check("the next row keeps its id", ev == "activate dock/composer/0~1/^picker 1", ev)

	-- A picker the user opened (omp's /model) is not a question.
	local opened = sample("picker")
	opened.main.c[1].id = "layer/0"
	check("a picker outside the composer's place is no question", Ask.read(opened) == nil)

	-- ctx.ui.confirm: the same picker, Yes and No.
	local confirm = Ask.read(sample("confirm")) :: Ask.Read
	check("a confirm is a question of Yes and No",
		confirm ~= nil and table.concat(Ask.dialog(confirm).options, "|") == "Yes|No" and confirm.question == "Probe confirm\nRun the probe step?",
		if confirm ~= nil then confirm.question else "nil")

	-- A timeout: a card in the dock.
	local card = Ask.read(sample("card")) :: Ask.Read
	assert(card ~= nil, "no selector card in the dock")
	local card_dialog = Ask.dialog(card)
	check("a selector with a timeout is the same question",
		card.selector == "card" and table.concat(card_dialog.options, "|") == CFG and (card_dialog.live :: C.Live).bare == true and card_dialog.tree == nil,
		table.concat(card_dialog.options, "|"))
	check("its question is the head's line, then the detail, without the countdown", card.question == "⚙️ Probe wants to change probe.value for this session.\n1 → 2", card.question)
	ev = plan(card, asked(card, { pick = 2, label = "Allow once" }))
	check("a pick selects its row in the card's list", ev == "select dock/composer/0/list dock/composer/0/list/1", ev)
	check("the two shapes are different questions", Ask.signature(card) ~= Ask.signature(picker))
end

T.done()
