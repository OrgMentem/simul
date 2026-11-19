--!nonstrict
-- Run with: luau tests/scroll_memory.test.luau
-- lib/scroll_memory.luau: which cards you left keep their text box, for
-- which turn, and how many fit the text limit; then Card.member drawing a
-- kept box hidden at the open card's path, where Tern keeps its offset.
local C = require("../lib/contracts")
local Fake = require("./helpers/fake_ui")
local Lanes = require("../lib/v_lanes")
local Memory = require("../lib/scroll_memory")
local Prompt = require("../lib/v_prompt")
local U = require("../lib/ui")
local sample = require("./samples/model")

U.use(Fake.ui)

local failures = 0
local function check(name: string, ok: boolean)
	if ok then
		print("ok   " .. name)
	else
		failures += 1
		print("FAIL " .. name)
	end
end

-- The memory alone ----------------------------------------------------------------

local roster = {}
local ui = { view = "agents" }
local agents = {}
local list = { crews = {}, agents = agents }
local function agent_at(pane)
	return { pane = pane, lane = if pane % 2 == 0 then "idle" else "needs", state = "idle", since = 10, text = "said " .. pane }
end
for pane = 1, 12 do agents[pane] = agent_at(pane) end
local function kept(pane)
	return if roster.scroll_memory ~= nil then roster.scroll_memory.entries[pane] else nil
end
-- One render with `open` open, as roster.luau orders it. A detail carries
-- the transcript's date of its prompt (`stream.started`, S1 unless given);
-- `extra` adds to the render's context (a search's `visible`, `held`).
-- Returns the detail each closed card draws its hidden box from, and
-- whether the open card's box took over a kept box without its place.
local S1 = { started = 1 }
local function draw(open, fresh, extra)
	ui.open = open
	local ctx = { ui = ui, list = list, detail = fresh or { pane = open, text = "text " .. tostring(open), stream = S1 } }
	for key, value in extra or {} do ctx[key] = value end
	local frame = Memory.begin(roster, ctx)
	local hidden = {}
	if frame then
		for _, agent in agents do
			hidden[agent.pane] = Memory.card(frame, ctx, agent, open == agent.pane)
		end
	end
	return hidden, frame and frame.replaced
