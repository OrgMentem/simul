--!nonstrict
-- Run with: luau tests/quick.test.luau
-- Quick actions (lib/quick.luau, lib/v_quick.luau): when each state holds,
-- which actions a card shows and their keys, what yes sends, the chips,
-- omp's notes on a command, and the Replies page.
local C = require("../lib/contracts")
local Fake = require("./helpers/fake_ui")
local Quick = require("../lib/quick")
local U = require("../lib/ui")
local VQuick = require("../lib/v_quick")

U.use(Fake.ui)

local T = require("./helpers/check")
local check = T.check

local function agent(over: { [string]: any }): C.Agent
	local a: any = { pane = 7, lane = "needs", state = "idle", since = 0, title = "t", project = "p", cwd = "/p", text = "done." }
	for k, v in over do
		a[k] = v
	end
	return a
end
local function asks(need: string?, requests: { any }?, source: string?): C.Reason
	return { kind = "asks", source = source or "classifier", need = need, requests = requests } :: any
end
local function labels(items: { Quick.Item }): string
	local out = {}
	for _, it in items do
		table.insert(out, it.a.label)
	end
	return table.concat(out, "|")
end

-- States ------------------------------------------------------------------------------
do
	local optional = { { quote = "I can also do x.", kind = "change", required = false } }
	local needed = { { quote = "Which one?", kind = "decide", required = true } }
	check("asks: a classifier request the agent needs", Quick.holds("asks", agent({ reason = asks("Which one?", needed) })) and not Quick.holds("offers", agent({ reason = asks("Which one?", needed) })))
	check("offers: a turn that asks nothing (only steps) offers and does not ask", Quick.holds("offers", agent({ reason = asks("I can also do x.", optional) })) and not Quick.holds("asks", agent({ reason = asks("I can also do x.", optional) })))
	-- 0.186.0: no part of the card reads `required`; a request asks by its group.
	local optional_ask = { { quote = "Shall I also do x?", kind = "decide", required = false } }
	local needed_step = { { quote = "Restart the app.", kind = "use", required = true } }
	check("asks: an optional ask still asks; a required step does not", Quick.holds("asks", agent({ reason = asks("Shall I also do x?", optional_ask) })) and not Quick.holds("offers", agent({ reason = asks("Shall I also do x?", optional_ask) }))
		and Quick.holds("offers", agent({ reason = asks("Restart the app.", needed_step) })) and not Quick.holds("asks", agent({ reason = asks("Restart the app.", needed_step) })))
	check("asks: an unsure reason counts", Quick.holds("asks", agent({ reason = { kind = "unsure", source = "classifier" } })))
	check("a working agent holds no finished-turn state", not Quick.holds("asks", agent({ state = "working", reason = asks("x?") })) and not Quick.holds("turn", agent({ state = "working" })) and Quick.holds("working", agent({ state = "working" })))
	check("long: the feed's whole length beats the card's cut message", Quick.holds("long", agent({ text = "short", turn_chars = Quick.LONG })) and not Quick.holds("long", agent({ text = string.rep("x", 700), turn_chars = 80 })))
	check("long: without a feed the card's message decides", Quick.holds("long", agent({ text = string.rep("é", Quick.LONG) })) and not Quick.holds("long", agent({ text = string.rep("é", Quick.LONG - 1) })))
	check("context: idle or working at 60 % or more", Quick.holds("context", agent({ context = 0.6 })) and Quick.holds("context", agent({ state = "working", context = 0.9 })) and not Quick.holds("context", agent({ context = 0.59 })))
	check("context: what the card shows as 60 % counts", Quick.holds("context", agent({ context = 0.599 })) and not Quick.holds("context", agent({ context = 0.594 })))
	check("failed and stuck read the reason", Quick.holds("failed", agent({ reason = { kind = "failed", source = "signal" } })) and Quick.holds("blocked", agent({ reason = { kind = "blocked", source = "signal" } })))
