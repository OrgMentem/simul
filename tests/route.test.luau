--!nonstrict
-- Run with: luau tests/route.test.luau
local C = require("../lib/contracts")
local Keys = require("../lib/keys")
local Route = require("../lib/route")
local NewAgent = require("../lib/new_agent")
local TextEdit = require("../lib/textedit")
local sample = require("./samples/model")

local T = require("./helpers/check")
local check = T.check

local function act_of(command): string
	return if command == nil then "nil" else command.act
end

-- A view context for the sample list: `pane` selected in `lane`.
local function make(over)
	over = over or {}
	local ui = {
		view = over.view or "agents",
		lane = over.lane or "needs",
		cursor = over.cursor or { needs = 101 },
		drafts = over.drafts or {},
		sheet = over.sheet,
		page = over.page,
		editing = over.editing,
		open = over.open,
		open_in_projects = over.open_in_projects,
		answers = over.answers,
		checks = over.checks,
		ask_keys = over.ask_keys,
		return_touch = over.return_touch,
		gen = "g1",
		counter = 1,
	}
	return { list = over.list or sample.list, ui = ui, settings = { actions = C.default_actions() }, now = sample.now, stale = false }
end

local function draft(pane: number, text: string, state: string?)
	return {
		pane = pane,
		identity = { pane = pane, cwd = "/work", state = "idle", since = 1 },
		buf = { text = text, cursor = #text },
		state = state or "draft",
		at = 0,
	}
end

local function route(ctx, key)
	return Route.key(Route.state(ctx), key)
end

-- The desktop Auto default sends on Return or ⌘⏎.
do
	local ctx = make({ editing = 101, open = 101, drafts = { ["101"] = draft(101, "go ahead") } })
	local state = Route.state(ctx)
	check("⌘⏎ in the editor sends", act_of(Route.key(state, { name = "enter", meta = true })) == "send")
	check("Return in the desktop editor sends", act_of(Route.key(state, { name = "enter" })) == "send")

	local others = {
		{ name = "enter", shift = true }, { name = "enter", alt = true }, { name = "enter", ctrl = true },
		{ name = "tab" }, { name = "tab", shift = true }, { name = "escape" }, { name = "space", text = " " },
		{ name = "1", ctrl = true }, { name = "2", ctrl = true }, { name = "3", ctrl = true }, { name = "4", ctrl = true },
		{ name = "1", alt = true, text = "¡" }, { name = "4", text = "¢" },
		{ name = "a", text = "a" }, { name = "x", text = "X", shift = true }, { name = "left" }, { name = "backspace" },
		{ name = "a", meta = true }, { name = "x", meta = true }, { name = "z", meta = true }, { name = "paste", text = "pasted" },
		{ name = "j", meta = true, alt = true }, { name = "enter", meta = true, alt = true }, { name = "enter", meta = true, ctrl = true },
	}
	local sent = {}
	for _, key in others do
		if act_of(Route.key(state, key)) == "send" then
			table.insert(sent, (key.name or "?") .. (if key.meta then "+meta" else "") .. (if key.alt then "+alt" else ""))
		end
	end
	check("no other key in the editor sends", #sent == 0, table.concat(sent, ", "))
	check("esc leaves the editor", act_of(Route.key(state, { name = "escape" })) == "leave-editor")
	check("⇥ in the editor goes to the editor", act_of(Route.key(state, { name = "tab" })) == "edit")
	check("⌃n in the editor goes to the editor", act_of(Route.key(state, { name = "2", ctrl = true })) == "edit")
	check("a letter types", act_of(Route.key(state, { name = "x", text = "x" })) == "edit")
	check("the editor takes a question mark as draft text", act_of(Route.key(state, { name = "?", text = "?" })) == "edit")

	local empty = make({ editing = 101, open = 101, drafts = { ["101"] = draft(101, "   ") } })
	check("⌘⏎ on a blank draft sends nothing", act_of(route(empty, { name = "enter", meta = true })) ~= "send")
	local flying = make({ editing = 101, open = 101, drafts = { ["101"] = draft(101, "hi", "confirming") } })
	-- roster.luau do_send says that it waits, and sends nothing.
	check("⌘⏎ while a send is on its way is told so", act_of(route(flying, { name = "enter", meta = true })) == "send")
	check("an unowned chord in the editor goes back to Tern", route(ctx, { name = "j", meta = true, alt = true }) == nil)
	check("⌘c in the editor goes back to Tern", route(ctx, { name = "c", meta = true }) == nil)
end

for _, mode in { "auto", "send", "newline" } do
	for _, touch in { false, true } do
		local ctx = make({ editing = 101, open = 101, drafts = { ["101"] = draft(101, "hello") } })
		ctx.settings.return_key, ctx.ui.return_touch = mode, touch
		for _, chord in { {}, { shift = true }, { meta = true } } do
			local key = table.clone(chord)
			key.name = "enter"
			local sends = chord.meta or (not chord.shift and (mode == "send" or (mode == "auto" and not touch)))
			check("reply route matrix " .. mode .. "/" .. tostring(touch), act_of(route(ctx, key)) == (if sends then "send" else "edit"))
			ctx.ui.choosing = 101
			local state = Route.state(ctx)
			state.choosing = true
			check("working send choice matrix", act_of(Route.key(state, key)) == (if sends then "send-mode" else "edit"))
			ctx.ui.choosing = nil
			state.sheet, state.field, state.new_step = "new", "prompt", 2
			check("new prompt matrix", act_of(Route.key(state, key)) == (if sends then "sheet-confirm" else "field-key"))
		end
	end
end

-- Outside the editor no key sends -----------------------------------------------------
do
	local ctx = make({ open = 101, drafts = { ["101"] = draft(101, "hi there") } })
	local sent = false
	for _, key in { { name = "enter" }, { name = "enter", meta = true }, { name = "tab" }, { name = "1", ctrl = true }, { name = "s", text = "s" } } do
		if act_of(route(ctx, key)) == "send" then
			sent = true
		end
	end
	check("only the editor makes a send command", not sent)
end

-- The view keys -----------------------------------------------------------------------
do
	local ctx = make()
	check("j and ↓ step to the next card", act_of(route(ctx, { name = "j", text = "j" })) == "step-card" and act_of(route(ctx, { name = "down" })) == "step-card")
	check("k and ↑ step to the previous card", route(ctx, { name = "k", text = "k" }).n == -1 and route(ctx, { name = "up" }).n == -1)
	check("l and → step to the next lane", route(ctx, { name = "l", text = "l" }).act == "step-lane" and route(ctx, { name = "right" }).n == 1)
	check("h and ← step to the previous lane", route(ctx, { name = "h", text = "h" }).n == -1 and route(ctx, { name = "left" }).n == -1)
	check("⏎ jumps", act_of(route(ctx, { name = "enter" })) == "jump")
	check("1 and 2 switch the view", act_of(route(ctx, { name = "1", text = "1" })) == "view-agents" and act_of(route(ctx, { name = "2", text = "2" })) == "view-projects")
	check(", and ? open the sheets", act_of(route(ctx, { name = ",", text = "," })) == "sheet-settings" and act_of(route(ctx, { name = "/", text = "?", shift = true })) == "sheet-keys")
	check("n opens a new agent", act_of(route(ctx, { name = "n", text = "n" })) == "sheet-new")

	local nothing = make({ cursor = {} })
	check("⏎ with no card selected is not the block's", route(nothing, { name = "enter" }) == nil)
	check("j still moves with no card selected", act_of(route(nothing, { name = "j", text = "j" })) == "step-card")
end

-- Card scrolling does not take editor, search or sheet keys.
do
	local ctx = make({ open = 101 })
	local cases = {
		{ { name = "up", alt = true }, "page-up", 1 },
		{ { name = "down", alt = true }, "page-down", 1 },
		{ { name = "y", ctrl = true }, "line-up", 1 },
		{ { name = "e", ctrl = true }, "line-down", 1 },
		{ { name = "u", ctrl = true }, "line-up", 6 },
		{ { name = "d", ctrl = true }, "line-down", 6 },
		{ { name = "b", ctrl = true }, "page-up", 1 },
		{ { name = "f", ctrl = true }, "page-down", 1 },
	}
	for _, case in cases do
		local command = route(ctx, case[1])
		check("card scroll " .. case[1].name, command ~= nil and command.act == "scroll-card"
			and command.value == case[2] and (command.n or 1) == case[3])
	end
	check("a closed card does not scroll", route(make(), { name = "down", alt = true }) == nil)
	local editing = make({ open = 101, editing = 101, drafts = { ["101"] = draft(101, "draft") } })
	check("the reply field keeps its control keys", act_of(route(editing, { name = "d", ctrl = true })) == "edit")
	check("the reply field keeps its option arrows", act_of(route(editing, { name = "down", alt = true })) == "edit")
	local sheet = make({ open = 101, sheet = { kind = "keys", sel = 1 } })
	check("a sheet keeps priority over card scrolling", act_of(route(sheet, { name = "down", alt = true })) ~= "scroll-card")
	local searching = make({ open = 101 })
	searching.ui.search_open = true
	check("search keeps priority over card scrolling", act_of(route(searching, { name = "down", alt = true })) ~= "scroll-card")
	local up, down = route(ctx, { name = "up", alt = true, shift = true }), route(ctx, { name = "down", alt = true, shift = true })
	check("with shift the arrows go from turn to turn of yours", up ~= nil and up.act == "hist-step" and up.n == -1 and down ~= nil and down.act == "hist-step" and down.n == 1)
	check("on the open card alone", route(make(), { name = "up", alt = true, shift = true }) == nil
		and act_of(route(editing, { name = "up", alt = true, shift = true })) ~= "hist-step" and act_of(route(sheet, { name = "up", alt = true, shift = true })) ~= "hist-step")
	check("modified chords do not scroll", route(ctx, { name = "down", alt = true, ctrl = true }) == nil
		and route(ctx, { name = "d", ctrl = true, meta = true }) == nil)
	local projects = make({ view = "projects", cursor = { projects = 101 }, open = 101, open_in_projects = true })
	check("a card open in projects scrolls", act_of(route(projects, { name = "down", alt = true })) == "scroll-card")
	projects.ui.open_in_projects = nil
	check("a card open only in agents does not scroll in projects", route(projects, { name = "down", alt = true }) == nil)
end

-- ⇥ replies only when the selected agent can take a reply -----------------------------
do
	check("⇥ replies to an idle agent", act_of(route(make({ cursor = { needs = 101 } }), { name = "tab" })) == "reply")
	check("⇥ is not the block's for a waiting agent", route(make({ cursor = { needs = 102 } }), { name = "tab" }) == nil)
	check("⇥ replies to a working agent", act_of(route(make({ lane = "working", cursor = { working = 105 } }), { name = "tab" })) == "reply")
	check("⇥ is not the block's for a parked agent", route(make({ lane = "idle", cursor = { idle = 110 } }), { name = "tab" }) == nil)
	check("⌃1 sends a quick reply to an idle agent", route(make(), { name = "1", ctrl = true }).act == "quick" and route(make(), { name = "3", ctrl = true }).n == 3)
	check("⌃1 on a working agent goes back to Tern", route(make({ lane = "working", cursor = { working = 105 } }), { name = "1", ctrl = true }) == nil)
	check("⌃1 in the projects view with no open card goes back to Tern", route(make({ view = "projects", cursor = { projects = 101 } }), { name = "1", ctrl = true }) == nil)
	check("⌃1 sends a quick reply on a card open in place in the projects view", act_of(route(make({ view = "projects", cursor = { projects = 101 }, open = 101, open_in_projects = true }), { name = "1", ctrl = true })) == "quick")
	check("⌃1 in the projects view goes back to Tern when the agents view opened the card", route(make({ view = "projects", cursor = { projects = 101 }, open = 101 }), { name = "1", ctrl = true }) == nil)
	check("⌃5 is not a quick reply", route(make(), { name = "5", ctrl = true }) == nil)
	check("⌥1 goes back to Tern, whose tabs take it", route(make(), { name = "1", alt = true }) == nil and route(make(), { name = "1", alt = true, text = "¡" }) == nil)
end

-- A dialog read from the selected agent's pane: ⌃1..⌃8 answer, ⌥⏎ sends, ⇥ your own ---
do
	local function copy(value)
		if type(value) ~= "table" then
			return value
		end
		local out = {}
		for k, v in value do
			out[k] = copy(v)
		end
		return out
	end
	local function with_live(live)
		local list = copy(sample.list)
		for _, agent in list.agents do
			if agent.pane == 102 then
				agent.dialog = { question = "Push tag v2.4.0 to origin?", options = { "Push it now", "Not yet" }, live = live }
			end
		end
		return list
	end
	local single = with_live({ step = "question", multi = false, picked = { false, false }, other = true })
	local multi = with_live({ step = "question", multi = true, picked = { false, false }, other = true, submit = "Next" })
	local review = with_live({ step = "review", multi = false, picked = {}, other = false, submit = "Submit" })
	local hidden = with_live({ step = "hidden", multi = false, picked = {}, other = false })
	local custom = with_live({ step = "custom", multi = false, picked = {}, other = false, text = "" })
	local on = { cursor = { needs = 102 } }
	local function at(list, extra)
		local over = { list = list, cursor = { needs = 102 } }
		for k, v in extra or {} do
			over[k] = v
		end
		return make(over)
	end
	local two = route(at(single), { name = "2", ctrl = true })
	check("⌃2 answers a dialog's second option", act_of(two) == "answer" and two.n == 2)
	local eight = route(at(single), { name = "8", ctrl = true })
	check("⌃8 answers the eighth option", act_of(eight) == "answer" and eight.n == 8)
	check("⌃9 is no option", route(at(single), { name = "9", ctrl = true }) == nil)
	check("⌥2 is not a dialog answer", route(at(single), { name = "2", alt = true }) == nil)
	check("a transcript's dialog takes no ⌃ answer", route(make(on), { name = "1", ctrl = true }) == nil)
	check("⌃1 checks on a multi-select question too", act_of(route(at(multi), { name = "1", ctrl = true })) == "answer")
	check("⌥⏎ sends the checks", act_of(route(at(multi), { name = "enter", alt = true })) == "answer-go")
	check("⌥⏎ submits the review", act_of(route(at(review), { name = "enter", alt = true })) == "answer-go")
	check("⌥⏎ shows a hidden question", act_of(route(at(hidden), { name = "enter", alt = true })) == "answer-go")
	check("⌥⏎ on a single-select question goes back to Tern", route(at(single), { name = "enter", alt = true }) == nil)
	check("⇥ gives a dialog its keys; with omp's field open, your own answer", act_of(route(at(single), { name = "tab" })) == "dialog-focus" and act_of(route(at(review), { name = "tab" })) == "dialog-focus" and act_of(route(at(custom), { name = "tab" })) == "answer-other")
	-- The dialog keys (lib/ask_keys.luau), as omp's own dialog takes them.
	local held = { pane = 102, question = "Push tag v2.4.0 to origin?", at = 1 }
	local asking = at(single, { open = 102, ask_keys = held })
	local function ask(ctx, key)
		local command = route(ctx, key)
		return act_of(command) .. (if command ~= nil and command.n ~= nil then ":" .. command.n else "")
	end
	check("j k ↑ ↓ move the cursor", ask(asking, { name = "j", text = "j" }) == "dialog-move:1" and ask(asking, { name = "up" }) == "dialog-move:-1")
	local tabbed = at(with_live({ step = "question", multi = false, picked = { false, false }, other = true, at = 1, of = 2 }), { open = 102, ask_keys = held })
	check("h l ← → ⇥ ⇧⇥ go to the previous or next question", ask(tabbed, { name = "l", text = "l" }) == "dialog-tab:1" and ask(tabbed, { name = "left" }) == "dialog-tab:-1"
		and ask(tabbed, { name = "tab" }) == "dialog-tab:1" and ask(tabbed, { name = "tab", shift = true }) == "dialog-tab:-1")
	check("a question alone has no other question to go to", ask(asking, { name = "l", text = "l" }) == "none" and ask(asking, { name = "tab" }) == "none")
	check("space picks", ask(asking, { name = "space", text = " " }) == "dialog-pick")
	check("⏎ sends where the Return key sends", ask(asking, { name = "enter" }) == "dialog-send" and ask(asking, { name = "enter", meta = true }) == "dialog-send")
	local touch = at(single, { open = 102, ask_keys = held, return_touch = true })
	check("on a touch pane ⏎ picks and ⌘⏎ sends (Return key auto)", ask(touch, { name = "enter" }) == "dialog-pick" and ask(touch, { name = "enter", meta = true }) == "dialog-send")
	check("esc gives the keys back", ask(asking, { name = "escape" }) == "dialog-leave")
	check("⌃n still answers while the dialog has the keys", ask(asking, { name = "2", ctrl = true }) == "answer:2")
	check("n opens a note, not the new-agent sheet", ask(asking, { name = "n", text = "n" }) == "dialog-note")
	check("other letters do nothing; digits stay the view's", ask(asking, { name = "x", text = "x" }) == "none" and ask(asking, { name = "2", text = "2" }) == "view-projects")
	check("a card that is not open takes no dialog keys", ask(at(single, { ask_keys = held }), { name = "j", text = "j" }) == "step-card:1")
	local asking_rows = {}
	for _, row in Route.rows(Route.state(asking)) do
		asking_rows[row.label] = true
	end
	check("the dock lists the dialog keys, not the lanes'", asking_rows["Send the answer"] == true and asking_rows["Option (also ↑ ↓)"] == true and asking_rows["Card (also ↑ ↓)"] == nil)
	local TABS, OPTION, NOTE, BUTTON = "Previous or next question (also ← → ⇧⇥ ⇥)", "Option (also ↑ ↓)", "A note on the option", "Press the button"
	local function named(ctx)
		local out = {}
		for _, row in Route.rows(Route.state(ctx)) do out[row.label] = true end
		return out
	end
	check("the dock names the question keys only where there is another question", asking_rows[TABS] == nil and named(tabbed)[TABS] == true)
	local reviewing, unseen = at(review, { open = 102, ask_keys = held }), at(hidden, { open = 102, ask_keys = held })
	check("the review names its button and its questions, no option", named(reviewing)[BUTTON] == true and named(reviewing)[TABS] == true
		and named(reviewing)[OPTION] == nil and named(reviewing)[NOTE] == nil and asking_rows[BUTTON] == nil)
	check("a hidden question names its button alone", named(unseen)[BUTTON] == true and named(unseen)[TABS] == nil and named(unseen)[OPTION] == nil)
	check("space presses the review's button and a hidden question's", ask(reviewing, { name = "space", text = " " }) == "dialog-pick" and ask(unseen, { name = "space", text = " " }) == "dialog-pick")
	check("j and n do nothing on the review", ask(reviewing, { name = "j", text = "j" }) == "none" and ask(reviewing, { name = "n", text = "n" }) == "none")
	check("⌃ answers stop while an answer is on its way", route(at(single, { answers = { ["102"] = { id = "x", question = "Push tag v2.4.0 to origin?", step = "question", pick = 1, done = false, at = 0 } } }), { name = "2", ctrl = true }) == nil)
	-- omp's swipe deck: ⇥ gives it the dialog keys, then ← ↑ → ⌫ as omp's own deck, ⏎ at the tally.
	local deck = with_live({ step = "question", multi = false, picked = { false, false, false }, other = false, deck = { at = 2, of = 3, done = false } })
	local tally = with_live({ step = "review", multi = false, picked = {}, other = false, deck = { at = 4, of = 3, done = true } })
	local function verdict(ctx, key)
		local command = route(ctx, key)
		return act_of(command) .. (if command ~= nil and command.value ~= nil then ":" .. command.value else "")
	end
	local open_only = at(deck, { open = 102 })
	check("an open deck card keeps the lane and card keys until ⇥", verdict(open_only, { name = "right" }) == "step-lane" and verdict(open_only, { name = "up" }) == "step-card"
		and verdict(open_only, { name = "backspace" }) == "nil" and verdict(open_only, { name = "tab" }) == "dialog-focus")
	local open_deck = at(deck, { open = 102, ask_keys = held })
	check("← → ↑ decide the deck's card on top", verdict(open_deck, { name = "left" }) == "deck:no" and verdict(open_deck, { name = "right" }) == "deck:yes" and verdict(open_deck, { name = "up" }) == "deck:skip")
	check("⌫ undoes the last card, ⇧⌫ starts over", verdict(open_deck, { name = "backspace" }) == "deck:undo" and verdict(open_deck, { name = "backspace", shift = true }) == "deck:restart")
	check("esc gives a deck's keys back", verdict(open_deck, { name = "escape" }) == "dialog-leave")
	check("⌥← is not a verdict", route(open_deck, { name = "left", alt = true }) == nil)
	local sending = at(deck, { open = 102, ask_keys = held, answers = { ["102"] = { id = "x", question = "Push tag v2.4.0 to origin?", step = "question", done = false, at = 0 } } })
	check("an answer on its way keeps the arrows on the deck", verdict(sending, { name = "right" }) == "deck:yes")
	local open_tally = at(tally, { open = 102, ask_keys = held })
	check("at the tally ⏎ sends, ⌫ undoes and ⇧⌫ starts over", verdict(open_tally, { name = "enter" }) == "dialog-send" and verdict(open_tally, { name = "backspace" }) == "deck:undo"
		and verdict(open_tally, { name = "backspace", shift = true }) == "deck:restart")
	check("at the tally the arrows decide nothing", verdict(open_tally, { name = "right" }) == "none" and verdict(open_tally, { name = "up" }) == "none")
	local function labels(ctx)
		local out = {}
		for _, row in Route.rows(Route.state(ctx)) do
			out[row.label] = true
		end
		return out
	end
	local deck_rows = labels(open_deck)
	check("the dock names the deck's keys, not the cursor's", deck_rows["No, skip or yes on the deck's card"] == true and deck_rows["Undo the last card"] == true
		and deck_rows["Leave the options"] == true and deck_rows["Option (also ↑ ↓)"] == nil and deck_rows["Send the answer"] == nil)
	local tally_rows = labels(open_tally)
	check("at the tally the dock names ⏎ as the send", tally_rows["Send the answer"] == true and tally_rows["No, skip or yes on the deck's card"] == nil)
	check("without ⇥ the dock offers the keys, not the arrows", labels(open_only)["Answer with the keys"] == true and labels(open_only)["No, skip or yes on the deck's card"] == nil)
	local on_card = labels(at(deck, { sheet = { kind = "rewind", pane = 102, card = true } }))
	local on_page = labels(at(deck, { sheet = { kind = "rewind", pane = 102 } }))
	check("p is Every step on the card's rewind, and the view switch on omp's page", on_card["Every step"] == true and on_card["Prompts, or every step"] == nil
		and on_page["Prompts, or every step"] == true and on_page["Every step"] == nil)
	-- The field for your own answer is an editor without quick replies.
	local typing = at(custom, { editing = 102, open = 102 })
	typing.ui.drafts["102"] = draft(102, "a reply")
	local Field = require("../lib/field")
	for _, a in typing.list.agents do
		if a.pane == 102 then Field.of(typing.ui, a, 1000).buf.text = "mine" end
	end
	local state = Route.state(typing)
	check("your own answer's field takes the keys", state.editing and state.answer_line and act_of(Route.key(state, { name = "enter", meta = true })) == "send")
	check("esc in omp's open field closes it, back to the options", act_of(Route.key(state, { name = "escape" })) == "answer-back")
	check("esc in a reply still only leaves the editor", act_of(route(make({ cursor = { needs = 101 }, open = 101, editing = 101, drafts = { ["101"] = draft(101, "hi") } }), { name = "escape" })) == "leave-editor")
	local waiting = at(single, { editing = 102, open = 102, drafts = { ["102"] = draft(102, "half") },
		answers = { ["102"] = { id = "x", question = "Push tag v2.4.0 to origin?", step = "question", pick = "note", note = 1, done = false, at = 0 } } })
	check("esc while the note is on its way to omp closes it too", act_of(route(waiting, { name = "escape" })) == "answer-back")
	local acts = {}
	for _, row in Route.rows(state) do
		acts[row.label] = true
	end
	check("its dock lists no quick replies", acts["Send a quick reply; the draft stays"] == nil and acts["Send"] == true)
	local dock = {}
	for _, row in Route.rows(Route.state(at(single))) do
		dock[row.label] = true
	end
	check("a dialog card's dock lists its keys", dock["Answer with that option"] == true and dock["Answer with the keys"] == true and dock["Send the answers"] == nil)
end

-- x, b, i, X, r, n and esc follow `when` ---------------------------------------------------
do
	local needs = make({ cursor = { needs = 101 }, open = 101 })
	local working = make({ lane = "working", cursor = { working = 105 } })
	local open_working = make({ lane = "working", cursor = { working = 105 }, open = 105 })
	check("brackets no longer change a working card", route(open_working, { name = "[", text = "[" }) == nil and route(open_working, { name = "]", text = "]" }) == nil)
	local parked = make({ lane = "idle", cursor = { idle = 110 } })
	local idle = make({ lane = "idle", cursor = { idle = 109 } })
	local x = { name = "x", text = "x" }
	check("x closes a needs-you card, as its header's x does", act_of(route(needs, x)) == "sheet-close")
	check("d marks a needs-you card done", act_of(route(needs, { name = "d", text = "d" })) == "dismiss")
	check("d does nothing on a working card", route(working, { name = "d", text = "d" }) == nil)
	check("x on a working card opens the close sheet (a working agent asks first)", act_of(route(working, x)) == "sheet-close")
	local b = { name = "b", text = "b" }
	check("b brings a parked agent back", act_of(route(parked, b)) == "unpark")
	check("b does nothing on an idle agent", route(idle, b) == nil)
	local i = { name = "i", text = "i" }
	check("i interrupts a working agent at once", act_of(route(working, i)) == "interrupt")
	check("i does nothing on an idle agent", route(idle, i) == nil)
	local upper = { name = "x", text = "X", shift = true }
	check("x closes the selected agent in every lane (0.97.0)", act_of(route(working, x)) == "sheet-close" and act_of(route(parked, x)) == "sheet-close" and act_of(route(idle, x)) == "sheet-close")
	check("x with nothing selected is not the block's", route(make({ cursor = {} }), x) == nil)
	check("shift+x is no key of the block's", route(working, upper) == nil)
	local u = { name = "u", text = "u" }
	local holding = make({ cursor = {} })
	holding.held = { [101] = { title = "t", gen = 1 } }
	check("a hidden card alone offers no undo", route(holding, u) == nil)
	holding.undo = { pane = 101, title = "t", gen = 1, count = 1, age = 0, dial = { age = 0 } }
	check("u takes a held close back while one waits", act_of(route(holding, u)) == "close-undo")
	check("u is not the block's with no held close", route(make({ cursor = {} }), u) == nil)
	local r = { name = "r", text = "r" }
	check("r reviews the restart while an agent runs an older omp", act_of(route(needs, r)) == "sheet-restart")
	local older = make({ lane = "idle", cursor = { idle = 108 } })
	check("r on the card of an idle agent on an older omp restarts it at once", act_of(route(older, r)) == "restart")
	local current = table.clone(sample.list)
	current.facts = table.clone(sample.list.facts)
	current.facts.outdated = 0
	check("r does nothing when every agent is current", route(make({ list = current }), r) == nil)
	check("esc closes an open card", act_of(route(needs, { name = "escape" })) == "close-card")
	check("esc with no card open is not the block's", route(make({ cursor = { needs = 101 } }), { name = "escape" }) == nil)
	check("n opens a new agent anywhere", act_of(route(parked, { name = "n", text = "n" })) == "sheet-new")
end

-- The projects view has its own keys -------------------------------------------------------
do
	local ctx = make({ view = "projects", cursor = { projects = 101 } })
	check("j and k move in the projects view", act_of(route(ctx, { name = "j", text = "j" })) == "step-card" and act_of(route(ctx, { name = "k", text = "k" })) == "step-card")
	check("⏎ jumps in the projects view", act_of(route(ctx, { name = "enter" })) == "jump")
	check("n is the plus of the cursor's project card in the projects view", act_of(route(ctx, { name = "n", text = "n" })) == "new-here")
	check("n still opens the new-agent sheet in the agents view", act_of(route(make(), { name = "n", text = "n" })) == "sheet-new")
	check("the lane keys are not the projects view's", route(ctx, { name = "h", text = "h" }) == nil and route(ctx, { name = "l", text = "l" }) == nil)
	check("the card keys wait for a card open in place", route(ctx, { name = "d", text = "d" }) == nil and route(ctx, { name = "tab" }) == nil and route(ctx, { name = "escape" }) == nil)
	-- A card open in place (0.20.0): its verbs work as in the agents view, and esc closes it.
	local strip = make({ view = "projects", cursor = { projects = 101 }, open = 101, open_in_projects = true })
	check("on a card open in place ⇥ replies, d marks it done and esc closes it", act_of(route(strip, { name = "tab" })) == "reply" and act_of(route(strip, { name = "d", text = "d" })) == "dismiss" and act_of(route(strip, { name = "escape" })) == "close-card")
	check("on a card open in place ⏎ jumps and j and k still step", act_of(route(strip, { name = "enter" })) == "jump" and act_of(route(strip, { name = "j", text = "j" })) == "step-card")
	check("the lane keys stay the agents view's", route(strip, { name = "h", text = "h" }) == nil and route(strip, { name = "right" }) == nil)
	local working = make({ view = "projects", cursor = { projects = 105 }, open = 105, open_in_projects = true })
	check("on a working card open in place i interrupts and x closes the agent", act_of(route(working, { name = "i", text = "i" })) == "interrupt" and act_of(route(working, { name = "x", text = "x" })) == "sheet-close")
	check("g opens the selected agent's folder in the git block", act_of(route(working, { name = "g", text = "g" })) == "git-agent" and act_of(route(make({ cursor = { needs = 101 } }), { name = "g", text = "g" })) == "git-agent")
	check("g needs a selected card", route(make({ view = "projects", cursor = {} }), { name = "g", text = "g" }) == nil)
	local from_agents = make({ view = "projects", cursor = { projects = 101 }, open = 101 })
	check("a card the agents view opened is not open in the projects view", Route.state(from_agents).open == false and route(from_agents, { name = "escape" }) == nil)
	check("the same card is open in the agents view", Route.state(make({ cursor = { needs = 101 }, open = 101 })).open == true)
	-- The dock lists the card's verbs and `esc close the card` in the projects view.
	local acts = {}
	for _, row in Route.rows(Route.state(strip)) do
		acts[row.act or row.label] = true
	end
	check("the projects view's rows hold the open card's keys and no lane keys", acts["reply"] and acts["close-card"] and acts["dismiss"] and not acts["lane (also ← →)"])
end

-- Past sessions in the projects view (0.22): ⏎ on a past line resumes it, o shows
-- the older ones of the cursor's card ------------------------------------------------------------
do
	local PAST = {
		["/work/ledger-app"] = {
			{ file = "/s/l3.jsonl", title = "three", at = 3 },
			{ file = "/s/l2.jsonl", title = "two", at = 2 },
		},
		["/work/papyrus"] = { { file = "/s/p1.jsonl", title = "one", at = 1 } },
	}
	local function past(over)
		local ctx = make(over)
		ctx.past = PAST
		ctx.ui.cursor_file = over.cursor_file
		return ctx
	end
	local on_line = past({ view = "projects", cursor = {}, cursor_file = "/s/l3.jsonl" })
	check("⏎ on a past session's line resumes it", act_of(route(on_line, { name = "enter" })) == "resume")
	check("the cursor's card is the past line's", Route.cursor_cwd(on_line) == "/work/ledger-app")
	check("o opens the session explorer of the cursor's card", act_of(route(on_line, { name = "o", text = "o" })) == "older")
	local on_agent = past({ view = "projects", cursor = { projects = 101 } })
	check(
		"on an agent's line ⏎ still jumps, and o is for its card",
		act_of(route(on_agent, { name = "enter" })) == "jump" and Route.cursor_cwd(on_agent) == "/work/ledger-app" and act_of(route(on_agent, { name = "o", text = "o" })) == "older"
	)
	local single = past({ view = "projects", cursor = {}, cursor_file = "/s/p1.jsonl" })
	check("a card with one past session has no older ones: o is not the block's", route(single, { name = "o", text = "o" }) == nil and act_of(route(single, { name = "enter" })) == "resume")
	local gone = past({ view = "projects", cursor = {}, cursor_file = "/s/claimed.jsonl" })
	check("a cursor on a line no longer shown: ⏎ does nothing", route(gone, { name = "enter" }) == nil and Route.cursor_cwd(gone) == nil)
	check("o is the projects view's only", route(past({ cursor = { needs = 101 } }), { name = "o", text = "o" }) == nil)
	check("e opens Edit spheres in the projects view only", act_of(route(on_line, { name = "e", text = "e" })) == "sph:open"
		and route(past({ cursor = { needs = 101 } }), { name = "e", text = "e" }) == nil)
	local rows = {}
	for _, row in Route.rows(Route.state(on_line)) do
		rows[row.act or row.label] = true
	end
	check("dock: on a past line ⏎ resumes and o is listed, no jump", rows["resume"] == true and rows["older"] == true and rows["jump"] == nil)
	-- The session explorer (a sheet): j k ↑ ↓ move, ⏎ resumes, esc closes, and
	-- no other plain key reaches the view under it.
	local explorer = past({ view = "projects", cursor = {}, cursor_file = "/s/l3.jsonl", sheet = Route.sheet("sessions") })
	local function cmd(key)
		return route(explorer, key) or {}
	end
	check(
		"explorer: j and ↓ move down, k and ↑ move up",
		cmd({ name = "j", text = "j" }).act == "sheet-move" and cmd({ name = "j", text = "j" }).n == 1 and cmd({ name = "down" }).n == 1
			and cmd({ name = "k", text = "k" }).n == -1 and cmd({ name = "up" }).n == -1
	)
	check("explorer: ⏎ resumes the selected session, esc closes the sheet", act_of(route(explorer, { name = "enter" })) == "sheet-change" and act_of(route(explorer, { name = "escape" })) == "sheet-cancel")
	check("explorer: o, x and ⇥ do nothing under it", act_of(route(explorer, { name = "o", text = "o" })) == "none" and act_of(route(explorer, { name = "x", text = "x" })) == "none" and act_of(route(explorer, { name = "tab" })) == "none")
	local sheet_rows = {}
	for _, row in Route.rows(Route.state(explorer)) do
		sheet_rows[row.label] = true
	end
	check("explorer: the dock lists its own keys only", sheet_rows["Resume it"] == true and sheet_rows["Close"] == true and sheet_rows["Session (also ↑ ↓)"] == true and sheet_rows["Resume the session"] == nil)
end


-- A tap in the projects view ------------------------------------------------------------------------
do
	local none = make({ view = "projects", cursor = { projects = 101 } })
	check("a tap on an agent with no open card opens it", Route.tap(none.ui, 101, nil) == "open" and Route.tap(none.ui, 105, nil) == "open")
	local open = make({ view = "projects", cursor = { projects = 101 }, open = 101, open_in_projects = true })
	check("a tap on the open card's text stays put, a tap on another agent opens it", Route.tap(open.ui, 101, nil) == "stay" and Route.tap(open.ui, 105, nil) == "open")
	check("with the reply field focused the first tap only leaves it", Route.tap(open.ui, 101, 101) == "leave" and Route.tap(open.ui, 105, 101) == "open")
	local agents_opened = make({ view = "projects", cursor = { projects = 101 }, open = 101 })
	check("a card the agents view opened is not jumped from in the projects view", Route.tap(agents_opened.ui, 101, nil) == "open")
	check("in the agents view a tap on the open card's text stays put", Route.tap(make({ cursor = { needs = 101 }, open = 101 }).ui, 101, nil) == "stay")
	check("a row's act counts as the second tap", Route.second_tap({ pane = 105, at = 1000 }, "card", "105:box", 1200) == 105 and Route.second_tap({ pane = 105, at = 1000 }, "card", "105:box", 1500) == nil)
end

-- A tap on the open card's header closes it (user, 2026-11-02) ----------------------------------
do
	local agents = make({ cursor = { needs = 101 }, open = 101 })
	check("a tap on the open card's header closes it", Route.tap(agents.ui, 101, nil, true) == "close")
	check("a tap on a closed card's header opens it", Route.tap(agents.ui, 105, nil, true) == "open" and Route.tap(make({ cursor = { needs = 101 } }).ui, 101, nil, true) == "open")
	check("with its reply field focused the first tap on the header only leaves the field", Route.tap(agents.ui, 101, 101, true) == "leave")
	local in_place = make({ view = "projects", cursor = { projects = 101 }, open = 101, open_in_projects = true })
	check("the header of a card open in place closes it back to its line", Route.tap(in_place.ui, 101, nil, true) == "close")
	check("a card the agents view opened is not closed from the projects view", Route.tap(make({ view = "projects", cursor = { projects = 101 }, open = 101 }).ui, 101, nil, true) == "open")
	-- A double tap on the open card's header: the first tap closed it, and the
	-- second, on the same header or on a card that moved under the finger, is ignored.
	local closed = { pane = 101, at = 1000, closed = true }
	check("a header tap soon after a header tap closed a card is the second tap", Route.second_tap(closed, "head", "101", 1200) == 101 and Route.second_tap(closed, "head", "104", 1200) == 101 and Route.second_tap(closed, "card", "104", 1200) == 101)
	check("a header tap after the window is a tap of its own", Route.second_tap(closed, "head", "101", 1000 + Route.DOUBLE_MS + 1) == nil)
end

-- Unowned chords go back to Tern -------------------------------------------------------------
do
	local ctx = make({ open = 101 })
	local chords = {
		{ name = "j", alt = true, meta = true },
		{ name = "j", ctrl = true, alt = true, meta = true },
		{ name = "m", ctrl = true, alt = true, meta = true },
		{ name = "j", meta = true },
		{ name = "enter", meta = true },
		{ name = "x", ctrl = true },
		{ name = "1", ctrl = true, alt = true, meta = true },
	}
	local taken = {}
	for _, key in chords do
		if route(ctx, key) ~= nil then
			table.insert(taken, key.name)
		end
	end
	check("an unowned ⌘ chord gives nil", #taken == 0, table.concat(taken, ", "))
	local sheet = make({ sheet = Route.sheet("settings") })
	check("an unowned ⌘ chord gives nil under a sheet", route(sheet, { name = "j", alt = true, meta = true }) == nil)
	check("an unowned plain key under a sheet is consumed", act_of(route(sheet, { name = "z", text = "z" })) == "none")
end

-- A sheet takes keys first -----------------------------------------------------------------------
do
	local settings = make({ sheet = Route.sheet("settings"), open = 101 })
	check("j moves the settings rows, not the cards", act_of(route(settings, { name = "j", text = "j" })) == "sheet-move")
	check("x under a sheet dismisses nothing", act_of(route(settings, { name = "x", text = "x" })) == "none")
	check("⏎ changes the row", act_of(route(settings, { name = "enter" })) == "sheet-change")
	check("esc closes the settings sheet", act_of(route(settings, { name = "escape" })) == "sheet-cancel")
	check(", closes the settings sheet", act_of(route(settings, { name = ",", text = "," })) == "sheet-cancel")
	check("⇥ does not reply under a sheet", act_of(route(settings, { name = "tab" })) ~= "reply")
	check("settings numbers choose pages", route(settings, { name = "2", text = "2" }).value == "2")
	check("tab chooses the next page and shift-tab the previous", route(settings, { name = "tab" }).act == "settings-page" and route(settings, { name = "tab", shift = true }).n == -1)
	check("backspace resets the selected setting", act_of(route(settings, { name = "backspace" })) == "settings-reset")
	check("space changes the selected setting", act_of(route(settings, { name = "space", text = " " })) == "sheet-change")
	check("Alerts rows take choice arrows", act_of(route(settings, { name = "right" })) == "setting-step")
	Route.extra(settings.ui.sheet).page = 2
	-- Every tab has choice rows since 0.244.0 (Replies: Return key and the classifier).
	check("Replies rows take choice arrows too", act_of(route(settings, { name = "right" })) == "setting-step")
	check("Replies shows the choice hint", Route.holds(Route.state(settings), "sheet:settings-choice"))
	check("⌥↑ and ⌥↓ move the quick action at the cursor; plain ↑ still moves the cursor", act_of(route(settings, { name = "up", alt = true })) == "quick-move" and route(settings, { name = "up", alt = true }).n == -1
		and route(settings, { name = "down", alt = true }).n == 1 and act_of(route(settings, { name = "up" })) ~= "quick-move")

	local editing_quick = Route.sheet("settings")
	editing_quick.field = "quick"
	local quick = make({ sheet = editing_quick })
	check("a quick reply being edited takes typing", act_of(route(quick, { name = "a", text = "a" })) == "field-key")
	check("a quick reply being edited takes ⏎", act_of(route(quick, { name = "enter" })) == "field-key")
	check("esc still leaves a quick reply being edited", act_of(route(quick, { name = "escape" })) == "sheet-cancel")
	check("⇥ goes to the quick reply's other field", act_of(route(quick, { name = "tab" })) == "sheet-field" and route(quick, { name = "tab", shift = true }).n == -1)
	check("3 is the Display page", act_of(route(settings, { name = "3", text = "3" })) == "settings-page" and route(settings, { name = "3", text = "3" }).value == "3")

	local keys = make({ sheet = Route.sheet("keys") })
	check("esc and ? close the keys sheet", act_of(route(keys, { name = "escape" })) == "sheet-cancel" and act_of(route(keys, { name = "/", text = "?", shift = true })) == "sheet-cancel")

	local new = NewAgent.create(make(), "/work/ledger-app", true)
	local form = make({ sheet = new })
	check("⌘⏎ starts the new agent", act_of(route(form, { name = "enter", meta = true })) == "sheet-confirm")
	check("⇥ does nothing; ⇧⇥ is omp's thinking cycle", act_of(route(form, { name = "tab" })) == "none" and act_of(route(form, { name = "tab", shift = true })) == "new-option" and route(form, { name = "tab", shift = true }).value == "thinking")
	check("a prompt takes typing", act_of(route(form, { name = "q", text = "q" })) == "field-key")
end

-- Confirmations start on Cancel; ⇥ ← → switch ---------------------------------------------------
do
	for _, kind in { "close", "restart" } do
		local sheet = Route.sheet(kind, 105)
		sheet.identity = { pane = 105, cwd = "/work/raven-kit", session = 5, state = "working", since = 1 }
		if kind == "restart" then
			Route.extra(sheet).targets = Route.targets(sample.list)
		end
		check(kind .. " starts on its confirm button (the ⏎ cap)", sheet.cancel == false)
		local outcome = Route.outcome(sheet, sample.list)
		check(kind .. " confirmed makes one action", outcome ~= nil and outcome.act == kind)
		local ctx = make({ sheet = sheet })
		check(kind .. ": ⏎ does the chosen button", act_of(route(ctx, { name = "enter" })) == "sheet-confirm")
		check(kind .. ": esc cancels", act_of(route(ctx, { name = "escape" })) == "sheet-cancel")
		local moves = {}
		for _, key in { { name = "tab" }, { name = "right" }, { name = "left" } } do
			table.insert(moves, act_of(route(ctx, key)))
		end
		check(kind .. ": ⇥ ← → switch", table.concat(moves, ",") == "sheet-toggle,sheet-toggle,sheet-toggle")
		Route.toggle(sheet)
		check(kind .. ": a switch goes to Cancel, which makes no action", sheet.cancel == true and Route.outcome(sheet, sample.list) == nil)
		Route.toggle(sheet)
		check(kind .. ": switching back returns to the confirm button", sheet.cancel == false and Route.outcome(sheet, sample.list) ~= nil)
	end
	local close = Route.sheet("close", 105)
	close.identity = { pane = 105, cwd = "/work/raven-kit", session = 5, state = "working", since = 1 }
	close.cancel = false
	local outcome = Route.outcome(close, sample.list)
	check("a confirmed close names the pane and the identity the block saw", outcome ~= nil and outcome.pane == 105 and outcome.identity.state == "working")

	local restart = Route.sheet("restart")
	Route.extra(restart).targets = Route.targets(sample.list)
	restart.cancel = false
	local restarted = Route.outcome(restart, sample.list)
	check("a confirmed restart lists the idle agents on an older omp", restarted ~= nil and #restarted.payload.targets == 1 and restarted.payload.targets[1].pane == 108)

	local empty_restart = Route.sheet("restart")
	Route.extra(empty_restart).targets = Route.targets({ agents = {} })
	empty_restart.cancel = false
	check("a restart with nothing to restart makes no action", Route.outcome(empty_restart, sample.list) == nil)
	local settings = Route.sheet("settings")
	check("a settings sheet never confirms an action", Route.outcome(settings, sample.list) == nil)
	check("a settings sheet has no Cancel to start on", Route.confirmation("settings") == false and Route.confirmation("close") == true)
end

-- The new-agent form ---------------------------------------------------------------------------------
do
	local sheet = NewAgent.create(make(), "/work/ledger-app", true)
	local extra = Route.extra(sheet)
	extra.form.prompt.text = "  "
	check("a start needs a prompt", Route.outcome(sheet, sample.list) == nil)
	extra.form.prompt.text = " review the inbox "
	local outcome = Route.outcome(sheet, sample.list)
	check("a start carries the directory and the prompt", outcome ~= nil and outcome.act == "start" and outcome.payload.cwd == "/work/ledger-app" and outcome.payload.prompt == "review the inbox")
	extra.step = 1
	check("step one cannot start", Route.outcome(sheet, sample.list) == nil)
	extra.step = 2
	extra.pending = "pending"
	check("a pending start cannot submit twice", Route.outcome(sheet, sample.list) == nil)
	extra.pending = nil
	extra.form.cwd = ""
	check("a start needs a directory", Route.outcome(sheet, sample.list) == nil)
end

do
	local ctx = make({ list = { agents = {}, places = {
		{ name = "App", cwd = "/work/app" }, { name = "Other app", cwd = "/work/app " },
	} } })
	local sheet = NewAgent.create(ctx)
	ctx.ui.sheet = sheet
	local card = NewAgent.project(ctx, "/work/app ")
	NewAgent.select(sheet, ctx, card.cwd)
	NewAgent.option(sheet, "worktree")
	TextEdit.set(Route.extra(sheet).form.prompt, "check the build")
	local checked
	require("../lib/new_worktree").sync(ctx, {
		getenv = function() return "/home/me" end, runtime = { os = "macos" }, fs = { exists = function() return false end },
		process = { run = function(argv) checked = argv[#argv] end },
	}, error)
	local outcome = Route.outcome(sheet, ctx.list)
	check("Worktree and start use the exact folder on the card", not card.custom and checked == "/work/app "
		and outcome.payload.options.worktree and outcome.payload.cwd == checked)
	local typed = NewAgent.rows(ctx, "/other/Client Site  ")[1]
	check("a custom card trims the search input before selection", typed.custom and typed.cwd == "/other/Client Site")
end

do
	local sheet = NewAgent.create(make(), "/work/ledger-app")
	local ctx = make({ sheet = sheet })
	local extra = Route.extra(sheet)
	check("step one Return selects the cursor", act_of(route(ctx, { name = "enter" })) == "new-next")
	check("step one arrows move the cursor", route(ctx, { name = "down" }).n == 1 and route(ctx, { name = "up" }).n == -1)
	check("step one horizontal arrows move the cursor", route(ctx, { name = "right" }).n == 1 and route(ctx, { name = "left" }).n == -1)
	check("step one j types instead of moving", act_of(route(ctx, { name = "j", text = "j" })) == "field-key")
	check("step one Tab is swallowed", act_of(route(ctx, { name = "tab" })) == "none")
	extra.filter.text = "ledger"
	check("escape clears a nonempty filter", act_of(route(ctx, { name = "escape" })) == "new-filter-clear")
	extra.filter.text = ""
	check("escape closes an empty filter", act_of(route(ctx, { name = "escape" })) == "sheet-cancel")
	check("step-one dock includes next, not start", Route.holds(Route.state(ctx), "sheet:new1") and not Route.holds(Route.state(ctx), "sheet:new2"))
	NewAgent.select(sheet, ctx, "/work/ledger-app")
	check("empty message backspace checks fresh press timing", act_of(route(ctx, { name = "backspace" })) == "new-backspace")
	check("empty message dock includes back", Route.holds(Route.state(ctx), "sheet:new2-empty"))
	extra.form.prompt.text = "hello"
	check("message backspace records timing before editing text", act_of(route(ctx, { name = "backspace" })) == "new-backspace")
	check("nonempty message dock omits back", not Route.holds(Route.state(ctx), "sheet:new2-empty"))
	check("step two escape closes", act_of(route(ctx, { name = "escape" })) == "sheet-cancel")
	check("send Return starts", act_of(route(ctx, { name = "enter" })) == "sheet-confirm")
	check("shift Return stays in message", act_of(route(ctx, { name = "enter", shift = true })) == "field-key")
	ctx.settings.return_key = "newline"
	check("newline Return stays in message", act_of(route(ctx, { name = "enter" })) == "field-key")
	check("newline command Return starts", act_of(route(ctx, { name = "enter", meta = true })) == "sheet-confirm")
	check("newline shift Return stays in message", act_of(route(ctx, { name = "enter", shift = true })) == "field-key")
	check("paste reaches the message", act_of(route(ctx, { name = "paste", text = "hello" })) == "field-key")
	check("step-two dock includes start, not next", Route.holds(Route.state(ctx), "sheet:new2") and not Route.holds(Route.state(ctx), "sheet:new1"))
	-- omp's own chords (lib/omp_keys.luau): its defaults, then the form's snapshot of the file.
	check("⌃P is omp's next model", route(ctx, { name = "p", ctrl = true }).value == "model" and route(ctx, { name = "p", ctrl = true }).n == 1)
	check("⇧⌃P is omp's previous model", route(ctx, { name = "p", ctrl = true, shift = true }).n == -1)
	check("⇧⇥ is omp's thinking cycle", route(ctx, { name = "tab", shift = true }).value == "thinking")
	check("Control-Option-W toggles the worktree without inserting text", route(ctx, { name = "w", text = "∑", alt = true, ctrl = true }).value == "worktree")
	extra.omp_keys = { model_next = { "ctrl+p" }, model_prev = { "alt+p" }, thinking = { "shift+tab" } }
	check("a remapped previous model: ⌥P, as macOS types it", route(ctx, { name = "π", text = "π" }).n == -1)
	check("the dock shows the file's chord", (function()
		for _, row in Route.rows(Route.state(ctx)) do
			if row.act == "new-model-prev" then return row.keys[1] == "⌥" and row.keys[2] == "p" end
		end
		return false
	end)())
	check("step two Tab stays reserved", act_of(route(ctx, { name = "tab" })) == "none")
	extra.options = { worktree = true, model = "smol", thinking = "low" }
	extra.model_roles = { smol = "provider/small:max" }
	local started = Route.outcome(sheet, sample.list)
	check("start payload carries selected options", started.payload.options.worktree and started.payload.options.model == "smol" and started.payload.options.thinking == "low")
	check("a project's start makes no folder", started.payload.make == nil)
end

-- New project and temp: their keys, the name field's keys and what the start asks for.
do
	local sheet = NewAgent.create(make(), "/work/ledger-app")
	local ctx = make({ sheet = sheet })
	local extra = Route.extra(sheet)
	local chord = function(name: string): any
		return { name = name, ctrl = true, alt = true, text = "x" }
	end
	check("step one: ⌃⌥N is a new project", act_of(route(ctx, chord("n"))) == "new-project")
	check("step one: ⌃⌥T is a temp agent", act_of(route(ctx, chord("t"))) == "new-temp")
	check("step one: both are in the dock", Route.holds(Route.state(ctx), "sheet:new-list") and not Route.holds(Route.state(ctx), "sheet:new-naming"))
	check("step one: esc closes the form (its dock row too)", Route.holds(Route.state(ctx), "sheet:new-close") and act_of(route(ctx, { name = "escape" })) == "sheet-cancel")
	extra.naming = true
	TextEdit.set(extra.filter, "Demo App")
	ctx = make({ sheet = sheet })
	check("naming: ⏎ is next", act_of(route(ctx, { name = "enter" })) == "new-next")
	check("naming: esc goes back to the list, text or none", act_of(route(ctx, { name = "escape" })) == "new-name-off")
	check("naming: the arrows move the caret", act_of(route(ctx, { name = "left" })) == "field-key" and act_of(route(ctx, { name = "down" })) == "field-key")
	check("naming: letters type", act_of(route(ctx, { name = "j", text = "j" })) == "field-key")
	check("naming: the other starts are not offered", act_of(route(ctx, chord("n"))) ~= "new-project" and act_of(route(ctx, chord("t"))) ~= "new-temp")
	check("naming: the dock shows back, not new project, not close", Route.holds(Route.state(ctx), "sheet:new-naming") and not Route.holds(Route.state(ctx), "sheet:new-list") and not Route.holds(Route.state(ctx), "sheet:new-close") and Route.holds(Route.state(ctx), "sheet:new1"))
	check("step one: ⌃⌥G does nothing yet", act_of(route(ctx, chord("g"))) ~= "new-option")
	check("a new project's start asks for its folder and git", (function()
		NewAgent.finish_name(sheet, "~/@dev")
		extra.form.prompt.text = "hello"
		local outcome = Route.outcome(sheet, sample.list)
		return outcome ~= nil and outcome.payload.cwd == "~/@dev/demo-app" and outcome.payload.make.git == true
	end)())
	ctx = make({ sheet = sheet })
	local git = route(ctx, chord("g"))
	check("step two: ⌃⌥G toggles git init of a new project", git ~= nil and git.act == "new-option" and git.value == "git")
	check("step two: its dock row", (function()
		for _, row in Route.rows(Route.state(ctx)) do
			if row.act == "new-option=git" then return table.concat(row.keys, "") == "⌃⌥g" end
		end
		return false
	end)())
	check("step two of a new project: esc still closes", act_of(route(ctx, { name = "escape" })) == "sheet-cancel")
	NewAgent.back(sheet, ctx)
	NewAgent.select(sheet, ctx, "/work/ledger-app")
	ctx = make({ sheet = sheet })
	local rows = Route.rows(Route.state(ctx))
	check("a project's step two has the worktree row", (function()
		for _, row in rows do
			if row.act == "new-option=worktree" then return true end
		end
		return false
	end)())
	NewAgent.back(sheet, ctx)
	NewAgent.begin_temp(sheet, ctx, "1109-142507")
	check("a temp's step two has no worktree row, and no git init row", (function()
		for _, row in Route.rows(Route.state(make({ sheet = sheet }))) do
			if row.act == "new-option=worktree" or row.act == "new-option=git" then return false end
		end
		return true
	end)())
	NewAgent.back(sheet, ctx)
	NewAgent.select(sheet, ctx, "/work/ledger-app")
	check("a project's step two has no git init row", (function()
		for _, row in rows do
			if row.act == "new-option=git" then return false end
		end
		return true
	end)())
end

-- The row cursor -------------------------------------------------------------------------------------
do
	local sheet = Route.sheet("settings")
	Route.move(sheet, -1, 9)
	check("the row cursor stops at the first row", sheet.sel == 1)
	Route.move(sheet, 20, 9)
	check("the row cursor stops at the last row", sheet.sel == 9)
	Route.move(sheet, 1, 0)
	check("a sheet with no rows keeps the cursor on 1", sheet.sel == 1)
end

-- The rows the dock and the keys sheet show ---------------------------------------------------------
do
	local function has(rows, act: string): boolean
		for _, row in rows do
			if row.act == act then
				return true
			end
		end
		return false
	end
	local working = Route.rows(Route.state(make({ lane = "working", cursor = { working = 105 } })))
	check("a working card offers interrupt, not dismiss", has(working, "interrupt") and not has(working, "dismiss"))
	check("the views' keys are always valid", has(working, "view-agents") and has(working, "sheet-keys") and has(working, "sheet-settings"))
	local idle = Route.rows(Route.state(make()))
	check("a needs-you idle card offers reply and dismiss", has(idle, "reply") and has(idle, "dismiss") and not has(idle, "send"))
	local typed = make({ drafts = { ["101"] = draft(101, "hello") } })
	check("send shows while the draft has text", has(Route.rows(Route.state(typed)), "send"))
	check("send does not show for a draft being sent", not has(Route.rows(Route.state(make({ drafts = { ["101"] = draft(101, "hello", "queued") } }))), "send"))
	local editing = Route.rows(Route.state(make({ editing = 101, open = 101, drafts = { ["101"] = draft(101, "hello") } })))
	check("the editor's keys replace the view's while it has the focus", has(editing, "send") and has(editing, "leave-editor") and not has(editing, "dismiss"))
	local sheet_rows = Route.rows(Route.state(make({ sheet = Route.sheet("close", 105) })))
	check("an open confirmation shows only its own keys", has(sheet_rows, "sheet-confirm") and has(sheet_rows, "sheet-cancel") and not has(sheet_rows, "view-agents"))
	local behind = Route.rows(Route.state(make({ sheet = Route.sheet("keys") })), true)
	check("behind a sheet the rows of the view under it count", has(behind, "view-agents") and not has(behind, "sheet-cancel"))
	local on_page = Route.rows(Route.state(make({ sheet = Route.sheet("keys"), view = "projects", page = { cwd = "/work" } })), true)
	check("behind a sheet a project's page keeps n, ? and ,", has(on_page, "page-close") and has(on_page, "new-here") and has(on_page, "sheet-keys") and has(on_page, "sheet-settings") and not has(on_page, "view-agents"))
	check("behind a sheet f is the spheres' key", has(behind, "focus-toggle-all"))
	local global = false
	for _, row in Route.rows(Route.state(make())) do
		if row.scope == "global" then
			global = true
		end
	end
	check("global chords are never in the dock", not global)
	-- A `when` the router does not know would silently never hold: with every
	-- flag set and each sheet open in turn, every row's `when` holds once.
	local unknown = {}
	for _, row in Keys do
		local seen = false
		for _, kind in { "settings", "keys", "restart", "close", "new", "sessions", "rewind" } do
			-- A working agent's rows and an idle one's exclude each other; only
			-- a working agent's send waits for a mode (`choosing`). The restart
			-- of an agent Tern no longer draws takes `r` from the restart review.
			for _, steers in { true, false } do
				for _, undrawn in { true, false } do
					local full = {
						view = "agents", sheet = kind, cancel = true, field = "quick", editing = true, card = true, open = true,
						needs = true, snoozed = true, snoozable = true, idle_lane = true, can_send = true, working = steers, choosing = steers, parked = true, outdated = true, undrawn = undrawn, rewindable = true,
						draft = true, guess = true, guessing = true, past = true, stop = true, older = true, crew = true, held = true,
						dialog = true, dialog_go = true, dialog_hidden = true, dialog_keys = true, dialog_other = true, dialog_note = true, asking = true, answer_line = true, field_back = true, deck = true, deck_done = true,
						search = kind == "keys", page = true, page_edit = false,
					}
					if Route.holds(full, row.when) then
						seen = true
					end
					full.page_edit = true
					if Route.holds(full, row.when) then seen = true end
					full.page_edit = false
					full.field = "model"
					if Route.holds(full, row.when) then seen = true end
					full.field = nil
					if Route.holds(full, row.when) then seen = true end
					full.new_step, full.new_empty, full.new_worktree = 2, true, kind == "new"
					if Route.holds(full, row.when) then seen = true end
					full.new_made, full.new_worktree, full.new_kit = true, false, true
					if Route.holds(full, row.when) then seen = true end
					full.new_kit_list = true
					if Route.holds(full, row.when) then seen = true end
					full.new_kit_list = nil
					full.new_step, full.new_naming = 1, true
					if Route.holds(full, row.when) then seen = true end
					full.answer_line, full.field_back, full.deck_done = false, false, false
					if Route.holds(full, row.when) then seen = true end
					full.deck = false
					if Route.holds(full, row.when) then seen = true end
					full.folded, full.past, full.stop = true, false, false
					if Route.holds(full, row.when) then seen = true end
					full.folded, full.past, full.stop = nil, true, true
					full.resend = true
					if Route.holds(full, row.when) then seen = true end
					full.resend = false
					full.asking_question, full.asking_button, full.asking_tabs = true, true, true
					if Route.holds(full, row.when) then seen = true end
					full.quick_row = true
					if Route.holds(full, row.when) then seen = true end
					full.asking_question, full.asking_button, full.asking_tabs, full.quick_row = nil, nil, nil, nil
					full.rewind_card = true
					if Route.holds(full, row.when) then seen = true end
					full.rewind_card = nil
					full.restartable = true
					if Route.holds(full, row.when) then seen = true end
					full.restartable = nil
					full.on_closed = true
					if Route.holds(full, row.when) then seen = true end
					full.on_closed = nil
				end
			end
		end
		-- Focus only applies outside sheets/pages, with three distinct
		-- states: at rest, find open, and the lens panel over find.
		for _, search in {false, true} do
			for _, panel in {false, true} do
				if Route.holds({search=search,focus_panel=panel}, row.when) then seen=true end
			end
		end
		if not seen then
			table.insert(unknown, table.concat(row.keys, "+") .. " " .. tostring(row.when))
		end
	end
	check("every `when` of the KEYS table is understood", #unknown == 0, table.concat(unknown, "; "))
end

-- Guard controls that move as a card opens.
do
	local tap = { pane = 7, at = 1000 }
	check("the opened card's own header or text soon after is ignored", Route.second_tap(tap, "head", "7", 1200) == 7 and Route.second_tap(tap, "card", "7", 1200) == 7)
	check("another card's header or text soon after an open is a step, not a jump", Route.second_tap(tap, "head", "9", 1200) == nil and Route.second_tap(tap, "card", "9", 1200) == nil and Route.second_tap(tap, "head", "70", 1200) == nil)
	check("copy works immediately after opening", Route.second_tap(tap, "copy-text", "7", 1200) == nil)
	check("the turn list works immediately on the card that just opened", Route.second_tap(tap, "hist-list", "7:8", 1200, 7) == nil)
	check("a switch or close keeps the turn list guard", Route.second_tap(tap, "hist-list", "7:8", 1200, 9) == 7
		and Route.second_tap({ pane = 7, at = 1000, closed = true }, "hist-list", "7:8", 1200, 7) == 7)
	for _, act in { "hist-arrow", "hist-fold", "hist-side", "send", "interrupt" } do
		check(act .. " stays guarded on the open card", Route.second_tap(tap, act, "7:8", 1200, 7) == 7)
	end
	local sent = { pane = 7, at = 1000 }
	check("a stop 300 ms after the send that put it in the send slot does nothing", Route.stop_ignored(sent, 7, 1300))
	check("a stop once the guard is over interrupts", not Route.stop_ignored(sent, 7, 1000 + Route.STOP_GUARD_MS))
	check("a stop on another agent right after a send interrupts", not Route.stop_ignored(sent, 9, 1300) and not Route.stop_ignored(nil, 7, 1300))
	check("a button of the opened card soon after does not act", Route.second_tap(tap, "quick", "7:2", 1200) == 7 and Route.second_tap(tap, "dismiss", "7", 1200) == 7 and Route.second_tap(tap, "sheet-close", "7", 1200) == 7)
	check("a button of another card is no second tap", Route.second_tap(tap, "quick", "8:2", 1200) == nil and Route.second_tap(tap, "dismiss", "70", 1200) == nil)
	check("a tab or a bar button is no second tap", Route.second_tap(tap, "lane", "working", 1200) == nil and Route.second_tap(tap, "sheet-settings", nil, 1200) == nil)
	check("a click after the window is a tap of its own", Route.second_tap(tap, "card", "7", 1000 + Route.DOUBLE_MS + 1) == nil and Route.second_tap(tap, "card", "7", 1000 + Route.DOUBLE_MS) == 7)
	check("no opened card, no second tap", Route.second_tap(nil, "card", "7", 1000) == nil)
end

-- An editor takes keys only while it is rendered (S1) --------------------------------------------
do
	local function editing_of(pane: number, lane: string, over)
		local options = over or {}
		return make({
			editing = pane, lane = lane, cursor = { [lane] = pane }, open = options.open or pane, view = options.view, open_in_projects = options.open_in_projects,
			drafts = { [tostring(pane)] = draft(pane, "typing") },
		})
	end
	check("an idle agent in the needs lane takes the editor", Route.state(editing_of(101, "needs")).editing == true)
	check("a waiting agent's editor takes no keys", Route.state(editing_of(102, "needs")).editing == false)
	check("a working agent's editor takes keys", Route.state(editing_of(105, "working")).editing == true)
	check("a closed card's editor takes no keys", Route.state(editing_of(101, "needs", { open = 103 })).editing == false)
	check("the projects view shows no editor for a card the agents view opened", Route.state(editing_of(101, "needs", { view = "projects" })).editing == false)
	check("the projects view shows the editor of a card open in place", Route.state(editing_of(101, "needs", { view = "projects", open_in_projects = true })).editing == true)
	local stale = editing_of(107, "working", { open = 105 })
	check("keys of a stale editor go to the view, not into the draft", act_of(route(stale, { name = "j", text = "j" })) == "step-card")

	-- A working agent's send waits for how omp takes it: ⌃1-⌃3 (⌘⏎ again
	-- steers) pick, esc closes the choice and keeps the text.
	local choosing = editing_of(105, "working")
	choosing.ui.choosing = 105
	check("⌃2 while choosing picks the second mode", act_of(route(choosing, { name = "2", ctrl = true })) == "send-mode" and route(choosing, { name = "2", ctrl = true }).n == 2)
	check("⌘⏎ while choosing steers", act_of(route(choosing, { name = "enter", meta = true })) == "send-mode" and route(choosing, { name = "enter", meta = true }).n == 1)
	check("esc while choosing closes the choice, not the field", act_of(route(choosing, { name = "escape" })) == "unchoose")
	check("the dock shows the modes while choosing, not leave", (function()
		local rows = Route.rows(Route.state(choosing))
		local labels = {}
		for _, row in rows do
			table.insert(labels, row.label)
		end
		local joined = table.concat(labels, "|")
		return string.find(joined, "After the turn", 1, true) ~= nil and string.find(joined, "Leave the editor", 1, true) == nil and string.find(joined, "quick reply", 1, true) == nil
	end)())
	local plain = editing_of(105, "working")
	check("⌃1 in a working agent's field is no quick reply", act_of(route(plain, { name = "1", ctrl = true })) == "edit")
end

-- A reload never loses typed text (S2) -------------------------------------------------------------
do
	check("a send with neither record nor ack is lost on reload", Route.lost("sending", false, false) == true)
	check("a send in flight keeps its record's answer coming", Route.lost("confirming", true, false) == false)
	check("a send with an ack is not lost", Route.lost("queued", false, true) == false)
	check("a plain draft is never lost", Route.lost("draft", false, false) == false)
	check("a sent draft is never lost", Route.lost("sent", false, false) == false)
end

-- The restart review is frozen when it opens (S4) --------------------------------------------------
do
	local sheet = Route.sheet("restart")
	Route.extra(sheet).targets = Route.targets(sample.list)
	sheet.cancel = false
	local later = table.clone(sample.list)
	later.agents = {}
	for _, agent in sample.list.agents do
		local copy = table.clone(agent)
		if copy.pane == 108 then
			copy.state = "working"
		elseif copy.pane == 109 then
			copy.omp = { version = "0.69.0", latest = "0.70.0", outdated = true }
		end
		table.insert(later.agents, copy)
	end
	local outcome = Route.outcome(sheet, later)
	check("a confirm sends the targets of the opening, not of now", outcome ~= nil and #outcome.payload.targets == 1 and outcome.payload.targets[1].pane == 108)
	check("a target carries the identity the sheet showed", outcome.payload.targets[1].identity.state == "idle" and outcome.payload.targets[1].identity.since ~= nil)
	check("a target carries nothing but its pane and identity", outcome.payload.targets[1].title == nil)
	check("the targets are the idle agents on an older omp", #Route.targets(sample.list) == 1 and Route.targets(sample.list)[1].pane == 108)
	check("a pane (a card menu's restart) keeps that agent alone, and a pane that cannot restart gives none", #Route.targets(sample.list, 108) == 1 and Route.targets(sample.list, 108)[1].pane == 108 and #Route.targets(sample.list, 105) == 0)
	check("an awaiting idle agent counts as idle for a restart", (function()
		local list = table.clone(sample.list)
		list.agents = { { pane = 107, lane = "working", state = "idle", since = 1, omp = { outdated = true } } }
		return #Route.restartable(list) == 1
	end)())
end

do
	local Simul = require("../lib/simul")
	local WModel = require("../lib/wmodel")
	local Model = require("../lib/model")
	local version = "0.70.0"
	local current = {
		pane = 201, state = "idle", since = 1, name = "Agent", project = "project", cwd = "/work/project",
		launch = { version = version, file = "/tmp/session.jsonl" }, latest = version,
	}
	local working = table.clone(current)
	working.pane, working.state = 202, "working"
	local no_file = table.clone(current)
	no_file.pane, no_file.launch = 203, { version = version }
	local undrawn_working = table.clone(working)
	undrawn_working.pane, undrawn_working.undrawn = 205, true
	local undrawn_waiting = table.clone(undrawn_working)
	undrawn_waiting.pane, undrawn_waiting.state = 206, "waiting_input"
	local agents = { current, working, no_file, undrawn_working, undrawn_waiting }
	local function snapshot()
		return WModel.build({ window = "main", gen = "g1", now = 5, agents = agents, queue = {}, others = {} })
	end
	local raw = snapshot()
	local remote = table.clone(raw.agents[1])
	remote.pane, remote.window = 204, "second"
	table.insert(raw.agents, remote)
	local list = Model.read(raw)
	table.remove(raw.agents)
	no_file.launch = current.launch
	check("a session file becoming available changes the published roster", WModel.key(raw) ~= WModel.key(snapshot()))
	no_file.launch = { version = version }
	local targets, elsewhere = Route.feed_targets(list)
	check("the feed review includes the idle current-omp agent but excludes working and waiting agents even when undrawn", #targets == 1 and targets[1].pane == current.pane)
	check("the feed review counts remote targets without requesting a restart in this window", elsewhere == 1)
	check("the normal review excludes the current-omp agent", #Route.targets(list) == 0)
	local sheet = Route.sheet("restart")
	local extra = Route.extra(sheet)
	extra.targets, extra.restart_reason = targets, "feed"
	local outcome = Route.outcome(sheet, nil)
	check("the feed confirmation asks to restart the frozen agent for the feed", outcome ~= nil and outcome.act == "restart" and outcome.payload.reason == "feed" and outcome.payload.targets[1].pane == current.pane)
	check("the window allows the newest omp only for the feed request", Simul.restart_refusal(current, "feed") == nil and Simul.restart_refusal(current, nil) == "it runs the newest omp")
	check("the feed request keeps the window's blockers", Simul.restart_refusal(working, "feed") == "working" and Simul.restart_refusal(no_file, "feed") == "Tern names no session file for it")
	check("the feed guard rejects working and waiting undrawn agents", Simul.restart_refusal(undrawn_working, "feed") == "it is busy" and Simul.restart_refusal(undrawn_waiting, "feed") == "it is busy")
	check("a single-agent restart from the card can still recover working and waiting undrawn agents", Simul.restart_refusal(undrawn_working, nil) == nil and Simul.restart_refusal(undrawn_waiting, nil) == nil)
end

-- An agent Tern no longer draws restarts from its card, in any live state ----------------------
do
	local list = table.clone(sample.list)
	list.agents = {}
	for _, agent in sample.list.agents do
		local copy = table.clone(agent)
		if copy.pane == 105 then -- working, on the newest omp
			copy.undrawn = true
			copy.omp = { version = "0.70.0", latest = "0.70.0", outdated = false }
		elseif copy.pane == 102 then -- waits for input, its omp not found yet
			copy.undrawn = true
			copy.omp = nil
		end
		table.insert(list.agents, copy)
	end
	local one = Route.targets(list, 105)
	check("its card's restart keeps that agent, working and on the newest omp", #one == 1 and one[1].pane == 105 and one[1].undrawn == true and one[1].identity.state == "working")
	check("its review row says `not drawn`", one[1] ~= nil and one[1].versions == "not drawn")
	check("an undrawn agent whose omp the window has not found cannot restart", #Route.targets(list, 102) == 0)
	check("the whole review still lists only idle agents on an older omp", #Route.targets(list) == 1 and Route.targets(list)[1].pane == 108)
	local r = { name = "r", text = "r" }
	local lost = make({ list = list, lane = "working", cursor = { working = 105 } })
	check("r on the card of an agent Tern no longer draws restarts it", act_of(route(lost, r)) == "restart")
	local labels: { [string]: boolean } = {}
	for _, row in Route.rows(Route.state(lost)) do
		labels[row.label] = true
	end
	check("the dock offers its restart, not the review, on that card", labels["Restart it (Tern stopped drawing it)"] == true and labels["Restart older omp"] == nil)
end

-- A start in flight is asked once (S6) ------------------------------------------------------------------
do
	local sheet = NewAgent.create(make(), "/work/ledger-app", true)
	local extra = Route.extra(sheet)
	extra.form.prompt.text = "review"
	check("a ready form asks for a start", Route.outcome(sheet, sample.list) ~= nil)
	extra.pending = "5.g.1"
	check("a start in flight makes no second action", Route.outcome(sheet, sample.list) == nil)
	extra.pending, extra.error = nil, "no such directory"
	check("after a failed start both fields still make a start", Route.outcome(sheet, sample.list) ~= nil)
end

-- A background agent's sheets: a confirmed bring names its pane, window and
-- session file; its close names them instead of an identity (no window call
-- reaches it). Both start on the confirm button and take the confirm keys.
do
	local row: C.Background = { pane = 4294967298, window = "2", title = "PILOT", project = "pilot", cwd = "/work/pilot", file = "/s1.jsonl", working = true, since = 0 }
	local bring = Route.sheet("bring", row.pane)
	Route.extra(bring).background = row
	check("a bring sheet starts on its confirm button", Route.confirmation("bring") and bring.cancel == false)
	local ctx = make({ sheet = bring })
	check("bring: ⏎ asks for the chosen button, esc cancels", act_of(route(ctx, { name = "enter" })) == "sheet-confirm" and act_of(route(ctx, { name = "escape" })) == "sheet-cancel")
	bring.cancel = false
	local brought = Route.outcome(bring, sample.list)
	check("a confirmed bring names the pane, its window and its session file", brought ~= nil and brought.act == "bring" and brought.pane == row.pane and brought.payload.window == "2" and brought.payload.file == "/s1.jsonl")
	local close = Route.sheet("close", row.pane)
	Route.extra(close).background = row
	close.cancel = false
	local closed = Route.outcome(close, sample.list)
	check("a background agent's close names its window, not an identity", closed ~= nil and closed.act == "close" and closed.identity == nil and closed.payload.window == "2" and closed.pane == row.pane)
	check("a close confirmed for a working row stops its turn", closed.payload.idle == false)
	local resting = table.clone(row)
	resting.working = false
	Route.extra(close).background = resting
	check("a close of a row seen idle keeps the condition", Route.outcome(close, sample.list).payload.idle == true)
end

do
	local list = table.clone(sample.list)
	list.crews = { { root = 106, members = { 106, 101, 104 }, needs = { 101, 104 }, lane = "needs", edges = {} } }
	local ctx = make({ list = list, open = 106, cursor = { needs = 106 } })
	Route.Crew.sync(ctx.ui, list)
	check("crew actions select first need, not root", Route.selected(ctx).pane == 101)
	check("crew member keys route in both directions", route(ctx, { name = ";" }).n == -1 and route(ctx, { name = "'" }).n == 1)
	check("crew member dock hint is valid", Route.holds(Route.state(ctx), "crew"))
	ctx.ui.editing = 101
	check("member keys never switch while typing", act_of(route(ctx, { name = ";", text = ";" })) == "edit")
	ctx.ui.editing = nil
	Route.Crew.choose(ctx.ui, list, 106, 104)
	check("crew selected action follows explicit tab", Route.selected(ctx).pane == 104)
	check("a tap on the open crew card's header closes it, whichever member is picked", Route.tap(ctx.ui, 106, nil, true) == "close")
	check("with the picked member's reply field focused the first crew header tap only leaves it", Route.tap(ctx.ui, 106, 104, true) == "leave")
	ctx.ui.view = "projects"
	ctx.ui.cursor.projects = 106
	check("project selection remains independent", Route.selected(ctx).pane == 106)
	ctx.ui.close_held = { [101] = true }
	local close = Route.close_crew(ctx.ui, list, 106)
	local targets = Route.extra(close).members
	check("a fresh crew confirmation can proceed", Route.close_ready(close, list))
	local changed = table.clone(list)
	changed.agents = table.clone(list.agents)
	for i, agent in changed.agents do
		if agent.pane == 104 then
			changed.agents[i] = table.clone(agent)
			changed.agents[i].since += 1
		end
	end
	check("a new worker turn invalidates the confirmation before the first close", not Route.close_ready(close, changed))
	local working = table.clone(list)
	working.agents = table.clone(list.agents)
	for i, agent in working.agents do
		if agent.pane == 106 then
			local lead = table.clone(agent)
			working.agents[i] = lead
			lead.state, lead.turn_started = "working", 100
			local review = Route.close_crew(ctx.ui, working, 106)
			lead.turn_started = 101
			check("a queued lead turn protects the workers even in the same working spell", not Route.close_ready(review, working))
		end
	end
	list.crews = nil
	close.cancel = true
	check("cancel leaves the entire crew alone", Route.outcome(close, list) == nil)
	close.cancel = false
	local worker = Route.outcome(close, list)
	check("crew close freezes visible members and skips a pending tab close",
		#targets == 2 and worker.pane == 104 and worker.identity.pane == 104)
	check("a worker refusal or failure never releases the lead", not Route.close_next(close, "refused")
		and not Route.close_next(close, "failed") and Route.outcome(close, list).pane == 104)
	check("only worker success releases the lead, once", Route.close_next(close, "done")
		and Route.outcome(close, list).pane == 106 and not Route.close_next(close, "done"))
	check("a stale header cannot close a different crew", Route.close_crew(ctx.ui, list, 106) == nil)
end

local sphere_key = require("../lib/spheres_mode").key_act
check("Edit spheres distinguishes slash from the typed question mark",
	sphere_key({ name = "/", text = "?", shift = true }) == "sph:keys"
		and sphere_key({ name = "/", text = "/" }) == "sph:find")

do
	local d = draft(101, "hello")
	d.resend = { prompt = "Go", turn = "t", before = { buf = { text = "" } } }
	local ctx = make({ editing = 101, open = 101, drafts = { ["101"] = d } })
	local list = table.clone(sample.list)
	list.agents = table.clone(list.agents)
	for i, agent in list.agents do
		if agent.pane == 101 then
			list.agents[i] = table.clone(agent)
			list.agents[i].state = "working"
		end
	end
	ctx.list = list
	ctx.ui.choosing = 101
	check("no send choice keys while an edit of a sent message is open", Route.state(ctx).choosing ~= true)
end

T.done()
