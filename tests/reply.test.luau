--!nonstrict
-- Run with: luau tests/reply.test.luau
local C = require("../lib/contracts")
local Reply = require("../lib/reply")

local failures = 0
local function check(name: string, ok: boolean, detail: string?)
	if ok then
		print("ok   " .. name)
	else
		failures += 1
		print("FAIL " .. name .. (if detail then ": " .. detail else ""))
	end
end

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

-- Only ⌘⏎ sends: every other key gives something else and no action.
do
	local ui = new_ui()
	local draft = Reply.draft(ui, agent(5), 1000)
	typed(draft, "hello")
	local keys = {
		{ name = "enter" }, { name = "enter", shift = true }, { name = "enter", alt = true }, { name = "enter", ctrl = true },
		{ name = "tab" }, { name = "tab", shift = true }, { name = "escape" },
		{ name = "1", alt = true }, { name = "2", alt = true }, { name = "3", alt = true }, { name = "4", alt = true },
		{ name = "1", alt = true, text = "¡" }, { name = "x", text = "x" }, { name = "left" },
		{ name = "a", meta = true }, { name = "z", meta = true }, { name = "backspace" }, { name = "5", alt = true },
		{ name = "space", text = " " }, { name = "paste", text = "pasted" },
	}
	local sent = {}
	for _, key in keys do
		local result = Reply.key(draft, key)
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
do
	local draft = Reply.draft(new_ui(), agent(5), 1000)
	typed(draft, "héllo")
	Reply.key(draft, { name = "a", meta = true })
	local result, text = Reply.key(draft, { name = "x", meta = true })
	check("cmd+x gives cut and the cut text", result == "cut" and text == "héllo" and Reply.text(draft) == "", tostring(result) .. " " .. tostring(text))
	local none, nothing = Reply.key(draft, { name = "x", meta = true })
	check("cmd+x with no selection gives nothing", none == nil and nothing == nil)
end

-- Escape, enter, the option chords and tab.
do
	local ui = new_ui()
	local draft = Reply.draft(ui, agent(5), 1000)
	check("escape leaves", Reply.key(draft, { name = "escape" }) == "leave")
	typed(draft, "ab")
	check("enter types a newline", Reply.key(draft, { name = "enter" }) == nil and Reply.text(draft) == "ab\n")
	Reply.key(draft, { name = "backspace" })
	Reply.key(draft, { name = "backspace" })
	Reply.key(draft, { name = "backspace" })

	check("alt+1 fills the first quick reply", Reply.key(draft, { name = "1", alt = true }) == "quick:1" and Reply.text(draft) == C.QUICK[1])
	check("alt+3 replaces an unchanged quick reply", Reply.key(draft, { name = "3", alt = true }) == "quick:3" and Reply.text(draft) == C.QUICK[3])
	check("the option character is accepted for alt+2", Reply.key(draft, { name = "unknown", text = "™" }) == "quick:2" and Reply.text(draft) == C.QUICK[2])
	check("the option character is accepted for alt+4", Reply.key(draft, { name = "unknown", text = "¢" }) == "quick:4" and Reply.text(draft) == C.QUICK[4])
	check("alt+5 is not a quick reply", Reply.key(draft, { name = "5", alt = true }) == nil)
end