end

-- Which actions a card shows, and their keys -------------------------------------------
do
	local list = C.default_actions()
	local ask = agent({ reason = asks("Ship it?", { { quote = "Ship it?", kind = "decide", required = true } }), text = string.rep("x", 600) })
	check("a long reply that asks: yes, no, explain, then the fallback go, in list order", labels(Quick.items(list, ask)) == "yes|no|explain|go", labels(Quick.items(list, ask)))
	check("with two or more requests, yes and no stay off; explain (long) stays", labels(Quick.items(list, ask, true)) == "explain|go", labels(Quick.items(list, ask, true)))
	local asleep = table.clone(ask)
	asleep.sleep = "asleep"
	check("a hibernated pane offers what a live one does, omp's commands too", labels(Quick.items(list, asleep)) == labels(Quick.items(list, ask)), labels(Quick.items(list, asleep)))
	local report = agent({ reason = { kind = "done", source = "classifier" }, turn_chars = Quick.LONG })
	local keys = Quick.keys(report, Quick.items(list, report))
	check("⌃1..⌃4 on the first four buttons only", keys[7] == 1 and keys[8] == 2 and keys[9] == 3 and keys[10] == 4 and keys[11] == nil and labels(Quick.items(list, report)) == "review|show|ship|next?|explain")
	check("⌃n names the n-th button of the card, not the n-th action", Quick.at_key(list, ask, false, 3) == 11 and Quick.at_key(list, ask, true, 1) == 11 and Quick.at_key(list, report, false, 5) == nil)
	local working = agent({ state = "working", context = 0.7 })
	check("a working card: the working actions; no keys", labels(Quick.items(list, working)) == "status|wrap up" and next(Quick.keys(working, Quick.items(list, working))) == nil, labels(Quick.items(list, working)))
	local function row_of(a: C.Agent): string
		return labels(Quick.items(list, a, Quick.no_plain(a)))
	end
	check("a report: its next steps lead, in order, ⌃1 sends review", row_of(agent({ reason = { kind = "done", source = "classifier" } })) == "review|show|ship|next?")
	check("an offer: agree and ship, then go", row_of(agent({ reason = asks("I can also do x.", { { quote = "Run the release.", kind = "run", required = false } }) })) == "agree|ship|go")
	check("a failed turn: retry leads, go comes after the specific actions", row_of(agent({ reason = { kind = "failed", source = "signal" } })) == "retry|go")
	check("a short ask does not offer explain", not Quick.holds("long", agent({ reason = asks("Ship it?"), text = "Ship it?" })))
end

