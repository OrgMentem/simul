--!strict
-- Run with: luau tests/ask.test.luau
-- Ask cards, decks and selectors from captured omp 19 surfaces.
local Ask = require("../lib/ask")
local C = require("../lib/contracts")
local json = require("./helpers/json")

local T = require("./helpers/check")
local check = T.check

-- Events as comparable lines: select, action, edit and activate.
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

-- No dialog, and where to look.
do
	check("an idle dock has no selector", Ask.read_dock({ dock = { k = "col", p = { role = "omp.editor" } } }) == nil)
	check("anything else reads as none", Ask.read(nil) == nil and Ask.read("x") == nil and Ask.read({}) == nil)
	-- A dock deeper than the budget is not walked to its end.
	local deep: any = { id = "dock", k = "col", c = {} }
	local at = deep
	for i = 1, Ask.MAX_NODES + 5 do
		local kid = { id = tostring(i), k = "col", c = {} }
		at.c = { kid }
		at = kid
	end
	at.c = { json.decode(require("./samples/selectors").card).main }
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
	local events = plan(note, { question = dialog.question, step = "question", text = "only CI ✓" })
	check("a note enters the open editor and saves", events == "edit y.input 0-0/0 9 only CI ✓ | action v.actions/save-note save-note", events)
	events = plan(note, { question = dialog.question, step = "note", back = true })
	check("back keeps the prior note", events == "action v.actions/cancel cancel", events)
	do
		local AskKeys = require("../lib/ask_keys")
		local form, note = Ask.dialog(card("start")), Ask.dialog(card("note"))
		local ui: any = {}
		AskKeys.focus(ui, { pane = 5 } :: any, form, form.live :: C.Live)
		check("a note that omp opens on a form keeps the dialog keys", not AskKeys.stale(ui, note, false))
		local next_form = Ask.dialog(card("start"))
		next_form.tree.id ..= "-next"
		check("a replacement form takes no keys from the previous Submit", AskKeys.stale(ui, next_form, true))
		-- The same note on a plain question: the keys hold its words, not a form's card.
		local plain: C.Dialog = { question = note.question, options = { "a", "b" }, live = { step = "question", multi = false, picked = {} } } :: any
		AskKeys.focus(ui, { pane = 5 } :: any, plain, plain.live :: C.Live)
		check("a note on a plain question keeps them too", not AskKeys.stale(ui, note, false) and not AskKeys.stale(ui, plain, false))
		plain.question = "Another question"
		AskKeys.focus(ui, { pane = 5 } :: any, plain, plain.live :: C.Live)
		check("a note on another question takes them back", AskKeys.stale(ui, note, false))
	end
	local saved_note = (Ask.dialog(card("noted")).live :: C.Live).fields or {}
	check("a saved note remains on an unchecked option", saved_note[2].notes ~= nil and saved_note[2].notes["1"] ~= nil)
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
		local f: any = { t = 1, j = j, f = j - 1, kind = "one", multi = false, picks = {}, off = {}, notes = {}, labels = {} }
		for k, v in extra do
			f[k] = v
		end
		return f
	end
	local function step(read: Ask.Read?, fields: { any }, progress: Ask.Progress?): (string, string, string?, Ask.Progress)
		local p = progress or { submitted = false }
		local ev, status, why = Ask.converge(read, { tabs = { "" }, changes = fields }, p)
		return show(ev), status, why, p
	end
	do
		local partial = card("start")
		table.remove(assert(partial.fields)[1].items, 2)
		for _, edit in { { picks = { 2 } }, { notes = { ["2"] = "only on this option" } } } do
			local events, result = step(partial, { want(1, edit) })
			check("a missing open option stops Submit without dropping its edit", result == "refused" and events == "", events)
		end
	end
	local ev, status = step(start, { want(4, { picks = { 2 } }), want(2, { kind = "many", multi = true, picks = { 1, 2 } }) })
	check("folded choices pick through their pills, the open field stays",
		ev == "action v.body/g1/g1.summary/p0 pick:1:0 | action v.body/g1/g1.summary/p1 pick:1:1 | action v.body/g2/q3/q3.summary/p1 pick:3:1" and status == "wait", ev)
	ev = step(start, { want(3, { kind = "text", text = "hi" }), want(1, { own = "mine" }) })
	check("the open field's Other goes before another field opens", ev == "select v.body/g0/q0/f0 v.body/g0/q0/f0/other", ev)
	-- The answer's target comes back from tern.kv with a locked metatable.
	local stored = setmetatable({ want(3, { kind = "text", text = "hi" }), want(1, { own = "mine" }) }, { __metatable = "locked" })
	ev = step(start, stored)
	check("an answer read back from tern.kv converges as a plain one", ev == "select v.body/g0/q0/f0 v.body/g0/q0/f0/other", ev)
	ev = step(card("text"), { want(3, { kind = "text", text = "hi" }), want(1, { own = "mine" }) })
	check("the open text field's edit, then the folded Other's field opens", ev == "edit w 0-0/0 2 hi | action v.body/g0 open:0", ev)
	ev = step(card("pills"), { want(2, { kind = "many", multi = true, picks = { 2 }, notes = { ["2"] = "only CI" } }) })
	check("a folded field opens for a note its pills cannot show", ev == "action v.body/g1 open:1", ev)
	-- An open password field shows its mask, never the text the edit gave it.
	do
		local read = card("text")
		local field = assert(read).fields[3]
		field.value, field.text = "••", "••"
		local seen: Ask.Progress = { submitted = false }
		local first = step(read, { want(3, { kind = "text", text = "s3cret" }) }, seen)
		check("a password field gets its edit", string.find(first, "s3cret", 1, true) ~= nil, first)
		field.value, field.text = "••••••", "••••••"
		local after = step(read, { want(3, { kind = "text", text = "s3cret" }) }, seen)
		check("and its mask then confirms it", string.find(after, "edit ", 1, true) == nil and string.find(after, "submit", 1, true) ~= nil, after)
	end

	local settled: Ask.Progress = { submitted = false, settled = { [2] = true } }
	ev = step(card("pills"), { want(2, { kind = "many", multi = true, picks = { 2 }, notes = { ["2"] = "only CI" } }) }, settled)
	check("once it was open, its pills are enough: Submit", ev == "action v.actions/submit submit", ev)
	local exact = want(2, { kind = "text", text = "line one line two" })
	local editing: Ask.Progress = { submitted = false }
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
	local _, status2, why = step(card("error"), { want(2, { kind = "text", text = "x" }) }, { submitted = true })
	check("omp's error after Submit refuses the answer", status2 == "refused" and why == "First: Required", why)
	ev, status = step(card("note"), { exact }, { submitted = true })
	check("after Submit, a note editor that opens receives no action", ev == "" and status == "wait", ev)
	-- Other's open input holds omp's text as it is; its row's label shows it
	-- trimmed, each line break as a space (omp 19.4.11 html-form.tsx). A
	-- typed answer of two lines matched only the input, so the card's Submit
	-- sent the same edit until FORM_S refused it.
	local function choice(label: string, other: Ask.Item, extra: any): Ask.Field
		local f: any = { label = label, kind = "choice", list = label, multi = false,
			items = { { id = label .. "/o0", kind = "option", n = 1, label = "Yes", picked = false, recommended = false }, other } }
		for k, v in extra do
			f[k] = v
		end
		return f
	end
	local function form(fields: { Ask.Field }): Ask.Read
		return { step = "question", question = "", items = {}, multi = false, tabs = {}, answers = {}, buttons = { submit = "s" },
			labels = { submit = "Submit" }, form = true, card = true, fields = fields } :: any
	end
	local lines = "i use bitwarden on\nmy phone"
	local typed = form({ choice("A", { id = "A/other", kind = "other", label = "Other: i use bitwarden on my phone", picked = true,
		recommended = false, detail = "i use bitwarden on my phone" }, { editor = "in", text = lines }) })
	ev, status = step(typed, { want(1, { own = lines }) })
	check("Other's two lines in its open input: Submit", ev == "action s submit" and status == "wait", ev)
	local other_was = form({ choice("A", { id = "A/other", kind = "other", label = "Other: old", picked = true,
		recommended = false, detail = "old" }, { editor = "in", text = "old" }) })
	ev = step(other_was, { want(1, { own = lines }) })
	check("Other's input with other text takes the lines exactly", ev == "edit in 0-3/3 27 " .. lines, ev)
	-- omp cuts a folded field's pill to 20 characters and "…": two long
	-- Other answers opened each other's field in turn until FORM_S.
	local long_a, long_b = "first answer of my own", "second answer of my own"
	local function cut(own: string): Ask.Item
		local shown = string.sub(own, 1, 12) .. "…"
		return { id = "pill", kind = "other", label = "Other: " .. shown, picked = true, recommended = false, detail = shown }
	end
	local both = form({
		choice("A", { id = "A/other", kind = "other", label = "Other: " .. long_a, picked = true, recommended = false, detail = long_a },
			{ editor = "in", text = long_a }),
		choice("B", cut(long_b), { fold = "fb", open_act = "open:1" }),
	})
	local wants = { want(1, { own = long_a }), want(2, { own = long_b }) }
	ev = step(both, wants, { submitted = false, settled = { [2] = true } })
	check("a cut pill of a field that was open confirms its Other: Submit", ev == "action s submit", ev)
	ev = step(both, wants)
	check("a cut pill of a field never open opens it", ev == "action fb open:1", ev)
	ev = step(both, { want(2, { own = string.sub(long_b, 1, 12) .. "…" }) })
	check("an edit to the literal pill must replace the hidden tail", ev == "action fb open:1", ev)
	local other_b = form({
		choice("A", { id = "A/other", kind = "other", label = "Other: " .. long_a, picked = true, recommended = false, detail = long_a },
			{ editor = "in", text = long_a }),
		choice("B", cut("second thought, not mine"), { fold = "fb", open_act = "open:1" }),
	})
	ev = step(other_b, wants, { submitted = false, settled = { [2] = true } })
	check("a cut pill that starts otherwise still opens", ev == "action fb open:1", ev)
