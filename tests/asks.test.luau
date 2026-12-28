--!nonstrict
-- Run with: luau tests/asks.test.luau
-- What a reply asks, marked on it (lib/asks.luau, lib/v_asks.luau): the
-- gate, the reply lines in the field and reading them back, where the marks
-- go, the acts, and the open card's reply, tray and pop-out.
local Asks = require("../lib/asks")
local C = require("../lib/contracts")
local Fake = require("./helpers/fake_ui")
local Reply = require("../lib/reply")
local TextEdit = require("../lib/textedit")
local U = require("../lib/ui")
local VAsks = require("../lib/v_asks")

U.use(Fake.ui)

local T = require("./helpers/check")
local check = T.check

local RESTART = "Restart the mail daemon on the Mac."
local ACCOUNT = "Tell me the account name the rules should use."
local REPLACE = "Should the new rules replace the old ones or sit beside them?"
local ARCHIVE = "I can also archive last year's rules if you want."
local TEXT = "The rules are written.\n\n" .. RESTART .. " " .. ACCOUNT .. " " .. REPLACE .. "\n\n- The old rules stay in `rules.bak`.\n- " .. ARCHIVE

local function agent_of(over)
	local a = {
		pane = 7, state = "idle", lane = "needs", since = 100, text = TEXT, cwd = "/w", session = 1,
		reason = { kind = "asks", source = "classifier", need = REPLACE, requests = {
			{ quote = RESTART, kind = "use", need = "restart the mail daemon on the Mac", required = true, only_user = true },
			{ quote = ACCOUNT, kind = "inform", need = "give the account name for the rules", required = true, only_user = true },
			{ quote = REPLACE, kind = "decide", need = "choose: replace the old rules or keep both", required = true, only_user = true },
			{ quote = ARCHIVE, kind = "change", need = "say if it should archive last year's rules", required = false, only_user = false },
		} },
	}
	for k, v in over or {} do
		a[k] = v
	end
	return a
end

-- The gate --------------------------------------------------------------------------