end
for pane = 1, 9 do draw(pane) end
local hidden = draw(9)
local all = true
for pane = 1, 8 do all = all and hidden[pane] ~= nil and hidden[pane].text == "text " .. pane end
check("every card you left keeps its box while the text fits", all)
check("the open card draws no hidden box", hidden[9] == nil)
local _, back = draw(2)
check("a card you come back to keeps its place", back == false and kept(2) ~= nil)
draw(7)
local _, loading = draw(2, { pane = 2, pending = true, stream = S1 })
check("a read on its way starts the kept box afresh and keeps none", loading and kept(2) == nil and draw(7)[2] == nil)
draw(2)
draw(7)
local _, other_text = draw(2, { pane = 2, text = "another reply", stream = S1 })
check("another reply to the same prompt starts the kept box afresh", other_text)
draw(7)
agents[2].since += 1
check("a new turn drops the box of a closed card", draw(7)[2] == nil)
local _, new = draw(2)
check("after a new turn the card opens as before", not new)
draw(7)
agents[2].since += 1
local _, reached = draw(2)
check("a new turn that reaches the reopen starts the kept box afresh", reached)
draw(7)
agents[2].text = "a newer reply"
check("a new list text drops the box", draw(7)[2] == nil)
draw(2)
draw(7)
local _, same_prompt = draw(2)
check("the same prompt and reply come back to their place", same_prompt == false)
draw(7)
local _, quick = draw(2, { pane = 2, text = "text 2", stream = { started = 2 } })
check("a prompt the list never saw starts the kept box afresh", quick)
draw(2)
draw(7)
local _, again_text = draw(2, { pane = 2, text = "text 2", stream = S1, earlier = { { text = "the reply before" } } })
check("a continuation that repeats the last text starts the kept box afresh", again_text)
draw(2, { pane = 2, text = "text 2", stream = S1, earlier = { { text = "one" }, { text = "two" } } })
draw(7)
local _, shifted = draw(2, { pane = 2, text = "text 2", stream = S1, earlier = { { text = "two" }, { text = "text 2" } } })
check("replies that shift under the same count start the kept box afresh", shifted)
draw(2, { pane = 2, text = "text 2", stream = S1, earlier = { { text = "same", after = { "rules" } } } })
draw(7)
local _, relabeled = draw(2, { pane = 2, text = "text 2", stream = S1, earlier = { { text = "same", after = { "advisor" } } } })
check("the same texts after other hidden messages start the kept box afresh", relabeled)
draw(2, { pane = 2, text = "text 2", stream = S1, after = { "rules" } })
draw(7)
local _, same_show = draw(2, { pane = 2, text = "text 2", stream = S1, after = { "rules" } })
check("replies that show the same come back to their place", same_show == false)
draw(2, { pane = 2, text = "text 2", stream = S1, after = {} })
draw(7)
local _, no_line = draw(2, { pane = 2, text = "text 2", stream = S1 })
check("a last reply that lost its After line starts the kept box afresh", no_line)
draw(2)
draw(7)
Memory.forget(roster, 2)
check("a card whose box scroll had not gone out keeps no box", draw(7)[2] == nil)
draw(7)
draw(2, { pane = 2, unavailable = true, stream = S1 })
check("a card that showed no reply keeps no box", kept(2) == nil and draw(7)[2] == nil)
draw(2, { pane = 2, text = "a reply with no transcript" })
check("a reply the transcript does not date keeps no box", kept(2) == nil and draw(7)[2] == nil)
draw(2)
draw(7)
list.crews = { { root = 2 } }
local _, crew = draw(2)
check("a card that became a crew's root keeps no box", not crew and kept(2) == nil)
list.crews = {}
draw(2)
draw(7)
agents[2].lane, agents[2].state = "working", "working"
local _, working = draw(2)
check("a card whose agent now works starts the kept box afresh", working and kept(2) == nil)
agents[2] = agent_at(2)
draw(2)
draw(7)
agents[2].lane = "needs"
check("a lane move drops the box", draw(7)[2] == nil)
local others = {
	{ "a working agent", { state = "working" } },
	{ "a card in the working lane", { lane = "working" } },
	{ "a parked agent", { state = "parked" } },
	{ "an agent in no tab", { parked = true } },
	{ "a dialog", { dialog = {} } },
	{ "a dialog by its reason", { reason = { kind = "dialog" } } },
	{ "a crew", { crew = 42 } },
}
for _, case in others do
	agents[2] = agent_at(2)
	for k, v in case[2] do agents[2][k] = v end
	draw(2)
	check(case[1] .. " keeps no box", kept(2) == nil and draw(7)[2] == nil)
end
agents[2] = agent_at(2)
draw(2)
ui.view = "projects"
draw(7)
check("the projects view keeps no box", roster.scroll_memory == nil)
ui.view = "agents"
check("back in the agents view, a card left before keeps none", draw(7)[2] == nil)

-- The text limit ------------------------------------------------------------------

local function sized(pane, kb, prompt_kb)
	local stream = { started = 1, prompt = if prompt_kb then string.rep("p", prompt_kb * 1024) else nil }
	return { pane = pane, text = string.rep("x", kb * 1024), stream = stream }
end
local function boxes(open, fresh)
	local out = {}
	for pane, detail in draw(open, fresh) do out[pane] = detail ~= nil end
	return out
end
roster.scroll_memory = nil
draw(1, sized(1, 12))
draw(2, sized(2, 12))
draw(3, sized(3, 12))
local fit = boxes(4, sized(4, 1))
check("the oldest place goes first when the kept text passes 32 KB", fit[3] and fit[2] and not fit[1])
draw(1, sized(1, 12))
fit = boxes(4, sized(4, 1))
check("a card you leave again becomes the newest place", fit[1] and fit[3] and not fit[2])
draw(5, sized(5, 40))
fit = boxes(4, sized(4, 1))
check("the newest place stays whatever its size", fit[5] and not fit[1] and not fit[3])
roster.scroll_memory = nil
draw(1, sized(1, 10, 10))
draw(2, sized(2, 10, 10))
fit = boxes(3, sized(3, 1))
check("prompts count toward the 32 KB", fit[2] and not fit[1])
roster.scroll_memory = nil
local function answered(pane, kb)
	local half = string.rep("q", kb * 512)
	return { pane = pane, text = "x", stream = { started = 1, prompt = "p", answers = { { question = half, answer = half } } } }