-- yes ---------------------------------------------------------------------------------
do
	check("the default yes sends yes", C.ACTIONS[1].label == "yes" and C.ACTIONS[1].prompt == "yes")
	local two = agent({ reason = asks("Which one?", {
		{ quote = "Which one?", kind = "decide", required = true },
		{ quote = "Give the name.", kind = "inform", required = true },
	}) })
	local one = agent({ reason = asks("Which one?", { { quote = "Which one?", kind = "decide", required = true } }) })
	check("two requests: yes and no stay off whether or not the card is open or marked", Quick.no_plain(two) and not Quick.no_plain(one) and not Quick.no_plain(agent({ reason = asks("Why?", nil, "rules") })))
	local beside = agent({ reason = asks("Ship it?", {
		{ quote = "Run the shots.", kind = "run", required = false, only_user = false },
		{ quote = "Ship it?", kind = "decide", required = true, answer = "yes_no" },
		{ quote = "Check the phone.", kind = "check", required = true },
	}) })
	check("one ask beside steps: yes and no answer it, the steps aside", not Quick.no_plain(beside) and Quick.holds("asks", beside) and not Quick.holds("offers", beside))
	local function one_of(answer: string?): C.Agent
		return agent({ reason = asks("Keep it or drop it?", { { quote = "Keep it or drop it?", kind = "decide", required = true, answer = answer } }) })
	end
	local list = C.default_actions()
	local function row(a: C.Agent): string
		return labels(Quick.items(list, a, Quick.no_plain(a)))
	end
	check("one yes-or-no request, or one with no answer word: yes and no, no pick buttons", row(one_of("yes_no")) == "yes|no|go" and row(one_of(nil)) == "yes|no|go", row(one_of("yes_no")))
	check("one pick between options: advise instead of yes and no", row(one_of("choice")) == "advise|go", row(one_of("choice")))
	check("one open question: agree, neither yes and no nor advise", row(one_of("open")) == "agree|go", row(one_of("open")))
	local pick_and_more = agent({ reason = asks("Keep it or drop it?", {
		{ quote = "Keep it or drop it?", kind = "decide", required = true, answer = "choice" },
		{ quote = "Give the name.", kind = "inform", required = true, answer = "open" },
	}) })
	check("a pick among two requests: no pick buttons, they would not say which they answer; agree answers them all", not Quick.holds("choice", pick_and_more) and Quick.holds("open", pick_and_more) and row(pick_and_more) == "agree|go", row(pick_and_more))
	check("the settings preview of a choice card shows the pick buttons", labels(Quick.items(list, Quick.sample("choice", false), Quick.no_plain(Quick.sample("choice", false)))) == "advise|go")
	check("the settings preview of an open ask shows agree", labels(Quick.items(list, Quick.sample("open", false), Quick.no_plain(Quick.sample("open", false)))) == "agree|go")
	-- 0.128.0: the agent's options lead the row; one it recommends stands
	-- for advise, and ⌃n follows the row as drawn.
	local starred = agent({ since = 42, reason = asks("Keep it or drop it?", { { quote = "Keep it or drop it?", kind = "decide", required = true, answer = "choice",
		options = { "1. Keep it", "2. Drop it" }, recommended = "1. Keep it" } }) })
	check("a pick the agent recommends: advise leaves, ⌃1 goes to the first button left", row(starred) == "go"
		and C.ACTIONS[Quick.at_key(list, starred, Quick.no_plain(starred), 1) :: number].label == "go", row(starred))
	local drawn = VQuick.row({ settings = { actions = list }, ui = { drafts = {} } } :: any, starred)
	local first = if drawn ~= nil then Fake.by_key(drawn, "o1") else nil
	local fp = require("../lib/asks").pick_key(require("../lib/asks").items(starred)[1], 1)
	check("the row's first buttons are the options, each sends its words for the pick it was drawn for",
		first ~= nil and Fake.act(first) == "quick-opt=7:1:" .. fp and Fake.by_key(drawn, "o2") ~= nil and Fake.has_class(first, "is-rec") and Fake.has_class(first, "is-tagged"))
	local several = agent({ reason = asks("Which?", { { quote = "Which?", kind = "decide", required = true, answer = "several", options = { "a", "b" } } }) })
	check("which of these: agree, neither yes and no nor advise", row(several) == "agree|go", row(several))
	check("no button carries a guess chip, rules or not", Quick.chip(C.ACTIONS[1], agent({ reason = asks("Why did it fail?", nil, "rules") })) == nil)
	local signin = agent({ reason = asks("Sign in again.", { { quote = "Sign in again with `gh auth login`.", kind = "sign_in", required = true, only_user = true, answer = "open" } }) })
	local signin_and_open = agent({ reason = asks("Sign in, then name it.", {
		{ quote = "Sign in again with `gh auth login`.", kind = "sign_in", required = true, only_user = true, answer = "open" },
		{ quote = "What should I name it?", kind = "decide", required = true, answer = "open" },
	}) })
	check("a sign-in beside another ask: no agree, it would hand the sign-in to the agent", not Quick.holds("open", signin_and_open) and not Quick.holds("open", signin))
	local signed = VQuick.row({ settings = { actions = list }, ui = { drafts = {} } } :: any, signin)
	local signin_key = require("../lib/asks").signin_key(signin, require("../lib/asks").items(signin)[1])
	check("one sign-in: no yes or no; done leads the row and sends that you signed in, for the sign-in it was drawn for", Quick.no_plain(signin)
		and signed ~= nil and Fake.act(Fake.by_key(signed, "signed")) == "quick-done=7:" .. signin_key and string.find(Fake.text(signed), "yes", 1, true) == nil, row(signin))
	local npm = agent({ text = "npm refused the publish: the token has expired.", reason = signin.reason })
	check("done: another turn that asks a sign-in in the same words has another key",
		require("../lib/asks").signin_key(npm, require("../lib/asks").items(npm)[1]) ~= signin_key)
	local aa = agent({ text = "The target is Aa. Sign in again.", reason = signin.reason })
	local bb = agent({ text = "The target is BB. Sign in again.", reason = signin.reason })
	check("done: two replies whose one sum is the same still differ",
		require("../lib/asks").signin_key(aa, require("../lib/asks").items(aa)[1]) ~= require("../lib/asks").signin_key(bb, require("../lib/asks").items(bb)[1]))
	local steps = agent({ reason = asks("Try A.", {
		{ quote = "Try A.", kind = "check", required = false, only_user = true },
		{ quote = "Compare B.", kind = "check", required = false, only_user = true },
	}) })
	check("only steps: go, and no yes or no", string.find(row(steps), "go", 1, true) ~= nil and string.find(row(steps), "yes", 1, true) == nil, row(steps))
