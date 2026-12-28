--!nonstrict
-- The send counts (lib/send_counts.luau) from the real roster: a reply from
-- the field counts as typed, or as a guess while it is omp's prediction
-- unedited; a quick action counts as itself; a text held for "interrupt and
-- send" counts when it goes, as what it was; a card menu's command does not
-- count; Settings › Replies shows the counts under the states and actions.
local H = require("./focus_runtime")
local Fake = require("./fake_ui")
local Model = require("../../lib/model")
local Reply = require("../../lib/reply")
local SendCounts = require("../../lib/send_counts")
local TextEdit = require("../../lib/textedit")
local U = require("../../lib/ui")
local VQuick = require("../../lib/v_quick")
local sample = require("../samples/model")
local Cases = {}

local function check(name, ok, detail)
	assert(ok, name .. (if detail then ": " .. detail else ""))
	print("ok send counts: " .. name)
end

local function copy(value)
	if type(value) ~= "table" then return value end
	local out = {}
	for k, v in value do out[k] = copy(v) end
	return out
end

-- Every count summed, to show a send that does not count leaves them alone.
local function total(counts)
	local n = 0
	for _, row in (if counts ~= nil then counts.states else {}) do
		for _, v in row do n += v end
	end
	return n
end

local function get(counts, state, source)
	local row = if counts ~= nil then counts.states[state] else nil
	return if row ~= nil then row[source] or 0 else 0
end

