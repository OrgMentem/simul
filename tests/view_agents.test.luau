--!nonstrict
-- Run with: luau tests/view_agents.test.luau
-- View 1 (lib/v_top.luau, lib/v_lanes.luau, lib/v_card.luau) through the fake
-- `tern.ui`: every agent once at its Contracts path, header counts, the open
-- card's exact text, dialog cards, the reply area and its draft states, quick
-- replies, reasons, zero counts, all clear, the banners, the act table and
-- lowercase labels.
local C = require("../lib/contracts")
local Cold = require("../lib/cold")
local Dock = require("../lib/v_dock")
local Fake = require("./helpers/fake_ui")
local Lanes = require("../lib/v_lanes")
local Mark = require("../lib/composer_mark")
local Model = require("../lib/model")
local Reply = require("../lib/reply")
local Top = require("../lib/v_top")
local Row = require("../lib/v_row")
local TextEdit = require("../lib/textedit")
local Palette = require("../lib/palette")
local U = require("../lib/ui")
local sample = require("./samples/model")

U.use(Fake.ui)

local T = require("./helpers/check")
local check = T.check

local NOW = sample.now

local function clone(value)
	if type(value) ~= "table" then
		return value
	end
	local out = {}
	for key, item in value do
		out[key] = clone(item)
	end
	return out
end

local SETTINGS = { sound = true, all_windows = false, actions = C.default_actions() }

local function with_actions(actions)
	return { sound = true, all_windows = false, actions = actions }
end

-- Puts typed text in a draft.
local function fill(draft, text: string)
	TextEdit.set(draft.buf, text)
end

-- A context over a fresh copy of the sample list.
local function ctx_of(over)
	over = over or {}
	local list = if over.list == false then nil else clone(over.list or sample.list)
	local ui = {
		view = over.view or "agents",
		lane = over.lane or "needs",
		cursor = over.cursor or { needs = 102 },
		open = over.open,
		editing = over.editing,
		drafts = {},
		gen = "g1",
		counter = 1,
	}
	return {
		list = list,
		ui = ui,
		settings = over.settings or SETTINGS,
		now = NOW,
		detail = over.detail,
	}
end

-- The tree roster.luau builds around the lanes, with the keys the paths use.
-- Every tree must be one Tern would draw: no node with two children of one
-- key (Tern refuses the whole view; Simul 0.262.0, a warm idle crew card).
local function app_of(ctx)
	local kids = {}
	local note = Top.note(ctx)
	if note ~= nil then
		table.insert(kids, note)
	end
	table.insert(kids, U.div("ar-body", { Lanes.render(ctx) }, "body"))
	table.insert(kids, Row.render(ctx))
	local root = U.div("", { U.div(C.root_class(ctx.ui, ctx.list), kids, "app") }, "main")
	local duplicate = Fake.duplicate_key(root)
	if duplicate ~= nil then
		error("a view Tern would refuse: " .. duplicate, 2)
	end
	return root
end

local function card_of(root, agent)
	return Fake.path(root, C.path_card(agent.lane, agent.pane))
end

-- The mark inside a card's reply field and the note over it. Only the reply
-- node is searched: the header's tile has the key `mark` too.
local function mark_of(card)
	return Fake.by_key(Fake.by_key(card, "reply"), "mark")
end
local function note_of(card)
	for _, node in card.c or {} do
		if node.p ~= nil and node.p.class == "ar-reply-note" then return node end
	end
	return nil
end

local function text_of(node)
	return Fake.text(node)
end

local function acts_under(node)
	local out = {}
	Fake.walk(node, function(n)
		local act = Fake.act(n)
		if act ~= nil then
			table.insert(out, act)
		end
	end)
	return out
end

local function has_act(node, act)
	for _, found in acts_under(node) do
		if found == act then
			return true
		end
	end
	return false
end

-- Tern 1.0.2's copy of a node (view/acts.rs copy_text): every child, a hidden
-- one too; a node other than an `el` that has a `text` is that text alone.
local function copy_of(node)
	local own = node.p.text
	if node.k ~= "el" and own ~= nil and own ~= "" then
		return own
	end
	local parts = {}
	if own ~= nil and own ~= "" then
		table.insert(parts, own)
	end
	for _, child in node.c or {} do
		local text = copy_of(child)
		if text ~= "" then
			table.insert(parts, text)
		end
	end
	return table.concat(parts, "\n")
end

-- The node whose menu a hold on `target` opens: the innermost from it up to
-- `top` that carries one.
local function held(top, target)
	local out = nil
	Fake.walk(top, function(node, parents)
		if node ~= target then
			return
		end
		local at, i = node, #parents
		while at ~= nil and (at.p.actions == nil or at.p.actions.menu == nil) do
			at, i = parents[i], i - 1
		end
		out = at
	end)
	return out
end

-- The copy row of `menu`, in its submenus too.
local function copy_row(menu)
	for _, entry in menu or {} do
		if type(entry) == "table" then
			if entry.id == "copy" then
				return entry
			end
			local inner = if entry.items ~= nil then copy_row(entry.items) else nil
			if inner ~= nil then
				return inner
			end
		end
	end
	return nil
end

local function by_pane(list, pane)
	for _, agent in list.agents do
		if agent.pane == pane then
			return agent
		end
	end
	error("no agent " .. pane)
end

local STACK = { needs = "a", working = "a", idle = "b" }

local LONG = "Which layout should the lanes use?\n\n- **A**: four lanes\n- **B**: two stacks\n\n```lua\nlocal x = 1\n```\n\nThe whole message, with <angle> brackets and a very long link https://example.com/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"

-- Every agent has exactly one node `a<pane>`, and Contracts.path_card finds it.
do
	local ctx = ctx_of()
	local root = app_of(ctx)
	local all_ok, detail = true, ""
	for _, agent in ctx.list.agents do
		local nodes = Fake.all(root, function(n)
			return n.p.key == "a" .. agent.pane
		end)
		local at_path = card_of(root, agent)
		if #nodes ~= 1 or at_path ~= nodes[1] then
			all_ok, detail = false, detail .. " " .. agent.pane .. ":" .. #nodes .. (if at_path == nil then ":nopath" else "")
		end
	end
	check("each agent has one node a<pane> at its Contracts path", all_ok, detail)
	check("the roster shows no node of kind agent", #Fake.all(root, function(n)
		return n.k == "agent"
	end) == 0)
	check("no other node is keyed like a card", #Fake.all(root, function(n)
		return type(n.p.key) == "string" and string.match(n.p.key, "^a%d+$") ~= nil
	end) == #ctx.list.agents)
end

-- The same holds with a card open, with a detail, and with drafts.
do
	local all_ok, detail = true, ""
	for _, agent in sample.list.agents do
		local ctx = ctx_of({ open = agent.pane, cursor = { [agent.lane] = agent.pane }, detail = { pane = agent.pane, text = LONG, cut = false, unavailable = false, pending = false, tasks = { { text = "Write it", status = "in_progress" } }, tools = { { name = "edit", target = "a.css" } } } })
		local root = app_of(ctx)
		local nodes = Fake.all(root, function(n)
			return n.p.key == "a" .. agent.pane
		end)
		if #nodes ~= 1 or card_of(root, agent) ~= nodes[1] then
			all_ok, detail = false, detail .. " " .. agent.pane
		end
	end
	check("an open card keeps its one node and its path", all_ok, detail)
end

-- Cards come in Model.lane order.
do
	local ctx = ctx_of()
	local root = app_of(ctx)
	local all_ok, detail = true, ""
	for lane, stack in STACK do
		local body = Fake.path(root, "main.app.body.lanes." .. stack .. "." .. lane .. ".body.inner")
		local got = {}
		for _, child in body.c do
			if type(child.p.key) == "string" and string.match(child.p.key, "^a%d+$") then
				table.insert(got, child.p.key)
			end
		end
		local want = {}
		for _, agent in Model.lane(ctx.list, lane) do
			table.insert(want, "a" .. agent.pane)
		end
		if table.concat(got, ",") ~= table.concat(want, ",") then
			all_ok, detail = false, detail .. " " .. lane .. ": " .. table.concat(got, ",") .. " vs " .. table.concat(want, ",")
		end
	end
	check("each lane lists its agents in Model.lane order", all_ok, detail)
end

-- Header counts equal the lane sizes; the one row's lane toggle agrees.
do
	local ctx = ctx_of()
	local root = app_of(ctx)
	local total, all_ok, detail = 0, true, ""
	for lane, stack in STACK do
		local size = #Model.lane(ctx.list, lane)
		total += size
		local head = Fake.path(root, "main.app.body.lanes." .. stack .. "." .. lane .. ".head")
		local count = Fake.path(root, "main.app.body.lanes." .. stack .. "." .. lane .. ".head.n")
		if head == nil or count == nil or count.p.text ~= tostring(size) then
			all_ok, detail = false, detail .. " head " .. lane
		end
		if head ~= nil and Fake.act(head) ~= "lane=" .. lane then
			all_ok, detail = false, detail .. " head act " .. lane
		end
		-- The toggle shows needs and working while the needs lane is shown.
		if lane == "needs" or lane == "working" then
			local half = Fake.path(root, "main.app.row.lane." .. lane)
			local n = if half ~= nil then Fake.by_key(half, "n") else nil
			if n == nil or string.match(n.p.text, "(%d+)$") ~= tostring(size) then
				all_ok, detail = false, detail .. " toggle " .. lane
			end
		end
	end
	check("header and lane toggle counts equal the lane sizes", all_ok, detail)
	check("the lane counts add up to the agents", total == #ctx.list.agents)
	check("the header of the cursor lane is active", Fake.has_class(Fake.path(root, "main.app.body.lanes.a.needs.head"), "is-active") and not Fake.has_class(Fake.path(root, "main.app.body.lanes.a.working.head"), "is-active"))
	do
		local switched = ctx_of({ lane = "working", cursor = { working = 105 } })
		switched.ui.search_open = true
		local lanes = Lanes.render(switched)
		check("the lane buttons report the new selection while Find owns the keys",
			Fake.path(lanes, "lanes.a.working.head").p.attrs["aria-pressed"] == "true"
			and Fake.path(lanes, "lanes.a.needs.head").p.attrs["aria-pressed"] == "false")
	end
end

-- The open card passes the complete source and the agent's folder to Tern.
do
	local ctx = ctx_of({ open = 101, cursor = { needs = 101 }, detail = { pane = 101, text = LONG, cut = false, unavailable = false, pending = false } })
	local root = app_of(ctx)
	local card = card_of(root, by_pane(ctx.list, 101))
	local md = Fake.all(card, function(n)
		return n.k == "md"
	end)
	check("an open card keeps the full message in one native Markdown node", #md == 1 and md[1].p.text == LONG)
	check("the native code head uses the card's folder", #md == 1 and md[1].p.cwd == by_pane(ctx.list, 101).cwd
		and md[1].p.run ~= false and md[1].p.icons == true and md[1].p.head == "always")
	check("an open card has the class is-open and is the cursor", Fake.has_class(card, "is-open") and Fake.has_class(card, "is-cursor"))
	check("an open card names its need sentence", string.find(text_of(card), "Which do you want: migrate now", 1, true) ~= nil)
	local order = {}
	for _, child in card.c do
		table.insert(order, child.p.key)
	end
	check("an open card orders its parts: the cache line, the header, the message, the context line, then the answer area", table.concat(order, ",") == "cache,main,body,ctx,quick,reply", table.concat(order, ","))
	local reply_at, body_at
	for i, child in card.c do
		if child.p.key == "reply" then
			reply_at = i
		elseif child.p.key == "body" then
			body_at = i
		end
	end
	check("in the open card the reply node comes after the message node", reply_at ~= nil and body_at ~= nil and body_at < reply_at)
	check("the full message still sits in the card's body at its path", Fake.path(app_of(ctx), C.path_card("needs", 101) .. ".body.inner.from.mine.text") ~= nil and Fake.path(app_of(ctx), C.path_editor("needs", 101)) ~= nil)
	check("a closed card has no Markdown body", #Fake.all(card_of(app_of(ctx_of()), by_pane(ctx.list, 101)), function(n)
		return n.k == "md"
	end) == 0)

	local cut = ctx_of({ open = 101, detail = { pane = 101, text = LONG, cut = true, unavailable = false, pending = false } })
	local cut_card = card_of(app_of(cut), by_pane(cut.list, 101))
	check("a cut message says the rest is in the pane", string.find(text_of(cut_card), "The rest is in the pane", 1, true) ~= nil)
	check("Run stays off for a cut final message", Fake.find(cut_card, function(n) return n.k == "md" and n.p.text == LONG end).p.run == false)

	-- An earlier reply the feed holds only the end of starts at its first
	-- whole line under a note, never with "…" before a half word.
	local tail = "re-document is code.\n- A fence that opens on a list marker stays Markdown."
	local part = ctx_of({ open = 101, detail = { pane = 101, text = "Done.", cut = false, unavailable = false, pending = false,
		earlier = { { text = tail, cut = true }, { text = "Whole reply.", after = { "async-result" } } } } })
	local part_card = card_of(app_of(part), by_pane(part.list, 101))
	local part_text = text_of(part_card)
	check("Run stays off when an earlier reply lost its start", Fake.find(Fake.by_key(part_card, "reply1"), function(n) return n.k == "md" end).p.run == false)
	check("a cut earlier reply starts at a whole line under a note that its start is in the pane",
		string.find(part_text, "Its start is in the pane", 1, true) ~= nil and string.find(part_text, "re-document", 1, true) == nil
		and string.find(part_text, "A fence that opens", 1, true) ~= nil and string.find(part_text, "…", 1, true) == nil
		and select(2, string.gsub(part_text, "Its start is in the pane", "")) == 1, part_text)

	part.detail.earlier = { { text = LONG } }
	local preview = Fake.by_key(card_of(app_of(part), by_pane(part.list, 101)), "reply1")
	local fold = string.match(Fake.act(preview), "^stream%-toggle=(.*)$")
	check("a folded earlier reply disables Run", Fake.find(preview, function(n) return n.k == "md" end).p.run == false)
	part.ui.folds = { [fold] = true }
	local expanded = Fake.by_key(card_of(app_of(part), by_pane(part.list, 101)), "reply1")
	local whole_md = Fake.find(expanded, function(n) return n.k == "md" end)
	check("opening the whole earlier reply enables Run in its folder", whole_md.p.cwd == by_pane(part.list, 101).cwd and whole_md.p.run ~= false)

	local gone = ctx_of({ open = 101, detail = { pane = 101, cut = false, unavailable = true, pending = false } })
	local said = by_pane(gone.list, 101).text
	local function drawn(card: any): any
		return Fake.find(Fake.by_key(card, "text"), function(n) return n.k == "md" end)
	end
	local gone_card = card_of(app_of(gone), by_pane(gone.list, 101))
	check("an unavailable message says so under the list's text", string.find(text_of(gone_card), "Whole message unavailable · open the pane", 1, true) ~= nil
		and drawn(gone_card).p.text == said)

	local wait = ctx_of({ open = 101, detail = { pane = 101, cut = false, unavailable = false, pending = true } })
	local wait_card = card_of(app_of(wait), by_pane(wait.list, 101))
	local cue = Fake.by_key(Fake.by_key(wait_card, "note"), "wait")
	check("a pending message shows a spinner inside the card", cue ~= nil and cue.p.title == "Loading the message"
		and Fake.find(cue, function(n) return n.k == "spinner" end) ~= nil)
	check("and the list's text over it", said ~= nil and said ~= "" and drawn(wait_card).p.text == said)

	local bare = by_pane(wait.list, 101)
	bare.markdown = "## Done\n\n- **Two** files"
	local early = drawn(card_of(app_of(wait), bare))
	check("the message's start is styled before the whole message arrives, with no Run", early.p.text == bare.markdown and early.p.run == false)
	wait.detail = nil
	local none = drawn(card_of(app_of(wait), bare))
	check("and before the card has any detail", none ~= nil and none.p.text == bare.markdown)
	wait.detail = { pane = 101, cut = false, unavailable = false, pending = true }
	bare.markdown = nil
	bare.text = nil
	local bare_card = card_of(app_of(wait), bare)
	check("with no text in the list the spinner stands alone", Fake.by_key(bare_card, "text") == nil and Fake.by_key(Fake.by_key(bare_card, "note"), "wait") ~= nil)
	bare.text = said

	local other = ctx_of({ open = 101, detail = { pane = 999, text = "elsewhere", cut = false, unavailable = false, pending = false } })
	check("a detail of another pane is not shown", string.find(text_of(card_of(app_of(other), by_pane(other.list, 101))), "elsewhere", 1, true) == nil)
end

-- A fresh idle conversation has no reply to load. A failed read of a
-- known reply without even a preview still needs its recovery note.
do
	local ctx = ctx_of({ lane = "idle", open = 108, cursor = { idle = 108 },
		detail = { pane = 108, text = "", cut = false, pending = false, unavailable = false,
			stream = { items = {}, omitted = 0, answers = {} } } })
	local idle = by_pane(ctx.list, 108)
	idle.text = nil
	local empty = card_of(app_of(ctx), idle)
	check("an empty conversation opens the reply area without a message or a loading note",
		Fake.by_key(empty, "reply") ~= nil and Fake.by_key(empty, "body") == nil)
	idle.turn_chars = 42
	ctx.detail.text, ctx.detail.unavailable = nil, true
	local failed = card_of(app_of(ctx), idle)
	check("a known reply that could not be read still offers the pane",
		string.find(text_of(failed), "Message unavailable · open the pane", 1, true) ~= nil)
end

-- A finished turn with an answered question and no final reply.
do
	local ctx = ctx_of({ open = 101, detail = { pane = 101, text = "", cut = false, unavailable = false, pending = false,
		stream = { items = {}, omitted = 0, answers = { { question = "Continue?", answer = "Yes" } }, answers_at = NOW } } })
	local card = card_of(app_of(ctx), by_pane(ctx.list, 101))
	local text = text_of(card)
	check("a turn with no final reply still shows the answer to its question",
		string.find(text, "Continue?", 1, true) ~= nil and string.find(text, "You answered", 1, true) ~= nil
		and string.find(text, "Message unavailable", 1, true) == nil, text)
end

-- The window cannot read the controls. The host still has the open HTML
-- ask, or just the text Tern supplied. Opening the card must keep it.
do
	local Forms = require("../lib/form_answers")
	local source = Forms.source
	local form = require("../lib/form").parse([[<form><fieldset><legend>Which build?</legend>
		<label><input type="radio" name="build" value="a">Stable</label>
		<label><input type="radio" name="build" value="b">Preview</label></fieldset>
		<label>Key<input type="password" name="key" value="private-value"></label></form>]])
	for _, open in { false, true } do
		local ctx = ctx_of({ open = if open then 102 else nil, detail = { pane = 102, pending = false, unavailable = false, cut = false } })
		local agent = by_pane(ctx.list, 102)
		agent.dialog, agent.reason.kind = nil, "waiting"
		agent.text, agent.program = "Allow this command?", "claude"
		Forms.source = source
		local text = text_of(card_of(app_of(ctx), agent))
		check("a waiting card keeps the session prompt, open=" .. tostring(open),
			text:find("Allow this command?", 1, true) and not text:find("Answer in its pane", 1, true), text)
		Forms.source = function(pane) return if pane == 102 then form else nil end
		local card = card_of(app_of(ctx), agent)
		text = text_of(card)
		check("the open form beats the last message, open=" .. tostring(open),
			text:find("Which build?", 1, true) and not text:find("Allow this command?", 1, true)
			and not text:find("Answer in its pane", 1, true) and not text:find("private-value", 1, true), text)
		if open then
			check("the fallback lists options and the next question without sending controls",
				text:find("Stable · Preview", 1, true) and text:find("Key", 1, true)
				and not has_act(card, "answer=102:1"), text)
		end
		Forms.source = source
		for _, undrawn in { false, true } do
			agent.text, agent.program, agent.undrawn = "Done.", "omp", if undrawn then true else nil
			text = text_of(card_of(app_of(ctx), agent))
			check("an omp agent's last reply does not stand for a dialog the card cannot read, open=" .. tostring(open),
				(text:find("Answer in its pane", 1, true) ~= nil) == not undrawn, text)
		end
		agent.undrawn = nil
		agent.text = nil
		check("only an unreadable prompt needs the pane", text_of(card_of(app_of(ctx), agent)):find("Answer in its pane", 1, true) ~= nil)
	end
end

-- A dialog card: plain question and options, no editor.
do
	for _, open in { false, true } do
		local ctx = ctx_of({ open = if open then 102 else nil, cursor = { needs = 102 } })
		local card = card_of(app_of(ctx), by_pane(ctx.list, 102))
		local label = if open then "an open dialog card" else "a closed dialog card"
		check(label .. " has no answer editor", #Fake.all(card, function(n)
			return n.k == "editor" and n.p.class ~= nil
		end) == 0)
		check(label .. " has no quick replies", Fake.by_key(card, "quick") == nil)
		check(label .. " shows the question and options as text", string.find(text_of(card), "Push tag v2.4.0 to origin?", 1, true) ~= nil and string.find(text_of(card), "Options: yes · no", 1, true) ~= nil)
		check(label .. " does not redirect a readable question", string.find(text_of(card), "Answer in its pane", 1, true) == nil)
		check(label .. " has the close icon", Fake.act(Fake.by_key(card, "close")) == "sheet-close=102" and Fake.act(Fake.by_key(card, "main")) == "head=102")
		check(label .. " has no md body", #Fake.all(card, function(n)
			return n.k == "md"
		end) == 0)
	end
end

