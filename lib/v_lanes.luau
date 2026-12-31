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
local RecentClosed = require("./v_recent_closed")

local Lanes = {}

-- Per block, not per render or pane. Do not save a reading hold across reloads.
type Layout = { shown: { [string]: boolean }, cols: number, clear: boolean }
local layouts: { [C.Ui]: Layout } = setmetatable({}, { __mode = "k" }) :: any
-- The lanes' shape each block drew last (its stacks and the all-clear
-- panel; per block like `layouts`, never saved) and when it took that shape
-- (ViewCtx.now_ms): the renders of the next GLIDE_MS move every lane at once
-- (Lanes.render).
type Shape = { key: string, at: number?, pane: number?, path: string?, box: string?, first: number?, upto: number? }
local shapes: { [C.Ui]: Shape } = setmetatable({}, { __mode = "k" }) :: any
-- The lane glide's time (ms): Carousel.MS without its linger.
local GLIDE_MS = 220

function Lanes.release(ui: C.Ui)
	layouts[ui] = nil
end

-- A dismissal/close may hand on to another card before its list update.
-- Do not capture the departing lane again during that interval.
local function leaving(ctx: C.ViewCtx): boolean
	return ctx.leaving ~= nil and next(ctx.leaving) ~= nil
end

-- The hold and the lanes' columns follow the Mac's size (Contracts.desk):
-- while the iPhone holds the pane, the Mac's columns stay as they were.
function Lanes.prepare(ctx: C.ViewCtx)
	local ui = ctx.ui
	local desk_cols, desk_rows = C.desk(ui)
	local cols = desk_cols or 0
	local state = layouts[ui]
	if ui.view ~= "agents" or ui.open == nil or cols <= 136
		or (desk_rows or 99) <= 31 or ctx.matched_projects ~= nil
		or leaving(ctx)
		or (state ~= nil and state.cols ~= cols) then
		layouts[ui] = nil
	end
end

-- How many cards the needs-you lane draws: with `all_windows` on (or under a
-- search) a closed window's agent that needs you is one too.
function Lanes.needs(ctx: C.ViewCtx, list: C.List): number
	return Top.counts(list, Top.background(ctx, list), Top.background_more(ctx, list)).needs
end

-- Whether the needs-you lane holds the all-clear panel: it follows the
-- lane's cards, and the open card's hold keeps it while the card stays open.
local function all_clear(ctx: C.ViewCtx): boolean
	local state = layouts[ctx.ui]
	if state ~= nil then
		return state.clear
	end
	return ctx.list ~= nil and Lanes.needs(ctx, ctx.list :: C.List) == 0
end

-- `is-all-clear` (Contracts.root_class) follows all_clear.
function Lanes.root_class(ctx: C.ViewCtx, class: string): string
	class = string.gsub(class, " is%-all%-clear", "")
	return class .. (if all_clear(ctx) then " is-all-clear" else "")
end