end

-- Chips ---------------------------------------------------------------------------------
do
	local idle, working = agent({}), agent({ state = "working" })
	local function chip(label: string, prompt: string, on: C.Agent, mode: string?): string
		local c = Quick.chip({ label = label, prompt = prompt, when = { "turn" }, mode = mode :: any }, on)
		return if c == nil then "-" elseif c.held then "clock" else c.tone .. ":" .. c.text
	end
	check("a side question: btw", chip("explain", "/btw why", idle) == "btw:btw")
	check("another command: its name, unless the label names it", chip("shrink", "/compact", idle) == "cmd:compact" and chip("retry", "/retry", idle) == "-" and chip("hand off", "/handoff", idle) == "-")
	check("working: text steers; a held command and queued text show a clock", chip("go", "Go on.", working) == "steer:steer" and chip("shrink", "/compact remote", working) == "clock" and chip("then", "Then test.", working, "after") == "clock")
	check("working: both handoff commands send immediately, even with the after mode set",
		chip("hand off", "/handoff keep the plan", working, "after") == "-" and chip("save", "/compact handoff", working, "after") == "cmd:compact")
	check("/btw beside a working turn keeps its chip", chip("status", "/btw where are you", working) == "btw:btw")
	check("only an omp card shows the side-question chip for the shortcut",
		chip("status", "?why", agent({ state = "working", program = "omp" }), "after") == "btw:btw"
		and chip("status", "?why", agent({ state = "working", program = "claude" }), "after") == "clock")
end

-- omp's notes on what an action sends -------------------------------------------------------
do
	local function tones(prompt: string, known: { string }?): string
		local out = {}
		for _, note in Quick.notes(prompt, known) do
			table.insert(out, note.tone)
		end
		return table.concat(out, ",")
	end
	check("an unknown command warns once the feeds list the omps' commands", tones("/hanfoff", {}) == "warn" and string.find(Quick.notes("/hanfoff", {})[1].text, "/hanfoff", 1, true) ~= nil)
	check("with no feed listing them, an unknown command is only a note", tones("/rumen", nil) == "info")
	check("an extension's command a feed lists is known", tones("/rumen", { "rumen", "autoresearch" }) == "")
	check("a skill command is known", tones("/skill:writing go", {}) == "")
	for _, text in { "/handoff", "/compact handoff keep the plan" } do
		local note = Quick.notes(text, {})[1]
		check(text .. ": the settings explain background handoff", note and note.tone == "info" and string.find(note.text, "without stopping the turn", 1, true) ~= nil)
	end
	local note = Quick.notes("/compact remote", {})[1]
	check("ordinary compaction still explains the hold", note and note.tone == "info" and string.find(note.text, "after the turn", 1, true) ~= nil)
	check("plain text: no notes", tones("Keep going.", {}) == "")
