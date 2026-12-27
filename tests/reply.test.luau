--!nonstrict
-- Run with: luau tests/reply.test.luau
local Reply = require("../lib/reply")

local T = require("./helpers/check")
local check = T.check

local function agent(pane: number, state: string?, since: number?)
	return { pane = pane, state = state or "idle", since = since or 100, cwd = "/work/ledger-app", session = pane * 10 }
end

local function new_ui()
	return { drafts = {}, gen = "g1", counter = 1 }
end

local function typed(draft, text: string)
	for _, cp in utf8.codes(text) do
		local char = utf8.char(cp)
		Reply.key(draft, { name = char, text = char })
	end
end

-- A command leaves the field once omp works on it. One that may not have
-- arrived comes back: in the field, or in a row above what you typed since.
for _, case in { { "unconfirmed", "Delivery not confirmed" }, { "not_sent", "Not sent: its session changed" } } do
	for _, next_text in { "", "no", "/skill:review the plan, too" } do
		local ui = new_ui()
		local draft = Reply.draft(ui, agent(5, "working"), 1000)
		typed(draft, "/skill:review the plan")
		local record = Reply.action(ui, draft, 3, 1001, nil, nil, "steer")
		local dispatch = { draft = record.id, command = { name = "skill:review" } }
		Reply.on_ack(draft, { status = "confirming", gen = "g", at = 1002, dispatch = dispatch })
		check("a command omp works on leaves the field", draft.buf.text == "")
		typed(draft, next_text)
		local ack = { status = case[1], gen = "g", at = 1003, detail = "its session changed", dispatch = dispatch }
		Reply.on_ack(draft, ack)
		Reply.on_ack(draft, ack)
		if next_text == "" then
			check(case[1] .. ": it is back in the empty field", draft.buf.text == "/skill:review the plan" and draft.state == case[1] and draft.detail == case[2] and draft.flights == nil, draft.detail)
		else
			local row = (draft.flights or {})[1]
			check(case[1] .. ": your next text stays, with no warning on it", draft.buf.text == next_text and draft.state == "draft" and draft.detail == nil, draft.buf.text)
			check(case[1] .. ": the command waits in one row above it", row ~= nil and #draft.flights == 1 and row.text == "/skill:review the plan" and row.state == case[1] and row.detail == case[2], row and row.detail)
		end
	end
end

-- The same for a quick action beside your own text, and for the same words
-- with another image.
do
	local ui = new_ui()
	local draft = Reply.draft(ui, agent(5, "working"), 1000)
	typed(draft, "my own words")
	local record = Reply.action(ui, draft, 3, 1001, "/skill:review", nil, "steer")
	local dispatch = { draft = record.id, command = { name = "skill:review" } }
	Reply.on_ack(draft, { status = "confirming", gen = "g", at = 1002, dispatch = dispatch })
	Reply.on_ack(draft, { status = "unconfirmed", gen = "g", at = 1003, dispatch = dispatch })
	check("a quick action's command waits in a row above your own text", draft.buf.text == "my own words" and draft.state == "draft"
		and #(draft.flights or {}) == 1 and draft.flights[1].text == "/skill:review" and draft.flights[1].state == "unconfirmed", draft.state)

	local Images = require("../lib/images")
	ui = new_ui()
	draft = Reply.draft(ui, agent(5, "working"), 1000)
	draft.buf.text, draft.buf.images = "/skill:look " .. Images.ICON .. "#1 ", { "/tmp/a.png" }
	record = Reply.action(ui, draft, 3, 1001, nil, nil, "steer")
	dispatch = { draft = record.id, command = { name = "skill:look" } }
	Reply.on_ack(draft, { status = "confirming", gen = "g", at = 1002, dispatch = dispatch })
	draft.buf.text, draft.buf.images = "/skill:look " .. Images.ICON .. "#1 ", { "/tmp/b.png" }
	Reply.on_ack(draft, { status = "unconfirmed", gen = "g", at = 1003, dispatch = dispatch })
	check("the same words with another image keep both", draft.buf.images[1] == "/tmp/b.png" and draft.state == "draft"
		and #(draft.flights or {}) == 1 and draft.flights[1].images[1] == "/tmp/a.png", draft.state)
end

-- A /handoff in flight holds the next send; another command or a sent one does not.
do
	local ui = new_ui()
	local draft = Reply.draft(ui, agent(6), 1000)
	draft.state, draft.sent_text = "confirming", "/handoff keep the plan"
	check("handing_off: a /handoff omp works on", Reply.handing_off(draft))
	draft.sent_text = "/compact handoff"
	check("handing_off: /compact handoff counts too", Reply.handing_off(draft))
	draft.sent_text = "/compact"
	check("handing_off: another command does not", not Reply.handing_off(draft))
	draft.state, draft.sent_text = "sent", "/handoff"
	check("handing_off: an ended handoff does not", not Reply.handing_off(draft))
end

-- A text held for a turn's or a handoff's end (Simul 0.299.0 to 0.299.3) loads unsent.
do
	local ui = new_ui()
	local saved = Reply.dump(Reply.draft(ui, agent(8), 1000))
	saved.text, saved.after_turn, saved.after_handoff = "carry on", true, { text = "carry on" }
	local restored = Reply.restore(saved)
	check("restore: a legacy handoff hold loads without its hold", restored ~= nil and restored.after_turn == nil and restored.buf.text == "carry on")
end

-- In New line mode only ⌘⏎ sends.
do
	local ui = new_ui()
	local draft = Reply.draft(ui, agent(5), 1000)
	typed(draft, "hello")
	local keys = {
		{ name = "enter" }, { name = "enter", shift = true }, { name = "enter", alt = true }, { name = "enter", ctrl = true },
		{ name = "tab" }, { name = "tab", shift = true }, { name = "escape" },
		{ name = "1", ctrl = true }, { name = "2", ctrl = true }, { name = "3", ctrl = true }, { name = "4", ctrl = true },
		{ name = "1", alt = true, text = "¡" }, { name = "x", text = "x" }, { name = "left" },
		{ name = "a", meta = true }, { name = "z", meta = true }, { name = "backspace" }, { name = "5", ctrl = true },
		{ name = "space", text = " " }, { name = "paste", text = "pasted" },
	}
	local sent = {}
	for _, key in keys do
		local result = Reply.key(draft, key, "newline", false)
		if result == "send" then table.insert(sent, key.name) end
	end
	check("no key but cmd+enter gives send", #sent == 0, table.concat(sent, ","))
	check("those keys leave the counter and the draft state alone", ui.counter == 1 and draft.state == "draft" and draft.id == nil)
	local send = Reply.key(draft, { name = "enter", meta = true })
	check("cmd+enter gives send for a draft with text", send == "send")
	check("the key itself makes no action and sends nothing", ui.counter == 1 and draft.state == "draft")

	local empty = Reply.draft(ui, agent(6), 1000)
	check("cmd+enter on an empty draft gives nothing", Reply.key(empty, { name = "enter", meta = true }) == nil)
	typed(empty, "  \n ")
	check("cmd+enter on a blank draft gives nothing", Reply.key(empty, { name = "enter", meta = true }) == nil)
	check("a blank draft has no send action", Reply.action(ui, empty, 1, 1000) == nil and ui.counter == 1)
end

-- cmd+x gives the cut text for the clipboard.
-- A guess of omp that comes while you are in the empty field: it is the hint,
-- so it never goes out in front of what you type.
do
	local function guessed(text, more)
		local a = agent(5)
		a.prediction, a.guesses = text, more
		return a
	end
	local ui = new_ui()
	local draft = Reply.draft(ui, agent(5), 1000)
	ui.editing = 5
	Reply.draft(ui, guessed("Go ahead with 1"), 1001)
	check("a guess does not fill the empty field you are in", draft.buf.text == "" and draft.predicted == nil and Reply.ghost(draft) == "Go ahead with 1", draft.buf.text)
	for _, c in { "n", "o" } do Reply.key(draft, { name = c, text = c }) end
	Reply.draft(ui, guessed("Go ahead with 1"), 1002)
	check("what you type goes alone", draft.buf.text == "no", draft.buf.text)
	ui.editing = nil
	Reply.draft(ui, guessed("Go ahead with 1"), 1003)
	check("and stays when you leave the field", draft.buf.text == "no")

	ui = new_ui()
	draft = Reply.draft(ui, agent(5), 1000)
	ui.editing = 5
	Reply.draft(ui, guessed("One", { "One", "Two" }), 1001)
	check("Tab puts the hint in", Reply.use_guess(draft) and draft.buf.text == "One" and draft.predicted == "One")
	Reply.draft(ui, guessed("New", { "New" }), 1002)
	check("a new guess does not take its place while you are there", draft.buf.text == "" and Reply.ghost(draft) == "New", draft.buf.text)
	ui.editing = nil
	Reply.draft(ui, guessed("New", { "New" }), 1003)
	check("the field you left empty takes the guess", draft.buf.text == "New" and draft.predicted == "New", draft.buf.text)

	-- The same after a send that went: its draft says `sent` until you type.
	ui = new_ui()
	draft = Reply.draft(ui, agent(5), 1000)
	draft.state, draft.last_sent = "sent", "yes"
	ui.editing = 5
	Reply.draft(ui, guessed("Go on"), 1001)
	check("after a send the hint shows too", draft.buf.text == "" and Reply.ghost(draft) == "Go on")
	ui.editing = nil
	Reply.draft(ui, guessed("Go on"), 1002)
	check("and fills the field you left empty", draft.buf.text == "Go on" and draft.predicted == "Go on", draft.buf.text)

	-- Taken with Tab and sent, it does not come back while omp still names it.
	ui = new_ui()
	draft = Reply.draft(ui, agent(5), 1000)
	ui.editing = 5
	Reply.draft(ui, guessed("Go on"), 1001)
	Reply.use_guess(draft)
	local taken = Reply.action(ui, draft, 3, 1002)
	ui.editing = nil
	Reply.on_ack(draft, { status = "sent", gen = "g", at = 1003, dispatch = { draft = taken.id } })
	Reply.draft(ui, guessed("Go on"), 1003)
	check("a guess you sent does not come back", draft.buf.text == "" and draft.state == "sent", draft.buf.text)

	-- The × passes a guess over, also one that came while you were there.
	ui = new_ui()
	draft = Reply.draft(ui, agent(5), 1000)
	ui.editing = 5
	Reply.draft(ui, guessed("One"), 1001)
	Reply.use_guess(draft)
	Reply.clear(draft)
	ui.editing = nil
	Reply.draft(ui, guessed("One"), 1002)
	check("a guess you took out does not come back", draft.buf.text == "", draft.buf.text)

	ui = new_ui()
	draft = Reply.draft(ui, guessed("One"), 1000)
	check("a field you are not in is filled, ready to send", draft.buf.text == "One" and draft.predicted == "One")
	ui.editing = 5
	Reply.draft(ui, guessed("One"), 1001)
	check("and keeps it when you go in", draft.buf.text == "One" and draft.predicted == "One")
end

do
	local draft = Reply.draft(new_ui(), agent(5), 1000)
	typed(draft, "héllo")
	Reply.key(draft, { name = "a", meta = true })
	local result, text = Reply.key(draft, { name = "x", meta = true })
	check("cmd+x gives cut and the cut text", result == "cut" and text == "héllo" and Reply.text(draft) == "", tostring(result) .. " " .. tostring(text))
	local none, nothing = Reply.key(draft, { name = "x", meta = true })
	check("cmd+x with no selection gives nothing", none == nil and nothing == nil)
end

-- Escape and enter.
do
	local ui = new_ui()
	local draft = Reply.draft(ui, agent(5), 1000)
	check("escape leaves", Reply.key(draft, { name = "escape" }) == "leave")
	typed(draft, "ab")
	check("enter types a newline", Reply.key(draft, { name = "enter" }, "newline", false) == nil and Reply.text(draft) == "ab\n")
end

-- The setting × pane size × Return chord matrix applies to every reply field.
for _, mode in { "auto", "send", "newline" } do
	for _, touch in { false, true } do
		for _, chord in { {}, { shift = true }, { meta = true } } do
			local draft = Reply.draft(new_ui(), agent(5), 1000)
			typed(draft, "hello")
			local key = table.clone(chord)
			key.name = "enter"
			local sends = chord.meta or (not chord.shift and (mode == "send" or (mode == "auto" and not touch)))
			local result = Reply.key(draft, key, mode, touch)
			check(mode .. "/" .. tostring(touch) .. "/" .. (if chord.meta then "cmd" elseif chord.shift then "shift" else "return"),
				if sends then result == "send" and Reply.text(draft) == "hello" else result == nil and Reply.text(draft) == "hello\n")
		end
	end
end

-- The pane-size guess for "auto": narrower than 65 cells or shorter than 25 rows is touch.
do
	local RK = require("../lib/return_key")
	check("touch: narrower than 65 cells", RK.touch(64, 40) and RK.touch(64, 25) and not RK.touch(65, 40))
	check("touch: shorter than 25 rows", RK.touch(120, 24) and RK.touch(65, 24) and not RK.touch(120, 25))
	check("touch: a roomy pane is not touch", not RK.touch(65, 25) and not RK.touch(200, 60))
end

-- ⌃1..⌃4 ask the block to send that quick reply at once; the typed text stays.
do
	local ui = new_ui()
	local draft = Reply.draft(ui, agent(5), 1000)
	typed(draft, "my own words")
	local asked = {
		Reply.key(draft, { name = "1", ctrl = true }) or "-",
		Reply.key(draft, { name = "3", ctrl = true }) or "-",
		Reply.key(draft, { name = "4", ctrl = true }) or "-",
	}
	check("ctrl+1..4 ask for that quick reply", table.concat(asked, ",") == "quick:1,quick:3,quick:4", table.concat(asked, ","))
	check("ctrl+5 is not a quick reply", Reply.key(draft, { name = "5", ctrl = true }) == nil)
	check("alt+1 is not a quick reply", Reply.key(draft, { name = "1", alt = true }) == nil)
	check("asking for a quick reply leaves the typed text and makes no action", Reply.text(draft) == "my own words" and draft.state == "draft" and ui.counter == 1)
	check("tab types nothing", Reply.key(draft, { name = "tab" }) == nil and Reply.key(draft, { name = "tab", shift = true }) == nil and Reply.text(draft) == "my own words")
end

-- A quick reply's send: its prompt goes and the typed text stays in the editor.
do
	local ui = new_ui()
	local draft = Reply.draft(ui, agent(5), 1000)
	typed(draft, "half a thought")
	local action = Reply.action(ui, draft, 3, 2000, ".")
	check("a quick send carries its prompt, not the typed text", action ~= nil and action.payload.text == "." and draft.sent_text == "." and draft.state == "sending")
	check("no second send while one is on its way", Reply.action(ui, draft, 3, 2001, "yes") == nil and ui.counter == 2)
	Reply.on_ack(draft, { status = "sent", gen = "g1", at = 2002 })
	check("sent keeps the typed text and remembers the prompt", Reply.text(draft) == "half a thought" and draft.state == "sent" and draft.last_sent == ".")

	local empty = Reply.draft(ui, agent(6), 1000)
	check("a quick send needs no typed text", Reply.action(ui, empty, 3, 2003, "yes") ~= nil)
	check("a blank prompt sends nothing", Reply.action(ui, Reply.draft(ui, agent(7), 1000), 3, 2004, "  ") == nil)
end

-- An answer of your own to a dialog: the typed text goes as act `answer`
-- with the question and step the card showed; `done` clears the field.
do
	local ui = new_ui()
	local draft = Reply.draft(ui, agent(5), 1000)
	typed(draft, "after the merge")
	local action = Reply.action(ui, draft, 3, 2000, nil, { question = "Push it?", step = "custom" })
	check(
		"an answer of your own is an answer act with its question and step",
		action ~= nil and action.act == "answer" and action.payload.text == "after the merge" and action.payload.question == "Push it?" and action.payload.step == "custom" and action.payload.draft == action.id
	)
	Reply.on_ack(draft, { status = "done", gen = "g1", at = 2001 })
	check("a done answer clears the field", Reply.text(draft) == "" and draft.state == "sent")
	local plain = Reply.action(ui, Reply.draft(ui, agent(6), 1000), 3, 2002, "yes")
	check("a send stays a send", plain ~= nil and plain.act == "send" and plain.payload.question == nil)
end

-- Moves and edits keep the text.
do
	local ui = new_ui()
	local draft = Reply.draft(ui, agent(5), 1000)
	typed(draft, "héllo 😀")
	Reply.key(draft, { name = "left", meta = true })
	Reply.key(draft, { name = "right", alt = true })
	Reply.key(draft, { name = "a", meta = true })
	Reply.key(draft, { name = "up", meta = true })
	check("moves keep the text", Reply.text(draft) == "héllo 😀")
end

-- The send action and the ids.
do
	local ui = new_ui()
	local draft = Reply.draft(ui, agent(5), 1000)
	typed(draft, "go on")
	local action = Reply.action(ui, draft, 3, 2000)
	check("the action carries the send shape", action ~= nil and action.act == "send" and action.gen == "g1" and action.pane == 5 and action.at == 2000)
	check("its id is roster pane, gen and counter", action ~= nil and action.id == "3.g1.1", action and action.id)
	check("its payload has the text and the draft id", action ~= nil and action.payload.text == "go on" and action.payload.draft == action.id)
	check("its identity is the draft's", action ~= nil and action.identity.pane == 5 and action.identity.session == 50 and action.identity.cwd == "/work/ledger-app")
	check("the draft is sending with that id", draft.state == "sending" and draft.id == action.id and ui.counter == 2)
	check("a second action while sending gives nothing", Reply.action(ui, draft, 3, 2001) == nil and ui.counter == 2)
	Reply.on_ack(draft, { status = "queued", gen = "g1", at = 1 })
	check("no action while queued", Reply.action(ui, draft, 3, 2002) == nil)
	Reply.on_ack(draft, { status = "confirming", gen = "g1", at = 1 })
	check("no action while confirming", Reply.action(ui, draft, 3, 2003) == nil and ui.counter == 2)

	local ids = {}
	local clash = false
	for n = 1, 40 do
		local other = Reply.draft(ui, agent(100 + n), 1000)
		typed(other, "x")
		local a = Reply.action(ui, other, 3, 3000)
		if ids[a.id] then clash = true end
		ids[a.id] = true
	end
	check("ids never repeat across counter values", not clash and ui.counter == 42)
	local other_gen = new_ui()
	other_gen.gen = "g2"
	local d2 = Reply.draft(other_gen, agent(5), 1000)
	typed(d2, "x")
	check("a new generation gives a new id for the same counter", Reply.action(other_gen, d2, 3, 1).id == "3.g2.1")
end

-- Every ack transition and its copy.
do
	local function sending()
		local ui = new_ui()
		local draft = Reply.draft(ui, agent(5), 1000)
		typed(draft, "go on")
		local action = Reply.action(ui, draft, 3, 2000)
		return draft, action.id
	end

	local draft = sending()
	Reply.on_ack(draft, { status = "queued", gen = "g1", at = 1 })
	check("queued sets the state", draft.state == "queued" and Reply.text(draft) == "go on")
	Reply.on_ack(draft, { status = "confirming", gen = "g1", at = 2 })
	check("confirming sets the state", draft.state == "confirming")
	Reply.on_ack(draft, { status = "sending", gen = "g1", at = 3 })
	check("sending sets the state", draft.state == "sending")
	Reply.on_ack(draft, { status = "sent", gen = "g1", at = 4 })
	check("sent clears the text and keeps last_sent", draft.state == "sent" and Reply.text(draft) == "" and draft.last_sent == "go on" and draft.detail == nil)

	local cases = {
		{ status = "not_sent", detail = nil, copy = "Not sent: the agent changed" },
		{ status = "not_sent", detail = "the agent is gone", copy = "Not sent: the agent is gone" },
		{ status = "not_delivered", detail = "the pane closed", copy = "Not delivered: the pane closed" },
		{ status = "unconfirmed", detail = nil, copy = "Delivery not confirmed" },
		{ status = "refused", detail = nil, copy = "Not sent: the agent changed" },
	}
	for _, case in cases do
		local failed = sending()
		Reply.on_ack(failed, { status = case.status, gen = "g1", at = 5, detail = case.detail })
		check(case.status .. " keeps the text", Reply.text(failed) == "go on" and failed.state == case.status and failed.last_sent == nil)
		check(case.status .. " says " .. case.copy, failed.detail == case.copy, tostring(failed.detail))
		check(case.status .. " is not retried: the state stays until the user sends again", failed.state == case.status)
		-- The user may send the kept text again with cmd+enter; that is a new action.
		local ui = new_ui()
		ui.counter = 9
		local again = Reply.action(ui, failed, 3, 6000)
		check(case.status .. " allows a send the user asks for", again ~= nil and again.payload.text == "go on" and again.id == "3.g1.9")
	end

	local failed = sending()
	Reply.on_ack(failed, { status = "unconfirmed", gen = "g1", at = 5 })
	typed(failed, "!")
	check("editing after a failed send makes a plain draft again", failed.state == "draft" and failed.detail == nil and Reply.text(failed) == "go on!")

	-- An ack for another id changes nothing.
	local mine, id = sending()
	local dispatch = { draft = "3.g1.99", pane = 5, identity = mine.identity, text_fp = "", deadline = 0, gen = "g1", state = "sent" }
	Reply.on_ack(mine, { status = "sent", gen = "g1", at = 9, dispatch = dispatch })
	check("an ack for another draft id changes nothing", mine.state == "sending" and Reply.text(mine) == "go on" and mine.last_sent == nil)
	dispatch.draft = id
	Reply.on_ack(mine, { status = "sent", gen = "g1", at = 9, dispatch = dispatch })
	check("an ack for its own draft id applies", mine.state == "sent")

	-- A draft that never sent takes no ack.
	local ui = new_ui()
	local idle = Reply.draft(ui, agent(9), 1000)
	typed(idle, "keep")
	Reply.on_ack(idle, { status = "sent", gen = "g1", at = 1 })
	check("an ack for a draft with no send changes nothing", idle.state == "draft" and Reply.text(idle) == "keep")

	-- Text typed while the send was in flight stays, without the text that went.
	local busy = sending()
	typed(busy, " more")
	Reply.on_ack(busy, { status = "sent", gen = "g1", at = 9, text = "go on" })
	check("text typed during the send stays", Reply.text(busy) == "more" and busy.last_sent == "go on" and busy.state == "sent")

	-- The sent text comes from the draft, not from the ack.
	local own = sending()
	check("the action stores the sent text", own.sent_text == "go on")
	typed(own, " more")
	Reply.on_ack(own, { status = "sent", gen = "g1", at = 9 })
	check("an ack without text keeps text typed during the send", Reply.text(own) == "more" and own.last_sent == "go on")
	local same = sending()
	Reply.on_ack(same, { status = "sent", gen = "g1", at = 9, text = "something else" })
	check("last_sent is the draft's sent text, and the editor clears", same.last_sent == "go on" and Reply.text(same) == "")
end

-- A send gate: the first send of a text arms it, the next one goes; an edit
-- disarms it, and so does the send itself.
do
	local ui = new_ui()
	local draft = Reply.draft(ui, agent(5), 1000)
	typed(draft, "!ls")
	check("gate: the first send arms and holds", Reply.arm(draft, "!ls", "runs as shell") and draft.armed ~= nil and draft.armed.said == "runs as shell")
	check("gate: the same text again goes", not Reply.arm(draft, "!ls", "runs as shell"))
	typed(draft, " -a")
	check("gate: an edit disarms, so the next send asks again", draft.armed == nil and Reply.arm(draft, "!ls -a", "runs as shell"))
	Reply.action(ui, draft, 3, 2000)
	check("gate: the send it let through clears it", draft.armed == nil)
end

-- Identity refresh.
do
	local ui = new_ui()
	local draft = Reply.draft(ui, agent(5, "idle", 100), 1000)
	typed(draft, "hi")
	local changed = agent(5, "working", 500)
	changed.cwd = "/work/raven-kit"
	changed.session = 77
	local again = Reply.draft(ui, changed, 1100)
	check("the draft is the same table on a second call", again == draft and Reply.text(again) == "hi")
	local id = draft.identity
	check("every call refreshes the identity", id.state == "working" and id.since == 500 and id.cwd == "/work/raven-kit" and id.session == 77 and id.pane == 5)
	local action = Reply.action(ui, draft, 3, 1200)
	check("the action carries the refreshed identity", action ~= nil and action.identity.session == 77 and action.identity.state == "working")
end

-- Drafts survive dump and restore.
do
	local ui = new_ui()
	local draft = Reply.draft(ui, agent(5), 1000)
	typed(draft, "héllo 😀")
	Reply.key(draft, { name = "enter", shift = true })
	typed(draft, "second")
	draft.last_sent = "earlier"
	local back = Reply.restore(Reply.dump(draft))
	check("a draft restores", back ~= nil and Reply.text(back) == "héllo 😀\nsecond" and back.pane == 5 and back.state == "draft" and back.last_sent == "earlier")
	check("the cursor and identity restore", back ~= nil and back.buf.cursor == draft.buf.cursor and back.identity.cwd == "/work/ledger-app" and back.identity.session == 50)
	check("a restored draft takes keys", back ~= nil and Reply.key(back, { name = "x", text = "x" }) == nil and Reply.text(back):sub(-1) == "x")

	for _, status in { "sending", "queued", "confirming" } do
		local flight = Reply.draft(new_ui(), agent(6), 1000)
		typed(flight, "go")
		local _action = Reply.action(new_ui(), flight, 3, 1)
		flight.state = status
		local restored = Reply.restore(Reply.dump(flight))
		check(status .. " restores unchanged with its id", restored ~= nil and restored.state == status and restored.id == flight.id and Reply.text(restored) == "go", tostring(restored and restored.state))
		check(status .. " restored still blocks a second send", restored ~= nil and Reply.action(new_ui(), restored, 3, 2) == nil)
	end

	local flying = Reply.draft(new_ui(), agent(8), 1000)
	typed(flying, "go")
	Reply.action(new_ui(), flying, 3, 1)
	typed(flying, " more")
	flying.last_sent = "earlier"
	local flown = Reply.restore(Reply.dump(flying))
	check("dump and restore keep sent_text and last_sent", flown ~= nil and flown.sent_text == "go" and flown.last_sent == "earlier" and Reply.text(flown) == "go more")
	Reply.on_ack(flown, { status = "sent", gen = "g1", at = 2 })
	check("a restored draft in flight keeps typed text on sent", flown.last_sent == "go" and Reply.text(flown) == "more")

	local cleared = Reply.draft(new_ui(), agent(9), 1000)
	cleared.last_sent, cleared.sent_text = "gone", "gone"
	local back2 = Reply.restore(Reply.dump(cleared))
	check("an empty draft keeps sent_text and last_sent", back2 ~= nil and back2.sent_text == "gone" and back2.last_sent == "gone" and Reply.text(back2) == "")

	local failed = Reply.draft(new_ui(), agent(7), 1000)
	typed(failed, "go")
	local ui2 = new_ui()
	Reply.action(ui2, failed, 3, 1)
	Reply.on_ack(failed, { status = "unconfirmed", gen = "g1", at = 2 })
	local restored = Reply.restore(Reply.dump(failed))
	check("a failed send restores with its detail", restored ~= nil and restored.state == "unconfirmed" and restored.detail == "Delivery not confirmed" and Reply.text(restored) == "go")

	for _, state in { "draft", "unconfirmed", "sending" } do
		local held = Reply.draft(new_ui(), agent(7), 1000)
		typed(held, "go on")
		held.state, held.id = state, "a"
		local cold = Reply.restore(Reply.dump(held, true)) :: any
		check("a reload while the cold cache holds the field's " .. state .. " message", cold.buf.text == "go on" and cold.state == (if state == "draft" then "failed" else state), cold.state)
		check("a field that nothing holds restores as it was (" .. state .. ")", (Reply.restore(Reply.dump(held)) :: any).state == state)
	end

	-- A reload while the step before a held message runs: the field says why
	-- once the step ends.
	do
		local ui3 = new_ui()
		local held = Reply.draft(ui3, agent(7), 1000)
		typed(held, "go on")
		local step = Reply.action(ui3, held, 9, 1000, "/compact")
		local cold = Reply.restore(Reply.dump(held, true)) :: any
		Reply.on_ack(cold, { status = "sent", gen = "g1", at = 1001, dispatch = { draft = step.id } })
		check("a message held behind a step says why after a reload", cold.buf.text == "go on" and cold.state == "failed" and cold.detail == "Not sent: Simul reloaded while it waited", cold.state)
		local own = Reply.draft(new_ui(), agent(7), 1000)
		typed(own, "go on")
		local sent = Reply.action(ui3, own, 9, 1000)
		local late = Reply.restore(Reply.dump(own, true)) :: any
		Reply.on_ack(late, { status = "sent", gen = "g1", at = 1001, dispatch = { draft = sent.id } })
		check("one that went before the reload is sent", late.state == "sent" and late.buf.text == "", late.state)
	end

	check("a string is not a draft", Reply.restore("x") == nil)
	check("nil is not a draft", Reply.restore(nil) == nil)
	check("a draft without text is not valid", Reply.restore({ pane = 1, identity = { pane = 1, cwd = "", state = "idle", since = 1 }, state = "draft" }) == nil)
	check("a draft without identity is not valid", Reply.restore({ pane = 1, text = "x", state = "draft" }) == nil)
	check("an unknown state is not valid", Reply.restore({ pane = 1, text = "x", state = "flying", identity = { pane = 1, cwd = "", state = "idle", since = 1 } }) == nil)
	check("a send in flight without an id is not valid", Reply.restore({ pane = 1, text = "x", state = "sending", identity = { pane = 1, cwd = "", state = "idle", since = 1 } }) == nil)
	local clamped = Reply.restore({ pane = 1, text = "ab", cursor = 99, state = "draft", identity = { pane = 1, cwd = "", state = "idle", since = 1 } })
	check("a saved cursor out of range still edits safely", clamped ~= nil and Reply.key(clamped, { name = "x", text = "x" }) == nil and Reply.text(clamped) == "abx", clamped and Reply.text(clamped))
end

-- omp's prediction in the field (Reply.sync): it fills an empty field, follows
-- the agent while unedited, never overwrites your own text, and does not come
-- back once cleared or sent.
do
	local function predicting(pane: number, prediction: string?, state: string?)
		local a = agent(pane, state)
		a.prediction = prediction
		return a
	end
	local ui = new_ui()
	local draft = Reply.draft(ui, predicting(11, "Go with the first one."), 1000)
	check("a prediction fills the empty field, marked as a guess", draft.buf.text == "Go with the first one." and draft.predicted == "Go with the first one." and Reply.typed(draft) == "")
	Reply.draft(ui, predicting(11, "Ship it."), 1001)
	check("an unedited guess follows the agent's new prediction", draft.buf.text == "Ship it." and draft.predicted == "Ship it.")
	Reply.draft(ui, predicting(11, nil, "working"), 1002)
	check("an unedited guess goes when the agent offers none (it works again)", draft.buf.text == "" and draft.predicted == nil)

	local own = Reply.draft(ui, predicting(12, "Ship it."), 1000)
	typed(own, " Now.")
	check("typing adds to the guess and makes it your own text", own.predicted == nil and own.buf.text == "Ship it. Now." and Reply.typed(own) == "Ship it. Now.")
	Reply.draft(ui, predicting(12, "Something else."), 1001)
	check("a new prediction never replaces your own text", own.buf.text == "Ship it. Now.")
	check("an edited guess sends with the edit", Reply.action(ui, own, 1, 1002).payload.text == "Ship it. Now.")

	local erased = Reply.draft(ui, predicting(18, "Ship it."), 1000)
	Reply.key(erased, { name = "backspace" })
	check("⌫ edits the guess one character at a time", erased.buf.text == "Ship it" and erased.predicted == nil)

	local moved = Reply.draft(ui, predicting(20, "Ship it."), 1000)
	Reply.key(moved, { name = "left" })
	check("a key that changes nothing keeps the guess a guess", moved.predicted == "Ship it." and moved.buf.text == "Ship it.")
	check("cmd+enter sends an unedited guess", Reply.key(moved, { name = "enter", meta = true }) == "send")

	local typed_first = Reply.draft(ui, predicting(13, nil), 1000)
	typed(typed_first, "mine")
	Reply.draft(ui, predicting(13, "Theirs."), 1001)
	check("a prediction never fills a field you typed in", typed_first.buf.text == "mine" and typed_first.predicted == nil)

	local cleared = Reply.draft(ui, predicting(14, "Ship it."), 1000)
	Reply.clear(cleared)
	Reply.draft(ui, predicting(14, "Ship it."), 1001)
	check("a cleared guess stays out while the agent offers it", cleared.buf.text == "" and cleared.predicted == nil)
	Reply.draft(ui, predicting(14, "Run the tests."), 1002)
	check("a new prediction fills the field again after a clear", cleared.buf.text == "Run the tests." and cleared.predicted == "Run the tests.")

	-- Keys that empty the field keep the guess out, as the × does; the empty
	-- field offers it as its placeholder and ⇥ puts it back (user,
	-- 2026-11-15: ⌘⌫ and the last ⌫ brought the guess straight back).
	local wiped = Reply.draft(ui, predicting(30, "Ship it."), 1000)
	Reply.key(wiped, { name = "backspace", meta = true })
	Reply.draft(ui, predicting(30, "Ship it."), 1001)
	check("⌘⌫ over the guess empties the field for good", wiped.buf.text == "" and wiped.predicted == nil and Reply.ghost(wiped) == "Ship it.", wiped.buf.text)
	Reply.key(wiped, { name = "tab" })
	check("⇥ in the empty field puts the guess back as a guess", wiped.buf.text == "Ship it." and wiped.predicted == "Ship it." and Reply.ghost(wiped) == nil)
	Reply.key(wiped, { name = "tab" })
	check("⇥ in a field with text changes nothing", wiped.buf.text == "Ship it." and wiped.predicted == "Ship it.")

	local erased_all = Reply.draft(ui, predicting(31, "Go."), 1000)
	Reply.key(erased_all, { name = "backspace" })
	Reply.draft(ui, predicting(31, "Go."), 1001)
	Reply.key(erased_all, { name = "backspace" })
	Reply.key(erased_all, { name = "backspace" })
	Reply.draft(ui, predicting(31, "Go."), 1002)
	check("⌫ of the last character leaves the field empty", erased_all.buf.text == "" and Reply.ghost(erased_all) == "Go.", erased_all.buf.text)

	local passed = Reply.draft(ui, predicting(32, nil), 1000)
	typed(passed, "mine")
	Reply.draft(ui, predicting(32, "Theirs."), 1001)
	Reply.key(passed, { name = "backspace", meta = true })
	Reply.draft(ui, predicting(32, "Theirs."), 1002)
	check("your own text emptied leaves the guess as a placeholder, not text", passed.buf.text == "" and Reply.ghost(passed) == "Theirs.", passed.buf.text)
	Reply.draft(ui, predicting(32, "Run the tests."), 1003)
	check("a new prediction fills the emptied field", passed.buf.text == "Run the tests." and passed.predicted == "Run the tests.")
	Reply.draft(ui, predicting(32, nil, "working"), 1004)
	check("no placeholder guess once omp offers none", Reply.ghost(passed) == nil)

	local sent = Reply.draft(ui, predicting(15, "Ship it."), 1000)
	local record = Reply.action(ui, sent, 1, 1000)
	check("the guess sends as it is", record ~= nil and record.payload.text == "Ship it.")
	Reply.draft(ui, predicting(15, "Ship it."), 1001)
	check("an unedited guess in flight stays as it is", sent.buf.text == "Ship it.")
	Reply.on_ack(sent, { status = "sent", gen = "w", at = 1002, dispatch = { draft = sent.id } })
	Reply.draft(ui, predicting(15, "Ship it."), 1003)
	check("a sent guess does not fill the field again", sent.buf.text == "" and sent.state == "sent")

	local stopping = Reply.draft(ui, predicting(16, nil, "working"), 1000)
	typed(stopping, "stop and do X")
	stopping.stopping = true
	Reply.draft(ui, predicting(16, "Other."), 1001)
	check("text held for interrupt and send is never replaced", stopping.buf.text == "stop and do X")
	Reply.clear(stopping)
	check("the × cancels interrupt and send", stopping.stopping == nil and stopping.buf.text == "")

	-- A command held for the turn's end (lib/commands.luau `check`) is kept
	-- like interrupt and send: no guess replaces it, × drops it, and a reload
	-- keeps its text but not its hold.
	local held = Reply.draft(ui, predicting(19, nil, "working"), 1000)
	typed(held, "/handoff")
	held.after_turn = true
	Reply.draft(ui, predicting(19, "Other."), 1001)
	check("a held command is never replaced by a guess", held.buf.text == "/handoff")
	local back = Reply.restore(Reply.dump(held))
	check("a reload keeps a held command's text, unsent", back ~= nil and back.after_turn == nil and back.buf.text == "/handoff")
	check("and says why it did not go", back ~= nil and back.state == "failed" and back.detail == "Not sent: Simul reloaded while it waited", back and back.detail)
	Reply.clear(held)
	check("the × drops a held command", held.after_turn == nil and held.buf.text == "")

	local saved = Reply.restore(Reply.dump(Reply.draft(new_ui(), predicting(17, "Ship it."), 1000)))
	check("a saved guess comes back as a guess", saved ~= nil and saved.predicted == "Ship it." and saved.buf.text == "Ship it.")
end

-- A command omp runs leaves the field at once, so the next text can be typed
-- while omp works on it; a failure brings it back to an empty field only.
do
	local function running(pane: number)
		local ui = new_ui()
		local draft = Reply.draft(ui, agent(pane), 1000)
		typed(draft, "/compact")
		local action = Reply.action(ui, draft, 3, 2000)
		local dispatch = { draft = action.id, command = { name = "compact" } }
		Reply.on_ack(draft, { status = "sending", gen = "g1", at = 1 })
		Reply.on_ack(draft, { status = "confirming", gen = "g1", at = 2, detail = "omp is compacting the context", dispatch = dispatch })
		return draft, dispatch, ui
	end

	local draft, dispatch, ui = running(30)
	check("a running command empties the field", draft.state == "confirming" and Reply.text(draft) == "" and draft.detail == "omp is compacting the context")
	typed(draft, "next step")
	Reply.on_ack(draft, { status = "confirming", gen = "g1", at = 3, detail = "Generating handoff…", dispatch = dispatch })
	check("a later confirming ack keeps the next text", Reply.text(draft) == "next step")
	Reply.on_ack(draft, { status = "sent", gen = "g1", at = 4, detail = "context compacted", dispatch = dispatch })
	check("the outcome keeps the next text", draft.state == "sent" and Reply.text(draft) == "next step" and draft.last_sent == "/compact")
	local own = agent(30)
	own.turn_started = draft.outcome_at + 0.9
	Reply.draft(ui, own, 2001)
	check("the command's own turn, begun before its outcome came, keeps the line", draft.detail == "context compacted")
	local reloaded = new_ui()
	reloaded.drafts["30"] = Reply.restore(Reply.dump(draft))
	local later = agent(30)
	later.turn_started = draft.outcome_at + 1
	local back = Reply.draft(reloaded, later, 2002)
	check("a turn after the outcome takes its line, also after a reload", back.state == "sent" and back.detail == nil and Reply.text(back) == "next step")

	local failed, fdispatch = running(31)
	Reply.on_ack(failed, { status = "failed", gen = "g1", at = 4, detail = "Compaction failed: Nothing to compact", dispatch = fdispatch })
	check("a failed command comes back to an empty field", failed.state == "failed" and Reply.text(failed) == "/compact")

	local typed_on, tdispatch = running(32)
	typed(typed_on, "keep me")
	Reply.on_ack(typed_on, { status = "failed", gen = "g1", at = 4, detail = "Compaction failed", dispatch = tdispatch })
	check("a failed command never replaces the next text", Reply.text(typed_on) == "keep me")
end

-- A working agent's send carries its delivery mode.
do
	local ui = new_ui()
	local draft = Reply.draft(ui, agent(21, "working"), 1000)
	typed(draft, "use the cache")
	local record = Reply.action(ui, draft, 1, 1000, nil, nil, "follow_up")
	check("the mode goes in the payload and stays on the draft", record ~= nil and record.payload.mode == "follow_up" and draft.mode == "follow_up")
	local back = Reply.restore(Reply.dump(draft))
	check("a saved send in flight keeps its mode", back ~= nil and back.mode == "follow_up")
end

-- A pasted image's token: the agent gets omp's mention, the field keeps its token
do
	local Images = require("../lib/images")
	local ui = new_ui()
	local draft = Reply.draft(ui, agent(7), 1000)
	Reply.insert(draft, "look " .. Images.attach(draft.buf, "look ", "/tmp/simul/a.png"))
	local back = Reply.restore(Reply.dump(draft))
	check("a saved draft keeps its images", back ~= nil and back.buf.images ~= nil and back.buf.images[1] == "/tmp/simul/a.png")
	local action = Reply.action(ui, draft, 1, 1001)
	check("the send names the image as omp's mention", action ~= nil and action.payload.text == "look @/tmp/simul/a.png " and action.payload.images == true, action and action.payload.text)
	Reply.on_ack(draft, { status = "sent", gen = "g1", at = 1002 })
	check("a sent reply empties the field and its images", draft.buf.text == "" and draft.buf.images == nil)
end

-- A steer or follow-up omp holds leaves the field for the pinned queue; the
-- field takes the next one; the newest held comes back with its Edit.
do
	local ui = new_ui()
	local draft = Reply.draft(ui, agent(5, "working"), 1000)
	typed(draft, "use the cache")
	local first = Reply.action(ui, draft, 3, 2000, nil, nil, "steer")
	typed(draft, " now")
	Reply.on_ack(draft, { status = "queued", gen = "g1", at = 2001, dispatch = { draft = first.id } })
	check("queued: the send is pinned and the field keeps only what was typed after it", draft.flights ~= nil and #draft.flights == 1 and draft.flights[1].text == "use the cache" and draft.flights[1].mode == "steer" and Reply.text(draft) == "now" and draft.state == "draft" and draft.id == nil)
	Reply.clear(draft)
	typed(draft, "then rerun")
	local second = Reply.action(ui, draft, 3, 2002, nil, nil, "follow_up")
	check("queued: the field sends again while omp holds the first", second ~= nil and second.id ~= first.id)
	Reply.on_ack(draft, { status = "queued", gen = "g1", at = 2003, dispatch = { draft = second.id } })
	check("queued: an empty field after the second", Reply.text(draft) == "" and #draft.flights == 2 and Reply.owns(draft, first.id) and Reply.owns(draft, second.id))
	check("queued: omp's Edit takes the steer back before the follow-up", Reply.newest_held(draft).id == first.id)
	check("queued: omp's order, steers first", Reply.queue_order(draft)[1].id == first.id and Reply.queue_order(draft)[2].id == second.id)
	local back = Reply.restore(Reply.dump(draft))
	check("queued: a reload keeps the queue", back ~= nil and back.flights ~= nil and #back.flights == 2 and back.flights[2].mode == "follow_up")
	Reply.on_ack(draft, { status = "done", gen = "g1", at = 2004, detail = "recalled", dispatch = { draft = second.id } })
	check("queued: the window's close of a recalled send leaves it to the recall", #draft.flights == 2)
	typed(draft, "typed")
	check("take: the recalled text comes before the typed text", Reply.take(draft, second.id) and Reply.text(draft) == "then rerun\ntyped" and #draft.flights == 1 and draft.buf.cursor == 10)
	Reply.on_ack(draft, { status = "sent", gen = "g1", at = 2005, dispatch = { draft = first.id } })
	check("sent: the transcript's receipt unpins it", draft.flights == nil and draft.last_sent == "use the cache")
	-- One that did not go through stays, says why, and is not the newest held.
	Reply.clear(draft)
	typed(draft, "third")
	local third = Reply.action(ui, draft, 3, 2006, nil, nil, "steer")
	Reply.on_ack(draft, { status = "queued", gen = "g1", at = 2007, dispatch = { draft = third.id } })
	Reply.on_ack(draft, { status = "not_delivered", gen = "g1", at = 2008, detail = "omp quit", dispatch = { draft = third.id } })
	check("failed: a queued send that failed says why", draft.flights[1].state == "not_delivered" and draft.flights[1].detail == "Not delivered: omp quit" and Reply.newest_held(draft) == nil)
	Reply.drop(draft, third.id)
	check("drop: the × takes it away", draft.flights == nil)
	-- A plain send to an idle agent keeps its text in the field until it shows.
	local idle = Reply.draft(ui, agent(6), 1000)
	typed(idle, "hello")
	local plain = Reply.action(ui, idle, 3, 2009)
	Reply.on_ack(idle, { status = "queued", gen = "g1", at = 2010, dispatch = { draft = plain.id } })
	check("plain: an idle agent's send is not pinned", idle.flights == nil and Reply.text(idle) == "hello" and idle.state == "queued")
end

-- A queued steer leaves an edit that reached into the sent text whole: only
-- typing on after it is cut from the field (`ok` typed over as `okay now`).
do
	local ui = new_ui()
	local draft = Reply.draft(ui, agent(5, "working"), 1000)
	typed(draft, "ok")
	local first = Reply.action(ui, draft, 3, 2000, nil, nil, "steer")
	draft.buf.anchor = 0
	typed(draft, "okay now")
	Reply.on_ack(draft, { status = "queued", gen = "g1", at = 2001, dispatch = { draft = first.id } })
	check("queued: a field typed over the sent text stays whole", draft.flights ~= nil and draft.flights[1].text == "ok" and Reply.text(draft) == "okay now", Reply.text(draft))
	Reply.clear(draft)
	typed(draft, "go")
	local second = Reply.action(ui, draft, 3, 2002, nil, nil, "follow_up")
	Reply.native(draft, { ev = "edit", from = 0, to = 2, len = 2, text = "go on" })
	Reply.on_ack(draft, { status = "queued", gen = "g1", at = 2003, dispatch = { draft = second.id } })
	check("queued: a native edit over the sent text stays whole", draft.flights[2].text == "go" and Reply.text(draft) == "go on", Reply.text(draft))
end

-- Taking out an image added after the sent text (its ×, Reply.replace) is no
-- edit of the sent text: the queued steer still cuts it from the field.
do
	local Images = require("../lib/images")
	local TextEdit = require("../lib/textedit")
	local ui = new_ui()
	local draft = Reply.draft(ui, agent(5, "working"), 1000)
	typed(draft, "check the cache")
	local sent = Reply.action(ui, draft, 3, 2000, nil, nil, "steer")
	typed(draft, " next")
	Reply.insert(draft, Images.attach(draft.buf, TextEdit.before(draft.buf), "/tmp/simul/a.png"))
	Reply.replace(draft, Images.without_token(draft.buf.text, 1))
	Reply.on_ack(draft, { status = "queued", gen = "g1", at = 2001, dispatch = { draft = sent.id } })
	check("queued: an image taken out after the send leaves only the new text", draft.flights[1].text == "check the cache" and string.match(Reply.text(draft), "^next%s*$") ~= nil, Reply.text(draft))
end

-- The × takes out the words only: images and long pastes added to a guess
-- stay, and with no words the field shows no ×.
do
	local Images = require("../lib/images")
	local Pastes = require("../lib/pastes")
	local TextEdit = require("../lib/textedit")
	local I, P = Images.ICON, Pastes.ICON
	local ui = new_ui()
	local a = agent(61)
	a.prediction = "Ship it."
	local draft = Reply.draft(ui, a, 1000)
	draft.buf.cursor = #"Ship it."
	draft.buf.images = { "/tmp/a.png", "/tmp/b.png" }
	draft.buf.pastes = { { text = "long paste" } }
	Reply.insert(draft, " " .. I .. "#1 " .. I .. "#2 " .. P .. "#1 ")
	check("clear: a guess with images is your text", draft.predicted == nil and Reply.has_words(draft))
	Reply.clear(draft)
	check("clear: the × keeps the images and pastes", Reply.text(draft) == I .. "#1 " .. I .. "#2 " .. P .. "#1 " and #draft.buf.images == 2 and #draft.buf.pastes == 1, Reply.text(draft))
	check("clear: only tokens left is no words", not Reply.has_words(draft))
	Reply.insert(draft, "and #3")
	check("clear: a plain #3 is words", Reply.has_words(draft))
	TextEdit.set(draft.buf, I .. "#01 ")
	check("clear: a token written #01 is words", Reply.has_words(draft))
	TextEdit.set(draft.buf, I .. "#1 " .. I .. "#9 ")
	check("clear: a token that names no image is words", Reply.has_words(draft))
	Reply.clear(draft)
	check("clear: the × takes out a token that names no image", Reply.text(draft) == I .. "#1 ", Reply.text(draft))
	draft.from_rewind = "rewound-key"
	Reply.insert(draft, "the prompt")
	Reply.clear(draft)
	check("clear: attachments left do not stand for a rewound prompt", draft.from_rewind == nil)
	local plain = Reply.draft(ui, agent(62), 1000)
	typed(plain, "plain")
	Reply.clear(plain)
	check("clear: a field of words empties", Reply.text(plain) == "")
end

-- A queued send's images come back with it, numbered after the field's own.
do
	local Images = require("../lib/images")
	local I = Images.ICON
	local ui = new_ui()
	local draft = Reply.draft(ui, agent(5, "working"), 1000)
	draft.buf.text, draft.buf.cursor, draft.buf.images = "see " .. I .. "#1", 6, { "/tmp/a.png" }
	local sent = Reply.action(ui, draft, 3, 2000, nil, nil, "steer")
	Reply.on_ack(draft, { status = "queued", gen = "g1", at = 2001, dispatch = { draft = sent.id } })
	check("images: a pinned send keeps its images", draft.flights[1].images ~= nil and draft.flights[1].images[1] == "/tmp/a.png" and draft.buf.images == nil)
	draft.buf.text, draft.buf.images = "and " .. I .. "#1", { "/tmp/b.png" }
	Reply.take(draft, sent.id)
	check("images: the tokens are numbered after the field's", Reply.text(draft) == "see " .. I .. "#2\nand " .. I .. "#1" and draft.buf.images[1] == "/tmp/b.png" and draft.buf.images[2] == "/tmp/a.png", Reply.text(draft))
end

-- The prompt a rewind gave back to omp's composer (Reply.sync_rewound): it
-- fills an empty field, follows omp while unedited, never overwrites your own
-- text, and does not come back once edited, cleared or sent. The card's own
-- resend (lib/resend.luau) keeps its edited text and goes once omp gave the
-- message back.
do
	local function rewound(pane: number, text: string?, prediction: string?)
		local a = agent(pane)
		a.rewound, a.prediction = text, prediction
		return a
	end
	local ui = new_ui()
	local draft = Reply.draft(ui, rewound(40, nil), 1000)
	Reply.draft(ui, rewound(40, "Fix the parser"), 1001)
	check("rewound: the prompt fills the empty field as your text", draft.buf.text == "Fix the parser" and draft.rewound == "Fix the parser" and Reply.typed(draft) == "Fix the parser")
	Reply.draft(ui, rewound(40, nil), 1002)
	check("rewound: the field empties when omp's composer lets it go", draft.buf.text == "" and draft.rewound == nil)

	local edited = Reply.draft(ui, rewound(41, "Fix the parser"), 1000)
	typed(edited, " now")
	check("rewound: an edit makes it your text", edited.rewound == nil and edited.buf.text == "Fix the parser now")
	Reply.draft(ui, rewound(41, nil), 1001)
	check("rewound: your edit stays when omp lets the prompt go", edited.buf.text == "Fix the parser now")

	local cleared = Reply.draft(ui, rewound(42, "Fix the parser"), 1000)
	Reply.clear(cleared)
	Reply.draft(ui, rewound(42, "Fix the parser"), 1001)
	check("rewound: a cleared prompt stays out while omp holds it", cleared.buf.text == "")
	Reply.draft(ui, rewound(42, nil), 1002)
	Reply.draft(ui, rewound(42, "Fix the parser"), 1003)
	check("rewound: the next rewind fills it again", cleared.buf.text == "Fix the parser" and cleared.rewound == "Fix the parser")

	local own = Reply.draft(ui, rewound(43, nil), 1000)
	typed(own, "mine")
	Reply.draft(ui, rewound(43, "Fix the parser"), 1001)
	check("rewound: a rewind in the pane never overwrites your text", own.buf.text == "mine" and own.rewound == nil)

	local Resend = require("../lib/resend")
	local Rewound = require("../lib/rewound")
	local asked = Reply.draft(ui, rewound(44, nil), 1000)
	typed(asked, "mine")
	Resend.start(asked, "Fix the parser", "1.000")
	check("resend: the message goes above your text", asked.buf.text == "Fix the parser\nmine", asked.buf.text)
	Resend.cancel(asked)
	check("resend: Cancel gives the field back", asked.buf.text == "mine" and asked.resend == nil, asked.buf.text)
	Resend.start(asked, "Fix the parser", "turn-1")
	asked.buf.text = "Fix the parser now"
	local loaded = Reply.restore(Reply.dump(asked)) :: any
	local row = loaded.flights and loaded.flights[1]
	check("resend: a reload keeps the reply the edit set aside in a row", loaded.buf.text == "Fix the parser now" and #(loaded.flights or {}) == 1 and row.text == "mine" and row.state == "not_sent", row and row.text)
	loaded.buf.text = "second"
	Resend.start(loaded, "Fix the parser", "turn-1")
	loaded.buf.text = "third"
	local twice = Reply.restore(Reply.dump(loaded)) :: any
	check("resend: the row of a second reload has its own id", #twice.flights == 2 and twice.flights[1].id ~= twice.flights[2].id
		and twice.flights[2].text == "second" and Reply.dump(loaded).flights[2].id == twice.flights[2].id)
	check("resend: the save changes nothing in the field's own draft", asked.flights == nil and asked.resend ~= nil)
	for _, case in { { "", "Not sent, it closed: mine" }, { "Fix the parser", "Not sent, it closed: mine" },
		{ "Fix it now", "Not sent, it closed: Fix it now (and 1 more)" }, { "Fix the parser\nmine", "Not sent, it closed: mine" } } do
		asked.buf.text = case[1]
		check("resend: a close names the reply under the edit once: " .. case[1], Reply.unsent(asked, "it closed") == case[2], Reply.unsent(asked, "it closed"))
	end
	asked.buf.text = "Fix the parser\nmine"
	check("resend: a reply the edit still holds makes no row", Reply.dump(asked).flights == nil)
	Resend.cancel(asked)
	Resend.start(asked, "Fix the parser", "1.000")
	typed(asked, " now")
	Reply.draft(ui, rewound(44, "Fix the parser"), 1001)
	check("resend: a rewind in the pane meanwhile leaves the edit alone", asked.buf.text == "Fix the parser now\nmine" and asked.resend ~= nil and asked.resend.ready == nil, asked.buf.text)
	Reply.draft(ui, rewound(44, nil), 1001)
	asked.resend.going, asked.rewinding = 1002, 1002
	check("resend: nothing else sends while omp rewinds", Reply.action(ui, asked, 1, 1003) == nil)
	Reply.draft(ui, rewound(44, "Fix the parser"), 1004)
	check("resend: omp's message back readies the edit, the field untouched", asked.resend.ready == true and asked.rewinding == nil and asked.buf.text == "Fix the parser now\nmine" and asked.from_rewind ~= nil, asked.buf.text)
	Resend.cancel(asked)
	check("resend: a going resend cannot be cancelled", asked.resend ~= nil)
	asked.resend = nil
	asked.resending = true
	local resent = Reply.action(ui, asked, 1, 1005)
	check("resend: the edit goes in place of omp's copy, checked as a resend", resent ~= nil and resent.payload.text == "Fix the parser now\nmine" and resent.payload.rewound == Rewound.key("Fix the parser", nil) and resent.payload.resend == true, resent and resent.payload.rewound)

	-- Cancel puts back a field's attachments and its link to a pane rewind,
	-- whatever the edit did (× drops attachments).
	local linked = Reply.draft(ui, rewound(60, "Rename the module"), 1000)
	linked.buf.pastes = { { text = "long paste" } }
	local key = linked.from_rewind
	Resend.start(linked, "Fix the parser", "2.000")
	Reply.clear(linked)
	Resend.cancel(linked)
	check("resend: Cancel restores the field, its pastes and its link", linked.buf.text == "Rename the module" and linked.rewound == "Rename the module" and linked.from_rewind == key and linked.buf.pastes ~= nil and #linked.buf.pastes == 1, linked.buf.text)

	-- The "edited" mark stands for the one turn the resend began.
	Resend.sent(61, "Fix the parser now", 2000)
	check("resend: its turn reads edited", Resend.edited(61, { items = {}, omitted = 0, whole = true, prompt = "Fix the parser now", started = 2001 }))
	check("resend: a later turn with the same words does not", not Resend.edited(61, { items = {}, omitted = 0, whole = true, prompt = "Fix the parser now", started = 2400 }))

	local late = Reply.draft(ui, rewound(45, nil), 1000)
	Resend.start(late, "Fix the parser", "1.000")
	late.resend.going, late.rewinding = 1000, 1000
	Reply.draft(ui, rewound(45, nil), 1020)
	check("resend: no rewind after REWIND_WAIT_S fails with the edit kept", late.rewinding == nil and late.resend.going == nil and late.state == "failed" and late.buf.text == "Fix the parser", late.detail)

	local guess = Reply.draft(ui, rewound(46, nil, "Ship it."), 1000)
	Reply.draft(ui, rewound(46, "Fix the parser"), 1001)
	check("rewound: the prompt takes the guess's place", guess.buf.text == "Fix the parser" and guess.predicted == nil and guess.rewound == "Fix the parser")

	local sent = Reply.draft(ui, rewound(47, "Fix the parser"), 1000)
	local action = Reply.action(ui, sent, 1, 1001)
	check("rewound: it sends as it stands, standing for omp's copy", action ~= nil and action.payload.text == "Fix the parser" and type(action.payload.rewound) == "string")
	Reply.on_ack(sent, { status = "sent", gen = "g1", at = 1002 })
	Reply.draft(ui, rewound(47, "Fix the parser"), 1003)
	check("rewound: a sent prompt does not come back before omp lets it go", sent.buf.text == "" and sent.rewound == nil, sent.buf.text)
	typed(sent, "next")
	check("rewound: the next text stands for nothing", Reply.action(ui, sent, 1, 1004).payload.rewound == nil)

	local quick = Reply.draft(ui, rewound(49, "Fix the parser"), 1000)
	local reply = Reply.action(ui, quick, 1, 1001, "continue")
	check("rewound: a quick reply leaves omp's copy alone", reply ~= nil and reply.payload.rewound == nil and quick.buf.text == "Fix the parser" and quick.rewound == nil)

	local edited_send = Reply.draft(ui, rewound(50, "Fix the parser"), 1000)
	typed(edited_send, " now")
	check("rewound: an edited prompt still stands for omp's copy", Reply.action(ui, edited_send, 1, 1001).payload.rewound == action.payload.rewound)

	local emptied = Reply.draft(ui, rewound(51, "Fix the parser"), 1000)
	Reply.clear(emptied)
	typed(emptied, "other words")
	check("rewound: a cleared field's new text stands for nothing", Reply.action(ui, emptied, 1, 1001).payload.rewound == nil)

	local saved = Reply.restore(Reply.dump(Reply.draft(ui, rewound(48, "Fix the parser"), 1000)))
	check("rewound: a reload keeps the link", saved ~= nil and saved.rewound == "Fix the parser" and saved.from_rewind == action.payload.rewound)
end

-- omp's guesses (Agent.guesses, user 2026-12-14): the × on a guess offers the
-- next as the empty field's ghost, the take puts it in, the chevron steps on,
-- the last wraps to the first, and ⇥ ⇧⇥ step through a guess in the field.
do
	local A, B, C = "Migrate now.", "Show me both paths.", "Wait for the port."
	local function guessing(pane: number, list: { string }?, prediction: string?)
		local a = agent(pane)
		a.prediction = prediction or (if list ~= nil then list[1] else nil)
		a.guesses = list
		return a
	end
	local ui = new_ui()
	local d = Reply.draft(ui, guessing(60, { A, B, C }), 1000)
	check("guesses: the first fills the field as a guess", d.buf.text == A and d.predicted == A and Reply.guess_count(d) == 3 and Reply.guess_at(d) == 1)
	Reply.clear(d)
	check("guesses: the × passes the guess over and offers the next", d.buf.text == "" and d.predicted == nil and Reply.ghost(d) == B and Reply.guess_at(d) == 2)
	Reply.draft(ui, guessing(60, { A, B, C }), 1001)
	check("guesses: the offer stays while omp offers the same guesses", d.buf.text == "" and Reply.ghost(d) == B)
	check("guesses: next steps the offer", Reply.step_guess(d, 1) and Reply.ghost(d) == C and d.buf.text == "")
	Reply.step_guess(d, 1)
	check("guesses: the last wraps to the first", Reply.ghost(d) == A and Reply.guess_at(d) == 1)
	check("guesses: take puts the offer in the field as a guess", Reply.use_guess(d) and d.buf.text == A and d.predicted == A and Reply.ghost(d) == nil)
	Reply.draft(ui, guessing(60, { A, B, C }), 1002)
	check("guesses: a taken guess stays in the field", d.buf.text == A and d.predicted == A)
	Reply.step_guess(d, 1)
	Reply.draft(ui, guessing(60, { A, B, C }), 1003)
	check("guesses: a later guess in the field stays while the set is the same", d.buf.text == B and d.predicted == B)
	local record = Reply.action(ui, d, 1, 1004)
	check("guesses: a later guess sends as it is", record ~= nil and record.payload.text == B)
	Reply.on_ack(d, { status = "sent", gen = "w", at = 1005, dispatch = { draft = d.id } })
	Reply.draft(ui, guessing(60, { A, B, C }), 1006)
	check("guesses: a sent guess does not fill the field again", d.buf.text == "" and d.state == "sent")

	-- A new set starts at its first guess.
	local fresh = Reply.draft(ui, guessing(61, { A, B, C }), 1000)
	Reply.clear(fresh)
	Reply.step_guess(fresh, 1)
	Reply.draft(ui, guessing(61, { "Run the tests.", "Ship it." }), 1001)
	check("guesses: a new set fills the empty field with its first", fresh.buf.text == "Run the tests." and fresh.predicted == "Run the tests." and Reply.guess_at(fresh) == 1)
	Reply.draft(ui, guessing(61, nil, nil), 1002)
	check("guesses: none once omp offers none", fresh.buf.text == "" and Reply.ghost(fresh) == nil and Reply.guess_count(fresh) == 0)

	-- One guess: the × leaves it as the offer, and take brings it back.
	local one = Reply.draft(ui, guessing(62, nil, A), 1000)
	Reply.clear(one)
	check("guesses: with one guess the × offers it again", Reply.ghost(one) == A and Reply.guess_count(one) == 0 and not Reply.step_guess(one, 1))
	check("guesses: take brings the one guess back", Reply.use_guess(one) and one.buf.text == A and one.predicted == A)

	-- The guesses come after the ghost (the feed's 2-second watch).
	local late = Reply.draft(ui, guessing(63, nil, A), 1000)
	Reply.draft(ui, guessing(63, { A, B, C }), 1001)
	check("guesses: guesses that come later keep the field's guess", late.buf.text == A and late.predicted == A and Reply.guess_count(late) == 3)
	Reply.clear(late)
	check("guesses: and the × then offers the next", Reply.ghost(late) == B)
	local odd = Reply.draft(ui, guessing(64, { B, C }, A), 1000)
	check("guesses: a list that does not start with omp's guess is not taken", odd.buf.text == A and Reply.guess_count(odd) == 0)

	-- An edit is no pass: emptied, the field offers the guess you edited.
	local edited = Reply.draft(ui, guessing(65, { A, B, C }), 1000)
	Reply.step_guess(edited, 1)
	Reply.key(edited, { name = "backspace" })
	check("guesses: an edit makes a later guess your text", edited.predicted == nil and edited.buf.text == string.sub(B, 1, -2))
	Reply.draft(ui, guessing(65, { A, B, C }), 1001)
	check("guesses: the same set never replaces your text", edited.buf.text == string.sub(B, 1, -2))
	Reply.key(edited, { name = "backspace", meta = true })
	check("guesses: emptied, the field offers the guess you edited", edited.buf.text == "" and Reply.ghost(edited) == B)
	local own = Reply.draft(ui, guessing(66, nil, nil), 1000)
	typed(own, "mine")
	Reply.draft(ui, guessing(66, { A, B, C }), 1001)
	Reply.clear(own)
	check("guesses: your own text cleared offers the first guess", Reply.ghost(own) == A)

	-- ⇥ takes the offer; on a guess in the field ⇥ and ⇧⇥ step it.
	local keyed = Reply.draft(ui, guessing(67, { A, B, C }), 1000)
	Reply.key(keyed, { name = "tab" })
	check("guesses: ⇥ on a guess in the field puts the next there", keyed.buf.text == B and keyed.predicted == B)
	Reply.key(keyed, { name = "tab", shift = true })
	Reply.key(keyed, { name = "tab", shift = true })
	check("guesses: ⇧⇥ steps back, past the first to the last", keyed.buf.text == C and keyed.predicted == C)
	Reply.clear(keyed)
	check("guesses: the × after the last offers the first", Reply.ghost(keyed) == A)
	Reply.key(keyed, { name = "tab" })
	check("guesses: ⇥ in the empty field takes the offer", keyed.buf.text == A and keyed.predicted == A)
	Reply.clear(keyed)
	Reply.key(keyed, { name = "tab", shift = true })
	check("guesses: ⇧⇥ in the empty field takes the guess before the offer", keyed.buf.text == A and keyed.predicted == A, keyed.buf.text)

	-- A list that drops the field's guess takes it out; a shorter one keeps the offer in range.
	local D = "Run it on a copy."
	local shrunk = Reply.draft(ui, guessing(68, { A, B, C }), 1000)
	Reply.step_guess(shrunk, 1)
	Reply.draft(ui, guessing(68, { A, D }), 1001)
	check("guesses: a guess the new list no longer holds goes back to the first", shrunk.buf.text == A and shrunk.predicted == A and Reply.guess_at(shrunk) == 1)
	Reply.step_guess(shrunk, 1)
	Reply.draft(ui, guessing(68, { A, D, B }), 1002)
	check("guesses: a guess the new list still holds stays, at its new place", shrunk.buf.text == D and Reply.guess_at(shrunk) == 2)
	local offer = Reply.draft(ui, guessing(69, { A, B, C }), 1000)
	Reply.clear(offer)
	Reply.step_guess(offer, 1)
	Reply.draft(ui, guessing(69, { A, D }), 1001)
	check("guesses: an offer the new list no longer holds goes back to the first", Reply.ghost(offer) == A and Reply.guess_at(offer) == 1 and Reply.guess_count(offer) == 2)

	-- An unscoped guess cannot survive a reload.
	local saved = Reply.restore(Reply.dump(Reply.draft(ui, guessing(70, { A, B, C }), 1000)))
	check("guesses: a saved guess comes back as a guess", saved ~= nil and saved.predicted == A)
	local reloaded = new_ui()
	reloaded.drafts["70"] = saved
	Reply.draft(reloaded, guessing(70, nil, nil), 1001)
	check("guesses: a saved guess goes once omp offers none", saved.buf.text == "" and saved.predicted == nil)

	-- A missing ghost, a missing feed and an occupied pane are different
	-- from the conversation moving on.
	local card = guessing(72, { A, B, C })
	card.omp_session, card.guess_turn = "session", "answer"
	local chosen = Reply.draft(ui, card, 1000)
	Reply.step_guess(chosen, 1)
	card.guesses = nil
	Reply.draft(ui, card, 1001)
	check("a stale feed does not remove the selected alternative", chosen.buf.text == B and Reply.guess_count(chosen) == 3)
	card.guess_turn = nil
	Reply.draft(ui, card, 1001)
	check("the first ghost cannot confirm a selected alternative", chosen.buf.text == "" and Reply.ghost(chosen) == nil)
	card.guess_turn = "answer"
	Reply.draft(ui, card, 1001)
	check("the same answer restores the selected alternative", chosen.predicted == B and Reply.guess_count(chosen) == 3)
	card.prediction, card.state = nil, "working"
	Reply.draft(ui, card, 1002)
	check("a working agent offers nothing", chosen.buf.text == "" and Reply.ghost(chosen) == nil)
	card.state, card.guess_blocked = "idle", true
	Reply.draft(ui, card, 1003)
	check("the pane's own text wins", chosen.buf.text == "" and Reply.ghost(chosen) == nil)
	card.guess_blocked, card.sleep = nil, "asleep"
	ui.drafts["72"] = Reply.restore(Reply.dump(chosen))
	chosen = Reply.draft(ui, card, 1004)
	check("sleep and reload do not imply an empty omp composer", chosen.buf.text == "" and Reply.ghost(chosen) == nil)
	card.guess_blocked, card.sleep = false, nil
	Reply.draft(ui, card, 1004)
	check("the selected alternative returns on the same turn after compaction", chosen.predicted == B and chosen.buf.text == B)
	Reply.clear(chosen)
	card.guessed = true
	Reply.draft(ui, card, 1005)
	check("a folder match cannot supply a hint", Reply.ghost(chosen) == nil)
	card.guessed = nil
	Reply.draft(ui, card, 1006)
	check("the exact match recovers the cleared hint", Reply.ghost(chosen) == C)
	card.guess_turn, card.prediction, card.guesses = "next", A, { A, B }
	Reply.draft(ui, card, 1007)
	check("a new turn can offer the same first guess again", chosen.predicted == A and chosen.buf.text == A and Reply.guess_at(chosen) == 1)
	card.prediction, card.guesses, card.omp_session = nil, nil, "another"
	Reply.draft(ui, card, 1008)
	check("a new session with the same answer id has no hint", chosen.buf.text == "" and Reply.ghost(chosen) == nil)
	card.prediction, card.guesses = B, { B, C }
	Reply.draft(ui, card, 1009)
	Reply.insert(chosen, " Please.")
	card.prediction, card.guesses = nil, nil
	Reply.draft(ui, card, 1010)
	check("a missing ghost never overwrites edited text", chosen.buf.text == B .. " Please." and chosen.predicted == nil)
	card.guess_turn = ""
	Reply.draft(ui, card, 1011)
	Reply.clear(chosen)
	check("a rewind leaves no abandoned guesses under the edit", Reply.ghost(chosen) == nil)

	local early = guessing(73, { A, C })
	early.omp_session, early.guess_turn = "s", "old"
	local pending = Reply.draft(ui, early, 1000)
	early.guess_turn, early.prediction, early.guesses = nil, B, nil
	Reply.draft(ui, early, 1001)
	check("a live new ghost beats the previous saved answer", pending.predicted == B and Reply.guess_count(pending) == 0)
	Reply.clear(pending)
	early.guess_turn, early.prediction = "new", nil
	Reply.draft(ui, early, 1002)
	check("confirmation alone does not restore an unconfirmed guess", pending.buf.text == "" and Reply.ghost(pending) == nil)
	local next_ui = new_ui()
	next_ui.drafts["73"] = Reply.restore(Reply.dump(pending))
	early.prediction, early.guess_turn = B, "later"
	check("a reload never applies an early × to a later answer", Reply.draft(next_ui, early, 1003).predicted == B)
	early.guess_turn = "new"
	Reply.draft(ui, early, 1003)
	check("the next live reading respects × before turn confirmation", pending.buf.text == "" and Reply.ghost(pending) == B)
	early.guess_turn = nil
	Reply.draft(ui, early, 1004)
	check("an identical live guess before confirmation respects ×", pending.buf.text == "" and Reply.ghost(pending) == B)

	-- No stepping while a guess is on its way: the send holds its text.
	local flying = Reply.draft(ui, guessing(71, { A, B, C }), 1000)
	Reply.action(ui, flying, 1, 1001)
	Reply.key(flying, { name = "tab" })
	check("guesses: ⇥ leaves a guess in flight as sent", flying.buf.text == A and Reply.guess_count(flying) == 0 and not Reply.step_guess(flying, 1))
end

-- A rewind from the card fills the field at once; the linked copy waits for
-- the window, then follows omp's composer; Undo takes an untouched copy out.
do
	local ui = new_ui()
	local a = agent(80)
	local draft = Reply.draft(ui, a, 1000)
	Reply.fill_rewound(draft, "fix the bug", "s1", 1000, true)
	check("fill_rewound: an empty field takes the message", draft.buf.text == "fix the bug" and draft.rewound == "fix the bug")
	Reply.draft(ui, a, 1005)
	check("fill_rewound: it stays while the window has not read omp's composer", draft.buf.text == "fix the bug")
	a.rewound, a.rewound_in = "fix the bug", "s1"
	Reply.draft(ui, a, 1006)
	a.rewound = nil
	Reply.draft(ui, a, 1007)
	check("fill_rewound: once linked, it leaves with omp's composer", draft.buf.text == "")

	local late = Reply.draft(ui, agent(81), 1000)
	Reply.fill_rewound(late, "go on", "s1", 1000, true)
	Reply.draft(ui, agent(81), 1000 + 11)
	check("fill_rewound: a link the window never makes ends after ARM_S", late.buf.text == "")

	local own = Reply.draft(ui, agent(82), 1000)
	typed(own, "mine")
	check("fill_rewound: a field with your text keeps it", not Reply.fill_rewound(own, "go on", "s1", 1000, false) and own.buf.text == "mine")

	local again = Reply.draft(ui, agent(84), 1000)
	Reply.fill_rewound(again, "second", "s1", 1000, true)
	check("fill_rewound: a second rewind replaces the first one's untouched message",
		Reply.fill_rewound(again, "first", "s1", 1001, true) and again.buf.text == "first" and again.rewound == "first")

	local kept = Reply.draft(ui, agent(83), 1000)
	Reply.fill_rewound(kept, "go on", "s1", 1000, false)
	Reply.draft(ui, agent(83), 1020)
	check("fill_rewound: a copy omp's composer does not hold stays", kept.buf.text == "go on" and kept.rewound == nil)
	Reply.unfill_rewound(kept, "go on")
	check("unfill_rewound: Undo takes the untouched copy out", kept.buf.text == "")
	typed(kept, "go on!")
	Reply.unfill_rewound(kept, "go on")
	check("unfill_rewound: an edited copy stays", kept.buf.text == "go on!")
	local back = Reply.draft(ui, agent(85), 1000)
	Reply.fill_rewound(back, "go on", "s1", 1000, false)
	typed(back, "!")
	Reply.key(back, { name = "backspace" })
	Reply.unfill_rewound(back, "go on")
	check("unfill_rewound: a copy edited back to the same words is yours and stays", back.buf.text == "go on")
end

-- A refused command comes back with its pastes and images, and a queued send
-- typed on before its ack keeps its image list.
do
	local Pastes = require("../lib/pastes")
	local Images = require("../lib/images")
	local files = {}
	Pastes.set_dir("/p")
	Pastes.use_fs({ exists = function(p) return files[p] ~= nil end, write = function(p, t) files[p] = t end, read = function(p) return files[p] end })
	local ui = new_ui()
	local draft = Reply.draft(ui, agent(90), 1000)
	local token = Pastes.attach(draft.buf, string.rep("log line\n", 20), 1000, 1, "g1")
	local typed_text = "/btw " .. token .. " " .. Images.ICON .. "#1"
	draft.buf.text, draft.buf.cursor, draft.buf.images = typed_text, utf8.len(typed_text), { "/tmp/shot.png" }
	local record = Reply.action(ui, draft, 9, 1000, nil, nil, "steer")
	local dispatch = { draft = record.id, command = "btw" }
	Reply.on_ack(draft, { status = "confirming", gen = "g1", at = 1001, dispatch = dispatch })
	Reply.on_ack(draft, { status = "failed", gen = "g1", at = 1004, detail = "omp refused", dispatch = dispatch })
	local again = Reply.action(ui, draft, 9, 1010, nil, nil, "steer")
	check("command refused: the retry holds the paste and the image", again ~= nil and again.payload.text == record.payload.text
		and string.find(again.payload.text, "log line", 1, true) ~= nil and string.find(again.payload.text, "@/tmp/shot.png", 1, true) ~= nil, again and again.payload.text)

	local queued = Reply.draft(ui, agent(91, "working"), 1000)
	queued.buf.text, queued.buf.cursor, queued.buf.images = "see " .. Images.ICON .. "#1", 6, { "/tmp/a.png" }
	local sent = Reply.action(ui, queued, 9, 1000, nil, nil, "steer")
	Reply.insert(queued, " next")
	Reply.on_ack(queued, { status = "queued", gen = "g1", at = 1001, dispatch = { draft = sent.id } })
	local flight = queued.flights[1]
	check("queued and typed on: the flight keeps its images", Images.expand(flight.text, flight.images) == sent.payload.text, Images.expand(flight.text, flight.images))

	-- A long paste goes as its text, or as a path of this machine.
	for mode, path in { wrapped = false, inline = false, file = true } do
		local pasted = Reply.draft(ui, agent(92), 1000)
		Reply.replace(pasted, "")
		pasted.state, pasted.buf.pastes = "draft", nil
		Reply.insert(pasted, Pastes.attach(pasted.buf, string.rep("log line\n", 20), 1000, 2, "g1") :: string)
		Pastes.set_mode(pasted.buf, 1, mode)
		local went = Reply.action(ui, pasted, 9, 1000)
		check("a paste as " .. mode .. (if path then " names a file of this machine" else " names no file"), went ~= nil
			and (went.payload.images == true) == path and (string.find(went.payload.text, "log line", 1, true) == nil) == path, went and went.payload.text)
	end
end

-- A rewind from the card to a message with images: the card says omp drops
-- them; a message with attachment markers stays in omp's field.
do
	local ui = new_ui()
	local draft = Reply.draft(ui, agent(92), 1000)
	check("fill_rewound: images dropped, the words fill and the mark says so", Reply.fill_rewound(draft, "look", "s", 1000, true, true)
		and draft.buf.text == "look" and draft.armed ~= nil and string.find(draft.armed.said, "images", 1, true) ~= nil)
	Reply.unfill_rewound(draft, "look")
	check("fill_rewound: Undo ends the warning", draft.armed == nil and draft.buf.text == "")
	local marked = Reply.draft(ui, agent(93), 1000)
	check("fill_rewound: a marker text stays in omp's field", not Reply.fill_rewound(marked, "[Image #1] what?", "s", 1000, true)
		and marked.buf.text == "" and marked.armed ~= nil and marked.from_rewind == nil)
	local plain = Reply.draft(ui, agent(94), 1000)
	check("fill_rewound: an older extension says nothing of images", Reply.fill_rewound(plain, "hi", "s", 1000, true) and plain.armed == nil)
	-- omp's composer kept its draft: the words have no other place.
	local kept = Reply.draft(ui, agent(95), 1000)
	check("fill_rewound: a marker text fills when omp's composer does not hold it", Reply.fill_rewound(kept, "[Image #1] what?", "s", 1000, false)
		and kept.buf.text == "[Image #1] what?" and string.find(kept.armed.said, "images", 1, true) ~= nil)
	local old = Reply.draft(ui, agent(96), 1000)
	check("fill_rewound: chip words are no attachment to an older extension", Reply.fill_rewound(old, "see img #2", "s", 1000, false) and old.armed == nil)
	local words = Reply.draft(ui, agent(97), 1000)
	check("fill_rewound: chip words with an image fill, with the warning", Reply.fill_rewound(words, "compare img #2", "s", 1000, true, true)
		and words.buf.text == "compare img #2" and string.find(words.armed.said, "Rewound without", 1, true) ~= nil and words.from_rewind == nil)

	-- Undo ends the warning also when the field took nothing.
	local RC = require("../lib/rewind_card")
	local ag = agent(98)
	local own = Reply.draft(ui, ag, 1000)
	Reply.insert(own, "mine")
	local hooks = { now = function() return 1000 end, roster_pane = 1, store = function() end, agent = function() return ag end,
		field = function() end, close = function() end, text = function() end,
		fill = function(_, text, linked, attached) return Reply.fill_rewound(own, text, "s", 1000, linked, attached) end,
		unfill = function(_, text) Reply.unfill_rewound(own, text) end }
	RC.goings[98] = { id = "r", user = true }
	RC.absorb_go(nil, { id = "r", pane = 98 }, { status = "done", rewind = { gave = "look", attached = true, nonce = "n" } }, true, hooks)
	local warned = own.armed ~= nil
	RC.undos[98].going = "u"
	RC.absorb_undo({ id = "u", pane = 98 }, { status = "done" }, true, hooks)
	check("rewind Undo: the image warning goes, your text stays", warned and own.armed == nil and own.buf.text == "mine")
end

-- A send in flight saved by the version before `sent_images`.
do
	local Images = require("../lib/images")
	local ui = new_ui()
	local draft = Reply.draft(ui, agent(99, "working"), 1000)
	draft.buf.text, draft.buf.images = "see " .. Images.ICON .. "#1", { "/tmp/a.png" }
	local sent = Reply.action(ui, draft, 9, 1000, nil, nil, "steer")
	local raw = Reply.dump(draft)
	raw.sent_images = nil
	local back = Reply.restore(raw)
	Reply.on_ack(back, { status = "queued", gen = "g1", at = 1001, dispatch = { draft = sent.id } })
	local flight = back.flights[1]
	check("an update mid-send keeps the queued send's images", Images.expand(flight.text, flight.images) == sent.payload.text)
end

-- A guess in the field is not typed text when a queued send comes back.
do
	local ui = new_ui()
	local draft = Reply.draft(ui, agent(8), 1000)
	draft.buf.text, draft.predicted = "yes, run the tests", "yes, run the tests"
	draft.flights = { { id = "f", text = "queued words", state = "not_sent", at = 1 } }
	Reply.take(draft, "f")
	check("take: omp's guess does not join a send that comes back", draft.buf.text == "queued words" and draft.predicted == nil, draft.buf.text)
end

-- A hold ends where its text leaves the field: it never sends another one.
for name, act in {
	emptied = function(draft) Reply.replace(draft, "") end,
	["joined by a send taken back"] = function(draft)
		draft.flights = { { id = "f", text = "queued words", state = "not_sent", at = 1 } }
		Reply.take(draft, "f")
	end,
} do
	for _, held in { "stopping", "after_turn" } do
		local ui = new_ui()
		local draft = Reply.draft(ui, agent(9), 1000)
		Reply.replace(draft, "stop and do X")
		draft[held], draft.held_source = true, "typed"
		act(draft)
		check("hold: " .. held .. " ends when the field is " .. name, draft[held] == nil and draft.held_source == nil)
	end
end

-- A row taken back waits for a send that may still need the field's text: a
-- command too, until it has left the field.
do
	local draft = Reply.draft(new_ui(), agent(9), 1000)
	draft.state, draft.sent_text = "confirming", "/handoff"
	Reply.replace(draft, "/handoff and more")
	check("field waits: for a command still in the field", Reply.field_waits(draft))
	Reply.replace(draft, "next words")
	check("field waits: not for a command that omp works on", not Reply.field_waits(draft))
end

-- The field's text in a row, as a Simul up to 0.485.0 left it before a
-- question's field opened. Saved ones still come back.
local function set_aside(draft: any, id: string)
	local console = Reply.console(draft)
	local held = Reply.draft(new_ui(), agent(draft.pane), 1000)
	held.buf, held.state, held.detail = table.clone(draft.buf), draft.state, draft.detail
	held.id, held.sent_text, held.beside, held.doubt = draft.id, draft.sent_text, draft.beside, draft.doubt
	Reply.keep_answer(draft, held)
	local row = draft.flights[#draft.flights]
	row.id, row.console = id, if console ~= nil then { id = console, text = row.text } else nil
	draft.buf, draft.state, draft.detail, draft.console = { text = "", cursor = 0 }, "draft", nil, nil
end

-- A console's text keeps its console through a dialog's field, a reload and
-- the way back, and never turns into a reply.
do
	local function aside()
		local ui = new_ui()
		local draft = Reply.draft(ui, agent(10), 1000)
		typed(draft, "yes")
		draft.console = { id = "c1", text = "yes" }
		set_aside(draft, "a1")
		return draft
	end
	local draft = aside()
	check("set aside: the row keeps the console", draft.flights[1].console.id == "c1" and draft.console == nil)
	local saved = Reply.restore(Reply.dump(draft))
	Reply.take(saved, "a1")
	check("take: a console text comes back bound", Reply.console(saved) == "c1"
		and Reply.console_refusal(saved, nil) ~= nil, tostring(Reply.console(saved)))
	draft = aside()
	typed(draft, "and a reply")
	Reply.take(draft, "a1")
	check("take: a console text and a reply swap, never join", draft.buf.text == "yes" and Reply.console(draft) == "c1"
		and #draft.flights == 1 and draft.flights[1].text == "and a reply" and draft.flights[1].console == nil, draft.buf.text)
	Reply.take(draft, draft.flights[1].id)
	check("take: and back, the reply goes as a reply", draft.buf.text == "and a reply" and Reply.console_refusal(draft, nil) == nil
		and draft.flights[1].console.id == "c1", draft.buf.text)
end

for _, clear in { true, false } do
	local ui = new_ui()
	ui.cursor = {}
	local a, b = agent(13), agent(14)
	for _, card in { a, b } do
		card.omp_session, card.guess_turn = "s", "answer"
		card.prediction, card.guesses = "Apply", { "Apply", "Explain" }
	end
	Reply.draft(ui, a, 1000)
	local new = Reply.draft(ui, b, 1001)
	if clear then Reply.clear(new) else Reply.step_guess(new, 1) end
	Reply.carry(ui, { agents = { b } }, { [13] = 14 }, function() return false end)
	local kept = Reply.draft(ui, b, 1002)
	check("a delayed restart keeps the new pane's choice", if clear then kept.buf.text == "" and Reply.ghost(kept) == "Explain" else kept.predicted == "Explain")
end

for _, focus in { true, false } do
	local ui = new_ui()
	ui.cursor = {}
	local a, b = agent(13), agent(14)
	for _, card in { a, b } do
		card.omp_session, card.guess_turn = "s", "answer"
		card.prediction, card.guesses = "Apply", { "Apply", "Explain" }
	end
	Reply.step_guess(Reply.draft(ui, a, 1000), 1)
	if focus then ui.editing = b.pane end
	local new = Reply.draft(ui, b, 1001)
	if not focus then
		Reply.step_guess(new, 1)
		Reply.step_guess(new, 1)
		Reply.draft(ui, b, 1002)
	end
	Reply.carry(ui, { agents = { b } }, { [13] = 14 }, function() return false end)
	local kept = Reply.draft(ui, b, 1003)
	check("a delayed move distinguishes focus from choosing the first guess",
		if focus then kept.buf.text == "" and Reply.ghost(kept) == "Explain" else kept.predicted == "Apply")
end

for _, take in { true, false } do
	local ui = new_ui()
	ui.cursor = {}
	local a, b = agent(13), agent(14)
	a.omp_session, a.guess_turn = "s", "answer"
	a.prediction, a.guesses = "Apply", { "Apply", "Explain" }
	Reply.step_guess(Reply.draft(ui, a, 1000), 1)
	b.prediction = "Apply"
	if take then ui.editing = b.pane end
	local new = Reply.draft(ui, b, 1001)
	if take then Reply.key(new, { name = "tab" }) else Reply.clear(new) end
	Reply.carry(ui, { agents = { b } }, { [13] = 14 }, function() return false end)
	b.omp_session, b.guess_turn, b.guesses = "s", "answer", a.guesses
	local kept = Reply.draft(ui, b, 1003)
	check("the new pane's choice wins before its turn id arrives",
		if take then kept.predicted == "Apply" else kept.buf.text == "" and Reply.ghost(kept) == "Apply")
end

-- A restart's move may arrive after you type in the new pane.
do
	local ui = new_ui()
	ui.cursor = {}
	local a, b = agent(13), agent(14)
	a.omp_session, a.guess_turn = "s", "answer"
	b.omp_session, b.guess_turn = "s", "answer"
	a.prediction, a.guesses = "Apply", { "Apply", "Explain" }
	Reply.clear(Reply.draft(ui, a, 1000))
	local new = Reply.draft(ui, b, 1001)
	typed(new, "My own reply")
	Reply.carry(ui, { agents = { b } }, { [13] = 14 }, function() return false end)
	Reply.draft(ui, b, 1002)
	check("carry: a delayed move keeps the new text", Reply.typed(new) == "My own reply")
	Reply.clear(new)
	check("carry: the selected hint stays under the new text", Reply.ghost(new) == "Explain")
end

-- A draft that joins a new pane's field keeps the reply its edit was above.
do
	local ui = new_ui()
	ui.cursor = {}
	local old = Reply.draft(ui, agent(13), 1000)
	typed(old, "the edit alone")
	old.resend = { before = { buf = { text = "earlier reply" } } }
	local new = Reply.draft(ui, agent(14), 1000)
	typed(new, "newer words")
	Reply.carry(ui, { agents = { agent(14) } }, { [13] = 14 }, function() return false end)
	local found = false
	for _, flight in new.flights or {} do
		if flight.text == "earlier reply" then found = true end
	end
	check("carry: the reply under an unstarted edit is not lost", found and string.find(new.buf.text, "the edit alone", 1, true) ~= nil, new.buf.text)
end

-- A moved console text stays a row above the new card's words.
do
	local ui = new_ui()
	ui.cursor = {}
	local old = Reply.draft(ui, agent(15), 1000)
	typed(old, "yes")
	old.console = { id = "c1", text = "yes" }
	local new = Reply.draft(ui, agent(16), 1000)
	typed(new, "newer words")
	Reply.carry(ui, { agents = { agent(16) } }, { [15] = 16 }, function() return false end)
	local flight = (new.flights or {})[1]
	check("carry: a console text does not join other words", new.buf.text == "newer words" and flight ~= nil
		and flight.text == "yes" and flight.console.id == "c1", new.buf.text)
end

-- A command omp works on has left the field: a row taken back swaps too.
do
	local ui = new_ui()
	local draft = Reply.draft(ui, agent(17), 1000)
	typed(draft, "a reply")
	draft.state, draft.sent_text = "confirming", "/handoff"
	draft.flights = { { id = "f", text = "yes", state = "not_sent", at = 1, console = { id = "c1", text = "yes" } } }
	Reply.take(draft, "f")
	check("take: no join while omp works on a command", draft.buf.text == "yes" and draft.state == "confirming"
		and draft.flights[1].text == "a reply", draft.buf.text)
end

-- A console binding that no longer holds does not move with the text.
do
	local ui = new_ui()
	ui.cursor = {}
	local old = Reply.draft(ui, agent(18), 1000)
	typed(old, "a reply")
	old.console = { id = "c1", text = "yes" }
	local new = Reply.draft(ui, agent(19), 1000)
	new.flights = { { id = "q", text = "queued", state = "not_sent", at = 1 } }
	Reply.carry(ui, { agents = { agent(19) } }, { [18] = 19 }, function() return false end)
	check("carry: a stale console binding stays behind", new.buf.text == "a reply" and Reply.console(new) == nil, new.buf.text)
end

-- A hold that ends forgets its wait for another send.
do
	local draft = Reply.draft(new_ui(), agent(11), 1000)
	draft.stopping, draft.waits_at, draft.missed, draft.settle_at = true, 1, true, 5
	Reply.unhold(draft)
	check("unhold: no wait, absence or look time stays", draft.waits_at == nil and draft.missed == nil and draft.settle_at == nil)
end
check("lost: a text of 40 characters is whole", Reply.lost("  " .. string.rep("é", 40) .. " \nmore", "why") == "Not sent, why: " .. string.rep("é", 40))
check("lost: a longer one is cut", Reply.lost(string.rep("é", 41), "why") == "Not sent, why: " .. string.rep("é", 40) .. "…")

-- A row's warning comes back with its text: an unconfirmed one first, another
-- only when the field has none. A row that only says why it waits has none.
do
	local function field(state, detail, text)
		local draft = Reply.draft(new_ui(), agent(17), 1000)
		typed(draft, text)
		draft.state, draft.detail = state, detail
		return draft
	end
	local draft = field("unconfirmed", "Delivery not confirmed", "deploy now")
	set_aside(draft, "a1")
	Reply.take(draft, "a1")
	check("take: a text that may have arrived asks again", draft.state == "unconfirmed" and draft.detail == "Delivery not confirmed", draft.state)
	local function joined(state, detail, row)
		local to = field(state, detail, "words")
		to.flights = { row }
		Reply.take(to, row.id)
		return to
	end
	local lost = { id = "f", text = "queued words", state = "unconfirmed", detail = "Delivery not confirmed", at = 1 }
	local failed = { id = "f", text = "queued words", state = "not_delivered", detail = "Not delivered: full", at = 1 }
	local to = joined("failed", "Not sent: own", table.clone(lost))
	check("take: an unconfirmed row comes before the field's warning", to.state == "unconfirmed", to.state)
	to = joined("draft", nil, table.clone(failed))
	check("take: a row's warning comes back to a field with none", to.state == "not_delivered" and to.detail == "Not delivered: full", to.state)
	to = joined("failed", "Not sent: own", table.clone(failed))
	check("take: the field's warning stays before a row's other one", to.state == "failed" and to.detail == "Not sent: own", to.detail)
	-- A swap takes the field's warning into its row with its text.
	local swapped = field("unconfirmed", "Delivery not confirmed", "a password step")
	swapped.console = { id = "c1", text = "a password step" }
	swapped.flights = { { id = "f", text = "queued words", state = "not_sent", detail = "Not sent: set aside for a question", at = 1 } }
	Reply.take(swapped, "f")
	check("take: a swapped row keeps the warning, the field none", swapped.state == "draft" and swapped.flights[1].state == "unconfirmed", swapped.state)
	local aside = field("draft", nil, "a reply")
	set_aside(aside, "a2")
	Reply.take(aside, "a2")
	check("take: a set-aside reply comes back with no warning", aside.state == "draft" and aside.detail == nil, aside.state)
end

-- A take-back that ends while a send of the field is on its way goes after the
-- field's text, so the sent text can still leave it.
do
	local ui = new_ui()
	local draft = Reply.draft(ui, agent(18), 1000)
	typed(draft, "second message")
	draft.flights = { { id = "old", text = "first", state = "queued", mode = "steer", at = 1 } }
	local record = Reply.action(ui, draft, 9, 1000, nil, nil, "steer")
	Reply.take(draft, "old")
	Reply.on_ack(draft, { status = "queued", gen = "g1", at = 1001, dispatch = { draft = record.id } })
	check("take: during a send, only the row's text stays", draft.buf.text == "first", draft.buf.text)
end

-- A quick reply beside a field that may have arrived leaves its warning.
do
	for _, mode in { false, "steer" } do
		local ui = new_ui()
		local draft = Reply.draft(ui, agent(19), 1000)
		typed(draft, "deploy now")
		draft.state, draft.detail = "unconfirmed", "Delivery not confirmed"
		local record = Reply.action(ui, draft, 9, 1000, "continue", nil, mode or nil)
		Reply.on_ack(draft, { status = if mode then "queued" else "sent", gen = "g1", at = 1001, dispatch = { draft = record.id } })
		check("a quick reply " .. (if mode then "to a working agent " else "") .. "leaves the field's warning", draft.buf.text == "deploy now"
			and draft.state == "unconfirmed" and draft.detail == "Delivery not confirmed", draft.state)
		local saved = Reply.restore(Reply.dump(draft))
		check("and a reload keeps it", saved.state == "unconfirmed", saved.state)
	end
	local ui = new_ui()
	local draft = Reply.draft(ui, agent(20), 1000)
	typed(draft, "deploy now")
	draft.state, draft.detail = "unconfirmed", "Delivery not confirmed"
	local record = Reply.action(ui, draft, 9, 1000, "continue")
	Reply.on_ack(draft, { status = "not_delivered", detail = "full", gen = "g1", at = 1001, dispatch = { draft = record.id } })
	check("a quick reply that fails says its own", draft.state == "not_delivered" and draft.detail == "Not delivered: full", draft.detail)
	local saved = Reply.restore(Reply.dump(draft))
	set_aside(saved, "a1")
	check("and the field's text keeps its warning in a row", saved.flights[1].state == "unconfirmed", saved.flights[1].state)
end

-- The warning of an earlier quick reply is not the field's: a later one that
-- goes leaves none, over an empty field or a draft never sent.
for _, words in { "", "not sent yet" } do
	local ui = new_ui()
	local draft = Reply.draft(ui, agent(21), 1000)
	typed(draft, words)
	local first = Reply.action(ui, draft, 9, 1000, "A")
	Reply.on_ack(draft, { status = "unconfirmed", gen = "g1", at = 1001, dispatch = { draft = first.id } })
	local second = Reply.action(ui, draft, 9, 1002, "B")
	Reply.on_ack(draft, { status = "sent", gen = "g1", at = 1003, dispatch = { draft = second.id } })
	check("a quick reply that goes ends another's warning over " .. (if words == "" then "an empty field" else "a draft"), draft.state == "sent", draft.state)
end

-- A text taken back with its warning keeps it beside a quick reply.
do
	local ui = new_ui()
	local draft = Reply.draft(ui, agent(22), 1000)
	draft.sent_text, draft.id = "A", "9.g1.0"
	draft.flights = { { id = "f", text = "queued words", state = "unconfirmed", detail = "Delivery not confirmed", at = 1 } }
	Reply.take(draft, "f")
	local quick = Reply.action(ui, draft, 9, 1000, "continue")
	Reply.on_ack(draft, { status = "sent", gen = "g1", at = 1001, dispatch = { draft = quick.id } })
	check("a row's warning, taken back, outlasts a quick reply", draft.state == "unconfirmed" and draft.buf.text == "queued words", draft.state)
end

-- Nothing of a text that left the field is saved.
do
	local ui = new_ui()
	local draft = Reply.draft(ui, agent(23), 1000)
	typed(draft, "hunter2")
	draft.state, draft.detail = "unconfirmed", "Delivery not confirmed"
	Reply.action(ui, draft, 9, 1000, "continue")
	Reply.replace(draft, "")
	check("a cleared field keeps nothing", draft.doubt == nil and Reply.dump(draft).doubt == nil, tostring(draft.doubt and draft.doubt.text))
end

-- A row taken back while a command or a quick reply is on its way keeps its
-- warning for after.
for _, quick in { "/compact", "continue" } do
	local ui = new_ui()
	local draft = Reply.draft(ui, agent(24), 1000)
	draft.flights = { { id = "f", text = "queued words", state = "unconfirmed", detail = "Delivery not confirmed", at = 1 } }
	local record = Reply.action(ui, draft, 9, 1000, quick)
	Reply.take(draft, "f")
	Reply.on_ack(draft, { status = "sent", gen = "g1", at = 1001, dispatch = { draft = record.id, command = if quick == "/compact" then { name = "compact" } else nil } })
	check("taken back beside " .. quick .. ", it still may have arrived", draft.state == "unconfirmed" and draft.buf.text == "queued words", draft.state)
end

-- The pen keeps the field's warning: Cancel gives it back, and so does an edit
-- or a move that puts the text in a row.
do
	local Resend = require("../lib/resend")
	local function warned(pane: number)
		local ui = new_ui()
		ui.cursor = {}
		local draft = Reply.draft(ui, agent(pane), 1000)
		typed(draft, "Go on.")
		draft.state, draft.detail, draft.sent_text = "unconfirmed", "Delivery not confirmed", "Go on."
		Resend.start(draft, "Fix the parser", "1.000")
		return ui, draft
	end
	local _, draft = warned(25)
	Resend.cancel(draft)
	check("Cancel gives the warning back", draft.state == "unconfirmed" and draft.sent_text == "Go on.", draft.state)
	_, draft = warned(25)
	Reply.replace(draft, "Fix the parser")
	Reply.end_edit(draft, "e")
	check("an edit that ends leaves the warning on the earlier reply's row", draft.flights[1].text == "Go on." and draft.flights[1].state == "unconfirmed", draft.flights[1].state)
	local ui
	ui, draft = warned(26)
	Reply.replace(draft, "Fix the parser")
	local there = Reply.draft(ui, agent(27), 1000)
	typed(there, "newer words")
	Reply.carry(ui, { agents = { agent(27) } }, { [26] = 27 }, function() return false end)
	local row
	for _, flight in there.flights or {} do
		if flight.text == "Go on." then row = flight end
	end
	check("and so does a move to a new pane", row ~= nil and row.state == "unconfirmed", row and row.state)
end

-- Text typed on after a send keeps that send's warning beside a quick reply.
do
	local ui = new_ui()
	local draft = Reply.draft(ui, agent(28), 1000)
	typed(draft, "fix")
	local first = Reply.action(ui, draft, 9, 1000)
	typed(draft, "!")
	Reply.on_ack(draft, { status = "unconfirmed", gen = "g1", at = 1001, dispatch = { draft = first.id } })
	local quick = Reply.action(ui, draft, 9, 1002, "continue")
	Reply.on_ack(draft, { status = "sent", gen = "g1", at = 1003, dispatch = { draft = quick.id } })
	check("typed on after a send, it still may have arrived", draft.state == "unconfirmed" and draft.buf.text == "fix!", draft.state)
end

-- A draft never sent that joins a new pane's field is not marked "Not sent".
do
	local ui = new_ui()
	ui.cursor = {}
	local old = Reply.draft(ui, agent(29), 1000)
	typed(old, "old words")
	local here = Reply.draft(ui, agent(30), 1000)
	typed(here, "new words")
	Reply.carry(ui, { agents = { agent(30) } }, { [29] = 30 }, function() return false end)
	check("a carried draft never sent shows no Not sent", here.state == "draft" and here.buf.text == "old words\nnew words", here.state .. " " .. here.buf.text)
end

-- A quick reply's warning is not the field's: a later one that goes leaves a
-- text you never sent without it, also when that text holds its word.
for _, words in { "look at this", "ok, but first the tests" } do
	local ui = new_ui()
	local draft = Reply.draft(ui, agent(31), 1000)
	typed(draft, words)
	local first = Reply.action(ui, draft, 9, 1000, "ok")
	Reply.on_ack(draft, { status = "unconfirmed", gen = "g1", at = 1001, dispatch = { draft = first.id } })
	local restored = Reply.restore(Reply.dump(draft)) :: any
	local second = Reply.action(ui, restored, 9, 1002, "continue")
	Reply.on_ack(restored, { status = "sent", gen = "g1", at = 1003, dispatch = { draft = second.id } })
	check("an unsent text gets no warning: " .. words, restored.state == "sent", restored.state)
end

-- A quick reply's words leave your own text whole that begins with them, or
-- that you typed meanwhile.
for _, status in { "queued", "sent" } do
	for _, words in { "check the logs first", "check" } do
		local ui = new_ui()
		local draft = Reply.draft(ui, agent(34, "working"), 1000)
		if words ~= "check" then typed(draft, words) end
		local sent = Reply.action(ui, draft, 9, 1000, "check", nil, "steer")
		if words == "check" then typed(draft, words) end
		Reply.on_ack(draft, { status = status, gen = "g1", at = 1001, dispatch = { draft = sent.id } })
		check("a quick reply (" .. status .. ") leaves your text: " .. words, draft.buf.text == words, draft.buf.text)
	end
end

-- A `sent` that comes again after a reload, or late, cuts nothing off a new
-- text that begins with the sent words.
for _, first in { "sent", "unconfirmed" } do
	local ui = new_ui()
	local draft = Reply.draft(ui, agent(36), 1000)
	typed(draft, "ok")
	local sent = Reply.action(ui, draft, 9, 1000)
	local function ack(status: string)
		Reply.on_ack(draft, { status = status, gen = "g1", at = 1001, dispatch = { draft = sent.id } })
	end
	ack(first)
	if first == "sent" then typed(draft, "ok") end
	typed(draft, ", now the tests")
	draft = Reply.restore(Reply.dump(draft)) :: any
	ack("sent")
	check("a second ack after " .. first .. " leaves the new text", draft.buf.text == "ok, now the tests", draft.buf.text)
end

-- An edited message waits for omp's rewind: a new text in the field meanwhile
-- stays whole, and words typed after the edit stay alone.
for _, how in { "replaced", "typed on", "replaced, then a step" } do
	local ui = new_ui()
	local draft = Reply.draft(ui, agent(37), 1000)
	typed(draft, "fix the bug")
	draft.resend = { prompt = "fix it", turn = "1.000", going = 1000, record = "r", text = "fix the bug", before = { buf = { text = "" }, state = "draft" } } :: any
	local new = "fix the bug list in the docs"
	if how ~= "typed on" then Reply.native(draft, { ev = "edit", from = 0, to = 11, len = 11, text = new, cursor = #new })
	else typed(draft, " and the docs") end
	draft.resend = nil
	if how == "replaced, then a step" then
		local step = Reply.action(ui, draft, 9, 1001, "/compact") :: any
		Reply.on_ack(draft, { status = "sent", gen = "g1", at = 1001, dispatch = { draft = step.id } })
	end
	draft.resending, draft.from_rewind = true, "k"
	local sent = Reply.action(ui, draft, 9, 1001, nil, nil, nil, "fix the bug") :: any
	Reply.on_ack(draft, { status = "sent", gen = "g1", at = 1002, dispatch = { draft = sent.id } })
	check("a field " .. how .. " during a rewind", sent.payload.text == "fix the bug" and draft.buf.text == (if how ~= "typed on" then new else "and the docs"), draft.buf.text)
end

-- The same words typed again after a send that went: its ack again, as after a
-- reload, does not take them.
do
	local ui = new_ui()
	local draft = Reply.draft(ui, agent(38), 1000)
	typed(draft, "continue")
	local sent = Reply.action(ui, draft, 9, 1000)
	local function ack()
		Reply.on_ack(draft, { status = "sent", gen = "g1", at = 1001, dispatch = { draft = sent.id } })
	end
	ack()
	ack()
	check("a repeated ack changes nothing", draft.state == "sent" and draft.buf.text == "")
	typed(draft, "continue")
	draft = Reply.restore(Reply.dump(draft)) :: any
	ack()
	check("the same words typed again stay", draft.buf.text == "continue" and draft.state == "draft", draft.buf.text)
end

-- A command held behind one that runs says after a reload that it did not go.
do
	local ui = new_ui()
	local draft = Reply.draft(ui, agent(39, "working"), 1000)
	typed(draft, "/switch opus")
	local sent = Reply.action(ui, draft, 9, 1000)
	local function ack(status: string)
		Reply.on_ack(draft, { status = status, gen = "g1", at = 1001, dispatch = { draft = sent.id, command = { name = "switch", text = "/switch opus", at = 1000 } } } :: any)
	end
	ack("confirming")
	typed(draft, "/compact")
	draft.after_turn = true
	draft = Reply.restore(Reply.dump(draft)) :: any
	ack("sent")
	check("a command held behind another says why after a reload", draft.buf.text == "/compact" and draft.state == "failed" and draft.detail == "Not sent: Simul reloaded while it waited", draft.state)
end

-- A command's text left the field when omp began it: the next text stays whole,
-- also when it is the same command.
do
	local ui = new_ui()
	local draft = Reply.draft(ui, agent(35), 1000)
	typed(draft, "/shake")
	local sent = Reply.action(ui, draft, 9, 1000)
	local function ack(status: string)
		Reply.on_ack(draft, { status = status, gen = "g1", at = 1001, dispatch = { draft = sent.id, command = { name = "shake", text = "/shake", at = 1000 } } } :: any)
	end
	ack("confirming")
	check("a command omp began leaves the field", draft.buf.text == "" and draft.state == "confirming", draft.buf.text)
	typed(draft, "/shake images")
	ack("sent")
	check("the next text stays whole when the command ends", draft.buf.text == "/shake images", draft.buf.text)
end

-- Also the same command typed again stays when the one omp began ends.
do
	local ui = new_ui()
	local draft = Reply.draft(ui, agent(40), 1000)
	typed(draft, "/shake")
	local sent = Reply.action(ui, draft, 9, 1000)
	local function ack(status: string)
		Reply.on_ack(draft, { status = status, gen = "g1", at = 1001, dispatch = { draft = sent.id, command = { name = "shake", text = "/shake", at = 1000 } } } :: any)
	end
	ack("confirming")
	typed(draft, "/shake")
	ack("sent")
	check("the same command typed again stays when the first ends", draft.buf.text == "/shake", draft.buf.text)
end

-- A send that waited through a reload says that it did not go: a late ack of
-- the send before it does not take that back.
do
	local ui = new_ui()
	local draft = Reply.draft(ui, agent(41), 1000)
	typed(draft, "first")
	local sent = Reply.action(ui, draft, 9, 1000)
	local function ack(status: string)
		Reply.on_ack(draft, { status = status, gen = "g1", at = 1001, dispatch = { draft = sent.id } })
	end
	ack("not_delivered")
	typed(draft, "second")
	draft.after_turn = true
	draft = Reply.restore(Reply.dump(draft)) :: any
	ack("sent")
	check("a late ack of an earlier send leaves the waited one failed", draft.state == "failed", draft.state)
end

-- The field holds the quick reply's own words: typed on, they may have arrived.
do
	local ui = new_ui()
	local draft = Reply.draft(ui, agent(33), 1000)
	typed(draft, "continue")
	local sent = Reply.action(ui, draft, 9, 1000, "continue")
	typed(draft, "!")
	Reply.on_ack(draft, { status = "unconfirmed", gen = "g1", at = 1001, dispatch = { draft = sent.id } })
	check("a quick reply of the field's words, typed on, keeps its warning", draft.buf.text == "continue!" and draft.state == "unconfirmed" and not Reply.foreign(draft, draft.buf.text), draft.buf.text)
end

-- A question sets that text aside without the quick reply's warning. The same
-- words in the field may have arrived with it, and keep it.
for _, words in { "look at this", "ok" } do
	local ui = new_ui()
	local draft = Reply.draft(ui, agent(32), 1000)
	typed(draft, words)
	local sent = Reply.action(ui, draft, 9, 1000, "ok")
	Reply.on_ack(draft, { status = "unconfirmed", gen = "g1", at = 1001, dispatch = { draft = sent.id } })
	set_aside(draft, "question:1")
	local row = (draft.flights :: any)[1]
	check("a text set aside beside a quick reply: " .. words, row.text == words and row.state == (if words == "ok" then "unconfirmed" else "not_sent"), row.state)
	Reply.take(draft, "question:1")
	check("and back in the field: " .. words, draft.buf.text == words and draft.state == (if words == "ok" then "unconfirmed" else "draft"), draft.state)
end

-- Cancel while a quick reply is on its way: the field gets back its own
-- warning, and no other send's.
do
	local Resend = require("../lib/resend")
	for _, own in { false, true } do
		local ui = new_ui()
		local draft = Reply.draft(ui, agent(32), 1000)
		typed(draft, "never sent words")
		if own then
			local first = Reply.action(ui, draft, 9, 1000)
			Reply.on_ack(draft, { status = "unconfirmed", gen = "g1", at = 1001, dispatch = { draft = first.id } })
		else
			local first = Reply.action(ui, draft, 9, 1000, "yes")
			Reply.on_ack(draft, { status = "unconfirmed", gen = "g1", at = 1001, dispatch = { draft = first.id } })
		end
		Resend.start(draft, "Fix the parser", "1.000")
		local quick = Reply.action(ui, draft, 9, 1002, "continue")
		Resend.cancel(draft)
		Reply.on_ack(draft, { status = "sent", gen = "g1", at = 1003, dispatch = { draft = quick.id } })
		check(if own then "your own text that may have arrived keeps its warning through Cancel" else "a quick reply's warning does not come back with Cancel",
			draft.state == (if own then "unconfirmed" else "sent") and draft.buf.text == "never sent words", draft.state)
	end
end

-- Messages whose pane is gone for good are told of once, by the newest.
do
	local ui = new_ui()
	local draft = Reply.draft(ui, agent(40), 1000)
	draft.flights = { { id = "a", text = "first one", state = "not_sent", at = 1 }, { id = "b", text = "second one", state = "sending", at = 2 } }
	local seen = {}
	local shown, empty = { agents = { agent(40) } }, { agents = {} }
	local function gone() return true end
	local function said(list) return Reply.lost_rows(ui, seen, list, gone) end
	check("a pane never listed here says nothing", said(empty) == nil)
	check("a listed pane says nothing", said(shown) == nil)
	check("a row on its way is waited for", said(empty) == nil)
	draft.flights[2].state = "queued"
	check("a row omp may still hold says nothing yet", said(empty) == nil)
	draft.flights[2].state = "unconfirmed"
	check("a missing pane that may return says nothing", Reply.lost_rows(ui, seen, empty, function() return false end) == nil)
	local words = said(empty)
	check("the newest is named, with the count, and may have arrived", words == "Delivery not confirmed, the agent left the list: second one (and 1 more)", words)
	check("once only", said(empty) == nil)
	draft.flights = { { id = "c", text = "hunter2", console = { id = "c1", text = "hunter2" }, state = "not_sent", at = 3 } }
	said(shown)
	words = said(empty)
	check("text typed for a console is never repeated", words == "Not sent, the agent left the list: text typed for a console", words)
end

-- An agent whose window closed has a row in that window's name: the notice
-- says so, and the field keeps its text for when the window opens again.
do
	local ui = new_ui()
	local draft = Reply.draft(ui, agent(43), 1000)
	typed(draft, "do not forget the tests")
	local seen = {}
	local shown, closed = { agents = { agent(43) } }, { agents = {}, background = { { pane = 43 } } }
	local function said(list) return Reply.lost_rows(ui, seen, list, function() return true end) end
	said(shown)
	local words = said(closed)
	check("a closed window's agent did not leave the list", words == "Not sent, the agent's window was closed: do not forget the tests", words)
	check("and its text stays in the field", ui.drafts["43"] == draft and draft.buf.text == "do not forget the tests")
end

-- A console's text that an older Simul saved in a row marks its draft: back in
-- the field without its console, no notice says it.
do
	local ui = new_ui()
	local draft = Reply.draft(ui, agent(42), 1000)
	draft.flights = { { id = "a", text = "hunter2", state = "not_sent", at = 1, console = { id = "c1", text = "hunter2" } } } :: any
	local back = Reply.restore(Reply.dump(draft)) :: any
	Reply.take(back, "a")
	Reply.replace(back, "hunter2 again")
	local said = Reply.unsent(back, "the agent is closed")
	check("a console's text from an older save is never said", said == "Not sent, the agent is closed: your text", said)
end

-- Text typed for an agent and never sent is told of as its rows are, never a
-- console's text or a guess.
do
	local function lost(setup: (any) -> ()): (string?, any, () -> string?)
		local ui = new_ui()
		local draft = Reply.draft(ui, agent(41), 1000)
		setup(draft)
		local seen = {}
		local shown, empty = { agents = { agent(41) } }, { agents = {} }
		local function said() return Reply.lost_rows(ui, seen, empty, function() return true end) end
		Reply.lost_rows(ui, seen, shown, function() return true end)
		return said(), draft, said
	end
	local words, _, again = lost(function(draft) typed(draft, "do not forget the tests") end)
	check("typed text is named once its agent is gone", words == "Not sent, the agent left the list: do not forget the tests", words)
	check("once only", again() == nil)
	words = lost(function(draft)
		typed(draft, "second")
		draft.flights = { { id = "a", text = "first", state = "not_sent", at = 1 } }
	end)
	check("the field's text is named over its rows, with the count", words == "Not sent, the agent left the list: second (and 1 more)", words)
	words = lost(function(draft) typed(draft, "go on"); draft.state, draft.sent_text = "unconfirmed", "go on" end)
	check("one that may have arrived says so", words == "Delivery not confirmed, the agent left the list: go on", words)
	for name, setup in {
		["console text"] = function(draft) typed(draft, "hunter2"); draft.console = { id = "c1", text = "hunter2" } end,
		guess = function(draft) Reply.sync(draft, "Go on") end,
		["held text already told"] = function(draft) typed(draft, "later"); draft.told = "later" end,
		["send on its way"] = function(draft) typed(draft, "later"); draft.state, draft.sent_text = "sending", "later" end,
	} do
		local said = lost(setup)
		check("never told: " .. name, said == nil, said)
	end
	local held = lost(function(draft)
		typed(draft, "go on")
		draft.state, draft.sent_text = "unconfirmed", "go on"
		require("../lib/resend").start(draft, "Fix the parser", "1.000")
	end)
	check("a reply under the pen that may have arrived says so", held == "Delivery not confirmed, the agent left the list: go on", held)
	-- The pen: the message went before; your reply under it did not.
	local Resend = require("../lib/resend")
	for name, case in {
		["alone"] = { "", "", nil },
		["above a reply"] = { "and the docs", "", "and the docs" },
		["changed"] = { "", " today", "Fix the parser today" },
	} :: { [string]: any } do
		local said = lost(function(draft)
			typed(draft, case[1])
			Resend.start(draft, "Fix the parser", "1.000")
			typed(draft, case[2])
		end)
		check("a sent message under the pen, " .. name, said == (if case[3] ~= nil then "Not sent, the agent left the list: " .. case[3] else nil), said)
	end
end

T.done()
