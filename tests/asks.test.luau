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

local failures = 0
local function check(name: string, ok: boolean, detail: string?)
	if ok then
		print("ok   " .. name)
	else
		failures += 1
		print("FAIL " .. name .. (if detail then ": " .. detail else ""))
	end
end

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
check("items: the classifier's requests in the agent's order, with its flags", #items == 4 and items[1].group == "step" and items[3].group == "decide" and not items[4].required and items[4].agent_can and not items[1].agent_can)
check("words: a decision by the agent's own question, the rest by the classifier's words", Asks.words(items[3]) == "“" .. REPLACE .. "”" and Asks.words(items[2]) == "Give the account name for the rules")
check("choices: each group its own answers", table.concat((function()
	local out = {}
	for _, it in items do
		local ids = {}
		for _, c in Asks.choices(it) do table.insert(ids, c.id) end
		table.insert(out, table.concat(ids, ","))
	end
	return out
end)(), " ") == "done,later answer,call,later yes,no,call,answer you,done,later")

local text, cursor = Asks.compose(items, { [3] = "yes", [2] = "answer", [1] = "done" }, { [2] = "user" }, { "Thanks." }, 2)
check("compose: one numbered line per answer in the agent's order, your own lines after", text == "1. Restart the mail daemon on the Mac: done\n2. Give the account name for the rules: user\n3. “" .. REPLACE .. "”: yes\nThanks.", text)
check("compose: the caret goes to the end of the line you write", cursor == utf8.len("1. Restart the mail daemon on the Mac: done\n2. Give the account name for the rules: user"))
local picks, typed, extra = Asks.read(items, text)
check("read: the field gives back each answer, your words, and your own lines", picks[1] == "done" and picks[2] == "answer" and typed[2] == "user" and picks[3] == "yes" and picks[4] == nil and #extra == 1 and extra[1] == "Thanks.")
local edited = string.gsub(text, ": yes", ": no")
check("read: an edit in the field is an edit of the answer", (Asks.read(items, edited))[3] == "no")
local spaced = Asks.compose(items, { [1] = "done" }, nil, (select(3, Asks.read(items, "My first point.\n\nMy second point."))), nil)
check("read/compose: your paragraphs keep their blank line after the answers", spaced == "1. Restart the mail daemon on the Mac: done\nMy first point.\n\nMy second point.", spaced)
local crlf = Asks.read(items, "1. Restart the mail daemon on the Mac: done\r\n3. “" .. REPLACE .. "”: yes\r\n")
check("read: CRLF line ends are no part of the answer", crlf[1] == "done" and crlf[3] == "yes")
local pending_picks, pending_typed = Asks.read(items, "2. Give the account name for the rules: ")
check("answered: a line you have not written yet is not an answer", pending_picks[2] == "answer" and not Asks.answered(pending_picks, pending_typed)[2]
	and Asks.answered(Asks.read(items, "2. Give the account name for the rules: user"))[2])
local wrapped = Asks.items(agent_of({ reason = { kind = "asks", source = "classifier", requests = { { quote = "Should I use\nPostgres or SQLite?", kind = "decide" }, { quote = "x", kind = "decide" } } } }))
local wtext = Asks.compose(wrapped, { [1] = "yes" })
check("words: a quote over a line break is one line, and reads back", not string.find(wtext, "\n", 1, true) and (Asks.read(wrapped, wtext))[1] == "yes", wtext)
local one = { items[3] }
one[1] = table.clone(items[3])
one[1].n = 1
check("compose: one request needs no number", (Asks.compose(one, { [1] = "no" })) == "“" .. REPLACE .. "”: no")

-- The marks ---------------------------------------------------------------------------

local layout = Asks.layout(items, TEXT) :: Asks.Layout
check("layout: each quote marked where the reply has it, in the reply's order", layout ~= nil and table.concat(layout.order, ",") == "1,2,3,4")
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
check("ask-pick: the answer's line goes before your own lines", picked.text == "3. “" .. REPLACE .. "”: yes\nThanks." and not picked.focus)
check("ask-pick: the pop-out goes on to the next request with no answer", ui.ask_pop.n == 4 and picked.reveal == layout.paths[4])
local back = Asks.act(ui, agent, "ask-pick", "7:3:yes", picked.text, TEXT)
check("ask-pick: the same answer again takes it back", back.text == "Thanks.")
local write = Asks.act(ui, agent, "ask-pick", "7:2:answer", "", TEXT)
check("ask-pick write: the line waits for your words, the caret at its end and the field takes the keys", write.text == "2. Give the account name for the rules: " and write.focus and write.cursor == utf8.len(write.text) and ui.ask_pop == nil)
local all = Asks.act(ui, agent, "ask-all", "7", "2. Give the account name for the rules: user", TEXT)
local empty_all = Asks.act(ui, agent, "ask-all", "7", "2. Give the account name for the rules: ", TEXT)
check("ask-all: a line you have not written yet gets your call too", string.find(empty_all.text, "2. Give the account name for the rules: your call, go with what you recommend", 1, true) ~= nil, empty_all.text)
check("ask-all: your call where it decides or tells, go ahead where the agent can do it, a step only you can do stays open, your words stay",
	string.find(all.text, "2. Give the account name for the rules: user", 1, true) ~= nil
		and string.find(all.text, "”: your call, go with what you recommend", 1, true) ~= nil and string.find(all.text, "rules: go ahead, you do it", 1, true) ~= nil
		and string.find(all.text, "Restart", 1, true) == nil, all.text)

-- The open card ------------------------------------------------------------------------

local function ctx_of(over)
	local draft = Reply.draft({ drafts = {}, gen = "g", counter = 0 } :: any, agent, 100)
	local cui = { view = "agents", lane = "needs", cursor = {}, open = 7, drafts = { ["7"] = draft }, gen = "g", counter = 0 }
	return { ui = cui, settings = over or {}, now = 200, detail = { pane = 7, text = TEXT } }, draft
end
local ctx, draft = ctx_of()
local reply = VAsks.reply(ctx, agent, "text")
local mark3 = if reply ~= nil then Fake.by_key(reply, "m3") else nil
check("reply: the quote is a mark with its number, and a tap opens it", mark3 ~= nil and mark3.p.tag == "mark" and Fake.act(mark3) == "ask-open=7:3" and Fake.by_key(mark3, "badge").p.text == "3")
TextEdit.set(draft.buf, "3. “" .. REPLACE .. "”: yes")
local answered = Fake.by_key(VAsks.reply(ctx, agent, "text"), "m3")
local badge = Fake.by_key(answered, "badge")
check("reply: an answered mark says its answer behind a check", Fake.has_class(answered, "is-done") and Fake.text(badge) == "yes" and Fake.find(badge, function(n) return n.k == "icon" and n.p.name == "check" end) ~= nil)
check("reply: none with the marks off", VAsks.reply((ctx_of({ ask_marks = false })), agent, "text") == nil and VAsks.reply((ctx_of({ classify_model = "off" })), agent, "text") == nil)
local tray = VAsks.tray(ctx, agent)
check("tray: what it asks and how much is answered, next and your call on all", tray ~= nil and string.find(Fake.text(tray), "4 questions (1 answered):", 1, true) ~= nil
	and Fake.act(Fake.by_key(tray, "next")) == "ask-next=7" and Fake.act(Fake.by_key(tray, "all")) == "ask-all=7")
check("tray: folded until the first tap on a mark", Fake.has_class(tray, "is-folded"))
Asks.act(ctx.ui, agent, "ask-open", "7:3", "", TEXT)
local opened = VAsks.tray(ctx, agent)
check("tray: a tap on a mark unfolds it", opened ~= nil and not Fake.has_class(opened, "is-folded"))
check("tray: a phone keeps a tray a mark unfolded behind its ask button", Fake.has_class(opened, "is-auto"))
Asks.act(ctx.ui, agent, "ask-tray", "7", "", TEXT)
local shown = VAsks.tray(ctx, agent)
check("tray: the phone's ask button shows a tray a mark unfolded", not Fake.has_class(shown, "is-folded") and not Fake.has_class(shown, "is-auto"))
Asks.act(ctx.ui, agent, "ask-tray", "7", "", TEXT)
check("tray: the phone's ask button folds a shown tray", Fake.has_class(VAsks.tray(ctx, agent), "is-folded"))
Asks.act(ctx.ui, agent, "ask-tray", "7", "", TEXT)
Asks.act(ctx.ui, agent, "ask-fold", "7", "", TEXT)
Asks.act(ctx.ui, agent, "ask-open", "7:3", "", TEXT)
check("tray: folded again by hand, a later tap on a mark keeps it folded", Fake.has_class(VAsks.tray(ctx, agent), "is-folded"))
ctx.ui.ask_pop = nil
local one = table.clone(agent)
one.reason = table.clone(agent.reason)
one.reason.requests = { agent.reason.requests[3] }
check("tray: none for one request marked in the reply, the bar's yes answers it", VAsks.reply(ctx, one, "text") ~= nil and VAsks.tray(ctx, one) == nil)
ctx.ui.ask_pop = { pane = 7, n = 2, turn = "an older turn" }
check("popover: none for another turn's request", VAsks.popover(ctx, agent, "main.app.a7") == nil)
Asks.act(ctx.ui, agent, "ask-open", "7:2", "", TEXT)
local layer = VAsks.popover(ctx, agent, "main.app.a7")
local overlay = if layer ~= nil then layer.c[1] else nil
check("popover: an overlay anchored under the mark, with that request's answers",
	overlay ~= nil and overlay.k == "overlay" and overlay.p.anchor.node == "main.app.a7.body.inner.text" .. layout.paths[2] and overlay.p.anchor.side == "below"
		and Fake.by_key(overlay, "answer") ~= nil and string.find(Fake.text(overlay), "2 of 4", 1, true) ~= nil)
check("popover: write and answer are field taps, so the phone's keyboard comes up", Fake.by_key(Fake.by_key(overlay, "answer"), "keep-ask-pick=7:2:answer") ~= nil)
ctx.detail = { pane = 7, pending = true }
check("reply: none while the card's text loads (the card shows its note), and no pop-out for it", VAsks.reply(ctx, agent, "text") == nil and VAsks.popover(ctx, agent, "main.app.a7") == nil and not VAsks.marked(ctx, agent))
if failures > 0 then
	error(failures .. " check(s) failed")
end
print("all checks passed")