function Cases.run(R)
	local roster = R.init(H.cx, nil)
	local list = copy(sample.list)
	list.at = os.time()
	R.adopt(roster, list, os.time())
	local ui = roster.ui
	local function agent(pane) return Model.by_pane(roster.list.agents, pane) end
	local function counts() return SendCounts.read(H.tern) end
	local function type_into(pane, text)
		local draft = Reply.draft(ui, agent(pane), os.time())
		TextEdit.set(draft.buf, text)
		return draft
	end

	-- The roster sees a guess even if the card sleeps before its first
	-- open. A reload must save an empty field after ×, not just its text.
	do
		local first = R.init(H.cx, nil)
		local cards = copy(list)
		local a = Model.by_pane(cards.agents, 108)
		a.omp_session, a.guess_turn = "session", "answer"
		a.prediction, a.guesses = "Proceed", { "Proceed", "Wait", "Explain" }
		R.adopt(first, cards, os.time())
		local asleep = copy(cards)
		local sleeping = Model.by_pane(asleep.agents, 108)
		sleeping.sleep, sleeping.prediction, sleeping.guesses = "asleep", nil, nil
		R.adopt(first, asleep, os.time())
		local d = Reply.draft(first.ui, sleeping, os.time())
		check("an unopened sleeping card keeps its guess", d.buf.text == "Proceed" and Reply.typed(d) == "")
		Reply.clear(d)
		local second = R.init(H.cx, H.block.save(first))
		R.adopt(second, asleep, os.time())
		local restored = Reply.draft(second.ui, sleeping, os.time())
		check("reload keeps the empty field and its selected hint", restored.buf.text == "" and Reply.ghost(restored) == "Wait")
		Reply.use_guess(restored)
		local third = R.init(H.cx, H.block.save(second))
		R.adopt(third, asleep, os.time())
		local held = Reply.draft(third.ui, sleeping, os.time())
		check("reload keeps a taken alternative as a guess", held.buf.text == "Wait" and held.predicted == "Wait" and Reply.guess_count(held) == 3)
		local moved = copy(asleep)
		Model.by_pane(moved.agents, 108).pane = 208
		H.values.moves_v1 = { schema = 1, panes = { ["108"] = { to = 208, at = os.time(), session = "session" } } }
		R.adopt(third, moved, os.time())
		H.values.moves_v1 = nil
		check("a direct restart carries the guess to the same session's new pane", third.ui.drafts["208"] and third.ui.drafts["208"].predicted == "Wait")
	end

	-- 109: idle, no reason, context 88 %.
	local sent = #roster.outbox
	type_into(109, "prune the rest")
	R.send(roster, 109, nil, nil, nil, nil, nil, "field")
	local c = counts()
	check("a typed reply counts as typed under every state that held", #roster.outbox == sent + 1 and get(c, "turn", "typed") == 1 and get(c, "context", "typed") == 1)

	-- 108: idle, no reason; omp's guess fills its empty field.
	agent(108).prediction = "Check the backups again tomorrow"
	local guessed = Reply.draft(ui, agent(108), os.time())
	check("the guess fills the empty field", guessed.predicted == "Check the backups again tomorrow")
	R.send(roster, 108, nil, nil, nil, nil, nil, "field")
	c = counts()
	check("omp's guess sent unedited counts as a guess", get(c, "turn", "guess") == 1 and get(c, "turn", "typed") == 1)

	-- 101: asks; an edited guess is your own text.
	agent(101).prediction = "Migrate now"
	local edited = Reply.draft(ui, agent(101), os.time())
	Reply.insert(edited, ", please")
	R.send(roster, 101, nil, nil, nil, nil, nil, "field")
	c = counts()
	check("an edited guess counts as typed", get(c, "asks", "typed") == 1 and get(c, "asks", "guess") == 0)

	-- 104: blocked; its quick action.
	local n_unblock, unblock = nil, nil
	for n, a in roster.settings.actions do
		if a.label == "unblock" then n_unblock, unblock = n, a end
	end
	R.select(roster, 104)
	R.perform(roster, "quick", VQuick.tap(agent(104), n_unblock, unblock))
	c = counts()
	check("a quick action counts as an action, and as itself", get(c, "blocked", "action") == 1 and c.actions[SendCounts.id(unblock)] == 1)

	-- 107: a card menu's command goes through the field and counts nothing.
	local before, queued = total(c), #roster.outbox
	R.perform(roster, "cmd", "107:compact")
	check("a card menu's command does not count", #roster.outbox == queued + 1 and total(counts()) == before)

	-- 105: working; "interrupt and send" holds the text, which counts when it goes.
	local held = type_into(105, "stop and check the tests")
	R.send(roster, 105, nil, "interrupt", nil, nil, nil, "field")
	check("a held text does not count while it waits", held.stopping == true and held.held_source == "typed" and total(counts()) == before)
	agent(105).state = "idle"
	R.stopped(roster)
	H.clock += 1000
	R.stopped(roster)
	c = counts()
	check("a held text counts as what it was when it goes", get(c, "turn", "typed") == 3 and get(c, "working", "typed") == 0, tostring(get(c, "turn", "typed")))

	-- A quick action omp holds while the agent works ("/compact remote") waits
	-- in the field: sent as it was, it counts as that action; edited, as typed.
	local compact = { label = "compact", prompt = "/compact remote", when = { "working" } }
	table.insert(roster.settings.actions, compact)
	local n_compact = #roster.settings.actions
	-- A card whose last send went: omp has it, and the field is empty again.
	local function finish(pane)
		local draft = Reply.draft(ui, agent(pane), os.time())
		if draft.id ~= nil then R.absorb(roster, draft.id, { status = "sent" }) end
		Reply.clear(draft)
	end
	R.select(roster, 106)
	R.perform(roster, "quick", VQuick.tap(agent(106), n_compact, compact))
	local held_cmd = Reply.draft(ui, agent(106), os.time())
	check("a held quick action waits in the field as that action", held_cmd.after_turn == true and held_cmd.held_source == "action:" .. SendCounts.id(compact), tostring(held_cmd.held_source))
	Reply.insert(held_cmd, " now")
	check("an edit makes it your own text", held_cmd.held_source == "typed")
	before = total(counts())
	agent(106).state = "idle"
	R.stopped(roster)
	H.clock += 1000
	R.stopped(roster)
	c = counts()
	check("an edited held action counts as typed when it goes", total(c) > before and c.actions[SendCounts.id(compact)] == nil)
	finish(105)
	agent(105).state = "working"
	local turn_actions = get(counts(), "turn", "action")
	R.select(roster, 105)
	R.perform(roster, "quick", VQuick.tap(agent(105), n_compact, compact))
	agent(105).state = "idle"
	R.stopped(roster)
	H.clock += 1000
	R.stopped(roster)
	c = counts()
	check("an unedited held action counts as that action when it goes", c.actions[SendCounts.id(compact)] == 1 and get(c, "turn", "action") == turn_actions + 1)

	-- 101: the marks on the reply write an answer: sent as written, it is the agent's option.
	finish(101)
	local question = "Which do you want: migrate now, or keep both readers for a week?"
	agent(101).reason = { kind = "asks", source = "classifier", need = question, requests = {
		{ quote = question, kind = "decide", need = "Pick a path", required = true, only_user = true, answer = "choice", options = { "Migrate now", "Keep both readers for a week" } },
	} }
	-- Typed words, then a pick taken back: what is left is your own text.
	type_into(101, "my own words")
	local turn = require("../../lib/asks").turn_key(agent(101))
	R.perform(roster, "ask-all", "101:00")
	check("Your call from another turn leaves the draft intact", Reply.draft(ui, agent(101), os.time()).buf.text == "my own words")
	R.perform(roster, "ask-pick", "101:1:o1:00")
	check("a chip of another turn writes nothing", Reply.draft(ui, agent(101), os.time()).buf.text == "my own words")
	R.perform(roster, "ask-pick", "101:1:o1:" .. turn)
	R.perform(roster, "ask-pick", "101:1:o1:" .. turn)
	local unpicked = Reply.draft(ui, agent(101), os.time())
	check("a pick taken back leaves no option tag", unpicked.composed == nil and string.find(unpicked.buf.text, "my own words", 1, true) ~= nil, unpicked.buf.text)
	Reply.clear(unpicked)
	R.perform(roster, "ask-pick", "101:1:o1:" .. turn)
	local picked = Reply.draft(ui, agent(101), os.time())
	check("a pick writes the answer into the field", picked.composed ~= nil and picked.buf.text == picked.composed, picked.buf.text)
	local options_before = get(counts(), "asks", "option")
	R.send(roster, 101, nil, nil, nil, nil, nil, "field")
	check("the answer the marks wrote counts as the agent's option", get(counts(), "asks", "option") == options_before + 1)

	-- A command a card menu queued while the agent works, replaced by your own
	-- reply before the turn ends: your reply counts as typed when it goes.
	finish(106)
	agent(106).state = "working"
	R.perform(roster, "cmd", "106:compact remote")
	local queued_cmd = Reply.draft(ui, agent(106), os.time())
	check("the menu's command waits in the field and counts nothing yet", queued_cmd.after_turn == true and queued_cmd.held_source == nil)
	Reply.replace(queued_cmd, "never mind, just stop after this step")
	local typed_before = get(counts(), "turn", "typed")
	agent(106).state = "idle"
	R.stopped(roster)
	H.clock += 1000
	R.stopped(roster)
	check("your reply in its place counts as typed when it goes", get(counts(), "turn", "typed") == typed_before + 1)

	-- Settings › Replies shows them.
	U.use(Fake.ui)
	local root = U.div("root", VQuick.settings_page(R.ctx(roster), { kind = "settings", sel = 0 } :: any, {}, 20, false), "root")
	local blocked = Fake.by_key(Fake.by_key(root, "prev"), "blocked")
	local line = Fake.by_key(blocked, "c")
	check("under a state, a line of how the sends went", line ~= nil and line.p.text == "1 action", if line ~= nil then line.p.text else "none")
	check("the preview says what the counts are and since when", string.find(Fake.text(Fake.by_key(root, "prev")), "Sends from Simul since", 1, true) ~= nil)
	local unblock_row = Fake.by_key(root, "row-" .. (20 + n_unblock))
	local sends = Fake.by_key(unblock_row, "sends")
	check("an action's line shows its own count", sends ~= nil and sends.p.text == "1 send", if sends ~= nil then sends.p.text else "none")
end

return Cases