end
draw(1, answered(1, 20))
draw(2, answered(2, 20))
fit = boxes(3, sized(3, 1))
check("the answers in place of the prompt count toward the 32 KB", fit[2] and not fit[1])
roster.scroll_memory = nil
draw(1, sized(1, 8))
draw(2, sized(2, 28))
local found = { crews = {}, agents = {} }
for _, agent in agents do
	if agent.pane ~= 2 then table.insert(found.agents, agent) end
end
local searched = {}
for pane, detail in draw(nil, nil, { visible = found }) do searched[pane] = detail ~= nil end
check("a card that a search hides takes no part of the limit", searched[1] and not searched[2])
roster.scroll_memory = nil
draw(1, sized(1, 8))
draw(2, sized(2, 28))
local undo = {}
for pane, detail in draw(3, sized(3, 1), { held = { [2] = true } }) do undo[pane] = detail ~= nil end
check("a card held by its close's undo time takes no part of the limit", undo[1] and not undo[2])
roster.scroll_memory = nil
draw(1, sized(1, 12))
draw(3, sized(3, 12))
agents[1].reason = { kind = "asks", source = "classifier", earlier = { requests = { { kind = "decide", quote = string.rep("q", 10 * 1024) } } } }
fit = boxes(5, sized(5, 1))
check("an earlier turn's requests under a needs-you reply count toward the 32 KB", fit[3] and not fit[1])
agents[1] = agent_at(1)

-- Card.member through the lanes ---------------------------------------------------

local function clone(value)
	if type(value) ~= "table" then return value end
	local out = {}
	for key, item in value do out[key] = clone(item) end
	return out
end
local lanes_list = clone(sample.list)
local cards = { view = "agents", lane = "needs", cursor = { needs = 101 }, drafts = {}, gen = "g1", counter = 1 }
local holder = {}
local SETTINGS = { sound = true, all_windows = false, quiet = false, actions = C.default_actions() }
-- The tree roster.luau draws around the lanes, with `open` open.
local function app(open, detail, keep)
	cards.open = open
	Prompt.begin()
	local ctx = { list = lanes_list, ui = cards, settings = SETTINGS, now = sample.now, detail = detail }
	ctx.scroll_memory = if keep == false then nil else Memory.begin(holder, ctx)
	return U.div("", { U.div(C.root_class(cards, lanes_list), { U.div("ar-body", { Lanes.render(ctx) }, "body") }, "app") }, "main")
end
local LEDGER = "The ledger has 412 rows in the old schema.\n\nMigrate now, or keep both readers for a week?"
local needs_box = C.path_card("needs", 101) .. ".body"
local other_box = C.path_card("needs", 104) .. ".body"
local idle_box = C.path_card("idle", 108) .. ".body"
local open = app(101, { pane = 101, text = LEDGER, stream = S1 })
local shown = Fake.path(open, needs_box)
check("the open needs-you card draws its text box", shown ~= nil and not shown.p.hidden and Fake.path(open, needs_box .. ".inner") ~= nil)
local left = app(104, { pane = 104, text = "Waiting on the store review.", stream = S1 })
local box = Fake.path(left, needs_box)
local inner = Fake.path(left, needs_box .. ".inner")
check("the card you left keeps its box, hidden, at the same path", box ~= nil and box.p.hidden == true and inner ~= nil and inner.k == "scroll")
check("the kept box draws the text you read", box ~= nil and string.find(Fake.text(box), "412 rows", 1, true) ~= nil)
app(108, { pane = 108, text = "Docs are rebuilt.", stream = S1 })
local idle_left = Fake.path(app(101, { pane = 101, text = LEDGER, stream = S1 }), idle_box)
check("an idle card keeps its box too", idle_left ~= nil and idle_left.p.hidden == true and string.find(Fake.text(idle_left), "Docs are rebuilt", 1, true) ~= nil)
local PROMPTED = { started = 1, prompt = "Check the store review." }
app(104, { pane = 104, text = "Waiting on the store review.", stream = PROMPTED })
local short_left = Fake.path(app(101, { pane = 101, text = LEDGER, stream = S1 }), other_box)
check("a short reply under its prompt keeps its box too", short_left ~= nil and short_left.p.hidden == true)
check("without the memory a closed card draws no text box", Fake.path(app(104, { pane = 104, text = "x", stream = S1 }, false), needs_box) == nil)

if failures > 0 then
	error(failures .. " checks failed")
end
