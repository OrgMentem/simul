--!nonstrict
-- Run with: luau tests/quick.test.luau
-- Quick actions (lib/quick.luau, lib/v_quick.luau): when each state holds,
-- which actions a card shows and their keys, what `{ask}` sends, the chips,
-- omp's notes on a command, and the Replies page.
local C = require("../lib/contracts")
local Fake = require("./helpers/fake_ui")
local Quick = require("../lib/quick")
local U = require("../lib/ui")
local VQuick = require("../lib/v_quick")

U.use(Fake.ui)

local failures = 0
local function check(name: string, ok: boolean, detail: string?)
	if ok then
		print("ok   " .. name)
	else
		failures += 1
		print("FAIL " .. name .. (if detail then ": " .. detail else ""))
	end
end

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
	check("offers: every request is optional, so it offers and does not ask", Quick.holds("offers", agent({ reason = asks("I can also do x.", optional) })) and not Quick.holds("asks", agent({ reason = asks("I can also do x.", optional) })))
	check("asks: an unsure reason counts", Quick.holds("asks", agent({ reason = { kind = "unsure", source = "classifier" } })))
	check("a working agent holds no finished-turn state", not Quick.holds("asks", agent({ state = "working", reason = asks("x?") })) and not Quick.holds("turn", agent({ state = "working" })) and Quick.holds("working", agent({ state = "working" })))
	check("long: the feed's whole length beats the card's cut message", Quick.holds("long", agent({ text = "short", turn_chars = Quick.LONG })) and not Quick.holds("long", agent({ text = string.rep("x", 700), turn_chars = 80 })))
	check("long: without a feed the card's message decides", Quick.holds("long", agent({ text = string.rep("é", Quick.LONG) })) and not Quick.holds("long", agent({ text = string.rep("é", Quick.LONG - 1) })))
	check("context: idle or working at 60 % or more", Quick.holds("context", agent({ context = 0.6 })) and Quick.holds("context", agent({ state = "working", context = 0.9 })) and not Quick.holds("context", agent({ context = 0.59 })))
	check("failed and stuck read the reason", Quick.holds("failed", agent({ reason = { kind = "failed", source = "signal" } })) and Quick.holds("blocked", agent({ reason = { kind = "blocked", source = "signal" } })))
end

-- Which actions a card shows, and their keys -------------------------------------------
do
	local list = C.default_actions()
	local ask = agent({ reason = asks("Ship it?", { { quote = "Ship it?", kind = "decide", required = true } }), text = string.rep("x", 600) })
	check("a long reply that asks: yes, no, continue, simplify, recap, in list order", labels(Quick.items(list, ask)) == "yes|no|continue|simplify|recap", labels(Quick.items(list, ask)))
	check("with two or more marked requests, yes and no stay off; simplify (asks or long) stays", labels(Quick.items(list, ask, true)) == "continue|simplify|recap", labels(Quick.items(list, ask, true)))
	local keys = Quick.keys(ask, Quick.items(list, ask))
	check("⌃1..⌃4 on the first four buttons only", keys[1] == 1 and keys[2] == 2 and keys[4] == 3 and keys[7] == 4 and keys[8] == nil)
	check("⌃n names the n-th button of the card, not the n-th action", Quick.at_key(list, ask, false, 3) == 4 and Quick.at_key(list, ask, true, 1) == 4 and Quick.at_key(list, ask, false, 5) == nil)
	local working = agent({ state = "working", context = 0.7 })
	check("a working card: hand off at 60 % context, then the working actions; no keys", labels(Quick.items(list, working)) == "recap|hand off|status|wrap up|then test" and next(Quick.keys(working, Quick.items(list, working))) == nil, labels(Quick.items(list, working)))
end

