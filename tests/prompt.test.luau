--!nonstrict
-- Run with: luau tests/prompt.test.luau
-- lib/v_prompt.luau: when the open card's text is scrolled to its response
-- (the anchor after the prompt), across card changes and two rosters; and
-- when the anchor is skipped because the card shows all of its text.
local Fake = require("./helpers/fake_ui")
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
local LONG = string.rep("word ", 80) -- enough text to need the peek
local function agent(pane: number): any
	return { pane = pane, lane = "needs" }
end
local function ctx_for(pane: number, prompt: string?): any
	return { now = NOW, ui = { view = "agents" }, detail = { pane = pane, stream = { items = {}, omitted = 0, whole = true, prompt = prompt, started = NOW - 120 } } }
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
	return Prompt.reveal(ctx, agent(pane), shown, path_of)
end

local at, shown1 = render(1, "Fix it.", nil, LONG)
check("an opened card reveals its anchor", at == "card1.body.inner.p-after", tostring(at))
local again = render(1, "Fix it.", shown1, LONG)
check("the next render leaves the scroll alone", again == nil, tostring(again))
local _, none = render(2, nil, nil)
check("a card with no prompt keeps nothing", none == nil)
local back = render(1, "Fix it.", none, LONG)
check("back on the first card it reveals again", back == "card1.body.inner.p-after", tostring(back))

-- A card whose text box shows all of it anyway: no anchor (its "start"
-- reveal could only scroll the lane, jamming the card at its top), and no
-- gap to size.
local short = render(4, "Fix it.", nil, "Done.")
check("a card that shows all of its text reveals nothing", short == nil, tostring(short))

-- A bigger prompt draws a bigger gap: the gap must cover the bubble the
-- anchor scrolls past.
-- Two rosters: each keeps its own `shown`, so neither undoes the other's scroll.
local _, a_shown = render(1, "Fix it.", nil, LONG)
local _, b_shown = render(2, "Ship it.", nil, LONG)
check("roster A stays put after roster B rendered", (render(1, "Fix it.", a_shown, LONG)) == nil)
check("roster B stays put after roster A rendered", (render(2, "Ship it.", b_shown, LONG)) == nil)

-- An anchor from an earlier render never counts: a card held closed this
-- render (a lane move) draws none, keeps nothing, and reveals once it opens.
Prompt.begin()
local held, held_shown = Prompt.reveal(ctx_for(1, "Fix it."), agent(1), nil, path_of)
check("a card drawn closed this render reveals nothing", held == nil and held_shown == nil)
check("and reveals when it opens", (render(1, "Fix it.", held_shown, LONG)) == "card1.body.inner.p-after")

-- A crew card: the anchor belongs to its picked member, the agent
-- `Contracts.open_pane` names, never to the crew root under `ui.open`.
Prompt.begin()
local member = { pane = 3, lane = "needs", crew = 9 }
Prompt.decorate(ctx_for(3, "Run the release tests."), member, body_of(LONG))
local root_at = Prompt.reveal(ctx_for(3, "Run the release tests."), { pane = 9, lane = "needs" }, nil, path_of)
check("a crew root reveals nothing", root_at == nil, tostring(root_at))
local member_at = Prompt.reveal(ctx_for(3, "Run the release tests."), member, nil, path_of)
check("the picked member's anchor reveals", member_at == "card3.body.inner.p-after", tostring(member_at))

if failures > 0 then
	print(string.format("%d failed", failures))
	os.exit(1)
end
