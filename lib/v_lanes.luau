--!strict
-- View 1, "agents" (wave 2, Agents view slice; CSS in lanes.css): four
-- lanes in two stacks, `a` (needs you above working) and `b` (idle above
-- fleet). The idle lane is in tiers (lib/snooze.luau); the fleet lane holds
-- the parked and exited agents, the care cards and the background rows
-- (0.84.0; from 0.79.0 to 0.83 they were the idle lane's last tiers). CSS
-- decides the layout: columns above 1100 px (idle above fleet in one with
-- the `stack` setting), two stacks to 641 px, one lane at a time at 640 px
-- or less (root class is-lane-<lane>).
--
-- Node keys: `lanes` > `a` | `b` > `<lane>` > `head` | `body` > `a<pane>`
-- (Contracts.path_card). Each lane body scrolls on its own. Agents come in
-- Model.lane order; the header shows the name, the count and Model.fact. When
-- nobody needs the user the needs-you body holds the all-clear panel and gives
-- its width to the others (root class is-all-clear). A working, idle or fleet
-- lane with nothing in it is `is-gone` (user, 2026-11-04: "a column should
-- probably hidden if it's empty, especially fleet, to allow the others to
-- expand"): the column layouts hide it, and a stack with no lane left too;
-- the one-lane layouts still show it when the lane toggle chooses it.

local C = require("./contracts")
local Carousel = require("./carousel")
local Model = require("./model")
local U = require("./ui")
local Card = require("./v_card")
local Top = require("./v_top")
local Crew = require("./v_crew")
local Rail = require("./rail")
local Snooze = require("./snooze")
local Arrival = require("./arrival")
local Marks = require("./v_marks")

local Lanes = {}

-- Per block, not per render or pane. Do not save a reading hold across reloads.
type Layout = { shown: { [string]: boolean }, stack: boolean, cols: number, clear: boolean }
local layouts: { [C.Ui]: Layout } = setmetatable({}, { __mode = "k" }) :: any

function Lanes.release(ui: C.Ui)
	layouts[ui] = nil
end

-- A dismissal/close may hand on to another card before its list update.
-- Do not capture the departing lane again during that interval.
local function leaving(ctx: C.ViewCtx): boolean
	return ctx.leaving ~= nil and next(ctx.leaving) ~= nil
end

function Lanes.prepare(ctx: C.ViewCtx)
	local ui = ctx.ui
	local cols = ui.settings_cols or 0
	local state = layouts[ui]
	if ui.view ~= "agents" or ui.open == nil or cols <= 136
		or (ui.settings_rows or 99) <= 31 or ctx.matched_projects ~= nil
		or leaving(ctx)
		or (state ~= nil and (state.stack ~= ctx.settings.stack or state.cols ~= cols)) then
		layouts[ui] = nil
	end
end

function Lanes.root_class(ctx: C.ViewCtx, class: string): string
	local state = layouts[ctx.ui]
	if state == nil then return class end
	class = string.gsub(class, " is%-all%-clear", "")
	return class .. (if state.clear then " is-all-clear" else "")
end

-- A lane header: the count, the name, the open card's place in the lane
-- (`2 of 6`, the carousel) and, when the lane has two or more facts, those
-- facts at the right (Model.fact). A click moves the cursor to the lane (the
-- phone shows that lane).
local function head(ctx: C.ViewCtx, list: C.List, lane: C.Lane, count: number): any
	local fact = if ctx.matched_projects == nil then Model.fact(list, lane) else nil
	local class = "ar-lhead is-" .. lane
	if ctx.ui.lane == lane then
		class ..= " is-active"
	end
	if count == 0 then
		class ..= " is-zero"
	elseif lane == "needs" then
		class ..= " is-hot"
	end
	if fact ~= nil then
		class ..= " has-fact"
	end
	class ..= Snooze.lane_class(ctx, lane)
	local text: { any } = { U.text("ar-lhead-name", Top.LABEL[lane], "name") }
	local at = Carousel.place(ctx, lane)
	if at ~= nil then
		-- The idle lane adds the open card's tier: `2 of 6 · idle` (0.83.0).
		-- Cards on their way out no longer count (Model.settled).
		local tag = if lane == "idle" then Snooze.open_tag(ctx, list) else nil
		table.insert(text, U.text("ar-lhead-pos" .. Carousel.tick(ctx, lane), tostring(Model.settled_place(ctx, list, lane, at)) .. " of " .. tostring(#Model.settled(ctx, list, lane)) .. (if tag ~= nil then " · " .. tag else ""), "pos"))
	end
	if fact ~= nil then
		table.insert(text, U.text("ar-lhead-fact", fact, "fact"))
	end
	local node = U.el("button", { key = "head", class = class, actions = { click = "lane=" .. lane } }, {
		U.text("ar-lhead-n", tostring(count), "n"),
		U.div("ar-lhead-t", text, "t"),
	})
	return if ctx.ui.search_open then U.keep_tap(node, "lane=" .. lane) else node
end


-- The version the older agents run: one when they agree, else a plain word.
local function outdated_on(list: C.List): string
	local found: string? = nil
	for _, agent in list.agents do
		local omp = agent.omp
		if omp ~= nil and omp.outdated and omp.version ~= nil then
			if found ~= nil and found ~= omp.version then
				return "older versions"
			end
			found = omp.version
		end
	end
	return found or "an older version"
end

local function plural(n: number, one: string, many: string): string
	return if n == 1 then one else many
end

-- Care cards: they sit above the parked and exited agents and do not count.
local function care_nodes(list: C.List): { any }
	local out: { any } = {}
	local outdated = list.facts.outdated
	if outdated > 0 then
		local text = string.format(
			"%d %s on %s · %d idle can restart now",
			outdated,
			plural(outdated, "agent", "agents"),
			outdated_on(list),
			list.facts.restartable
		)
		table.insert(out, U.div("ar-care is-omp", {
			U.text("ar-care-t", "Older omp", "t"),
			U.text("ar-care-d", text, "d"),
			U.button("restart", "Review restart", "sheet-restart", { caps = Card.key("sheet-restart", "cards") }),
		}, "care-omp"))
	end
	local hot = Model.hot(list)
	if #hot > 0 then
		local percent = math.floor(C.THRESHOLD.context_bad * 100 + 0.5)
		local kids: { any } = {
			U.text("ar-care-t", "Context", "t"),
			U.text("ar-care-d", string.format("%d %s at %d%%+ context", #hot, plural(#hot, "agent", "agents"), percent), "d"),
		}
		-- Each agent over the threshold, with its own jump, and for an omp
		-- omp's /handoff (act `cmd`: as typed in its card's field, so a
		-- working agent's waits for its turn to end; lib/commands.luau).
		for _, agent in hot do
			local row: { any } = {
				U.text("ar-care-name", agent.title, "t"),
				U.text("ar-care-pct", string.format("%d%%", math.floor((agent.context or 0) * 100 + 0.5)), "p"),
			}
			if agent.omp ~= nil and (agent.state == "idle" or agent.state == "working") then
				table.insert(row, U.button("handoff", "Hand off", "cmd=" .. agent.pane .. ":handoff"))
			end
			table.insert(row, U.button("jump", "Jump", "jump=" .. agent.pane))
			table.insert(kids, U.div("ar-care-row", row, "r" .. agent.pane))
		end
		table.insert(out, U.div("ar-care is-context", kids, "care-context"))
	end
	return out
end

local EMPTY_TEXT: { [string]: string } = {
	working = "No agent is working",
	idle = "No idle agents",
	fleet = "Nothing parked or exited",
}

-- The window a background part's head names. The sheets say what Tern does
-- with it (it opens the window again at its next launch).
local function window_head(key: string): string
	local name = if key == "" then "The first window" else "Window " .. key
	return name .. " is closed"
end

-- The fleet lane's background part (user, 2026-11-04: "I think I ought to
-- have background jobs available somehow, perhaps under the idle or fleet
-- columns (a subsection?)"): the agents in the sessions of closed windows,
-- after the parked and exited rows, under a head per closed window.
local function background_nodes(ctx: C.ViewCtx, list: C.List): { any }
	local out: { any } = {}
	local shown: string? = nil
	for _, row in list.background or {} do
		if row.window ~= shown then
			shown = row.window
			table.insert(out, U.div("ar-bg-head", {
				U.text("ar-bg-t", "In the background", "t"),
				U.text("ar-bg-d", window_head(row.window), "d"),
			}, "bg-" .. (if row.window == "" then "first" else row.window)))
		end
		table.insert(out, Card.background(ctx, row))
	end
	return out
end

local function lane_body(ctx: C.ViewCtx, list: C.List, lane: C.Lane, agents: { C.Agent }, care: { any }): any
	local kids: { any } = table.clone(care)
	local ghost = ctx.glide_ghost
	local held = ghost ~= nil and ghost.lane == lane
	local background = if lane == "fleet" then background_nodes(ctx, list) else {}
	if #agents == 0 and not held and #care == 0 and #background == 0 then
		local filtered = ctx.matched_projects ~= nil
		table.insert(kids, U.node("empty", {
			key = "empty", role = "ar.native-empty",
			icon = if filtered then "search" elseif lane == "needs" then "check" else "inbox",
			title = if filtered then "No matching agents" elseif lane == "needs" then "All clear" else EMPTY_TEXT[lane],
			text = if filtered then "The filter hides this lane's cards" elseif lane == "needs" then "Nothing waits on you" else nil,
			variant = "center",
		}))
	end
	local lead = #kids
	-- The carousel (lib/carousel.luau): each card's signed distance from the
	-- open card of this lane. While the open card glides to another lane
	-- (lib/glide.luau), the ghost it left holds its place, so the cards around
	-- it keep theirs. A lane without the open card is quiet (headers alone,
	-- faded) under the `quiet` setting while another lane has it. The lane's
	-- first and last cards are marked for the open one, which keeps a missing
	-- neighbour's room empty, so it stays in the middle (carousel.css). A card
	-- on its way out (`is-leaving`, which folds to nothing) is no neighbour:
	-- counted, it left the open card a header's room short when it went, the
	-- lane's scroll end came up, and the card sat lower, then grew to the full
	-- room as the list dropped the agent and ran off the lane's bottom (user,
	-- 2026-11-13, after the undo time of a close of a lane's last card). A
	-- close still in its undo time (ctx.held) counts: its undo line needs the
	-- room.
	local at: number? = nil
	if held and ghost ~= nil then
		at = ghost.index - 0.5
	else
		for i, agent in agents do
			if agent.pane == ctx.ui.open then
				at = i
			end
		end
	end
	local function gone(agent: C.Agent): boolean
		return ctx.leaving ~= nil and ctx.leaving[agent.pane] == true
			and (ctx.held == nil or ctx.held[agent.pane] == nil)
	end
	local first_in, last_in = 1, #agents
	while first_in < #agents and gone(agents[first_in]) do
		first_in += 1
	end
	while last_in > 1 and gone(agents[last_in]) do
		last_in -= 1
	end
	local view = ctx.carousel
	local quiet = at == nil and view ~= nil and view.quiet and view.lane ~= lane
	for i, agent in agents do
		local d = if at ~= nil then (if i < at then math.floor(i - at) else math.ceil(i - at)) else nil
		local node = Card.member(ctx, agent, i <= first_in, i >= last_in, d, quiet)
		local crew = Crew.find(list, agent.pane)
		if crew ~= nil then node = Crew.render(ctx, agent, crew, node, Card.render) else Marks.decorate(ctx, agent, node) end
		-- After the crew's drawing, which replaces the card's parts.
		Arrival.decorate(ctx, agent, node, d)
		table.insert(kids, node)
	end
	if held and ghost ~= nil then
		table.insert(kids, math.clamp(lead + ghost.index, 1, #kids + 1), ghost.node)
	end
	if lane == "idle" then
		kids = Snooze.idle_lane(ctx, list, kids)
	end
	for _, node in background do
		table.insert(kids, node)
	end
	return U.keep_scroll("ar-lane-body", kids, "body", ctx.ui.search_open == true or ctx.ui.editing ~= nil)
end

-- A lane node, whether it is gone (no card, care card or background row, and
-- no filter: a filtered lane says the filter hides its cards) and whether it
-- has no card. Needs you never goes: with no card it holds the all-clear panel.
local function lane_node(ctx: C.ViewCtx, list: C.List, lane: C.Lane): (any, boolean, boolean)
	local agents = Model.lane(list, lane)
	-- Care cards sit at the top of the fleet lane; a filter hides them.
	local care: { any } = if lane == "fleet" and ctx.matched_projects == nil then care_nodes(list) else {}
	-- The fleet lane counts its background rows (Top.counts). The header
	-- shows the count without the cards on their way out
	-- (Model.settled_count); the lane stays while they still draw.
	local count = Top.counts(list)[lane]
	local held = ctx.glide_ghost ~= nil and ctx.glide_ghost.lane == lane
	local gone = lane ~= "needs" and ctx.matched_projects == nil and count == 0 and #care == 0 and not held
	local layout = layouts[ctx.ui]
	local wide = (ctx.ui.settings_cols or 0) >= 160 and (ctx.ui.settings_rows or 99) > 31
	if lane == "working" and wide then gone = false end
	if layout ~= nil then
		if not gone then layout.shown[lane] = true end
		if layout.shown[lane] then gone = false end
	end
	local class = "ar-lane is-" .. lane
	if count == 0 and not held then
		class ..= " is-empty"
	end
	if gone then
		class ..= " is-gone"
	end
	local kids = { head(ctx, list, lane, Model.settled_count(ctx, list, lane, count)), lane_body(ctx, list, lane, agents, care) }
	-- The rail of the lane that holds the open card (lib/rail.luau); the idle
	-- lane's is always shown (lib/snooze.luau). `has-rail` gives the rail its
	-- column (rail.css); a class, as the phone did not apply `:has()` there
	-- (0.83.8 to 0.84.0: the rail sat over the cards).
	local rail = (if lane == "idle" then Snooze.idle_rail(ctx, list) else nil) or Rail.node(ctx, list, lane)
	if rail ~= nil then
		table.insert(kids, rail)
		class ..= " has-rail"
	end
	-- With no card open in the needs-you lane, an arrival's banners sit at
	-- its foot (lib/arrival.luau).
	local foot = Arrival.lane_node(ctx, lane)
	if foot ~= nil then
		table.insert(kids, foot)
	end
	return U.div(class, kids, lane), gone, count == 0 and not held
end

-- A stack of two lanes (key `a` or `b`) and how many of its lanes show.
-- `is-gone` when both lanes are gone; `is-clear` when the all-clear panel is
-- all it shows, so the two-stack layout keeps that column narrow; `is-both`
-- when both show, so a column of idle above fleet sizes fleet to its content.
local function stack_node(ctx: C.ViewCtx, list: C.List, key: string, top: C.Lane, bottom: C.Lane): (any, number)
	local upper, upper_gone, upper_empty = lane_node(ctx, list, top)
	local lower, lower_gone = lane_node(ctx, list, bottom)
	local class = "ar-stack is-" .. key
	if upper_gone and lower_gone then
		class ..= " is-gone"
	elseif top == "needs" and upper_empty and lower_gone and ctx.matched_projects == nil then
		class ..= " is-clear"
	elseif not upper_gone and not lower_gone then
		class ..= " is-both"
	end
	local shown = (if upper_gone then 0 else 1) + (if lower_gone then 0 else 1)
	return U.div(class, { upper, lower }, key), shown
end

-- The lanes (key `lanes`); roster.luau puts it in `main.app.body`. Before the
-- first list it says `loading agents…`; with no agent at all, how to start one.
function Lanes.render(ctx: C.ViewCtx): any
	Lanes.prepare(ctx)
	local list = ctx.visible or ctx.list
	if list == nil then
		return U.div("ar-lanes is-loading", { U.div("ar-loading", {
			U.text("ar-empty-t", "Loading agents…", "label"),
			U.node("skeleton", { key = "placeholder", shape = "rows", rows = 5, variant = "pulse", aria = "Loading agents" }),
		}, "loading") }, "lanes")
	end
	if #list.agents == 0 and #(list.background or {}) == 0 then
		local filtered = ctx.matched_projects ~= nil
		return U.keep_scroll("ar-lanes is-none", { U.node("empty", {
			key = "empty", role = "ar.native-empty", icon = if filtered then "search" else "users",
			title = if filtered then "No matching agents" else "No agents running",
			text = if filtered then "Search hides the agents · clear or change the search" else "Use ＋ new agent to begin",
			variant = "center", grow = 1,
		}) }, "lanes", ctx.ui.search_open == true)
	end
	if layouts[ctx.ui] == nil and ctx.ui.open ~= nil and ctx.ui.view == "agents"
		and (ctx.ui.settings_cols or 0) > 136 and (ctx.ui.settings_rows or 99) > 31
		and ctx.matched_projects == nil and not leaving(ctx) then
		layouts[ctx.ui] = { shown = {}, stack = ctx.settings.stack,
			cols = ctx.ui.settings_cols or 0, clear = list.facts.counts.needs == 0 }
	end
	-- The hold keeps a lane that empties, never a narrow one that fills: a
	-- needs-you card ends the all-clear part of it, so the lane takes its
	-- column (user, 2026-11-15: an arrival under a card open since all
	-- clear stayed in the 220 px panel, a few letters a line).
	local held = layouts[ctx.ui]
	if held ~= nil and list.facts.counts.needs > 0 then
		held.clear = false
	end
	local a, in_a = stack_node(ctx, list, "a", "needs", "working")
	local b, in_b = stack_node(ctx, list, "b", "idle", "fleet")
	-- `n-<lanes shown>` lets lanes.css choose columns by width and count.
	local class = "ar-lanes n-" .. tostring(in_a + in_b)
	if ctx.settings.stack then
		class ..= " is-stacked"
	end
	return U.div(class, { a, b }, "lanes")
end

return Lanes