-- {ask} ---------------------------------------------------------------------------------
do
	local yes = "Yes, go ahead: {ask}"
	check("{ask}: the classifier's quote, in quotes", Quick.expand(yes, agent({ reason = asks("Should I ship it?") })) == "Yes, go ahead: “Should I ship it?”")
	local cut = string.sub("Pick the first option. Should I apply the fix now and leave the header for you to decide later, after the release? " .. string.rep("z", 200), 1, C.LIMIT.need)
	check("{ask}: a quote the list cut ends at its last sentence end", Quick.expand(yes, agent({ reason = asks(cut) })) == "Yes, go ahead: “Pick the first option. Should I apply the fix now and leave the header for you to decide later, after the release?”", Quick.expand(yes, agent({ reason = asks(cut) })))
	check("{ask}: a cut quote with no sentence end goes, with the colon before it", Quick.expand(yes, agent({ reason = asks(string.rep("word ", 40)) })) == "Yes, go ahead")
	local ruled = agent({ reason = asks("Why did it fail?", nil, "rules") })
	check("{ask}: a question the phrase rules found goes without the quote", Quick.expand(yes, ruled) == "Yes, go ahead")
	local chip = Quick.chip(C.ACTIONS[1], ruled)
	check("{ask}: then the button's chip says guess and names the question in its title", chip ~= nil and chip.text == "guess" and string.find(chip.title or "", "Why did it fail?", 1, true) ~= nil)
	check("no {ask}: the prompt as it is", Quick.expand("Keep going.", nil) == "Keep going.")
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
	check("to a working agent: text steers, a refused command and text set for after its turn wait (a clock)", chip("go", "Go on.", working) == "steer:steer" and chip("hand off", "/handoff", working) == "clock" and chip("then", "Then test.", working, "after") == "clock")
	check("/btw beside a working turn keeps its chip", chip("status", "/btw where are you", working) == "btw:btw")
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
	check("/handoff: omp refuses it while it works", tones("/handoff", {}) == "info")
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
	local function page(ctx: C.ViewCtx, sel: number?, extra: any?): any
		local root = U.div("root", VQuick.settings_page(ctx, ({ kind = "settings", sel = sel or 0 } :: any), extra or {}, 20), "root")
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
	check("the preview shows what a card in each state shows, in card order", mini("working") == "recap|status|wrap up|then test" and mini("failed") == "continue|retry|work through it|recap", mini("working") .. " / " .. mini("failed"))
	check("a line per action and the add line after the last", Fake.by_key(root, "row-32") ~= nil and Fake.has_class(Fake.by_key(root, "row-33") :: Fake.Node, "is-add") and Fake.by_key(root, "row-34") == nil)
	check("the first line moves only down, the last only up", Fake.act(Fake.by_key(Fake.by_key(root, "row-21") :: Fake.Node, "up") :: Fake.Node) == nil and Fake.act(Fake.by_key(Fake.by_key(root, "row-32") :: Fake.Node, "down") :: Fake.Node) == nil and Fake.act(Fake.by_key(Fake.by_key(root, "row-32") :: Fake.Node, "up") :: Fake.Node) == "qa-up=12")
	local off = page(ctx_of({ classify_model = "off" }))
	check("with the classifier off the page says the rules decide asks and offers, and yes is a guess", #Fake.by_class(Fake.by_key(off, "prev") :: Fake.Node, "is-ruled") == 2 and Fake.find(Fake.by_key(Fake.by_key(off, "prev") :: Fake.Node, "asks") :: Fake.Node, function(n) return Fake.has_class(n, "is-guess") end) ~= nil)
	local no_turn = page(ctx_of({ actions = { { label = "go", prompt = "go", when = { "asks" } } } }))
	check("with no action on any turn, a warning", string.find(Fake.text(Fake.by_key(no_turn, "prev") :: Fake.Node), "No action shows on any turn", 1, true) ~= nil)
	local edit = { label = { text = "continue", cursor = 0 }, prompt = { text = "/hanfoff", cursor = 0 }, when = { working = true, turn = true }, mode = "now" }
	local edited = page(ctx_of(nil, { facts = { commands = {} } }), 21, { field = "quick", edit = edit, part = "label" })
	local line = Fake.by_key(edited, "row-21") :: Fake.Node
	local on = {}
	for _, n in Fake.by_class(line, "ar-qa-when") do
		if Fake.has_class(n, "is-primary") then table.insert(on, n.p.key) end
	end
	check("the edited line ticks its states", table.concat(on, ",") == "working,turn", table.concat(on, ","))
	check("the edited line warns about another line with its button text and an unknown command", string.find(Fake.text(line), "line 4 has the same button text", 1, true) ~= nil and string.find(Fake.text(line), "no omp here lists /hanfoff", 1, true) ~= nil)
	check("a command has no choice of how it goes to a working agent", Fake.by_key(line, "mode") == nil)
	local plain = page(ctx_of(), 21, { field = "quick", edit = { label = { text = "x", cursor = 0 }, prompt = { text = "Go on.", cursor = 0 }, when = {}, mode = "after" }, part = "label" })
	local mode = Fake.by_key(Fake.by_key(plain, "row-21") :: Fake.Node, "mode") :: Fake.Node
	check("plain text chooses now or after its turn, and says when nothing is ticked", Fake.has_class(Fake.by_key(mode, "after") :: Fake.Node, "is-primary") and string.find(Fake.text(Fake.by_key(plain, "row-21") :: Fake.Node), "nothing ticked, so it never shows", 1, true) ~= nil)
	local undo = page(ctx_of(), nil, { removed = { a = C.ACTIONS[2], n = 2 } })
	check("after a removal the first line offers undo", Fake.act(Fake.by_key(undo, "undo") :: Fake.Node) == "qa-undo" and string.find(Fake.text(Fake.by_key(undo, "note") :: Fake.Node), "removed “no”", 1, true) ~= nil)
end

if failures > 0 then
	error(failures .. " check(s) failed")
end
print("all checks passed")