end

-- The Replies page ------------------------------------------------------------------------
do
	local function ctx_of(settings: { [string]: any }?, extra_list: any?): C.ViewCtx
		local s: any = { actions = C.default_actions(), classify_model = "mistral/zai-glm-5-3" }
		for k, v in settings or {} do
			s[k] = v
		end
		return ({ settings = s, ui = { view = "agents", drafts = {} }, list = extra_list, now = 0 } :: any) :: C.ViewCtx
	end
	local function page(ctx: C.ViewCtx, sel: number?, extra: any?, fold: boolean?): any
		local root = U.div("root", VQuick.settings_page(ctx, ({ kind = "settings", sel = sel or 0 } :: any), extra or {}, 20, fold == true), "root")
		return root
	end
	local root = page(ctx_of())
	local function mini(state: string): string
		local row = Fake.by_key(Fake.by_key(root, "prev") :: Fake.Node, state) :: Fake.Node
		local out = {}
		for _, n in Fake.by_class(row, "ar-qa-mini-l") do
			table.insert(out, n.p.text)
		end
		return table.concat(out, "|")
	end
	check("the preview shows what a card in each state shows, in card order", mini("working") == "status|wrap up" and mini("failed") == "retry|go", mini("working") .. " / " .. mini("failed"))
	check("a line per action and the add line after the last", Fake.by_key(root, "row-34") ~= nil and Fake.has_class(Fake.by_key(root, "row-35") :: Fake.Node, "is-add") and Fake.by_key(root, "row-36") == nil)
	check("the actions' lines drag by a grip, with no arrows", Fake.by_key(Fake.by_key(root, "row-21") :: Fake.Node, "grip") ~= nil and Fake.by_key(Fake.by_key(root, "row-21") :: Fake.Node, "up") == nil and Fake.by_key(Fake.by_key(root, "row-35") :: Fake.Node, "grip") == nil)
	local off = page(ctx_of({ classify_model = "off" }))
	check("with the classifier off the page says the rules decide asks, offers and done", #Fake.by_class(Fake.by_key(off, "prev") :: Fake.Node, "is-ruled") == 3)
	local no_turn = page(ctx_of({ actions = { { label = "go", prompt = "go", when = { "asks" } } } }))
	check("with no action on any turn, a warning", string.find(Fake.text(Fake.by_key(no_turn, "prev") :: Fake.Node), "No action uses “any turn”", 1, true) ~= nil)
	-- A touch layout starts with the states folded; the warning stays, and a tap on the heading opens them.
	local folded = Fake.by_key(page(ctx_of({ actions = { { label = "go", prompt = "go", when = { "asks" } } } }), nil, nil, true), "prev") :: Fake.Node
	check("folded: no state rows, the warning stays, the heading opens it", Fake.by_key(folded, "rows") == nil and string.find(Fake.text(folded), "any turn", 1, true) ~= nil and Fake.act(Fake.by_key(folded, "h") :: Fake.Node) == "qa-prev=1")
	local reopened = Fake.by_key(page(ctx_of(), nil, { qa_prev = true }, true), "prev") :: Fake.Node
	check("a tapped heading wins over the touch default", Fake.by_key(reopened, "rows") ~= nil and Fake.act(Fake.by_key(reopened, "h") :: Fake.Node) == "qa-prev=0")
	local edit = { label = { text = "go", cursor = 0 }, prompt = { text = "/hanfoff", cursor = 0 }, when = { working = true, turn = true }, mode = "now" }
	local edited = page(ctx_of(nil, { facts = { commands = {} } }), 21, { field = "quick", edit = edit, part = "label" })
	local line = Fake.by_key(edited, "row-21") :: Fake.Node
	local on = {}
	for _, n in Fake.by_class(line, "ar-qa-when") do
		if Fake.has_class(n, "is-on") then table.insert(on, n.p.key) end
		check("each condition changes on click and only restores focus from its overlay", Fake.act(n) == "qa-when=1:" .. n.p.key and Fake.by_key(n, "keep-stay") ~= nil)
	end
	check("the edited line ticks its states", table.concat(on, ",") == "working,turn", table.concat(on, ","))
	check("the edited line warns about another line with its button text and an unknown command", string.find(Fake.text(line), "Same button text as line 14", 1, true) ~= nil and string.find(Fake.text(line), "No agent lists /hanfoff", 1, true) ~= nil)
	check("a command has no choice of how it goes to a working agent", Fake.by_key(line, "mode") == nil)
	local plain = page(ctx_of(), 21, { field = "quick", edit = { label = { text = "x", cursor = 0 }, prompt = { text = "Go on.", cursor = 0 }, when = {}, mode = "after" }, part = "label" })
	local mode = Fake.by_key(Fake.by_key(plain, "row-21") :: Fake.Node, "mode") :: Fake.Node
	check("plain text chooses now or after its turn, and says when nothing is ticked", Fake.has_class(Fake.by_key(mode, "after") :: Fake.Node, "is-on") and string.find(Fake.text(Fake.by_key(plain, "row-21") :: Fake.Node), "Never shows", 1, true) ~= nil)
	for _, key in { "after", "now" } do
		local chip = Fake.by_key(mode, key) :: Fake.Node
		check("each delivery changes on click and only restores focus from its overlay", Fake.act(chip) == "qa-mode=1:" .. key and Fake.by_key(chip, "keep-stay") ~= nil)
	end
	local info = Fake.by_key(Fake.by_key(plain, "info-quick-edit") :: Fake.Node, "i") :: Fake.Node
	check("badge help does not open the keyboard during an edit", Fake.act(info) == "info=quick-edit" and Fake.by_key(info, "keep-info=quick-edit") == nil)
	local inactive = page(ctx_of(), 21, { field = "quick", edit = edit })
	local inactive_info = Fake.by_key(Fake.by_key(inactive, "info-quick-edit") :: Fake.Node, "i") :: Fake.Node
	check("badge help uses a plain button with no active field", Fake.act(inactive_info) == "info=quick-edit" and Fake.by_key(inactive_info, "keep-info=quick-edit") == nil)
	local undo = page(ctx_of(), nil, { removed = { a = C.ACTIONS[2], n = 2 } })
	check("after a removal the first line names the action and offers undo", Fake.act(Fake.by_key(undo, "undo") :: Fake.Node) == "qa-undo" and Fake.by_key(Fake.by_key(undo, "note"), "t").p.text == "“no”")
	local off = Fake.by_key(Fake.by_key(page(ctx_of()), "note"), "defaults") :: Fake.Node
	check("on the built-in list, restore defaults is off and does nothing", Fake.has_class(off, "is-off") and Fake.act(off) == nil)
	local custom = C.default_actions()
	table.remove(custom, 3)
	check("on another list, restore defaults acts", Fake.act(Fake.by_key(Fake.by_key(page(ctx_of({ actions = custom })), "note"), "defaults") :: Fake.Node) == "qa-defaults")
	local restored = page(ctx_of(), nil, { reset = custom })
	check("after a restore the first line says so and offers undo", Fake.act(Fake.by_key(restored, "undo") :: Fake.Node) == "qa-undo" and Fake.by_key(Fake.by_key(restored, "note"), "t").p.text == "Built-in actions restored")
	check("once the list changes again, the restore note goes", Fake.by_key(page(ctx_of({ actions = custom }), nil, { reset = custom }), "undo") == nil)
end

T.done()
