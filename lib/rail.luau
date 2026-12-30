--!strict
-- The rail (0.73.0; user, 2026-11-07, of the carousel prototype's design C:
-- "i like rail"): in the agents view the lane that holds the open card has one
-- pip per card in its gutter, in lane order, so you see where the open card
-- sits and what waits around it, and any card is one tap away. CSS in
-- rail.css.
--
-- One pip per card of the lane (Model.lane: a crew is one card, its root; the
-- members it hides have no pip of their own: the crew card's lamps show them),
-- so a pip always matches a card the user can see and
-- select. A pip's tone comes from its card's reason (lib/palette.luau):
-- a crew card's from the member its header shows: the picked member while it is
-- open, else the member that needs you first (the crew's root already holds that
-- member's reason), else the root's own. A card you have not seen since it began
-- to wait (the needs-you lane's `seen` flag: you read it in Simul, acted on it,
-- or focused its pane; lib/read.luau) is drawn at full strength, the others
-- dimmed. A card this roster just marked read (ctx.read_pending) dims at once,
-- before the window's list says so. Warm caches sit in a sleeve
-- (lib/rail_tiers.luau, 0.392.0).
--
-- The rail is the prototype's design C: each card has an equal slot
-- (rail.css) with a slim bar, so the slots make a segmented line, centred in
-- the gutter; the open card's bar is wider and at full strength in its own
-- kind colour (0.159.2; it was the accent colour until then). A pip
-- does not line up with its card: the carousel shows only the headers next to
-- the open card, so most cards have no place on screen to line up with.
-- (0.73.0 lined them up and stretched the open pip over the open card's
-- height, a tall tinted block; user, 2026-11-09: "what is this ugly big
-- recrangle?")

local C = require("./contracts")
local Arrival = require("./arrival")
local Carousel = require("./carousel")
local Model = require("./model")
local Palette = require("./palette")
local RailTiers = require("./rail_tiers")
local U = require("./ui")
local Crew = require("./v_crew")

local Rail = {}

export type Pip = {
	pane: number,
	open: boolean,
	tone: string,
	-- Not seen since it began to wait: drawn at full strength.
	unseen: boolean,
	title: string,
	-- Its card's cache is still warm (lib/rail_tiers.luau).
	warm: boolean,
}

-- The agent whose reason a lane card shows (the card itself, or for a crew
-- the member its header shows, see above).
function Rail.subject(ctx: C.ViewCtx, list: C.List, agent: C.Agent): C.Agent
	local crew = Crew.find(list, agent.pane)
	if crew ~= nil then crew = Crew.shown(ctx.ui, crew) end
	if crew == nil then
		return agent
	end
	return Crew.agent(list, Crew.picked(ctx.ui, crew)) or agent
end

-- The agent whose cache a lane card's line shows: for a crew the member that
-- needs you first (v_crew.luau's card line, whichever member is picked),
-- else the card itself. The warm sleeve follows that line, so picking a
-- member never moves the crew's pip in or out of it.
local function cache_face(ctx: C.ViewCtx, list: C.List, agent: C.Agent): C.Agent
	local crew = Crew.find(list, agent.pane)
	if crew ~= nil then crew = Crew.shown(ctx.ui, crew) end
	local pane = if crew ~= nil then crew.needs[1] else nil
	return if pane ~= nil then Crew.agent(list, pane) or agent else agent
end

-- Whether `agent`'s cache deadline is still ahead: a warm cache line. Not
-- Model.idle_tier, which also counts a snoozed card with no cache left.
local function warm_cache(agent: C.Agent, now: number): boolean
	local deadline = if agent.cache ~= nil then agent.cache.deadline else nil
	return deadline ~= nil and deadline > now
end

-- The pips of `lane`, in lane order; nil unless the agents view has an open
-- card in that lane and the lane holds at least two cards.
function Rail.pips(ctx: C.ViewCtx, list: C.List, lane: C.Lane): { Pip }?
	if ctx.ui.view ~= "agents" or Carousel.place(ctx, lane) == nil then
		return nil
	end
	-- A card on its way out (Model.settled) has no pip: the rail drops it as
	-- the card folds, not when the next list moves it on (user, 2026-11-12:
	-- "the rail pills don't update immediately"). The open card keeps its pip
	-- while it folds, or the rail, which shows only with an open pip, would
	-- blink out meanwhile.
	local agents = Model.settled(ctx, list, lane)
	if #agents < 2 then
		return nil
	end
	local out: { Pip } = {}
	local sent: { [number]: number }? = (ctx :: any).read_pending
	for _, agent in agents do
		local subject = Rail.subject(ctx, list, agent)
		local mark = Palette.mark(ctx.settings.palette, subject.reason)
		local unseen = lane == "needs" and not subject.seen and not (sent ~= nil and sent[subject.pane] == subject.since)
		local label = Model.reason_label(subject)
		table.insert(out, {
			pane = agent.pane,
			open = agent.pane == ctx.ui.open,
			tone = mark.tone,
			unseen = unseen,
			-- Only needs you ranks by cache; working sorts by time and its
			-- caches stay warm while it works (lib/rail_tiers.luau).
			warm = lane == "needs" and warm_cache(cache_face(ctx, list, agent), ctx.now),
			title = agent.title .. (if label ~= nil then " · " .. string.lower(label) else "") .. (if unseen then " · not seen" else ""),
		})
	end
	return out
end

local function pip_node(ctx: C.ViewCtx, pip: Pip, tiers: string): any
	local class = "ar-rail-pip is-t-" .. pip.tone .. (if pip.open then " is-open" else "") .. (if pip.unseen then " is-unseen" else "") .. tiers
	-- A card that just came into the queue (lib/arrival.luau): its bar grows
	-- and rings go out of it, in a wrapper the bar's own size, so they stay
	-- centred on the bar in every layout.
	local fx_class, rings = Arrival.pip_fx(ctx, pip.pane)
	local bar = U.div("ar-rail-bar" .. fx_class, nil, "bar")
	local inner = bar
	if #rings > 0 then
		local kids = { bar }
		for _, node in rings do
			table.insert(kids, node)
		end
		inner = U.div("ar-ld-pin", kids, "pin")
	end
	return U.el("button", {
		key = "s" .. pip.pane,
		class = if pip.open then class else class .. " ar-press",
		title = pip.title,
		attrs = { ["aria-label"] = pip.title, ["aria-pressed"] = tostring(pip.open) },
		actions = if pip.open then nil else { click = "head=" .. pip.pane },
	}, RailTiers.kids(pip.warm, inner))
end

-- The rail node of `lane` (key `rail`), or nil when it has none. Every
-- palette draws a bar per card, so the pips make the prototype's slim
-- segmented line (user, 2026-11-09: "it was a slim segmented line style";
-- 0.73.1 drew signal's glyphs, a column of dots on a lane of idle cards). The
-- glyphs stay on the card's pill and the projects view.
function Rail.node(ctx: C.ViewCtx, list: C.List, lane: C.Lane): any?
	local pips = Rail.pips(ctx, list, lane)
	if pips == nil then
		return nil
	end
	local kids: { any } = {}
	local open = false
	local warms: { boolean } = {}
	for i, pip in pips do
		warms[i] = pip.warm
	end
	for i, pip in pips do
		table.insert(kids, pip_node(ctx, pip, RailTiers.classes(warms, i)))
		open = open or pip.open
	end
	if not open then
		return nil
	end
	return U.div("ar-rail is-" .. lane, kids, "rail")
end

return Rail