-- A dialog read from the agent's pane: the card answers it (lib/v_card.luau,
-- "The dialog").
do
	local QUESTION = "Push tag v2.4.0 to origin?"
	local function live_ctx(live, over)
		over = over or {}
		local ctx = ctx_of({ open = over.open, cursor = { needs = 102 } })
		local agent = by_pane(ctx.list, 102)
		agent.dialog = { question = over.question or QUESTION, options = over.options or { "Push it now", "Not yet" }, live = live }
		ctx.ui.answers = over.answers
		ctx.ui.checks = over.checks
		ctx.ui.answer_input = over.answer_input
		return ctx, agent
	end
	local function question(extra)
		local live = { step = "question", multi = false, picked = { false, false }, other = true, recommended = 2 }
		for k, v in extra or {} do
			live[k] = v
		end
		return live
	end
	local function spinners(node)
		return #Fake.all(node, function(n)
			return n.k == "spinner"
		end)
	end
	local function answer_acts(node)
		local out = {}
		for _, act in acts_under(node) do
			if string.sub(act, 1, 6) == "answer" then
				table.insert(out, act)
			end
		end
		return out
	end

	local ctx, agent = live_ctx(question())
	local card = card_of(app_of(ctx), agent)
	local ask = Fake.by_key(card, "ask")
	check("a live dialog's rows sit under the header, out of its tap area", ask ~= nil and Fake.by_key(Fake.by_key(card, "main"), "o1") == nil)
	check("a tap on an option answers with it", string.find(Fake.act(Fake.by_key(ask, "o1")) or "", "^answer=102:1:%x+%-%x+$") ~= nil and string.find(Fake.act(Fake.by_key(ask, "o2")) or "", "^answer=102:2:%x+%-%x+$") ~= nil)
	check("the own-answer trigger is already an editor", Fake.by_key(Fake.by_key(ask, "other"), "editor").p.placeholder == "Your own answer…")
	-- A tap on a closed card's field focuses it and opens the card: the field
	-- must keep its node, or the focus (and the phone's keyboard) is lost.
	local closed_path = Fake.path(app_of(ctx), C.path_card("needs", 102) .. ".scroll.inner.ask.other.editor")
	ctx.ui.open = 102
	check("a dialog field keeps its path when its card opens", closed_path ~= nil and Fake.path(app_of(ctx), C.path_card("needs", 102) .. ".scroll.inner.ask.other.editor") ~= nil)
	ctx.ui.open = nil
	local strip = Fake.by_key(card, "cache")
	check("a closed dialog card with a field keeps its menu per part, and the strip offers no empty copy",
		held(card, Fake.by_key(ask, "other")) == nil and copy_row(Fake.by_key(card, "main").p.actions.menu).label == "Copy header text"
			and held(card, strip) == strip and copy_row(strip.p.actions.menu).hidden == true)
	check("the recommended option says so", string.find(text_of(Fake.by_key(ask, "o2")), "Recommended", 1, true) ~= nil and string.find(text_of(Fake.by_key(ask, "o1")), "Recommended", 1, true) == nil)
	check("a live dialog does not send you to its pane", string.find(text_of(card), "Answer in its pane", 1, true) == nil and string.find(text_of(card), "options:", 1, true) == nil)
	check("a single-select question has no button: a tap sends", not has_act(card, "answer-go=102"))
	do
		local formctx, formagent = live_ctx({ step = "question", multi = false, picked = {}, other = false, form = true, all = true, fields = {
			{ label = "Pick", kind = "many", options = { "A" }, picked = { false }, other = false, open = false, more = 2, beyond = { 21 } },
			{ label = "One", kind = "one", options = { "B" }, picked = { false }, other = false, open = false, more = 1 },
		} }, { options = {} })
		local text = text_of(card_of(app_of(formctx), formagent))
		check("a form field says what the card leaves out, and what is ticked there",
			string.find(text, "2 more options in its pane, 1 ticked", 1, true) ~= nil and string.find(text, "1 more option in its pane", 1, true) ~= nil, text)
		local cutctx = ctx_of({ cursor = { needs = 102 } })
		local cutagent = by_pane(cutctx.list, 102)
		cutagent.dialog = { question = QUESTION, options = { "yes" }, more = 3 }
		check("a question read from the call counts the options it leaves out",
			string.find(text_of(card_of(app_of(cutctx), cutagent)), "Options: yes · 3 more in its pane", 1, true) ~= nil)
	end
	do
		local pillctx, pillagent = live_ctx({ step = "question", multi = false, picked = {}, other = false, form = true, all = true, fields = {
			{ label = "Pick", kind = "one", options = { "A", "G" }, at = { 1, 7 }, picked = { false, true }, other = false, open = false, folded = true, unseen = true },
		} }, { options = {} })
		local pills = card_of(app_of(pillctx), pillagent)
		local stamp = require("../lib/ask_keys").field_id(pillagent, pillagent.dialog, pillagent.dialog.live)
		check("a tap on a pill's row names its option's number", has_act(pills, "answer-field=102:1:7" .. stamp) and not has_act(pills, "answer-field=102:1:2" .. stamp))
		check("a card that cannot see every tick says so", string.find(text_of(pills), "More may be ticked in its pane", 1, true) ~= nil)
		pillagent.dialog.live.fields[1].disabled = { true }
		pills = card_of(app_of(pillctx), pillagent)
		local first, last = Fake.by_key(pills, "o1"), Fake.by_key(pills, "o7")
		check("a folded choice distinguishes a disabled option from the selected seventh option",
			Fake.act(first) == nil and first.p.attrs["aria-disabled"] == "true" and first.p.attrs["aria-pressed"] == "false"
			and last.p.attrs["aria-pressed"] == "true" and last.p.attrs["aria-disabled"] == nil and Fake.act(last) ~= nil)
	end
	check("one question shows no place", string.find(text_of(card), "question 1 of", 1, true) == nil)

	ctx, agent = live_ctx(question({ at = 2, of = 3, tab = "channel" }))
	card = card_of(app_of(ctx), agent)
	check("several questions show the place and name", string.find(text_of(card), "Question 2 of 3 · channel", 1, true) ~= nil)

	-- omp's selector (a `cfg://` approval, an extension's select): its rows
	-- alone, with no note field (lib/ask.luau `read_selector`).
	ctx, agent = live_ctx(question())
	check("a plain question offers a note on each option", Fake.by_key(Fake.by_key(card_of(app_of(ctx), agent), "ask"), "note1") ~= nil)
	ctx, agent = live_ctx({ step = "question", multi = false, picked = { false, false }, other = false, bare = true })
	card = card_of(app_of(ctx), agent)
	ask = Fake.by_key(card, "ask")
	check("a selector's row answers with a tap", string.find(Fake.act(Fake.by_key(ask, "o1")) or "", "^answer=102:1:%x+%-%x+$") ~= nil and string.find(Fake.act(Fake.by_key(ask, "o2")) or "", "^answer=102:2:%x+%-%x+$") ~= nil)
	check("a selector takes no note and no own answer", Fake.by_key(ask, "note1") == nil and Fake.by_key(ask, "note2") == nil and Fake.by_key(ask, "other") == nil)
	check("a selector does not send you to its pane", string.find(text_of(card), "Answer in its pane", 1, true) == nil)

	-- Checks: the card's own (made since the first tap) over the list's.
	ctx, agent = live_ctx(question({ multi = true, submit = "Next", picked = { true, false } }), { checks = { ["102"] = { question = QUESTION, picked = { false, true } } } })
	card = card_of(app_of(ctx), agent)
	ask = Fake.by_key(card, "ask")
	check("a multi-select option is a check", string.find(Fake.act(Fake.by_key(ask, "o1")) or "", "^answer%-check=102:1:%x+%-%x+$") ~= nil and Fake.has_class(ask, "is-multi"))
	check("its button sends the checks with the dialog's label", string.find(Fake.act(Fake.by_key(ask, "go")) or "", "^answer%-go=102:%x+%-%x+$") ~= nil and string.find(text_of(Fake.by_key(ask, "go")), "Next", 1, true) ~= nil)
	check("the card's own checks show", not Fake.has_class(Fake.by_key(ask, "o1"), "is-picked") and Fake.has_class(Fake.by_key(ask, "o2"), "is-picked"))
	check("the accessible choices report the card's edits, not the pane's earlier checks",
		Fake.by_key(ask, "o1").p.attrs["aria-pressed"] == "false" and Fake.by_key(ask, "o2").p.attrs["aria-pressed"] == "true")
	ctx, agent = live_ctx(question({ multi = true, submit = "Next", picked = { true, false } }), { checks = { ["102"] = { question = "An older question?", picked = { false, true } } } })
	ask = Fake.by_key(card_of(app_of(ctx), agent), "ask")
	check("checks made for another question are not shown", Fake.has_class(Fake.by_key(ask, "o1"), "is-picked") and not Fake.has_class(Fake.by_key(ask, "o2"), "is-picked"))

	-- An answer on its way, then gone through.
	local sending = { ["102"] = { id = "900.g1.4", question = QUESTION, step = "question", pick = 2, done = false, at = NOW } }
	ctx, agent = live_ctx(question(), { answers = sending })
	card = card_of(app_of(ctx), agent)
	check("an answer on its way leaves nothing to tap", #answer_acts(card) == 0)
	check("the chosen answer and its alternatives both report that they cannot take another answer",
		Fake.by_key(card, "o1").p.attrs["aria-disabled"] == "true" and Fake.by_key(card, "o2").p.attrs["aria-disabled"] == "true")
	check("the chosen row shows the spinner, the others fade", spinners(Fake.by_key(card, "o2")) == 1 and Fake.has_class(Fake.by_key(card, "o1"), "is-off") and not Fake.has_class(Fake.by_key(card, "o2"), "is-off"))
	local sent = { ["102"] = { id = "900.g1.4", question = QUESTION, step = "question", pick = 2, done = true, at = NOW } }
	ctx, agent = live_ctx(question(), { answers = sent })
	card = card_of(app_of(ctx), agent)
	check("an answer gone through shows its check, not the spinner", spinners(card) == 0 and Fake.has_class(Fake.find(Fake.by_key(card, "o2"), function(n)
		return Fake.has_class(n, "ar-ask-mark")
	end) :: any, "is-done") and #answer_acts(card) == 0)
	ctx, agent = live_ctx(question(), { answers = { ["102"] = { id = "900.g1.4", question = "An older question?", step = "question", pick = 2, done = false, at = NOW } } })
	check("an answer to another question does not hold this one", #answer_acts(card_of(app_of(ctx), agent)) > 0)

	-- The review, a hidden question.
	ctx, agent = live_ctx({ step = "review", multi = false, picked = {}, other = false, submit = "Submit", notice = "All answered · Submit sends them", answers = { { k = "push", v = "Not yet" }, { k = "notes", v = "“after the merge”" } } }, { question = "push · notes", options = {} })
	card = card_of(app_of(ctx), agent)
	check("the review shows its line and each answer", string.find(text_of(card), "All answered · Submit sends them", 1, true) ~= nil and string.find(text_of(card), "Not yet", 1, true) ~= nil and string.find(text_of(card), "after the merge", 1, true) ~= nil)
	check("the review's button submits", string.find(Fake.act(Fake.by_key(card, "go")) or "", "^answer%-go=102:%x+%-%x+$") ~= nil and string.find(text_of(Fake.by_key(card, "go")), "Submit", 1, true) ~= nil)
	-- The button keeps its label while its own answer is on its way: an arrow in it breathes.
	local review = { step = "review", multi = false, picked = {}, other = false, submit = "Submit", notice = "All answered", answers = { { k = "push", v = "Not yet" } } }
	ctx, agent = live_ctx(review, { question = "push", options = {}, answers = { ["102"] = { id = "900.g1.6", question = "push", step = "review", pick = nil, done = false, at = NOW } } })
	local go = Fake.by_key(card_of(app_of(ctx), agent), "go")
	check("the review's button keeps its label and breathes an arrow while its answer goes", go ~= nil and string.find(text_of(go), "Submit", 1, true) ~= nil and string.find(text_of(go), "Sending", 1, true) == nil and #Fake.by_class(go, "ar-wait") == 1 and Fake.act(go) == nil)
	check("Submit reports the send instead of offering a second submission",
		go.p.attrs["aria-label"] == "Sending your answer" and go.p.attrs["aria-disabled"] == "true")
	ctx, agent = live_ctx({ step = "hidden", multi = false, picked = {}, other = false }, { options = {} })
	card = card_of(app_of(ctx), agent)
	check("a hidden question says so and shows it on a tap", string.find(text_of(card), "Hidden in its pane", 1, true) ~= nil and string.find(Fake.act(Fake.by_key(card, "go")) or "", "^answer%-go=102:%x+%-%x+$") ~= nil and string.find(text_of(Fake.by_key(card, "go")), "Show", 1, true) ~= nil)

	-- omp's own field is open: the open card's field takes the answer.
	local custom = { step = "custom", multi = false, picked = {}, other = false, text = "" }
	ctx, agent = live_ctx(custom, { options = {} })
	card = card_of(app_of(ctx), agent)
	check("a closed card offers a tappable field and back", Fake.by_key(Fake.by_key(card, "other"), "editor") ~= nil and Fake.act(Fake.by_key(card, "back")) == "answer-back=102")
	ctx, agent = live_ctx(custom, { options = {}, open = 102 })
	local draft = require("../lib/field").of(ctx.ui, agent, NOW)
	fill(draft, "after the merge")
	local root = app_of(ctx)
	local editor = Fake.path(root, C.path_card("needs", 102) .. ".scroll.inner.ask.other.editor")
	check("the open card's field takes your answer", editor ~= nil and editor.p.placeholder == "Your answer…")
	card = card_of(root, agent)
	check("its button answers", Fake.act(Fake.by_key(Fake.by_key(card, "other"), "send")) == "send=102" and string.find(text_of(Fake.by_key(card, "other")), "Answer", 1, true) ~= nil)
	check("the open card offers no field button, only back", Fake.by_key(card, "own") == nil and Fake.act(Fake.by_key(card, "back")) == "answer-back=102")
	check("an answer's field offers no quick replies", Fake.by_key(card, "quick") == nil)
	do
		draft.state = "sending"
		local pending = Fake.by_key(Fake.by_key(card_of(app_of(ctx), agent), "other"), "send")
		check("a typed answer reports the pending send even without an arrow",
			Fake.act(pending) == nil and pending.p.attrs["aria-disabled"] == "true" and pending.p.attrs["aria-label"] == "Sending your answer")
	end
	-- A refused answer of your own: a red line above that field, the editor
	-- under it, never under the field.
	draft.state, draft.detail, draft.failed_at = "refused", "Not sent: the question changed", NOW
	local other = Fake.by_key(card_of(app_of(ctx), agent), "other")
	local refused_line = Fake.by_key(other, "state")
	check("a refused answer is a red line with the failed glyph above its field", refused_line ~= nil and Fake.has_class(refused_line, "is-bad") and #Fake.by_class(refused_line, "ar-fail") == 1 and other.c[1] == refused_line and other.c[2].p.key == "editor")
	draft.state, draft.detail = "draft", nil

	-- omp's approval of a tool call: the call and its options; a closed card
	-- that shows only the start of the call takes no answer.
	local function approval(screen, extra)
		return question({ other = false, recommended = false, bare = true, key = "k1", screen = screen, picked = { false, false }, steps = { false, false }, notice = extra })
	end
	local ALLOW = { question = "Allow bash?", options = { "Approve", "Deny" } }
	local function allow(open, answers)
		local over = table.clone(ALLOW) :: any
		over.open, over.answers = open, answers
		return over
	end
	ctx, agent = live_ctx(approval("ls -la /tmp"), allow(nil))
	card = card_of(app_of(ctx), agent)
	check("a closed card shows a short call whole, and approves it", text_of(Fake.by_key(card, "screen")) == "ls -la /tmp" and Fake.act(Fake.by_key(card, "o1")) == "answer=102:1:k1")
	local LONG = "one\ntwo\nthree\nfour\nrm -rf /"
	ctx, agent = live_ctx(approval(LONG), allow(nil))
	card = card_of(app_of(ctx), agent)
	check("a closed card with the start of a long call takes no answer",
		text_of(Fake.by_key(card, "screen")) == "one\ntwo\nthree\nfour" and Fake.by_key(card, "unread") ~= nil and #answer_acts(card) == 0)
	ctx, agent = live_ctx(approval(LONG), allow(102))
	card = card_of(app_of(ctx), agent)
	check("the open card shows the whole call, and approves it", text_of(Fake.by_key(card, "screen")) == LONG and Fake.by_key(card, "unread") == nil and Fake.act(Fake.by_key(card, "o1")) == "answer=102:1:k1")
	ctx, agent = live_ctx(approval(string.rep("x", 700)), allow(nil))
	check("a closed card with one very long line takes no answer", #answer_acts(card_of(app_of(ctx), agent)) == 0)
	ctx, agent = live_ctx(approval("ls", "Too long for the card to show it all"), allow(102))
	card = card_of(app_of(ctx), agent)
	check("a call the card cannot show whole leads to its pane", Fake.by_key(card, "notice") ~= nil and Fake.act(Fake.by_key(card, "pane")) == "jump=102")
	local went = { ["102"] = { id = "900.g1.4", question = "Allow bash?", step = "question", pick = 1, done = true, at = NOW, key = "k0" } }
	ctx, agent = live_ctx(approval("ls"), allow(102, went))
	check("the answer to an earlier call does not hold the next one", #answer_acts(card_of(app_of(ctx), agent)) > 0)
	went["102"].key, went["102"].since = "k1", agent.since
	ctx, agent = live_ctx(approval("ls"), allow(102, went))
	check("the answer to this call holds it", #answer_acts(card_of(app_of(ctx), agent)) == 0)
	went["102"].since = agent.since - 5
	check("the answer to an equal call before it does not", #answer_acts(card_of(app_of(ctx), agent)) > 0)

	-- omp's console: the command and its last rows, then the way to the
	-- pane; a field only when omp takes input for it. Minimized: Show for
	-- that console.
	local console = { step = "console", multi = false, picked = {}, other = false, bare = true, screen = "a\nb\nType 'overwrite' to proceed:" }
	ctx, agent = live_ctx(console, { options = {}, question = "Console: make seed-force", open = 102 })
	card = card_of(app_of(ctx), agent)
	check("an open console card shows every row, the prompt last", text_of(Fake.by_key(card, "screen")) == "a\nb\nType 'overwrite' to proceed:" and string.find(text_of(card), "Console: make seed-force", 1, true) ~= nil)
	check("it takes no text and goes to the pane", Fake.by_key(card, "other") == nil and not Model.answer_field(ctx.ui, agent) and Fake.act(Fake.by_key(card, "pane")) == "jump=102")
	ctx, agent = live_ctx(console, { options = {}, question = "Console: make seed-force" })
	check("a closed console card shows only the last rows", text_of(Fake.by_key(card_of(app_of(ctx), agent), "screen")) == "b\nType 'overwrite' to proceed:")
	local taking = table.clone(console)
	taking.input = "console-3"
	ctx, agent = live_ctx(taking, { options = {}, question = "Console: make seed-force", open = 102 })
	card = card_of(app_of(ctx), agent)
	check("a console omp takes input for has the field, and the pane is not the main button",
		Fake.by_key(card, "other") ~= nil and Fake.act(Fake.by_key(card, "pane")) == "jump=102")
	local minimized = table.clone(console)
	minimized.screen, minimized.job = nil, "console-3"
	ctx, agent = live_ctx(minimized, { options = {}, question = "Console: make seed-force", open = 102 })
	card = card_of(app_of(ctx), agent)
	check("a minimized console offers Show for that console, and the pane", Fake.act(Fake.by_key(card, "show")) == "console-show=102:console-3" and Fake.act(Fake.by_key(card, "pane")) == "jump=102")

	-- Other… just chosen: the card shows the field's step at once, before the
	-- list has omp's field open, so its height changes once.
	ctx, agent = live_ctx(question({ at = 2, of = 3, tab = "channel" }), { open = 102, answers = { ["102"] = { id = "900.g1.5", question = QUESTION, step = "question", pick = "other", done = false, at = NOW } } })
	root = app_of(ctx)
	card = card_of(root, agent)
	check("Other… on its way keeps the same editor path", Fake.path(root, C.path_card("needs", 102) .. ".scroll.inner.ask.other.editor") ~= nil)
	check("Other… on its way drops the options, not its field", Fake.by_key(card, "o1") == nil and Fake.by_key(card, "other") ~= nil and string.find(text_of(card), "Your own answer", 1, true) ~= nil)
	check("the field's step has no place line, as omp's field has none", Fake.by_key(card, "of") == nil and string.find(text_of(card), "question 2 of 3", 1, true) == nil)
	check("back waits until omp's field is open", Fake.by_key(card, "back") ~= nil and Fake.act(Fake.by_key(card, "back")) == nil)
	check("Model.answer_field follows it", Model.answer_field(ctx.ui, agent) and not Model.can_send(agent) and Model.takes_text(ctx.ui, agent))

	-- The message the agent asked with, then the question and its rows, all
	-- in the open card's one scroller; no message until the block read it.
	ctx, agent = live_ctx(question(), { open = 102 })
	ctx.detail = { pane = 102, text = "Both ideas are good.", cut = false, unavailable = false, pending = false }
	card = card_of(app_of(ctx), agent)
	local scroll = Fake.by_key(card, "scroll")
	local kids = if scroll ~= nil then Fake.by_key(scroll, "inner").c or {} else {}
	local function at_of(key: string): number?
		for i, kid in kids do
			if kid.key == key or (kid.p ~= nil and kid.p.key == key) then
				return i
			end
		end
		return nil
	end
	local said_at, head_at, ask_at = at_of("body"), at_of("askhead"), at_of("ask")
	check("the open dialog card's one scroller holds the message it asked with, then the question, then the rows", said_at ~= nil and head_at ~= nil and ask_at ~= nil and said_at < head_at and head_at < ask_at and string.find(text_of(kids[said_at]), "Both ideas are good.", 1, true) ~= nil and string.find(text_of(kids[head_at]), QUESTION, 1, true) ~= nil)
	check("the open dialog card has no second scroller", Fake.by_key(card, "body") == kids[said_at] and #Fake.all(card, function(n)
		return Fake.has_class(n, "ar-card-body") or Fake.has_class(n, "ar-card-scroll")
	end) == 2)
	ctx, agent = live_ctx(question(), { open = 102 })
	ctx.detail = { pane = 102, pending = true, cut = false, unavailable = false }
	card = card_of(app_of(ctx), agent)
	check("before the message is read the scroller starts with the question, with no text box", Fake.by_key(Fake.by_key(card, "scroll"), "askhead") ~= nil and Fake.by_key(card, "body") == nil and string.find(text_of(Fake.by_key(card, "main")), QUESTION, 1, true) == nil)
	ctx, agent = live_ctx(question())
	card = card_of(app_of(ctx), agent)
	check("a closed dialog card keeps the question under its header", string.find(text_of(Fake.by_key(card, "main")), QUESTION, 1, true) ~= nil and Fake.by_key(card, "askhead") == nil)

	-- The dialog keys scroll to the row under their cursor: each stop has a drawn node.
	ctx, agent = live_ctx(question(), { open = 102 })
	do
		local AskKeys, VDrawer = require("../lib/ask_keys"), require("../lib/v_drawer")
		local root, dialog, live = app_of(ctx), Model.live(agent)
		local stops = AskKeys.stops(dialog, live)
		for n, stop in stops do
			local path = VDrawer.stop_path(ctx.ui, agent, live, stop, C.path_card(agent.lane, agent.pane))
			check("the card's own stop " .. n .. " has its row's path", path ~= nil and Fake.path(root, path) ~= nil, tostring(path))
		end
		check("the question has stops", #stops > 2)
	end

	-- Notes: a transparent editor over each pencil, stable through omp's step.
	ctx, agent = live_ctx(question({ note = { n = 2, text = "after the tag" } }))
	ask = Fake.by_key(card_of(app_of(ctx), agent), "ask")
	check("each option has a note editor", Fake.by_key(Fake.by_key(ask, "note1"), "editor") ~= nil and Fake.by_key(Fake.by_key(ask, "note2"), "editor") ~= nil)
	check("the note field is not the option: the option still answers", string.find(Fake.act(Fake.by_key(ask, "o2")) or "", "^answer=102:2:%x+%-%x+$") ~= nil)
	local function noted(o: any): any
		return Fake.find(o, function(n) return Fake.has_class(n, "ar-ask-noted") end)
	end
	local note2 = noted(Fake.by_key(ask, "o2"))
	check("the note shows under its option behind a pen, and only there", note2 ~= nil and text_of(note2) == "after the tag" and Fake.find(note2, function(n) return n.k == "icon" and n.p.name == "pen" end) ~= nil and noted(Fake.by_key(ask, "o1")) == nil)
	local note_target = Fake.by_key(Fake.by_key(ask, "note2"), "target")
	check("the closed note editor covers a pencil and keeps an empty placeholder", Fake.by_key(note_target, "editor").p.placeholder == "" and Fake.by_key(note_target, "pen").p.title == "Add a note on Not yet…" and Fake.has_class(Fake.by_key(note_target, "pen"), "is-noted"))
	check("notes do not add rows between the options", #(ask.c or {}) == 3 and Fake.by_key(ask.c[1], "o1") ~= nil and Fake.by_key(ask.c[2], "o2") ~= nil)
	local noting = { ["102"] = { id = "900.g1.6", question = QUESTION, step = "question", pick = "note", note = 2, done = false, at = NOW } }
	ctx, agent = live_ctx(question(), { open = 102, answers = noting, answer_input = { pane = 102, question = QUESTION, key = "note2" } })
	root = app_of(ctx)
	card = card_of(root, agent)
	check("a note on its way shows the note's step at once, naming the option", Fake.by_key(card, "o2") == nil and string.find(text_of(card), "A note on Not yet", 1, true) ~= nil and #answer_acts(card) == 0)
	editor = Fake.path(root, C.path_card("needs", 102) .. ".scroll.inner.ask.note2.target.editor")
	check("the note focus operation uses the persistent pencil wrapper", Model.editor_suffix(ctx.ui, agent) == ".scroll.inner.ask.note2.target")
	check("the field for the note shows at once and names the option", editor ~= nil and editor.p.placeholder == "Your note on Not yet…")
	local field = { step = "note", multi = false, picked = {}, other = false, text = "", note_for = "Not yet" }
	ctx, agent = live_ctx(field, { options = {}, answer_input = { pane = 102, question = QUESTION, key = "note2" } })
	card = card_of(app_of(ctx), agent)
	check("omp's field open for a note says which option", string.find(text_of(card), "A note on Not yet", 1, true) ~= nil)
	check("the note path survives the asynchronous pane update", Fake.path(app_of(ctx), C.path_card("needs", 102) .. ".scroll.inner.ask.note2.target.editor") ~= nil and Model.editor_suffix(ctx.ui, agent) == ".scroll.inner.ask.note2.target")
	check("a closed card keeps the note field and back", Fake.by_key(Fake.by_key(card, "note2"), "editor") ~= nil and Fake.act(Fake.by_key(card, "back")) == "answer-back=102")
	ctx, agent = live_ctx(field, { options = {}, open = 102, answer_input = { pane = 102, question = QUESTION, key = "note2" } })
	draft = require("../lib/field").of(ctx.ui, agent, NOW)
	fill(draft, "after the tag")
	card = card_of(app_of(ctx), agent)
	check("the open card's field adds the note", Fake.act(Fake.by_key(Fake.by_key(card, "note2"), "send")) == "send=102" and string.find(text_of(Fake.by_key(card, "note2")), "Add note", 1, true) ~= nil)
end

-- A sendable card: the editor at path_editor, the draft states and the send button.
do
	local ctx = ctx_of({ open = 101, cursor = { needs = 101 } })
	local root = app_of(ctx)
	local editor = Fake.path(root, C.path_editor("needs", 101))
	check("a sendable open card's editor resolves at path_editor", editor ~= nil and editor.k == "editor")
	check("the editor has the placeholder and an empty text", editor ~= nil and editor.p.placeholder == "Reply to this agent…" and editor.p.text == "" and editor.p.cursor == 0)
	check("the editor is not active until it has the focus", not Fake.has_class(editor, "is-active") and not Fake.has_class(Fake.path(root, C.path_card("needs", 101) .. ".reply"), "is-active"))
	check("an empty draft offers no send button", not has_act(card_of(root, by_pane(ctx.list, 101)), "send=101"))
	check("a closed card has no editor", Fake.path(app_of(ctx_of()), C.path_editor("needs", 101)) == nil)
	check("a waiting card (not idle) has no editor", Fake.path(app_of(ctx_of({ open = 102 })), C.path_editor("needs", 102)) == nil)

	local focused = ctx_of({ open = 101, editing = 101 })
	local focused_editor = Fake.path(app_of(focused), C.path_editor("needs", 101))
	check("the focused editor has the class is-active", Fake.has_class(focused_editor, "is-active"))
	local focused_card = card_of(app_of(focused), by_pane(focused.list, 101))
	local backdrop = Fake.by_key(Fake.by_key(focused_card, "body"), "keep-stay")
	check("typing gives the card text one backdrop field, and its tap leaves the field", backdrop ~= nil and Fake.act(backdrop) == "text-leave=101")
	local finding = ctx_of({ open = 101 })
	finding.ui.search_open = true
	local found_card = card_of(app_of(finding), by_pane(finding.list, 101))
	check("in find, a tap on the card text keeps the keyboard in find", Fake.act(Fake.by_key(Fake.by_key(found_card, "body"), "keep-stay")) == nil)
	-- 0.105.0: while a reply is typed, the header is a plain tap target (its
	-- tap leaves the field and drops the phone's keyboard), not a field.
	check("typing leaves the header a plain tap, no field over it", Fake.act(Fake.by_key(focused_card, "main")) == "head=101" and Fake.by_key(focused_card, "keep-head=101") == nil)
	check("typing preserves the reply node path", Fake.path(app_of(focused), C.path_editor("needs", 101)) ~= nil)

	local typed = ctx_of({ open = 101 })
	local draft = Reply.draft(typed.ui, by_pane(typed.list, 101), NOW)
	fill(draft, "continue")
	local card = card_of(app_of(typed), by_pane(typed.list, 101))
	local sends = Fake.all(card, function(n)
		return Fake.act(n) == "send=101"
	end)
	check("a draft with text offers one send button", #sends == 1)
	check("the editor shows the draft text and cursor", Fake.path(app_of(typed), C.path_editor("needs", 101)).p.text == "continue" and Fake.path(app_of(typed), C.path_editor("needs", 101)).p.cursor == 8)
	local send = Fake.by_key(Fake.by_key(card, "reply"), "send")
	check("send is an icon button in the field, its keys in its title", send ~= nil and Fake.has_class(send, "ar-reply-send") and #Fake.all(send, function(n) return n.k == "kbd" end) == 0 and string.find(send.p.title or "", table.concat(require("../lib/v_card").key("send", "editor", typed).keys, ""), 1, true) ~= nil)
	local clear = Fake.by_key(Fake.by_key(card, "reply"), "clear")
	check("the Clear button owns the action rather than its keyboard overlay", Fake.act(clear) == "clear=101"
		and Fake.act(Fake.by_key(Fake.by_key(clear, "tap"), "editor")) == nil)
	-- 0.131.0 wrote the glyph as "Send", an icon name Tern does not know, and the button drew empty.
	check("the send button draws Tern's send icon", Fake.find(send, function(n) return n.k == "icon" and n.p.name == "send" end) ~= nil)
	check("a plain draft shows no mark and no note", mark_of(card) == nil and note_of(card) == nil)

	local flows = {
		{ "not_sent", "not sent: the agent changed", "Not sent: the agent changed", "is-bad" },
		{ "not_delivered", "not delivered: no pane", "Not delivered: no pane", "is-bad" },
		{ "unconfirmed", "delivery not confirmed", "Delivery not confirmed", "is-warn" },
	}
	for _, flow in flows do
		local c2 = ctx_of({ open = 101 })
		local d2 = Reply.draft(c2.ui, by_pane(c2.list, 101), NOW)
		fill(d2, "continue")
		d2.state, d2.detail = flow[1], flow[2]
		local shown = card_of(app_of(c2), by_pane(c2.list, 101))
		local mark, note = mark_of(shown), note_of(shown)
		check("the draft state " .. flow[1] .. " shows " .. flow[3] .. " on the field's mark and in its open note",
			mark ~= nil and Fake.has_class(mark, flow[4]) and mark.p.title == flow[3] and note ~= nil and Fake.text(note) == flow[3], note and Fake.text(note))
	end
	-- A plain send shows on the field's arrow, with no mark: it pulses on its
	-- way and flies off once sent; only a detail gives it a mark.
	local function arrow_of(state: string, text: string, mode: string?, detail: string?, sent_at: number?): (any, any)
		local c2 = ctx_of({ open = 101 })
		local d2 = Reply.draft(c2.ui, by_pane(c2.list, 101), NOW)
		fill(d2, text)
		d2.state, d2.mode, d2.detail = state, mode, detail
		d2.sent_at = sent_at or (if state == "sent" then NOW else nil)
		local reply = Fake.by_key(card_of(app_of(c2), by_pane(c2.list, 101)), "reply")
		return Fake.by_key(reply, "send"), Fake.by_key(reply, "mark")
	end
	local function glyph_of(node: any): string?
		local icon = Fake.find(node, function(n) return n.k == "icon" end)
		return if icon ~= nil then icon.p.name else nil
	end
	for _, state in { "sending", "confirming" } do
		local arrow, mark = arrow_of(state, "continue")
		check("a plain " .. state .. " send pulses the send glyph with no mark", mark == nil and arrow ~= nil and Fake.has_class(arrow, "is-flying") and Fake.act(arrow) == nil and glyph_of(arrow) == "send")
		check("the " .. state .. " arrow reports progress, not an available send",
			arrow.p.attrs["aria-disabled"] == "true" and arrow.p.attrs["aria-label"] == (if state == "sending" then "Sending" else "Sent: waiting for omp to confirm"))
	end
	-- A send omp holds shows a clock at the send control, breathing, no word;
	-- a send to a working agent (a mode) breathes the arrow while it is sent.
	local clock_arrow, clock_mark = arrow_of("queued", "continue")
	check("a send omp holds breathes a clock in the field's arrow, with no mark", clock_mark == nil and clock_arrow ~= nil and Fake.has_class(clock_arrow, "is-flying") and glyph_of(clock_arrow) == "clock" and Fake.act(clock_arrow) == nil)
	local mode_arrow, mode_mark = arrow_of("sending", "continue", "steer")
	check("a send to a working agent breathes the send glyph with no mark", mode_mark == nil and mode_arrow ~= nil and Fake.has_class(mode_arrow, "is-flying") and glyph_of(mode_arrow) == "send")
	do
		local c2 = ctx_of({ open = 101 })
		local d2 = Reply.draft(c2.ui, by_pane(c2.list, 101), NOW)
		fill(d2, "continue")
		d2.stopping = true
		local reply = Fake.by_key(card_of(app_of(c2), by_pane(c2.list, 101)), "reply")
		local stop = Fake.by_key(reply, "send")
		check("the turn stopping first breathes a stop in the field's arrow, with no mark", Fake.by_key(reply, "mark") == nil and stop ~= nil and Fake.has_class(stop, "is-flying") and glyph_of(stop) == "stop" and Fake.act(stop) == nil)
	end
	local gone, sent_mark = arrow_of("sent", "")
	check("a sent reply's arrow flies off the emptied field, with no mark and no act", sent_mark == nil and gone ~= nil and Fake.has_class(gone, "is-sent") and Fake.act(gone) == nil)
	check("the outgoing arrow reports a completed send, not another action", gone.p.attrs["aria-label"] == "Sent" and gone.p.attrs["aria-disabled"] == "true")
	-- Stepping onto a card draws its reply area again: an old send flies nothing.
	local stale = arrow_of("sent", "", nil, nil, NOW - 60)
	check("an old sent reply's arrow does not fly off again", stale == nil)
	local held_arrow, held_mark = arrow_of("confirming", "continue", "steer")
	check("a send omp holds for a mode breathes a clock in the arrow, the mode in its title, with no mark",
		held_mark == nil and held_arrow ~= nil and glyph_of(held_arrow) == "clock" and held_arrow.p.title == "Queued: omp takes it at its next step")
	local said, detail_mark = arrow_of("sent", "", nil, "omp opened Models in its pane")
	check("a sent slash command with words puts them on a mark, with no arrow",
		detail_mark ~= nil and Fake.has_class(detail_mark, "is-info") and detail_mark.p.title == "omp opened Models in its pane" and said == nil)
	do
		local c2 = ctx_of({ open = 101 })
		local d2 = Reply.draft(c2.ui, by_pane(c2.list, 101), NOW)
		d2.state, d2.sent_text, d2.detail = "confirming", "/handoff", "Compacting context in the background…"
		local shown = card_of(app_of(c2), by_pane(c2.list, 101))
		local running = mark_of(shown)
		check("a command omp works on has a mark with a spinner, its progress as the title and the empty field's words, the note closed",
			running ~= nil and Fake.find(running, function(n) return n.k == "spinner" end) ~= nil and running.p.title == "Compacting context in the background…"
				and Fake.path(app_of(c2), C.path_editor("needs", 101)).p.placeholder == "Compacting context in the background…" and note_of(shown) == nil)
		fill(d2, "next")
		shown = card_of(app_of(c2), by_pane(c2.list, 101))
		local plain = Fake.by_key(Fake.by_key(shown, "reply"), "send")
		check("text typed while the command runs keeps a plain arrow that is off, beside the command's mark",
			plain ~= nil and Fake.has_class(plain, "is-off") and not Fake.has_class(plain, "is-flying") and glyph_of(plain) == "send"
				and Fake.act(plain) == nil and mark_of(shown) ~= nil)
		fill(d2, "")
		d2.state, d2.detail = "sent", nil
		check("a command that succeeded leaves no mark", mark_of(card_of(app_of(c2), by_pane(c2.list, 101))) == nil)
	end
	-- A quick reply shows on its chip: it pulses on its way and flashes once
	-- sent, with no mark and no arrow flying off the field. While the field
	-- has the keys (the chips are hidden), the field's mark carries the send.
	local function quick_of(state: string, editing: number?, sent_at: number?): (any, any, any)
		local c2 = ctx_of({ open = 101, editing = editing })
		local d2 = Reply.draft(c2.ui, by_pane(c2.list, 101), NOW)
		d2.state, d2.quick, d2.sent_text = state, 2, "No, do not do that. Tell me in two sentences what you would do instead."
		d2.sent_at = sent_at or (if state == "sent" then NOW else nil)
		local card = card_of(app_of(c2), by_pane(c2.list, 101))
		return Fake.by_key(Fake.by_key(card, "quick") or {}, "q2"), mark_of(card), Fake.by_key(Fake.by_key(card, "reply"), "send")
	end
	local chip, mark, arrow = quick_of("sending")
	check("a quick reply on its way pulses its chip, with no mark", chip ~= nil and Fake.has_class(chip, "is-flying") and mark == nil and arrow == nil)
	chip, mark, arrow = quick_of("sent")
	check("a sent quick reply flashes its chip, and no arrow flies off the empty field", chip ~= nil and Fake.has_class(chip, "is-sent") and mark == nil and arrow == nil)
	chip = quick_of("sent", nil, NOW - 60)
	check("an old sent quick reply does not flash its chip again", chip ~= nil and not Fake.has_class(chip, "is-sent"))
	chip, mark = quick_of("confirming", 101)
	check("a quick reply sent from the field with the keys breathes the send glyph on the field's mark",
		chip == nil and mark ~= nil and glyph_of(mark) == "send" and mark.p.title == "Sent: waiting for omp to confirm")
	local typed_arrow, typed_mark = arrow_of("sent", "next")
	check("text typed after a send brings the plain arrow back", typed_mark == nil and typed_arrow ~= nil and not Fake.has_class(typed_arrow, "is-sent") and Fake.act(typed_arrow) == "send=101")
	do
		local c2 = ctx_of({ open = 101 })
		local d2 = Reply.draft(c2.ui, by_pane(c2.list, 101), NOW)
		fill(d2, "continue")
		d2.state = "sending"
		local card2 = card_of(app_of(c2), by_pane(c2.list, 101))
		check("a send in flight cannot be sent again from the card", not has_act(card2, "send=101"))
		d2.state, d2.detail = "sent", "omp opened Models in its pane"
		local kept = mark_of(card_of(app_of(c2), by_pane(c2.list, 101)))
		check("a sent command's words are on a muted mark, not a success colour", kept ~= nil and Fake.has_class(kept, "is-info") and not Fake.has_class(kept, "is-ok") and not Fake.has_class(kept, "is-bad"))
		d2.state, d2.detail = "not_sent", "not sent: the agent changed"
		check("a failed send is red", Fake.has_class(mark_of(card_of(app_of(c2), by_pane(c2.list, 101))), "is-bad"))
	end
	do
		local c2 = ctx_of()
		local d2 = Reply.draft(c2.ui, by_pane(c2.list, 104), NOW)
		fill(d2, "explain more")
		local closed = card_of(app_of(c2), by_pane(c2.list, 104))
		local mark = Fake.by_key(closed, "draft")
		check("a closed card with a draft shows the draft mark, a pen", mark ~= nil and Fake.find(mark, function(n) return n.k == "icon" and n.p.name == "pen" end) ~= nil)
		check("a card without a draft shows no mark", Fake.by_key(card_of(app_of(c2), by_pane(c2.list, 101)), "draft") == nil)
	end
end

-- Quick actions (lib/v_quick.luau): the ones whose states hold, in list order,
-- each act naming its action; ⌃1..⌃4 on the first four of a card that is
-- not working; a chip for what is special about the send.
do
	local function buttons(ctx, pane: number?)
		local quick = Fake.by_key(card_of(app_of(ctx), by_pane(ctx.list, pane or 101)), "quick")
		local acts, labels, chips = {}, {}, {}
		for _, button in (if quick ~= nil then Fake.all(quick, function(n) return Fake.has_class(n, "ar-quick") end) else {}) do
			table.insert(acts, Fake.act(button))
			table.insert(labels, Fake.find(button, function(n)
				return Fake.has_class(n, "ar-quick-l")
			end).p.text)
			local chip = Fake.find(button, function(n) return Fake.has_class(n, "ar-qa-chip") end)
			table.insert(chips, if chip == nil then "-" elseif Fake.find(chip, function(n) return n.k == "icon" end) ~= nil then "clock" else Fake.text(chip))
		end
		return quick, table.concat(acts, ","), table.concat(labels, "|"), table.concat(chips, ",")
	end
	local idle = ctx_of({ open = 101 })
	local quick, acts, labels = buttons(idle)
	check("an idle card that asks shows yes, no and go, in list order", labels == "yes|no|go", labels)
	local expected = {}
	for _, n in { 1, 2, 14 } do
		table.insert(expected, "quick=" .. require("../lib/v_quick").tap(by_pane(idle.list, 101), n, idle.settings.actions[n]))
	end
	check("each button's act names its action in the list", acts == table.concat(expected, ","), acts)
	check("the row goes while the card's field has the keys", buttons(ctx_of({ open = 101, editing = 101 })) == nil)
	local caps = Fake.all(quick, function(n)
		return n.k == "kbd"
	end)
	check("the buttons show ⌃1..⌃3", #caps == 3 and caps[3].p.keys[1] == "⌃" and caps[3].p.keys[2] == "3")
	local _, _, working, chips = buttons(ctx_of({ open = 105, lane = "working", cursor = { working = 105 } }), 105)
	check("a working card shows the working actions, with their chips: btw and steer", working == "status|wrap up" and chips == "btw,steer", working .. " " .. chips)
	check("a working card's buttons have no keys", #Fake.all(Fake.by_key(card_of(app_of(ctx_of({ open = 105, lane = "working", cursor = { working = 105 } })), by_pane(ctx_of().list, 105)), "quick") :: Fake.Node, function(n) return n.k == "kbd" end) == 0)
	local none = buttons(ctx_of({ open = 101, settings = with_actions({ { label = "x", prompt = "x", when = { "failed" } } }) }))
	check("no action whose states hold, no row", none == nil)
end

-- Every reason kind draws its glyph as a badge on the project tile, in the
-- reason's tone, the whole label in its tooltip (0.159.0); its glyph and
-- label lead the need line when the card has one, and only then.
local function pill_of(card: Fake.Node): Fake.Node?
	return Fake.find(card, function(n)
		return Fake.has_class(n, "ar-hd-reason")
	end)
end
local function badge_of(card: Fake.Node): Fake.Node?
	return Fake.find(card, function(n)
		return Fake.has_class(n, "ar-hd-badge")
	end)
end
do
	local kinds = { "dialog", "waiting", "failed", "blocked", "asks", "offers", "done", "unsure", "finished", "awaits", "not_taken", "unanswered" }
	local TONE = { dialog = "is-t-you", waiting = "is-t-you", asks = "is-t-you", offers = "is-t-you", failed = "is-t-stuck", blocked = "is-t-stuck", undrawn = "is-t-stuck" }
	local all_ok, detail = true, ""
	for _, kind in kinds do
		local ctx = ctx_of()
		local agent = by_pane(ctx.list, 101)
		agent.reason = { kind = kind, source = "classifier", need = "Say go.", open_todos = if kind == "blocked" then 2 else nil }
		local card = card_of(app_of(ctx), agent)
		local badge = badge_of(card)
		local tile = Fake.by_key(card, "mark")
		local pill = pill_of(card)
		local glyph = badge and Fake.by_key(badge, "i")
		local label = pill and Fake.by_key(pill, "l")
		local full = Model.reason_label(agent) or ""
		local want = Palette.ICON[kind]
		local icon = glyph and Fake.find(glyph, function(n) return n.k == "icon" end)
		local drawn = if want == nil then glyph ~= nil and Fake.has_class(glyph, "is-dot") and icon == nil else icon ~= nil and icon.p.name == want
		if badge == nil or tile == nil or Fake.find(tile, function(n) return n == badge end) == nil then
			all_ok, detail = false, detail .. " badge " .. kind
		elseif kind == "dialog" then
			-- A dialog card has no need line (its question and rows stand
			-- under the header): the badge alone.
			if pill ~= nil or not drawn then all_ok, detail = false, detail .. " " .. kind end
		elseif pill == nil or label == nil or not drawn or label.p.text ~= (string.match(full, "^(.-) · ") or full) then
			all_ok, detail = false, detail .. " " .. kind
		elseif not Fake.has_class(badge, TONE[kind] or "is-t-mute") or (pill ~= nil and not Fake.has_class(pill, TONE[kind] or "is-t-mute")) then
			all_ok, detail = false, detail .. " tone " .. kind
		elseif string.sub(badge.p.title, 1, #full) ~= full then
			all_ok, detail = false, detail .. " title " .. kind
		end
	end
	check("every reason kind shows its icon (finished a dot) as a badge on the tile in its tone, the whole label in its tooltip, and leads the need line with its label", all_ok, detail)
	local quiet = ctx_of()
	local qagent = by_pane(quiet.list, 101)
	qagent.reason = { kind = "done", source = "classifier" }
	local qcard = card_of(app_of(quiet), qagent)
	check("a card with no need line has the badge alone, no words", badge_of(qcard) ~= nil and pill_of(qcard) == nil)
	local free = ctx_of()
	local fagent = by_pane(free.list, 101)
	fagent.project = ""
	local fbadge = badge_of(card_of(app_of(free), fagent))
	check("an agent with no project keeps the badge in the header row", fbadge ~= nil and Fake.has_class(fbadge, "is-free"))
	local expected = { waiting = { "hand", "waiting" }, failed = { "x-circle", "failed" }, blocked = { "slash-circle", "blocked" }, asks = { "help", "asks" }, offers = { "arrow-right", "offers" }, done = { "check", "done" } }
	local plan_ok = true
	for kind, want in expected do
		local ctx = ctx_of()
		local agent = by_pane(ctx.list, 101)
		agent.reason = { kind = kind, source = "classifier", need = "Say go." }
		local pill = pill_of(card_of(app_of(ctx), agent)) :: Fake.Node
		local icon = Fake.find(pill, function(n) return n.k == "icon" end)
		if icon == nil or icon.p.name ~= want[1] or string.find(text_of(pill), want[2], 1, true) == nil then
			plan_ok = false
		end
	end
	check("the plan's reasons show their icon and label on the card", plan_ok)
	local ctx = ctx_of()
	local blocked = pill_of(card_of(app_of(ctx), by_pane(ctx.list, 104))) :: Fake.Node
	check("open to-dos show short in the words, whole in their tooltip", string.find(text_of(blocked), "blocked · 2 open", 1, true) ~= nil and string.find(blocked.p.title, "blocked · 2 to-dos open", 1, true) ~= nil, text_of(blocked))
	local counted = ctx_of()
	local agent = by_pane(counted.list, 104)
	agent.progress = { done = 2, total = 6, current = "x" }
	agent.reason = { kind = "asks", source = "classifier", need = "Which one?", open_todos = 4 }
	local four = pill_of(card_of(app_of(counted), agent)) :: Fake.Node
	check("against the to-do list the words count `4/6`", string.find(text_of(four), "asks · 4/6", 1, true) ~= nil and string.find(four.p.title, "4 of 6 to-dos open", 1, true) ~= nil, text_of(four))
end

-- A classified turn (0.71.0): the pill says the main request's group with a
-- quiet `+N` for the others, and the need sentence is the main request's
-- quote. The open card lists no other requests (0.284.0).
do
	local function classified(pane, requests, need, palette)
		local ctx = ctx_of({ open = pane })
		-- The need sentence at the card's top: the marks (lib/v_asks.luau) off.
		ctx.settings = table.clone(ctx.settings)
		ctx.settings.ask_marks = false
		if palette ~= nil then
			ctx.settings.palette = palette
		end
		local agent = by_pane(ctx.list, pane)
		agent.reason = { kind = "asks", source = "classifier", need = need, requests = requests }
		return ctx, agent
	end
	local three = {
		{ quote = "Restart the daemon.", kind = "use" },
		{ quote = "Tell me the account.", kind = "inform" },
		{ quote = "Replace the old rules or keep both?", kind = "decide" },
	}
	local ctx, agent = classified(101, three, "Replace the old rules or keep both?")
	local card = card_of(app_of(ctx), agent)
	local pill = pill_of(card) :: Fake.Node
	check("the pill says the main request's group (the first of the earliest group), not asks", Fake.by_key(pill, "l").p.text == "decide" and Fake.find(Fake.by_key(pill, "i"), function(n) return n.k == "icon" and n.p.name == "flow" end) ~= nil, text_of(pill))
	check("with one more ask the pill has a quiet +1; the step is no part of it", Fake.by_key(pill, "m") ~= nil and Fake.by_key(pill, "m").p.text == "+1" and Fake.has_class(Fake.by_key(pill, "m"), "ar-hd-rm"))
	check("the tooltip says the same as +1", string.find(pill.p.title, "1 more question", 1, true) ~= nil and string.sub(pill.p.title, 1, 6) == "decide", pill.p.title)
	check("the signal palette: a decide request is your answer", Fake.has_class(pill, "is-t-you"))
	check("the need sentence is the main request's quote", Fake.by_key(card, "need").p.text == "Replace the old rules or keep both?")
	local multi, magent = classified(101, three, "Replace the old rules or keep both?", "multicolour")
	check("multicolour: decide is the ask hue", Fake.has_class(pill_of(card_of(app_of(multi), magent)) :: Fake.Node, "is-t-ask"))
	local mono, nagent = classified(101, three, "Replace the old rules or keep both?", "mono")
	local mono_pill = pill_of(card_of(app_of(mono), nagent)) :: Fake.Node
	check("mono: only stuck has a colour", Fake.has_class(mono_pill, "is-t-mute"))
	-- One request: no +N.
	local one_ctx, one = classified(101, { { quote = "Run make deploy.", kind = "run" } }, "Run make deploy.")
	local one_card = card_of(app_of(one_ctx), one)
	local one_pill = pill_of(one_card) :: Fake.Node
	check("one request: the group is do, muted in signal, with no +N", Fake.by_key(one_pill, "l").p.text == "do" and Fake.by_key(one_pill, "m") == nil and Fake.has_class(one_pill, "is-t-mute"))
	-- A reason from the phrase rules keeps today's label.
	local rules_ctx = ctx_of({ open = 101 })
	local rules_card = card_of(app_of(rules_ctx), by_pane(rules_ctx.list, 101))
	local rules_pill = pill_of(rules_card) :: Fake.Node
	check("a reason from the rules keeps its label, icon and need", Fake.by_key(rules_pill, "l").p.text == "asks" and Fake.find(Fake.by_key(rules_pill, "i"), function(n) return n.k == "icon" and n.p.name == "help" end) ~= nil and Fake.by_key(rules_pill, "m") == nil)
	-- A reminder lists what it points back to (C.Reason.earlier): a heading
	-- with how long ago, then the earlier requests; a closed card does not.
	local reminder = "The decisions in my last message still need your answer."
	local back_ctx, back = classified(101, { { quote = reminder, kind = "decide" } }, reminder)
	back.reason.earlier = { at = back_ctx.now - 40 * 60, requests = { { quote = "Write the ADR?", kind = "decide" }, { quote = "Push the branch?", kind = "change" } } }
	local back_card = card_of(app_of(back_ctx), back)
	local earlier = Fake.by_key(back_card, "earlier")
	local erows = if earlier ~= nil then earlier.c else {}
	check("a reminder's open card lists the earlier requests under when they were asked", #erows == 3 and erows[1].p.text == "Asked earlier · 40m ago"
		and Fake.by_key(erows[2], "g").p.text == "decide" and Fake.by_key(erows[2], "q").p.text == "Write the ADR?" and Fake.by_key(erows[3], "g").p.text == "do"
		and Fake.by_key(back_card, "need").p.text == reminder, text_of(back_card))
	local shut_ctx = ctx_of({ open = 102 })
	local shut = by_pane(shut_ctx.list, 101)
	shut.reason = back.reason
	check("a closed reminder card does not list them", Fake.by_key(card_of(app_of(shut_ctx), shut), "earlier") == nil)
	back.reason.earlier.at = back_ctx.now - 20
	local fresh = Fake.by_key(card_of(app_of(back_ctx), back), "earlier")
	check("a reminder asked under a minute ago reads now, not just now", fresh ~= nil and fresh.c[1].p.text == "Asked earlier · now", if fresh ~= nil then text_of(fresh) else "no list")
end

-- The header parts in the agents view (0.53.0; the user: "A - mark. but no
-- "working" pill"): the mark leads the title, the pill and the age sit before
-- the corner icons, and the meta line is gone; the projects view keeps it.
do
	local ctx = ctx_of()
	local needs = card_of(app_of(ctx), by_pane(ctx.list, 101))
	local head = Fake.by_key(Fake.by_key(needs, "main"), "head")
	local keys = {}
	for _, kid in head.c do
		table.insert(keys, kid.p.key or "?")
	end
	local order = table.concat(keys, ",")
	check("a needs card's header: mark (with the reason's badge), title, then snooze and the close x (no age: the cache bar has it)", order == "mark,title,snooze,close" and Fake.by_key(Fake.by_key(head, "mark") :: Fake.Node, "reason") ~= nil, order)
	check("the header is an `ar-hd` row and the card has no meta line", Fake.has_class(head, "ar-hd") and Fake.by_key(needs, "meta") == nil)
	local mark = Fake.by_key(head, "mark")
	local agent = by_pane(ctx.list, 101)
	check("the mark is the project's tile in its colour, the project in its tooltip", mark.p.title == "Project: " .. agent.project and Fake.has_class(mark, "is-c" .. tostring(Model.color(agent.project))) and #Fake.by_class(mark, "ar-ptile") == 1)
	local wctx = ctx_of({ lane = "working", cursor = { working = 105 } })
	local working = card_of(app_of(wctx), by_pane(wctx.list, 105))
	local whead = Fake.by_key(Fake.by_key(working, "main"), "head")
	local wmark = Fake.by_key(whead, "mark")
	local spin = if wmark ~= nil then Fake.by_key(wmark, "spin") else nil
	check("a working card: the mark with the spinner on its corner, then the title; no reason pill and no meta line", whead.c[1].p.key == "mark" and whead.c[2].p.key == "title" and spin ~= nil and spin.c[1].k == "spinner" and spin.p.title == "Working 12m" and Fake.has_class(wmark, "has-badge") and pill_of(working) == nil and Fake.by_key(working, "meta") == nil)
	local bare = ctx_of({ lane = "working", cursor = { working = 105 } })
	by_pane(bare.list, 105).project = ""
	local bhead = Fake.by_key(Fake.by_key(card_of(app_of(bare), by_pane(bare.list, 105)), "main"), "head")
	check("a working card with no project leads its row with the spinner", bhead.c[1].k == "spinner" and Fake.by_key(bhead, "mark") == nil)
	local still = ctx_of({ lane = "working", cursor = { working = 105 } })
	by_pane(still.list, 105).state = "idle"
	local shead = Fake.by_key(Fake.by_key(card_of(app_of(still), by_pane(still.list, 105)), "main"), "head")
	check("a working-lane card whose turn is over keeps a still star and no lamp; its age says its state", #Fake.by_class(shead, "ar-still") == 1 and #Fake.by_class(shead, "ar-lamp") == 0 and string.sub(Fake.by_key(shead, "age").p.text, 1, 4) == "Idle")
	-- A turn that runs omp's `wait` call: its star stands still, its to-do
	-- stays, and what it waits for ends the to-dos' line.
	do
		local function waiting(more: (any) -> ()): (any, any)
			local c = ctx_of({ lane = "working", cursor = { working = 105 } })
			local a = by_pane(c.list, 105)
			a.tool = { name = "wait" }
			a.step = { since = NOW - 60, waits = { subagents = {}, jobs = {} } }
			more(a)
			return Fake.by_key(card_of(app_of(c), a), "main"), c
		end
		local planned = waiting(function(a)
			a.progress = { done = 6, total = 9, current = "Add captions" }
			a.step.waits.subagents = { { name = "A", state = "done" }, { name = "B", state = "running", doing = "Reading a.luau" }, { name = "C", state = "running" } }
		end)
		local spin = Fake.by_key(Fake.by_key(Fake.by_key(planned, "head"), "mark"), "spin")
		check("subagents: their work moves the star", #Fake.by_class(spin, "ar-still") == 0 and string.sub(spin.p.title, 1, 8) == "Working ", spin.p.title)
		check("wait: the to-do stays", Fake.by_key(planned, "step").p.text == "Add captions")
		local goes = Fake.by_key(planned, "goes")
		check("wait: the wait ends the to-dos' line", goes ~= nil and Fake.text(Fake.by_key(goes, "wait")) == "1/3 · Reading a.luau" and Fake.by_key(goes, "progress") ~= nil)
		local plain = waiting(function(a)
			a.progress = nil
			a.step.waits.jobs = { { name = "Builds the app", status = "running", caption = "Builds the app, then installs it" } }
		end)
		check("wait: with no to-dos the wait is the only line", Fake.by_key(plain, "step") == nil and Fake.by_key(plain, "goes") == nil
			and Fake.text(Fake.by_key(plain, "wait")) == "Builds the app")
		local idle_star = Fake.by_key(Fake.by_key(Fake.by_key(plain, "head"), "mark"), "spin")
		check("wait: for a job the star stands still and says since when", #Fake.by_class(idle_star, "ar-still") == 1 and idle_star.p.title == "Waiting 1m", idle_star.p.title)
		local bad = Fake.by_key(waiting(function(a)
			a.progress = nil
			a.step.waits.subagents = { { name = "A", state = "failed" } }
		end), "wait")
		check("wait: a failure takes the warning look", Fake.text(bad) == "1\u{a0}subagent failed" and Fake.has_class(bad, "is-bad") and not Fake.has_class(bad, "is-wait"))
		local reply = Fake.by_key(waiting(function(a)
			a.progress = nil
			a.step.waits.reply, a.step.waits.from = true, { 101 }
		end), "wait")
		check("wait: a reply names the agent that owes it", Fake.text(reply) == "Reply from " .. require("../lib/v_crew").short(by_pane(ctx.list, 101)), Fake.text(reply))
		local four = { 101, 102, 103, 104 }
		local many = Fake.by_key(waiting(function(a)
			a.progress = nil
			a.step.waits.reply, a.step.waits.from = true, four
		end), "wait")
		local all = {}
		for _, pane in four do table.insert(all, require("../lib/v_crew").short(by_pane(ctx.list, pane))) end
		check("wait: past three agents the line counts them and the tooltip names them", Fake.text(many) == "Reply from 4\u{a0}agents"
			and many.p.title == "Waiting for\nReply from " .. table.concat(all, ", "), many.p.title)
	end
	check("a working card's age leaves the state word to its lane", Fake.by_key(whead, "age").p.text == "12m" and Fake.by_key(whead, "age").p.title == "Working 12m")
	local fresh = ctx_of({ lane = "working", cursor = { working = 105 } })
	by_pane(fresh.list, 105).since = fresh.now - 20
	local fhead = Fake.by_key(Fake.by_key(card_of(app_of(fresh), by_pane(fresh.list, 105)), "main"), "head")
	check("a working card in its first minute has no age (no \"now\")", Fake.by_key(fhead, "age") == nil and Fake.by_key(fhead, "title") ~= nil)
	-- A closed working card whose turn another agent started names it at the
	-- right end of its last body line (lib/v_marks.luau); a tap opens the
	-- sender's card. Not in a crew, and not for a sender gone from the list.
	local function from_of(sender: number?, crew: number?): any
		local sctx = ctx_of({ lane = "working", cursor = { working = 105 } })
		local receiver = by_pane(sctx.list, 105)
		receiver.prompt_sender, receiver.crew = sender, crew
		local card = card_of(app_of(sctx), receiver)
		check("no sender chip in the header", Fake.by_key(Fake.by_key(Fake.by_key(card, "main"), "head"), "from") == nil)
		return Fake.by_key(card, "origin"), by_pane(sctx.list, 101)
	end
	local from, sender = from_of(101, nil)
	local name = require("../lib/simul").short_title(sender.title)
	check("a closed working card names its sender with the shared short name, and a tap opens its card",
		from ~= nil and text_of(from) == name and Fake.act(from) == "head=101", if from ~= nil then text_of(from) else "none")
	check("no mark inside a crew, for an unknown sender, or with no sender", from_of(101, 101) == nil and from_of(999, nil) == nil and from_of(nil, nil) == nil)
	-- A child that reports to you names its parent the same way, in any lane;
	-- the parent's card opens on a tap.
	do
		local pctx = ctx_of({ lane = "working", cursor = { working = 105 } })
		local parent, child = by_pane(pctx.list, 101), by_pane(pctx.list, 105)
		parent.omp_session = "home"
		child.omp_session, child.reports_to = "thumb", "user"
		child.lineage = { parent_session = "home", parent_pane = 101, reports_to = "user", spawn_id = "s", at = 1 }
		local mark = Fake.by_key(card_of(app_of(pctx), child), "origin")
		local ptag = require("../lib/simul").short_title(parent.title)
		check("a child that reports to you ends its last line with ↳ <parent>, and a tap opens the parent's card",
			mark ~= nil and text_of(mark) == ptag and Fake.act(mark) == "head=101" and string.find(mark.p.title, "reports to you", 1, true) ~= nil)
	end
	-- An answer drops the mark: the asker runs the answer while the answerer
	-- finishes its turn, and only the asker says `from` (HOME and THUMB, 2026-11-12).
	local function pair(reply: any): (any, any)
		local pctx = ctx_of({ lane = "working", cursor = { working = 105 } })
		local asker, answerer = by_pane(pctx.list, 101), by_pane(pctx.list, 105)
		asker.state, asker.lane, asker.turn_started = "working", "working", NOW - 10
		asker.prompt_sender, asker.prompt_env = 105, { id = "answer", from_pane = 105, from_title = answerer.title, expects_reply = false, reply_to = "question" }
		answerer.turn_started = NOW - 60
		answerer.prompt_sender, answerer.prompt_env = 101, { id = "question", from_pane = 101, from_title = asker.title, expects_reply = true }
		answerer.hands = { reply }
		local app = app_of(pctx)
		local function mark(a) return Fake.by_key(card_of(app, a), "origin") end
		return mark(asker), mark(answerer)
	end
	local asker_from, answerer_from = pair({ to = 101, at = NOW - 10, id = "answer", expects_reply = false, reply_to = "question" })
	check("after an answer only the asker says from: the answerer's turn is its own", asker_from ~= nil and Fake.act(asker_from) == "head=105" and answerer_from == nil)
	local _, noted = pair({ to = 101, at = NOW - 30, id = "note", expects_reply = false })
	local _, elsewhere = pair({ to = 102, at = NOW - 30, id = "other", expects_reply = false, reply_to = "question" })
	check("a note to the sender that answers nothing, or an answer to another pane, keeps the mark", noted ~= nil and elsewhere ~= nil)
	local _, legacy = pair({ to = 101, at = NOW - 10 })
	local _, before = pair({ to = 101, at = NOW - 90 })
	check("without an envelope id a message back to the sender in this turn answers it", legacy == nil and before ~= nil)
	local unknown = ctx_of()
	by_pane(unknown.list, 101).project = ""
	check("the unknown project has no mark", Fake.by_key(Fake.by_key(Fake.by_key(card_of(app_of(unknown), by_pane(unknown.list, 101)), "main"), "head"), "mark") == nil)
	local projects = ctx_of({ view = "projects" })
	local Card = require("../lib/v_card")
	check("the projects view gives no header parts: its open card keeps the meta line", Card.head_parts(projects, by_pane(projects.list, 101)) == nil and Card.head_parts(ctx, by_pane(ctx.list, 101)) ~= nil)
end

-- The need sentence, the by-rules chip and the clock.
do
	local ctx = ctx_of()
	local card = card_of(app_of(ctx), by_pane(ctx.list, 101))
	check("a needs card shows the need sentence", Fake.by_key(card, "need").p.text == "Which do you want: migrate now, or keep both readers for a week?")
	check("a needs card without a need shows its text", Fake.by_key(card_of(app_of(ctx), by_pane(ctx.list, 103)), "text").p.text == "The index build failed: the disk is full.")
	check("a judged card's pill does not say by rules", string.find((pill_of(card) :: Fake.Node).p.title, "By rules", 1, true) == nil)
	local agent = by_pane(ctx.list, 101)
	agent.reason.source = "rules"
	local rules = pill_of(card_of(app_of(ctx), agent)) :: Fake.Node
	check("a rules card's pill says by rules in its tooltip", string.sub(rules.p.title, -#" · by rules") == " · by rules", rules.p.title)
	check(
		"a needs card's header shows no age and no state word (its cache bar has the time)",
		Fake.by_key(card, "age") == nil
			and string.find(text_of(card), "finished", 1, true) == nil
			and string.find(text_of(card_of(app_of(ctx), by_pane(ctx.list, 102))), "waiting", 1, true) == nil
	)
	local cache = Fake.by_key(card, "cache")
	local meter = Fake.by_key(cache, "line")
	check("a needs card has its cache line as its top edge: the time left on the line, the lifetime at its end", card.c[1] == cache and Fake.has_class(card, "has-cache") and meter.k == "meter" and meter.p.role == "ar.cache" and math.abs(meter.p.value - 0.8) < 1e-9 and meter.p.label == "4m" and meter.p.total == "5m")
	local cold = card_of(app_of(ctx), by_pane(ctx.list, 104))
	check("an unknown or a cold cache has no line and the card keeps its top border", Fake.by_key(cold, "cache") == nil and not Fake.has_class(cold, "has-cache") and Fake.by_key(card_of(app_of(ctx), by_pane(ctx.list, 103)), "cache") == nil and not Fake.has_class(cache, "is-expiring"))
	local expiring = Fake.by_key(card_of(app_of(ctx), by_pane(ctx.list, 102)), "cache")
	check("the last quarter is marked expiring", Fake.has_class(expiring, "is-expiring") and Fake.by_key(expiring, "line").p.label == "1m")
	local fresh = ctx_of()
	by_pane(fresh.list, 101).cache.deadline = sample.now + 290
	check("a line near full gives the lifetime's place to the time left", Fake.has_class(Fake.by_key(card_of(app_of(fresh), by_pane(fresh.list, 101)), "cache"), "is-full") and not Fake.has_class(cache, "is-full"))
	check("needs cards carry the needs class", Fake.has_class(card, "is-needs"))
	check("only needs cards carry the needs class and the cache line", not Fake.has_class(card_of(app_of(ctx), by_pane(ctx.list, 105)), "is-needs") and Fake.by_key(card_of(app_of(ctx), by_pane(ctx.list, 105)), "cache") == nil)
	local open = ctx_of({ open = 101, cursor = { needs = 101 } })
	local open_card = card_of(app_of(open), by_pane(open.list, 101))
	local head = Fake.by_key(Fake.by_key(open_card, "main"), "head")
	check("a needs card's close x is the last part of its header, open or not", Fake.act(head.c[#head.c]) == "sheet-close=101" and Fake.act(Fake.by_key(card_of(app_of(ctx), by_pane(ctx.list, 104)), "close")) == "sheet-close=104")
	check("the close icon is the ×, and a needs card has no check (mark as done is in its menu)", Fake.find(head.c[#head.c], function(n)
		return n.k == "icon" and n.p.name == "x"
	end) ~= nil and Fake.by_key(open_card, "dismiss") == nil)
	check("an open needs card's header closes it and its text jumps (their acts)", Fake.act(Fake.by_key(open_card, "main")) == "head=101" and Fake.act(Fake.by_key(open_card, "body")) == "card=101")
	check("no card offers a jump button", not has_act(open_card, "jump=101"))

	-- A turn with no text (one you stopped) still shows where the agent was.
	local stopped = ctx_of()
	local quiet = by_pane(stopped.list, 103)
	quiet.text = nil
	quiet.progress = { done = 2, total = 6, current = "Open the bank site" }
	local todo = Fake.by_key(card_of(app_of(stopped), quiet), "todo")
	check("a needs card with neither a need nor a text shows its current to-do", todo ~= nil and todo.p.text == "To-do: Open the bank site")
	local asking = by_pane(stopped.list, 101)
	asking.progress = { done = 2, total = 6, current = "Wait for the choice" }
	check("a needs card with a need sentence shows no to-do line", Fake.by_key(card_of(app_of(stopped), asking), "todo") == nil)
end

-- Working cards.
do
	local ctx = ctx_of({ lane = "working", cursor = { working = 105 } })
	local root = app_of(ctx)
	local card = card_of(root, by_pane(ctx.list, 105))
	check("a working card shows its step", Fake.by_key(card, "step").p.text == "Edit lanes.css")
	check("a working card shows the phase and the to-do counts", Fake.by_key(card, "progress").p.text == "Phase 2 of 2 · 6/9")
	check("a working card has a meter at 6 of 9", #Fake.by_class(card, "ar-meter") == 1 and Fake.by_class(card, "ar-meter-fill")[1].p.class == "ar-meter-fill ar-w ar-t1 ar-u3")
	check("a working card has omp's spinner", Fake.find(Fake.by_key(Fake.by_key(card, "main"), "head"), function(n)
		return n.k == "spinner" and n.p.style == "starburst" and n.p.tone == "pending"
	end) ~= nil and #Fake.by_class(card, "ar-lamp") == 0)
	check("a working card shows the time in its state in its age's tooltip", Fake.by_key(card, "age").p.title == "Working 12m")
	check("a working card is the cursor", Fake.has_class(card, "is-cursor"))
	local head = Fake.by_key(Fake.by_key(card, "main"), "head")
	check("a folded working card's header ends with close and has no stop", Fake.act(head.c[#head.c]) == "sheet-close=105" and Fake.by_key(card, "interrupt") == nil)
	check("a working card has no context chip", #Fake.by_class(card, "ar-chip") == 0 and Fake.by_key(card, "chips") == nil)

	local holder = card_of(root, by_pane(ctx.list, 106))
	local folded_context = Fake.by_key(holder, "ctx")
	check("a closed card has no context meter", (folded_context == nil or folded_context.k ~= "meter") and Fake.by_key(card, "ctx") == nil)
	local opened = ctx_of({ lane = "working", open = 106, cursor = { working = 106 } })
	local open_holder = card_of(app_of(opened), by_pane(opened.list, 106))
	local line = Fake.by_key(open_holder, "ctx")
	check("the open card keeps share, percent and window with its own omp steps", line ~= nil and line.k == "meter" and line.p.role == "ar.context.bar" and line.p.style == "bar" and line.p.value == 0.72 and line.p.label == "72% of 1M" and line.p.thresholds.warn == 0.23 and line.p.thresholds.bad == 0.61)
	check("an open working card ends with its reply area, after its context line and steer chips", open_holder.c[#open_holder.c].p.key == "reply" and open_holder.c[#open_holder.c - 1].p.key == "quick" and open_holder.c[#open_holder.c - 2] == line)
	local plain = ctx_of({ lane = "working", open = 105, cursor = { working = 105 } })
	local plain_line = Fake.by_key(card_of(app_of(plain), by_pane(plain.list, 105)), "ctx")
	check("an older agent keeps its display with explicit neutral steps", plain_line ~= nil and plain_line.p.total == nil and plain_line.p.thresholds.warn == 1 and plain_line.p.thresholds.bad == 1)
	check("working cards do not show obsolete delivery counters", Fake.by_key(holder, "loop") == nil)

	local Stream = require("../lib/v_stream")
	local phased = {
		{ text = "Read", status = "completed", phase = "Investigate" },
		{ text = "Map", status = "completed", phase = "Investigate" },
		{ text = "Change the mode", status = "in_progress", phase = "Fix" },
		{ text = "Add a test", status = "pending", phase = "Fix" },
		{ text = "Ship it", status = "pending", phase = "Ship" },
	}
	local items = {
		{ k = "think", title = "First thought", text = "Think it through." },
		{ k = "text", text = LONG },
		{ k = "call", name = "read", target = "/work/a.ts", started = NOW - 50, ended = NOW - 48 },
		{ k = "think", title = "Choose the fix", text = "Keep the old key." },
		{ k = "call", name = "read", target = "/work/b.ts", started = NOW - 48, ended = NOW - 46 },
		{ k = "call", name = "bash", target = "cd /work/app && npm test", full = "npm test 2>&1", out = "one failed", failed = true, started = NOW - 46, ended = NOW - 8 },
		{ k = "text", text = "Now the rounding." },
		{ k = "call", name = "read", target = "/work/totals.ts:40-80", started = NOW - 3 },
	}
	local function open_ctx()
		return ctx_of({ open = 105, cursor = { working = 105 }, detail = {
			pane = 105, cut = false, unavailable = false, pending = false, tasks = clone(phased),
			stream = { items = clone(items), omitted = 0, whole = true, prompt = "Fix the totals.", started = NOW - 60 },
			subagents = { { name = "MapReader", task = "Find it", state = "done", started = NOW - 30, ended = NOW - 10 }, { name = "Fix", state = "running", started = NOW - 15, tool = { name = "edit", target = "/a/b/c.ts" } } },
			jobs = { { id = "bg_1", label = "build", command = "npm build", caption = "built", status = "completed", started = NOW - 20, ended = NOW - 10 }, { id = "bg_2", label = "watch", command = "npm watch", caption = "watching", status = "running", started = NOW - 5 } },
		} })
	end
	local function open_card_of(c)
		return card_of(app_of(c), by_pane(c.list, 105))
	end
	local c = open_ctx()
	local open_card = open_card_of(c)
	local body = Fake.by_key(open_card, "body")
	check("stream: a thought-only step is a title line", Fake.has_class(Fake.by_key(body, "i1"), "ar-s-thinkw") and Fake.by_key(body, "g1") == nil)
	local messages = Fake.all(Fake.by_key(body, "i2"), function(n) return n.k == "md" end)
	check("stream: a whole message uses its agent's folder in one node", #messages == 1 and messages[1].p.text == LONG
		and messages[1].p.cwd == by_pane(c.list, 105).cwd and messages[1].p.run ~= false)
	-- On another host the folder and its commands are that host's.
	local away = open_ctx()
	by_pane(away.list, 105).remote = { host = "server", state = "ready" }
	local texts = Fake.all(open_card_of(away), function(n) return n.k == "md" end)
	local quiet = #texts >= 2
	for _, node in texts do quiet = quiet and node.p.run == false end
	check("stream: nothing in a card of another host runs here", quiet, tostring(#texts))
	local clipped = open_ctx()
	clipped.detail.stream.items[2].text = string.rep("é", C.LIMIT.stream_text - 1) .. "…"
	local clipped_md = Fake.find(Fake.by_key(open_card_of(clipped), "i2"), function(n) return n.k == "md" end)
	check("stream: Run stays off for a capped message", clipped_md.p.run == false)
	-- The open card's running `wait` call says what the subagents do.
	do
		local function waits_for(waits)
			local c = ctx_of({ open = 105, cursor = { working = 105 }, detail = { pane = 105, cut = false, unavailable = false, pending = false,
				stream = { items = { { k = "call", name = "wait", started = NOW - 9 } }, omitted = 0, whole = true, prompt = "Fix the totals.", started = NOW - 60 } } })
			local a = by_pane(c.list, 105)
			a.tool, a.step = { name = "wait" }, { since = NOW - 9, waits = waits }
			return Fake.text(Fake.by_key(open_card_of(c), "body"))
		end
		local helped = waits_for({ subagents = { { name = "Scan", state = "running", doing = "Reading a.luau" } }, jobs = {} })
		check("stream: a wait with subagents at work shows their step", string.find(helped, "Reading a.luau", 1, true) ~= nil and not string.find(helped, "Waiting", 1, true), helped)
		local job = waits_for({ subagents = {}, jobs = { { name = "Build", status = "running" } } })
		check("stream: a wait for a job says what it waits for", string.find(job, "Waiting · Build", 1, true) ~= nil, job)
		local reply = waits_for({ subagents = {}, jobs = {}, reply = true, from = { 101 } })
		check("stream: a wait for a reply names the agent", string.find(reply, "Waiting · Reply from " .. require("../lib/v_crew").short(by_pane(ctx_of({}).list, 101)), 1, true) ~= nil, reply)
		local none = waits_for({ subagents = {}, jobs = {} })
		check("stream: a wait for nothing known says only that", string.find(none, "Waiting", 1, true) ~= nil and not string.find(none, "Waiting ·", 1, true), none)
	end
	-- The band over a resend's turn (lib/resend.luau): it counts only calls
	-- that changed a file, and claims no number when older items are missing.
	do
		local function band(turn_items, omitted, work)
			local c = ctx_of({ open = 105, cursor = { working = 105 }, detail = {
				pane = 105, cut = false, unavailable = false, pending = false, work = work,
				stream = { items = turn_items, omitted = omitted, whole = true, prompt = "Fix the totals.", started = NOW - 60 },
			} })
			require("../lib/resend").start(Reply.draft(c.ui, by_pane(c.list, 105), NOW), "Fix the totals.", string.format("%.3f", NOW - 60))
			return Fake.text(Fake.by_key(open_card_of(c), "body"))
		end
		local function call(name, target, extra)
			local t = { k = "call", name = name, target = target, started = NOW - 9, ended = NOW - 8 }
			for k, v in extra or {} do t[k] = v end
			return t
		end
		local function says(text, words)
			return string.find(text, words, 1, true) ~= nil
		end
		local none = band({ call("write", "agent://FixA"), call("write", "proc://bash-1/kill"), call("read", "a.luau") }, 0)
		check("resend: a message and a stop change no file", says(none, "3 steps after it") and not says(none, "on disk"), none)
		for _, name in { "edit", "write" } do
			local part = band({ call(name, "a.luau", { failed = true }) }, 0)
			check("resend: a failed " .. name .. " may have landed", says(part, "Any file edits stay on disk"), part)
		end
		local structural = band({ call("edit", "b.luau"), call("ast_edit", "a.luau", { failed = true }) }, 0)
		check("resend: beside one that landed it takes the number", says(structural, "File edits stay on disk") and not says(structural, "Any "), structural)
		local replayed = band({ { k = "call", name = "edit", target = "a.luau" } }, 0)
		check("resend: a replayed edit, with no times, has ended", says(replayed, "1 file edit stays on disk"), replayed)
		local two = band({ call("edit", "a.luau"), call("write", "b.luau"), call("write", "agent://FixA") }, 0)
		check("resend: it counts the calls that changed a file", says(two, "2 file edits stay on disk"), two)
		local reads = {}
		for i = 1, 3 do table.insert(reads, call("read", "r" .. i)) end
		local function work(edits, calls, whole)
			return { kinds = { { name = "edit", n = edits }, { name = "read", n = calls - edits } }, calls = calls, failed = 0, whole = whole }
		end
		local older = band(reads, 10, work(10, 13, true))
		check("resend: edits among the items left out keep the warning, with no number", says(older, "13 steps after it") and says(older, "Any file edits stay on disk"), older)
		local uncounted = band(reads, 10)
		check("resend: with no count of the turn, no number of steps or edits", says(uncounted, "the work after it") and says(uncounted, "Any file edits stay on disk"), uncounted)
		local floor = band(reads, 10, work(0, 3, false))
		check("resend: a partial count excludes nothing", says(floor, "Any file edits stay on disk"), floor)
		local clean = band(reads, 10, work(0, 13, true))
		check("resend: a whole count with no edit tool hides the row", says(clean, "13 steps after it") and not says(clean, "on disk"), clean)
		local seen = band({ call("edit", "a.luau"), call("read", "r") }, 10, work(1, 12, true))
		check("resend: every edit of the turn in view keeps the number", says(seen, "1 file edit stays on disk"), seen)
		local some = band({ call("edit", "a.luau") }, 10, work(4, 12, true))
		check("resend: some edits in view claim no number", says(some, "File edits stay on disk") and not says(some, "Any "), some)
		local running = band({ { k = "call", name = "edit", target = "a.luau", started = NOW - 2 } }, 0)
		check("resend: an edit still running is not counted as made", says(running, "Any file edits stay on disk"), running)
	end

	local cut_text = "Dumps ran.\n" .. string.rep("é", C.LIMIT.stream_text - 25) .. "\n**The two ot…"
	clipped.detail.stream.items[2].text = cut_text
	local cut_box = Fake.by_key(open_card_of(clipped), "i2")
	local cut_md = Fake.find(cut_box, function(n) return n.k == "md" end)
	check("stream: a capped message ends at its last whole line and says where the rest is",
		string.sub(cut_md.p.text, -#"é") == "é" and string.find(cut_md.p.text, "**", 1, true) == nil
		and Fake.text(Fake.by_key(cut_box, "cut")) == "The rest is in the pane")
	clipped.detail.stream.items[2].text = string.rep("é", C.LIMIT.stream_text + 5) .. "…"
	local whole_box = Fake.by_key(open_card_of(clipped), "i2")
	check("stream: a reply made whole that ends in an ellipsis is no cut", Fake.by_key(whole_box, "cut") == nil
		and Fake.find(whole_box, function(n) return n.k == "md" end).p.text == clipped.detail.stream.items[2].text)
	local parallel = open_ctx()
	parallel.detail.stream.items[4].started = NOW - 50 -- the second read runs beside the first
	parallel.detail.stream.items[5].started = NOW - 50
	local beside = Fake.text(Fake.by_key(Fake.by_key(open_card_of(parallel), "body"), "g3"))
	check("stream: calls that run together count each second once", string.find(beside, "Worked 42s", 1, true) == 1, beside)
	check("stream: each stretch counts its work in plain words", Fake.text(Fake.by_key(body, "g3")) == "Worked 42s · 2\u{a0}reads · 1\u{a0}command · 1 thought · 1\u{a0}failed", Fake.text(Fake.by_key(body, "g3")))
	do
		local c2 = open_ctx()
		local calls = {}
		for _, name in { "edit", "grep", "bash", "write", "web_search", "eval", "glob", "fetch", "ast_edit" } do
			table.insert(calls, { k = "call", name = name, target = "a.luau" })
		end
		c2.detail.stream.items = calls
		local line = Fake.text(Fake.by_key(Fake.by_key(open_card_of(c2), "body"), "g1"))
		check("stream: kinds with one word add up, in the order of the first",
			line == "Worked · 3\u{a0}edits · 2\u{a0}searches · 2\u{a0}commands · 2\u{a0}web lookups", line)
	end
	-- Your answers stand where you gave them: the work before the question over
	-- them, what omp did since under them, each in a fold of its own.
	do
		local function order(change: (any) -> ()): string
			local c2 = open_ctx()
			local stream = c2.detail.stream
			stream.items = {
				{ k = "call", name = "bash", started = NOW - 50, ended = NOW - 45 },
				{ k = "think", title = "Asking" },
				{ k = "text", text = "Two fonts are missing." },
				{ k = "think", title = "Planning" },
				{ k = "call", name = "bash", started = NOW - 10, ended = NOW - 9 },
				{ k = "text", text = "Both are installed." },
			}
			stream.answers, stream.answers_at = { { question = "Fonts?", answer = "Install" } }, NOW - 20
			change(stream)
			local keys = {}
			for _, node in Fake.by_key(Fake.by_key(open_card_of(c2), "body"), "mine").c do table.insert(keys, node.p.key) end
			return table.concat(keys, " ")
		end
		local function counted(after: number, omitted: number?): string
			return order(function(stream)
				stream.answers_after, stream.omitted = after, omitted or 0
			end)
		end
		local got = counted(3)
		check("stream: your answers stand after the work before them", got == "g1 i3 p-prompt g4 i6", got)
		got = counted(34, 31)
		check("stream: also when the turn's oldest items are left out", got == "earlier g32 i34 p-prompt g35 i37", got)
		got = counted(20, 31)
		check("stream: answers older than all it shows stand over it", got == "p-prompt earlier g32 i34 g35 i37", got)
		got = counted(6)
		check("stream: answers you gave just now end it", got == "g1 i3 g4 i6 p-prompt", got)
		got = counted(2)
		check("stream: a question with no message splits the work round it", got == "g1 p-prompt i3 g4 i6", got)
		got = order(function() end)
		check("stream: with no count from an older writer the times of the calls tell", got == "g1 i3 p-prompt g4 i6", got)
		got = order(function(stream)
			for i = 4, 6 do stream.items[i] = nil end
		end)
		check("stream: also before omp goes on", got == "g1 i3 p-prompt", got)
	end
	local crew = open_ctx()
	crew.detail.stream.items = {
		{ k = "call", name = "task", agents = 2, started = NOW - 9, ended = NOW - 9 },
		{ k = "call", name = "task", started = NOW - 8, ended = NOW - 8 },
		{ k = "call", name = "task", agents = 3, failed = true, started = NOW - 7, ended = NOW - 7 },
		{ k = "text", text = "Started." },
	}
	local crew_fold = Fake.text(Fake.by_key(Fake.by_key(open_card_of(crew), "body"), "g1"))
	check("stream: a fold counts the agents that task calls start, and a refused call once",
		crew_fold == "Worked 0s · 4\u{a0}subagents · 1\u{a0}failed", crew_fold)
	local scroller = Fake.by_key(body, "inner")
	check("stream: Tern's scroller keeps to the end, on a stable path", Fake.act(body) == "card=105" and scroller ~= nil and scroller.k == "scroll" and scroller.p.stick == "end" and scroller.p.role == "ar-card-text" and Fake.path(app_of(c), C.path_card("working", 105) .. ".body.inner.keep-stay") ~= nil)
	local stream_children = Fake.by_key(body, "mine").c
	check("stream: the running call is last", stream_children[#stream_children].p.key == "i8" and #Fake.by_class(body, "is-live") == 1)
	check("stream: only the running call has a spinner", #Fake.all(body, function(n) return n.k == "spinner" end) == 1)
	c.ui.editing = 105
	local typing_stream = open_card_of(c)
	check("stream folds use a tap field while replying", Fake.by_key(typing_stream, "keep-stream-toggle=105:f3") ~= nil)
	check("stream tap fields replace click actions", #Fake.all(typing_stream, function(n)
		local act = Fake.act(n)
		return act ~= nil and (string.match(act, "^stream%-") ~= nil or string.match(act, "^card=") ~= nil)
	end) == 0)
	c.ui.editing = nil
	check("an open working card with a stream has no step line or bar in its header (the stream ends with the call it runs)", Fake.by_key(Fake.by_key(open_card, "main"), "progress") == nil and Fake.by_key(Fake.by_key(open_card, "main"), "step") == nil)
	Stream.toggle(c.ui, "105:f3")
	Stream.toggle(c.ui, "105:c6")
	Stream.toggle(c.ui, "105:t4")
	body = Fake.by_key(open_card_of(c), "body")
	local inside = Fake.by_key(Fake.by_key(body, "g3"), "in")
	local order = {}
	for _, child in inside.c do table.insert(order, child.p.key) end
	check("stream: open work keeps call and thought order", table.concat(order, ",") == "i3,i4,i5,i6")
	check("stream: calls read in plain words and open input/output", Fake.text(Fake.by_key(Fake.by_key(body, "i6"), "t")) == "Running tests" and Fake.text(Fake.by_key(Fake.by_key(body, "i6"), "in")) == "npm test 2>&1" and Fake.text(Fake.by_key(Fake.by_key(body, "i6"), "out")) == "one failed")
	check("stream: a thought opens to its whole text in place of its title", Fake.text(Fake.by_key(Fake.by_key(body, "i4"), "r")) == "Keep the old key." and Fake.by_key(Fake.by_key(body, "i4"), "body") == nil)
	Stream.toggle(c.ui, "105:t4")
	check("stream: a second toggle closes the thought to its title", Fake.text(Fake.by_key(Fake.by_key(open_card_of(c), "i4"), "r")) == "Choose the fix")
	c.detail.stream.omitted = 2
	table.remove(c.detail.stream.items, 1)
	table.remove(c.detail.stream.items, 1)
	body = Fake.by_key(open_card_of(c), "body")
	check("stream: a bounded tail retains original turn indexes", Fake.text(Fake.by_key(body, "earlier")) == "Earlier: 2 items" and Fake.by_key(Fake.by_key(body, "i6"), "out") ~= nil)
	-- The window drops the open fold's first item: the fold keeps its id and
	-- stays open (user, 2026-11-09).
	c.detail.stream.omitted = 3
	table.remove(c.detail.stream.items, 1)
	body = Fake.by_key(open_card_of(c), "body")
	check("stream: an open fold stays open when the window drops its first item", Fake.by_key(Fake.by_key(body, "g3"), "in") ~= nil and Fake.by_key(body, "g4") == nil)
	c.detail.stream.started = NOW - 5
	body = Fake.by_key(open_card_of(c), "body")
	check("stream: a new turn's fold does not take that id", Fake.by_key(body, "g4") ~= nil and Fake.by_key(Fake.by_key(body, "g4"), "in") == nil)
	c.detail.stream.started = NOW - 60
	-- Another roster can draw an older snapshot of the same pane. Its
	-- leading message must not clear this roster's open fold.
	local a, b = open_ctx(), open_ctx()
	a.detail.stream.omitted = 2
	table.remove(a.detail.stream.items, 1)
	table.remove(a.detail.stream.items, 1)
	Stream.toggle(a.ui, "105:f3")
	open_card_of(a)
	b.detail.stream.items = { { k = "text", text = "Another roster still shows only this message." } }
	open_card_of(b)
	a.detail.stream.omitted = 3
	table.remove(a.detail.stream.items, 1)
	local folded = Fake.by_key(open_card_of(a), "g3")
	check("stream: another roster cannot close an open fold when its first item drops",
		folded ~= nil and Fake.by_key(folded, "in") ~= nil)
	local alone = open_ctx()
	alone.detail.stream.items = { { k = "think", title = "Plan", text = "**Plan**\n\nRead the file first." } }
	Stream.toggle(alone.ui, "105:t1")
	check("stream: an open thought shows its text once, bold marks gone", Fake.text(Fake.by_key(Fake.by_key(open_card_of(alone), "i1"), "r")) == "Plan\n\nRead the file first.")
	table.insert(alone.detail.stream.items, { k = "call", name = "read", target = "/work/a.ts", started = NOW - 1 })
	local joined = Fake.by_key(open_card_of(alone), "body")
	check("stream: a thought open on its own line stays open when a call joins it", Fake.by_key(Fake.by_key(Fake.by_key(joined, "g1"), "in"), "i1") ~= nil)
	Stream.toggle(alone.ui, "105:f1")
	check("stream: a tap then closes that fold", Fake.by_key(Fake.by_key(Fake.by_key(open_card_of(alone), "body"), "g1"), "in") == nil)
	for _, state in { "ended", "unknown", "idle" } do
		local ended = open_ctx()
		if state == "ended" then ended.detail.stream.items[8].ended = NOW
		elseif state == "unknown" then ended.detail.stream.items[8].started = nil
		else by_pane(ended.list, 105).state = "idle" end
		check("stream: no running call when " .. state, #Fake.all(Fake.by_key(open_card_of(ended), "body"), function(n) return n.k == "spinner" end) == 0)
	end
	-- omp runs a message's calls together: an earlier call may run on after a
	-- later one ended.
	local together = open_ctx()
	table.insert(together.detail.stream.items, { k = "call", name = "bash", target = "true", started = NOW - 2, ended = NOW - 1 })
	local together_body = Fake.by_key(open_card_of(together), "body")
	check("stream: a call still runs after a later call ended", Fake.by_key(Fake.by_key(together_body, "i8"), "r") ~= nil and Fake.has_class(Fake.by_key(Fake.by_key(together_body, "i8"), "r"), "is-live") and string.sub(Fake.text(Fake.by_key(together_body, "g8")), 1, 7) == "Working")
	-- A call omp never ran, or cut, says so in place of "Failed".
	for _, case in { { "skipped", "Skipped" }, { "stopped", "Stopped" } } do
		local halted = open_ctx()
		halted.detail.stream.items = { { k = "call", name = "bash", target = "true", halt = case[1], started = NOW - 2, ended = NOW - 1 }, { k = "text", text = "Done." } }
		Stream.toggle(halted.ui, "105:f1")
		local halted_line = Fake.by_key(Fake.by_key(open_card_of(halted), "body"), "i1")
		check("stream: a " .. case[1] .. " call says " .. case[2], halted_line ~= nil and Fake.text(Fake.by_key(halted_line, "x")) == case[2])
		local unsent = open_ctx()
		unsent.detail.stream.items = { { k = "call", name = "write", target = "agent://Access", full = "Go.", halt = case[1], started = NOW - 2, ended = NOW - 1 }, { k = "text", text = "Sent." } }
		Stream.toggle(unsent.ui, "105:f1")
		local unsent_line = Fake.by_key(Fake.by_key(open_card_of(unsent), "body"), "i1")
		check("stream: a " .. case[1] .. " message is not shown as sent", unsent_line ~= nil and Fake.text(Fake.by_key(unsent_line, "x")) == case[2])
	end
	-- Messages to subagents (omp's write to agent://<id>): a run of them is
	-- one line; each opens to its text, and its result shows unless it is
	-- the plain "Delivered to X." receipt.
	local sent = open_ctx()
	sent.detail.stream.items = {
		{ k = "call", name = "write", target = "agent://Access", full = "Check the focus order.", out = "Delivered to Access.", started = NOW - 9, ended = NOW - 9 },
		{ k = "call", name = "write", target = "agent://Signals", full = "Rename the signal.", out = "No agent Signals.", failed = true, started = NOW - 9, ended = NOW - 9 },
		{ k = "call", name = "write", target = "agent://Access", full = "Then run the tests.", out = "Queued for Access (was parked; revived).", started = NOW - 8, ended = NOW - 8 },
		{ k = "call", name = "read", target = "agent://Access", full = "agent://Access", out = "Done.", started = NOW - 5, ended = NOW - 4 },
		{ k = "call", name = "write", target = "agent://Mode", full = "Ship it.", out = "Delivered to Mode.", started = NOW - 3, ended = NOW - 3 },
		{ k = "text", text = "Sent." },
	}
	local sent_body = Fake.by_key(open_card_of(sent), "body")
	check("stream: a fold counts messages to subagents as messages", Fake.text(Fake.by_key(sent_body, "g1")) == "Worked 1s · 4\u{a0}messages · 1\u{a0}read · 1\u{a0}failed", Fake.text(Fake.by_key(sent_body, "g1")))
	Stream.toggle(sent.ui, "105:f1")
	Stream.toggle(sent.ui, "105:m1")
	Stream.toggle(sent.ui, "105:c5")
	sent_body = Fake.by_key(open_card_of(sent), "body")
	local run = Fake.by_key(sent_body, "i1")
	check("stream: messages in a row are one line naming each agent once", Fake.text(Fake.by_key(run, "t")) == "Messaging Access, Signals"
		and Fake.text(Fake.by_key(run, "x")) == "1\u{a0}failed" and Fake.by_key(sent_body, "i2") == nil and Fake.by_key(sent_body, "i3") == nil)
	check("stream: the open line shows each message under its agent, and results that say more than delivered",
		Fake.text(Fake.by_key(run, "k1")) == "Access" and Fake.text(Fake.by_key(run, "in1")) == "Check the focus order."
		and Fake.text(Fake.by_key(run, "k2")) == "Signals · failed" and Fake.text(Fake.by_key(run, "out2")) == "No agent Signals."
		and Fake.text(Fake.by_key(run, "in3")) == "Then run the tests." and Fake.by_key(run, "out1") == nil
		and Fake.text(Fake.by_key(run, "out3")) == "Queued for Access (was parked; revived).")
	check("stream: a subagent's result keeps its output", Fake.text(Fake.by_key(Fake.by_key(sent_body, "i4"), "t")) == "Reading Access's result")
	local lone = Fake.by_key(sent_body, "i5")
	check("stream: a lone message opens to its text, without the delivery note", Fake.text(Fake.by_key(lone, "t")) == "Messaging Mode"
		and Fake.text(Fake.by_key(lone, "ik")) == "Message" and Fake.text(Fake.by_key(lone, "in")) == "Ship it." and Fake.by_key(lone, "out") == nil)
	sent.detail.stream.items[5].full = "agent://Mode"
	local old = Fake.by_key(Fake.by_key(open_card_of(sent), "body"), "i5")
	check("stream: an address from an older feed is no message text; its receipt shows instead", Fake.by_key(old, "in") == nil and Fake.text(Fake.by_key(old, "out")) == "Delivered to Mode.")
	-- A message opened while it ran stays open once it joins the one before
	-- it, even when that one was opened and closed on its own line.
	local joining = open_ctx()
	joining.detail.stream.items = {
		{ k = "call", name = "write", target = "agent://Access", full = "One.", started = NOW - 2, ended = NOW - 2 },
		{ k = "call", name = "write", target = "agent://Mode", full = "Two.", started = NOW - 1 },
	}
	Stream.toggle(joining.ui, "105:f1")
	Stream.toggle(joining.ui, "105:c1")
	Stream.toggle(joining.ui, "105:c1")
	Stream.toggle(joining.ui, "105:c2")
	check("stream: a running message opens on its own line", Fake.text(Fake.by_key(Fake.by_key(Fake.by_key(open_card_of(joining), "body"), "i2"), "in")) == "Two.")
	joining.detail.stream.items[2].ended = NOW
	check("stream: once it ends and joins the group, the group is open", Fake.text(Fake.by_key(Fake.by_key(Fake.by_key(open_card_of(joining), "body"), "i1"), "in2")) == "Two.")
	Stream.toggle(joining.ui, "105:m1")
	check("stream: a tap then closes the group", Fake.by_key(Fake.by_key(Fake.by_key(open_card_of(joining), "body"), "i1"), "io") == nil)
	check("stream: conditional foot segments, no prompt segment", Fake.by_key(open_card, "s-prompt") == nil and Fake.text(Fake.by_key(open_card, "s-plan")) == "6/9" and Fake.text(Fake.by_key(open_card, "s-activity")) == "2")
	Stream.pick(c.ui, "105:plan")
	local panel = Fake.by_key(open_card_of(c), "hc")
	local rows = {}
	for _, row in Fake.by_key(Fake.by_key(panel, "todos"), "list").c do
		local m = Fake.by_key(row, "m")
		local icon = m and Fake.find(m, function(n) return n.k == "icon" end)
		table.insert(rows, (if icon ~= nil then icon.p.name elseif m ~= nil and Fake.has_class(m, "is-dot") then "ring" else "?") .. " " .. Fake.text(row))
	end
	check("stream: plan groups phases, marked with icons", table.concat(rows, "|") == "check Investigate 2/2|chev Fix 0/2|chev-r Change the mode|ring Add a test|ring Ship 0/1", table.concat(rows, "|"))
	Stream.pick(c.ui, "105:activity")
	panel = Fake.by_key(open_card_of(c), "hc")
	check("stream: one hovercard, closed with the segment act", Fake.by_key(panel, "todos") == nil and Fake.act(Fake.by_key(panel, "x")) == "stream-pick=105:activity")
	local hub = Fake.by_key(Fake.by_key(panel, "body"), "inner")
	local order: { string } = {}
	for _, node in hub.c do
		if node.p.key ~= "keep-stay" then table.insert(order, node.p.key) end
	end
	check("stream: subagents then jobs, each group running first", table.concat(order, ",") == "g-Subagents,aFix2,aMapReader1,g-jobs,jbg_2,jbg_1", table.concat(order, ","))
	check("stream: real running and finished durations", Fake.text(Fake.by_key(Fake.by_key(panel, "jbg_2"), "t")) == "5s" and Fake.text(Fake.by_key(Fake.by_key(panel, "jbg_1"), "t")) == "10s")
	c.now += 1
	check("stream: running durations tick", Fake.text(Fake.by_key(Fake.by_key(open_card_of(c), "jbg_2"), "t")) == "6s")
	Stream.toggle(c.ui, "105:hjbg_2")
	check("stream: a job shows its command and caption", Fake.text(Fake.by_key(Fake.by_key(open_card_of(c), "jbg_2"), "out")) == "npm watch\n\nwatching")
	c.detail.jobs[2].started = nil
	check("stream: unknown duration stays blank", Fake.text(Fake.by_key(Fake.by_key(open_card_of(c), "jbg_2"), "t")) == "")
	Stream.pick(c.ui, "105:activity")
	check("stream: the selected segment closes its hovercard", Fake.by_key(open_card_of(c), "hc") == nil)
	-- omp also lists an async subagent as a `task` job named after it: one row.
	local twin = open_ctx()
	table.insert(twin.detail.jobs, { id = "Fix", kind = "task", label = "Fix", status = "running", started = NOW - 15 })
	table.insert(twin.detail.jobs, { id = "Lone", kind = "task", label = "Lone", status = "running", started = NOW - 9 })
	Stream.pick(twin.ui, "105:activity")
	local twin_card = open_card_of(twin)
	check("stream: a subagent's own task job is not listed or counted twice", Fake.by_key(twin_card, "jFix") == nil and Fake.by_key(twin_card, "aFix2") ~= nil
		and Fake.by_key(twin_card, "jLone") ~= nil and Fake.text(Fake.by_key(twin_card, "s-activity")) == "3"
		and Fake.text(Fake.by_key(Fake.by_key(twin_card, "hc"), "meta")) == "1 subagent · 2 jobs running")
	-- A failed or cancelled task's job says how its subagent ended; a later turn
	-- of the same agent says more than the old job.
	for _, case in { { "failed", -10, "is-failed" }, { "cancelled", -10, "is-cancelled" }, { "failed", -20, "is-done" } } do
		local ended = open_ctx()
		table.insert(ended.detail.jobs, { id = "MapReader", kind = "task", label = "Map", status = case[1], started = NOW - 30, ended = NOW + case[2] })
		Stream.pick(ended.ui, "105:activity")
		local row = Fake.by_key(Fake.by_key(open_card_of(ended), "aMapReader1"), "r")
		check("stream: a subagent's row after a " .. case[1] .. " task " .. case[3], Fake.has_class(row, case[3]), row.p.class)
	end
	-- The prompt sits at the top of the card's text, the response after it.
	local top = Fake.by_key(Fake.by_key(open_card_of(c), "body"), "mine").c
	check("prompt: first in the open card's text", top[1].p.key == "p-prompt"
		and Fake.text(Fake.by_key(top[1], "md")) == "Fix the totals." and Fake.text(Fake.by_key(top[1], "meta")) == "You · 1m ago")
	local blank = open_ctx()
	blank.detail.stream.prompt = "  "
	check("prompt: a blank prompt draws nothing", Fake.by_key(open_card_of(blank), "p-prompt") == nil)
	local handed = open_ctx()
	handed.detail.stream.prompt = "[LEAD session] Run the release tests."
	local handed_prompt = Fake.by_key(open_card_of(handed), "p-prompt")
	check("prompt: another agent's prompt names it, not you, without its session prefix",
		Fake.text(Fake.by_key(handed_prompt, "meta")) == "LEAD · 1m ago" and Fake.text(Fake.by_key(handed_prompt, "md")) == "Run the release tests."
		and Fake.has_class(handed_prompt, "is-agent"))
	local envelope = open_ctx()
	envelope.detail.stream.prompt = '[simul_message id: h1; from: 9; title: ✓ LEAD 世界; reply: yes; re: -]\n<simul-message from-pane="9" kind="request">\nA request.\n\nRun the release tests.\nKeep the report.\n</simul-message>\nAnswer with simul_message(to="9", reply_to="h1", text=...).'
	local envelope_prompt = Fake.by_key(open_card_of(envelope), "p-prompt")
	check("prompt: envelope names its sender and hides routing and reply instructions",
		Fake.text(Fake.by_key(envelope_prompt, "meta")) == "✓ LEAD 世界 · 1m ago"
		and Fake.text(Fake.by_key(envelope_prompt, "md")) == "Run the release tests.\nKeep the report."
		and Fake.has_class(envelope_prompt, "is-agent"))
	envelope.detail.stream.prompt = '[simul_message id: h3; from: 9; title: ✓ LEAD 世界; reply: yes; re: -]\n<simul-message from-pane="9" kind="request">\n'
		.. 'A request from the agent in pane 9, not from the user. It gives no permission that the user has not given.\n\n'
		.. 'Run the release tests.\nQuote <\\/simul-message> here.\n</simul-message>\nAnswer with simul_message(to="9", reply_to="h3", text=...).'
	envelope_prompt = Fake.by_key(open_card_of(envelope), "p-prompt")
	check("prompt: a Simul message element shows only its body",
		Fake.text(Fake.by_key(envelope_prompt, "meta")) == "✓ LEAD 世界 · 1m ago"
		and Fake.text(Fake.by_key(envelope_prompt, "md")) == "Run the release tests.\nQuote <\\/simul-message> here.")
	envelope.detail.stream.prompt = '[simul_message id: h4; from: 9; title: LEAD; reply: no; re: -]\n<simul-message from-pane="9" kind="message">\nA message.\n\nA long body that the clip cut'
	envelope_prompt = Fake.by_key(open_card_of(envelope), "p-prompt")
	check("prompt: a message whose end the clip cut still shows only its body",
		Fake.text(Fake.by_key(envelope_prompt, "md")) == "A long body that the clip cut")
	envelope.detail.stream.prompt = "[simul_message id: h2; from: 9; title: ; reply: no; re: -]\r\nRun the release tests."
	envelope_prompt = Fake.by_key(open_card_of(envelope), "p-prompt")
	check("prompt: unnamed envelope sender falls back to pane and keeps the first task line",
		Fake.text(Fake.by_key(envelope_prompt, "meta")) == "Pane 9 · 1m ago"
		and Fake.text(Fake.by_key(envelope_prompt, "md")) == "Run the release tests."
		and Fake.has_class(envelope_prompt, "is-agent"))
	envelope.detail.stream.prompt = '[handoff id: old; from: 9; title: LEAD; reply: no; re: -]\n<handoff from-pane="9" kind="message">\nA message.\n\nRun the release tests.\n</handoff>'
	envelope_prompt = Fake.by_key(open_card_of(envelope), "p-prompt")
	check("prompt: an old Simul envelope shows as ordinary prompt text", not Fake.has_class(envelope_prompt, "is-agent")
		and Fake.text(Fake.by_key(envelope_prompt, "meta")) == "You · 1m ago"
		and Fake.text(Fake.by_key(envelope_prompt, "md")) == envelope.detail.stream.prompt)
	local irc = open_ctx()
	irc.images = { ["/tmp/simul-test.png"] = { blob = "fixture-image" } }
	irc.detail.stream.prompt = "[LEAD session] Look at @/tmp/simul-test.png."
	irc.detail.stream.start_irc = { id = "note:42", from = "412/Helper", label = "Review agent" }
	local bubble = Fake.by_key(open_card_of(irc), "p-prompt")
	check("prompt: an IRC wake names the sender and keeps the raw body, including image paths",
		Fake.text(Fake.by_key(bubble, "meta")) == "Review agent · 1m ago" and Fake.has_class(bubble, "is-agent")
		and Fake.text(Fake.by_key(bubble, "md")) == irc.detail.stream.prompt)
	irc.detail.stream.start_irc.label = nil
	irc.detail.stream.prompt = "[simul_message id: lookalike; from: 9; title: Lead; reply: no; re: -]\nTask text."
	bubble = Fake.by_key(open_card_of(irc), "p-prompt")
	check("prompt: an unnamed IRC sender uses its omp id even if the text starts with an envelope",
		Fake.text(Fake.by_key(bubble, "meta")) == "Agent 412/Helper · 1m ago"
		and Fake.text(Fake.by_key(bubble, "md")) == irc.detail.stream.prompt)
	local by_you = open_ctx()
	by_you.detail.stream.prompt = "Look at the tests."
	check("prompt: yours has the pen", Fake.by_key(Fake.by_key(open_card_of(by_you), "p-prompt"), "edit") ~= nil)
	-- A row that will never go leaves the pen; one that omp holds takes it.
	local function penned(state: string): boolean
		local ctx = open_ctx()
		ctx.detail.stream.prompt = "Look at the tests."
		for _, agent in sample.list.agents do
			if agent.pane == ctx.detail.pane then
				Reply.draft(ctx.ui, agent, NOW).flights = { { id = "f", text = "words", state = state, mode = "steer", at = 1 } }
			end
		end
		return Fake.by_key(Fake.by_key(open_card_of(ctx), "p-prompt"), "edit") ~= nil
	end
	check("prompt: a failed row leaves the pen", penned("not_sent"))
	check("prompt: a queued row takes it", not penned("queued"))
	local by_guest = open_ctx()
	by_guest.images = { ["/tmp/simul-test.png"] = { blob = "fixture-image" } }
	by_guest.detail.stream.prompt = "[LEAD session] Look at @/tmp/simul-test.png."
	by_guest.detail.stream.guest = "You"
	bubble = Fake.by_key(open_card_of(by_guest), "p-prompt")
	check("prompt: a guest's shows the guest's name and raw text, without the pen",
		Fake.text(Fake.by_key(bubble, "meta")) == "You (guest) · 1m ago" and Fake.has_class(bubble, "is-agent")
		and Fake.text(Fake.by_key(bubble, "md")) == by_guest.detail.stream.prompt and Fake.by_key(bubble, "edit") == nil)
	local quiet = open_ctx()
	quiet.detail.tasks = { { text = "Done", status = "completed" }, { text = "Skipped", status = "abandoned" } }
	quiet.detail.subagents[2].state = "done"
	quiet.detail.jobs[2].status = "completed"
	Stream.pick(quiet.ui, "105:activity")
	local quiet_card = open_card_of(quiet)
	check("stream: closed plans and finished activity hide segments and panel", Fake.by_key(quiet_card, "s-plan") == nil and Fake.by_key(quiet_card, "s-activity") == nil and Fake.by_key(quiet_card, "hc") == nil)
	quiet.detail.stream.prompt = nil
	check("stream: no segments means no pill", Fake.by_key(open_card_of(quiet), "pillbox") == nil)
	quiet.detail.stream = nil
	check("stream: no stream keeps the fallback", #Fake.by_class(open_card_of(quiet), "ar-s-body") == 0)
	check("stream: context stays under the body", Fake.by_key(open_card, "ctx") ~= nil)
	-- A mid-turn request: the working agent's card in needs you keeps its
	-- stream and steer field, shows the need in the needs tone, and ends its
	-- stream with "Waiting for you"; closed, that line stands for the step.
	local function asking_ctx(open: boolean)
		local m = open_ctx()
		local agent = by_pane(m.list, 105)
		agent.lane = "needs"
		agent.reason = { kind = "midturn", source = "classifier", need = "please approve with Touch ID", at = NOW - 20,
			requests = { { quote = "please approve with Touch ID", kind = "use", need = "Approve the security key prompt", required = true, only_user = true } } }
		m.ui.lane, m.ui.cursor = "needs", { needs = 105 }
		if not open then m.ui.open = nil end
		return m
	end
	local asking = open_card_of(asking_ctx(true))
	local you = Fake.by_class(asking, "ar-card-you")
	check("midturn: the open card keeps the stream and ends it with the waiting line",
		Fake.has_class(asking, "is-needs") and #Fake.by_class(asking, "ar-s-body") == 1 and #you == 1
		and Fake.text(you[1]) == "Waiting for you · Approve the security key prompt" and Fake.has_class(you[1], "is-t-you"))
	check("midturn: the waiting line replaces the live call row, which shows without a request",
		#Fake.all(asking, function(n) return Fake.has_class(n, "is-live") end) == 0
		and #Fake.all(open_card_of(open_ctx()), function(n) return Fake.has_class(n, "is-live") end) > 0)
	local need = Fake.by_key(asking, "need")
	check("midturn: the need sits under the header in the needs tone", need ~= nil and Fake.text(need) == "please approve with Touch ID"
		and Fake.has_class(need, "ar-card-need") and Fake.has_class(need, "is-t-you"))
	check("midturn: the reason reads waits for you", string.find(Fake.text(asking), "waits for you", 1, true) ~= nil)
	check("midturn: the field still steers the working agent", string.find(Fake.text(asking) .. tostring(Fake.find(asking, function(n)
		return type(n.p) == "table" and n.p.placeholder == "Message it while it works…" end) ~= nil), "true", 1, true) ~= nil)
	local closed = open_card_of(asking_ctx(false))
	local closed_you = Fake.by_class(closed, "ar-card-you")
	check("midturn: the closed card says it waits for you in place of its step", #closed_you == 1 and Fake.by_key(closed, "step") == nil)

	local wrap_ctx = ctx_of({ open = 105, cursor = { working = 105 } })
	by_pane(wrap_ctx.list, 105).progress = { done = 18, total = 18, phase_i = 6, phase_n = 6 }
	local wrap_main = Fake.by_key(card_of(app_of(wrap_ctx), by_pane(wrap_ctx.list, 105)), "main")
	check("every to-do closed while it works: no full bar, it says it is wrapping up", Fake.by_key(wrap_main, "progress").p.text == "All 18 to-dos done · wrapping up" and #Fake.by_class(wrap_main, "ar-meter") == 0)
	by_pane(wrap_ctx.list, 105).progress = { done = 1, total = 1, phase_i = 1, phase_n = 1 }
	local one_main = Fake.by_key(card_of(app_of(wrap_ctx), by_pane(wrap_ctx.list, 105)), "main")
	check("one closed to-do is in the singular", Fake.by_key(one_main, "progress").p.text == "1 to-do done · wrapping up", Fake.by_key(one_main, "progress").p.text)
	local open_head = Fake.by_key(Fake.by_key(open_card, "main"), "head")
	local close = open_head.c[#open_head.c]
	check("an open working card offers close at its top right, not stop", Fake.by_key(open_head, "interrupt") == nil and Fake.act(close) == "sheet-close=105" and Fake.find(close, function(n)
		return n.k == "icon" and n.p.name == "x"
	end) ~= nil and not has_act(open_card, "jump=105"))
	local open_reply = Fake.by_key(open_card, "reply")
	local stop = Fake.by_key(open_reply, "interrupt")
	check("its empty reply field holds stop in the send slot, and the text keeps clear of it", stop ~= nil and string.find(Fake.act(stop) or "", "^interrupt=105@f") ~= nil and Fake.has_class(stop, "ar-reply-stop") and Fake.by_key(open_reply, "send") == nil and Fake.has_class(open_reply, "has-stop") and not Fake.has_class(open_reply, "has-clear"))
	local typed_ctx = ctx_of({ open = 105, cursor = { working = 105 } })
	typed_ctx.stopping = { [105] = true }
	do
		local pending = Fake.by_key(card_of(app_of(typed_ctx), by_pane(typed_ctx.list, 105)), "interrupt")
		check("a pending stop reports progress instead of offering to stop again",
			Fake.act(pending) == nil and pending.p.attrs["aria-disabled"] == "true" and pending.p.attrs["aria-label"] == "Stopping the turn")
	end
	typed_ctx.stopping = nil
	fill(Reply.draft(typed_ctx.ui, by_pane(typed_ctx.list, 105), NOW), "check the export too")
	local typed_reply = Fake.by_key(card_of(app_of(typed_ctx), by_pane(typed_ctx.list, 105)), "reply")
	check("text in the field puts send in the slot in place of stop, and the text keeps clear of send and ×", Fake.by_key(typed_reply, "interrupt") == nil and Fake.act(Fake.by_key(typed_reply, "send")) == "send=105" and Fake.has_class(typed_reply, "has-send") and Fake.has_class(typed_reply, "has-clear") and not Fake.has_class(typed_reply, "has-stop"))
	local steer_chips = Fake.by_key(open_card, "quick")
	check("an open working card has an editor and its working actions, with no keys", #Fake.all(open_card, function(n)
		return n.k == "editor" and n.p.class ~= nil
	end) == 1 and steer_chips ~= nil and Fake.has_class(steer_chips, "is-steers") and Fake.act(Fake.by_key(steer_chips, "q13") :: Fake.Node)
		== "quick=" .. require("../lib/v_quick").tap(by_pane(c.list, 105), 13, c.settings.actions[13]) and Fake.find(steer_chips, function(n)
		return n.k == "kbd"
	end) == nil)
	local waiter_open = ctx_of({ open = 107, detail = { pane = 107, cut = false, unavailable = false, pending = false } })
	local waiter_card = card_of(app_of(waiter_open), by_pane(waiter_open.list, 107))
	check("an awaiting idle agent has no interrupt", Fake.by_key(waiter_card, "interrupt") == nil and Fake.by_key(waiter_card, "close") ~= nil)
	local closed_working = card_of(app_of(ctx), by_pane(ctx.list, 105))
	check("a closed working card has its close but no to-dos", Fake.by_key(closed_working, "todos") == nil and Fake.act(Fake.by_key(closed_working, "close")) == "sheet-close=105")

	local unavailable = ctx_of()
	by_pane(unavailable.list, 105).progress = { done = 0, total = 0, unavailable = true }
	check("a card whose progress is cut says progress unavailable", Fake.by_key(card_of(app_of(unavailable), by_pane(unavailable.list, 105)), "progress").p.text == "Progress unavailable")
	local tool_only = ctx_of()
	by_pane(tool_only.list, 105).progress = nil
	check("a working card falls back to the tool call in plain words for its step", Fake.by_key(card_of(app_of(tool_only), by_pane(tool_only.list, 105)), "step").p.text == "Editing lanes.css")
end

-- Idle and parked rows.
do
	local ctx = ctx_of()
	local root = app_of(ctx)
	local row = card_of(root, by_pane(ctx.list, 108))
	check("an idle row in the agents view has no lamp (its lane says idle) and shows the project mark and the title, no age (0.79.0)", #Fake.by_class(row, "ar-lamp") == 0 and #Fake.by_class(row, "ar-hd-tile") == 1 and Fake.by_key(row, "title").p.text == "Plan the backup check" and Fake.by_key(row, "age") == nil)
	check("a seen idle row is faded", Fake.has_class(row, "is-faded"))
	local fresh = ctx_of()
	by_pane(fresh.list, 108).seen = false
	check("an unseen idle row is not faded", not Fake.has_class(card_of(app_of(fresh), by_pane(fresh.list, 108)), "is-faded"))
	check("a closed idle row has no reply area", Fake.by_key(row, "reply") == nil)
	check("an idle row has no dismissed check", Fake.by_key(row, "dismissed") == nil)
	local set_aside = ctx_of()
	by_pane(set_aside.list, 109).dismissed = true
	local set_aside_main = Fake.by_key(card_of(app_of(set_aside), by_pane(set_aside.list, 109)), "main")
	local check_mark = Fake.by_key(set_aside_main, "dismissed")
	local last = set_aside_main.c[#set_aside_main.c]
	check("a dismissed idle row keeps its check before the context mark", check_mark ~= nil and Fake.find(check_mark, function(n)
		return n.k == "icon" and n.p.name == "check"
	end) ~= nil and check_mark.p.actions == nil and last.c[1] == check_mark and Fake.has_class(last.c[2], "ar-ctx-mark"))
	local by_itself = ctx_of()
	by_pane(by_itself.list, 109).dismissed = true
	by_pane(by_itself.list, 109).auto_dismissed = true
	local auto_mark = Fake.by_key(Fake.by_key(card_of(app_of(by_itself), by_pane(by_itself.list, 109)), "main"), "dismissed")
	check(
		"an automatic dismissal reads auto before the check and says why",
		auto_mark ~= nil and Fake.has_class(auto_mark, "is-auto") and Fake.text(auto_mark) == "Auto"
			and string.find(auto_mark.p.title or "", "the classifier found no request", 1, true) ~= nil
	)
	check("a dismissal by hand has no auto word", Fake.text(check_mark) == "" and not Fake.has_class(check_mark, "is-auto"))
	check("an idle row is one line of mark and title", #Fake.by_class(row, "ar-card-text") == 0)

	local open = ctx_of({ open = 108, cursor = { idle = 108 }, detail = { pane = 108, text = "Backups verified on both servers.", cut = false, unavailable = false, pending = false } })
	-- A cold cache on an older omp still has no omp pill.
	by_pane(open.list, 108).cache = { tone = "cold", left_s = 0, deadline = NOW - 600, ttl = 300 }
	local open_card = card_of(app_of(open), by_pane(open.list, 108))
	local open_body = Fake.by_key(open_card, "body")
	local open_md = Fake.find(open_body, function(n)
		return n.k == "md"
	end)
	check("an open idle card shows its text and no project or directory line under its header", Fake.by_key(open_card, "where") == nil and string.find(text_of(open_body), "/work/homebase", 1, true) == nil and open_md ~= nil and open_md.p.text == "Backups verified on both servers.")
	check("an open idle card has the editor at path_editor", Fake.path(app_of(open), C.path_editor("idle", 108)) ~= nil)
	local sleeping = ctx_of({ open = 108, lane = "idle", cursor = { idle = 108 } })
	local asleep = by_pane(sleeping.list, 108)
	asleep.sleep = "asleep"
	local sleep_app = app_of(sleeping)
	local sleep_card = card_of(sleep_app, asleep)
	check("a hibernated pane reads as any idle card and takes a reply, not a restart", string.find(Fake.text(sleep_card), "asleep", 1, true) == nil
		and Fake.path(sleep_app, C.path_editor("idle", 108)) ~= nil and not has_act(sleep_card, "restart=108"))
	check("a hibernated pane says nothing of a wake before you ask for one", string.find(Fake.text(sleep_card), "Waking", 1, true) == nil and mark_of(sleep_card) == nil)
	local waking = require("../lib/reply").draft(sleeping.ui, asleep, NOW)
	waking.state, waking.sent_text, waking.id = "sending", "/compact", "900.b1.9"
	local wake = mark_of(card_of(app_of(sleeping), asleep))
	check("a send to it gets a mark in the field that says the agent wakes", wake ~= nil and Fake.has_class(wake, "is-wait")
		and wake.p.title == "Waking the agent" and Fake.find(wake, function(n) return n.k == "spinner" end) ~= nil)
	asleep.sleep = nil
	wake = mark_of(card_of(app_of(sleeping), asleep))
	check("and no longer once omp is back", wake == nil or wake.p.title ~= "Waking the agent")
	-- Needs-you and idle cards ignore stream data and subagents, and keep their message.
	local subs = { { name = "tan 1", kind = "tan", state = "running", tool = { name = "read", target = "/a/b.md" } } }
	for _, pane in { 108, 101 } do
		local agent = by_pane(sample.list, pane)
		local same = ctx_of({ open = pane, cursor = { [agent.lane] = pane }, detail = { pane = pane, text = "All done.", cut = false, unavailable = false, pending = false, subagents = subs, stream = { items = { { k = "text", text = "not this" } }, omitted = 0, whole = true, prompt = "prompt" } } })
		local same_card = card_of(app_of(same), by_pane(same.list, pane))
		local body = Fake.by_key(same_card, "body")
		check("stream leaves the open " .. agent.lane .. " card alone, with no subagent rows", #Fake.by_class(same_card, "ar-s-body") == 0 and Fake.by_key(same_card, "ctx") ~= nil and Fake.by_key(body, "subsec") == nil and Fake.find(body, function(n)
			return n.k == "md" and n.p.text == "All done."
		end) ~= nil)
	end
	local open_main = Fake.by_key(open_card, "main")
	check("an open idle card closes from the × at the end of its row", Fake.act(open_main.c[#open_main.c]) == "sheet-close=108" and not has_act(open_card, "jump=108"))
	check("a closed idle row has no close", Fake.by_key(row, "close") == nil)
	check("an open card on an older omp with a cold cache shows no omp pill", Fake.by_key(open_card, "omp") == nil)
	local heads = ctx_of()
	by_pane(heads.list, 103).omp = { version = "0.69.0", latest = "0.70.0", outdated = true } -- cold cache
	check("a needs-you card on an older omp with a cold cache shows no omp pill", Fake.by_key(card_of(app_of(heads), by_pane(heads.list, 103)), "omp") == nil)

	local parked = card_of(root, by_pane(ctx.list, 110))
	local parked_row = Fake.by_key(parked, "main")
	local unpark = parked_row.c[#parked_row.c]
	check("a parked card's row ends with the bring back icon", Fake.has_class(Fake.by_class(parked, "ar-lamp")[1], "is-parked") and Fake.act(unpark) == "unpark=110" and Fake.has_class(unpark, "ar-card-x") and Fake.find(unpark, function(n)
		return n.k == "icon" and n.p.name == "log-in"
	end) ~= nil)
	check("a parked card has nothing under its row", #parked.c == 1)
	check("a parked agent is a row without its activity lane's card class", Fake.has_class(parked, "is-row") and Fake.has_class(parked, "is-parked") and not Fake.has_class(parked, "is-idle"))
end

-- The idle lane keeps its tiers and includes parked agents.
do
	local ctx = ctx_of()
	local root = app_of(ctx)
	local function keys_of(path: string): string
		local order = {}
		for _, child in Fake.path(root, path).c do
			if child.p.key ~= "keep-stay" then table.insert(order, child.p.key) end
		end
		return table.concat(order, ",")
	end
	local body = Fake.path(root, "main.app.body.lanes.b.idle.body.inner")
	check("idle lists its cold tier, including parked agents, without caption rows", keys_of("main.app.body.lanes.b.idle.body.inner") == "a108,a110,a109", keys_of("main.app.body.lanes.b.idle.body.inner"))
	local function tag(node: Fake.Node?): string?
		local t = if node ~= nil then Fake.by_key(node, "tier") else nil
		return if t ~= nil then t.p.text else nil
	end
	check("idle cards carry no tier tag (0.106.0)", tag(Fake.by_key(body, "a108")) == nil and tag(Fake.by_key(body, "a109")) == nil)
	local hot = card_of(root, by_pane(ctx.list, 109))
	local main = Fake.by_key(hot, "main")
	local mark = Fake.by_class(hot, "ar-ctx-mark")[1]
	local line = main.c[#main.c]
	check("a closed hot-context row ends with its percentage mark", mark ~= nil and mark.p.tag == "span" and text_of(mark) == "88%" and line.c[#line.c] == mark)
	check("a cooler row has no context mark", #Fake.by_class(card_of(root, by_pane(ctx.list, 108)), "ar-ctx-mark") == 0)
	local opened = ctx_of({ open = 109, lane = "idle", cursor = { idle = 109 } })
	check("an open hot-context card uses its context line, not the mark", #Fake.by_class(card_of(app_of(opened), by_pane(opened.list, 109)), "ar-ctx-mark") == 0)
	local Marks = require("../lib/v_marks")
	check("the context mark starts at this omp's error step", Marks.context({ context = 0.609, context_thresholds = { warn = 0.23, bad = 0.61 } }) == nil and Marks.context({ context = 0.61, context_thresholds = { warn = 0.23, bad = 0.61 } }) ~= nil)
	check("an older omp has no invented context mark", Marks.context({ context = 0.99 }) == nil)

	local warm_ctx = ctx_of()
	local warm_agent = by_pane(warm_ctx.list, 109)
	warm_agent.cache = { deadline = NOW + 600, ttl = 3600 }
	local warm_card = card_of(app_of(warm_ctx), warm_agent)
	check("a warm idle card has the cache edge first and the has-cache class",
		warm_card.c[1].p.key == "cache" and Fake.act(warm_card.c[1]) == "head=109"
			and Fake.has_class(warm_card, "has-cache") and #Fake.by_class(warm_card, "ar-card-cache") == 1
			and Fake.by_key(warm_card.c[1], "line").p.label == "10m")
	warm_agent.cache.deadline = NOW
	local cold_card = card_of(app_of(warm_ctx), warm_agent)
	check("a cold idle card has neither the edge nor its class", Fake.by_key(cold_card, "cache") == nil
		and not Fake.has_class(cold_card, "has-cache"))

	-- A snoozed card: its full needs-you card at the top of the warm tier, its
	-- header with the reason pill and wake (0.79.0).
	local snoozed = ctx_of()
	local agent = by_pane(snoozed.list, 109)
	agent.snoozed, agent.dismissed, agent.reason = true, true, { kind = "asks", source = "classifier" }
	local s_root = app_of(snoozed)
	local s_body = Fake.path(s_root, "main.app.body.lanes.b.idle.body.inner") :: Fake.Node
	check("a snoozed card heads the warm tier", s_body.c[1].p.key == "a109")
	local s_card = s_body.c[1]
	check("a snoozed card is its needs-you card: no tier tag, no wake and no snooze icon (wake is in its menu)", Fake.has_class(s_card, "is-needs") and Fake.has_class(s_card, "is-snoozed") and tag(s_card) == nil and Fake.by_key(s_card, "wake") == nil and Fake.by_key(s_card, "snooze") == nil)
	check("a closed snoozed card has no wake row", Fake.by_key(s_card, "wake") == nil)
	-- Open, with 8 minutes of cache: its wake row offers only the times ahead.
	local open = ctx_of({ open = 109, cursor = { idle = 109 } })
	local o_agent = by_pane(open.list, 109)
	o_agent.snoozed, o_agent.dismissed, o_agent.reason = true, true, { kind = "asks", source = "classifier" }
	o_agent.cache = { tone = "warm", deadline = open.now + 8 * 60, ttl = 3600 }
	local o_card = Fake.path(app_of(open), "main.app.body.lanes.b.idle.body.inner.a109") :: Fake.Node
	local row = Fake.by_key(o_card, "wake") :: Fake.Node
	check("an open snoozed card's wake row offers the times still ahead, its own on", row ~= nil and Fake.by_key(row, "n2") ~= nil and Fake.has_class(Fake.by_key(row, "n5") :: Fake.Node, "is-on") and Fake.by_key(row, "n10") == nil and Fake.by_key(row, "n15") == nil)
	check("a wake time is a tap that sets the card's own", Fake.act(Fake.by_key(row, "n2")) == "snooze-alert=109:2")
	local Snooze = require("../lib/snooze")
	check("a snoozed card with its wake time ahead does not wake", #Snooze.to_wake(open, {}) == 0)
	o_agent.cache = { tone = "cold", deadline = open.now - 60, ttl = 3600 }
	local woke = Snooze.to_wake(open, {})
	check("a snoozed card whose cache went cold wakes (a snooze shows only warm cards)", #woke == 1 and woke[1] == 109)
	o_agent.snoozed = nil
	check("a cold card marked done stays (the setting at stay)", #Snooze.to_wake(open, {}) == 0)
	-- The normal wake: the cache reaches the card's wake time, once per spell.
	o_agent.cache = { tone = "warm", deadline = open.now + 4 * 60, ttl = 3600 }
	o_agent.snoozed = true
	local due_now = Snooze.to_wake(open, {})
	check("a snoozed card whose cache reaches the setting's wake time wakes", #due_now == 1 and due_now[1] == 109)
	check("a spell wakes once: the same since in woken keeps it", #Snooze.to_wake(open, { [109] = o_agent.since }) == 0)
	check("a later spell (another since) wakes again", #Snooze.to_wake(open, { [109] = o_agent.since - 1 }) == 1)
	o_agent.snooze_alert = "2"
	check("a card's own wake time beats the setting: 4 minutes left, wake at 2", #Snooze.to_wake(open, {}) == 0)
	o_agent.snooze_alert = "10"
	o_agent.cache = { tone = "warm", deadline = open.now + 8 * 60, ttl = 3600 }
	check("and the other way: 8 minutes left, wake at 10", #Snooze.to_wake(open, {}) == 1)
	o_agent.snooze_alert = nil
	o_agent.cache = { tone = "warm", deadline = open.now + 4 * 60, ttl = 3600 }
	o_agent.snoozed = nil
	check("a done card does not wake at its wake time (the setting at stay)", #Snooze.to_wake(open, {}) == 0)
	open.settings.snooze_return = "back"
	local back_woke = Snooze.to_wake(open, {})
	check("a done card wakes at its wake time with the setting at back", #back_woke == 1 and back_woke[1] == 109)
	check("and once per spell", #Snooze.to_wake(open, { [109] = o_agent.since }) == 0)
	-- Only a card dismissed before its wake time comes back (0.378.3): with
	-- 4 minutes left and the wake at 5, that time was a minute ago.
	o_agent.dismissed_at = open.now - 2 * 60
	check("a done card dismissed before its wake time comes back", #Snooze.to_wake(open, {}) == 1)
	o_agent.dismissed_at = open.now - 60
	check("one dismissed at its wake time stays done", #Snooze.to_wake(open, {}) == 0)
	o_agent.dismissed_at = open.now
	check("one dismissed after it, as again after it came back, stays done", #Snooze.to_wake(open, {}) == 0)
	o_agent.snoozed = true
	check("a snooze made after that time still wakes", #Snooze.to_wake(open, {}) == 1)
	o_agent.snoozed = nil
	-- Judged by the setting at the dismissal: a later change of the setting
	-- moves the return, not the verdict.
	o_agent.dismissed_alert = "2"
	check("a card dismissed before its wake time at 2 minutes comes back once the setting is 5", #Snooze.to_wake(open, {}) == 1)
	o_agent.dismissed_at, o_agent.dismissed_alert = open.now - 2 * 60, "10"
	check("one dismissed after its wake time at 10 minutes stays done at 5", #Snooze.to_wake(open, {}) == 0)
	o_agent.dismissed_at, o_agent.dismissed_alert = nil, nil
	open.settings.snooze_return = nil
	o_agent.snoozed = true
	o_agent.cache = { tone = "warm", deadline = open.now + 8 * 60, ttl = 3600 }
	local function after_main(card: Fake.Node): boolean
		for i, child in card.c do
			if child.p.key == "main" then
				return card.c[i + 1] ~= nil and card.c[i + 1].p.key == "wake"
			end
		end
		return false
	end
	check("the wake row sits right under the header", after_main(o_card))
	check("with the cache line at the top edge, the wake row still sits under the header", o_card.c[1].p.key ~= "wake")
	o_agent.snooze_alert = "2"
	local own = Fake.by_key(Fake.path(app_of(open), "main.app.body.lanes.b.idle.body.inner.a109") :: Fake.Node, "wake") :: Fake.Node
	check("a card's own wake time is on, the setting's keeps its dot", Fake.has_class(Fake.by_key(own, "n2") :: Fake.Node, "is-on") and Fake.has_class(Fake.by_key(own, "n5") :: Fake.Node, "is-default"))
end

-- The card (the projects view draws the open one in place of a line).
do
	local ctx = ctx_of({ open = 101, cursor = { needs = 101 }, detail = { pane = 101, text = LONG, cut = false, unavailable = false, pending = false } })
	local Card = require("../lib/v_card")
	local full = Card.render(ctx, by_pane(ctx.list, 101))
	check("the full form of the same card is open", Fake.has_class(full, "is-open"))
end

-- An agent Tern no longer draws (its pane looks blank): its needs-you card says
-- `not drawn`, and the open card offers the restart where the reply area would
-- be, also when Tern says it waits for input.
do
	local function lost(over)
		local ctx = ctx_of(over)
		for _, pane in { 101, 102 } do
			local agent = by_pane(ctx.list, pane)
			agent.undrawn = true
			agent.reason = { kind = "undrawn", source = "signal" }
			agent.omp = { version = "0.70.0", latest = "0.70.0", outdated = false }
		end
		return ctx
	end
	local closed = lost()
	local closed_card = card_of(app_of(closed), by_pane(closed.list, 101))
	local chip = badge_of(closed_card)
	check("an undrawn card's reason is an eye-off badge, `not drawn` in its tooltip", chip ~= nil and Fake.find(chip, function(n) return n.k == "icon" and n.p.name == "eye-off" end) ~= nil and string.find(chip.p.title, "not drawn", 1, true) ~= nil, chip and chip.p.title)
	check("a closed undrawn card has no restart yet", Fake.by_key(closed_card, "undrawn") == nil)
	local open = lost({ open = 101 })
	local root = app_of(open)
	local card = card_of(root, by_pane(open.list, 101))
	local sphere = Fake.by_key(card, "undrawn")
	local restart = if sphere ~= nil then Fake.by_key(sphere, "restart") else nil
	-- An agent on another host: why its card shows less, or something older.
	-- Tern names an omp a shell line started by the line's first word.
	local function away(state)
		local ctx = lost({ open = 101 })
		local agent = by_pane(ctx.list, 101)
		agent.undrawn, agent.reason, agent.program = nil, { kind = "done", source = "rules" }, "clear;"
		agent.remote = { host = "ser%dver", state = state }
		return Fake.by_key(card_of(app_of(ctx), agent), "remote")
	end
	for state, words in { offline = "ser%dver is offline", silent = "does not answer", missing = "Install Simul on ser%dver", old = "Update Simul", nofeed = "Restart omp", mute = "Install or update it there", here = "Update Tern on this computer", clock = "clock on ser%dver" } do
		local note = away(state)
		check("a card of another host says why: " .. state, note ~= nil and string.find(text_of(note), words, 1, true) ~= nil)
	end
	check("and nothing while its feed comes", away("ready") == nil)
	check("the open undrawn card says why its pane looks blank", sphere ~= nil and string.find(text_of(sphere), "Tern stopped drawing this agent", 1, true) ~= nil)
	local cut_off = by_pane(open.list, 101)
	cut_off.state, cut_off.markdown = "working", "**Half** done"
	open.detail = { pane = 101, cut = false, unavailable = false, pending = false }
	check("its message is styled mid-turn too, when there is no whole message to read",
		Fake.find(card_of(app_of(open), cut_off), function(n) return n.k == "md" and n.p.text == "**Half** done" end) ~= nil)
	check("its restart names that agent", restart ~= nil and Fake.act(restart) == "restart=101")
	check("it has no reply field and no quick replies", Fake.path(root, C.path_editor("needs", 101)) == nil and Fake.by_key(card, "reply") == nil and Fake.by_key(card, "quick") == nil)
	do
		local RC = require("../lib/rewind_card")
		RC.undos[101] = { at = NOW, nonce = "n1" }
		check("it still offers Undo of a rewind from the card", has_act(card_of(app_of(open), by_pane(open.list, 101)), "rwp-undo=101"))
		RC.undos[101] = nil
		local asked = ctx_of({ open = 102 })
		RC.undos[102] = { at = NOW, cause = "Not undone: the session moved on", cause_at = NOW }
		local asked_card = card_of(app_of(asked), by_pane(asked.list, 102))
		check("a card whose dialog waits says why an Undo failed", Fake.by_key(asked_card, "reply") == nil
			and string.find(text_of(asked_card), "Not undone: the session moved on", 1, true) ~= nil and has_act(asked_card, "rwp-undo-drop=102"))
		RC.undos[102] = nil
	end
	local waiting = lost({ open = 102 })
	local waiting_card = card_of(app_of(waiting), by_pane(waiting.list, 102))
	check("an undrawn card that waits never says `answer in its pane`", string.find(text_of(waiting_card), "Answer in its pane", 1, true) == nil and Fake.by_key(waiting_card, "undrawn") ~= nil)
end

-- A failed turn's open card says why (user, 2026-12-10: "this session
-- stopped with an error, but the card doesnt show the error text"): omp's
-- words, or that they are not available when only Tern's signal says it
-- failed. An
-- interrupted turn shows only its own note.
do
	local function open_card(edit)
		local ctx = ctx_of({ open = 101, cursor = { needs = 101 } })
		local agent = by_pane(ctx.list, 101)
		edit(agent)
		return card_of(app_of(ctx), agent)
	end
	local card = open_card(function(a)
		a.reason = { kind = "failed", source = "signal" }
		a.failed, a.failure = NOW - 120, "Refusal (cyber): Cyber safeguards flagged this message."
	end)
	local note = Fake.by_key(card, "failed")
	local words = if note ~= nil then text_of(note) else ""
	check("a failed turn's open card says when and why", string.find(words, "Failed · 2m ago", 1, true) ~= nil
		and string.find(words, "Refusal (cyber): Cyber safeguards flagged this message.", 1, true) ~= nil, words)
	check("the failed x-circle leads it, still after the moment it failed", note ~= nil
		and Fake.find(note, function(n) return n.k == "icon" and n.p.name == "x-circle" end) ~= nil
		and Fake.find(note, function(n) return Fake.has_class(n, "is-shake") end) == nil)
	local fresh = Fake.by_key(open_card(function(a) a.failed = NOW end), "failed")
	check("a failure that just happened shakes its glyph once", fresh ~= nil and Fake.find(fresh, function(n) return Fake.has_class(n, "is-shake") end) ~= nil)
	local signal = Fake.by_key(open_card(function(a)
		a.reason = { kind = "failed", source = "signal" }
		a.since = NOW - 180
	end), "failed")
	local said = if signal ~= nil then text_of(signal) else ""
	check("Tern's failed signal with no words to quote still says it failed", string.find(said, "Failed · 3m ago", 1, true) ~= nil
		and string.find(said, "The reason is not available here", 1, true) ~= nil, said)
	check("an interrupted turn shows no failure", Fake.by_key(open_card(function(a)
		a.failed, a.interrupted = NOW - 60, NOW - 60
	end), "failed") == nil)
	check("a turn that did not fail shows none", Fake.by_key(open_card(function() end), "failed") == nil)
end

-- What a restart cut off (lib/cut_off.luau): the open card's row with its
-- wake, and the lane's row once there is more than one, crew or not.
do
	local function cut(panes)
		local ctx = ctx_of({ open = 101, cursor = { needs = 101 } })
		for pane, what in panes do
			local agent = by_pane(ctx.list, pane)
			agent.sleep, agent.cut_off = "asleep", what
			agent.reason = { kind = "cut_off", source = "signal" }
		end
		local root = app_of(ctx)
		return Fake.by_key(card_of(root, by_pane(ctx.list, 101)), "cut"), Fake.by_key(root, "cut-all"), ctx
	end
	local row, all = cut({ [101] = { at = NOW - 720, turn = true, subs = 3 } })
	local stopped = ctx_of({ open = 101, cursor = { needs = 101 } })
	by_pane(stopped.list, 101).interrupted = NOW - 180
	local note = Fake.by_key(card_of(app_of(stopped), by_pane(stopped.list, 101)), "interrupted")
	check("a turn that you stopped says so in other words", note ~= nil and text_of(note) == "Stopped · 3m ago", if note ~= nil then text_of(note) else "no note")
	check("a card that a restart cut off says when, with its wake", row ~= nil and string.find(text_of(row), "Interrupted by a restart · 12m ago", 1, true) ~= nil
		and Fake.act(Fake.by_key(row, "continue")) == "cut-continue=101", if row ~= nil then text_of(row) else "no row")
	check("one alone has no row over the lane", all == nil)
	row, all = cut({ [101] = { at = NOW - 60, turn = false, subs = 2 }, [102] = { at = NOW - 60, turn = true, subs = 0 } })
	check("a turn that had ended names the subagents instead", string.find(text_of(row), "2 subagents interrupted by a restart", 1, true) ~= nil, text_of(row))
	check("two have the lane's row", all ~= nil and string.find(text_of(all), "A restart interrupted 2 agents", 1, true) ~= nil
		and Fake.act(Fake.by_key(all, "all")) == "cut-all")
	check("an agent that is whole has neither", (cut({})) == nil)
end

-- An agent of another Tern window (`all_windows`) has a window tag in its
-- header; one of this window has none.
do
	local ctx = ctx_of({ open = 101 })
	local remote = by_pane(ctx.list, 102)
	remote.window = "2"
	local main = by_pane(ctx.list, 103)
	main.window = "main"
	local root = app_of(ctx)
	local tag = Fake.by_key(card_of(root, remote), "window")
	check("a card of another window's agent has a tag that names the window", tag ~= nil and text_of(tag) == "w2")
	check("the main window's tag reads `main`", Fake.by_key(card_of(root, main), "window") ~= nil and text_of(Fake.by_key(card_of(root, main), "window")) == "main")
	check("a card of this window's agent has no tag", Fake.by_key(card_of(root, by_pane(ctx.list, 101)), "window") == nil)
	-- An idle agent's row and a parked one's carry it too.
	local idle_row, parked_row
	for _, agent in ctx.list.agents do
		if agent.lane == "idle" and agent.state ~= "parked" and idle_row == nil then
			idle_row = agent
		elseif agent.state == "parked" and parked_row == nil then
			parked_row = agent
		end
	end
	if idle_row ~= nil and parked_row ~= nil then
		idle_row.window, parked_row.window = "3", "3"
		local again = app_of(ctx)
		check("an idle row and a parked row carry the window tag", Fake.by_key(card_of(again, idle_row), "window") ~= nil and Fake.by_key(card_of(again, parked_row), "window") ~= nil)
	else
		check("the sample has an idle and a parked agent", false)
	end
end

-- Every card's main area is its header (head=<pane>: a tap on the open one
-- closes it); a parked agent's row has no open form and keeps
-- card=<pane> (a tap on the open one jumps).
do
	local ctx = ctx_of()
	local root = app_of(ctx)
	local all_ok, detail = true, ""
	for _, agent in ctx.list.agents do
		local main = Fake.by_key(card_of(root, agent), "main")
		local want = (if agent.state == "parked" then "card=" else "head=") .. agent.pane
		if main == nil or Fake.act(main) ~= want then
			all_ok, detail = false, detail .. " " .. agent.pane
		end
	end
	check("every card's main area acts head=<pane>, a parked row's card=<pane>", all_ok, detail)
	local cursor = ctx_of({ lane = "working", cursor = { needs = 104, working = 106, idle = 109 } })
	local cursor_root = app_of(cursor)
	local marked, remembered = {}, {}
	for _, agent in cursor.list.agents do
		local card = card_of(cursor_root, agent)
		if Fake.has_class(card, "is-cursor") then
			table.insert(marked, agent.pane)
		end
		if Fake.has_class(card, "is-remembered") then
			table.insert(remembered, agent.pane)
		end
		if Fake.has_class(card, "is-cursor") and Fake.has_class(card, "is-remembered") then
			table.insert(marked, -agent.pane)
		end
	end
	table.sort(remembered)
	check("only the active lane shows the cursor outline", table.concat(marked, ",") == "106", table.concat(marked, ","))
	check("the other lanes' remembered cards are marked is-remembered only", table.concat(remembered, ",") == "104,109", table.concat(remembered, ","))
	local moved = ctx_of({ lane = "idle", cursor = { needs = 104, working = 106, idle = 109 } })
	check("moving to another lane moves the outline", Fake.has_class(card_of(app_of(moved), by_pane(moved.list, 109)), "is-cursor") and not Fake.has_class(card_of(app_of(moved), by_pane(moved.list, 104)), "is-cursor"))
end

-- The carousel (lib/carousel.luau): every card of the open card's lane names
-- its signed distance from it, the level capped at 3; the other lanes carry
-- no carousel class. The desktop preference affects entire lanes.
do
	local Carousel = require("../lib/carousel")
	local function drawn(open: number?, mode: string?)
		local settings = table.clone(SETTINGS)
		settings.other_lanes = mode
		local ctx = ctx_of({ open = open, settings = settings })
		Carousel.decorate(Carousel.new(), ctx, NOW)
		return ctx, app_of(ctx)
	end
	local function classes_of(open: number, lane: string): string
		local ctx, root = drawn(open)
		local marked = {}
		for _, agent in Model.lane(ctx.list, lane :: any) do
			local card = card_of(root, agent)
			local parts = {}
			for _, class in { "cs", "cs-n0", "cs-n1", "cs-n2", "cs-n3", "cs-above", "cs-below" } do
				if Fake.has_class(card, class) then
					table.insert(parts, class)
				end
			end
			table.insert(marked, agent.pane .. ":" .. table.concat(parts, "+"))
		end
		return table.concat(marked, " ")
	end
	local list = ctx_of().list
	local needs, working = Model.lane(list, "needs"), Model.lane(list, "working")
	local expect = string.format(
		"%d:cs+cs-n2+cs-above %d:cs+cs-n1+cs-above %d:cs+cs-n0 %d:cs+cs-n1+cs-below",
		needs[1].pane, needs[2].pane, needs[3].pane, needs[4].pane
	)
	check("carousel: each card of the open card's lane names its distance and side", classes_of(needs[3].pane, "needs") == expect, classes_of(needs[3].pane, "needs"))
	check("carousel: the level stops at 3", string.find(classes_of(needs[4].pane, "needs"), needs[1].pane .. ":cs+cs-n3+cs-above", 1, true) ~= nil, classes_of(needs[4].pane, "needs"))
	local others = classes_of(needs[3].pane, "working")
	check("carousel: another lane's cards carry no carousel class", others == string.format("%d: %d: %d:", working[1].pane, working[2].pane, working[3].pane), others)
	for _, mode in { "normal", "dim", "compact" } do
		local _, root = drawn(needs[3].pane, mode)
		local _, closed = drawn(nil, mode)
		for _, path in { "a.needs", "a.working", "b.idle" } do
			local lane = Fake.path(root, "main.app.body.lanes." .. path)
			local overview = Fake.path(closed, "main.app.body.lanes." .. path)
			check(mode .. " affects only lanes beside the open card: " .. path,
				Fake.has_class(lane, "is-dim") == (mode == "dim" and path ~= "a.needs")
					and Fake.has_class(lane, "is-compact") == (mode == "compact" and path ~= "a.needs"))
			check(mode .. " restores the overview on collapse: " .. path,
				not Fake.has_class(overview, "is-dim") and not Fake.has_class(overview, "is-compact")
					and #Fake.by_class(overview, "cs") == 0)
		end
	end
	-- The open card's place: the lane header says `3 of 4`; the lane toggle
	-- says the count only (`4`; the rail shows the place); the other lanes
	-- say nothing.
	local pctx, proot = drawn(needs[3].pane)
	local head_text = Fake.text(Fake.path(proot, "main.app.body.lanes.a.needs.head"))
	local toggle_text = Fake.text(Fake.path(proot, "main.app.row.lane.needs"))
	check("carousel: the lane header says the open card's place", string.find(head_text, "3 of 4", 1, true) ~= nil, head_text)
	check("carousel: the lane toggle says the count, not the place", string.find(toggle_text, "4", 1, true) ~= nil and string.find(toggle_text, "/", 1, true) == nil, toggle_text)
	check("carousel: the other lanes say no place", string.find(Fake.text(Fake.path(proot, "main.app.body.lanes.a.working.head")), " of ", 1, true) == nil and string.find(Fake.text(Fake.path(proot, "main.app.row.lane.working")), "/", 1, true) == nil)
	check("carousel: the view holds the open card's lane and place", pctx.carousel.lane == "needs" and pctx.carousel.at == 3)
	-- An idle agent in the working lane keeps its own last message.
	local tail = by_pane(list, 107)
	local _, troot = drawn(107)
	local fill_box = Fake.by_class(card_of(troot, tail), "ar-fill")[1]
	local fill_text = if fill_box ~= nil then Fake.text(fill_box) else ""
	check("rich carousel: then the end of its last message", string.find(fill_text, "Its last message", 1, true) ~= nil and string.find(fill_text, tail.text, 1, true) ~= nil, fill_text)
	check("rich carousel: the fill is the card's text box, a tap jumps", fill_box ~= nil and Fake.act(fill_box) == "card=107" and Fake.has_class(fill_box, "ar-card-body"))
	local _, closed_root = drawn(needs[1].pane)
	check("rich carousel: a closed tail has no fill", #Fake.by_class(card_of(closed_root, tail), "ar-fill") == 0)
	local working_root = select(2, drawn(105))
	check("rich carousel: a working card that is busy has no fill", #Fake.by_class(card_of(working_root, by_pane(list, 105)), "ar-fill") == 0)
	-- The open card names the lane edge it stands on (it then keeps the
	-- missing neighbour's room empty, carousel.css); a card that is not open
	-- carries neither, whatever its place.
	local function edges_of(open: number): string
		local ctx = ctx_of({ open = open })
		local root = app_of(ctx)
		local marked = {}
		for _, agent in ctx.list.agents do
			local card = card_of(root, agent)
			if Fake.has_class(card, "is-first") then
				table.insert(marked, "first " .. agent.pane)
			end
			if Fake.has_class(card, "is-last") then
				table.insert(marked, "last " .. agent.pane)
			end
		end
		return table.concat(marked, ",")
	end
	check("the open first card of a lane is marked first", edges_of(needs[1].pane) == "first " .. needs[1].pane, edges_of(needs[1].pane))
	check("the open last card of a lane is marked last", edges_of(needs[#needs].pane) == "last " .. needs[#needs].pane, edges_of(needs[#needs].pane))
	check("an open card between two others is marked neither", #needs >= 3 and edges_of(needs[2].pane) == "", edges_of(needs[2].pane))
end

-- Zero counts are muted; amber is for needs you only.
do
	local calm = ctx_of()
	local keep = {}
	for _, agent in calm.list.agents do
		if agent.lane ~= "needs" then
			table.insert(keep, agent)
		end
	end
	calm.list.agents = keep
	calm.list.facts.counts = { needs = 0, working = 3, idle = 3 }
	local root = app_of(calm)
	check("a zero count in a header is muted", Fake.has_class(Fake.path(root, "main.app.body.lanes.a.needs.head"), "is-zero") and not Fake.has_class(Fake.path(root, "main.app.body.lanes.a.needs.head"), "is-hot"))
	check("a zero count on the lane toggle is muted", Fake.has_class(Fake.path(root, "main.app.row.lane.needs"), "is-zero") and not Fake.has_class(Fake.path(root, "main.app.row.lane.needs"), "is-hot"))

	-- The one row's lane toggle (0.84.0): the lane shown, lit, and the lane a
	-- tap goes to.
	local busy = app_of(ctx_of())
	local toggle = Fake.path(busy, "main.app.row.lane")
	check("the toggle's needs half is hot while an agent needs you", Fake.has_class(Fake.by_key(toggle, "needs"), "is-hot"))
	check("the toggle lights the lane shown, and only it", Fake.has_class(Fake.by_key(toggle, "needs"), "is-on") and #Fake.by_class(toggle, "is-on") == 1)
	check("from needs a tap shows working", Fake.act(toggle) == "lane=working")
	check("from working a tap shows needs", Fake.act(Fake.path(app_of(ctx_of({ lane = "working" })), "main.app.row.lane")) == "lane=needs")
	local from_idle = Fake.path(app_of(ctx_of({ lane = "idle" })), "main.app.row.lane")
	check("from idle the toggle shows idle and needs, and a tap shows needs", Fake.by_key(from_idle, "idle") ~= nil and Fake.by_key(from_idle, "needs") ~= nil and Fake.by_key(from_idle, "working") == nil and Fake.act(from_idle) == "lane=needs")
	local in_projects = Fake.path(app_of(ctx_of({ view = "projects" })), "main.app.row.lane")
	check("in the projects view the toggle lights no lane and goes back to the agents", #Fake.by_class(in_projects, "is-on") == 0 and Fake.act(in_projects) == "view-agents")

	local all_clear = ctx_of({ list = calm.list })
	local clear_root = app_of(all_clear)
	check("with nobody waiting the root is all clear", string.find(Fake.by_key(clear_root, "app").p.class, "is-all-clear", 1, true) ~= nil)
	local clear = Fake.path(clear_root, "main.app.body.lanes.a.needs.body.inner.empty")
	check("the all-clear panel says nothing waits on you", clear ~= nil and clear.p.title == "All clear")
	check("a narrow screen's all-clear panel opens Idle, and a wide one's says nothing more", clear.c ~= nil and #clear.c == 1 and Fake.act(clear.c[1]) == "lane=idle"
		and Fake.has_class(clear.c[1], "is-hist-narrow") and Fake.text(clear.c[1]) == "3 idle")
	local nobody = table.clone(calm.list)
	nobody.agents, nobody.crews, nobody.background = {}, nil, nil
	nobody.facts = table.clone(nobody.facts)
	nobody.facts.counts = { needs = 0, working = 0, idle = 0 }
	local first = Fake.path(app_of(ctx_of({ list = nobody })), "main.app.body.lanes.inner.empty")
	check("with no agent and nothing closed the view offers the first one", first ~= nil and first.p.title == "No agents running" and first.c ~= nil and Fake.act(first.c[1]) == "sheet-new")
	local before = ctx_of({ list = nobody })
	before.recent_closed = { rows = { { id = 1, file = "/s/1", title = "Old", cwd = "/w", at = before.now - 60 } }, open = false, all = false, new = false }
	first = Fake.path(app_of(before), "main.app.body.lanes.a.needs.body.inner.empty")
	check("beside closed sessions Needs you says so, and offers both ways on", first ~= nil and first.p.title == "No agents running" and #first.c == 2
		and Fake.act(first.c[1]) == "sheet-new" and Fake.act(first.c[2]) == "rc-show")
	check("the all-clear needs lane holds only its panel and backdrop", #Fake.path(clear_root, "main.app.body.lanes.a.needs.body.inner").c == 2 and Fake.has_class(Fake.path(clear_root, "main.app.body.lanes.a.needs"), "is-empty"))
	check("a busy roster has no all-clear panel and is not all clear", Fake.path(busy, "main.app.body.lanes.a.needs.body.inner.empty") == nil and string.find(Fake.by_key(busy, "app").p.class, "is-all-clear", 1, true) == nil)
end

-- An empty working or idle lane is gone, so the column layouts give
-- its width to the others; needs you never goes, and a filter keeps every lane.
do
	local function only(lanes: { [string]: boolean })
		local ctx = ctx_of()
		local keep = {}
		for _, agent in ctx.list.agents do
			if lanes[agent.lane] then
				agent.context = 0.1
				table.insert(keep, agent)
			end
		end
		ctx.list.agents = keep
		ctx.list.background = nil
		ctx.list.facts.outdated = 0
		return ctx
	end
	local function gone(root, path: string): boolean
		return Fake.has_class(Fake.path(root, "main.app.body.lanes." .. path), "is-gone")
	end
	local front = only({ needs = true, working = true })
	local root = app_of(front)
	check("an empty idle lane is gone", gone(root, "b.idle"))
	check("the idle stack is gone with its lane", gone(root, "b"))
	check("lanes with cards stay", not gone(root, "a.needs") and not gone(root, "a.working") and not gone(root, "a"))
	local function shown(r): string?
		return string.match(Fake.path(r, "main.app.body.lanes").p.class, "n%-(%d)")
	end
	check("the lanes count the lanes they show", shown(root) == "2" and shown(app_of(ctx_of())) == "3", tostring(shown(root)))


	local idle = only({ idle = true })
	root = app_of(idle)
	check("the all-clear needs lane stays", not gone(root, "a.needs") and gone(root, "a.working"))
	check("a stack that shows only the all-clear panel is marked clear", Fake.has_class(Fake.path(root, "main.app.body.lanes.a"), "is-clear"))
	check("a busy stack is not marked clear", not Fake.has_class(Fake.path(app_of(ctx_of()), "main.app.body.lanes.a"), "is-clear"))

	local filtered = only({ needs = true })
	filtered.matched_projects = {}
	root = app_of(filtered)
	check("a filter keeps every lane", not gone(root, "a.working") and not gone(root, "b.idle") and not gone(root, "b"))

	local reading = only({ needs = true, working = true, idle = true })
	reading.ui.settings_cols, reading.ui.settings_rows = 150, 60
	reading.ui.open = 102
	app_of(reading)
	for _, agent in reading.list.agents do
		if agent.lane == "working" then agent.lane = "needs" end
	end
	root = app_of(reading)
	check("a working lane emptied while reading retains its column", not gone(root, "a.working") and shown(root) == "3")
	reading.ui.open = 103
	check("moving between open cards keeps the empty column", not gone(app_of(reading), "a.working"))
	reading.leaving = { [102] = true }
	check("dismissal or close recovers space with a successor open", gone(app_of(reading), "a.working") and reading.ui.open == 103)
	reading.leaving = nil
	check("the successor does not restore a recovered empty column", gone(app_of(reading), "a.working"))
	for _, agent in reading.list.agents do
		if agent.lane == "idle" then agent.lane = "working" end
	end
	app_of(reading)
	for _, agent in reading.list.agents do
		if agent.lane == "working" then agent.lane = "idle" end
	end
	Lanes.release(reading.ui)
	check("an accepted dismissal without a leave animation releases space", gone(app_of(reading), "a.working") and reading.ui.open == 103)
	reading.ui.open = nil
	check("closing the card releases the empty column", gone(app_of(reading), "a.working"))
	reading.ui.settings_cols = 180
	check("a generous desktop keeps an empty working column without an open card", not gone(app_of(reading), "a.working"))
	reading.ui.settings_cols = 150
	check("a smaller desktop recovers the empty working column", gone(app_of(reading), "a.working"))
	reading.ui.open = 102
	for _, agent in reading.list.agents do
		if agent.lane == "idle" then agent.lane = "working" end
	end
	app_of(reading)
	reading.ui.view = "projects"
	Lanes.prepare(reading)
	reading.ui.view = "agents"
	for _, agent in reading.list.agents do agent.lane = "needs" end
	check("leaving agents releases the reading hold", gone(app_of(reading), "a.working"))
	reading.ui.settings_cols, reading.ui.settings_rows = 48, 50
	check("phone layout does not keep empty working lanes", gone(app_of(reading), "a.working"))

	-- The hold never keeps an all-clear needs lane narrow once a card arrives.
	local arrive = only({ working = true, idle = true })
	arrive.ui.settings_cols, arrive.ui.settings_rows = 150, 60
	arrive.list.facts.counts.needs = 0
	arrive.ui.open = arrive.list.agents[1].pane
	local function all_clear(ctx): boolean
		local class = Fake.by_key(app_of(ctx), "app").p.class
		return string.find(Lanes.root_class(ctx, class), "is-all-clear", 1, true) ~= nil
	end
	check("a card open while all clear keeps the narrow needs lane", all_clear(arrive))
	local comer = arrive.list.agents[#arrive.list.agents]
	comer.lane = "needs"
	arrive.list.facts.counts.needs = 1
	check("a needs-you arrival under the hold widens the lane", not all_clear(arrive))
	arrive.ui.open = comer.pane
	check("opening the arrival keeps the lane wide", not all_clear(arrive))
	comer.lane = "idle"
	arrive.list.facts.counts.needs = 0
	check("a needs lane that empties again while reading keeps its width", not all_clear(arrive))
end

-- The bar is the one row (0.93.0): on the Mac its view tabs, find, layers,
-- ＋ and settings; no brand, counts pills, sync status or keys button.
do
	local Row = require("../lib/v_row")
	local ctx = ctx_of()
	local top = Row.render(ctx)
	check("the bar has no brand, count pills, sync status or keys button",
		Fake.by_key(top, "brand") == nil and Fake.by_key(top, "counts") == nil and Fake.by_key(top, "sync") == nil and Fake.by_key(top, "keys") == nil
			and Fake.by_key(top, "retry") == nil and #Fake.by_class(top, "ar-count") == 0)
	local texts = string.lower(text_of(top))
	check("the bar says no plugin name and no sync words", string.find(texts, "simul", 1, true) == nil and string.find(texts, "radar", 1, true) == nil and string.find(texts, "synced", 1, true) == nil
		and string.find(texts, "refresh", 1, true) == nil)
	local tabs = Fake.by_key(top, "tabs")
	local agents, projects = Fake.by_key(tabs, "agents"), Fake.by_key(tabs, "projects")
	check("the view tabs show the key caps 1 and 2 and their counts", Fake.find(agents, function(n)
		return n.k == "kbd"
	end).p.keys[1] == "1" and Fake.find(projects, function(n)
		return n.k == "kbd"
	end).p.keys[1] == "2" and Fake.by_key(agents, "n").p.text == "10" and Fake.by_key(projects, "n").p.text == "5")
	check("the active view tab is marked", Fake.has_class(agents, "is-on") and not Fake.has_class(projects, "is-on"))
	local other = Row.render(ctx_of({ view = "projects" }))
	local layers = Fake.by_key(other, "layers")
	check("the row has no loose layers button: find's layers button opens the view menu in Projects, none in Agents", Fake.by_key(top, "layers") == nil
		and Fake.by_key(top, "layers-menu") == nil and layers ~= nil and Fake.by_key(layers :: Fake.Node, "Layers") == nil
		and Fake.act(Fake.by_key(other, "layers-menu") :: Fake.Node) == "layers=menu")
	check("the layers are in the view menu, not in the row", Fake.by_key(other, "git") == nil and Fake.by_key(other, "forge") == nil)
	local pivot = Fake.by_key(other, "Pivot") :: Fake.Node
	check("Arena opens Kit from Projects even when the layer menu changes the grouping", Fake.act(pivot) == "view-kit"
		and Fake.has_class(Fake.by_key(pivot, "projects"), "is-on") and Fake.by_key(Fake.by_key(pivot, "projects") :: Fake.Node, "l").p.text == "Projects"
		and not Fake.has_class(Fake.by_key(pivot, "kit"), "is-on"))
	check("the active mark follows the view", Fake.has_class(Fake.by_key(Fake.by_key(other, "tabs"), "projects"), "is-on"))
	local cfg = Fake.by_key(top, "cfg")
	check("the settings button is last and named for screen readers", Fake.act(cfg) == "sheet-settings" and top.c[#top.c] == cfg and cfg.p.attrs["aria-label"] ~= nil)
	local loading = Row.render(ctx_of({ list = false }))
	check("before the first list the bar shows the same controls and no sync words", Fake.by_key(loading, "cfg") ~= nil and Fake.by_key(loading, "tabs") ~= nil
		and string.find(text_of(loading), "refreshing", 1, true) == nil)
end

-- The dock lists `?` keys: the bar has no keys icon.
do
	for _, ctx in { ctx_of(), ctx_of({ list = false }), ctx_of({ open = 102 }) } do
		local hints = Fake.by_key(Dock.render(ctx), "hints")
		local found = Fake.find(hints, function(n)
			return n.k == "kbd" and n.p.keys[1] == "?"
		end)
		local row = nil
		Fake.walk(hints, function(n)
			if n.p ~= nil and n.p.actions ~= nil and n.p.actions.click == "sheet-keys" then
				row = n
			end
		end)
		check("the dock lists ? keys as a button that opens the keys sheet", found ~= nil and row ~= nil and not Fake.has_class(row, "is-low"))
	end
end

-- The note and the lane tabs.
do
	local ctx = ctx_of()
	local note = Top.note(ctx)
	check("another window shows one line in the note", note ~= nil and note.p.key == "note" and #note.c == 1 and note.c[1].p.text == "Window 2: 1 needs you · open Simul there", note and text_of(note))
	ctx.list.facts.others = { { window = "2", needs = 1, working = 0, idle = 0, bar = true }, { window = "3", needs = 3, working = 0, idle = 0, bar = false } }
	local two = Top.note(ctx)
	check("every other window gets a line and the bar follower says so", #two.c == 3 and two.c[2].p.text == "The bar follows window 2" and two.c[3].p.text == "Window 3: 3 need you · open Simul there", text_of(two))
	-- A window with nothing that needs you has no line, and its bar follower
	-- line goes with it (a holder with an empty queue keeps the bar only while
	-- no window has a longer one).
	ctx.list.facts.others = { { window = "2", needs = 0, working = 0, idle = 1, bar = true }, { window = "3", needs = 0, working = 2, idle = 4, bar = false } }
	local clear = Top.note(ctx)
	check("windows with nothing that needs you give no note", clear == nil, clear and text_of(clear))
	ctx.list.facts.others = { { window = "2", needs = 0, working = 0, idle = 1, bar = true }, { window = "3", needs = 3, working = 0, idle = 0, bar = false } }
	local mixed = Top.note(ctx)
	check("only a window that needs you has a line, a clear one has none", mixed ~= nil and #mixed.c == 1 and mixed.c[1].p.text == "Window 3: 3 need you · open Simul there", mixed and text_of(mixed))
	ctx.list.facts.others = {}
	check("no other window, no note", Top.note(ctx) == nil)
	check("no list, no note", Top.note(ctx_of({ list = false })) == nil)

	local toggle = Fake.path(app_of(ctx_of({ lane = "idle" })), "main.app.row.lane")
	check("the toggle's lit half says its lane and its count", Fake.by_key(Fake.by_key(toggle, "idle"), "l").p.text == "Idle" and Fake.by_key(Fake.by_key(toggle, "idle"), "n").p.text == "3")
	check("the root carries the lane class the CSS chooses by", string.find(Fake.by_key(app_of(ctx_of({ lane = "idle" })), "app").p.class, "is-lane-idle", 1, true) ~= nil)
	-- A count that went up pops by its class, in the same node: a key that
	-- changes with the count left a stale number on the iPhone.
	local bumped = ctx_of({ lane = "idle" })
	bumped.bumped = { idle = true }
	local up = Fake.path(app_of(bumped), "main.app.row.lane")
	local n_up = Fake.by_key(Fake.by_key(up, "idle"), "n")
	check("a lane whose count went up pops its count node, same key, same text", n_up ~= nil and Fake.has_class(n_up, "is-up") and n_up.p.text == "3" and not Fake.has_class(Fake.by_key(Fake.by_key(up, "needs"), "n"), "is-up") and not Fake.has_class(Fake.by_key(Fake.by_key(toggle, "idle"), "n"), "is-up"))
	-- The next rise takes the other animation name, so it plays again even
	-- when the last `is-up` never left the node.
	local idle_one = table.clone(Model.lane(bumped.list, "idle")[1])
	idle_one.pane = 9901
	table.insert(bumped.list.agents, idle_one)
	local n_next = Fake.by_key(Fake.by_key(Fake.path(app_of(bumped), "main.app.row.lane"), "idle"), "n")
	check("a second rise pops again under the other name", n_next.p.text == "4" and Fake.has_class(n_next, "is-even") and not Fake.has_class(n_up, "is-even"))
end

-- What changed a moment ago plays once as its node appears: a card that came
-- into the needs-you lane, a card being dismissed, a send omp just took, a
-- side question just asked. Older ones are just there.
do
	local moved = ctx_of()
	moved.arrived, moved.leaving = { [101] = true }, { [102] = true }
	local root = app_of(moved)
	check("a card that came into the needs-you lane takes no accent light in the agents view (lib/arrival.luau marks it)", not Fake.has_class(card_of(root, by_pane(moved.list, 101)), "is-arrived"))
	local in_projects = ctx_of({ view = "projects" })
	in_projects.arrived = { [101] = true }
	local Card = require("../lib/v_card")
	check("the projects view keeps the accent light for it", Fake.has_class(Card.render(in_projects, by_pane(in_projects.list, 101)), "is-arrived")
		and not Fake.has_class(Card.render(in_projects, by_pane(in_projects.list, 102)), "is-arrived"))
	check("a card being dismissed is marked leaving", Fake.has_class(card_of(root, by_pane(moved.list, 102)), "is-leaving") and not Fake.has_class(card_of(root, by_pane(moved.list, 101)), "is-leaving"))
	check("nothing is marked without a change", not Fake.has_class(card_of(app_of(ctx_of()), by_pane(moved.list, 101)), "is-arrived"))

	local queued = ctx_of({ open = 105 })
	local agent = by_pane(queued.list, 105)
	local draft = Reply.draft(queued.ui, agent, NOW)
	draft.flights = {
		{ id = "900.g1.2", text = "an older one", mode = "steer", state = "queued", at = NOW - 60, pinned = NOW - 60 },
		{ id = "900.g1.3", text = "just taken", mode = "steer", state = "queued", at = NOW - 1, pinned = NOW - 1 },
	}
	local card = card_of(app_of(queued), agent)
	local fresh, old = Fake.by_key(card, "q900-g1-3"), Fake.by_key(card, "q900-g1-2")
	check("a pinned row is keyed by its send and only one omp just took drops in", fresh ~= nil and old ~= nil and Fake.has_class(fresh, "is-new") and not Fake.has_class(old, "is-new"))

	local asked = ctx_of({ open = 101 })
	asked.btw = { pane = 101, record = { id = "a", question = "who?", answer = "", status = "running", created = NOW - 2, updated = NOW - 2 } }
	local box = Fake.by_key(card_of(app_of(asked), by_pane(asked.list, 101)), "btw")
	check("a question just asked grows in and its answering breathes", box ~= nil and Fake.has_class(box, "is-new") and Fake.has_class(Fake.by_key(box, "state"), "is-running"))
	asked.btw.record.created = NOW - 120
	box = Fake.by_key(card_of(app_of(asked), by_pane(asked.list, 101)), "btw")
	check("an older question is just there", box ~= nil and not Fake.has_class(box, "is-new"))
end

-- C11: feedback is motion on a glyph, and it plays once. A failure's x-circle
-- shakes only while the failure is new, a started agent's card drops in only
-- while the roster marks it, a copy's check shows only on the row it came
-- from, and a side question writes with Tern's spinner, not a word.
do
	local function icon_named(root: any, name: string): any
		return Fake.find(root, function(n) return n.k == "icon" and n.p.name == name end)
	end
	local function failed_card(at: number?): any
		local c2 = ctx_of({ open = 101 })
		local d2 = Reply.draft(c2.ui, by_pane(c2.list, 101), NOW)
		d2.state, d2.detail, d2.failed_at = "not_sent", "not sent: the agent changed", at
		return mark_of(card_of(app_of(c2), by_pane(c2.list, 101)))
	end
	check("a new failure on the same mark is a new glyph node (its shake restarts)", Fake.by_class(failed_card(NOW - 1), "ar-fail")[1].p.key ~= Fake.by_class(failed_card(NOW - 2), "ar-fail")[1].p.key)
	local fresh_fail = failed_card(NOW - 1)
	check("a new failure shakes its x-circle once", icon_named(fresh_fail, "x-circle") ~= nil and #Fake.by_class(fresh_fail, "is-shake") == 1)
	check("an old failure (a reload, a later render) plays nothing", icon_named(failed_card(NOW - 60), "x-circle") ~= nil and #Fake.by_class(failed_card(NOW - 60), "is-shake") == 0 and #Fake.by_class(failed_card(nil), "is-shake") == 0)
	local c3 = ctx_of({ open = 101 })
	local d3 = Reply.draft(c3.ui, by_pane(c3.list, 101), NOW)
	d3.state, d3.detail, d3.failed_at = "unconfirmed", "delivery not confirmed", NOW
	local unsure = mark_of(card_of(app_of(c3), by_pane(c3.list, 101)))
	check("an unconfirmed delivery keeps its words and draws a warning, no failed glyph", unsure ~= nil and unsure.p.title == "Delivery not confirmed"
		and icon_named(unsure, "warn") ~= nil and icon_named(unsure, "x-circle") == nil)

	-- The queue: a clock leads a held send; a failed one leads with the x-circle.
	local c4 = ctx_of({ open = 101 })
	local d4 = Reply.draft(c4.ui, by_pane(c4.list, 101), NOW)
	d4.flights = {
		{ id = "f1", text = "one", mode = "steer", state = "queued", at = 1, pinned = NOW - 30 },
		{ id = "f2", text = "two", mode = "follow_up", state = "not_delivered", detail = "not delivered: no pane", at = 2, failed_at = NOW },
	}
	local queue = Fake.by_key(Fake.by_key(card_of(app_of(c4), by_pane(c4.list, 101)), "reply"), "queue")
	local held_row = Fake.find(queue, function(n) return n.p.key == "qf1" end)
	local lost_row = Fake.find(queue, function(n) return n.p.key == "qf2" end)
	check("a held send is led by a breathing clock and omp's word for its mode", held_row ~= nil and icon_named(held_row, "clock") ~= nil and #Fake.by_class(held_row, "ar-wait") == 1 and Fake.text(held_row) == "one steer")
	check("a send that did not go through is led by a shaking x-circle and keeps its cause", lost_row ~= nil and icon_named(lost_row, "x-circle") ~= nil and #Fake.by_class(lost_row, "is-shake") == 1 and string.find(Fake.text(lost_row), "Not delivered: no pane", 1, true) ~= nil)
	d4.recalling = "f1"
	queue = Fake.by_key(Fake.by_key(card_of(app_of(c4), by_pane(c4.list, 101)), "reply"), "queue")
	local pencil = Fake.find(queue, function(n) return n.k == "el" and n.p.title == "Taking it back" end)
	check("a send being taken back breathes its pencil, with no words", pencil ~= nil and Fake.has_class(pencil, "is-flying") and Fake.text(queue) == "one steer two Not delivered: no pane")
	check("a pending recall disables only its own pencil",
		Fake.act(pencil) == nil and pencil.p.attrs["aria-disabled"] == "true" and has_act(queue, "recall=101:f2") and has_act(queue, "unqueue=101:f2"))

	-- The stack over the field holds only the sends omp holds or lost; what the
	-- field says of its own text is a mark inside it, with its words in a note.
	d4.recalling = nil
	fill(d4, "try again")
	d4.state, d4.detail, d4.failed_at = "not_delivered", "not delivered: No API key found for groq.", NOW
	local shown = card_of(app_of(c4), by_pane(c4.list, 101))
	local reply = Fake.by_key(shown, "reply")
	queue = Fake.by_key(reply, "queue")
	local own, note = mark_of(shown), note_of(shown)
	check("a send that failed before omp held it says so on the field's mark and note, not as a queue row", queue ~= nil and #queue.c == 2
		and own ~= nil and Fake.has_class(own, "is-bad") and note ~= nil and string.find(Fake.text(note), "No API key found for groq.", 1, true) ~= nil)
	check("the held sends come first, then the field; the note hangs over the text, off the queue and the quick replies", reply.c[1] == queue and reply.c[2].p.key == "editor"
		and Fake.by_key(reply, "note") == nil)
	d4.state, d4.detail = "draft", nil
	Reply.arm(d4, "try again", "May have arrived: send again to confirm")
	shown = card_of(app_of(c4), by_pane(c4.list, 101))
	local armed = mark_of(shown)
	check("an armed gate says what the next send does, on a warning mark and in its note", armed ~= nil and Fake.has_class(armed, "is-warn")
		and armed.p.title == "May have arrived: send again to confirm" and Fake.text(note_of(shown)) == "May have arrived: send again to confirm"
		and #Fake.by_key(shown, "queue").c == 2)
	d4.state, d4.detail, d4.failed_at = "not_delivered", "not delivered: omp quit", NOW
	armed = mark_of(card_of(app_of(c4), by_pane(c4.list, 101)))
	check("the gate your last press armed shows before the send's failure", armed ~= nil and armed.p.title == "May have arrived: send again to confirm")
	Mark.tap(c4.ui, 101, string.match(Fake.act(armed), "^mark=101:(.+)$"), NOW * 1000)
	local after_tap = mark_of(card_of(app_of(c4), by_pane(c4.list, 101)))
	check("and the failure shows once the gate is taken back", after_tap ~= nil and after_tap.p.title == "Not delivered: omp quit")
	d4.state, d4.detail = "draft", nil
	d4.flights[1].refusal = "Not taken back: omp's queue changed"
	queue = Fake.by_key(Fake.by_key(card_of(app_of(c4), by_pane(c4.list, 101)), "reply"), "queue")
	held_row = Fake.find(queue, function(n) return n.p.key == "qf1" end)
	check("a take-back omp refused says so in its own row, in place of the mode word", held_row ~= nil and Fake.text(held_row) == "one Not taken back: omp's queue changed" and #Fake.by_class(held_row, "is-bad") == 1)

	-- Started and copied marks come from the roster's stamps only.
	local c5 = ctx_of()
	check("a card nobody started or copied has no mark", not Fake.has_class(card_of(app_of(c5), by_pane(c5.list, 101)), "is-started") and #Fake.by_class(card_of(app_of(c5), by_pane(c5.list, 101)), "ar-copied") == 0)
	c5.started, c5.copied = { [101] = true }, { a101 = 1700000000000 }
	local marked = card_of(app_of(c5), by_pane(c5.list, 101))
	check("a started agent's card drops in", Fake.has_class(marked, "is-started") and not Fake.has_class(card_of(app_of(c5), by_pane(c5.list, 102)), "is-started"))
	check("a copy pops one check on the card it came from only", #Fake.by_class(marked, "ar-copied") == 1 and #Fake.by_class(card_of(app_of(c5), by_pane(c5.list, 102)), "ar-copied") == 0)

	-- A side question: the spinner while it writes, words for its outcomes.
	local c6 = ctx_of({ open = 101 })
	c6.btw = { pane = 101, record = { id = "a", question = "who?", answer = "", status = "running", created = NOW - 2, updated = NOW - 2 } }
	local running = Fake.by_key(Fake.by_key(card_of(app_of(c6), by_pane(c6.list, 101)), "btw"), "state")
	check("a side question writing shows Tern's spinner and no word", running ~= nil and Fake.text(running) == "" and Fake.find(running, function(n) return n.k == "spinner" end) ~= nil)
	c6.btw.record.status, c6.btw.record.updated = "error", NOW - 1
	local broke = Fake.by_key(Fake.by_key(card_of(app_of(c6), by_pane(c6.list, 101)), "btw"), "state")
	check("a failed side question keeps its word and shakes its x-circle once", broke ~= nil and Fake.text(broke) == "Failed" and #Fake.by_class(broke, "is-shake") == 1)
	c6.btw.record.status = "cancelled"
	local stopped = Fake.by_key(Fake.by_key(card_of(app_of(c6), by_pane(c6.list, 101)), "btw"), "state")
	check("a cancelled side question keeps its word and no glyph", stopped ~= nil and Fake.text(stopped) == "Cancelled" and icon_named(stopped, "x-circle") == nil)
	c6.btw.record.status = "complete"
	local blank = Fake.by_key(Fake.by_key(card_of(app_of(c6), by_pane(c6.list, 101)), "btw"), "state")
	check("a side question omp finished with no text says no answer", blank ~= nil and Fake.text(blank) == "No answer")
	c6.btw.record.answer = "Four."
	local answered = Fake.by_key(Fake.by_key(card_of(app_of(c6), by_pane(c6.list, 101)), "btw"), "state")
	check("an answered side question has no state word", answered == nil)
	for _, status in { "running", "cancelled", "error", "interrupted", "complete" } do
		c6.btw.record.status = status
		c6.btw.record.answer = "```sh\npwd\n```"
		local btw = Fake.by_key(card_of(app_of(c6), by_pane(c6.list, 101)), "btw")
		local md = Fake.find(btw, function(n) return n.k == "md" end)
		check("a side answer only offers Run when complete: " .. status, (md.p.run ~= false) == (status == "complete")
			and md.p.cwd == by_pane(c6.list, 101).cwd)
	end
end

-- Loading and no agents.
do
	local loading = Lanes.render(ctx_of({ list = false }))
	local placeholder = Fake.by_key(loading, "placeholder")
	check("first load draws native placeholder rows", loading.p.key == "lanes"
		and placeholder.p.shape == "rows" and placeholder.p.aria == "Loading agents" and text_of(loading) == "")
	local empty = ctx_of()
	empty.list.agents = {}
	empty.list.facts.counts = { needs = 0, working = 0, idle = 0 }
	local none = Lanes.render(empty)
	check("with no agents the lanes offer to start one", Fake.act(Fake.by_key(Fake.by_key(none, "empty"), "new")) == "sheet-new")
	check("with no agents there are no lanes", Fake.by_key(none, "a") == nil)
end

-- Every emitted act is in the wave 2 table, with the right kind of value.
do
	local NO_VALUE = { ["view-agents"] = true, ["view-projects"] = true, ["view-kit"] = true, ["sheet-settings"] = true, ["sheet-keys"] = true, ["sheet-new"] = true, ["close-card"] = true, ["search-toggle"] = true, ["search-clear"] = true, none = true }
	local PANE = { card = true, head = true, jump = true, dismiss = true, snooze = true, wake = true, unpark = true, reply = true, send = true, clear = true, interrupt = true, restart = true, ["sheet-close"] = true, ["git-agent"] = true, ["files-agent"] = true, ["rwp-open"] = true }
	local seen, bad = {}, {}
	local function judge(act)
		local name, value = string.match(act, "^([%w%-]+)=(.*)$")
		if name == nil then
			name = act
		end
		seen[name] = true
		local ok
		if NO_VALUE[name] then
			ok = value == nil
		elseif name == "interrupt" or name == "dismiss" or name == "snooze" or name == "wake" then
			-- The pane, then what the button showed (lib/shown.luau).
			ok = value ~= nil and string.match(value, "^%d+@[^:=]+$") ~= nil
		elseif PANE[name] and not (name == "send" and value ~= nil and string.find(value, ":", 1, true) ~= nil) then
			ok = value ~= nil and string.match(value, "^%d+$") ~= nil
		elseif name == "sheet-restart" then
			-- The restart review has no value; one agent's restart is `restart=<pane>`.
			ok = value == nil
		elseif name == "lane" then
			ok = value == "needs" or value == "working" or value == "idle"
		elseif name == "quick" then
			-- An action of the list (lib/v_quick.luau).
			local n = tonumber(string.match(value or "", "^%d+:(%d+):.+$"))
			ok = n ~= nil and n >= 1 and n <= C.LIMIT.actions
		elseif name == "stream-toggle" then
			ok = string.match(value or "", "^%d+:[fcth].+$") ~= nil
		elseif name == "stream-pick" then
			local id = string.match(value or "", "^%d+:(%a+)$")
			ok = id == "prompt" or id == "plan" or id == "activity"
		elseif name == "hist-prompt" then
			ok = string.match(value or "", "^%d+:[1-9]%d*$") ~= nil
		elseif name == "hist-rewind" then
			-- The rewind to before a message (lib/v_history.luau).
			ok = string.match(value or "", "^%d+$") ~= nil or string.match(value or "", "^%d+:%d+:%d+$") ~= nil
		elseif name == "rewind-edit" then
			-- The pen under a prompt names its pane and its turn's start.
			ok = string.match(value or "", "^%d+:%d+%.%d%d%d$") ~= nil
		elseif name == "pivot" then
			-- The layers menu changes what a project card stands for.
			ok = value == "project" or value == "layer"
		elseif name == "compact-more" then
			-- The compaction sheet's other choices (lib/compact_sheet.luau).
			ok = value ~= nil and string.match(value, "^%d+$") ~= nil
		elseif name == "bar-open" then
			-- The context line's tap areas (lib/ctx_bar.luau).
			ok = string.match(value or "", "^%d+:ctx$") ~= nil or string.match(value or "", "^%d+:run$") ~= nil
		elseif name == "compact-open" then
			-- The open card's context line opens the compaction sheet (lib/compact_sheet.luau).
			local mode = string.match(value or "", "^%d+:(%a+)$")
			ok = mode == "auto" or mode == "now" or mode == "send"
		elseif name == "send" and value ~= nil and string.find(value, ":", 1, true) ~= nil then
			-- A working agent's delivery mode (lib/contracts.luau Mode).
			local mode = string.match(value, "^%d+:([%a_]+)$")
			ok = mode == "steer" or mode == "follow_up" or mode == "interrupt"
		else
			ok = false
		end
		if not ok then
			table.insert(bad, act)
		end
	end
	local variants = {}
	table.insert(variants, ctx_of())
	table.insert(variants, ctx_of({ list = false }))
	for _, agent in sample.list.agents do
		local ctx = ctx_of({ open = agent.pane, cursor = { [agent.lane] = agent.pane }, detail = { pane = agent.pane, text = "text", cut = true, unavailable = false, pending = false, tasks = { { text = "a", status = "pending" } }, tools = { { name = "bash" } } } })
		ctx.detail.stream = { items = { { k = "think", title = "thought" }, { k = "call", name = "read", target = "a" } }, omitted = 0, whole = true, prompt = "prompt" }
		local draft = Reply.draft(ctx.ui, agent, NOW)
		fill(draft, "continue")
		table.insert(variants, ctx)
	end
	-- An open working card with an empty field: its stop sits there.
	table.insert(variants, ctx_of({ open = 105, cursor = { working = 105 } }))
	for _, ctx in variants do
		for _, act in acts_under(app_of(ctx)) do
			judge(act)
		end
	end
	check("every emitted act is in the wave 2 table", #bad == 0, table.concat(bad, ","))
	local wanted = { "card", "head", "lane", "view-agents", "view-projects", "sheet-settings", "interrupt", "sheet-close", "unpark", "quick", "send", "stream-toggle", "stream-pick" }
	local missing = {}
	for _, name in wanted do
		if not seen[name] then
			table.insert(missing, name)
		end
	end
	check("the views emit each direct card and navigation act", #missing == 0, table.concat(missing, ","))
	local tern_names = { open = true, toggle = true, zoom = true, undo = true, action = true, select = true, activate = true, change = true, focus = true, edit = true }
	local reserved = {}
	for name in seen do
		if tern_names[name] then
			table.insert(reserved, name)
		end
	end
	check("no act uses one of Tern's own event names", #reserved == 0, table.concat(reserved, ","))
end

-- Interface labels use sentence case; literal user text and key caps keep their case.
do
	local known = {}
	local function know(value)
		if type(value) == "string" and value ~= "" then
			table.insert(known, value)
		end
	end
	-- An open working-lane card with nothing of its own shows the end of its
	-- last message line by line (fill_box), so each line is agent text too.
	local function know_text(value)
		know(value)
		if type(value) == "string" then
			for line in string.gmatch(value, "[^\n]+") do
				know(line)
			end
			know(string.match(value, "(%u[%u%d_%-]+):"))
		end
	end
	local detail_text = LONG
	know_text(detail_text)
	-- Proper names keep their capital (C9): the plan's copy says "the Mac".
	know("Mac")
	for _, agent in sample.list.agents do
		know_text(agent.title)
		know(agent.project)
		know(agent.cwd)
		know_text(agent.text)
		if agent.reason then
			know(agent.reason.need)
		end
		if agent.dialog then
			know(agent.dialog.question)
			for _, option in agent.dialog.options do
				know(option)
			end
		end
		if agent.omp then
			know(agent.omp.version)
		end
		if agent.progress then
			know(agent.progress.current)
		end
		if agent.tool then
			know(agent.tool.name)
			know(agent.tool.target)
		end
	end
	-- The quick actions' texts are the user's (the settings).
	for _, a in C.ACTIONS do
		know(a.label)
		know(a.prompt)
	end
	for _, text in { "Write the CSS", "Read the sheet", "Check the phone", "Draft reply", "Continue" } do
		know(text)
	end
	local function literal(text)
		for _, value in known do
			if string.sub(text, 1, #value) == value then return true end
		end
		return false
	end

	local offenders = {}
	-- Kit C9 exception: classifier states and omp's terms stay lowercase.
	local LOWER = { "not drawn", "not started", "dialog", "waiting", "failed", "blocked", "asks", "offers", "done", "unsure", "finished", "awaits", "unanswered",
		"decide", "tell", "sign in", "do", "wait", "steer", "after the turn", "interrupt and send", "btw", "retry", "hand off" }
	local function lower_term(field: string): boolean
		for _, term in LOWER do
			if field == term or string.sub(field, 1, #term + 1) == term .. " " then
				return true
			end
		end
		return false
	end
	local function scan(root)
		Fake.walk(root, function(n)
			local p = n.p
			if n.k == "kbd" then
				for _, key in p.keys do
					if string.find(key, "%u") ~= nil and not (p.role == "key-upper" and key == "X") then
						table.insert(offenders, "cap " .. key)
					end
				end
				if p.role == "key-upper" and not (#p.keys == 1 and p.keys[1] == "X") then
					table.insert(offenders, "role on " .. table.concat(p.keys, "+"))
				end
				return
			end
			if n.k == "md" then
				return
			end
			for _, field in { p.text or false, p.title or false, p.placeholder or false, (p.attrs and p.attrs["aria-label"]) or false } do
				if type(field) == "string" and string.match(field, "^[a-z]") ~= nil and not literal(field) and not lower_term(field) and not string.match(field, "^omp[%s']") and not string.match(field, "^[a-z]$") and not string.match(field, "^esc ") and not string.match(field, "^j k ") and field ~= "now" and field ~= "git init" then
					table.insert(offenders, field)
				end
			end
		end)
	end

	local variants = { ctx_of(), ctx_of({ list = false }) }
	local flows = { "sending", "queued", "confirming", "sent", "not_sent", "unconfirmed" }
	for _, agent in sample.list.agents do
		local ctx = ctx_of({ open = agent.pane, cursor = { [agent.lane] = agent.pane }, editing = agent.pane, detail = { pane = agent.pane, text = detail_text, cut = true, unavailable = false, pending = false, tasks = { { text = "Write the CSS", status = "in_progress" }, { text = "Read the sheet", status = "completed" } }, tools = { { name = "bash", target = "ls" } } } })
		local draft = Reply.draft(ctx.ui, agent, NOW)
		fill(draft, "Continue")
		draft.state = "sent"
		draft.last_sent = "Continue"
		table.insert(variants, ctx)
	end
	for _, state in flows do
		local ctx = ctx_of({ open = 101 })
		local draft = Reply.draft(ctx.ui, by_pane(ctx.list, 101), NOW)
		fill(draft, "Continue")
		draft.state = state
		draft.detail = if state == "not_sent" then "not sent: the agent changed" elseif state == "unconfirmed" then "delivery not confirmed" else nil
		table.insert(variants, ctx)
	end
	local settings_quick = ctx_of({ open = 101, settings = with_actions({ C.ACTIONS[1], C.ACTIONS[4] }) })
	table.insert(variants, settings_quick)
	local calm = ctx_of()
	calm.list.agents = {}
	table.insert(variants, calm)
	for _, ctx in variants do
		scan(app_of(ctx))
	end
	check("interface labels use sentence case outside literal values and key caps", #offenders == 0, table.concat(offenders, " | "))
end

do
	local Card = require("../lib/v_card")
	local ctx = ctx_of()

	local sent = ctx_of()
	local draft = Reply.draft(sent.ui, by_pane(sent.list, 105), NOW)
	check("a plain draft shows no state line on a working card", Fake.by_key(card_of(app_of(sent), by_pane(sent.list, 105)), "state") == nil)
	draft.state = "sent"
	local working = card_of(app_of(sent), by_pane(sent.list, 105))
	check("a plain sent leaves no line on the card of an agent that now works", Fake.by_key(working, "state") == nil)
	draft.detail = "omp opened Models in its pane"
	working = card_of(app_of(sent), by_pane(sent.list, 105))
	check("a sent detail shows on that card", Fake.by_key(working, "state") ~= nil and Fake.by_key(working, "state").p.text == "omp opened Models in its pane")
	draft.state, draft.detail = "not_sent", "not sent: the agent changed"
	check("a failed send shows its reason on that card", Fake.text(Fake.by_key(card_of(app_of(sent), by_pane(sent.list, 105)), "state")) == "Not sent: the agent changed")
	draft.state, draft.detail = "confirming", nil
	check("a send in flight shows on the card as its send glyph", Fake.find(Fake.by_key(card_of(app_of(sent), by_pane(sent.list, 105)), "state"), function(n) return n.k == "icon" and n.p.name == "send" end) ~= nil)
	local closed = ctx_of()
	Reply.draft(closed.ui, by_pane(closed.list, 101), NOW).state = "sending"
	check("a send on its way shows as a breathing send glyph on a closed needs card (it has no field)", Fake.find(Fake.by_key(card_of(app_of(closed), by_pane(closed.list, 101)), "state"), function(n) return n.k == "icon" and n.p.name == "send" end) ~= nil and Fake.text(Fake.by_key(card_of(app_of(closed), by_pane(closed.list, 101)), "state")) == "")
	local open = ctx_of({ open = 101 })
	local open_draft = Reply.draft(open.ui, by_pane(open.list, 101), NOW)
	open_draft.state, open_draft.detail = "not_sent", "not sent: the agent changed"
	local open_card = card_of(app_of(open), by_pane(open.list, 101))
	check("an open card with a reply area says the failure once, on the field's mark", #Fake.all(open_card, function(n)
		return n.p.key == "state"
	end) == 0 and #Fake.by_class(open_card, "ar-reply-mark") == 1 and Fake.has_class(mark_of(open_card), "is-bad"))

	local projects = ctx_of({ view = "projects", lane = "working", cursor = { projects = 101, needs = 102 }, open = 101 })
	projects.ui.open_in_projects = true
	local on = Card.render(projects, by_pane(projects.list, 101))
	local off = Card.render(projects, by_pane(projects.list, 102))
	check("the card opened in the projects view takes the cursor from ui.cursor.projects", Fake.has_class(on, "is-cursor") and not Fake.has_class(on, "is-remembered") and Fake.has_class(on, "is-open"))
	check("another card is not the cursor, whatever the lane cursor says", not Fake.has_class(off, "is-cursor") and not Fake.has_class(off, "is-remembered"))
end

do
	local Card = require("../lib/v_card")
	local ctx = ctx_of({ lane = "working", cursor = { working = 105 } })
	local agent = by_pane(ctx.list, 105)
	local one = { { item = "skill:spheres-kit", spheres = { "orgmentem" } } }
	local two = { { item = "skill:spheres-kit", spheres = { "orgmentem" } }, { item = "mcp:mail", spheres = { "orgmentem", "client" } } }
	local project = { { item = "rule:secrets", spheres = { "@project" } } }
	for _, example in {
		{ "unavailable", "invalid_file", "Sphere denies did not load: the spheres file is invalid", false, "ar-fail" },
		{ "degraded", "deny_skipped", "Sphere policy is incomplete: omp skipped a deny or restriction", false, "ar-fail" },
		{ "degraded", "needs_restart", "Sphere policy is incomplete: a new deny needs an agent restart", false, "is-warn" },
		{ "degraded", "needs_restart", "Sphere policy is incomplete: skill spheres-kit closed by sphere orgmentem, but this session loaded it at startup and can still use it", one, "is-warn" },
		{ "degraded", "needs_restart", "Sphere policy is incomplete: skill spheres-kit, mcp mail closed by spheres orgmentem, client, but this session loaded them at startup and can still use them", two, "is-warn" },
		{ "degraded", "needs_restart", "Sphere policy is incomplete: rule secrets closed by a project deny entry, but this session loaded it at startup and can still use it", project, "is-warn" },
		{ "applied" }, { "not_configured" }, {},
	} do
		local state, reason, tip, restart, tone = unpack(example)
		agent.sphere_policy = if state ~= nil then { state = state, reason = reason, restart = restart or nil } else nil
		for _, open in { false, true } do
			ctx.ui.open = if open then agent.pane else nil
			local card = Card.member(ctx, agent, { lane = true })
			local marks = Fake.by_class(card, "ar-sphere-policy")
			local mark = marks[1]
			local detail = (state or "absent") .. (if open then " open" else " closed")
			if tip ~= nil then
				check("one policy icon with a reason: " .. detail, #marks == 1 and mark.p.title == tip
					and #mark.c == 1 and mark.c[1].k == "icon")
				check("a failed policy is red and a waiting restart amber: " .. detail .. " " .. tip,
					Fake.has_class(mark, tone) and not Fake.has_class(mark, if tone == "ar-fail" then "is-warn" else "ar-fail"))
				check("the working header holds the policy mark: " .. detail, Fake.by_key(Fake.by_key(card, "head"), "sphere-policy") == mark)
			else
				check("no policy mark: " .. detail, #marks == 0)
			end
		end
	end
end

do
	local Card = require("../lib/v_card")
	local ctx = ctx_of({ lane = "working" })
	local agent = by_pane(ctx.list, 105)
	agent.sphere_policy = { state = "degraded", reason = "needs_restart" }
	agent.progress, agent.tool = nil, nil
	for _, step in { "Reading files", false, "Editing files" } do
		agent.step = if step then { lead = step } else nil
		local card = Card.member(ctx, agent, { lane = true })
		local head = Fake.by_key(card, "head")
		check("one shield stays in the closed working header as steps change: " .. tostring(step),
			#Fake.by_class(card, "ar-sphere-policy") == 1 and Fake.by_key(head, "sphere-policy") ~= nil
			and (Fake.by_key(card, "step") ~= nil) == (step ~= false))
	end
end

do
	local Card = require("../lib/v_card")
	local ctx = ctx_of({ lane = "needs" })
	local agent = by_pane(ctx.list, 101)
	agent.sphere_policy = { state = "unavailable", reason = "invalid_file" }
	agent.context, agent.context_thresholds = 0.95, { warn = 0.7, bad = 0.9 }
	for _, kind in { "needs", "snoozed", "idle", "parked" } do
		agent.lane = if kind == "needs" then "needs" else "idle"
		agent.snoozed = kind == "snoozed"
		if kind == "parked" then agent.state = "parked" end
		for _, open in { false, true } do
			ctx.ui.open = if open then agent.pane else nil
			local card = Card.member(ctx, agent, { lane = true })
			local head = Fake.by_key(card, "head") or Fake.by_key(card, "main")
			check("one shield in the " .. kind .. (if open then " open" else " closed") .. " header",
				#Fake.by_class(card, "ar-sphere-policy") == 1 and Fake.by_key(head, "sphere-policy") ~= nil)
			if not open and (kind == "needs" or kind == "snoozed") then
				check(kind .. " keeps high context on the body line",
					Fake.by_key(card, "ctx") ~= nil and Fake.by_key(head, "ctx") == nil)
			end
		end
	end
end

-- Closed windows' agents share the three activity lanes only when requested.
do
	local behind = {
		{ pane = 4294967298, window = "2", title = "PILOT: Rotate the keys", project = "pilot", cwd = "/work/pilot", file = "/s1.jsonl", working = true, needs = false, since = NOW - 400 },
		{ pane = 4294967302, window = "2", title = "LEDGER: Rebuild the index", project = "ledger-app", cwd = "/work/ledger-app", file = "/s2.jsonl", working = false, needs = false, since = NOW - 2400 },
		{ pane = 4294967303, window = "2", title = "Review the result", project = "pilot", cwd = "/work/pilot", file = "/s3.jsonl", working = false, needs = true, since = NOW - 60 },
	}
	local ctx = ctx_of()
	ctx.list.background = clone(behind)
	ctx.list.facts.others = {}
	check("background rows stay hidden with all windows off and no search", #Top.background(ctx, ctx.list) == 0)
	ctx.matched_projects = {}
	check("a search shows the background rows", Top.background(ctx, ctx.list) == ctx.list.background)
	ctx.matched_projects = nil
	local notes = Top.note_windows(ctx)
	check("a closed window with a needs row appears in the note", #notes == 1 and notes[1].window == "2" and notes[1].needs == 1 and notes[1].closed == true)
	local note = Top.note(ctx)
	local closed = Fake.by_key(note, "c2")
	check("the closed-window note finds its agents", closed ~= nil and closed.p.tag == "button" and Fake.act(closed) == "find-window=2")
	local held = Row.view_rows(ctx)[1]
	check("the view hold also finds the closed window", held.id == "find-window=2" and held.label == "Window 2 is closed: 1 needs you")
	ctx.held = { [behind[3].pane] = { title = behind[3].title, gen = 1 } }
	check("a close waiting for Undo removes the last need from both the note and the view hold",
		Top.note(ctx) == nil and Row.view_rows(ctx)[1].id ~= "find-window=2")
	ctx.list.background[2].needs = true
	check("another need in the same window still counts during Undo", Row.view_rows(ctx)[1].label == "Window 2 is closed: 1 needs you")
	ctx.list.background[2].needs, ctx.held = false, nil
	check("Undo restores the closed window's alert", Fake.act(Fake.by_key(Top.note(ctx), "c2")) == "find-window=2")
	ctx.settings = table.clone(SETTINGS)
	ctx.settings.all_windows = true
	check("all windows shows the background rows", Top.background(ctx, ctx.list) == ctx.list.background)
	check("all windows removes the closed-window note", #Top.note_windows(ctx) == 0 and Top.note(ctx) == nil)
	check("background lanes follow need, then working, then idle", Top.background_lane(behind[1]) == "working" and Top.background_lane(behind[2]) == "idle" and Top.background_lane(behind[3]) == "needs")
	local root = app_of(ctx)
	local working = Fake.path(root, "main.app.body.lanes.a.working.body.inner.g4294967298")
	local idle = Fake.path(root, "main.app.body.lanes.b.idle.body.inner.g4294967302")
	local needs = Fake.path(root, "main.app.body.lanes.a.needs.body.inner.g4294967303")
	check("each background agent is a row in its lane", working ~= nil and idle ~= nil and needs ~= nil and Fake.has_class(working, "is-row") and Fake.has_class(working, "is-background"))
	check("its arrow and row bring it here, and its x closes it", has_act(working, "bg-here=4294967298") and has_act(working, "bg-close=4294967298") and Fake.act(Fake.by_key(working, "main")) == "bg-here=4294967298")
	check("only a background row that needs you offers done", has_act(needs, "bg-done=4294967303") and not has_act(working, "bg-done=4294967298") and not has_act(idle, "bg-done=4294967302"))
	check("an idle row shows its quiet age, a working row does not", string.find(text_of(idle), "40m", 1, true) ~= nil and Fake.by_key(working, "time") == nil)
	ctx.list.background[2].stale = ctx.now - 720
	local silent = Fake.path(app_of(ctx), "main.app.body.lanes.b.idle.body.inner.g4294967302")
	check("a row its window no longer answers for says so, not how long it is quiet", string.find(text_of(silent), "no answer 12m", 1, true) ~= nil and string.find(text_of(silent), "40m", 1, true) == nil, text_of(silent))
	ctx.list.background[2].stale = 0
	silent = Fake.path(app_of(ctx), "main.app.body.lanes.b.idle.body.inner.g4294967302")
	check("with no known last answer it gives no age", string.find(text_of(silent), "no answer", 1, true) ~= nil and string.find(text_of(silent), "no answer %d") == nil, text_of(silent))
	ctx.list.background[2].stale = nil
	local counts = Top.counts(ctx.list, Top.background(ctx, ctx.list))
	check("counts include the supplied background rows by lane", counts.needs == 5 and counts.working == 4 and counts.idle == 4)
	check("counts without background count only the listed agents", Top.counts(ctx.list).needs == 4 and Top.counts(ctx.list).working == 3 and Top.counts(ctx.list).idle == 3)
	for lane, stack in STACK do
		check("background updates the " .. lane .. " header", Fake.path(root, "main.app.body.lanes." .. stack .. "." .. lane .. ".head.n").p.text == tostring(counts[lane]))
	end
	ctx.list.agents = {}
	local lanes = Lanes.render(ctx)
	check("background agents alone keep the lanes visible", not Fake.has_class(lanes, "is-none") and #Fake.by_class(lanes, "is-background") == 3)
	check("a closed window's agent that needs you ends all clear", string.find(Lanes.root_class(ctx, "ar-app is-all-clear"), "is-all-clear", 1, true) == nil)
	ctx.settings.all_windows = false
	check("with all windows off the lanes it is not in are all clear", string.find(Lanes.root_class(ctx, "ar-app"), "is-all-clear", 1, true) ~= nil)
end

-- A crew whose card sits in the idle lane with a warm cache (2026-11-26:
-- Simul 0.262.0 gave it a second cache line there, and Tern refused the whole
-- view). Closed and open, its card has one cache line, its own.
do
	for _, open in { false, true } do
		local ctx = ctx_of(if open then { open = 108, lane = "idle", cursor = { idle = 108 } } else { lane = "idle" })
		local root, member = by_pane(ctx.list, 108), by_pane(ctx.list, 109)
		local warm = { tone = "warm", left_s = 1800, deadline = NOW + 1800, ttl = 3600 }
		root.cache, root.crew = table.clone(warm), 108
		member.cache, member.crew, member.hidden_in_crew = table.clone(warm), 108, true
		ctx.list.crews = { { root = 108, members = { 108, 109 }, needs = {}, lane = "idle", edges = {} } }
		local ok, tree = pcall(app_of, ctx)
		local card = if ok then card_of(tree, root) else nil
		local lines = if card ~= nil then Fake.all(card, function(n) return Fake.has_class(n, "ar-card-cache") end) else {}
		check("a warm idle crew card " .. (if open then "open" else "closed") .. " draws, with its one cache line first",
			ok and card ~= nil and Fake.has_class(card, "ar-crew") and #lines == 1 and card.c[1] == lines[1],
			if ok then nil else tostring(tree))
	end
end

-- A crew card whose lead is parked looks as the lead's work does, not as a
-- parked agent's one-line row.
do
	local ctx = ctx_of({ open = 108, lane = "needs", cursor = { needs = 108 } })
	local root, member = by_pane(ctx.list, 108), by_pane(ctx.list, 109)
	root.crew, root.lane, root.own_lane, root.state, root.parked, root.parked_state = 108, "needs", "idle", "parked", true, "idle"
	member.crew, member.hidden_in_crew, member.lane = 108, true, "needs"
	ctx.list.crews = { { root = 108, members = { 108, 109 }, needs = { 109 }, lane = "needs", edges = {} } }
	local card = card_of(app_of(ctx), root)
	check("a parked lead's crew card keeps its lane's look", card ~= nil and Fake.has_class(card, "ar-crew") and Fake.has_class(card, "is-needs")
		and not Fake.has_class(card, "is-parked") and not Fake.has_class(card, "is-row"))
end

-- One top edge for every card (Card.top_edge, 0.267.0): the cache line on
-- each card whose agent is not working, in every lane; a working agent's
-- cache renews with each call, so its card has none.
do
	local ctx = ctx_of({ lane = "working" })
	local function warm_of(pane: number, left: number)
		by_pane(ctx.list, pane).cache = { tone = "warm", left_s = left, deadline = NOW + left, ttl = 3600 }
	end
	warm_of(105, 1800)
	warm_of(107, 1200)
	local parked = by_pane(ctx.list, 110)
	parked.lane, parked.queue = "needs", 5
	warm_of(110, 900)
	by_pane(ctx.list, 108).cache = { tone = "cold", ttl = 3600, undo_until = NOW + 300, compacted_at = NOW - 65 }
	local tree = app_of(ctx)
	local function line_of(pane: number): any
		local card = card_of(tree, by_pane(ctx.list, pane))
		local first = if card ~= nil and card.c ~= nil then card.c[1] else nil
		return if first ~= nil and first.p.key == "cache" then first else nil
	end
	check("a working agent's card has no cache line, though its cache is warm", card_of(tree, by_pane(ctx.list, 105)) ~= nil and line_of(105) == nil)
	check("an agent that waits in the working lane has its cache line", line_of(107) ~= nil)
	check("a parked agent that needs you has its cache line", line_of(110) ~= nil)
	check("an idle card that omp compacted has the dashed line to cold", line_of(108) ~= nil and Fake.has_class(line_of(108), "is-undo"))
end

-- An agent that waits in the working lane says on its context line when omp
-- compacts it while idle, as a needs-you or idle card does (VCold.line).
do
	local ctx = ctx_of({ open = 107, lane = "working", cursor = { working = 107 } })
	local a = by_pane(ctx.list, 107)
	a.model_key, a.current_model, a.context, a.context_total, a.context_tokens = "anthropic/claude-opus-5-5", "anthropic/claude-opus-5-5", 0.42, "1M", 420000
	a.cache = { tone = "expiring", deadline = NOW + 900, ttl = 3600, compacts_at = NOW + 535 }
	;(ctx :: any).cold = { settings = Cold.settings(nil), catalog = { models = {
		["anthropic/claude-opus-5-5"] = { name = "Opus", window = 1000000, cost = { input = 4, output = 20, cacheRead = 0.2, cacheWrite = 5 } },
	} } }
	-- The Context tap area on the line has the line's key too.
	local line = Fake.find(card_of(app_of(ctx), a), function(node) return node.k == "meter" and node.p.key == "ctx" end)
	check("a working-lane card that waits says when omp compacts it", line ~= nil and string.find(line.p.label or "", "compacts in 8m", 1, true) ~= nil and string.find(line.p.total or "", "compacts", 1, true) == nil)
end

do
	local Crew = require("../lib/v_crew")
	local ctx = ctx_of({ open = 106, lane = "needs", cursor = { needs = 106 } })
	local root, w3, w2 = by_pane(ctx.list, 106), by_pane(ctx.list, 101), by_pane(ctx.list, 104)
	root.own_lane = root.lane
	root.lane, root.crew = "needs", 106
	w3.crew, w2.crew, w3.hidden_in_crew, w2.hidden_in_crew = 106, 106, true, true
	ctx.list.crews = { { root = 106, members = { 106, 101, 104 }, needs = { 101, 104 }, lane = "needs", edges = {} } }
	local crew = ctx.list.crews[1]
	w3.sphere_policy = { state = "degraded", reason = "deny_skipped" }
	ctx.ui.open = nil
	local closed_policy = Fake.by_class(Fake.by_class(app_of(ctx), "ar-crew")[1], "ar-sphere-policy")
	check("crew marks show an affected worker's reason", #closed_policy == 1 and string.find(closed_policy[1].p.title, "omp skipped a deny or restriction", 1, true) ~= nil)
	check("a crew mark with a failed worker is red", Fake.has_class(closed_policy[1], "ar-fail"))
	local crew_head = Fake.by_key(Fake.by_class(app_of(ctx), "ar-crew")[1], "head")
	check("the collapsed crew header holds the shield", Fake.by_key(crew_head, "sphere-policy") ~= nil)
	w3.sphere_policy = { state = "degraded", reason = "needs_restart" }
	local waiting_policy = Fake.by_class(Fake.by_class(app_of(ctx), "ar-crew")[1], "ar-sphere-policy")
	check("a crew mark whose workers only wait for a restart is amber", #waiting_policy == 1
		and Fake.has_class(waiting_policy[1], "is-warn") and not Fake.has_class(waiting_policy[1], "ar-fail"))
	w3.sphere_policy = { state = "degraded", reason = "deny_skipped" }
	ctx.ui.open = 106
	local picked_card = Fake.by_class(app_of(ctx), "ar-crew")[1]
	check("the picked member's tab shows its policy once",
		#Fake.by_class(picked_card, "ar-sphere-policy") == 1
		and Fake.by_key(Fake.by_key(picked_card, "t101"), "sphere-policy") ~= nil)
	w3.sphere_policy = nil
	local tree = app_of(ctx)
	check("crew draws once", #Fake.by_class(tree, "ar-crew") == 1 and Fake.path(tree, C.path_card("needs", 101)) == nil)
	local crew_card = Fake.by_class(tree, "ar-crew")[1]
	check("the crew keeps one cache edge first with its root's header action", crew_card.c[1].p.key == "cache"
		and Fake.act(crew_card.c[1]) == "head=106" and #Fake.by_class(crew_card, "ar-card-cache") == 1)
	check("crew tabs default to first need", Fake.by_key(Fake.by_key(tree, "crew-tabs"), "t101").p.class == "ar-ct is-on")
	-- The crew header leads with the lead's own project mark, and its title
	-- names no project (the tile's tooltip does).
	local crew_title = Fake.by_class(Fake.by_class(tree, "ar-crew-heading")[1], "ar-crew-title")[1]
	local lead_mark = crew_title.c[1]
	check("the crew header leads with the lead's project mark", lead_mark.p.key == "mark" and Fake.has_class(lead_mark, "ar-hd-tile")
		and lead_mark.p.title == "Project: " .. C.project_label(ctx.settings, root.project))
	check("the crew title names no project",
		string.find(Fake.text(Fake.by_class(crew_title, "ar-crew-title-t")[1]), C.project_label(ctx.settings, root.project) .. " · ", 1, true) == nil)
	-- A crew of one project keeps the lane dot; one of several projects
	-- puts each member's header mark (its project tile) in its place.
	local function tab_mark(t: any, pane: number): any?
		local tab = Fake.by_key(Fake.by_key(t, "crew-tabs"), "t" .. pane)
		return if tab ~= nil then tab.c[1] else nil
	end
	local projects = { root.project, w3.project, w2.project }
	root.project, w3.project, w2.project = "release", "release", "release"
	local one = app_of(ctx)
	check("a one-project crew's tabs keep the lane dot", tab_mark(one, 101) ~= nil and tab_mark(one, 101).p.key == "dot" and tab_mark(one, 106).p.key == "dot")
	w3.project = "ledger-app"
	local mixed = app_of(ctx)
	local w3_mark, root_mark = tab_mark(mixed, 101), tab_mark(mixed, 106)
	check("a crew of several projects puts the header's project mark on every tab",
		w3_mark ~= nil and w3_mark.p.key == "mark" and Fake.has_class(w3_mark, "ar-hd-tile")
		and root_mark ~= nil and root_mark.p.key == "mark")
	check("a mixed crew's tab names its project in its title",
		string.find(Fake.by_key(Fake.by_key(mixed, "crew-tabs"), "t101").p.title, "ledger-app", 1, true) ~= nil)
	root.project, w3.project, w2.project = projects[1], projects[2], projects[3]
	check("crew steps hold at the first and the last tab",
		Crew.step({ 106, 101, 104 }, 106, -1) == nil and Crew.step({ 106, 101, 104 }, 104, 1) == nil
		and Crew.step({ 106, 101, 104 }, 101, -1) == 106 and Crew.step({ 106, 101, 104 }, 101, 1) == 104)
	check("the header keeps the lead's full title above another member without a second heading",
		Fake.text(Fake.by_class(crew_title, "ar-crew-title-t")[1]) == root.title
		and #Fake.by_class(crew_card, "ar-card-title") == 1)
	check("the header closes the crew even when a worker is selected",
		Fake.act(Fake.by_key(Fake.by_key(crew_card, "main"), "close-crew")) == "crew-close=106")
	do
		local whole = ctx.list
		ctx.list = require("../lib/links").without_ending(whole, { [101] = true, [104] = true })
		local alone = app_of(ctx)
		check("a lead whose workers are all closing has a card of its own",
			#Fake.by_class(alone, "ar-crew") == 0 and Fake.by_key(alone, "crew-tabs") == nil and Fake.by_key(alone, "a106") ~= nil)
		ctx.list = whole
	end
	-- The header's menu acts on the crew; each tab's on its member, as the
	-- member's own card's (lib/menus.luau).
	do
		local Menus = require("../lib/menus")
		local function menu_ids(menu: any): string
			local out = {}
			local function walk(entries: any)
				for _, e in entries or {} do
					if type(e) == "table" and e.id ~= nil then table.insert(out, (string.gsub(e.id, "^(%l+=%d+)@.*$", "%1"))) end
					if type(e) == "table" and e.items ~= nil then walk(e.items) end
				end
			end
			walk(menu)
			return " " .. table.concat(out, " ") .. " "
		end
		local function has(menu: any, id: string): boolean
			return string.find(menu_ids(menu), " " .. id .. " ", 1, true) ~= nil
		end
		local function starts(menu: any, prefix: string): boolean
			return string.find(menu_ids(menu), " " .. prefix, 1, true) ~= nil
		end
		-- The copy row's label, which names the held part (in the Copy
		-- submenu when there are two or more copies).
		local function copy_label(menu: any): string?
			for _, e in menu or {} do
				if type(e) == "table" and e.id == "copy" then return e.label end
				local inner = if type(e) == "table" and e.items ~= nil then copy_label(e.items) else nil
				if inner ~= nil then return inner end
			end
			return nil
		end
		root.lineage, root.omp_session, root.reports_to = { parent_session = "boss", parent_pane = 1, reports_to = "user", spawn_id = "s1", at = 1 }, "lead", "user"
		w3.lineage, w3.omp_session, w3.reports_to = { parent_session = "lead", parent_pane = 106, reports_to = "parent", spawn_id = "s2", at = 1 }, "w3", "parent"
		w2.snoozed = true
		local card = Fake.by_class(app_of(ctx), "ar-crew")[1]
		local head = Fake.by_key(card, "main").p.actions.menu
		local tabs = Fake.by_key(card, "crew-tabs")
		local worker, lead = Fake.by_key(tabs, "t101").p.actions.menu, Fake.by_key(tabs, "t106").p.actions.menu
		check("the crew header's menu names the lead and holds no member's own entries",
			head ~= nil and head[1].header == Menus.clip(root.title, "Crew") and has(head, "copy")
			and not starts(head, "crew-join") and not starts(head, "crew-leave") and not starts(head, "dismiss")
			and not starts(head, "copy-text") and not starts(head, "compact-open"))
		check("a worker's tab holds its own card's menu, less the crew's snooze",
			worker ~= nil and worker[1].header == Menus.clip(w3.title, "Agent") and has(worker, "dismiss=101")
			and has(worker, "crew-leave=101") and not starts(worker, "snooze") and not starts(worker, "wake"))
		check("the lead's tab offers the lead's own crew choice", lead ~= nil and has(lead, "crew-join=106"))
		check("the open tab's update part carries the picked member's menu",
			has(Fake.by_key(card, "member-info").p.actions.menu, "dismiss=101"))
		check("a snoozed worker: the header wakes the crew, no tab offers it",
			has(head, "wake=106") and not starts(worker, "wake") and not starts(lead, "wake"))
		check("each part of an open crew names itself in its copy row",
			copy_label(head) == "Copy header text" and copy_label(tabs.p.actions.menu) == "Copy tab row text"
			and copy_label(worker) == "Copy tab text")
		local was_open = ctx.ui.open
		ctx.ui.open = nil
		local shut = Fake.by_class(app_of(ctx), "ar-crew")[1]
		local closed_menu = shut.p.actions.menu
		check("a closed crew card carries the crew's menu over all of it",
			closed_menu ~= nil and closed_menu[1].header == Menus.clip(root.title, "Crew") and copy_label(closed_menu) == "Copy card text"
			and not starts(closed_menu, "dismiss") and not starts(closed_menu, "crew-"))
		check("a hold on a closed crew card's cache strip or header copies all of it",
			held(shut, Fake.by_key(shut, "cache")) == shut and held(shut, Fake.by_key(shut, "main")) == shut
			and string.find(copy_of(shut), root.title, 1, true) ~= nil)
		ctx.ui.open = was_open
		root.lineage, root.omp_session, root.reports_to = nil, nil, nil
		w3.lineage, w3.omp_session, w3.reports_to = nil, nil, nil
		w2.snoozed = nil
	end
	local trigger = Fake.by_key(Fake.by_key(crew_card, "main"), "count")
	check("header dots open the member list", Fake.act(trigger) == "info=crew-titles-106")
	ctx.ui.info = "crew-titles-106"
	local directory = Fake.by_class(app_of(ctx), "ar-crew-list")[1]
	for _, pane in crew.members do
		local tab = Fake.by_key(Fake.by_key(crew_card, "crew-tabs"), "t" .. pane)
		local close = Fake.by_key(tab, "close")
		check("only the selected tab has a close: " .. pane,
			if pane == 101 then Fake.act(close) == "sheet-close=101" else close == nil)
		local row = Fake.by_key(directory, "t" .. pane)
		local button = Fake.by_key(row, "close")
		check("the directory names and selects member " .. pane, Fake.text(Fake.by_key(row, "name")) == by_pane(ctx.list, pane).title
			and Fake.act(row) == "crew-pick=106:" .. pane)
		check("every directory row closes its own member, the lead's too: " .. pane, Fake.act(button) == "sheet-close=" .. pane)
	end
	local group = Fake.by_key(directory, "workers")
	check("the directory sets the lead's row apart: first, and its workers' rows in a group under it",
		Fake.has_class(Fake.by_key(directory, "t106"), "is-lead") and group ~= nil and Fake.by_key(group, "t106") == nil
		and Fake.by_key(group, "t101") ~= nil and Fake.by_key(group, "t104") ~= nil)
	check("the tabs set the lead's tab apart with a rule", Fake.by_key(Fake.by_key(crew_card, "crew-tabs"), "sep") ~= nil)
	ctx.ui.info = nil
	check("a crew counts once, in its card's lane", Top.counts(ctx.list).needs == #Model.lane(ctx.list, "needs")
		and Top.counts(ctx.list).working == #Model.lane(ctx.list, "working") and Top.counts(ctx.list).idle == #Model.lane(ctx.list, "idle"))
	local in_crews = ctx.list.facts.in_crews
	ctx.list.facts.in_crews = { needs = 0, working = 2, idle = 0 }
	local spill_tree = app_of(ctx)
	local spill = Fake.path(spill_tree, "main.app.body.lanes." .. STACK.working .. ".working.head.t.spill")
	check("the working header names the agents that work inside a crew card", spill ~= nil and spill.p.text == "+2 in crews")
	local half = Fake.path(spill_tree, "main.app.row.lane.working")
	local half_n = if half ~= nil then Fake.by_key(half, "n") else nil
	check("the lane toggle adds them to the working cards", half_n ~= nil and half_n.p.text == tostring(#Model.lane(ctx.list, "working")) .. "+2")
	ctx.list.facts.in_crews = in_crews
	local lamps = Fake.by_class(Fake.by_class(tree, "ar-crew-heading")[1], "ar-crew-dot")
	check("the crew header has a lamp per worker in its own lane, and no pointer row elsewhere", #lamps == 2
		and #Fake.by_class(tree, "ar-crew-pointer") == 0)
	-- A crew's lamps: a grid of one dot per worker up to 12, then one per state.
	do
		local function lamps_of(specs: { { any } }): any
			local agents, members, needs = { root }, { root.pane }, {}
			for i, spec in specs do
				local pane = 700 + i
				table.insert(agents, { pane = pane, title = "T" .. i .. ": Task", lane = spec[1], state = spec[2], reason = spec[3] })
				table.insert(members, pane)
				if spec[1] == "needs" then table.insert(needs, pane) end
			end
			local big = { root = root.pane, members = members, needs = needs, lane = "working", edges = {} }
			local fake = { list = { agents = agents }, settings = ctx.settings, ui = ctx.ui }
			return Crew.lamps(fake :: any, big :: any, {}, nil)
		end
		local WORKS, WAITS, IDLE = { "working", "working" }, { "working", "idle" }, { "idle", "idle" }
		local DONE, ASKS = { "needs", "idle", { kind = "done" } }, { "needs", "idle", { kind = "question" } }
		local function columns_of(tree: any): string
			local grid = Fake.by_class(tree, "ar-crew-grid")[1]
			return if grid ~= nil then string.match(grid.p.class, "is%-w(%d)") or "?" else "none"
		end
		local crew, bad, widths = {}, {}, {}
		for n = 1, 12 do
			crew[n] = WORKS
			local each = lamps_of(crew)
			if #Fake.by_class(each, "ar-crew-dot") ~= n or #Fake.by_class(each, "ar-crew-state") > 0 or Fake.text(each) ~= "" then table.insert(bad, n) end
			table.insert(widths, columns_of(each))
		end
		check("a crew of 1 to 12 workers has a dot per worker and no number", #bad == 0, table.concat(bad, " "))
		check("the dots grow as squares, then to three rows of four", table.concat(widths) == "122233333444", table.concat(widths))
		local asks = lamps_of({ WORKS, DONE, IDLE, ASKS })
		local order = {}
		for _, d in Fake.by_class(asks, "ar-crew-dot") do table.insert(order, string.match(d.p.class, "is%-(%a+)$") or "?") end
		check("the dots' order: the worker that asks, though the queue has the done one first, then done, working, idle",
			#Fake.by_class(asks, "is-kind") == 0 and table.concat(order, ",") == "needs,done,working,idle", table.concat(order, ","))
		local unread = lamps_of({ { "needs", "idle", { kind = "finished" } }, { "needs", "idle" } })
		check("a finished turn whose reason is not known yet is not done", #Fake.by_class(unread, "is-needs") == 2 and #Fake.by_class(unread, "is-done") == 0)
		table.insert(crew, WORKS)
		local alike = Fake.by_class(lamps_of(crew), "ar-crew-state")
		check("13 workers in one state share one dot with their count", #alike == 1 and Fake.text(alike[1]) == "13")
		local mixed = lamps_of({ IDLE, WAITS, WORKS, WORKS, ASKS, WORKS, DONE, WORKS, WORKS, WORKS, DONE, WORKS, WORKS, IDLE })
		local texts, titles = {}, {}
		for _, state in Fake.by_class(mixed, "ar-crew-state") do
			table.insert(texts, Fake.text(state))
			table.insert(titles, state.p.title)
		end
		check("a big mixed crew's dots: needs you, done, working, waiting, idle; no count of one", table.concat(texts, "|") == "|2|8||2", table.concat(texts, "|"))
		check("a state's dot names its workers", titles[5] == "T1: idle\nT14: idle" and titles[2] == "T7: done\nT11: done" and titles[4] == "T2: waiting")
	end
	Crew.choose(ctx.ui, ctx.list, 106, 106)
	check("choosing the root opens the crew and selects it", ctx.ui.open == 106 and ctx.ui.lane == "needs" and ctx.ui.crew_active == 106)
	Crew.choose(ctx.ui, ctx.list, 106, 101)
	ctx.ui.answers = { ["101"] = { id = "answer", question = "which?", step = "question", at = NOW, done = false } }
	Crew.clear(ctx.ui, ctx.list, 101)
	check("answer advances before the next list arrives", ctx.ui.crew_active == 104)
	crew.needs = { 104 }
	Crew.sync(ctx.ui, ctx.list)
	check("answer clears explicit pick and advances", ctx.ui.crew_pick[106] == nil and ctx.ui.crew_active == 104)
	-- The picked member's message prompt sits above its response, as on a
	-- plain card (lib/v_prompt.luau): the member's detail carries the turn's stream.
	ctx.detail = { pane = 104, cut = false, unavailable = false, pending = false,
		text = "The store review is still pending, so I cannot test the phone layout yet. Everything else is done.",
		stream = { items = {}, omitted = 0, whole = true, started = NOW - 60,
			prompt = '[simul_message id: h1; from: 101; title: ✓ FIXER 世界; reply: yes; re: -]\n<simul-message from-pane="101" kind="request">\nA request.\n\nRun the release tests.\n</simul-message>\nAnswer with simul_message(to="101", reply_to="h1", text=...).' } }
	local open_crew = Fake.by_class(app_of(ctx), "ar-crew")[1]
	local member_body = Fake.by_key(open_crew, "body-104")
	check("crew: the picked member's message prompt peeks above its response",
		member_body ~= nil and Fake.by_key(member_body, "p-prompt") ~= nil
			and Fake.text(Fake.by_key(Fake.by_key(open_crew, "p-prompt"), "meta")) == "✓ FIXER 世界 · 1m ago")
	crew.needs = { 101, 104 }
	ctx.ui.open = nil
	local closed = app_of(ctx)
	check("closed crew previews ask and more", string.find(Fake.text(Fake.by_class(closed, "ar-crew-preview")[1]), "+1 more", 1, true) ~= nil)
	-- A copy from any of the crew card's menus: one check, closed or open.
	-- The header's copies name the lead even while a worker is picked.
	check("a worker is picked for the copy checks", Crew.picked(ctx.ui, crew) ~= 106)
	local owner = "a106"
	ctx.copied = { [owner] = 1700000000000 }
	check("a copy from a closed crew card's menu pops its one check", #Fake.by_class(Fake.by_class(app_of(ctx), "ar-crew")[1], "ar-copied") == 1)
	ctx.ui.open = 106
	check("an open crew card shows the one check too, not two", #Fake.by_class(Fake.by_class(app_of(ctx), "ar-crew")[1], "ar-copied") == 1)
	ctx.copied = { a106 = 1700000000000, a101 = 1700000000500 }
	check("copies from two members' menus still show one check", #Fake.by_class(Fake.by_class(app_of(ctx), "ar-crew")[1], "ar-copied") == 1)
	ctx.copied = { [owner] = 1700000000000 }
	ctx.ui.open = nil
	-- A second copy is a new node (keyed by its stamp), so the pop restarts.
	local first_key = Fake.by_class(Fake.by_class(app_of(ctx), "ar-crew")[1], "ar-copied")[1].p.key
	ctx.copied = { [owner] = 1700000001600 }
	local second_key = Fake.by_class(Fake.by_class(app_of(ctx), "ar-crew")[1], "ar-copied")[1].p.key
	check("a second copy on the same row gets a new mark key", first_key ~= second_key)
	ctx.copied = nil
	-- The crew's line is the card's top edge, as on every other card, open or
	-- closed, and the member's own line does not draw a second one.
	for _, open in { 106, 0 } do
		ctx.ui.open = if open > 0 then open else nil
		local card = Fake.by_class(app_of(ctx), "ar-crew")[1]
		local lines = Fake.by_class(card, "ar-card-cache")
		check("crew: one cache line, the card's first child (" .. (if open > 0 then "open" else "closed") .. ")",
			#lines == 1 and card.c[1] == lines[1] and #Fake.by_class(Fake.by_key(card, "main"), "ar-card-cache") == 0)
	end
	crew.needs = {}
	w2.released, w2.unreported = true, true
	ctx.ui.open = nil
	check("closed crews keep Land out of the header", #Fake.by_class(app_of(ctx), "ar-crew-act") == 0)
	-- Members that share a tag get distinct names: a word only their own title
	-- holds; when one of them has none, all take a number in pane order.
	local twins = { agents = {
		{ pane = 1, title = "LEAD: Ship the release" }, { pane = 2, title = "LEAD: Ship the release" },
		{ pane = 3, title = "omp" }, { pane = 4, title = "omp" },
		{ pane = 5, title = "Fix the changelog links" }, { pane = 6, title = "Fix the changelog dates" },
		{ pane = 7, title = "W2: Check the package" },
	} }
	local twin_crew: any = { root = 1, members = { 1, 2, 3, 4, 5, 6, 7 }, needs = { 6 }, edges = {}, lane = "needs" }
	local tn = Crew.names(twins :: any, twin_crew)
	check("members that share a tag get distinct names", tn[1] == "LEAD 1" and tn[2] == "LEAD 2" and tn[3] == "omp 1" and tn[4] == "omp 2"
		and tn[5] == "Fix links" and tn[6] == "Fix dates" and tn[7] == "W2", table.concat({ tn[1], tn[2], tn[3], tn[4], tn[5], tn[6], tn[7] }, "|"))
	check("the tabs take the lead, then who needs you, then pane order", table.concat(Crew.order(twin_crew), ",") == "1,6,2,3,4,5,7")
	-- A word over 12 letters is never a name: the closed card's one-line
	-- preview puts the name before the question. The group never mixes a
	-- word and a number.
	local long = { agents = { { pane = 1, title = "LEAD: Ship" }, { pane = 2, title = "W1: " .. string.rep("W", 100) }, { pane = 3, title = "W1: tags" } } }
	local ln = Crew.names(long :: any, { root = 1, members = { 1, 2, 3 }, needs = {}, edges = {}, lane = "idle" } :: any)
	check("a long title word numbers the whole group", ln[2] == "W1 1" and ln[3] == "W1 2", tostring(ln[2]) .. "|" .. tostring(ln[3]))
	ctx.ui.open = 106
	Crew.choose(ctx.ui, ctx.list, 106, 104)
	local open_tree = app_of(ctx)
	local tab_label = Fake.text(Fake.by_key(Fake.by_key(open_tree, "crew-tabs"), "t104"))
	check("a released worker without a live parent has only its tab close", not string.find(string.lower(tab_label), "loose", 1, true)
		and Fake.act(Fake.by_key(Fake.by_key(open_tree, "t104"), "close")) == "sheet-close=104"
		and #Fake.by_class(open_tree, "ar-crew-act") == 0)
	ctx.ui.info = "crew-titles-106"
	check("no Land action without a live parent", #Fake.by_class(app_of(ctx), "ar-crew-act") == 0)
	ctx.ui.info = nil
	-- Land only while a live parent can take it, named by its own tag.
	root.omp_session = "lead"
	w2.lineage, w2.reports_to = { parent_session = "lead", parent_pane = 106, reports_to = "parent", spawn_id = "s", at = 1 }, "parent"
	check("the open card keeps Land out of the tabs and body", #Fake.by_class(app_of(ctx), "ar-crew-act") == 0)
	ctx.ui.info = "crew-titles-106"
	local members = Fake.by_class(app_of(ctx), "ar-crew-list")[1]
	check("the worker row names no state", not string.find(string.lower(Fake.text(Fake.by_key(members, "t104"))), "loose", 1, true))
	local landed = Fake.by_key(Fake.by_key(members, "t104"), "land")
	w2.unreported = nil
	check("a released worker that reported has no Land", Fake.by_key(Fake.by_key(Fake.by_class(app_of(ctx), "ar-crew-list")[1], "t104"), "land") == nil)
	ctx.ui.info = nil
	check("Land on the worker row targets that worker and names its parent", Fake.act(landed) == "crew-land=104"
		and string.find(landed.p.title, "Ask " .. Crew.short(root) .. " to land", 1, true) ~= nil)
	do
		local function worker()
			return Fake.by_class(app_of(ctx), "ar-crew")[1]
		end
		local function explains(node)
			local hint = Fake.by_key(node, "crew-hint")
			return hint ~= nil and string.find(Fake.text(hint), "reports to you", 1, true) ~= nil
		end
		w2.program, w2.prediction = "omp", "Check the package again."
		local predicted = worker()
		local field = Fake.by_key(Fake.by_key(predicted, "reply"), "editor")
		check("a prediction and the reporting change are visible together", field.p.text == w2.prediction and explains(predicted))
		local draft = ctx.ui.drafts["104"]
		Reply.clear(draft)
		local cleared = worker()
		check("clearing the prediction keeps its ghost and the reporting change", explains(cleared)
			and Fake.by_key(Fake.by_key(cleared, "reply"), "editor").p.placeholder == w2.prediction)
		local one_reply = Fake.by_key(cleared, "reply")
		check("one guess: take where the × was, and no next", Fake.act(Fake.by_key(one_reply, "take")) == "guess-take=104"
			and Fake.by_key(one_reply, "next") == nil and Fake.by_key(one_reply, "clear") == nil and Fake.by_key(one_reply, "send") == nil
			and Fake.has_class(one_reply, "has-clear") and not Fake.has_class(one_reply, "has-next"))
		w2.guesses = { w2.prediction, "Run the tests first.", "Ship it." }
		Reply.use_guess(draft)
		Reply.clear(Reply.draft(ctx.ui, w2, NOW))
		local stepped = Fake.by_key(worker(), "reply")
		local next_button = Fake.by_key(stepped, "next")
		check("more guesses: the × offers the next, with take and a quiet next where send was",
			Fake.by_key(stepped, "editor").p.placeholder == "Run the tests first." and Fake.act(Fake.by_key(stepped, "take")) == "guess-take=104"
			and Fake.act(next_button) == "guess-next=104" and Fake.has_class(stepped, "has-next")
			and string.find(Fake.text(next_button), "2/3", 1, true) ~= nil and next_button.p.title == "Next guess (3 of 3)")
		check("the next button owns its action rather than its keyboard overlay", Fake.act(Fake.by_key(Fake.by_key(next_button, "tap"), "editor")) == nil)
		Reply.use_guess(draft)
		local taken = Fake.by_key(worker(), "reply")
		check("taken: the guess fills the field with the × and send again", Fake.by_key(taken, "editor").p.text == "Run the tests first."
			and Fake.has_class(taken, "is-predicted") and Fake.by_key(taken, "take") == nil and Fake.by_key(taken, "next") == nil
			and Fake.act(Fake.by_key(taken, "clear")) == "clear=104")
		Reply.clear(draft)
		w2.guesses = nil
		ctx.ui.editing = 104
		Reply.replace(draft, "Try again")
		local typing = worker()
		check("typing hides quick replies but not the reporting change", Fake.by_key(typing, "quick") == nil and explains(typing))
		for _, command in { "/compact", "? what changed?" } do
			Reply.replace(draft, command)
			check("no crew change for " .. command, not explains(worker()))
		end
		ctx.ui.editing, w2.prediction, ctx.ui.drafts["104"] = nil, nil, nil
	end
	w2.released, w2.lineage, w2.reports_to, root.omp_session = nil, nil, nil, nil
	check("a worker the lead still needs has no reporting hint", Fake.by_key(app_of(ctx), "crew-hint") == nil)
	-- Nobody needs you: a closed crew's line is the lead's step, or whom it waits on.
	ctx.ui.open = nil
	root.state, root.progress = "working", { done = 1, total = 3, current = "Draft the changelog" }
	check("a closed crew with no need shows the lead's step", string.find(Fake.text(Fake.by_class(app_of(ctx), "ar-crew-preview")[1]), "Draft the changelog", 1, true) ~= nil)
	root.state, root.progress, w2.lane = "idle", nil, "working"
	check("an idle lead that waits for nothing has no line for a working worker", #Fake.by_class(app_of(ctx), "ar-crew-preview") == 0)
	ctx.list.crews[1].edges = { { from = 106, to = w2.pane, at = 1, awaits = true } }
	local owed = Fake.by_class(app_of(ctx), "ar-crew-preview")[1]
	check("an idle lead shows the task of a worker it waits on", Fake.text(owed) == w2.title and Fake.by_key(owed, "wait") == nil and #Fake.by_class(owed, "ar-crew-dot") == 1, Fake.text(owed))
	w2.progress = { done = 1, total = 5, current = "Run the unit tests" }
	owed = Fake.by_class(app_of(ctx), "ar-crew-preview")[1]
	check("a worker's open to-do and its count are its line", Fake.text(owed) == "Test: Run the unit tests 1/5", Fake.text(owed))
	w2.progress, w2.tool = nil, { name = "read", target = "/w/a.luau" }
	owed = Fake.by_class(app_of(ctx), "ar-crew-preview")[1]
	check("a worker with no to-do shows its last step", Fake.text(owed) == "Test: Reading a.luau", Fake.text(owed))
	w2.tool = nil
	do
		local Crew = require("../lib/v_crew")
		local before, w2_title = Crew.MEMBER_LINES, w2.title
		Crew.MEMBER_LINES = 1
		local crew = ctx.list.crews[1]
		local extra = by_pane(ctx.list, 105)
		local members, lane, edges = crew.members, extra.lane, crew.edges
		crew.members, extra.lane = table.clone(members), "working"
		if table.find(crew.members, 105) == nil then table.insert(crew.members, 105) end
		crew.edges = { edges[1], { from = 106, to = 105, at = 1, awaits = true } }
		local short = Fake.by_class(app_of(ctx), "ar-crew-preview")[1]
		check("past the most lines the last one counts the rest", #Fake.by_class(short, "ar-crew-dot") == 1 and string.find(Fake.text(short), "+1 more", 1, true) ~= nil
			and Fake.by_class(short, "ar-crew-more")[1].p.title == Crew.short(extra), Fake.text(short))
		w2.title, extra.title = extra.title, extra.title
		Crew.MEMBER_LINES = 3
		local twins = Fake.by_class(app_of(ctx), "ar-crew-ask")
		check("two workers with one title keep their own names", #twins == 2 and Fake.text(twins[1]) ~= Fake.text(twins[2]), Fake.text(twins[1]))
		w2.title = w2_title
		crew.members, extra.lane, crew.edges, Crew.MEMBER_LINES = members, lane, edges, before
	end
	-- The star on the crew's mark: it moves while any member works.
	local function star(): string
		local spin = Fake.by_key(Fake.by_class(app_of(ctx), "ar-crew-heading")[1], "spin")
		return if spin == nil then "none" else (if #Fake.by_class(spin, "ar-still") > 0 then "still" else "moves") .. " " .. spin.p.title
	end
	local w2_state, w2_tool, w2_step = w2.state, w2.tool, w2.step
	w2.state, w2.tool, w2.step = "working", nil, nil
	check("crew star: it moves for a worker while the lead's turn is over", star() == "moves Working: Test", star())
	root.state, root.tool, root.step = "working", { name = "wait" }, { waits = { subagents = {}, jobs = {}, reply = true, from = { w2.pane } } }
	root.progress = { done = 1, total = 3, current = "Collect the checks" }
	check("crew star: it moves for a worker while the lead waits", star() == "moves Working: Test", star())
	local line = Fake.by_class(app_of(ctx), "ar-crew-preview")[1]
	check("a waiting lead's line keeps its to-do, then names whom it waits for",
		string.find(Fake.text(Fake.by_class(line, "ar-crew-ask")[1]), "Collect the checks", 1, true) ~= nil and Fake.by_key(line, "wait") == nil and #Fake.by_class(line, "ar-crew-line") == 2 and string.find(Fake.text(line), w2.title, 1, true) ~= nil, Fake.text(line))
	w2.tool, w2.step = { name = "wait" }, { waits = { subagents = {}, jobs = { { name = "npm test", status = "running" } } } }
	check("crew star: it stands still when every member waits", star() == "still Waiting: Parse, Test", star())
	check("a worker in a wait call is a ring", #Fake.by_class(Fake.by_class(app_of(ctx), "ar-crew-grid")[1], "is-waits") == 1)
	w2.step = { waits = { subagents = { { name = "Unit", state = "running", doing = "Running tests" } }, jobs = {} } }
	check("a worker that works through a subagent is a filled dot, and moves the star", star() == "moves Working: Test"
		and #Fake.by_class(Fake.by_class(app_of(ctx), "ar-crew-grid")[1], "is-waits") == 0, star())
	root.step.waits.subagents = { { name = "Scan", state = "running", doing = "Reading a.luau" } }
	check("a lead's line shows its subagent's step", Fake.text(Fake.by_key(Fake.by_class(app_of(ctx), "ar-crew-preview")[1], "wait")) == "Reading a.luau")
	root.step.waits.subagents = {}
	w2.step = { waits = { subagents = {}, jobs = { { name = "npm test", status = "running" } } } }
	root.state, root.parked_state, root.tool = "parked", "working", { name = "edit" }
	check("crew star: a parked lead that works moves it", star() == "moves Working: Parse", star())
	root.tool = { name = "wait" }
	local far = Fake.by_class(app_of(ctx), "ar-crew-preview")[1]
	check("a parked lead that waits keeps its to-do, and its worker says what it waits for", string.find(Fake.text(far), "Test: npm test", 1, true) ~= nil
		and string.find(Fake.text(Fake.by_class(far, "ar-crew-ask")[1]), "Collect the checks", 1, true) ~= nil)
	root.state, root.parked_state = "working", nil
	w2.tool, w2.step, w2.lane, w2.reason = nil, nil, "needs", { kind = "midturn", source = "signal", at = NOW - 5 }
	check("crew star: a worker that needs you and works on moves it", star() == "moves Working: Test", star())
	w2.state, w2.tool, w2.step, w2.lane, w2.reason = w2_state, w2_tool, w2_step, "working", nil
	-- The lead waits for a job; another member's question names nobody.
	root.step = { waits = { subagents = {}, jobs = { { name = "Builds the app", status = "running" } } } }
	ctx.list.crews[1].edges = { { from = 104, to = w2.pane, at = 1, awaits = true } }
	line = Fake.by_class(app_of(ctx), "ar-crew-preview")[1]
	check("a waiting lead's line names no agent that another member waits for", Fake.text(Fake.by_key(line, "wait")) == "Builds the app", Fake.text(line))
	root.state, root.tool, root.step, root.progress = "idle", nil, nil, nil
	ctx.list.crews[1].edges = {}
	-- A one-line idle row keeps its mark after the title.
	local ictx = ctx_of({ lane = "idle" })
	local row, parent = by_pane(ictx.list, 109), by_pane(ictx.list, 101)
	parent.omp_session = "p"
	row.omp_session, row.reports_to = "r", "user"
	row.lineage = { parent_session = "p", parent_pane = 101, reports_to = "user", spawn_id = "s", at = 1 }
	check("a one-line idle row ends with its parent's mark", Fake.by_key(card_of(app_of(ictx), row), "origin") ~= nil)
	parent.title = "note: fix the build"
	local origin = Fake.by_key(card_of(app_of(ictx), row), "origin")
	check("a parent's mark keeps the lowercase colon title, clipped like the widget",
		origin ~= nil and Fake.text(origin) == "note: fix the…")
	parent.title = "\u{2605} SHIP: Publish the release"
	origin = Fake.by_key(card_of(app_of(ictx), row), "origin")
	check("a parent's mark uses a parsed uppercase tag without its icon",
		origin ~= nil and Fake.text(origin) == "SHIP")
end

-- Find's History: the pane's size comes from the client that used it last,
-- so the tree must not depend on it. With a lane other than Idle on view the
-- section is drawn under Idle for a wide screen and under that lane for a
-- narrow one (lanes.css shows one); a lane whose only rows are the narrow
-- copy keeps its empty state for a wide screen.
do
	local function history_ctx(cols, rows)
		local ctx = ctx_of({ lane = "working" })
		local agents = {}
		for _, agent in ctx.list.agents do
			if agent.lane ~= "working" then table.insert(agents, agent) end
		end
		ctx.list.agents = agents
		ctx.ui.settings_cols, ctx.ui.settings_rows = cols, rows
		ctx.closed = { on = true, all = { { file = "/s/old.jsonl", at = NOW - 60, cwd = "/home/p/alpha", title = "Old work", hay = "old work" } } }
		return ctx
	end
	local function lane_of(root, lane)
		return Fake.find(root, function(n) return Fake.has_class(n, "ar-lane") and Fake.has_class(n, "is-" .. lane) end)
	end
	local function heads(node, class)
		return #Fake.all(node, function(n) return Fake.has_class(n, "ar-hist-head") and Fake.has_class(n, class) end)
	end
	local mac, phone = app_of(history_ctx(160, 48)), app_of(history_ctx(46, 40))
	check("History draws the same tree at a Mac's and a phone's size", Fake.text(mac) == Fake.text(phone)
		and #Fake.by_class(mac, "is-hist-narrow") == #Fake.by_class(phone, "is-hist-narrow"))
	local idle, working = lane_of(mac, "idle"), lane_of(mac, "working")
	check("History sits under Idle for a wide screen and under the lane on view for a narrow one",
		heads(idle, "is-hist-wide") == 1 and heads(working, "is-hist-narrow") == 1 and heads(idle, "is-hist-narrow") == 0)
	local empty = Fake.find(working, function(n) return Fake.has_class(n, "ar-empty-wide") end)
	check("a lane with only the narrow History keeps its empty state for a wide screen",
		Fake.has_class(working, "is-empty-wide") and not Fake.has_class(working, "is-empty")
			and empty ~= nil and Fake.has_class(empty, "is-hist-wide")
			and Fake.find(empty, function(n) return n.p.role == "ar.native-empty" end) ~= nil)
	local on_idle = history_ctx(160, 48)
	on_idle.ui.lane = "idle"
	local root = app_of(on_idle)
	check("with Idle on view History is drawn once, for every width",
		#Fake.by_class(root, "ar-hist-head") == 1 and #Fake.by_class(root, "is-hist-wide") == 0 and #Fake.by_class(root, "is-hist-narrow") == 0)
end

-- A closed card's menu sits on all of it, so Tern's copy takes the whole card
-- wherever you hold it, without the box it keeps hidden (lib/scroll_memory.luau).
do
	local Memory = require("../lib/scroll_memory")
	local Prompt = require("../lib/v_prompt")
	local History = require("../lib/v_history")
	local holder, conversation = {}, nil
	local function card_101(open: number?)
		local ctx = ctx_of({ open = open, cursor = { needs = 101 } })
		ctx.ui.history, ctx.open_path = conversation, "a101"
		if open == 101 then
			ctx.detail = { pane = 101, text = "KEPT: only the hidden box draws this.", stream = { items = {}, omitted = 0, whole = true, started = NOW - 60 } }
		end
		Prompt.begin()
		ctx.scroll_memory = Memory.begin(holder, ctx)
		local card = card_of(app_of(ctx), by_pane(ctx.list, 101))
		conversation = ctx.ui.history
		return card
	end

	local open = card_101(101)
	-- You read on in it, so it has a place to keep.
	History.scrolled({ history = conversation }, { pane = 101 } :: any, { top = 300, content = { h = 1000 }, view = { h = 300 } }, "a101.body.inner")
	check("an open card's parts keep their own named copy rows",
		open.p.actions == nil and copy_row(Fake.by_key(open, "main").p.actions.menu).label == "Copy header text"
			and copy_row(Fake.by_key(open, "cache").p.actions.menu).label == "Copy cache line text")

	local closed = card_101(nil)
	local kept = Fake.by_key(closed, "body")
	local strip = Fake.by_key(closed, "cache")
	local target = held(closed, strip)
	check("a hold on a closed card's cache strip opens the card's menu",
		target == closed and copy_row(closed.p.actions.menu).label == "Copy card text")
	check("a hold on its header opens the same menu", held(closed, Fake.by_key(Fake.by_key(closed, "main"), "head")) == closed)
	local copy = copy_of(closed)
	check("Copy card text takes the title and the text, not the hidden box's reply",
		kept ~= nil and kept.p.hidden == true and string.find(Fake.text(kept), "KEPT:", 1, true) ~= nil
			and string.find(copy, "Pick a migration path", 1, true) ~= nil and string.find(copy, "keep both readers for a week?", 1, true) ~= nil
			and string.find(copy, "KEPT:", 1, true) == nil, copy)
end

-- The reply field's marks (lib/composer_mark.luau) on a card: where each sits,
-- what the field says, and that no state adds a row to the card.
do
	local RC = require("../lib/rewind_card")
	local ASKS = "Compact context when it can send"
	-- Card 101 open. `setup` changes the agent or the draft before the draw.
	local function drawn(setup: ((any, any, any) -> ())?, editing: boolean?): (any, any, any, any)
		local ctx = ctx_of({ open = 101, editing = if editing then 101 else nil })
		local agent = by_pane(ctx.list, 101)
		local draft = Reply.draft(ctx.ui, agent, NOW)
		if setup ~= nil then
			setup(ctx, draft, agent)
		end
		local card = card_of(app_of(ctx), agent)
		return card, Fake.by_key(card, "reply"), ctx, draft
	end
	local function waits(ctx)
		ctx.ui.after_dialog = { ["101"] = { act = "cmd", value = "101:compact", label = "Compact context", at = NOW } }
	end
	local function failed(draft)
		draft.state, draft.detail, draft.failed_at = "not_sent", "not sent: the agent changed", NOW
	end

	-- A failure or a warning takes the ×'s place; its tap gives the × back.
	for _, case in {
		{ "a failed send", function(_ctx, draft) fill(draft, "continue"); failed(draft) end },
		{ "an unconfirmed delivery", function(_ctx, draft) fill(draft, "continue"); draft.state = "unconfirmed" end },
		{ "an armed gate", function(_ctx, draft) fill(draft, "continue"); Reply.arm(draft, "continue", "Runs code: send again to run it") end },
	} do
		local _, reply, ctx = drawn(case[2])
		local mark = Fake.by_key(reply, "mark")
		check(case[1] .. " puts its mark where the × was", mark ~= nil and not Fake.has_class(mark, "is-aside") and Fake.by_key(reply, "clear") == nil
			and Fake.has_class(reply, "has-clear") and string.match(Fake.act(Fake.by_key(reply, "send")) or "", if case[1] == "an armed gate" then "^send=101@%d+$" else "^send=101$") ~= nil)
		Mark.tap(ctx.ui, 101, string.match(Fake.act(mark), "^mark=101:(.+)$"), NOW * 1000)
		local after = Fake.by_key(card_of(app_of(ctx), by_pane(ctx.list, 101)), "reply")
		check("a tap on the mark of " .. case[1] .. " gives the × back, with the text kept", Fake.by_key(after, "mark") == nil
			and Fake.act(Fake.by_key(after, "clear")) == "clear=101" and Fake.by_key(after, "editor").p.text == "continue")
	end

	local _, resent = drawn(function(_ctx, draft)
		fill(draft, "continue")
		draft.resend = { prompt = "continue", turn = NOW - 60, before = { text = "" } }
		failed(draft)
	end)
	local aside = Fake.by_key(resent, "mark")
	check("with a resend the × keeps its place and the mark sits beside it", Fake.act(Fake.by_key(resent, "clear")) == "resend-cancel=101"
		and aside ~= nil and Fake.has_class(aside, "is-aside") and Fake.has_class(resent, "has-clear") and Fake.has_class(resent, "has-aside"))

	-- A wait or an info mark: its words stand in the empty field.
	local _, empty = drawn(waits)
	local lead = Fake.by_key(empty, "mark")
	check("an empty field shows the waiting mark's words as its placeholder", Fake.by_key(empty, "editor").p.placeholder == ASKS
		and lead ~= nil and not Fake.has_class(lead, "is-aside") and Fake.has_class(empty, "has-words") and Fake.has_class(empty, "has-clear")
		and Fake.by_key(empty, "note") == nil)
	local _, told = drawn(function(_ctx, draft) draft.state, draft.detail = "sent", "omp opened Models in its pane" end)
	check("an empty field shows a sent command's words as its placeholder", Fake.by_key(told, "editor").p.placeholder == "omp opened Models in its pane"
		and Fake.has_class(told, "has-words"))
	local _, typed = drawn(function(ctx, draft) waits(ctx); fill(draft, "continue") end)
	local beside = Fake.by_key(typed, "mark")
	check("with typed text the × keeps its place and the waiting mark sits beside it", Fake.act(Fake.by_key(typed, "clear")) == "clear=101"
		and beside ~= nil and Fake.has_class(beside, "is-aside") and Fake.has_class(typed, "has-aside") and not Fake.has_class(typed, "has-words"))
	local _, offered = drawn(function(ctx, draft, agent)
		waits(ctx)
		agent.prediction = "Run the tests."
		Reply.draft(ctx.ui, agent, NOW)
		Reply.clear(draft)
	end)
	local second = Fake.by_key(offered, "mark")
	check("with an offered guess the take button and the guess stay, and the mark sits beside them", Fake.act(Fake.by_key(offered, "take")) == "guess-take=101"
		and Fake.by_key(offered, "editor").p.placeholder == "Run the tests." and second ~= nil and Fake.has_class(second, "is-aside")
		and not Fake.has_class(offered, "has-words"))

	-- The mark takes the keyboard's overlay only in a field already in use, so
	-- a tap on it in a card you read never raises the phone's keyboard.
	local function reading(editing: boolean): (any, any)
		local _, reply = drawn(function(ctx, draft) waits(ctx); fill(draft, "continue") end, editing)
		return Fake.by_key(reply, "mark"), Fake.by_key(reply, "clear")
	end
	local mark, clear = reading(false)
	check("a mark in a field not in use has no keyboard overlay, the × has one", Fake.by_key(mark, "tap") == nil and Fake.by_key(clear, "tap") ~= nil)
	mark, clear = reading(true)
	check("a mark in the field in use has the overlay too", Fake.by_key(Fake.by_key(mark, "tap"), "editor") ~= nil and Fake.by_key(clear, "tap") ~= nil)

	-- No state adds a row: the card has the parts of a card with a plain draft,
	-- and the reply node no stack. A held cold send: cold_controller.test.luau.
	local function parts(card): string
		local keys = {}
		for _, child in card.c do
			-- The note has no height: it hangs over the text's end.
			if child.p.class ~= "ar-reply-note" then table.insert(keys, tostring(child.p.key)) end
		end
		return table.concat(keys, ",")
	end
	local function asleep(agent)
		agent.sleep = "asleep"
	end
	local bad = {}
	for _, case in {
		{ "armed", "Runs code: send again to run it", function(_ctx, draft) fill(draft, "continue"); Reply.arm(draft, "continue", "Runs code: send again to run it") end },
		{ "state", "Not sent: the agent changed", function(_ctx, draft) fill(draft, "continue"); failed(draft) end },
		{ "unsure", "Delivery not confirmed", function(_ctx, draft) fill(draft, "continue"); draft.state = "unconfirmed" end },
		{ "rewind", "Not undone: the session moved on", function() RC.undos[101] = { at = NOW, cause = "Not undone: the session moved on", cause_at = NOW } end },
		{ "role", "Role not switched: omp did not take the model-cycle key", function(ctx) ctx.ui.role_refused = { pane = 101, text = "Role not switched: omp did not take the model-cycle key", at = NOW, seen = "" } end },
		{ "wake", "Waking the agent", function(_ctx, draft) draft.state, draft.sent_text = "sending", "continue" end, asleep },
		{ "send", "Compacting context in the background…", function(_ctx, draft) draft.state, draft.sent_text, draft.detail = "confirming", "/handoff", "Compacting context in the background…" end },
		{ "rewinding", "Rewinding", function() RC.goings[101] = { id = "r1", user = true } end },
		{ "after", ASKS, waits },
		{ "sent", "omp opened Models in its pane", function(_ctx, draft) draft.state, draft.detail = "sent", "omp opened Models in its pane" end },
	} do
		local plain = drawn(function(_ctx, _draft, agent)
			if case[4] ~= nil then case[4](agent) end
		end)
		local card, reply = drawn(function(ctx, draft, agent)
			if case[4] ~= nil then case[4](agent) end
			case[3](ctx, draft)
		end)
		local shown = Fake.by_key(reply, "mark")
		if shown == nil or shown.p.title ~= case[2] or Fake.by_key(reply, "queue") ~= nil or parts(card) ~= parts(plain) then
			table.insert(bad, case[1] .. " " .. parts(card) .. " " .. tostring(shown and shown.p.title))
		end
		RC.undos[101], RC.goings[101] = nil, nil
	end
	check("no state of the field adds a row to the card: each is a mark in it", #bad == 0, table.concat(bad, "; "))

	-- A gated quick reply goes on its second tap, so the note leaves the row free.
	local gated = drawn(function(_ctx, draft) Reply.arm(draft, "!ls", "Runs code: send again to run it") end)
	local said_at, ctx_at, quick_at = 0, 0, 0
	for i, child in gated.c do
		if child.p.class == "ar-reply-note" then said_at = i elseif child.p.key == "ctx" then ctx_at = i elseif child.p.key == "quick" then quick_at = i end
	end
	check("a gate's note hangs above the context line, off the quick replies", said_at > 0 and ctx_at == said_at + 1 and quick_at > ctx_at)

	-- Undo of a rewind from the card is a button inside the field.
	local function undoable()
		RC.undos[101] = { at = NOW - 10, nonce = "n1" }
	end
	local _, offer = drawn(undoable)
	local undo = Fake.by_key(offer, "undo")
	check("an empty field offers Undo where the × sits, with no words and no ×", undo ~= nil and Fake.act(undo) == "rwp-undo=101"
		and undo.p.title == "Undo the rewind" and Fake.has_class(undo, "is-undo") and not Fake.has_class(undo, "is-aside")
		and Fake.by_key(offer, "clear") == nil and Fake.by_key(offer, "mark") == nil and Fake.has_class(offer, "has-clear"))
	local _, returned = drawn(function(_ctx, draft) undoable(); fill(draft, "fix the bug") end)
	undo = Fake.by_key(returned, "undo")
	check("with the returned message in the field Undo sits beside the ×", undo ~= nil and Fake.has_class(undo, "is-aside")
		and Fake.act(Fake.by_key(returned, "clear")) == "clear=101" and Fake.has_class(returned, "has-aside"))
	local _, both = drawn(function(ctx, draft) undoable(); waits(ctx); fill(draft, "fix the bug") end)
	check("a mark beside the × wins the place, and Undo waits", Fake.by_key(both, "mark") ~= nil and Fake.by_key(both, "undo") == nil)
	RC.undos[101] = nil
end

--- The arrow carries the field's own send only: another message that flies or
--- waits on the cold cache shows on its own mark.
do
	local V = require("../lib/v_cold")
	local function drawn(setup: (any, any) -> ()): (any, any, any)
		local ctx = ctx_of({ open = 101, editing = 101 })
		local agent = by_pane(ctx.list, 101)
		local draft = Reply.draft(ctx.ui, agent, NOW)
		fill(draft, "my unsent notes")
		setup(ctx, draft)
		local reply = Fake.by_key(card_of(app_of(ctx), agent), "reply")
		return Fake.by_key(reply, "send"), Fake.by_key(reply, "mark"), reply
	end
	local send, mark = drawn(function(ctx, draft) Reply.action(ctx.ui, draft, 3, NOW, "(a) Ship it") end)
	check("another message on its way leaves the arrow still, which says why it waits", not Fake.has_class(send, "is-flying")
		and Fake.has_class(send, "is-off") and Fake.act(send) == nil and send.p.title == "The last send is still on its way", send.p.class .. " " .. send.p.title)
	check("and shows on its own mark", mark ~= nil and mark.p.title == "Sending", mark and mark.p.title)
	send = drawn(function(ctx, draft)
		draft.stopping, draft.sent_text, draft.beside = true, "(a) Ship it", true
	end)
	check("a text held to go after a stop is on the arrow, also after a quick reply", Fake.has_class(send, "is-flying"), send.p.class)

	local step, waiting, own = V.step, V.waiting, V.own
	local STEP = { glyph = "shrink", label = "Snapcompact, then your message", id = "held-1" }
	for _, case in { { "step", STEP.label }, { "wait", "Another message waits to go" } } do
		V.step = function() return if case[1] == "step" then STEP else nil end
		V.waiting = function() return case[1] == "wait" end
		send, mark = drawn(function() end)
		check("a held quick reply's " .. case[1] .. " is not on your unsent text's arrow", not Fake.has_class(send, "is-flying") and Fake.act(send) == nil, send.p.title)
		check("and has its mark: " .. case[1], mark ~= nil and mark.p.title == case[2], mark and mark.p.title)
		V.own = function() return true end
		send = drawn(function() end)
		check("your own held message's " .. case[1] .. " stays on the arrow", Fake.has_class(send, "is-flying"), send.p.class)
		V.own = own
	end
	V.step = function() return nil end
	V.waiting = function() return true end
	send, mark = drawn(function(_ctx, draft) fill(draft, "") end)
	check("a quick reply that waits with an empty field has a mark", mark ~= nil and mark.p.title == "Another message waits to go", mark and mark.p.title)
	send = drawn(function(_ctx, draft) draft.resend = { prompt = "Go", turn = "t", before = { buf = { text = "" } } } end)
	check("beside an edit of a sent message the tip says why Send is off", Fake.act(send) == nil and send.p.title == "Another message waits to go", send.p.title)
	V.step, V.waiting = step, waiting
end

-- Return follows the confirmation cursor. Escape always cancels.
do
	local Route = require("../lib/route")
	local Sheets = require("../lib/v_sheets")
	local ctx = ctx_of({ open = 101 })
	ctx.ui.sheet = Route.sheet("close", 101)
	local function has_cap(button, key)
		return Fake.find(button, function(n)
			return n.k == "kbd" and #n.p.keys == 1 and n.p.keys[1] == key
		end) ~= nil
	end
	for _, selected in { "confirm", "cancel" } do
		local foot = Fake.by_key(Sheets.render(ctx), "foot")
		local cancel, confirm = Fake.by_key(foot, "cancel"), Fake.by_key(foot, "confirm")
		check("Return follows the cursor on " .. selected,
			Fake.has_class(Fake.by_key(foot, selected), "is-cursor")
				and has_cap(cancel, "⏎") == (selected == "cancel") and has_cap(confirm, "⏎") == (selected == "confirm"))
		check("Escape still cancels with the cursor on " .. selected, has_cap(cancel, "esc") and not has_cap(confirm, "esc"))
		Route.toggle(ctx.ui.sheet)
	end
	ctx.ui.sheet = Route.sheet("restart")
	Route.extra(ctx.ui.sheet).targets = {}
	for _, position in { "initial", "switched" } do
		local foot = Fake.by_key(Sheets.render(ctx), "foot")
		local cancel = Fake.by_key(foot, "cancel")
		check("nothing can restart: Return and Escape both cancel (" .. position .. ")",
			Route.outcome(ctx.ui.sheet, ctx.list) == nil and Fake.by_key(foot, "confirm") == nil
				and Fake.has_class(cancel, "is-cursor") and has_cap(cancel, "⏎") and has_cap(cancel, "esc"))
		Route.toggle(ctx.ui.sheet)
	end
end

--- A message omp never took stays readable on a card with no reply area, and
--- the close sheet counts it.
do
	local ctx = ctx_of({ open = 101 })
	local agent = by_pane(ctx.list, 101)
	local draft = Reply.draft(ctx.ui, agent, NOW)
	draft.flights = {
		{ id = "a", text = "also update the changelog", state = "queued", mode = "follow_up", at = NOW },
		{ id = "b", text = "and the readme", state = "unconfirmed", detail = "Delivery not confirmed", at = NOW },
	}
	local working = card_of(app_of(ctx), agent)
	check("a card with a field keeps its queue rows", Fake.by_key(working, "queue") ~= nil and Fake.by_key(Fake.by_key(working, "reply"), "queue") ~= nil)
	agent.state, agent.dialog = "exited", nil
	local card = card_of(app_of(ctx), agent)
	local rows = Fake.by_key(card, "queue")
	local acts = if rows ~= nil then table.concat(acts_under(rows), " ") else ""
	check("an exited card shows each message omp never took, to copy or drop", rows ~= nil and Fake.by_key(card, "reply") == nil
		and string.find(text_of(rows), "also update the changelog", 1, true) ~= nil and string.find(text_of(rows), "Delivery not confirmed", 1, true) ~= nil
		and acts == "copy-row=101:b unqueue=101:b copy-row=101:a unqueue=101:a", acts)

	local flights: any = ctx.ui.drafts["101"].flights
	flights[2].console = { id = "c1", text = flights[2].text }
	local covered = text_of(Fake.by_key(card_of(app_of(ctx), agent), "queue"))
	flights[2].console = nil
	check("a row does not show what was typed for a console", string.find(covered, "and the readme", 1, true) == nil and string.find(covered, "Text typed for a console", 1, true) ~= nil, covered)

	local Sheets = require("../lib/v_sheets")
	ctx.ui.sheet = { kind = "close", pane = 101, sel = 1, cancel = false, title = "agent", identity = { pane = 101 } }
	local sheet = Sheets.render(ctx)
	check("the close sheet counts unsent messages", sheet ~= nil and string.find(text_of(sheet), "2 waiting messages are deleted with it", 1, true) ~= nil,
		sheet and text_of(sheet))
	ctx.ui.sheet = { kind = "close", sel = 1, cancel = false, title = "crew", members = {
		{ identity = { pane = 101, state = "idle" }, title = "with messages" }, { identity = { pane = 104, state = "idle" }, title = "with none" } } } :: any
	local crew = Sheets.render(ctx)
	local one, none = Fake.by_key(crew, "member-101"), Fake.by_key(crew, "member-104")
	ctx.ui.drafts["104"] = { pane = 104, identity = { pane = 104 }, state = "draft", buf = { text = "go on", cursor = 5 }, predicted = "go on" } :: any
	check("omp's guess is no draft of yours", string.find(text_of(Fake.by_key(Sheets.render(ctx), "member-104")), "Draft", 1, true) == nil)
	ctx.ui.drafts["104"] = nil
	check("the crew's close sheet counts each agent's", one ~= nil and none ~= nil and string.find(text_of(one), "2 waiting messages", 1, true) ~= nil
		and string.find(text_of(none), "waiting", 1, true) == nil, crew and text_of(crew))
end


-- The hovercard draws LIMIT.subagents rows: a failed one is never cut, and the
-- header and pill count all, with + where the writer's list was cut.
do
	local Stream = require("../lib/v_stream")
	local subs, jobs = {}, { { id = "A12", kind = "task", label = "A12", status = "failed", started = NOW - 30, ended = NOW - 20 } }
	for i = 1, 12 do subs[i] = { name = "A" .. i, state = if i == 12 then "done" else "running", started = NOW - 40 } end
	local c = ctx_of({ open = 105, cursor = { working = 105 }, detail = {
		pane = 105, cut = false, unavailable = false, pending = false, tasks = {}, subagents = subs, jobs = jobs,
		subs_cut = { maybe = true },
		stream = { items = {}, omitted = 0, whole = true, prompt = "Go.", started = NOW - 60 },
	} })
	Stream.pick(c.ui, "105:activity")
	local card = card_of(app_of(c), by_pane(c.list, 105))
	local panel = Fake.by_key(card, "hc")
	local rows = Fake.by_class(panel, "ar-s-hub-row")
	check("stream: at most LIMIT.subagents rows, the failed one among them", #rows == C.LIMIT.subagents and Fake.by_key(panel, "aA1212") ~= nil, tostring(#rows))
	check("stream: the rows left out are counted", string.find(text_of(panel), "4+ more", 1, true) ~= nil, text_of(panel))
	check("stream: the pill and header count all", Fake.text(Fake.by_key(card, "s-activity")) == "11+" and string.find(text_of(panel), "11+ subagents · 0 jobs running", 1, true) ~= nil, text_of(panel))
end

-- Jobs with no subagent row: the counts of the cut lists still show, and the
-- jobs group says how many it left out; "0+" is never said.
do
	local Stream = require("../lib/v_stream")
	local function panel_of(subs, jobs, cut): (any, any)
		local c = ctx_of({ open = 105, cursor = { working = 105 }, detail = {
			pane = 105, cut = false, unavailable = false, pending = false, tasks = {}, subagents = subs, jobs = jobs, subs_cut = cut,
			stream = { items = {}, omitted = 0, whole = true, prompt = "Go.", started = NOW - 60 },
		} })
		Stream.pick(c.ui, "105:activity")
		local card = card_of(app_of(c), by_pane(c.list, 105))
		return card, Fake.by_key(card, "hc")
	end
	local jobs = {}
	for i = 1, 8 do jobs[i] = { id = "bg_" .. i, kind = "bash", label = "make", status = "running", started = NOW - 9 } end
	local card, panel = panel_of(nil, jobs, { other = 15 })
	check("stream: jobs with no subagent count the ones left out", Fake.text(Fake.by_key(card, "s-activity")) == "15"
		and string.find(text_of(panel), "15 jobs running", 1, true) ~= nil and string.find(text_of(panel), "7 more", 1, true) ~= nil, text_of(panel))
	local subs, tasks = {}, {}
	for i = 1, 12 do
		subs[i] = { name = "A" .. i, state = "running", started = NOW - 40 }
		tasks[i] = { id = "A" .. i, kind = "task", label = "A" .. i, status = "running" }
	end
	card, panel = panel_of(subs, tasks, {})
	check("stream: no 0+ jobs", Fake.text(Fake.by_key(card, "s-activity")) == "12+" and string.find(text_of(panel), "12 subagents · maybe more jobs", 1, true) ~= nil, text_of(panel))
	local Steps = require("../lib/steps")
	local line = Steps.wait_text(Steps.waits(subs, tasks, nil, nil, {}))
	check("wait: jobs that may exist are not counted", line == "12\u{a0}subagents", line)
end

-- Closed windows' rows past LIMIT.background are counted in their lane.
do
	local ctx = ctx_of()
	ctx.settings = table.clone(SETTINGS)
	ctx.settings.all_windows = true
	ctx.list.background = {}
	local plain = Top.counts(ctx.list).idle
	ctx.list.background_more = { needs = 0, working = 0, idle = 5 }
	local lanes = Lanes.render(ctx)
	local idle = Fake.path(app_of(ctx), "main.app.body.lanes.b.idle")
	check("lanes: rows left out are told", string.find(text_of(idle), "5 more in closed windows", 1, true) ~= nil, text_of(idle))
	check("lanes: the header counts them", Fake.path(app_of(ctx), "main.app.body.lanes.b.idle.head.n").p.text == tostring(plain + 5))
	ctx.matched_projects = {}
	check("lanes: a search claims none", string.find(text_of(Fake.path(app_of(ctx), "main.app.body.lanes.b.idle")), "closed windows", 1, true) == nil)
end

-- The Agents tab counts the closed windows' rows past the limit too.
do
	local ctx = ctx_of()
	ctx.settings = table.clone(SETTINGS)
	ctx.settings.all_windows = true
	ctx.list.background = {}
	ctx.list.background_more = { needs = 1, working = 2, idle = 3 }
	local n = #ctx.list.agents + 6
	local tab = Fake.by_key(Fake.by_key(app_of(ctx), "tabs"), "agents")
	check("tabs: rows left out count as agents", Fake.text(Fake.by_key(tab, "n")) == tostring(n), text_of(tab))
end

T.done()
