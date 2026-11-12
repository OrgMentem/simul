--!nonstrict
-- Run with: luau tests/prompt.test.luau
-- lib/v_prompt.luau: when the open card's text is scrolled to its response
-- (the anchor after the prompt), across card changes and two rosters.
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
local function agent(pane: number): any
	return { pane = pane, lane = "needs" }
end
local function ctx_for(pane: number, prompt: string?): any
	return { now = NOW, ui = { view = "agents" }, detail = { pane = pane, stream = { items = {}, omitted = 0, whole = true, prompt = prompt, started = NOW - 120 } } }
end
local function path_of(a: any): string
	return "card" .. tostring(a.pane)
end

-- One roster render: begin, draw the open card's text, then ask for the reveal.
local function render(pane: number, prompt: string?, shown: string?): (string?, string?)
	Prompt.begin()
	local ctx = ctx_for(pane, prompt)
	Prompt.decorate(ctx, agent(pane), U.el("div", { key = "body", class = "ar-card-body" }, {}))
	return Prompt.reveal(ctx, agent(pane), shown, path_of)
end

local at, shown = render(1, "Fix it.", nil)
check("an opened card reveals its anchor", at == "card1.body.inner.p-after", tostring(at))
local again, kept = render(1, "Fix it.", shown)
check("the next render leaves the scroll alone", again == nil and kept == shown)
local _, none = render(2, nil, kept)
check("a card with no prompt keeps nothing", none == nil)
local back = render(1, "Fix it.", none)
check("back on the first card it reveals again", back == "card1.body.inner.p-after")

-- Two rosters: each keeps its own `shown`, so neither undoes the other's scroll.
local _, a_shown = render(1, "Fix it.", nil)
local _, b_shown = render(2, "Ship it.", nil)
check("roster A stays put after roster B rendered", (render(1, "Fix it.", a_shown)) == nil)
check("roster B stays put after roster A rendered", (render(2, "Ship it.", b_shown)) == nil)

-- An anchor from an earlier render never counts: a card held closed this
-- render (a lane move) draws none, keeps nothing, and reveals once it opens.
Prompt.begin()
local held, held_shown = Prompt.reveal(ctx_for(1, "Fix it."), agent(1), nil, path_of)
check("a card drawn closed this render reveals nothing", held == nil and held_shown == nil)
check("and reveals when it opens", (render(1, "Fix it.", held_shown)) == "card1.body.inner.p-after")

-- A crew card: the anchor belongs to its picked member, the agent
-- `Contracts.open_pane` names, never to the crew root under `ui.open`.
Prompt.begin()
local member = { pane = 3, lane = "needs", crew = 9 }
Prompt.decorate(ctx_for(3, "Run the release tests."), member, U.el("div", { key = "body", class = "ar-card-body" }, {}))
local root_at = Prompt.reveal(ctx_for(3, "Run the release tests."), { pane = 9, lane = "needs" }, nil, path_of)
check("a crew root reveals nothing", root_at == nil, tostring(root_at))
local member_at = Prompt.reveal(ctx_for(3, "Run the release tests."), member, nil, path_of)
check("the picked member's anchor reveals", member_at == "card3.body.inner.p-after", tostring(member_at))

if failures > 0 then
	print(string.format("%d failed", failures))
	os.exit(1)
end
