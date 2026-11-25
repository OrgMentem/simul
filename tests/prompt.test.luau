--!nonstrict
-- Run with: luau tests/prompt.test.luau
-- lib/v_prompt.luau: when the open card's text box opens at its end (the
-- prompt one scroll up), across card changes, two rosters and crews; and
-- when a long response leaves the box at its top, its prompt cut to three
-- lines that a tap opens.
local Fake = require("./helpers/fake_ui")
local C = require("../lib/contracts")
local Prompt = require("../lib/v_prompt")
local U = require("../lib/ui")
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

local NOW = 1000
local MID = string.rep("word ", 80) -- about nine lines: opens at its end
local LONG = string.rep("word ", 400) -- far past one text box
local BIG_PROMPT = string.rep("Check the release notes. ", 12) -- past three lines
local function agent(pane: number): any
	return { pane = pane, lane = "needs", cwd = "/repo" }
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
local member = { pane = 3, lane = "needs", crew = 9 }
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

if failures > 0 then
	print(string.format("%d failed", failures))
	os.exit(1)
end
