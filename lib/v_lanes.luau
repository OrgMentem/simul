--!strict
-- View 1, "agents" (wave 2, Agents view slice; CSS in lanes.css): three
-- lanes in two stacks, `a` (needs you above working) and `b` (idle). The
-- idle lane is in tiers (lib/snooze.luau). There is no fleet lane (0.133.0;
-- user, 2026-11-16: "I think Fleet is not actually a good lane"): a parked
-- agent sits in its activity lane with the bring back icon, an agent of a
-- closed window is a row in its lane (with `all_windows` on, or while a
-- search finds it), an exited agent is history, and the care cards became
-- marks (lib/v_marks.luau, the view switch's hold). CSS decides the layout:
-- columns above 1100 px, two stacks to 641 px, one lane at a time at 640 px
-- or less (root class is-lane-<lane>).
--
-- Node keys: `lanes` > `a` | `b` > `<lane>` > `head` | `body` > `a<pane>`
-- (Contracts.path_card). Each lane body scrolls on its own. Agents come in
-- Model.lane order; the header shows the name and the count. When nobody
-- needs the user the needs-you body holds the all-clear panel and gives its
-- width to the others (root class is-all-clear). A working or idle lane with
-- nothing in it is `is-gone` (user, 2026-11-04: "a column should probably
-- hidden if it's empty"): the column layouts hide it, and a stack with no
-- lane left too; the one-lane layouts still show it when the lane toggle
-- chooses it.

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
type Layout = { shown: { [string]: boolean }, cols: number, clear: boolean }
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
		or (state ~= nil and state.cols ~= cols) then
		layouts[ui] = nil
	end
end

-- How many cards the needs-you lane draws: with `all_windows` on (or under a
-- search) a closed window's agent that needs you is one too.
function Lanes.needs(ctx: C.ViewCtx, list: C.List): number
	return Top.counts(list, Top.background(ctx, list)).needs
end

-- `is-all-clear` (Contracts.root_class) follows the lane's cards, and the
-- open card's hold keeps it while the card stays open.
function Lanes.root_class(ctx: C.ViewCtx, class: string): string
	class = string.gsub(class, " is%-all%-clear", "")
	local state = layouts[ctx.ui]
	local clear = if state ~= nil then state.clear else ctx.list ~= nil and Lanes.needs(ctx, ctx.list :: C.List) == 0
	return class .. (if clear then " is-all-clear" else "")
end

-- A lane header: the count, the name and the open card's place in the lane
-- (`2 of 6`, the carousel). A click moves the cursor to the lane (the phone
-- shows that lane).
local function head(ctx: C.ViewCtx, list: C.List, lane: C.Lane, count: number): any
	local class = "ar-lhead is-" .. lane
	if ctx.ui.lane == lane then
		class ..= " is-active"
	end
	if count == 0 then
		class ..= " is-zero"
	elseif lane == "needs" then
		class ..= " is-hot"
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
	local node = U.el("button", { key = "head", class = class, actions = { click = "lane=" .. lane } }, {
		U.text("ar-lhead-n", tostring(count), "n"),
		U.div("ar-lhead-t", text, "t"),
	})
	return if ctx.ui.search_open then U.keep_tap(node, "lane=" .. lane) else node
end


local EMPTY_TEXT: { [string]: string } = {
	working = "No agent is working",
	idle = "No idle agents",
}

-- The agents of closed windows in this lane (Top.background: with
-- `all_windows` on, or those a search found), each a row with its window's
-- tag, after the lane's cards.
local function background_nodes(ctx: C.ViewCtx, list: C.List, lane: C.Lane): { any }
	local out: { any } = {}
	for _, row in Top.background(ctx, list) do
		if Top.background_lane(row) == lane then
			table.insert(out, Card.background(ctx, row))
		end
	end
	return out
end

-- Find's closed sessions (0.134.0; user, 2026-11-16: closed matches during a
-- search sit in a History section under the lane's matches): while the chip
-- is on (lib/search.luau), under the lane shown on a narrow screen, under idle
-- on a wide one. A row resumes its session (`resume`, as a project card's
-- last line does). At most SHOWN rows; the rest are a count.
Lanes.SHOWN = 50
local function history_lane(ctx: C.ViewCtx): C.Lane
	local narrow = C.narrow(ctx.ui.settings_cols, ctx.ui.settings_rows)
	return if narrow then ctx.ui.lane else "idle"
end

local function history_nodes(ctx: C.ViewCtx, lane: C.Lane): { any }
	local closed = ctx.closed
	if closed == nil or not closed.on or #closed.all == 0 then
		return {}
	end
	if lane ~= history_lane(ctx) then
		return {}
	end
	local out: { any } = { U.div("ar-bg-head ar-hist-head", {
		U.text("ar-bg-t", "History", "t"),
		U.text("ar-hist-n", tostring(#closed.all), "n"),
	}, "hist") }
	for i, entry in closed.all do
		if i > Lanes.SHOWN then
			table.insert(out, U.text("ar-hist-more", string.format("%d more · narrow the search", #closed.all - Lanes.SHOWN), "hist-more"))
			break
		end
		local project = string.match(entry.cwd, "([^/]+)/*$") or ""
		table.insert(out, U.el("div", { key = "h" .. tostring(i), class = "ar-card is-row is-closed" }, {
			U.el("button", { key = "main", class = "ar-card-main is-row", title = "Resume this session", actions = { click = "resume=" .. entry.file } }, {
				U.el("span", { class = "ar-hist-icon" }, { U.icon("history") }),
				U.text("ar-card-title", entry.title, "title"),
				U.text("ar-card-project", project, "project"),
				U.text("ar-card-time", Model.age(math.max(0, ctx.now - entry.at)), "time"),
			}),
		}))
	end
	return out
end

local function lane_body(ctx: C.ViewCtx, list: C.List, lane: C.Lane, all: { C.Agent }): any
	-- A close in its undo time leaves its lane at once, so the neighbours
	-- close up and take a tap; its Undo is in the one row (0.161.0; user,
	-- 2026-11-18: the undo line in the card's place "blocks the user from
	-- tapping in that direction (prev/next) until done"). roster.order leaves
	-- it out too, so a glide's ghost index matches these cards.
	local agents = all
	if ctx.held ~= nil then
		agents = {}
		for _, agent in all do
			if ctx.held[agent.pane] == nil then
				table.insert(agents, agent)
			end
		end
	end
	local kids: { any } = {}
	local ghost = ctx.glide_ghost
	local held = ghost ~= nil and ghost.lane == lane
	local background = background_nodes(ctx, list, lane)
	for _, node in history_nodes(ctx, lane) do
		table.insert(background, node)
	end
	if #agents == 0 and not held and #background == 0 then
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
	-- 2026-11-13, after the undo time of a close of a lane's last card).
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

-- A lane node, whether it is gone (no card or background row, and no filter:
-- a filtered lane says the filter hides its cards) and whether it has no
-- card. Needs you never goes: with no card it holds the all-clear panel.
local function lane_node(ctx: C.ViewCtx, list: C.List, lane: C.Lane): (any, boolean, boolean)
	local agents = Model.lane(list, lane)
	-- The header shows the count without the cards on their way out
	-- (Model.settled_count); the lane stays while they still draw.
	local count = Top.counts(list, Top.background(ctx, list))[lane]
	local held = ctx.glide_ghost ~= nil and ctx.glide_ghost.lane == lane
	local gone = lane ~= "needs" and ctx.matched_projects == nil and count == 0 and not held
	local layout = layouts[ctx.ui]
	local wide = (ctx.ui.settings_cols or 0) >= 160 and (ctx.ui.settings_rows or 99) > 31
	if lane == "working" and wide then gone = false end
	if layout ~= nil then
		if not gone then layout.shown[lane] = true end
		if layout.shown[lane] then gone = false end
	end
	local class = "ar-lane is-" .. lane
	local history = ctx.closed ~= nil and ctx.closed.on and #ctx.closed.all > 0 and history_lane(ctx) == lane
	if count == 0 and not held and not history then
		class ..= " is-empty"
	end
	if history then
		class ..= " has-history"
	end
	if gone then
		class ..= " is-gone"
	end
	local kids = { head(ctx, list, lane, Model.settled_count(ctx, list, lane, count)), lane_body(ctx, list, lane, agents) }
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

-- A stack (key `a`: needs you above working; `b`: idle alone) and how many
-- of its lanes show. `is-gone` when every lane of it is gone; `is-clear` when
-- the all-clear panel is all it shows, so the two-stack layout keeps that
-- column narrow; `is-both` when both of its two lanes show.
local function stack_node(ctx: C.ViewCtx, list: C.List, key: string, top: C.Lane, bottom: C.Lane?): (any, number)
	local upper, upper_gone, upper_empty = lane_node(ctx, list, top)
	local lower: any, lower_gone = nil, true
	if bottom ~= nil then
		lower, lower_gone = lane_node(ctx, list, bottom)
	end
	local class = "ar-stack is-" .. key
	if upper_gone and lower_gone then
		class ..= " is-gone"
	elseif top == "needs" and upper_empty and lower_gone and ctx.matched_projects == nil then
		class ..= " is-clear"
	elseif not upper_gone and not lower_gone then
		class ..= " is-both"
	end
	local shown = (if upper_gone then 0 else 1) + (if lower_gone then 0 else 1)
	return U.div(class, if lower ~= nil then { upper, lower } else { upper }, key), shown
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
	if #list.agents == 0 and #Top.background(ctx, list) == 0 and not (ctx.closed ~= nil and ctx.closed.on and #ctx.closed.all > 0) then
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
		layouts[ctx.ui] = { shown = {}, cols = ctx.ui.settings_cols or 0,
			clear = Lanes.needs(ctx, list) == 0 }
	end
	-- The hold keeps a lane that empties, never a narrow one that fills: a
	-- needs-you card ends the all-clear part of it, so the lane takes its
	-- column (user, 2026-11-15: an arrival under a card open since all
	-- clear stayed in the 220 px panel, a few letters a line).
	local held = layouts[ctx.ui]
	if held ~= nil and Lanes.needs(ctx, list) > 0 then
		held.clear = false
	end
	local a, in_a = stack_node(ctx, list, "a", "needs", "working")
	local b, in_b = stack_node(ctx, list, "b", "idle", nil)
	-- `n-<lanes shown>` lets lanes.css choose columns by width and count.
	return U.div("ar-lanes n-" .. tostring(in_a + in_b), { a, b }, "lanes")
end

return Lanes
