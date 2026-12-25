--!nonstrict
-- Run with: luau tests/prompt.test.luau
-- lib/v_prompt.luau: when the open card's text box opens at its end (the
-- prompt one scroll up), across card changes, two rosters and crews: that of a
-- card without its conversation, which lib/v_history.luau places itself
-- (tests/v_history.test.luau); and when a long response leaves the box at its
-- top, its prompt cut to three lines that a tap opens.
local Fake = require("./helpers/fake_ui")
local C = require("../lib/contracts")
local Prompt = require("../lib/v_prompt")
local U = require("../lib/ui")
U.use(Fake.ui)

local T = require("./helpers/check")
local check = T.check

local NOW = 1000
local MID = string.rep("word ", 80) -- about nine lines: opens at its end
local LONG = string.rep("word ", 400) -- far past one text box
local BIG_PROMPT = string.rep("Check the release notes. ", 12) -- past three lines
local function agent(pane: number): any
	return { pane = pane, lane = "needs", cwd = "/repo", program = "claude" }
end
local function ctx_for(pane: number, prompt: string?, folds: any?): any
	return { now = NOW, ui = { view = "agents", folds = folds }, detail = { pane = pane, stream = { items = {}, omitted = 0, whole = true, prompt = prompt, started = NOW - 120 } } }
end
local function path_of(a: any): string
	return "card" .. tostring(a.pane)
end
local function body_of(text: string?): any
	return U.el("div", { key = "body", class = "ar-card-body" }, if text == nil then {} else { U.md(text) })
end

local function render(pane: number, prompt: string?, shown: string?, response: string?): (string?, string?)
	Prompt.begin()
	local ctx = ctx_for(pane, prompt)
	Prompt.decorate(ctx, agent(pane), body_of(response))
	return Prompt.peek(ctx, agent(pane), shown, path_of)
end

check("prompt sizing skips reference definitions and their gap, but counts definition-shaped prose and code",
	Prompt.text_lines("[a]: one\n\nText") == 1 and Prompt.text_lines("Text\n[a]: one") == 2
		and Prompt.text_lines("```text\n[a]: one\n[b]: two\n```") == 4)

local at, shown1 = render(1, "Fix it.", nil, MID)
check("an opened card scrolls its text box to the end", at == "card1.body.inner", tostring(at))
local again = render(1, "Fix it.", shown1, MID)
check("the next render leaves the scroll alone", again == nil, tostring(again))
local _, none = render(2, nil, nil)
check("a card with no prompt keeps nothing", none == nil)
local back = render(1, "Fix it.", none, MID)
check("back on the first card it scrolls again", back == "card1.body.inner", tostring(back))

-- Two rosters: each keeps its own `shown`, so neither undoes the other's scroll.
local _, a_shown = render(1, "Fix it.", nil, MID)
local _, b_shown = render(2, "Ship it.", nil, MID)
check("roster A stays put after roster B rendered", (render(1, "Fix it.", a_shown, MID)) == nil)
check("roster B stays put after roster A rendered", (render(2, "Ship it.", b_shown, MID)) == nil)

-- A box at another path is a new node (a crew that formed, broke up or
-- changed lanes): the same turn scrolls again.
Prompt.begin()
local moved_ctx = ctx_for(1, "Fix it.")
Prompt.decorate(moved_ctx, agent(1), body_of(MID))
local moved = Prompt.peek(moved_ctx, agent(1), a_shown, function(a: any): string return "crew" .. tostring(a.pane) end)
check("the same turn in a box at another path scrolls again", moved == "crew1.body.inner", tostring(moved))
Prompt.begin()
local form_ctx = ctx_for(1, "Fix it.")
Prompt.decorate(form_ctx, agent(1), U.el("div", { key = "scroll", class = "ar-card-scroll" }, { U.md(MID) }))
check("a card's text box that becomes its dialog scroller in the same turn keeps the one peek",
	Prompt.peek(form_ctx, agent(1), a_shown, path_of) == nil)
Prompt.begin()
local member_ctx = ctx_for(1, "Fix it.")
Prompt.decorate(member_ctx, agent(1), U.el("div", { key = "body-1", class = "ar-card-body" }, { U.md(MID) }))
check("the same turn in a crew member's box scrolls again",
	Prompt.peek(member_ctx, agent(1), a_shown, path_of) == "card1.body-1.inner")

-- A box from an earlier render never counts: a card held closed this
-- render (a lane move) marks none, keeps nothing, and scrolls once it opens.
Prompt.begin()
local held, held_shown = Prompt.peek(ctx_for(1, "Fix it."), agent(1), nil, path_of)
check("a card drawn closed this render scrolls nothing", held == nil and held_shown == nil)
check("and scrolls when it opens", (render(1, "Fix it.", held_shown, MID)) == "card1.body.inner")

