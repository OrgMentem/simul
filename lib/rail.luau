--!strict
-- The rail (0.73.0; user, 2026-11-07, of the carousel prototype's design C:
-- "i like rail"): in the agents view the lane that holds the open card has one
-- pip per card in its gutter, in lane order, so you see where the open card
-- sits and what waits around it, and any card is one tap away. CSS in
-- rail.css.
--
-- One pip per card of the lane (Model.lane: a crew is one card, its root; the
-- members it hides have no pip of their own, and the pointer rows at the
-- lane's foot (Crew.rows) point to a card of another lane, which has its pip
-- in that lane's rail), so a pip always matches a card the user can see and
-- select. A pip's tone and glyph come from its card's reason (lib/palette.luau):
-- a crew card's from the member its header shows: the picked member while it is
-- open, else the member that needs you first (the crew's root already holds that
-- member's reason), else the root's own. A card you have not seen since it began
-- to wait (the needs-you lane's `seen` flag) is drawn at full strength, the
-- others dimmed.
--
-- The rail is laid out as the lane is: the cards above the open one are
-- squeezed into one slot (the header above it is the only one the carousel
-- shows), the open pip fills the rest, the cards below share the slot after
-- it (rail.css), so each pip lines up with its card.

local C = require("./contracts")
local Carousel = require("./carousel")
local Model = require("./model")
local Palette = require("./palette")
local U = require("./ui")
local Crew = require("./v_crew")

local Rail = {}

export type Pip = {
	pane: number,
	open: boolean,
	tone: string,
	glyph: string,
	-- Not seen since it began to wait: drawn at full strength.
	unseen: boolean,
	title: string,
}

-- The agent whose reason a lane card shows (the card itself, or for a crew
-- the member its header shows, see above).
function Rail.subject(ctx: C.ViewCtx, list: C.List, agent: C.Agent): C.Agent
	local crew = Crew.find(list, agent.pane)
	if crew == nil then
		return agent
	end
	local pane = if ctx.ui.open == agent.pane then Crew.picked(ctx.ui, crew) else crew.needs[1] or agent.pane
	return Crew.agent(list, pane) or agent
end

-- The pips of `lane`, in lane order; nil unless the agents view has an open
-- card in that lane and the lane holds at least two cards.
function Rail.pips(ctx: C.ViewCtx, list: C.List, lane: C.Lane): { Pip }?
	if ctx.ui.view ~= "agents" or Carousel.place(ctx, lane) == nil then
		return nil
	end
	local agents = Model.lane(list, lane)
	if #agents < 2 then
		return nil
	end
	local out: { Pip } = {}
	for _, agent in agents do
		local subject = Rail.subject(ctx, list, agent)
		local mark = Palette.mark(ctx.settings.palette, subject.reason)
		local unseen = lane == "needs" and not subject.seen
		local label = Model.reason_label(subject)
		table.insert(out, {
			pane = agent.pane,
			open = agent.pane == ctx.ui.open,
			tone = mark.tone,
			glyph = mark.glyph,
			unseen = unseen,
			title = agent.title .. (if label ~= nil then " · " .. label else "") .. (if unseen then " · not seen" else ""),
		})
	end
	return out
end

local function pip_node(pip: Pip, glyphs: boolean): any
	local class = "ar-rail-pip is-t-" .. pip.tone .. (if pip.open then " is-open" else "") .. (if pip.unseen then " is-unseen" else "")
	return U.el("button", {
		key = "s" .. pip.pane,
		class = class,
		title = pip.title,
		actions = if pip.open then nil else { click = "head=" .. pip.pane },
	}, { if glyphs then U.text("ar-rail-gl", pip.glyph, "gl") else U.div("ar-rail-bar", nil, "bar") })
end

-- The rail node of `lane` (key `rail`), or nil when it has none. Signal draws
-- each card's glyph; the other palettes draw a bar.
function Rail.node(ctx: C.ViewCtx, list: C.List, lane: C.Lane): any?
	local pips = Rail.pips(ctx, list, lane)
	if pips == nil then
		return nil
	end
	local glyphs = Palette.read(ctx.settings.palette) == "signal"
	local above: { any } = {}
	local below: { any } = {}
	local open: any? = nil
	for _, pip in pips do
		local node = pip_node(pip, glyphs)
		if pip.open then
			open = node
		elseif open == nil then
			table.insert(above, node)
		else
			table.insert(below, node)
		end
	end
	if open == nil then
		return nil
	end
	local kids: { any } = {}
	if #above > 0 then
		table.insert(kids, U.div("ar-rail-g is-above", above, "above"))
	end
	table.insert(kids, open)
	if #below > 0 then
		table.insert(kids, U.div("ar-rail-g is-below", below, "below"))
	end
	return U.div("ar-rail is-" .. lane .. (if glyphs then " is-glyphs" else ""), kids, "rail")
end

return Rail