-- Quick replies never lose typed text.
do
	local ui = new_ui()
	local draft = Reply.draft(ui, agent(5), 1000)
	typed(draft, "please ")
	Reply.key(draft, { name = "2", alt = true })
	check("a quick reply inserts into typed text", Reply.text(draft) == "please " .. C.QUICK[2], Reply.text(draft))
	Reply.key(draft, { name = "1", alt = true })
	check("a second quick reply inserts too, since the draft is now typed text", Reply.text(draft) == "please " .. C.QUICK[2] .. C.QUICK[1], Reply.text(draft))

	local mid = Reply.draft(ui, agent(6), 1000)
	typed(mid, "ac")
	Reply.key(mid, { name = "left" })
	Reply.quick(mid, "b")
	check("a quick reply inserts at the caret", Reply.text(mid) == "abc", Reply.text(mid))

	local own = Reply.draft(ui, agent(7), 1000)
	Reply.quick(own, "first", { "first", "second" })
	Reply.quick(own, "second", { "first", "second" })
	check("a quick reply replaces an unchanged quick reply from the caller's list", Reply.text(own) == "second", Reply.text(own))
	check("the caller's quick replies are used", Reply.key(own, { name = "1", alt = true }, { "first", "second" }) == "quick:1" and Reply.text(own) == "first", Reply.text(own))
	check("a quick reply the caller does not have gives nothing", Reply.key(own, { name = "3", alt = true }, { "first", "second" }) == nil and Reply.text(own) == "first")

	-- Typing after a quick reply keeps both.
	local after = Reply.draft(ui, agent(8), 1000)
	Reply.key(after, { name = "1", alt = true })
	typed(after, "!")
	Reply.key(after, { name = "2", alt = true })
	check("typing after a quick reply keeps the quick reply", Reply.text(after) == C.QUICK[1] .. "!" .. C.QUICK[2], Reply.text(after))
end