-- A crew card: the box belongs to its picked member, the agent
-- `Contracts.open_pane` names, never to the crew root under `ui.open`.
Prompt.begin()
local member = { pane = 3, lane = "needs", crew = 9, program = "claude" }
Prompt.decorate(ctx_for(3, "Run the release tests."), member, body_of(MID))
local root_at = Prompt.peek(ctx_for(3, "Run the release tests."), { pane = 9, lane = "needs" }, nil, path_of)
check("a crew root scrolls nothing", root_at == nil, tostring(root_at))
local member_at = Prompt.peek(ctx_for(3, "Run the release tests."), member, nil, path_of)
check("the picked member's box scrolls", member_at == "card3.body.inner", tostring(member_at))

-- A response longer than a text box: nothing scrolls, the card opens at
-- its top; a prompt past three lines is cut, and its tap opens it.
check("a long response scrolls nothing", render(4, "Fix it.", nil, LONG) == nil)
local function bubble_of(prompt: string, response: string, folds: any?): any
	Prompt.begin()
	local body = body_of(response)
	Prompt.decorate(ctx_for(5, prompt, folds), agent(5), body)
	return Fake.by_key(body, "p-prompt")
end
local short_cut = bubble_of("Fix it.", LONG)
check("a short prompt over a long response is whole, with no tap", not Fake.has_class(short_cut, "is-cuttable") and Fake.act(short_cut) == nil)
local cut = bubble_of(BIG_PROMPT, LONG)
check("a long prompt over a long response is cut, and a tap opens it",
	Fake.has_class(cut, "is-cut") and Fake.act(cut) == "stream-toggle=5:p880"
		and string.find(Fake.text(Fake.by_key(cut, "meta")), "You", 1, true) ~= nil, Fake.act(cut))
local opened = bubble_of(BIG_PROMPT, LONG, { ["5:p880"] = true })
check("once opened it shows whole, and the next tap cuts it", Fake.has_class(opened, "is-open") and not Fake.has_class(opened, "is-cut")
	and Fake.act(opened) == "stream-toggle=5:p880")
local mid = bubble_of(BIG_PROMPT, MID)
check("a long prompt over about a box of response is whole", not Fake.has_class(mid, "is-cuttable"))
local function markdown(bubble)
	return Fake.find(bubble, function(n) return n.k == "md" end)