end
-- omp 19.7's card (tests/samples/cards_19_7.luau): a note's editor sits in the
-- options list with no actions row, a saved note is the option's whole
-- detail, and Other's editor sits in its row. Before this reader, a note
-- the card sent at Submit opened omp's editor, the pane then read as no
-- dialog ("Answer in its pane"), and the answer stopped there.
do
	local cards = require("./samples/cards_19_7")
	local function card(name: string): Ask.Read
		local found = Ask.read(json.decode((cards :: any)[name]))
		assert(found ~= nil, "no card in " .. name)
		return found
	end
	local function want(j: number, extra: any): any
		local f: any = { t = 1, j = j, f = j - 1, kind = "one", multi = false, picks = {}, off = {}, notes = {}, labels = {} }
		for k, v in extra do
			f[k] = v
		end
		return f
	end
	local function step(read: Ask.Read, fields: { any }): string
		local events = Ask.converge(read, { tabs = { "" }, changes = fields }, { submitted = false })
		return show(events)
	end
	local editor = "main/9/body/g0/q0/f0/note0/input"
	local start = card("start")
	local question = Ask.dialog(start).question
	local note = card("note")
	check("omp 19.7's open note is the note step, its editor and the option it is for",
		note.step == "note" and note.note_for == "Red" and note.field == editor and note.text == ""
			and note.note_at ~= nil and note.note_at.f == 0 and note.note_at.n == 1)
	check("its Save and Keep go to the editor", note.buttons["save-note"] == editor and note.buttons.cancel == editor)
	check("the note step keeps the question", Ask.dialog(note).question == question, Ask.dialog(note).question)
	local events = plan(note, { question = question, step = "note", text = "check this" })
	check("the card's note types into omp's editor and saves from it",
		events == "edit " .. editor .. " 0-0/0 10 check this | action " .. editor .. " save-note", events)
	events = plan(note, { question = question, step = "note", back = true })
	check("back keeps omp's old note", events == "action " .. editor .. " cancel", events)
	local colour = { "Red", "Blue" }
	local noted = { notes = { ["1"] = "check this" }, labels = colour }
	check("Submit opens the note on its option", step(start, { want(1, noted) }) == "action main/9/body/g0/q0/f0/o0 note", step(start, { want(1, noted) }))
	events = step(note, { want(1, noted) })
	check("omp's open note editor takes the card's note, then Save",
		events == "edit " .. editor .. " 0-0/0 10 check this | action " .. editor .. " save-note", events)
	events = step(note, { want(1, { notes = { ["1"] = "check this" }, labels = { "Red, the label as the form wrote it", "Blue" } }) })
	check("the editor's id names the option, whatever omp makes of its label",
		events == "edit " .. editor .. " 0-0/0 10 check this | action " .. editor .. " save-note", events)
	events = step(note, { want(1, { notes = { ["2"] = "only blue" }, labels = colour }) })
	check("a note the card does not hold is kept", events == "action " .. editor .. " cancel", events)
	note.text = "check this"
	events = step(note, { want(1, noted) })
	check("a matching unsaved note still needs Save", events == "action " .. editor .. " save-note", events)
	local saved = card("noted")
	local fields = (Ask.dialog(saved).live :: C.Live).fields or {}
	check("a saved note is the option's whole detail", fields[1].notes ~= nil and fields[1].notes["1"] == "check this")
	events = step(saved, { want(1, noted) })
	check("with the note saved, the card submits", saved.buttons.submit ~= nil and events == "action " .. saved.buttons.submit .. " submit", events)
	events = step(saved, { want(1, { notes = { ["1"] = "check\u{a0}this" }, labels = colour }) })
	check("a note whose whitespace omp collapsed does not reopen", events == "action " .. tostring(saved.buttons.submit) .. " submit", events)
	local other = card("other")
	local plan_field = (other.fields :: { Ask.Field })[2]
	check("Other's editor in its row is the open field's editor", plan_field.editor == "main/9/body/g1/q1/f1/other/input" and plan_field.text == "")
	events = step(other, { want(2, { own = "green tea", labels = { "Keep every nightly build for thirty days", "Short" } }) })
	check("Other's typed answer goes into that editor", events == "edit main/9/body/g1/q1/f1/other/input 0-0/0 9 green tea", events)
end