-- A lane header: the count, the name, the agents that work inside a crew
-- card of another lane (working only: `+1 in crews`, Top.spill) and the open
-- card's place in the lane (`2 of 6`, the carousel). A click moves the cursor
-- to the lane (the phone shows that lane).
local function head(ctx: C.ViewCtx, list: C.List, lane: C.Lane, count: number): any
	local spill = if lane == "working" then Top.spill(list) else 0
	local class = "ar-lhead is-" .. lane
	if ctx.ui.lane == lane then
		class ..= " is-active"
	end
	if count == 0 and spill == 0 then
		class ..= " is-zero"
	elseif lane == "needs" then
		class ..= " is-hot"
	end
	class ..= Snooze.lane_class(ctx, lane)
	local text: { any } = { U.text("ar-lhead-name", Top.LABEL[lane], "name") }
	if spill > 0 then
		table.insert(text, U.text("ar-lhead-spill", "+" .. tostring(spill) .. " in crews", "spill"))
	end
	local at = Carousel.place(ctx, lane)
	if at ~= nil then
		-- The idle lane adds the open card's tier: `2 of 6 · idle` (0.83.0).
		-- Cards on their way out no longer count (Model.settled).
		local tag = if lane == "idle" then Snooze.open_tag(ctx, list) else nil
		table.insert(text, U.text("ar-lhead-pos" .. Carousel.tick(ctx, lane), tostring(Model.settled_place(ctx, list, lane, at)) .. " of " .. tostring(#Model.settled(ctx, list, lane)) .. (if tag ~= nil then " · " .. tag else ""), "pos"))
	end
	local node = U.el("button", {
		key = "head", class = class, actions = { click = "lane=" .. lane },
		attrs = { ["aria-pressed"] = tostring(ctx.ui.lane == lane) },
	}, {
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
	local more = Top.background_more(ctx, list)
	if more ~= nil and more[lane] > 0 then
		table.insert(out, U.text("ar-card-note", string.format("%d more in closed windows", more[lane]), "bg-more"))
	end
	return out
end

-- Find's closed sessions (0.134.0; user, 2026-11-16: closed matches during a
-- search sit in a History section under the lane's matches): while the chip
-- is on (lib/search.luau), under the lane shown on a narrow screen, under idle
-- on a wide one. A row resumes its session (`resume`, as a project card's
-- last line does). At most SHOWN rows; the rest are a count.
-- One tree serves the Mac and the phone, and the pane's size comes from the
-- client that used it last, so the size cannot pick the lane: with another
-- lane on view, the section is drawn twice and lanes.css shows one copy,
-- `is-hist-wide` under idle and `is-hist-narrow` under the lane on view.
-- With idle on view there is one copy for every width (""). nil: no copy.
Lanes.SHOWN = 50
local function history_place(ctx: C.ViewCtx, lane: C.Lane): string?
	local closed = ctx.closed
	if closed == nil or not closed.on or #closed.all == 0 then
		return nil
	end
	if lane == "idle" then
		return if ctx.ui.lane == "idle" then "" else " is-hist-wide"
	end
	return if lane == ctx.ui.lane then " is-hist-narrow" else nil
end

local function history_nodes(ctx: C.ViewCtx, lane: C.Lane): { any }
	local place = history_place(ctx, lane)
	if place == nil then
		return {}
	end
	local closed = ctx.closed :: any
	local out: { any } = { U.div("ar-bg-head ar-hist-head" .. place, {
		U.text("ar-bg-t", "History", "t"),
		U.text("ar-hist-n", tostring(#closed.all), "n"),
	}, "hist") }
	for i, entry in closed.all do
		if i > Lanes.SHOWN then
			table.insert(out, U.text("ar-hist-more" .. place, string.format("%d more · add more text to Find", #closed.all - Lanes.SHOWN), "hist-more"))
			break
		end
		local project = string.match(entry.cwd, "([^/]+)/*$") or ""
		table.insert(out, U.el("div", { key = "h" .. tostring(i), class = "ar-card is-row is-closed" .. place }, {
			Card.head_row({ key = "main", class = "ar-card-main is-row ar-press", title = "Resume this session", actions = { click = "resume=" .. entry.file } },
				U.text("ar-card-title", entry.title, "title"), nil, { U.el("span", { class = "ar-hist-icon" }, { U.icon("history") }) }, {
					U.text("ar-card-project", project, "project"),
					U.text("ar-card-time", Model.age(math.max(0, ctx.now - entry.at)), "time"),
				}, "button"),
		}))
	end
	return out
end

-- Under the header of Needs you after a restart that cut off more than one
-- agent, crew members too: how many, and the press that wakes them all, a few
-- at a time (lib/cut_off.luau). One alone has the button on its card. It
-- does not scroll with the cards: an open one would take it out of view.
local function cut_row(ctx: C.ViewCtx, list: C.List): any?
	local cut, wakes = require("./cut_off").count(ctx.ui_root or ctx.ui, list, ctx.now)
	if #cut + wakes < 2 then return nil end
	local kids: { any }
	if wakes > 0 then
		local words = "Waking " .. U.plural(wakes, "agent", "agents")
		kids = { U.wait_spinner(words), U.text("ar-cut-t", words, "t") }
	else
		kids = { U.text("ar-cut-t", string.format("A restart interrupted %d agents", #cut), "t") }
	end
	if #cut > 1 or (#cut > 0 and wakes > 0) then
		table.insert(kids, U.button("all", if wakes > 0 then "Continue the rest" else "Continue all", "cut-all",
			{ class = "ar-press", title = "Wake them, a few at a time, to go on where they stopped" }))
	end
	return U.div("ar-cut is-all", kids, "cut-all")
end

local function lane_body(ctx: C.ViewCtx, list: C.List, lane: C.Lane, all: { C.Agent }): any
	-- A close in its undo time leaves its lane at once, so the neighbours
	-- close up and take a tap; its Undo is in the one row (0.163.0; user,
	-- 2026-11-18: the undo line in the card's place "blocks the user from
	-- tapping in that direction (prev/next) until done").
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
	local background = background_nodes(ctx, list, lane)
	-- A History that only a narrow screen shows (`is-hist-narrow`): the lane
	-- also draws its empty state, which only a wide screen shows (lanes.css).
	local narrow_only = history_place(ctx, lane) == " is-hist-narrow"
	local wide_rows = #background
	for _, node in history_nodes(ctx, lane) do
		table.insert(background, node)
	end
	-- The idle lane's fold line of closed sessions (lib/v_recent_closed.luau).
	for _, node in RecentClosed.nodes(ctx, lane) do
		table.insert(background, node)
	end
	if not narrow_only then wide_rows = #background end
	if #agents == 0 and wide_rows == 0 then
		local filtered = ctx.matched_projects ~= nil
		-- Agents that work inside a crew card in needs you (Top.spill): the lane has no card, but they work.
		local spill = if lane == "working" and not filtered then Top.spill(list) else 0
		local empty = U.node("empty", {
			key = "empty", role = "ar.native-empty",
			icon = if filtered then "search" elseif lane == "needs" then "check" else "inbox",
			title = if filtered then "No matching agents" elseif lane == "needs" then "All clear"
				elseif spill > 0 then "No working card of its own" else EMPTY_TEXT[lane],
			text = if spill > 0 then U.plural(spill, "agent works", "agents work") .. " in a crew card in Needs you" else nil,
			variant = "center",
		})
		if lane == "needs" and not filtered then
			-- With no agent at all the lane says so and offers the first one.
			-- With idle ones the phone, which shows this lane alone, says how
			-- many (`is-hist-narrow`; `is-idle-go` keeps it off a small Mac pane).
			local hidden = if ctx.focus_counts ~= nil then ctx.focus_counts.hidden else 0
			local idle = Top.counts(list, Top.background(ctx, list), Top.background_more(ctx, list)).idle
			if #list.agents == 0 and #Top.background(ctx, list) == 0 and hidden == 0 then
				empty.p.icon, empty.p.title = "users", "No agents running"
				empty.c = { U.button("new", "New agent", "sheet-new", { class = "is-primary ar-press" }) }
				if RecentClosed.has(ctx, "idle") then
					table.insert(empty.c, U.button("resume", "Resume a closed session", "rc-show", { class = "ar-press" }))
				end
			elseif idle > 0 then
				empty.c = { U.button("idle", idle .. " idle", "lane=idle", { class = "is-hist-narrow is-idle-go ar-press" }) }
			end
		end
		-- An `empty` node takes no class: a box carries the narrow screen's hide.
		table.insert(kids, if narrow_only then U.div("ar-empty-wide is-hist-wide", { empty }, "empty-wide") else empty)
	end
	-- The carousel (lib/carousel.luau): each card's signed distance from the
	-- open card of this lane. A lane without the open card is quiet (headers
	-- alone, faded) under the `quiet` setting while another lane has it. The
	-- lane's first and last cards are marked for the open one, which keeps a
	-- missing neighbour's room empty, so it stays in the middle
	-- (carousel.css). A card on its way out (`is-leaving`, which folds to
	-- nothing) is no neighbour: counted, it left the open card a header's
	-- room short when it went, the lane's scroll end came up, and the card
	-- sat lower, then grew to the full room as the list dropped the agent
	-- and ran off the lane's bottom (user, 2026-11-13, after the undo time
	-- of a close of a lane's last card).
	local at: number? = nil
	for i, agent in agents do
		if agent.pane == ctx.ui.open then
			at = i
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
	-- The idle lane's tiers: each tier's first card after another draws a
	-- firmer top edge (lib/snooze.luau).
	local starts = if lane == "idle" then Snooze.tier_starts(list, ctx.now) else nil
	for i, agent in agents do
		local place: Card.Place = {
			first = i <= first_in, last = i >= last_in, d = if at ~= nil then i - at else nil,
			lane = true, tier_start = starts ~= nil and starts[agent.pane] == true,
		}
		local crew = Crew.find(list, agent.pane)
		if crew ~= nil then crew = Crew.shown(ctx.ui, crew) end
		table.insert(kids, if crew ~= nil then Crew.card(ctx, agent, crew, place) else Card.member(ctx, agent, place))
	end
	for _, node in background do
		table.insert(kids, node)
	end
	return U.keep_scroll("ar-lane-body", kids, "body", ctx.ui.search_open == true or ctx.ui.editing ~= nil)
end

-- A lane node, whether it is gone (no card or background row, and no filter:
-- a filtered lane says the filter hides its cards) and whether it has no
-- card. Needs you never goes: with no card it holds the all-clear panel. The
-- working lane stays while agents work inside a crew card in needs you.
local function lane_node(ctx: C.ViewCtx, list: C.List, lane: C.Lane): (any, boolean, boolean)
	local agents = Model.lane(list, lane)
	-- The header shows the count without the cards on their way out
	-- (Model.settled_count); the lane stays while they still draw.
	local count = Top.counts(list, Top.background(ctx, list), Top.background_more(ctx, list))[lane]
	local gone = lane ~= "needs" and ctx.matched_projects == nil and count == 0 and (lane ~= "working" or Top.spill(list) == 0)
		and not RecentClosed.has(ctx, lane)
	local layout = layouts[ctx.ui]
	local desk_cols, desk_rows = C.desk(ctx.ui)
	local wide = (desk_cols or 0) >= 160 and (desk_rows or 99) > 31
	if lane == "working" and wide then gone = false end
	if layout ~= nil then
		if not gone then layout.shown[lane] = true end
		if layout.shown[lane] then gone = false end
	end
	local class = "ar-lane is-" .. lane
	-- The phone shares this tree. Only desktop CSS uses the other-lane choice.
	local open_lane = if ctx.carousel ~= nil then ctx.carousel.lane else nil
	if open_lane ~= nil and open_lane ~= lane then
		if ctx.settings.other_lanes == "compact" then
			class ..= " is-compact"
		elseif ctx.settings.other_lanes == "dim" then
			class ..= " is-dim"
		end
	end
	local place = history_place(ctx, lane)
	local history = place ~= nil
	if count == 0 and not RecentClosed.has(ctx, lane) then
		-- A History that only a narrow screen shows: empty on a wide one (lanes.css).
		if not history then
			class ..= " is-empty"
		elseif place == " is-hist-narrow" then
			class ..= " is-empty-wide"
		end
	end
	if history then
		class ..= " has-history"
	end
	if gone then
		class ..= " is-gone"
	end
	local kids = { head(ctx, list, lane, Model.settled_count(ctx, list, lane, count)), lane_body(ctx, list, lane, agents) }
	local cut = if lane == "needs" then cut_row(ctx, list) else nil
	if cut ~= nil then
		table.insert(kids, 2, cut)
	end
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
	return U.div(class, kids, lane), gone, count == 0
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

-- Whether a card drawn on this render plays its own entrance or exit by hand
-- keyframes (cards.css): `is-leaving` folds a card that was sent, dismissed
-- or closed (a close its undo time holds is not drawn; a sent card stays
-- folded until its ack), a started agent's card drops in (`is-started`, for
-- the drop-in's 320 ms alone: ctx.dropping), and `is-arrived` lights a card
-- that came into needs you and left it again. Under the layout transition
-- the same node would move two ways at once (conventions C11: never both
-- on one node). The transition belongs to the whole container, so the
-- other cards jump too while this lasts.
local function hand_motion(ctx: C.ViewCtx, list: C.List): boolean
	local function drawn(pane: number): boolean
		return ctx.held == nil or ctx.held[pane] == nil
	end
	if ctx.leaving ~= nil then
		for pane in ctx.leaving do
			if drawn(pane) then return true end
		end
	end
	if ctx.dropping ~= nil then
		for pane in ctx.dropping do
			if drawn(pane) then return true end
		end
	end
	if ctx.arrived ~= nil then
		for pane in ctx.arrived do
			local agent = Model.by_pane(list.agents, pane)
			if agent ~= nil and agent.lane ~= "needs" and drawn(pane) then return true end
		end
	end
	return false
end

-- The lanes (key `lanes`); roster.luau puts it in `main.app.body`. Before the
-- first list it draws placeholder rows; with no agent it shows how to start one.
function Lanes.render(ctx: C.ViewCtx): any
	Lanes.prepare(ctx)
	local list = ctx.visible or ctx.list
	if list == nil then
		return U.div("ar-lanes is-loading", { U.div("ar-loading", {
			U.node("skeleton", { key = "placeholder", shape = "rows", rows = 5, variant = "pulse", aria = "Loading agents" }),
		}, "loading") }, "lanes")
	end
	-- With no agent the closed sessions' fold line still draws in its lane.
	if #list.agents == 0 and #Top.background(ctx, list) == 0 and not (ctx.closed ~= nil and ctx.closed.on and #ctx.closed.all > 0)
		and not RecentClosed.has(ctx, "idle") then
		local filtered = ctx.matched_projects ~= nil
		-- Agents that run outside the shown spheres are hidden, not absent.
		local hidden = if ctx.focus_counts ~= nil then ctx.focus_counts.hidden else 0
		return U.keep_scroll("ar-lanes is-none", { U.node("empty", {
			key = "empty", role = "ar.native-empty", icon = if filtered then "search" elseif hidden > 0 then "eye" else "users",
			title = if filtered then "No matching agents" elseif hidden > 0 then "No agents in the shown spheres" else "No agents running",
			text = if filtered then "Change or clear Find" elseif hidden > 0 then Top.hidden_note(hidden) else nil,
			variant = "center", grow = 1,
		}, if not filtered and hidden == 0 then { U.button("new", "New agent", "sheet-new", { class = "is-primary ar-press" }) } else nil) }, "lanes", ctx.ui.search_open == true)
	end
	local desk_cols, desk_rows = C.desk(ctx.ui)
	if layouts[ctx.ui] == nil and ctx.ui.open ~= nil and ctx.ui.view == "agents"
		and (desk_cols or 0) > 136 and (desk_rows or 99) > 31
		and ctx.matched_projects == nil and not leaving(ctx) then
		layouts[ctx.ui] = { shown = {}, cols = desk_cols or 0,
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
	-- `n-<lanes shown>` lets lanes.css choose columns by width and count. The
	-- lanes container carries Tern's layout transition (Tern 0.9.27), so a
	-- card that changes lane glides across the scrollers on its motionKey,
	-- in 220 ms, the roll's own time (Carousel.MS; the user chose it in the
	-- motion review, 2026-11-18). These renders draw without it:
	-- - A carousel step (an active roll, lib/carousel.luau): the roll moves
	--   the cards alone. Under both, a card moved two ways at two speeds
	--   ("very janky"); under the glide alone, the glide moved the card's
	--   box, but its level's scale (carousel.css) is no part of the glide
	--   and snapped in at the end: the next card "moves into place then
	--   shrinks abruptly" (user, 2026-11-18).
	-- - A card's own entrance or exit (hand_motion).
	-- - A new shape (a lane comes or goes, the all-clear panel, a new pane
	--   size, or on the phone the lane on show): the lanes take their new
	--   columns and widths at once, and cards gliding from their old places
	--   would cross them (review of 0.170.0; the size since 0.170.1, so a
	--   resize, or the iPhone taking the pane, moves no card for 220 ms).
	--   The phone shows one lane (lanes.css): the lane a toggle brings in
	--   was `display: none`, so the transition faded its cards in as new
	--   nodes at full size and their level's scale snapped in at the end
	--   (user, 2026-11-23: "the before/after card headers do an abrupt
	--   shrink"). That layout follows the window (`@media`), which the
	--   plugin cannot see, so the phone is the Return key's guess from the
	--   pane's size (`ui.return_touch`, under 65 columns or 25 rows): a Mac
	--   split larger than that keeps both lanes and their glide (review of
	--   0.217.1).
	--   The renders of the next GLIDE_MS after the change draw without it
	--   too: a toggle's reveal renders again 25 ms later, before Tern has
	--   drawn the change, and that render's transition faded the cards in
	--   all the same (sandbox, 2026-11-23).
	-- - A step or a page joining the same conversation. Tern can animate
	--   every card by the height added above the inner scroll anchor.
	local lanes = U.div("ar-lanes n-" .. tostring(in_a + in_b), { a, b }, "lanes")
	local shape = a.p.class .. "|" .. b.p.class .. (if all_clear(ctx) then "|clear" else "")
		.. "|" .. tostring(ctx.ui.settings_cols) .. "x" .. tostring(ctx.ui.settings_rows)
		.. (if ctx.ui.return_touch == true then "|" .. ctx.ui.lane else "")
	local all = (ctx.ui :: any).history
	local pane = C.open_pane(ctx.ui)
	local text = if all ~= nil and pane ~= nil then all.cards[pane] else nil
	local box = if text ~= nil then text.box else nil
	local first = if text ~= nil then text.first else nil
	local upto = if text ~= nil then text.upto else nil
	local was = shapes[ctx.ui]
	local now = ctx.now_ms
	-- Moving the open card to another lane also gives it a new text box.
	-- That is a real move, not a step inside the card.
	local same = was ~= nil and was.pane == pane and was.path == ctx.open_path
	if was == nil or was.key ~= shape or (same
		and (was.box ~= box or was.first ~= first or was.upto ~= upto)) then
		shapes[ctx.ui] = { key = shape, at = now, pane = pane, path = ctx.open_path, box = box, first = first, upto = upto }
		return lanes
	end
	if not same then
		was.pane, was.path, was.box, was.first, was.upto = pane, ctx.open_path, box, first, upto
	end
	local settled = now == nil or was.at == nil or now < was.at or now - was.at >= GLIDE_MS
	if settled and (ctx.carousel == nil or ctx.carousel.roll == nil) and not hand_motion(ctx, list) then
		lanes.p.transition, lanes.p.transitionMs = "layout", GLIDE_MS
	end
	return lanes
end

return Lanes