end
check("a folded prompt never offers Run", markdown(cut).p.run == false)
check("an expanded prompt uses the agent's folder", markdown(opened).p.cwd == "/repo" and markdown(opened).p.run ~= false)
local prefix = "[worker session] "
local capped = prefix .. string.rep("é", C.LIMIT.prompt - #prefix - 1) .. "…"
check("a capped prompt stays copy-only after its sender prefix comes off and the bubble opens",
	markdown(bubble_of(capped, LONG, { ["5:p880"] = true })).p.run == false)

-- The copy button under a prompt, whoever sent it (lib/turn_copy.luau).
do
	local TurnCopy = require("../lib/turn_copy")
	local saved = TurnCopy.source
	TurnCopy.source = {
		prompt = function(pane: number): (string?, boolean) return if pane == 5 then "Fix it." else nil, true end,
		answers = function(_pane: number): { C.Answer }? return nil end,
	}
	local function button_of(pane: number, prompt: string, set: ((any) -> ())?): any
		Prompt.begin()
		local ctx = ctx_for(pane, prompt)
		if set ~= nil then set(ctx) end
		local body = body_of(MID)
		Prompt.decorate(ctx, agent(pane), body)
		return Fake.by_key(Fake.by_key(body, "p-prompt"), "copy")
	end
	local mine = button_of(5, "Fix it.")
	check("a prompt has a copy button", mine ~= nil and Fake.act(Fake.by_key(mine, "b")) == "copy-prompt=q5|5" and #mine.c == 1)
	check("another session's prompt has one too", button_of(5, "[W1 session] Fix it.") ~= nil)
	check("no button when this Mac does not read the turn", button_of(6, "Fix it.") == nil)
	local done = button_of(5, "Fix it.", function(ctx) ctx.copied = { q5 = 100, a5 = 100 } end)
	check("its check pops on the button", #done.c == 2 and Fake.has_class(done.c[2], "ar-copied"))
	check("a copy from the card's menu leaves the button alone", #button_of(5, "Fix it.", function(ctx) ctx.copied = { a5 = 100 } end).c == 1)
	local typing = Fake.by_key(button_of(5, "Fix it.", function(ctx) ctx.ui.editing = 5 end), "b")
	check("while you type it keeps the typing, and only a click copies", Fake.has_class(typing, "ar-keep-control")
		and Fake.act(typing) == "copy-prompt=q5|5" and Fake.by_key(typing, "keep-stay") ~= nil)
	-- Your answers stand in the prompt's place: the button copies them.
	TurnCopy.source.answers = function(pane: number): { C.Answer }? return if pane == 5 then { { question = "Ship?", answer = "Yes" } } else nil end
	local answered = button_of(5, "Fix it.", function(ctx) ctx.detail.stream.answers, ctx.detail.stream.answers_at = { { question = "Ship?", answer = "Yes" } }, NOW - 60 end)
	check("your answers have a copy button for themselves", answered ~= nil and Fake.act(Fake.by_key(answered, "b")) == "copy-answers=q5|5")
	TurnCopy.source = saved
end

-- A prompt that names an image shows it over the bubble in place of its
-- path; a file that no longer reads keeps its path as text.
local function prompt_with(prompt: string, images: any): any
	Prompt.begin()
	local ctx = ctx_for(7, prompt)
	ctx.images = images
	local body = body_of(MID)
	Prompt.decorate(ctx, agent(7), body)
	return Fake.by_key(body, "p-prompt")
end
local IMG = "/tmp/simul/1123-1.png"
local with = prompt_with("@" .. IMG .. " why is this cut?", { [IMG] = { blob = "blob-1" } })
local thumb = Fake.find(with, function(n) return n.k == "image" end)
check("a sent image shows as a thumbnail in place of its path",
	thumb ~= nil and thumb.p.blob == "blob-1" and string.find(Fake.text(Fake.by_key(with, "b")), IMG, 1, true) == nil
		and string.find(Fake.text(Fake.by_key(with, "b")), "why is this cut?", 1, true) ~= nil)
local gone = prompt_with("@" .. IMG .. " why is this cut?", nil)
check("an image that no longer reads keeps its path",
	Fake.find(gone, function(n) return n.k == "image" end) == nil and string.find(Fake.text(Fake.by_key(gone, "b")), IMG, 1, true) ~= nil)

-- A question you cancelled (lib/v_cancelled.luau): the card keeps your
-- prompt on top, and the box under the agent's text holds the question and
-- its options in the form's order.
do
	local VCancelled = require("../lib/v_cancelled")
	local Form = require("../lib/form")
	local form = Form.parse_parts('<form><p>Both rules match <code>billing@x</code> mail.</p><fieldset><legend>Which rule wins?</legend>'
		.. '<label><input type="radio" name="r" value="a"> Invoices</label><label><input type="radio" name="r" value="b"> Vendors *new*</label></fieldset>'
		.. '<label>Notes <textarea name="n" placeholder="Anything else"></textarea></label></form>')
	local function cancelled_ctx(): any
		local ctx = ctx_for(8, "Fix the mail rules.")
		ctx.detail.stream.answers, ctx.detail.stream.answers_cancelled, ctx.detail.stream.answers_at = {}, true, NOW - 60
		ctx.detail.cancelled = { said = "I checked both rules.", form = form, at = NOW - 60 }
		return ctx
	end
	Prompt.begin()
	local ctx = cancelled_ctx()
	local body = body_of("I checked both rules.")
	Prompt.decorate(ctx, agent(8), body)
	local top = Fake.by_key(body, "p-prompt")
	check("a cancel the box shows keeps your prompt on top",
		top ~= nil and not Fake.has_class(top, "is-cancelled") and string.find(Fake.text(top), "Fix the mail rules.", 1, true) ~= nil)
	local box = VCancelled.block(ctx, agent(8), ctx.detail.cancelled)
	local md = Fake.find(box, function(n) return n.k == "md" end)
	local text = if md ~= nil then md.p.text else ""
	local intro, question, first, second, notes = string.find(text, "Both rules match `billing@x` mail.", 1, true),
		string.find(text, "**Which rule wins?**", 1, true), string.find(text, "- Invoices", 1, true),
		string.find(text, "- Vendors \\*new\\*", 1, true), string.find(text, "*Anything else*", 1, true)
	check("the box holds the form's text, its question and options in order, and a text field's hint",
		intro ~= nil and question ~= nil and first ~= nil and second ~= nil and notes ~= nil
			and intro < question and question < first and first < second and second < notes, text)
	check("the box's head says the cancel and when", string.find(Fake.text(box), "Question cancelled", 1, true) ~= nil
		and string.find(Fake.text(box), "You · 1m", 1, true) ~= nil, Fake.text(box))
end

-- Replies omp wrote before your newest answer come before the answers
-- bubble; the "After …" line stays with the reply it leads, and the reply
-- after the answer follows it. A reply with no time keeps the bubble on top.
-- Answers between replies open the card at its top, not its end, so the
-- reply above them is not scrolled out of view.
do
	local Card = require("../lib/v_card")
	local a = { pane = 11, lane = "idle", state = "idle", cwd = "/repo", text = "Done.", since = NOW - 30, title = "SITE", program = "claude" }
	local function draw(earlier_at: number?, answers: { any }?): (string, string?, any)
		local ctx = ctx_for(11, "Make the logos.")
		ctx.detail.text = "All 12 are done."
		ctx.detail.earlier = { { text = "The new round is running.", at = earlier_at } }
		ctx.detail.after = { "async-result" }
		ctx.detail.stream.answers = answers or { { question = "f2", answer = "No" } }
		ctx.detail.stream.answers_at = NOW - 60
		Prompt.begin()
		local box = Card.kept_box(ctx, a, ctx.detail, "kept")
		local at, _, edge = Prompt.peek(ctx, a, nil, path_of)
		return Fake.text(box), if at ~= nil then edge else nil, box
	end
	local function order(earlier_at: number?): (number?, number?, number?, number?)
		local text = draw(earlier_at)
		return string.find(text, "The new round is running.", 1, true), string.find(text, "After", 1, true),
			string.find(text, "You answered", 1, true), string.find(text, "All 12 are done.", 1, true)
	end
	local reply, line, bubble, final = order(NOW - 600)
	check("a reply from before your answer comes first, then your answers, what woke omp and the last reply",
		reply ~= nil and line ~= nil and bubble ~= nil and final ~= nil and reply < bubble and bubble < line and line < final,
		tostring(reply) .. " " .. tostring(line) .. " " .. tostring(bubble) .. " " .. tostring(final))
	reply, line, bubble, final = order(NOW - 30)
	check("a reply from after your answer follows your answers",
		bubble ~= nil and reply ~= nil and final ~= nil and bubble < reply and reply < final, tostring(bubble) .. " " .. tostring(reply))
	reply, line, bubble = order(nil)
	check("a reply with no time leaves your answers on top", bubble ~= nil and reply ~= nil and bubble < reply)
	local short_qa = { { question = "f2", answer = "No" }, { question = "f3", answer = "No" } }
	local _, between, box = draw(NOW - 600, short_qa)
	local _, on_top = draw(nil, short_qa)
	check("answers between replies scroll the card to its top once; answers on top scroll it to its end",
		between == "start" and on_top == "end", tostring(between) .. " " .. tostring(on_top))
	local bubble_node = Fake.by_key(box, "p-prompt")
	check("short answers between replies that fit stay whole", bubble_node ~= nil and not Fake.has_class(bubble_node, "is-cut"))
end

-- The rewind button stands under your message. (Under your answers, which are
-- in the turn, it is lib/v_history.luau's.)
do
	local function offers(stream: any, a: any): boolean
		Prompt.begin()
		local ctx = ctx_for(1, "Fix it.")
		ctx.ui.drafts = {}
		for k, v in stream do ctx.detail.stream[k] = v end
		local body = body_of(MID)
		Prompt.decorate(ctx, a, body)
		return Fake.find(body, function(n) return Fake.act(n) == "hist-rewind=1" end) ~= nil and Prompt.held(1) ~= nil
	end
	local function omp(state: string, sleep: string?): any
		return { pane = 1, lane = "idle", cwd = "/repo", program = "omp", state = state, sleep = sleep }
	end
	local answered = { answers = { { question = "Go on?", answer = "Yes" } }, answers_at = NOW - 60 }
	check("your prompt has the rewind button, asleep too", offers({}, omp("idle")) and offers({}, omp("idle", "asleep")))
	check("your answers and a cancelled question have none from here", not offers(answered, omp("working"))
		and not offers({ answers = {}, answers_cancelled = true, answers_at = NOW - 60 }, omp("idle")))
	check("an open question has none", not offers(answered, omp("waiting_input")))

	-- A row that omp holds hides the pen, but not while you edit.
	local function pen(resend: any, row: string): boolean
		Prompt.begin()
		local ctx = ctx_for(1, "Fix it.")
		ctx.ui.drafts = { ["1"] = { pane = 1, state = "draft", resend = resend, flights = { { id = "r", text = "yes", state = row, at = 1 } } } :: any }
		ctx.detail.stream.started = NOW - 60
		local body = body_of(MID)
		Prompt.decorate(ctx, omp("idle"), body)
		return Fake.find(body, function(n) return n.p ~= nil and (n.p.title == "Cancel the edit" or n.p.title == "Edit this message") end) ~= nil
	end
	local edit = { prompt = "Fix it.", turn = "1" }
	check("a held row hides the pen, but not the way out of an edit", not pen(nil, "queued") and pen(edit, "queued"))
	check("a row that did not go leaves the pen", pen(nil, "not_sent") and pen(edit, "not_sent"))
end

T.done()