-- omp 19.9's asks (tests/samples/asks_19_9.luau): the card sits in the
-- composer's slot, not in the transcript, and every ask has the same node id.
-- Before this reader every ask of omp 19.9 said "Answer in its pane".
do
	local samples = require("./samples/asks_19_9") :: any
	-- A pane that shows `slot` over the transcript `top`.
	local function pane(slot: any, top: any): (opts: { [string]: any }) -> any
		return function(opts: { [string]: any }): any
			if opts.root == "dock/composer" then
				return slot
			elseif opts.root == "main" then
				return top
			elseif opts.root == "dock" then
				return { main = { id = "dock", k = "col", c = { slot.main } } }
			end
			return nil
		end
	end
	local function sample(name: string): any
		return json.decode(samples[name])
	end
	local function open(name: string, top: string): Ask.Read
		local read, failed = Ask.read_pane(pane(sample(name), sample(top)))
		assert(read ~= nil and failed == nil, "no ask in " .. name)
		return read
	end
	local function want(j: number, extra: any): any
		local f: any = { t = 1, j = j, f = j - 1, kind = "one", multi = false, picks = {}, off = {}, notes = {}, labels = {} }
		for k, v in extra do
			f[k] = v
		end
		return f
	end
	local ROOT = "dock/composer/ask/0"
	local form = open("form", "form_top")
	local dialog = Ask.dialog(form)
	local fields = (dialog.live :: C.Live).fields or {}
	check("omp 19.9's form is read from the composer's slot, every field",
		form.card == true and #fields == 3 and fields[1].label == "Pick a colour" and table.concat(fields[1].options, "|") == "Red|Blue" and fields[3].kind == "text")
	check("the card draws omp's nodes, and its answers name the surface",
		dialog.tree ~= nil and dialog.tree.p.role == "omp.ask.card" and form.sf == "s:1")
	local events, state = Ask.converge(form, { tabs = { "" }, changes = { want(1, { picks = { 2 }, labels = { "Red", "Blue" } }) } }, { submitted = false })
	check("an answer goes to omp's own nodes", state == "wait" and #events == 1 and string.find(events[1].id, ROOT .. "/body/g0/q0/", 1, true) == 1 and string.find(events[1].id, "@", 1, true) == nil, show(events))
	events = Ask.converge(form, { tabs = { "" }, changes = {} }, { submitted = false })
	check("and so does Submit", show(events) == "action " .. ROOT .. "/actions/submit submit", show(events))
	local note = open("note", "form_top")
	check("omp's open note is the note step of the same ask", note.step == "note" and note.note_for == "Red" and Ask.root_id(note) == Ask.root_id(form))
	check("a saved note is on its option", (open("noted", "form_top").fields :: { Ask.Field })[1].items[1].note == "check this")
	check("Other's open editor is found", (open("other", "form_top").fields :: { Ask.Field })[2].editor ~= nil)

	local deck = open("deck", "deck_top")
	check("omp 19.9's deck is read from the slot too", deck.deck ~= nil and deck.deck.at == 1 and deck.deck.of == 3 and not deck.deck.done)
	local shown = Ask.dialog(deck)
	local ask = C.ask_id(shown)
	local sent = plan(deck, { question = shown.question, step = "question", verdict = "yes", at = 1, ask = ask })
	check("a verdict goes on the card's own node", sent == "action " .. ROOT .. "/body/deck/k0 yes", sent)
	-- The same deck asked again: the node ids are equal, the `ask` call is not.
	local later = sample("deck_top")
	local row = later.main.c[#later.main.c]
	row.p.status = "done"
	table.insert(later.main.c, { id = "main/20", k = "tool", p = { role = "omp.tool.ask", status = "running", key = "toolu_next" } })
	local again = Ask.read_pane(pane(sample("deck"), later)) :: Ask.Read
	check("each ask has an id of its own", ask ~= nil and Ask.root_id(again) ~= ask and Ask.root_id(form) ~= ask, tostring(Ask.root_id(again)))
	for what, payload in { verdict = { verdict = "yes" }, cancel = { cancel = true } } :: { [string]: any } do
		payload.question, payload.step, payload.at, payload.ask = shown.question, "question", 1, ask
		local none, why = plan(again, payload)
		check("a " .. what .. " drawn for the ask before it refuses", none == "nil" and why == "the question changed", tostring(why))
	end

	-- features.yieldToAsk: omp made the form of a reply, so no `ask` runs.
	local replied = sample("form_top")
	table.remove(replied.main.c)
	table.insert(replied.main.c, { id = "main/30", k = "col", p = { role = "omp.assistant" } })
	local first = Ask.read_pane(pane(sample("form"), replied)) :: Ask.Read
	table.insert(replied.main.c, { id = "main/31", k = "col", p = { role = "omp.notice.warning" } })
	local noticed = Ask.read_pane(pane(sample("form"), replied)) :: Ask.Read
	table.insert(replied.main.c, { id = "main/33", k = "col", p = { role = "omp.assistant" } })
	local second = Ask.read_pane(pane(sample("form"), replied)) :: Ask.Read
	check("a form omp made of its reply goes by that reply", string.find(Ask.root_id(first) :: string, ROOT .. "@reply/main/30#", 1, true) == 1
		and Ask.root_id(noticed) == Ask.root_id(first) and string.find(Ask.root_id(second) :: string, ROOT .. "@reply/main/33#", 1, true) == 1)
	-- An extension can ask twice after one reply: a form goes by its
	-- questions.
	local function one(name: string, change: ((field: any) -> ())?): string?
		local slot = sample(name)
		local body = slot.main.c[1].c[1].c[1]
		body.c = { body.c[1] }
		if change ~= nil then change(body.c[1]) end
		return Ask.root_id(Ask.read_pane(pane(slot, replied)) :: Ask.Read)
	end
	local colour = one("form")
	check("another question after the same reply is another ask", colour ~= one("form", function(group) group.c[1].p.spans = { { t = "Pick a size" } } end))
	check("a note on the question keeps the ask", colour == one("note") and colour == one("noted"))
	check("one question is not the first of several", colour ~= Ask.root_id(second))
	local folded = Ask.read_pane(pane(sample("other"), replied)) :: Ask.Read
	check("opening another field keeps the ask", Ask.root_id(open("other", "form_top")) == Ask.root_id(form) and Ask.root_id(folded) == Ask.root_id(second))
	local renamed = sample("form")
	renamed.main.c[1].c[1].c[1].c[1].c[1].p.spans = { { t = "Another question" } }
	check("another first question of several is another ask, and a call's own id is enough", Ask.root_id(Ask.read_pane(pane(renamed, replied)) :: Ask.Read) ~= Ask.root_id(second)
		and Ask.root_id(Ask.read_pane(pane(renamed, sample("form_top"))) :: Ask.Read) == Ask.root_id(form))
	-- Two decks after one reply go by their size and the text around them.
	local other_deck = sample("deck")
	other_deck.main.c[1].c[1].c[1].c[1].c[1].p.spans = { { t = "Which tests should I drop?" } }
	local deck_a, deck_b = Ask.read_pane(pane(sample("deck"), replied)) :: Ask.Read, Ask.read_pane(pane(other_deck, replied)) :: Ask.Read
	check("another deck after the same reply is another ask", deck_b.deck ~= nil and Ask.root_id(deck_a) ~= Ask.root_id(deck_b))
	-- Another ask can open while the card is read and named: a pane that gives
	-- each of its reads in turn, the last one again after that.
	local function turns(slots: { any }, tops: { any }): (Ask.Read?, boolean?)
		local s, t = 0, 0
		return Ask.read_pane(function(opts): any
			if opts.root == "dock/composer" then
				s += 1
				return slots[math.min(s, #slots)]
			elseif opts.root == "main" then
				t += 1
				return tops[math.min(t, #tops)]
			end
			return nil
		end)
	end
	local moved, moved_failed = turns({ sample("form") }, { sample("form_top"), sample("deck_top") })
	check("a card whose ask changed while it was read is not read, and is no proof", moved == nil and moved_failed == true)
	moved = turns({ sample("form"), sample("deck") }, { sample("deck_top") })
	check("a card that opened before it was named goes by its own ask", moved ~= nil and moved.deck ~= nil and Ask.root_id(moved) == ask)
	moved = turns({ sample("note"), sample("noted") }, { sample("form_top") })
	check("an editor that closed meanwhile takes no text", moved ~= nil and moved.step == "question" and moved.field == nil and Ask.root_id(moved) == Ask.root_id(form))
	moved, moved_failed = turns({ sample("form"), sample("idle") }, { sample("form_top") })
	check("a card that closed meanwhile is read again later", moved == nil and moved_failed == true)
	local function dock_only(opts: { [string]: any }): any
		return if opts.root == "dock" then { main = { id = "dock", k = "col", c = { sample("form").main } } } elseif opts.root == "main" then sample("form_top") else nil
	end
	check("a caller's read of the whole dock is read there again", Ask.root_id(Ask.read_pane(dock_only, dock_only(Ask.DOCK_READ)) :: Ask.Read) == Ask.root_id(form))
	-- An `ask` waits for a cell before it in its batch, so the card is the
	-- cell's; a cell in the background holds nothing up.
	local function behind(badges: { any }?, name: string?): string
		local top = sample("form_top")
		table.insert(top.main.c, #top.main.c, { id = "main/40", k = "tool", p = { role = "omp.tool.eval", status = "running", key = "cell_1", badges = badges } })
		return Ask.root_id(Ask.read_pane(pane(sample(name or "form"), top)) :: Ask.Read) :: string
	end
	check("a card behind a running cell is the cell's, not the waiting ask's", string.find(behind(), ROOT .. "@cell/cell_1#", 1, true) == 1, behind())
	check("a cell that asks twice asks two things", behind() ~= behind(nil, "deck"))
	local background = { { text = "js" }, { text = "background" } }
	check("a cell in the background does not own the ask's card", behind(background) == Ask.root_id(form))
	-- omp moves a cell that waits to the background, and the agent goes on.
	local function cell_asks(badges: { any }?, after: { any }): string
		local top = sample("form_top")
		top.main.c[#top.main.c] = { id = "main/40", k = "tool", p = { role = "omp.tool.eval", status = "running", key = "cell_1", badges = badges } }
		for _, row in after do table.insert(top.main.c, row) end
		return Ask.root_id(Ask.read_pane(pane(sample("form"), top)) :: Ask.Read) :: string
	end
	check("a cell's ask keeps its id in the background, after another reply and beside another cell", cell_asks(nil, {}) == cell_asks(background, {
		{ id = "main/41", k = "col", p = { role = "omp.assistant" } },
		{ id = "main/42", k = "tool", p = { role = "omp.tool.eval", status = "running", key = "cell_2" } },
	}))
	local noted = Ask.read_pane(pane(sample("note"), replied)) :: Ask.Read
	check("omp's open note keeps the ask", noted.fields == nil and Ask.root_id(noted) == Ask.root_id(second))
	local function note_on(label: string): string
		local events, _, why = Ask.converge(noted, { tabs = { "" }, changes = { want(1, { labels = { label, "Blue" }, notes = { ["1"] = "mine" } }) } }, { submitted = false })
		return why or show(events)
	end
	check("a note goes only on the option the card showed", note_on("Green") == "the form changed" and string.find(note_on("Red"), "save-note", 1, true) ~= nil, note_on("Red"))
	local listed = sample("cell")
	local function bullets(node: any)
		for at, kid in node.c or {} do
			if type(kid.p) == "table" and kid.p.motionKey == "c1.0" then
				node.c[at] = { id = "l", k = "col", p = {}, c = { { id = "l0", k = "row", p = {}, c = { kid } } } }
				return
			end
			bullets(kid)
		end
	end
	bullets(listed.main)
	check("a list above a field is not its question", (((Ask.read_pane(pane(listed, sample("cell_top"))) :: Ask.Read).fields :: { Ask.Field })[1]).asks == "Target")
	-- A form of one question goes by the text above it too: a Cancel for the one
	-- before does not reach it.
	local function above(text: string): Ask.Read
		local slot = sample("cell")
		local function visit(node: any)
			for at, kid in node.c or {} do
				if type(kid.p) == "table" and kid.p.role == "omp.ask.text" and kid.p.motionKey == "c1.0" then
					kid.p.spans = { { t = text } }
					while #node.c > at + 1 do table.remove(node.c) end
				elseif type(kid.p) == "table" and kid.p.role == "omp.ask.card.body" then
					while #kid.c > 2 do table.remove(kid.c) end
				end
				visit(kid)
			end
		end
		visit(slot.main)
		return Ask.read_pane(pane(slot, sample("cell_top"))) :: Ask.Read
	end
	local long = string.rep("Is the release ready to go out ", 4)
	check("a long question counts whole", Ask.root_id(above(long .. "to staging?")) ~= Ask.root_id(above(long .. "to production?")))
	local staging, production = above("Deploy to staging?"), above("Deploy to production?")
	check("one question's text above it is a part of the ask", #(staging.fields :: { Ask.Field }) == 1 and staging.question == production.question
		and Ask.root_id(staging) == Ask.root_id(above("Deploy to staging?")) and Ask.root_id(staging) ~= Ask.root_id(production))
	local boxes = sample("cell")
	local function check_rows(node: any)
		for _, kid in node.c or {} do
			if type(kid.p) == "table" and kid.p.role == "omp.ask.option" then kid.p.role = "omp.ask.check" end
			check_rows(kid)
		end
	end
	check_rows(boxes.main)
	local many = Ask.read_pane(pane(boxes, sample("cell_top"))) :: Ask.Read
	local mixed, said, why_not = Ask.converge(many, { tabs = { "" }, changes = { want(1, { picks = { 2 }, multi = false, labels = { "Deploy the build to staging first", "Deploy the build to production now" } }) } }, { submitted = false })
	check("a pick for one choice does not go to a field that takes many", (many.fields :: { Ask.Field })[1].multi and #mixed == 0 and said == "refused" and why_not == "the form changed", show(mixed))
	local cancelled, late = plan(production, { question = Ask.dialog(staging).question, step = "question", cancel = true, ask = Ask.root_id(staging) })
	check("a Cancel for another text above the question refuses", cancelled == "nil" and late == "the question changed", tostring(late))
	local cell = Ask.read_pane(pane(sample("cell"), sample("cell_top"))) :: Ask.Read
	local first_field = (cell.fields :: { Ask.Field })[1]
	check("a real cell's ask in the background goes by the cell, and an open field has the text above it",
		string.match(Ask.root_id(cell) :: string, "@cell/toolu_%w+#") ~= nil and first_field.label == "Target" and first_field.asks == "Where does make deploy go?", tostring(Ask.root_id(cell)))
	-- A pick goes by its number: it needs the label the card showed for it.
	local by_reply = Ask.read_pane(pane(sample("form"), replied)) :: Ask.Read
	local wrong, refused, reason = Ask.converge(by_reply, { tabs = { "" }, changes = { want(1, { picks = { 2 }, labels = { "Red", "Green" } }) } }, { submitted = false })
	check("a pick on an option with another label is refused", #wrong == 0 and refused == "refused" and reason == "the form changed", show(wrong))
	-- A folded pill shows only the start of a long label: the open field tells.
	local function folded_pick(shown: string, label: string, opened: string?): string
		local item: any = { id = "p", kind = "option", n = 1, label = shown, picked = false, recommended = false, act = "pick:0:0" }
		local field: any = { label = "Where", kind = "choice", items = { item }, multi = false, fold = "g", open_act = "open:0" }
		local read: any = { step = "question", form = true, card = true, fields = { field }, buttons = { submit = "s" }, labels = {}, items = {}, root = { id = "v@reply/r#1" } }
		local progress = { submitted = false }
		local target = { tabs = { "" }, changes = { want(1, { picks = { 1 }, labels = { label } }) } }
		local said = show((Ask.converge(read, target, progress)))
		if opened ~= nil then
			field.fold, field.open_act, field.list, item.label = nil, nil, "l", opened
			local sent, _, why = Ask.converge(read, target, progress)
			said ..= " | " .. (why or show(sent))
		end
		return said
	end
	-- What an earlier read showed proves nothing for a form that came since.
	do
		local read: any = { step = "question", form = true, card = true, buttons = { submit = "s" }, labels = {}, items = {}, root = { id = "v@reply/r#1" },
			fields = { { label = "Where", kind = "choice", items = { { id = "p", kind = "option", n = 1, label = "Staging", picked = false, recommended = false, act = "pick:0:0" } }, multi = false, fold = "g", open_act = "open:0" } } }
		local sent = show((Ask.converge(read, { tabs = { "" }, changes = { want(1, { picks = { 1 }, labels = { "Staging" } }) } }, { submitted = false, settled = { [1] = true } })))
		check("a pill is not picked on the proof of an earlier read", sent == "action g open:0", sent)
		local pill = read.fields[1].items[1]
		pill.picked = true
		local function submit(label: string): string
			local events, _, why = Ask.converge(read, { tabs = { "" }, changes = { want(1, { picks = { 1 }, labels = { label } }) } }, { submitted = false, settled = { [1] = true } })
			return why or show(events)
		end
		check("a ticked pill with another label is another form's", submit("Staging") == "action s submit" and submit("Production") == "the form changed", submit("Production"))
		pill.label = "Stag…"
		check("a cut pill that starts as the option does is it", submit("Staging") == "action s submit", submit("Staging"))
	end
	check("a pick opens its folded field first, then goes to the same option", folded_pick("Staging", "Staging", "Staging") == "action g open:0 | select l p", folded_pick("Staging", "Staging", "Staging"))
	check("a cut pill opens its field, and another option there is refused",
		folded_pick("Deploy the build to…", "Deploy the build to staging", "Deploy the build to production") == "action g open:0 | the form changed",
		folded_pick("Deploy the build to…", "Deploy the build to staging", "Deploy the build to production"))
	check("a label that ends as a cut pill does is no proof",
		folded_pick("Use the cached file…", "Use the cached file…", "Use the cached file and delete the backup") == "action g open:0 | the form changed",
		folded_pick("Use the cached file…", "Use the cached file…", "Use the cached file and delete the backup"))
	check("a thin space in a label is a plain one", folded_pick("Deploy now", "Deploy\226\128\137now", "Deploy now") == "action g open:0 | select l p", folded_pick("Deploy now", "Deploy\226\128\137now", "Deploy now"))
	check("a long label counts whole", folded_pick("Deploy the build to…", "Deploy the build to " .. string.rep("Deploy the build ", 6) .. "staging", "Deploy the build to " .. string.rep("Deploy the build ", 6) .. "production") == "action g open:0 | the form changed")
	check("a line break in a label is no other option",
		string.find(folded_pick("Deploy the build to…", "Deploy\nthe build to staging", "Deploy the build to staging"), "action g open:0 | select l", 1, true) == 1,
		folded_pick("Deploy the build to…", "Deploy\nthe build to staging", "Deploy the build to staging"))
	-- The poll hands a slot it read a moment before: another ask can be open now.
	local now_deck = Ask.read_pane(pane(sample("deck"), sample("deck_top")), sample("form")) :: Ask.Read
	check("an ask in the caller's older read is read again", now_deck.deck ~= nil and Ask.root_id(now_deck) == ask)
	local since_idle = Ask.read_pane(pane(sample("deck"), sample("deck_top")), sample("idle")) :: Ask.Read
	check("an ask that opened after the caller's read has its own id", since_idle ~= nil and Ask.root_id(since_idle) == ask)

	-- Only a slot read whole and without a card proves the ask went away: a
	-- Submit counts as taken then.
	local read, failed = Ask.read_pane(pane(sample("idle"), sample("form_top")))
	check("an idle slot has no ask", read == nil and not failed)
	local whole = pane(sample("form"), sample("form_top"))
	read, failed = Ask.read_pane(function(opts): any
		if opts.root == "dock/composer" or opts.root == "dock" then error("no frame") end
		return whole(opts)
	end)
	check("a failed dock read is no proof", read == nil and failed == true)
	read, failed = Ask.read_pane(function(opts): any
		if opts.root == "main" then error("no frame") end
		return whole(opts)
	end)
	check("an ask that cannot be told from another is not read", read == nil and failed == true)
	local cut = sample("form")
	cut.main.c[1].c[1].c[1].more = 2
	read, failed = Ask.read_pane(pane(cut, sample("form_top")))
	check("a cut card is not read, and is no proof", read == nil and failed == true)
	read = Ask.read_pane(function(opts): any
		if opts.root == "dock/composer" then return nil end
		return whole(opts)
	end)
	check("the dock's own read serves when the slot's fails", read ~= nil and Ask.root_id(read) == Ask.root_id(form))
	-- An older omp's selector closes in a pane that has no dock.
	read, failed = Ask.read_pane(function(opts): any
		return if opts.root == "main" then sample("form_top") else nil
	end)
	check("a pane without a dock still proves that a dialog closed", read == nil and not failed)
	for _, how in { "raised", "cut" } do
		read, failed = Ask.read_pane(function(opts): any
			if opts.root == "main" then return sample("form_top") end
			if opts.root == "layer" then
				if how == "raised" then error("no frame") end
				return { layer = { id = "layer", k = "col", more = 1, c = {} } }
			end
			return nil
		end)
		check("a " .. how .. " layer does not confirm a selector answer", read == nil and failed == true)
	end
	-- Without the slot, the dock's own read must prove it.
	for what, dock in { raised = function() error("no frame") end, cut = function() return { main = { id = "dock", k = "col", more = 3, c = {} } } end } :: { [string]: () -> any } do
		read, failed = Ask.read_pane(function(opts): any
			if opts.root == "main" then return sample("form_top") end
			return if opts.root == "dock" then dock() else nil
		end)
		check("a dock that " .. what .. " proves nothing without the slot", read == nil and failed == true)
	end
end

-- A form of 19 questions (2026-11-26, ARENA's): the card lists them all.
do
	local fields = {}
	for i = 1, 19 do
		table.insert(fields, { label = "Verdict " .. i, kind = "choice", items = { { id = "o", kind = "option", label = "keep", picked = false, recommended = false } }, multi = false })
	end
	local big = { step = "question", question = "", items = {}, multi = false, tabs = {}, answers = {}, buttons = { submit = "s" }, labels = { submit = "Submit" }, form = true, card = true, fields = fields }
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
	do
		local AskKeys = require("../lib/ask_keys")
		local ui: any = {}
		AskKeys.focus(ui, { pane = 5 } :: any, dialog, live)
		local next_deck = Ask.dialog(deck("start"))
		next_deck.tree.id ..= "-next"
		check("another deck on the same first card takes neither the keys nor its tap",
			AskKeys.stale(ui, next_deck, true) and AskKeys.id(dialog, live) ~= AskKeys.id(next_deck, next_deck.live :: C.Live))
	end
	-- omp 19.5.1 draws a text per pip; 19.4.0 one text with every pip.
	local new = deck("start_19_5_1")
	check("omp 19.5.1's pips, a text per card: 3 cards, card 1 on top",
		new.deck ~= nil and new.deck.of == 3 and new.deck.at == 1 and not new.deck.done,
		new.deck and (new.deck.at .. " of " .. new.deck.of) or "no deck")
	check("omp 19.4.0's pips, one text: still 3 cards, card 1 on top",
		start.deck ~= nil and start.deck.of == 3 and start.deck.at == 1 and not start.deck.done)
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
	-- An Undo queued behind another answer (`after`) waits while omp still
	-- shows a later card, goes on its own card, and refuses past it.
	ev, why = plan(yes, asked(yes, { undo = true, at = 1, after = true }))
	check("a queued Undo waits while omp has not drawn the one before it", ev == "nil" and why == Ask.NOT_YET, tostring(why))
	ev = plan(yes, asked(yes, { undo = true, at = 2, after = true }))
	check("a queued Undo goes once omp shows its card", ev == "action main/10/body/buttons/undo undo", ev)
	ev, why = plan(yes, asked(yes, { undo = true, at = 3, after = true }))
	check("a queued Undo that omp went past refuses", ev == "nil" and why == "the deck moved on", tostring(why))
	ev, why = plan(yes, asked(yes, { verdict = "yes", at = 1, after = true }))
	check("only an Undo waits", ev == "nil" and why == "the deck moved on", tostring(why))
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
	check("the dock does not read an untimed selector", Ask.read_dock(sample("picker")) == nil)
	local card = Ask.read_dock(sample("card")) :: Ask.Read
	assert(card ~= nil, "no selector card in the dock")
	local card_dialog = Ask.dialog(card)
	check("a selector with a timeout is the same question",
		card.selector == "card" and table.concat(card_dialog.options, "|") == CFG and (card_dialog.live :: C.Live).bare == true and card_dialog.tree == nil,
		table.concat(card_dialog.options, "|"))
	check("its question is the head's line, then the detail, without the countdown", card.question == "⚙️ Probe wants to change probe.value for this session.\n1 → 2", card.question)
	ev = plan(card, asked(card, { pick = 2, label = "Allow once" }))
	check("a pick selects its row in the card's list", ev == "select dock/composer/0/list dock/composer/0/list/1", ev)
	check("the two shapes are different questions", Ask.signature(card) ~= Ask.signature(picker))

	-- omp 19.8 draws a selector in the dock with or without a timeout, under a
	-- head of its own.
	for _, name in { "select_198", "timed_198" } do
		local read = Ask.read_dock(sample(name)) :: Ask.Read
		assert(read ~= nil, name .. ": no selector in the dock")
		check(name .. ": its options are the rows", table.concat(Ask.dialog(read).options, "|") == CFG, table.concat(Ask.dialog(read).options, "|"))
		check(name .. ": its question is the title, then the detail", read.question == "💾 Probe wants to save probe.value to your config.\n\"smart\" → \"mechanical\"", read.question)
		ev = plan(read, asked(read, { pick = 2, label = "Allow once" }))
		check(name .. ": a pick selects its row", ev == "select dock/composer/dialog/0/list dock/composer/dialog/0/list/1", ev)
	end

	-- Its confirm has buttons, No drawn before Yes, and no list.
	local asks = Ask.read_dock(sample("confirm_198")) :: Ask.Read
	assert(asks ~= nil, "no confirm in the dock")
	check("omp 19.8's confirm is a question of Yes and No",
		table.concat(Ask.dialog(asks).options, "|") == "Yes|No" and asks.question == "Probe confirm\nRun the probe step?", asks.question)
	ev = plan(asks, asked(asks, { pick = 1, label = "Yes" }))
	check("Yes sends its button's action", ev == "action dock/composer/dialog/0/actions/pick:0 pick:0", ev)
	ev = plan(asks, asked(asks, { pick = 2, label = "No" }))
	check("No sends its button's action", ev == "action dock/composer/dialog/0/actions/pick:1 pick:1", ev)

	-- The prompt for a pasted secret needs its field, so its one row is no answer.
	local secret = sample("select_198")
	local function find(node: any): any?
		if type(node.p) == "table" and node.p.role == "omp.overlay.hook-select" then
			return node
		end
		for _, kid in node.c or {} do
			local hit = find(kid)
			if hit ~= nil then
				return hit
			end
		end
		return nil
	end
	table.insert(find(secret.main).c, 2, { id = "field", k = "row", p = { role = "omp.hook-select.field" } })
	check("a selector with a field is not read", Ask.read_dock(secret) == nil)

	local function by_id(node: any, id: string): any?
		if node.id == id then
			return node
		end
		for _, kid in node.c or {} do
			local hit = by_id(kid, id)
			if hit ~= nil then
				return hit
			end
		end
		return nil
	end
	local DIALOG = "dock/composer/dialog/0"

	-- omp draws its subagent tray before the composer: with many subagents, a
	-- read of the whole dock ends inside the tray.
	for _, name in { "select_198", "confirm_198" } do
		local crowded = sample(name)
		local tray = by_id(crowded.main, "dock/3~1")
		tray.c = {}
		for i = 1, 60 do
			local kids = {}
			for k = 1, 14 do
				kids[k] = { id = `tray/{i}/{k}`, k = "text", p = { text = "x" } }
			end
			tray.c[i] = { id = `tray/{i}`, k = "col", c = kids }
		end
		check(name .. ": a full tray hides the selector from a dock read", Ask.read_dock(crowded) == nil)
		local function surface(opts: { [string]: any }): any
			local node = if opts.root == "dock" then crowded.main else by_id(crowded.main, opts.root)
			return if node ~= nil then { main = node, surface = crowded.surface } else nil
		end
		local read = Ask.read_pane(surface)
		check(name .. ": the pane's read finds it past the tray", read ~= nil and read.selector == "card" and read.sf == "s:1")
	end

	-- A read that left out some of the dialog may lack an option.
	for name, part in { select_198 = "/list", confirm_198 = "/actions" } do
		local cut = sample(name)
		local node = by_id(cut.main, DIALOG .. part)
		table.remove(node.c)
		node.more = 1
		check(name .. ": a cut dialog is not read", Ask.read_dock(cut) == nil)
	end

	-- `selectionMarker`: omp's mark is no part of the label, and a checked box
	-- is a picked option (spans of omp 19.8.12).
	local marked = sample("select_198")
	local rows = by_id(marked.main, DIALOG .. "/list").c
	for i, style in { "accent icon", "dim icon", "success icon" } do
		table.insert(rows[i].p.label, 1, { s = style, t = "\u{f192}" })
	end
	local marks = Ask.read_dock(marked) :: Ask.Read
	local shown = Ask.dialog(marks)
	check("a selector's marks are not in its labels", table.concat(shown.options, "|") == CFG, table.concat(shown.options, "|"))
	local on = (shown.live :: C.Live).picked
	check("only a checked box is picked", on[1] == false and on[2] == false and on[3] == true)
	ev = plan(marks, asked(marks, { pick = 3, label = "Deny" }))
	check("a marked option sends its row", ev == `select {DIALOG}/list {DIALOG}/list/2`, ev)
	do
		local AskKeys = require("../lib/ask_keys")
		local ui: any = {}
		AskKeys.focus(ui, { pane = 5 } :: any, shown, shown.live :: C.Live)
		rows[1].p.label = { { s = "success", t = "Allow " }, { t = "in this folder" } }
		local next_picker = assert(Ask.read_dock(marked))
		check("a styled word is not a checkbox", next_picker.items[1].label == "Allow in this folder" and not next_picker.items[1].picked)
		check("changed choices under the same heading release the keys and confirm the old answer",
			AskKeys.stale(ui, Ask.dialog(next_picker), false) and Ask.signature(next_picker) ~= Ask.signature(marks))
	end

	-- omp disables a button with the reason, a text.
	local off = sample("confirm_198")
	by_id(off.main, DIALOG .. "/actions/pick:1").p.disabled = "Not available"
	check("a disabled button is left out", table.concat(Ask.dialog(Ask.read_dock(off) :: Ask.Read).options, "|") == "Yes")

	-- omp's approval of a tool call (tests/samples/approvals.luau).
	local approvals = require("./samples/approvals")
	local APPROVAL = "dock/composer/approval/0"
	local function call_of(name: string): any
		return json.decode((approvals :: any)[name])
	end
	local function named(read: Ask.Read, payload: { [string]: any }): any
		local out = asked(read, payload)
		out.key = read.key
		return out
	end
	local bash = Ask.read_dock(call_of("bash")) :: Ask.Read
	assert(bash ~= nil, "no approval in the slot")
	local bash_dialog = Ask.dialog(bash)
	local bash_live = bash_dialog.live :: C.Live
	check("an approval asks about its tool", bash.question == "Allow bash?" and table.concat(bash_dialog.options, "|") == "Approve|Deny|Approve bash for this session", table.concat(bash_dialog.options, "|"))
	check("its text is the command as the pane shows it",
		bash_live.screen == 'print("one")\n  && ls -la /tmp ⇡ first 3 ‹| head -3›\n✎ print("two\\\\n") >a.txt', bash_live.screen)
	check("an approval has no tree and names itself", bash_dialog.tree == nil and bash_live.key ~= nil and bash_live.key == bash.key)
	ev = plan(bash, named(bash, { pick = 1, label = "Approve" }))
	check("Approve is its button's action", ev == `action {APPROVAL}/actions/approve approve`, ev)
	ev = plan(bash, named(bash, { pick = 2, label = "Deny" }))
	check("Deny is its button's action", ev == `action {APPROVAL}/actions/deny deny`, ev)
	ev = plan(bash, named(bash, { pick = 3, label = "Approve bash for this session" }))
	check("the session's choice is a row of the list", ev == `select {APPROVAL}/choices {APPROVAL}/choices/session`, ev)

	-- An answer for one call never goes to another call of the same tool.
	local script = Ask.read_dock(call_of("script")) :: Ask.Read
	assert(script ~= nil, "no approval of the script")
	check("two calls of a tool ask the same question", script.question == bash.question and script.key ~= bash.key)
	ev, why = plan(script, named(bash, { pick = 1, label = "Approve" }))
	check("an answer for another call refuses", ev == "nil" and why == "the question changed", tostring(why))
	ev, why = plan(bash, asked(bash, { pick = 1, label = "Approve" }))
	check("an approval that names no call refuses", ev == "nil" and why == "the question changed", tostring(why))
	check("each line of a script shows, a heredoc's too",
		string.find(script.text or "", "sudo -n true", 1, true) ~= nil and string.find(script.text or "", "hello $USER\n      two", 1, true) == nil
			and string.find(script.text or "", "hello $USER", 1, true) ~= nil and string.find(script.text or "", "printenv X", 1, true) ~= nil, script.text)

	-- omp shows a summary of a write until Show all.
	local write = Ask.read_dock(call_of("write")) :: Ask.Read
	assert(write ~= nil, "no approval of the write")
	local write_live = Ask.dialog(write).live :: C.Live
	check("a summary offers Show all, which is no answer",
		table.concat(Ask.dialog(write).options, "|") == "Approve|Deny|Show all|Approve write for this session" and write_live.steps ~= nil
			and (write_live.steps :: { boolean })[3] == true and (write_live.steps :: { boolean })[1] == false)
	ev = plan(write, named(write, { pick = 3, label = "Show all" }))
	check("Show all is its button's action", ev == `action {APPROVAL}/term/bar/expand expand`, ev)
	local all = Ask.read_dock(call_of("write_all")) :: Ask.Read
	check("Show all brings every line, under another key",
		all ~= nil and all.key ~= write.key and string.find(all.text or "", "line 40", 1, true) ~= nil and Ask.dialog(all).options[3] == "Show less")

	-- What the card cannot show, it does not approve.
	local long = call_of("write_all")
	by_id(long.main, APPROVAL .. "/term/details-scroll/details/5").p.spans = { { t = string.rep("x", C.LIMIT.approval) } }
	local too_long = Ask.read_dock(long) :: Ask.Read
	check("a call too long for the card offers no approval",
		table.concat(Ask.dialog(too_long).options, "|") == "Deny|Show less" and (Ask.dialog(too_long).live :: C.Live).notice ~= nil, table.concat(Ask.dialog(too_long).options, "|"))
	local part = call_of("write_all")
	by_id(part.main, APPROVAL .. "/term/details-scroll/details").more = 3
	check("a cut call is not read", Ask.read_dock(part) == nil)
	local odd = call_of("bash")
	by_id(odd.main, APPROVAL .. "/term/details-scroll/details/cmd/shell").p.presentation.rows[2].segments = nil
	check("a command with a part that cannot be read is not read", Ask.read_dock(odd) == nil)
	local new_part = call_of("write")
	table.insert(by_id(new_part.main, APPROVAL .. "/term/details-scroll/details").c, { id = "new", k = "diff", p = {} })
	check("a call with a part of an unknown kind is not read", Ask.read_dock(new_part) == nil)

	local TERM = APPROVAL .. "/term"
	for what, change in {
		["a part beside the call"] = function(tree)
			table.insert(by_id(tree.main, TERM).c, { id = "warn", k = "text", p = { text = "Safety check" } })
		end,
		["a part beside the choices"] = function(tree)
			table.insert(by_id(tree.main, APPROVAL).c, { id = "warn", k = "text", p = { text = "Safety check" } })
		end,
		["a third part of the command"] = function(tree)
			table.insert(by_id(tree.main, TERM .. "/details-scroll/details/cmd").c, { id = "cwd", k = "text", p = { text = "in /" } })
		end,
		["a part beside the buttons"] = function(tree)
			table.insert(by_id(tree.main, APPROVAL .. "/actions").c, { id = "warn", k = "text", p = { text = "Safety check" } })
		end,
		["a part beside the title"] = function(tree)
			table.insert(by_id(tree.main, TERM .. "/bar").c, { id = "warn", k = "text", p = { text = "Safety check" } })
		end,
		["a part beside the details"] = function(tree)
			table.insert(by_id(tree.main, TERM .. "/details-scroll").c, { id = "warn", k = "text", p = { text = "Safety check" } })
		end,
		["another prompt than $"] = function(tree)
			by_id(tree.main, TERM .. "/details-scroll/details/cmd/ps1").p.role = "omp.approval.host"
		end,
		["no body"] = function(tree)
			table.remove(by_id(tree.main, TERM).c, 2)
		end,
		["no details"] = function(tree)
			by_id(tree.main, TERM .. "/details-scroll/details").p.role = "omp.approval.body"
		end,
		["no Deny"] = function(tree)
			local kids = by_id(tree.main, APPROVAL .. "/actions").c
			for i, kid in kids do
				if kid.id == APPROVAL .. "/actions/deny" then
					table.remove(kids, i)
					break
				end
			end
		end,
		["a segment with no text"] = function(tree)
			by_id(tree.main, TERM .. "/details-scroll/details/cmd/shell").p.presentation.rows[1].segments[1].text = nil
		end,
	} do
		local tree = call_of("bash")
		change(tree)
		check("a call with " .. what .. " is not read", Ask.read_dock(tree) == nil)
	end
	local hidden = call_of("write")
	by_id(hidden.main, TERM .. "/details-scroll/details/0").p.spans = { { t = "Path: a\u{202E}txt.sh\u{200B}\27[2K é 日本" } }
	check("characters that hide or reorder text show as codes",
		(Ask.read_dock(hidden) :: Ask.Read).text == "Path: a‹U+202E›txt.sh‹U+200B›‹U+001B›[2K é 日本", (Ask.read_dock(hidden) :: Ask.Read).text)
	for _, code in { 0xAD, 0x3164, 0x180E, 0x206A, 0xFFF9, 0xE0041 } do
		check(string.format("U+%04X shows as its code", code), Ask.visible("a" .. utf8.char(code) .. "b") == string.format("a‹U+%04X›b", code))
	end
	local odd_label = call_of("bash")
	by_id(odd_label.main, APPROVAL .. "/choices/session").p.label = { { t = "Approve Directory: /tmp/\u{202E}x" } }
	check("an option's label shows them too", Ask.dialog(Ask.read_dock(odd_label) :: Ask.Read).options[3] == "Approve Directory: /tmp/‹U+202E›x")
	-- An inline script: its badge holds the source that the rows under it show.
	local inline = call_of("bash")
	local shell = by_id(inline.main, TERM .. "/details-scroll/details/cmd/shell").p.presentation
	local function row(depth, text, expanded): any
		return { depth = depth, effects = {}, segments = { { text = text, expanded = expanded } } }
	end
	shell.rows = { row(0, "python3 ↓", "'\nimport os\nprint(1)\n'"), row(1, "import os"), row(1, "print(1)"), row(0, "ls") }
	check("a source shown under its badge is not repeated", (Ask.read_dock(inline) :: Ask.Read).text == "python3 ↓\n  import os\n  print(1)\nls", (Ask.read_dock(inline) :: Ask.Read).text)
	shell.rows[3].segments[1].text = "print(2)"
	check("a source the rows do not show whole stays", string.find((Ask.read_dock(inline) :: Ask.Read).text or "", "import os ⏎ print(1)", 1, true) ~= nil)
	local wide = call_of("write")
	by_id(wide.main, TERM .. "/details-scroll/details/0").p.spans = { { t = string.rep("日", C.LIMIT.approval - 1) } }
	check("the limit counts characters", Ask.dialog(Ask.read_dock(wide) :: Ask.Read).options[1] == "Approve")
	local relabelled = call_of("bash")
	by_id(relabelled.main, APPROVAL .. "/choices/session").p.label = { { t = "Approve everything" } }
	local changed = assert(Ask.read_dock(relabelled))
	check("another label changes both the approval key and the receipt", changed.key ~= bash.key and Ask.signature(changed) ~= Ask.signature(bash))
	check("the slot's read takes a node for each line of a long call", Ask.SLOT_READ.nodes == 5000)

	-- "Remember across sessions" and its grants, and omp's notes, added to the
	-- bash call as omp 19.8.12 draws them with `--approval-mode always-ask-cached`.
	local granted = call_of("bash")
	by_id(granted.main, APPROVAL .. "/choices").c = {
		{ id = APPROVAL .. "/choices/remember", k = "item", p = { label = { { s = "accent icon", t = "\u{f14a}" }, { t = "Remember across sessions" } } } },
		{ id = APPROVAL .. "/choices/grant0", k = "item", p = { label = { { t = "Always Approve ls" } } } },
	}
	table.insert(by_id(granted.main, APPROVAL .. "/term").c, 2, { id = "notes", k = "text", p = { role = "omp.approval.notes", text = "# Origin: eval\n# Reason: writes a file" } })
	local grants = Ask.read_dock(granted) :: Ask.Read
	local grants_live = Ask.dialog(grants).live :: C.Live
	check("Remember is a toggle with its state, and no answer",
		Ask.dialog(grants).options[3] == "Remember across sessions" and grants_live.picked[3] == true and (grants_live.steps :: { boolean })[3] == true and (grants_live.steps :: { boolean })[4] == false)
	check("omp's notes lead the call", string.sub(grants.text or "", 1, 36) == "Origin: eval\nReason: writes a file\np", grants.text)
end

-- omp's console (tests/samples/consoles.luau): a bash call's program that
-- waits for typed input, shown in the layer or minimized into the dock.
do
	local consoles = require("./samples/consoles")
	local function sample(name: string): any
		return json.decode((consoles :: any)[name])
	end
	local COMMAND = "printf 'Line one of output\\nType overwrite to proceed: '; read x; echo \"got:$x\""

	local shown = Ask.read_layer(function(opts: { [string]: any }): any
		return if opts.root == "layer" then sample("shown") else nil
	end)
	assert(shown ~= nil, "no console in the layer")
	local dialog = Ask.dialog(shown)
	local live = dialog.live :: C.Live
	check("a shown console is a console step named by its command", live.step == "console" and dialog.question == "Console: " .. COMMAND, dialog.question)
	check("its screen is plain text without the blank rows, the prompt last",
		live.screen == "Line one of output\nType overwrite to proceed:", tostring(live.screen))
	check("the card draws its own rows, and a shown console has no job to show", dialog.tree == nil and #dialog.options == 0 and live.job == nil)
	check("a shown console offers no Show", Ask.console_show(shown, nil) == nil)
	check("an omp without the console's ref takes no input from the card", live.input == nil and Ask.console_input(shown, nil, "y\r") == nil)
	local taking_tree = sample("shown")
	local body = taking_tree.main.c[1].c[1]
	assert(body.id == "layer/0/0", "the console's col moved in the sample")
	body.p.ref = "console-3"
	local taking = Ask.read_layer(function(opts: { [string]: any }): any
		return if opts.root == "layer" then taking_tree else nil
	end) :: Ask.Read
	local input_ev = Ask.console_input(taking, "console-3", "y\r")
	check("a console with a ref takes input as an action on its col, for that console only",
		(Ask.dialog(taking).live :: C.Live).input == "console-3" and input_ev ~= nil and input_ev.id == "layer/0/0" and input_ev.act == "input=console-3" and input_ev.value == "y\r"
			and Ask.console_input(taking, "console-4", "y\r") == nil and Ask.console_input(taking, "console-3", "") == nil)

	local newer = Ask.read(sample("shown_19_8"))
	local newer_live = if newer ~= nil then Ask.dialog(newer).live :: C.Live else nil
	check("a console of omp 19.8.11 and later shows too", newer ~= nil and newer.question == "Console: printf 'Password: '; read -r -s x; echo LEN=${#x}"
		and newer_live ~= nil and newer_live.step == "console" and newer_live.screen == "Password:" and newer_live.input == nil,
		if newer_live ~= nil then tostring(newer_live.screen) else "no console")

	-- A finished program: no Force kill, so no question.
	local done = sample("shown")
	local footer = done.main.c[1].c[1].c[3]
	assert(footer.id == "layer/0/0/footer", "the footer moved in the sample")
	table.remove(done.main.c[1].c[1].c, 3)
	check("a console whose program finished asks nothing", Ask.read(done) == nil)

	-- A selector in the same layer comes first: a console never hides it,
	-- running or finished.
	local picker = json.decode(require("./samples/selectors").picker).main.c[1]
	local mixed = sample("shown")
	table.insert(mixed.main.c, picker)
	local mixed_read = Ask.read(mixed)
	check("a selector after a console in the layer is the question", mixed_read ~= nil and mixed_read.selector == "picker" and mixed_read.console == nil)
	table.insert(done.main.c, picker)
	local after_done = Ask.read(done)
	check("a finished console does not hide a selector", after_done ~= nil and after_done.selector == "picker")

	-- Minimized: a job row in the dock, found only when nothing else asks.
	local dock = sample("minimized")
	check("the dock's selector read does not take a minimized console", Ask.read_dock(dock) == nil)
	local hidden = Ask.read_minimized(dock)
	assert(hidden ~= nil, "no minimized console in the dock")
	local hidden_dialog = Ask.dialog(hidden)
	local hidden_live = hidden_dialog.live :: C.Live
	check("a minimized console names its command, its job and no screen",
		hidden_live.step == "console" and hidden_live.job == "console-3" and hidden_live.screen == nil
			and hidden_dialog.question == "Console: printf 'Step two\\nContinue? [y/N] '; read x; echo \"got:$x\"", hidden_dialog.question)
	local show_ev = Ask.console_show(hidden, "console-3")
	check("Show is the job row's own act, on that console only",
		show_ev ~= nil and show_ev.id == "dock/3~2/console:console-3" and show_ev.act == "console.show=console-3" and hidden.sf == "s:1"
			and Ask.console_show(hidden, "console-4") == nil and Ask.console_show(hidden, nil) == nil)
	-- omp cuts a long command in the row's text; its title holds it whole.
	local long = sample("minimized")
	local function rename(node: any)
		if type(node) ~= "table" then return end
		if type(node.p) == "table" and node.p.role == "omp.hud.job.name" then
			node.p.text, node.p.title = "make seed-for…", "make seed-force HOST=nas STACK=home-assistant"
		end
		for _, kid in node.c or {} do rename(kid) end
	end
	rename(long.main)
	local long_read = Ask.read_minimized(long)
	check("a minimized console's command is its title, whole", long_read ~= nil and long_read.question == "Console: make seed-force HOST=nas STACK=home-assistant", if long_read ~= nil then long_read.question else "nil")
	local other_job = sample("minimized")
	local function retarget(node: any)
		if type(node) ~= "table" then return end
		if type(node.p) == "table" and node.p.role == "omp.hud.job" then
			node.p.actions.click = "job.show=bg-1"
		end
		for _, kid in node.c or {} do retarget(kid) end
	end
	retarget(other_job.main)
	check("another background job is no console", Ask.read_minimized(other_job) == nil)

	-- The screen's text: escape codes, carriage returns and only the last rows.
	local rows: { string } = {}
	for i = 1, 20 do
		table.insert(rows, "\27[32mrow " .. i .. "\27[0m\r")
	end
	local text = Ask.screen_text(table.concat(rows, "\n") .. "\n\27]0;title\7\n\n")
	local kept = string.split(text, "\n")
	check("a screen keeps its last rows, without escape codes", #kept == C.LIMIT.console_lines and kept[1] == "row 9" and kept[#kept] == "row 20", text)
end

T.done()