check("on: by default, with the classifier", Asks.on({ classify_model = "mistral/zai-glm-5-3" } :: any) and Asks.on({} :: any))
check("on: never with the classifier off or the setting off", not Asks.on({ classify_model = "off" } :: any) and not Asks.on({ ask_marks = false } :: any) and not Asks.on(nil))
check("items: none for the phrase rules' reason or while it works",
	#Asks.items(agent_of({ reason = { kind = "asks", source = "rules", need = REPLACE } })) == 0 and #Asks.items(agent_of({ state = "working" })) == 0)

-- The reply lines --------------------------------------------------------------------

local items = Asks.items(agent_of())
check("items: the classifier's requests in the agent's order, with its flags", #items == 4 and items[1].group == "step" and items[3].group == "decide" and items[4].agent_can and not items[1].agent_can)
check("items: a wait has no mark, so it is no item", (function()
	local waits = agent_of()
	waits.reason = table.clone(waits.reason)
	waits.reason.requests = table.clone(waits.reason.requests)
	table.insert(waits.reason.requests, 1, { quote = "Do not touch the inbox.", kind = "wait", need = "leave the inbox alone", required = true, only_user = true })
	local list = Asks.items(waits)
	return #list == 4 and list[1].group == "step" and list[1].n == 1
end)())
check("asks: decide, tell and sign in, numbered among themselves; a step has no place",
	#Asks.asks(items) == 2 and Asks.asks(items)[1].n == 2 and select(1, Asks.ask_index(items, items[3])) == 2 and select(2, Asks.ask_index(items, items[3])) == 2
		and Asks.ask_index(items, items[1]) == nil)
check("words: a decision by the agent's own question, the rest by the classifier's words", Asks.words(items[3]) == "“" .. REPLACE .. "”" and Asks.words(items[2]) == "Give the account name for the rules")
check("choices: each group its own answers; a step only a problem, and you do it when the agent can", table.concat((function()
	local out = {}
	for _, it in items do
		local ids = {}
		for _, c in Asks.choices(it) do table.insert(ids, c.id) end
		table.insert(out, table.concat(ids, ","))
	end
	return out
end)(), " ") == "fails answer,later yes,no,answer fails,you")

local PROBLEM = "problem: it will not start"
local text, cursor = Asks.compose(items, { [3] = "yes", [2] = "answer", [1] = "fails" }, { [2] = "user", [1] = PROBLEM }, { "Thanks." }, 2)
check("compose: one line per answer in the agent's order, the asks numbered among themselves, a step by its words alone, your own lines after",
	text == "Restart the mail daemon on the Mac: " .. PROBLEM .. "\n1. Give the account name for the rules: user\n2. “" .. REPLACE .. "”: yes\nThanks.", text)
check("compose: the caret goes to the end of the line you write", cursor == utf8.len("Restart the mail daemon on the Mac: " .. PROBLEM .. "\n1. Give the account name for the rules: user"))
local picks, typed, extra = Asks.read(items, text)
check("read: the field gives back each answer, your words, and your own lines", picks[1] == "fails" and typed[1] == PROBLEM and picks[2] == "answer" and typed[2] == "user" and picks[3] == "yes" and picks[4] == nil and #extra == 1 and extra[1] == "Thanks.")
local edited = string.gsub(text, ": yes", ": no")
check("read: an edit in the field is an edit of the answer", (Asks.read(items, edited))[3] == "no")
local spaced = Asks.compose(items, { [3] = "yes" }, nil, (select(3, Asks.read(items, "My first point.\n\nMy second point."))), nil)
check("read/compose: your paragraphs keep their blank line after the answers", spaced == "2. “" .. REPLACE .. "”: yes\nMy first point.\n\nMy second point.", spaced)
local crlf, crlf_typed = Asks.read(items, "1. Give the account name for the rules: user\r\n2. “" .. REPLACE .. "”: yes\r\n")
check("read: CRLF line ends are no part of the answer", crlf[2] == "answer" and crlf_typed[2] == "user" and crlf[3] == "yes")
local pending_picks, pending_typed = Asks.read(items, "1. Give the account name for the rules: ")
check("answered: a line you have not written yet is not an answer", pending_picks[2] == "answer" and not Asks.answered(pending_picks, pending_typed)[2]
	and Asks.answered(Asks.read(items, "1. Give the account name for the rules: user"))[2])
local wrapped = Asks.items(agent_of({ reason = { kind = "asks", source = "classifier", requests = { { quote = "Should I use\nPostgres or SQLite?", kind = "decide" }, { quote = "x", kind = "decide" } } } }))
local wtext = Asks.compose(wrapped, { [1] = "yes" })
check("words: a quote over a line break is one line, and reads back", not string.find(wtext, "\n", 1, true) and (Asks.read(wrapped, wtext))[1] == "yes", wtext)
local one = { items[3] }
one[1] = table.clone(items[3])
one[1].n = 1
check("compose: one request needs no number", (Asks.compose(one, { [1] = "no" })) == "“" .. REPLACE .. "”: no")
check("compose: one ask beside steps needs no number either", (Asks.compose({ items[1], items[3] }, { [3] = "no" })) == "“" .. REPLACE .. "”: no")
do
	-- A draft saved by 0.185 numbered every request by its place in the turn;
	-- it reads back, and the next pick rewrites its line, not a second one.
	local saved = "3. “" .. REPLACE .. "”: yes"
	check("read: a line saved before 0.186.0 (every request numbered) still reads back", (Asks.read(items, saved))[3] == "yes")
	local again = Asks.act({ drafts = {} } :: any, agent_of(), "ask-pick", "7:3:no", saved, TEXT)
	check("ask-pick: a pick rewrites a line saved before 0.186.0", again.text == "2. “" .. REPLACE .. "”: no", again.text)
	-- Two steps the classifier gave the same words keep apart.
	local twins = Asks.items(agent_of({ reason = { kind = "asks", source = "classifier", requests = {
		{ quote = "Open the app on the Mac.", kind = "check", need = "check that the app opens", only_user = true },
		{ quote = "Open the app on the phone.", kind = "check", need = "check that the app opens", only_user = true },
	} } }))
	local twin_text = Asks.compose(twins, { [2] = "fails" }, { [2] = "problem: it fails on the phone" })
	local tp, tt = Asks.read(twins, twin_text)
	check("prefix: two requests in the same words keep apart, and each line reads back as its own",
		twin_text == "Check that the app opens (2): problem: it fails on the phone" and tp[2] == "fails" and tp[1] == nil and tt[2] == "problem: it fails on the phone", twin_text)
	-- Words that already end in " (2)" take the next free start.
	local triplets = Asks.items(agent_of({ reason = { kind = "asks", source = "classifier", requests = {
		{ quote = "a", kind = "check", need = "check the app", only_user = true },
		{ quote = "b", kind = "check", need = "check the app", only_user = true },
		{ quote = "c", kind = "check", need = "check the app (2)", only_user = true },
	} } }))
	local heads = Asks.prefixes(triplets)
	local trip_text = Asks.compose(triplets, { [3] = "fails" }, { [3] = "problem: no" })
	check("prefixes: every start is the turn's own, even against words that end in (2)",
		heads[1] ~= heads[2] and heads[2] ~= heads[3] and heads[1] ~= heads[3] and (Asks.read(triplets, trip_text))[3] == "fails" and (Asks.read(triplets, trip_text))[2] == nil, trip_text)
	-- A draft saved by 0.185 counted a wait before the request.
	local waited = agent_of({ reason = { kind = "asks", source = "classifier", requests = {
		{ quote = "Do not touch the inbox.", kind = "wait", need = "leave the inbox alone" },
		{ quote = REPLACE, kind = "decide" },
	} } })
	local old_line = "2. “" .. REPLACE .. "”: yes"
	check("read: a line saved before 0.186.0 counts the waits it counted then", (Asks.read(Asks.items(waited), old_line))[1] == "yes")
	local redo = Asks.act({ drafts = {} } :: any, waited, "ask-pick", "7:1:no", old_line, TEXT)
	check("ask-pick: and a pick rewrites it, unnumbered now", redo.text == "“" .. REPLACE .. "”: no", redo.text)
	-- An older line that today's start of another ask would match: today's
	-- start moves, so the older line stays its own request's.
	local folders = agent_of({ reason = { kind = "asks", source = "classifier", requests = {
		{ quote = "Leave the photos alone.", kind = "wait", need = "leave the photos alone" },
		{ quote = "Which folder holds the photos?", kind = "inform", need = "give the folder name" },
		{ quote = "Which folder gets the backup?", kind = "inform", need = "give the folder name" },
	} } })
	local fitems = Asks.items(folders)
	local fold = Asks.read(fitems, "2. Give the folder name: photos")
	local fheads = Asks.prefixes(fitems)
	check("read: an older line goes to its own request, not to the ask whose start it once was",
		fold[1] == "answer" and fold[2] == nil and fheads[2] ~= "2. Give the folder name: ", fheads[2])
	-- A start that another begins with moves, whatever the answer says.
	local nested = Asks.items(agent_of({ reason = { kind = "asks", source = "classifier", requests = {
		{ quote = "a", kind = "check", need = "check the app", only_user = true },
		{ quote = "b", kind = "check", need = "check the app: problem: the screen", only_user = true },
	} } }))
	local nested_text = Asks.compose(nested, { [1] = "fails" }, { [1] = "problem: the screen: it turns black" })
	local np = Asks.read(nested, nested_text)
	check("prefixes: no start begins another, so a problem's words cannot move its line", np[1] == "fails" and np[2] == nil, nested_text)
end

-- The marks ---------------------------------------------------------------------------

local layout = Asks.layout(items, TEXT) :: Asks.Layout
check("layout: each quote marked where the reply has it; the asks in the reply's order, the steps in no sequence",
	layout ~= nil and table.concat(layout.order, ",") == "2,3" and layout.paths[1] ~= nil and layout.paths[4] ~= nil)
check("layout: a block with no mark stays markdown", layout.parts[1].md == "The rules are written." and layout.parts[2].lines ~= nil)
local para = layout.parts[2].lines[1]
check("layout: a paragraph is one line of runs, marks between the plain text", #para.runs == 5 and para.runs[1].mark == 1 and para.runs[3].mark == 2 and para.runs[5].mark == 3 and para.runs[2].text == " ")
local list = layout.parts[3]
check("layout: a list keeps a line per item, its marker dropped", #list.lines == 2 and list.lines[1].item and list.lines[2].runs[1].mark == 4 and list.lines[1].runs[1].text == "The old rules stay in `rules.bak`.")
check("layout: each mark's node path under the reply", layout.paths[1] == ".b2.l1.m1" and layout.paths[4] == ".b3.l2.m4", tostring(layout.paths[1]) .. " " .. tostring(layout.paths[4]))
check("layout: a quote the reply does not have word for word, or one in code, is not marked",
	Asks.layout(items, "Restart the mail\ndaemon on the Mac.") == nil and Asks.layout(items, "```\n" .. RESTART .. "\n```") == nil
		and Asks.layout(items, "~~~\nThe tool said:\n```\n" .. RESTART .. "\n~~~") == nil
		and Asks.layout(items, "````md\n```\nnot the end\n```\n\n" .. RESTART .. "\n````") == nil)
check("next_open: the first marked request with no answer, then from the start", Asks.next_open(layout, { [1] = true }, nil) == 2 and Asks.next_open(layout, { [1] = true, [2] = true }, 4) == 3 and Asks.next_open(layout, { true, true, true, true }, 2) == nil)

-- The acts --------------------------------------------------------------------------

local ui = { drafts = {} }
local agent = agent_of()
local opened = Asks.act(ui, agent, "ask-open", "7:3", "", TEXT)
check("ask-open: the pop-out goes to the request and its mark is revealed", ui.ask_pop.pane == 7 and ui.ask_pop.n == 3 and opened.reveal == layout.paths[3] and ui.ask_pop.turn ~= nil)
local picked = Asks.act(ui, agent, "ask-pick", "7:3:yes", "Thanks.", TEXT)
check("ask-pick: the answer's line goes before your own lines", picked.text == "2. “" .. REPLACE .. "”: yes\nThanks." and not picked.focus, picked.text)
check("ask-pick: the pop-out goes on to the next ask with no answer, from the start after the last one", ui.ask_pop.n == 2 and picked.reveal == layout.paths[2])
local back = Asks.act(ui, agent, "ask-pick", "7:3:yes", picked.text, TEXT)
check("ask-pick: the same answer again takes it back", back.text == "Thanks.")
local write = Asks.act(ui, agent, "ask-pick", "7:2:answer", "", TEXT)
check("ask-pick write: the line waits for your words, the caret at its end and the field takes the keys", write.text == "1. Give the account name for the rules: " and write.focus and write.cursor == utf8.len(write.text) and ui.ask_pop == nil)
Asks.act(ui, agent, "ask-open", "7:1", "", TEXT)
local step = Asks.act(ui, agent, "ask-pick", "7:4:you", "", TEXT)
check("ask-pick on a step: its line by its words, and its pop-out closes (no step is in the asks' sequence)", step.text == "Say if it should archive last year's rules: go ahead, you do it" and ui.ask_pop == nil, step.text)
local all = Asks.act(ui, agent, "ask-all", "7", "1. Give the account name for the rules: user", TEXT)
local empty_all = Asks.act(ui, agent, "ask-all", "7", "1. Give the account name for the rules: ", TEXT)
do
	local head = "1. Give the account name for the rules: "
	local both = Asks.act(ui, agent, "ask-all", "7", head .. "first\n" .. head .. "second", TEXT)
	check("ask-all keeps both lines when the same request starts two lines",
		string.find(both.text, head .. "first", 1, true) ~= nil and string.find(both.text, head .. "second", 1, true) ~= nil, both.text)
end
check("ask-all: a line you have not written yet gets your call too", string.find(empty_all.text, "1. Give the account name for the rules: your call, go with what you recommend", 1, true) ~= nil, empty_all.text)
check("ask-all: your call on every ask with no answer; the steps keep none, your words stay",
	string.find(all.text, "1. Give the account name for the rules: user", 1, true) ~= nil
		and string.find(all.text, "”: your call, go with what you recommend", 1, true) ~= nil and string.find(all.text, "you do it", 1, true) == nil
		and string.find(all.text, "Restart", 1, true) == nil, all.text)
do
	local reply = "Can you confirm the source?\n\nPlease sign in."
	local recommended = agent_of({ text = reply, reason = { kind = "asks", source = "classifier", requests = {
		{ quote = "Can you confirm the source?", kind = "inform", need = "confirm the source", answer = "yes_no", recommended = "yes" },
		{ quote = "Please sign in.", kind = "sign_in" },
	} } })
	local choice = Asks.act({ drafts = {} }, recommended, "ask-all", "7", "", reply)
	local both = Asks.items(recommended, reply)
	check("ask-all: offered while an open ask takes your call, not for a sign-in alone",
		Asks.bulk_left(both, {}) and not Asks.bulk_left(both, { [1] = true }))
	local read = Asks.read(Asks.items(recommended), choice.text :: string)
	check("ask-all: a recommended yes on an inform request keeps its answer identity",
		choice.text == "1. Confirm the source: yes" and read[1] == "yes" and read[2] == nil, read[1])
	local turn = Asks.turn_key(recommended)
	recommended.reason.requests[1].recommended = "no"
	check("a changed bulk answer invalidates an earlier tap", Asks.turn_key(recommended) ~= turn)
end

-- The open card ------------------------------------------------------------------------

local function ctx_of(over)
	local draft = Reply.draft({ drafts = {}, gen = "g", counter = 0 } :: any, agent, 100)
	local cui = { view = "agents", lane = "needs", cursor = {}, open = 7, drafts = { ["7"] = draft }, gen = "g", counter = 0 }
	return { ui = cui, settings = over or {}, now = 200, detail = { pane = 7, text = TEXT } }, draft
end
local ctx, draft = ctx_of()
local reply = VAsks.reply(ctx, agent, "text")
local mark3 = if reply ~= nil then Fake.by_key(reply, "m3") else nil
local mark1 = if reply ~= nil then Fake.by_key(reply, "m1") else nil
check("reply: an ask's mark has its number among the asks and its group's tone, and a tap opens it", mark3 ~= nil and mark3.p.tag == "mark" and Fake.act(mark3) == "ask-open=7:3"
	and Fake.by_key(mark3, "badge").p.text == "2" and Fake.has_class(mark3, "is-t-you") and not Fake.has_class(mark3, "is-quiet"))
check("reply: a step's mark is quiet, with no number, in its group's tone, and a tap opens it", mark1 ~= nil and Fake.by_key(mark1, "badge") == nil
	and Fake.has_class(mark1, "is-quiet") and Fake.has_class(mark1, "is-t-mute") and Fake.act(mark1) == "ask-open=7:1")
do
	local source = TEXT .. "\n\n```text\n~/tools/run\n```"
	local context = ctx_of()
	local marked = agent_of({ text = source })
	local function md()
		return Fake.find(VAsks.reply(context, marked, "text"), function(n) return n.k == "md" and string.find(n.p.text, "~/tools/run", 1, true) ~= nil end)
	end
	context.detail = { pane = 7, text = source, cut = false }
	local whole = md()
	check("a path beside an ask gets native Run in the agent's folder",
		whole.p.cwd == marked.cwd and whole.p.run ~= false and string.find(whole.p.text, "```sh\n~/tools/run\n```", 1, true) ~= nil)
	context.detail.cut = true
	check("a cut detail with an ask disables Run", md().p.run == false)
	context.detail.pane, context.detail.cut = 8, false
	check("a marked list preview cannot use another pane's detail to enable Run", md().p.run == false)
end
check("reply: the tones follow the palette, as the header's pill does",
	Fake.has_class(Fake.by_key(VAsks.reply((ctx_of({ palette = "multicolour" })), agent, "text"), "m3"), "is-t-ask")
		and Fake.has_class(Fake.by_key(VAsks.reply((ctx_of({ palette = "multicolour" })), agent, "text"), "m1"), "is-t-do"))
TextEdit.set(draft.buf, "2. “" .. REPLACE .. "”: yes")
local answered = Fake.by_key(VAsks.reply(ctx, agent, "text"), "m3")
local badge = Fake.by_key(answered, "badge")
check("reply: an answered mark says its answer behind a check", Fake.has_class(answered, "is-done") and Fake.text(badge) == "Yes" and Fake.find(badge, function(n) return n.k == "icon" and n.p.name == "check" end) ~= nil)
check("reply: none with the marks off", VAsks.reply((ctx_of({ ask_marks = false })), agent, "text") == nil and VAsks.reply((ctx_of({ classify_model = "off" })), agent, "text") == nil)
check("tray: folded until the ask button opens it, with no head row", Fake.has_class(VAsks.tray(ctx, agent), "is-folded") and #(VAsks.tray(ctx, agent).c or {}) == 0)
Asks.act(ctx.ui, agent, "ask-open", "7:3", "", TEXT)
local opened = VAsks.tray(ctx, agent)
check("tray: a tap on a mark leaves it behind the ask button", opened ~= nil and Fake.has_class(opened, "is-auto"))
Asks.act(ctx.ui, agent, "ask-tray", "7", "", TEXT)
local tray = VAsks.tray(ctx, agent)
check("tray: the ask button shows a tray a mark opened", not Fake.has_class(tray, "is-folded") and not Fake.has_class(tray, "is-auto"))
check("tray: next and your call on all at its foot, no head row or Optional", Fake.act(Fake.by_key(Fake.by_key(tray, "foot"), "next")) == "ask-next=7"
	and Fake.act(Fake.by_key(Fake.by_key(tray, "foot"), "all")) == "ask-all=7:" .. Asks.turn_key(agent) and Fake.by_key(tray, "head") == nil and string.find(Fake.text(tray), "Optional", 1, true) == nil)
Asks.act(ctx.ui, agent, "ask-tray", "7", "", TEXT)
check("tray: the ask button folds a shown tray", Fake.has_class(VAsks.tray(ctx, agent), "is-folded"))
Asks.act(ctx.ui, agent, "ask-open", "7:3", "", TEXT)
check("tray: folded by the button, a later tap on a mark keeps it folded", Fake.has_class(VAsks.tray(ctx, agent), "is-folded"))
do
	-- A request the reply does not quote: the tray lists it, its kind on the edge.
	local extra = table.clone(agent)
	extra.reason = table.clone(agent.reason)
	extra.reason.requests = table.clone(agent.reason.requests)
	table.insert(extra.reason.requests, { quote = "Not in the reply at all.", kind = "decide", need = "Say when to start", required = false, only_user = true, answer = "open" })
	Asks.act(ctx.ui, extra, "ask-tray", "7", "", TEXT)
	local t = VAsks.tray(ctx, extra)
	local edge = Fake.by_key(t, "edge")
	check("tray: an unmarked ask's group sits on the edge, numbered among the asks, its words alone in their row", edge ~= nil and string.match(Fake.text(edge), "^3") ~= nil
		and Fake.by_key(Fake.by_key(t, "i5"), "k") == nil and string.find(Fake.text(t), "Say when to start", 1, true) ~= nil)
end
do
	local context = ctx_of()
	local requests = {
		{ quote = "Where to?", kind = "inform", need = "choose a folder" },
		{ quote = "When?", kind = "decide", need = "choose a date" },
	}
	local a = agent_of({ turn_started = 90, reason = { kind = "asks", source = "classifier", requests = requests } })
	local function tray_node()
		return VAsks.tray(context, a)
	end
	local function tap(value)
		Asks.act(context.ui, a, "ask-quote", value, "", TEXT)
	end
	Asks.act(context.ui, a, "ask-tray", "7", "", TEXT)
	local value = string.match(Fake.act(Fake.by_key(Fake.by_key(tray_node(), "i1"), "w")), "^ask%-quote=(.+)$")
	tap(value)
	check("quote: a tap shows only the request's own words", Fake.by_key(tray_node(), "q").p.text == "Where to?")
	tap(value)
	check("quote: the next tap hides them", Fake.by_key(tray_node(), "q") == nil)
	requests[1], requests[2] = requests[2], requests[1]
	Asks.act(context.ui, a, "ask-tray", "7", "", TEXT)
	tap(value)
	check("quote: a late tap after a reorder does not show the new occupant",
		Fake.by_key(tray_node(), "i1") ~= nil and Fake.by_key(tray_node(), "q") == nil)
	tap("7:1")
	check("quote: a bare index cannot show the new occupant", Fake.by_key(tray_node(), "q") == nil)
	requests[1], requests[2] = requests[2], requests[1]
	a.turn_started = 95
	Asks.act(context.ui, a, "ask-tray", "7", "", TEXT)
	tap(value)
	check("quote: an identical request in a later turn ignores the old tap",
		Fake.by_key(tray_node(), "i1") ~= nil and Fake.by_key(tray_node(), "q") == nil)
end
ctx.ui.ask_pop = nil
local one = table.clone(agent)
one.reason = table.clone(agent.reason)
one.reason.requests = { agent.reason.requests[3] }
check("tray: none for one request marked in the reply, the bar's yes answers it", VAsks.reply(ctx, one, "text") ~= nil and VAsks.tray(ctx, one) == nil)
local beside = table.clone(agent)
beside.reason = table.clone(agent.reason)
beside.reason.requests = { agent.reason.requests[1], agent.reason.requests[3], agent.reason.requests[4] }
check("tray: none for one ask beside steps, and no ask button: the bar answers it", VAsks.tray(ctx, beside) == nil and VAsks.ask_button(ctx, beside) == nil)
check("ask button: counts the asks not answered, never the steps, and folds the tray", (function()
	local b = VAsks.ask_button(ctx, agent)
	return b ~= nil and b.open == 1 and b.act == "ask-tray=7" and b.label == "1 question open"
end)())
do
	-- One "which of these" the reply does not mark: the ask button opens the
	-- tray, its only home.
	local unmarked = table.clone(agent)
	unmarked.reason = { kind = "asks", source = "classifier", requests = {
		{ quote = "Not in the reply.", kind = "decide", need = "choose the items", only_user = true, answer = "several", options = { "A", "B" } },
	} }
	local b = VAsks.ask_button(ctx, unmarked)
	Asks.act(ctx.ui, unmarked, "ask-tray", "7", "", TEXT)
	local shown = VAsks.tray(ctx, unmarked)
	check("tray: one ask the reply does not mark keeps the tray, with its toggles, and the ask button opens it", shown ~= nil and not Fake.has_class(shown, "is-folded")
		and Fake.by_key(shown, "o1") ~= nil and b ~= nil and b.open == 1 and b.act == "ask-tray=7" and b.label == "Pick the items")
	-- The same ask marked in the reply: no tray, the ask button opens its pop-out.
	local marked = table.clone(agent)
	marked.reason = { kind = "asks", source = "classifier", requests = {
		{ quote = REPLACE, kind = "decide", need = "choose the items", only_user = true, answer = "several", options = { "A", "B" } },
	} }
	local mb = VAsks.ask_button(ctx, marked)
	check("ask button: one marked which of these has no tray, and the button opens its pop-out", VAsks.tray(ctx, marked) == nil
		and mb ~= nil and mb.open == 1 and mb.act == "ask-open=7:1" and mb.label == "Pick the items")
end
ctx.ui.ask_pop = { pane = 7, n = 2, turn = "an older turn" }
check("popover: none for another turn's request", VAsks.popover(ctx, agent, "main.app.a7") == nil)
Asks.act(ctx.ui, agent, "ask-open", "7:2", "", TEXT)
local layer = VAsks.popover(ctx, agent, "main.app.a7")
local overlay = if layer ~= nil then layer.c[1] else nil
check("popover: an overlay hung from the card's context line, not the mark, with that request's answers",
	overlay ~= nil and overlay.k == "overlay" and overlay.p.anchor.node == "main.app.a7.ctx" and overlay.p.anchor.side == "below"
		and Fake.by_key(overlay, "answer") ~= nil and string.find(Fake.text(overlay), "1 of 2", 1, true) ~= nil)
check("popover: write and answer are field taps, so the phone's keyboard comes up", Fake.by_key(Fake.by_key(overlay, "answer"), "keep-ask-pick=7:2:answer:" .. Asks.turn_key(agent)) ~= nil)
Asks.act(ctx.ui, agent, "ask-open", "7:1", "", TEXT)
local step_layer = VAsks.popover(ctx, agent, "main.app.a7")
check("popover: a step's has a problem only (the agent cannot do this one) and no ← n of N →",
	step_layer ~= nil and Fake.by_key(step_layer, "fails") ~= nil and Fake.by_key(step_layer, "you") == nil and Fake.by_key(step_layer, "nav") == nil)
ctx.detail = { pane = 7, pending = true }
check("reply: none while the card's text loads (the card shows its note), and no pop-out for it", VAsks.reply(ctx, agent, "text") == nil and VAsks.popover(ctx, agent, "main.app.a7") == nil and not VAsks.marked(ctx, agent))

-- Answers by what answers the request (0.128.0) -------------------------------------

local PICK = "Tell me which option to build."
local ITEMS_Q = "Tell me which items to remove."
local CHECK = "Test this on the iPhone."
local SHAPES = "## Options\n\n**Your decision:**\n1. Wait for the other session.\n2. Release now from the branch.\n\n" .. PICK .. " " .. ITEMS_Q .. " " .. CHECK
local shaped = agent_of({ text = SHAPES, reason = { kind = "asks", source = "classifier", requests = {
	{ quote = PICK, kind = "decide", need = "choose which option to build", answer = "choice", options = { "1. Wait for the other session", "2. Release now" }, recommended = "1. Wait for the other session" },
	{ quote = ITEMS_Q, kind = "decide", need = "choose which items to delete", answer = "several", options = { "logs, metrics", "logs", "metrics", "traces" } },
	{ quote = CHECK, kind = "check", need = "test it on the iPhone", only_user = true },
	{ quote = "Your decision:", kind = "decide", need = "choose when to release", answer = "open" },
} } })
local s = Asks.items(shaped)
local function ids(it)
	local out = {}
	for _, c in Asks.choices(it) do
		table.insert(out, c.id .. (if c.rec then "*" else ""))
	end
	return table.concat(out, ",")
end
check("choices: a pick shows its options, a star on the recommended one, no your call or advise me then", ids(s[1]) == "o1*,o2,answer", ids(s[1]))
check("choices: which of these shows toggles; a step only a problem; an open question write first",
	ids(s[2]) == "o1,o2,o3,o4,answer" and Asks.choices(s[2])[1].toggle and ids(s[3]) == "fails" and ids(s[4]) == "answer,call,later", ids(s[2]) .. " " .. ids(s[3]))
local nostar = table.clone(s[1])
nostar.rec = nil
check("choices: a pick with no recommendation keeps your call and advise me", ids(nostar) == "o1,o2,call,advise,answer", ids(nostar))
check("words: a pick reads by the classifier's words, which its option answers", Asks.words(s[1]) == "Choose which option to build")
check("label: an option by the agent's own label, else its words cut", Asks.label(s[1], "o2") == "2" and Asks.label(s[2], "o4") == "traces")
check("members: when an option holds a comma, the line takes another separator, so each set reads back as itself", (function()
	local both = Asks.members(s[2], "logs; metrics")
	local one = Asks.members(s[2], "logs, metrics")
	return Asks.sep(s[2]) == "; " and both ~= nil and both[2] and both[3] and not both[1] and one ~= nil and one[1] and not one[2]
end)())
check("members: a part that is no option reads as your own words", Asks.members(s[2], "logs; sessions") == nil)
local sui = { drafts = {} }
local t1 = Asks.act(sui, shaped, "ask-pick", "7:2:o2", "", SHAPES).text :: string
local t2 = Asks.act(sui, shaped, "ask-pick", "7:2:o3", t1, SHAPES).text :: string
check("ask-pick several: each tap adds an option, in the agent's order", t2 == "2. Choose which items to delete: logs; metrics", t2)
local sp, st = Asks.read(s, t2)
check("read several: the line reads back as the set", sp[2] == "set" and Asks.label(s[2], "set", st[2]) == "2 picked")
local t3 = Asks.act(sui, shaped, "ask-pick", "7:2:o2", t2, SHAPES).text :: string
check("ask-pick several: a second tap takes one back, and the last one off clears the line",
	t3 == "2. Choose which items to delete: metrics" and Asks.act(sui, shaped, "ask-pick", "7:2:o3", t3, SHAPES).text == "", t3)
check("read: a pick's line saved before 0.128.0 (by the agent's question) still reads back, and the next pick rewrites it",
	(Asks.read(s, "1. “" .. PICK .. "”: 2. Release now"))[1] == "o2"
		and Asks.act(sui, shaped, "ask-pick", "7:1:o1", "1. “" .. PICK .. "”: 2. Release now", SHAPES).text == "1. Choose which option to build: 1. Wait for the other session")
local swapped = table.clone(s[1])
swapped.options = { "1. Wait for the other sessioN", "2. Release now" }
check("pick_key: the same question and option give the same key; other words another",
	Asks.pick_key(s[1], 2) == Asks.pick_key(nostar, 2) and Asks.pick_key(s[1], 1) ~= Asks.pick_key(swapped, 1)
		and string.match(Asks.pick_key(s[1], 1) :: string, "^%x+$") ~= nil and Asks.pick_key(s[1], 3) == nil)
local crowded = table.clone(s[2])
crowded.options = { "a, b", "c; d", "e | f", "g |2| h", "g", "h" }
check("sep: when every usual separator is in an option, one no option holds",
	Asks.sep(crowded) == " |3| " and (function()
		local m = Asks.members(crowded, "g |2| h")
		return m ~= nil and m[4] and not m[5] and not m[6]
	end)())
local opt = Asks.act(sui, shaped, "ask-pick", "7:1:o2", "", SHAPES)
check("ask-pick: an option writes its words", opt.text == "1. Choose which option to build: 2. Release now" and (Asks.read(s, opt.text :: string))[1] == "o2", opt.text)
do
	local write_pick = Asks.act(sui, shaped, "ask-pick", "7:1:answer", "", SHAPES)
	for _, words in { "later", "not now", "yes", "done", "problem: the build fails" } do
		local field = (write_pick.text :: string) .. words
		local read, written = Asks.read(s, field)
		check("read: a choice without that preset keeps Write for " .. words, read[1] == "answer" and written[1] == words, read[1])
	end
	local options = table.clone(s[1])
	options.options = { "yes", "no" }
	check("read: a literal yes option stays an option", (Asks.read({ options }, "Choose which option to build: yes"))[1] == "o1")
end
local prob = Asks.act(sui, shaped, "ask-pick", "7:3:fails", "", SHAPES)
check("ask-pick problem: writes problem: and the field takes the keys", prob.text == "Test it on the iPhone: problem: " and prob.focus and (Asks.read(s, (prob.text :: string) .. "the bar misses"))[3] == "fails", prob.text)
check("ask-pick: an option the request has not is refused", next(Asks.act(sui, shaped, "ask-pick", "7:1:o9", "", SHAPES)) == nil)
local allp = Asks.act(sui, shaped, "ask-all", "7", "", SHAPES).text :: string
check("ask-all: the option the agent recommends", string.find(allp, "1. Choose which option to build: 1. Wait for the other session", 1, true) ~= nil, allp)
local slay = Asks.layout(s, SHAPES) :: Asks.Layout
local decision = slay.parts[2]
check("layout: a list under a line of its own keeps its items and their numbers", decision ~= nil and decision.lines ~= nil and #decision.lines == 3
	and decision.lines[2].item and decision.lines[2].num == "1." and not decision.lines[1].item)
check("layout: a quote that is a whole bold run takes its stars", decision.lines[1].runs[1].text == "**Your decision:**" and decision.lines[1].runs[1].mark == 4, decision.lines[1].runs[1].text)
local across = Asks.items(agent_of({ text = "Choose:\n1. Alpha\n2. Beta", reason = { kind = "asks", source = "classifier", requests = { { quote = "Choose:\n1. Alpha", kind = "decide" } } } }))
check("layout: a quote over a line break keeps its block one line, so it stays marked", (Asks.layout(across, "Choose:\n1. Alpha\n2. Beta") :: Asks.Layout).paths[1] ~= nil)
local HEADED = "## Bot responses\n- **Codex:** it did not review. You can comment to try again later.\n## More\nAfter."
local headed = Asks.layout(Asks.items(agent_of({ text = HEADED, reason = { kind = "asks", source = "classifier", requests = { { quote = "You can comment to try again later.", kind = "decide" } } } })), HEADED) :: Asks.Layout
local hlines = headed.parts[1].lines or {}
check("layout: a heading over a marked list draws as a heading without its marks, and ends the list",
	#hlines == 4 and hlines[1].head and hlines[1].runs[1].text == "Bot responses" and hlines[2].item
		and hlines[3].head and hlines[3].runs[1].text == "More" and not hlines[4].head and hlines[4].cont == nil and hlines[4].depth == nil,
	hlines[1] and hlines[1].runs[1].text)
local function lay_of(text: string, quote: string): Asks.Layout
	return Asks.layout(Asks.items(agent_of({ text = text, reason = { kind = "asks", source = "classifier", requests = { { quote = quote, kind = "decide" } } } })), text) :: Asks.Layout
end
local own = lay_of("## Choose a plan\n- Plan A", "## Choose a plan")
check("layout: a mark that starts in a heading's marks keeps the line whole and marked",
	own.paths[1] == ".b1.l1.m1" and not (own.parts[1].lines :: { Asks.Line })[1].head, own.paths[1])
local nested = (lay_of("- Outer\n  ## Details\n  - Choose a plan", "Choose a plan").parts[1].lines :: { Asks.Line })
check("layout: an indented heading stays under its item, and the item after it keeps its depth",
	nested[2].head and nested[2].depth == 0 and nested[3].depth == 1, tostring(nested[3].depth))
local seven = (lay_of("####### Literal text\n- Choose a plan", "Choose a plan").parts[1].lines :: { Asks.Line })
check("layout: seven hashes are no heading, nor hashes behind a tab",
	not seven[1].head and seven[1].runs[1].text == "####### Literal text"
		and not (lay_of("\t## Literal text\n- Choose a plan", "Choose a plan").parts[1].lines :: { Asks.Line })[1].head)

-- Tables -------------------------------------------------------------------------------

local TBL = "Intro:\n| Option | Need |\n|:--|--:|\n| **A** | Approve `x`. |\n| B \\| C | low |\n\nAfter."
local tagent = agent_of({ text = TBL, reason = { kind = "asks", source = "classifier", requests = {
	{ quote = "Approve `x`.", kind = "decide", need = "approve x", required = true, only_user = true },
	{ quote = "**A** | Approve", kind = "decide", need = "approve A", required = true, only_user = true },
} } })
local titems = Asks.items(tagent)
local tblocks = Asks.blocks(TBL)
check("blocks: a table is a block of its own, apart from the line its header row follows",
	#tblocks == 3 and not tblocks[1].table and tblocks[2].table and string.sub(TBL, tblocks[1].s, tblocks[1].e) == "Intro:" and not tblocks[3].table)
local lazy = "| a | b |\n|--|--|\n| x | y |\nlazy\n- item"
local lblocks = Asks.blocks(lazy)
check("blocks: a table runs to a blank line or another block; a line without a pipe before that is a row",
	#lblocks == 2 and lblocks[1].table and string.sub(lazy, lblocks[1].s, lblocks[1].e) == "| a | b |\n|--|--|\n| x | y |\nlazy" and not lblocks[2].table)
check("blocks: no table without a delimiter row of the header's width",
	not Asks.blocks("a | b\nno delimiter")[1].table and not Asks.blocks("| a | b |\n|--|")[1].table and not Asks.blocks("a | b\n---")[1].table)
local tlay = Asks.layout(titems, TBL) :: Asks.Layout
local tpart = tlay.parts[2]
local tt = tpart.table
check("layout: a marked table keeps its rows, columns and alignment, the text around it markdown",
	tlay.parts[1].md == "Intro:" and tlay.parts[3].md == "After." and tt ~= nil and table.concat(tt.align, ",") == "l,r"
		and tt.head[1].runs[1].text == "Option" and #tt.rows == 2 and tt.rows[1][1].runs[1].text == "**A**")
check("layout: a quote in a cell is marked there; an escaped pipe reads as a pipe; a low, medium or high cell keeps its word",
	tt.rows[1][2].runs[1].mark == 1 and tt.rows[2][1].runs[1].text == "B | C" and tt.rows[2][2].sev == "low" and tt.rows[2][2].runs[1].text == "low")
check("layout: a quote across cells is not marked", tlay.paths[2] == nil and tlay.paths[1] == ".b2.t.bd.r1.c2.m1" and table.concat(tlay.order, ",") == "1", tostring(tlay.paths[1]))
check("layout: a table with no mark stays markdown, word for word",
	string.find(((Asks.layout(Asks.items(agent_of({ text = TBL, reason = { kind = "asks", source = "classifier", requests = { { quote = "After.", kind = "decide" } } } })), TBL) :: Asks.Layout).parts[1].md :: string),
		"| Option | Need |\n|:--|--:|\n| **A** | Approve `x`. |", 1, true) ~= nil)
local tdraft = Reply.draft({ drafts = {}, gen = "g", counter = 0 } :: any, tagent, 100)
local tctx = { ui = { view = "agents", lane = "needs", cursor = {}, open = 7, drafts = { ["7"] = tdraft }, gen = "g", counter = 0 }, settings = {}, now = 200, detail = { pane = 7, text = TBL } }
local treply = VAsks.reply(tctx :: any, tagent, "text")
-- The node a layout path names, from the reply's node down by keys.
local function at_path(root: any, path: string): any
	local node = root
	for k in string.gmatch(path, "[^%.]+") do
		local found = nil
		for _, c in node.c or {} do
			if type(c) == "table" and c.p ~= nil and c.p.key == k then
				found = c
			end
		end
		if found == nil then
			return nil
		end
		node = found
	end
	return node
end
local tmark = if treply ~= nil then at_path(treply, tlay.paths[1]) else nil
local tcell = if treply ~= nil then at_path(treply, ".b2.t.bd.r1.c2") else nil
check("reply: a marked table draws as a table, its mark where the path says, in a right-aligned cell",
	tmark ~= nil and tmark.p.tag == "mark" and Fake.act(tmark) == "ask-open=7:1" and tcell.p.tag == "td" and Fake.has_class(tcell, "is-r")
		and at_path(treply, ".b2.t.hd.r0.c1").p.tag == "th"
		and Fake.find(at_path(treply, ".b2.t.bd.r2.c2"), function(n) return Fake.has_class(n, "ar-mk-sev") and Fake.has_class(n, "is-low") end) ~= nil)

-- Marked lines: inline Markdown, nested lists, task boxes, quotes ---------------------

local function marked_reply(text: string, quotes: { string }, cwd: string?): (Asks.Layout?, any)
	local reqs = {}
	for _, q in quotes do
		table.insert(reqs, { quote = q, kind = "decide", need = "decide", required = true, only_user = true })
	end
	local a = agent_of({ text = text, cwd = cwd or "/w", reason = { kind = "asks", source = "classifier", requests = reqs } })
	local d = Reply.draft({ drafts = {}, gen = "g", counter = 0 } :: any, a, 100)
	local c = { ui = { view = "agents", lane = "needs", cursor = {}, open = 7, drafts = { ["7"] = d }, gen = "g", counter = 0 }, settings = {}, now = 200, detail = { pane = 7, text = text } }
	return Asks.layout(Asks.items(a), text), VAsks.reply(c :: any, a, "text")
end
do
	local q = "Approve this change."
	local repeated = "- " .. q .. "\n- **" .. q .. "**"
	local duplicate, view = marked_reply(repeated, { q, q, q })
	local second = Fake.by_key(view, "m2")
	check("reply: repeated request quotes mark separate occurrences in reply order",
		duplicate ~= nil and duplicate.paths[1] == ".b1.l1.m1" and duplicate.paths[2] == ".b1.l2.m2"
		and table.concat(duplicate.order, ",") == "1,2" and duplicate.paths[3] == nil
		and second ~= nil and Fake.act(second) == "ask-open=7:2" and string.find(Fake.text(second), q, 1, true) ~= nil)
	local with_code = marked_reply("```\n" .. q .. "\n```\n\n" .. repeated, { q, q })
	check("layout: a fenced copy does not consume an occurrence of a repeated quote",
		with_code ~= nil and with_code.paths[1] == ".b2.l1.m1" and with_code.paths[2] == ".b2.l2.m2")
end
do
	local fences = {
		"> ```\n> Verify?\n> ```",
		"> > ~~~\n> > Verify?\n> > ~~~",
		"1. ```\n   Verify?\n   ```",
		"- > ```\n  > Verify?\n  > ```",
		"> 1. ~~~\n>    Verify?\n>    ~~~",
	}
	for _, fence in fences do
		local result = marked_reply("- Verify?\n" .. fence .. "\n- Verify?", { "Verify?", "Verify?" })
		check("layout: repeated quotes skip a fence opened with " .. string.match(fence, "^[^\n]+"),
			result ~= nil and result.paths[1] == ".b1.l1.m1" and result.paths[2] == ".b3.l1.m2" and result.parts[2].md == fence,
			if result ~= nil then result.paths[2] else nil)
	end
	for _, prefix in { "", "- ", "> " } do
		local _, inline = marked_reply(prefix .. "```npm test``` is ready. Run it?", { "Run it?" })
		local mark = Fake.by_key(inline, "m1")
		check("reply: triple-backtick inline code does not hide an ask after " .. (if prefix == "" then "no marker" else prefix),
			mark ~= nil and Fake.act(mark) == "ask-open=7:1" and string.find(Fake.text(mark), "Run it?", 1, true) ~= nil)
	end
	local _, adjacent = marked_reply("**Approve it**—or reject it—**then tell me.**", { "Approve it", "—or reject it—" })
	local first, second = Fake.by_key(adjacent, "m1"), Fake.by_key(adjacent, "m2")
	check("reply: adjacent asks remain clickable when bold widening would overlap",
		first ~= nil and Fake.act(first) == "ask-open=7:1"
		and second ~= nil and Fake.act(second) == "ask-open=7:2" and string.find(Fake.text(second), "—or reject it—", 1, true) ~= nil)
end
local function tags_of(root: any, tag: string): { string }
	local out = {}
	for _, n in Fake.all(root, function(n) return n.p.tag == tag end) do
		table.insert(out, Fake.text(n))
	end
	return out
end
local _, iview = marked_reply("Note: *please approve this today*, ~~old plan~~, **bold _em_ inside**, snake_case_name, 2 * 3 * 4, a \\*star.", { "approve this" })
local imark = Fake.by_key(iview, "m1")
check("reply: a marked line draws italic, strike and nested emphasis, also where a mark cuts through it; snake_case, a spaced * and an escaped * stay text",
	imark ~= nil and table.concat(tags_of(imark, "em"), "|") == "approve this"
		and table.concat(tags_of(iview, "em"), "|") == "please |approve this| today|em"
		and Fake.text(Fake.find(iview, function(n) return Fake.has_class(n, "ar-mk-strike") end)) == "old plan" and table.concat(tags_of(iview, "strong"), "|") == "bold |em| inside"
		and string.find(Fake.text(iview), "snake_case_name, 2 * 3 * 4, a", 1, true) ~= nil and Fake.find(iview, function(n) return n.p.text == "*" end) ~= nil
		and string.find(Fake.text(iview), "~", 1, true) == nil, Fake.text(iview))
local NEST = "Plan:\n- top item\n  - Pick the nested one.\n    - deeper\n- [x] done task\n  more of it\n- [ ] open task"
local nlay, nview = marked_reply(NEST, { "Pick the nested one." })
local nl = if nlay ~= nil then nlay.parts[1].lines else {}
check("layout: a nested list keeps each item's depth, task boxes and the lines under an item",
	#nl == 7 and not nl[1].item and nl[2].depth == 0 and nl[3].depth == 1 and nl[3].runs[1].mark == 1 and nl[4].depth == 2
		and nl[5].depth == 0 and nl[5].task == "done" and nl[5].runs[1].text == "done task" and nl[6].cont and not nl[6].item
		and nl[7].task == "open" and (nlay :: any).paths[1] == ".b1.l3.m1")
check("reply: nested items step in, a task item draws its box, a done one with a check",
	Fake.has_class(Fake.by_key(nview, "l3") :: any, "is-d1") and Fake.has_class(Fake.by_key(nview, "l4") :: any, "is-d2")
		and Fake.find(Fake.by_key(nview, "l5"), function(n) return Fake.has_class(n, "ar-mk-task") and Fake.has_class(n, "is-done") end) ~= nil
		and Fake.has_class(Fake.by_key(nview, "l6") :: any, "is-cont"))
local qlay, qview = marked_reply("> Please confirm the deploy.\n> It runs at *02:00*.", { "Please confirm the deploy." })
check("layout: a marked quote is a quote block, its > marks gone from the lines",
	qlay ~= nil and qlay.parts[1].quote == true and #qlay.parts[1].lines == 1 and qlay.paths[1] == ".b1.l1.m1"
		and string.find(Fake.text(qview), ">", 1, true) == nil and Fake.has_class(Fake.by_key(qview, "b1") :: any, "is-quote")
		and table.concat(tags_of(qview, "em"), "|") == "02:00")
local QUOTE = "> Please confirm the deploy.\n> It runs at 02:00.\n> > - a quoted item"
local qlist = Asks.layout(Asks.items(agent_of({ text = QUOTE, reason = { kind = "asks", source = "classifier", requests = { { quote = "a quoted item", kind = "decide" } } } })), QUOTE)
check("layout: a list in a quote, under nested quote marks, keeps its item",
	qlist ~= nil and qlist.parts[1].quote == true and qlist.parts[1].lines[3].item and qlist.parts[1].lines[3].runs[1].mark == 1)

-- Links in marked lines (0.363.0): what Tern's Markdown links stays a link to
-- the agent's files, and takes its own click inside a mark.

local function flat(root: any): string
	local parts = {}
	Fake.walk(root, function(node)
		if type(node.p.text) == "string" then table.insert(parts, node.p.text) end
	end)
	return table.concat(parts)
end
local function links_of(root: any): string
	local out = {}
	for _, n in Fake.all(root, function(n) return n.p.href ~= nil end) do
		table.insert(out, flat(n) .. "=" .. n.p.href)
	end
	return table.concat(out, "|")
end
do
	local ask = "Open `round-2/zoom.html:12` and the [contact sheet](round-2/sheet.jpg \"Sheet\")."
	local text = ask .. " Read (notes/a.md), https://example.com/a_(b). and <https://x.io/y>, mail a@b.io,"
		.. " not `make preview`, and/or, ui.now, *see docs/b.md* or [top](#top)."
	local _, view = marked_reply(text, { ask })
	local mark = Fake.by_key(view, "m1")
	check("reply: a marked line links code span paths, Markdown links, prose paths, URLs and emails as Tern's Markdown does, paths under the agent's folder",
		links_of(view) == "round-2/zoom.html:12=/w/round-2/zoom.html:12|contact sheet=/w/round-2/sheet.jpg|notes/a.md=/w/notes/a.md"
			.. "|https://example.com/a_(b)=https://example.com/a_(b)|https://x.io/y=https://x.io/y|a@b.io=mailto:a@b.io|docs/b.md=/w/docs/b.md",
		links_of(view))
	check("reply: a command, words with a slash or a dot and an anchor stay text",
		string.find(flat(view), "not make preview, and/or, ui.now, see docs/b.md or top.", 1, true) ~= nil, flat(view))
	local links = Fake.all(mark, function(n) return n.p.href ~= nil end)
	check("reply: a link inside a mark takes its own click (Tern opens it); the mark keeps its tap",
		mark ~= nil and Fake.act(mark) == "ask-open=7:1" and #links == 2 and Fake.act(links[1]) == "open" and Fake.act(links[2]) == "open"
			and links[1].p.title == "/w/round-2/zoom.html:12")
	local code = links[1]
	local parts = Fake.all(code, function(n) return Fake.has_class(n, "ar-mk-dir") or Fake.has_class(n, "ar-mk-name") end)
	check("reply: a path draws as Tern's Markdown draws one, in its code chip: folders and position quiet, the name strong",
		code.p.tag == "code" and Fake.has_class(code, "is-path") and not Fake.has_class(links[2], "is-path") and #parts == 3
			and parts[1].p.text == "round-2/" and Fake.has_class(parts[2], "ar-mk-name") and parts[2].p.text == "zoom.html" and parts[3].p.text == ":12")
end
do
	local _, view = marked_reply("Approve it. [See src/a.rs and **docs**](https://d.io) now.", { "Approve it." })
	check("reply: text inside a Markdown link keeps to that link, emphasis and paths in it included",
		links_of(view) == "See src/a.rs and =https://d.io|docs=https://d.io", links_of(view))
	local _, loose = marked_reply("Approve it. Read notes/a.md or https://d.io.", { "Approve it." }, "rel")
	check("reply: with no folder for the agent, a relative path stays text and a URL still links",
		links_of(loose) == "https://d.io=https://d.io", links_of(loose))
end

-- What the classifier gives ----------------------------------------------------------

check("request_options: strings only, trimmed, each once, two or more, only for a pick",
	table.concat(C.request_options({ " A ", false, "A", "B  c", "" }, "choice") :: { string }, "|") == "A|B c"
		and C.request_options({ "A" }, "choice") == nil and C.request_options({ "A", "B" }, "yes_no") == nil and C.request_options("A", "choice") == nil)
check("request_recommended: one of the options word for word, or yes / no for a yes-or-no question",
	C.request_recommended("B c", { "A", "B c" }, "choice") == "B c" and C.request_recommended("C", { "A", "B" }, "choice") == nil
		and C.request_recommended("yes", nil, "yes_no") == "yes" and C.request_recommended("yes", nil, "open") == nil and C.request_recommended(3, nil, "yes_no") == nil)
check("request_options: markdown marks go, so a bold label reads and sends as its words; the recommendation matches them",
	table.concat(C.request_options({ "**A. Plain files**", "`B` SQLite", "[C](http://x) Automerge" }, "choice") :: { string }, "|") == "A. Plain files|B SQLite|C Automerge"
		and C.request_recommended("**A. Plain files**", { "A. Plain files", "B SQLite" }, "choice") == "A. Plain files" and Asks.tag("A. Plain files") == "A")

-- A long line is read in one pass (Tern stops a hook at 2 s): 16 KB of prose
-- with a link and a code span per 72 bytes, and 16 KB of brackets after a
-- path, took seconds each when every piece searched the rest of the line.
for name, long in {
	["links and code spans"] = string.rep("see [the file](src/a.rs) and `lib/b.luau` for more words about it here. ", 225) .. "Ship it?",
	["unopened brackets"] = "Ship it? a/" .. string.rep(")", 16384),
} do
	T.fast("reply: a long line of " .. name .. " draws quickly", 1, function()
		local layout, drawn = marked_reply(long, { "Ship it?" })
		return layout ~= nil and drawn ~= nil
	end)
end

T.done()