-- Tab cycles only an empty draft or an unchanged quick reply.
do
	local ui = new_ui()
	local draft = Reply.draft(ui, agent(5), 1000)
	check("tab on an empty draft gives the first quick reply", Reply.key(draft, { name = "tab" }) == "cycle:+1" and Reply.text(draft) == C.QUICK[1])
	Reply.key(draft, { name = "tab" })
	check("tab goes to the next", Reply.text(draft) == C.QUICK[2])
	check("shift+tab goes back", Reply.key(draft, { name = "tab", shift = true }) == "cycle:-1" and Reply.text(draft) == C.QUICK[1])
	Reply.key(draft, { name = "tab", shift = true })
	check("shift+tab wraps to the last", Reply.text(draft) == C.QUICK[#C.QUICK], Reply.text(draft))
	Reply.key(draft, { name = "tab" })
	check("tab wraps to the first", Reply.text(draft) == C.QUICK[1])

	local empty = Reply.draft(ui, agent(6), 1000)
	check("shift+tab on an empty draft gives the last quick reply", Reply.key(empty, { name = "tab", shift = true }) == "cycle:-1" and Reply.text(empty) == C.QUICK[#C.QUICK])

	local typed_draft = Reply.draft(ui, agent(7), 1000)
	typed(typed_draft, "my own words")
	check("tab leaves typed text alone", Reply.key(typed_draft, { name = "tab" }) == nil and Reply.text(typed_draft) == "my own words")
	check("shift+tab leaves typed text alone", Reply.key(typed_draft, { name = "tab", shift = true }) == nil and Reply.text(typed_draft) == "my own words")

	local edited = Reply.draft(ui, agent(8), 1000)
	Reply.key(edited, { name = "tab" })
	typed(edited, "!")
	Reply.key(edited, { name = "tab" })
	check("tab leaves an edited quick reply alone", Reply.text(edited) == C.QUICK[1] .. "!", Reply.text(edited))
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
		{ status = "not_sent", detail = nil, copy = "not sent: the agent changed" },
		{ status = "not_delivered", detail = "the pane closed", copy = "not delivered: the pane closed" },
		{ status = "unconfirmed", detail = nil, copy = "delivery not confirmed" },
		{ status = "refused", detail = nil, copy = "not sent: the agent changed" },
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

	-- Text typed while the send was in flight stays.
	local busy = sending()
	typed(busy, " more")
	Reply.on_ack(busy, { status = "sent", gen = "g1", at = 9, text = "go on" })
	check("text typed during the send stays", Reply.text(busy) == "go on more" and busy.last_sent == "go on" and busy.state == "sent")

	-- The sent text comes from the draft, not from the ack.
	local own = sending()
	check("the action stores the sent text", own.sent_text == "go on")
	typed(own, " more")
	Reply.on_ack(own, { status = "sent", gen = "g1", at = 9 })
	check("an ack without text keeps text typed during the send", Reply.text(own) == "go on more" and own.last_sent == "go on")
	local same = sending()
	Reply.on_ack(same, { status = "sent", gen = "g1", at = 9, text = "something else" })
	check("last_sent is the draft's sent text, and the editor clears", same.last_sent == "go on" and Reply.text(same) == "")
end

-- Duplicate warning.
do
	local ui = new_ui()
	local draft = Reply.draft(ui, agent(5), 1000)
	check("a fresh draft is not a duplicate", not Reply.duplicate(draft))
	typed(draft, "same")
	local _action = Reply.action(ui, draft, 3, 2000)
	check("a draft in flight is not a duplicate", not Reply.duplicate(draft))
	Reply.on_ack(draft, { status = "sent", gen = "g1", at = 1 })
	check("an empty draft after a send is not a duplicate", not Reply.duplicate(draft))
	typed(draft, "same")
	check("the same text again is a duplicate", Reply.duplicate(draft))
	typed(draft, "!")
	check("different text is not", not Reply.duplicate(draft))
end

-- Identity refresh.
do
	local ui = new_ui()
	local draft = Reply.draft(ui, agent(5, "idle", 100), 1000)
	typed(draft, "hi")
	local changed = agent(5, "working", 500)
	changed.cwd = "/work/radar-kit"
	changed.session = 77
	local again = Reply.draft(ui, changed, 1100)
	check("the draft is the same table on a second call", again == draft and Reply.text(again) == "hi")
	local id = draft.identity
	check("every call refreshes the identity", id.state == "working" and id.since == 500 and id.cwd == "/work/radar-kit" and id.session == 77 and id.pane == 5)
	local action = Reply.action(ui, draft, 3, 1200)
	check("the action carries the refreshed identity", action ~= nil and action.identity.session == 77 and action.identity.state == "working")
end

-- Drafts survive dump and restore.
do
	local ui = new_ui()
	local draft = Reply.draft(ui, agent(5), 1000)
	typed(draft, "héllo 😀")
	Reply.key(draft, { name = "enter" })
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
	check("a restored draft in flight keeps typed text on sent", flown.last_sent == "go" and Reply.text(flown) == "go more")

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
	check("a failed send restores with its detail", restored ~= nil and restored.state == "unconfirmed" and restored.detail == "delivery not confirmed" and Reply.text(restored) == "go")

	check("a string is not a draft", Reply.restore("x") == nil)
	check("nil is not a draft", Reply.restore(nil) == nil)
	check("a draft without text is not valid", Reply.restore({ pane = 1, identity = { pane = 1, cwd = "", state = "idle", since = 1 }, state = "draft" }) == nil)
	check("a draft without identity is not valid", Reply.restore({ pane = 1, text = "x", state = "draft" }) == nil)
	check("an unknown state is not valid", Reply.restore({ pane = 1, text = "x", state = "flying", identity = { pane = 1, cwd = "", state = "idle", since = 1 } }) == nil)
	check("a send in flight without an id is not valid", Reply.restore({ pane = 1, text = "x", state = "sending", identity = { pane = 1, cwd = "", state = "idle", since = 1 } }) == nil)
	local clamped = Reply.restore({ pane = 1, text = "ab", cursor = 99, state = "draft", identity = { pane = 1, cwd = "", state = "idle", since = 1 } })
	check("a saved cursor out of range still edits safely", clamped ~= nil and Reply.key(clamped, { name = "x", text = "x" }) == nil and Reply.text(clamped) == "abx", clamped and Reply.text(clamped))
end

if failures > 0 then
	error(failures .. " checks failed")
end
print("all checks passed")
