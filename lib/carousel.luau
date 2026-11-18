--!strict
-- The carousel (0.52.0; user, 2026-11-05, after the radar-trio prototype:
-- "i think F as default, and G as a toggle"). CSS in carousel.css, written by
-- tools/carousel-css.py.
--
-- In the agents view the open card fills its lane between the header of the
-- card before it and the header of the card after it, and every other card of
-- its lane shows its header alone, shrunk and faded by its distance from the
-- open card. Card classes (Card.member, from the distance v_lanes.luau gives):
--   cs cs-n<0..3> [cs-above | cs-below]   the signed distance, level capped at 3
--   cs-quiet                              the `quiet` setting: a card of another lane
--                                         while a card is open (header alone, n1 look)
-- A step of the open card to another card of the same stack (j/k, the
-- arrows, a tap; in the projects view another agent line of the same project
-- card) rolls the stack: for Carousel.MS every line whose level or side changed
-- gets `cs-from-<a|b|o><level> cs-roll-<a|b>` (where it was: a above, b below,
-- o the open card) and animates from there to its own place. The two roll
-- tags alternate, so two quick steps both play. Quick steps play faster: a
-- step within Carousel.QUICK_GAP of the one before goes up one speed
-- (`cs-q<1..>`, Carousel.SPEEDS), a slower one starts again at the first
-- (user, 2026-11-09: "what if the animation speed ramps up on successive
-- taps?"). A lane change (h/l), and a card that moves lanes, roll nothing.
--
-- The projects view gives the lines of the project card that holds the open
-- card the same classes (agent lines `a<pane>`, the last line `p1`).
--
-- State is per roster and transient: a reload rolls nothing.

local C = require("./contracts")
local Model = require("./model")

local Carousel = {}

-- The roll's animation (ms) by speed: carousel.css plays 220 ms, and
-- `cs-q1`, `cs-q2` the quicker ones (tools/carousel-css.py SPEEDS).
Carousel.SPEEDS = { 220, 150, 100 }
-- A step this soon (ms) after the one before goes up one speed.
Carousel.QUICK_GAP = 600
-- The roll's classes stay this much longer than its animation; the render
-- after it (roster.luau select_pane arms it) drops them.
local LINGER = 40
-- The longest a roll's classes stay (the first speed's).
Carousel.MS = Carousel.SPEEDS[1] + LINGER

export type Roll = C.CarouselRoll
export type View = C.CarouselView

export type State = {
	-- By line key (`a<pane>`, `p1`), the signed distance from the open card
	-- in its stack as last drawn (negative above it).
	seen: { [string]: number },
	roll: Roll?,
	flip: boolean,
	-- When the last roll started (tern.now() ms), and its speed.
	last: number?,
	speed: number,
}

function Carousel.new(): State
	return { seen = {}, roll = nil, flip = false, last = nil, speed = 0 }
end

function Carousel.level(d: number): number
	return math.min(math.abs(d), 3)
end

local function side(d: number): string
	return if d < 0 then "a" elseif d > 0 then "b" else "o"
end

-- Before each render: hands the render a fresh `seen` table, the roll while
-- it plays, and the open card's lane and place in the agents view.
function Carousel.decorate(state: State, ctx: C.ViewCtx, now: number)
	local seen: { [string]: number } = {}
	state.seen = seen
	local roll = state.roll
	if roll ~= nil and (now < roll.at or now - roll.at >= roll.ms) then
		state.roll, roll = nil, nil
	end
	local view: View = { seen = seen, roll = roll, quiet = false }
	ctx.carousel = view
	local ui = ctx.ui
	local list = ctx.visible or ctx.list
	if ui.view ~= "agents" or ui.open == nil or ui.open_in_projects == true or list == nil then
		return
	end
	for _, agent in list.agents do
		if agent.pane == ui.open then
			local lane: C.Lane = agent.lane
			for i, card in Model.lane(list, lane) do
				if card.pane == agent.pane then
					view.lane, view.at = lane, i
				end
			end
		end
	end
	view.quiet = view.lane ~= nil and ctx.settings.quiet == true
end

-- A line's classes, with a leading space, or "": `d` its signed distance from
-- the open card (nil: its stack has none), `quiet` a card of another lane under
-- the `quiet` setting. Records `d` in the view's `seen` under `key`.
function Carousel.classes(view: View?, key: string, d: number?, quiet: boolean?): string
	if d == nil then
		return if quiet then " cs-quiet" else ""
	end
	local lv = Carousel.level(d)
	local out = " cs cs-n" .. lv .. (if d < 0 then " cs-above" elseif d > 0 then " cs-below" else "")
	if view == nil then
		return out
	end
	view.seen[key] = d
	local roll = view.roll
	local was = if roll ~= nil then roll.prev[key] else nil
	local tag = if roll == nil then "" elseif roll.speed > 0 then roll.tag .. " cs-q" .. roll.speed else roll.tag
	-- The roll alone owns a step's motion (Tern 0.9.27: the lanes container
	-- drops its layout transition for a roll's renders, v_lanes.luau), so a
	-- card never animates two ways at two speeds at once. A lane-change
	-- render carries no roll and keeps the transition.
	if roll ~= nil and was ~= nil and view.lane ~= nil and was ~= d then
		-- The agents view's lane travels (carousel.css): every card that
		-- moved starts where it was, by `slots` places from its own.
		out ..= " cs-from-" .. side(was) .. Carousel.level(was) .. " cs-j" .. (Carousel.slots(was, d) + Carousel.MAX_SLOTS) .. " " .. tag
	elseif roll ~= nil and was ~= nil and (Carousel.level(was) ~= lv or side(was) ~= side(d)) then
		out ..= " cs-from-" .. side(was) .. Carousel.level(was) .. " " .. tag
	end
	return out
end

-- The most places a card travels in one step (a further jump travels this far).
Carousel.MAX_SLOTS = 8

-- How many header slots below its own place a card starts when its signed
-- distance from the open card goes from `was` to `d` (negative: above it).
-- Cards that stay on one side start where they were. A card that was the open
-- one, or crosses it, starts behind the open card at the edge nearest its own
-- place, so it comes out from under it; the card that becomes the open one
-- comes from where it was above, and from one slot below when it was below
-- (the room of the old open card's body is gone at once, so a longer rise
-- would show the lane's well).
function Carousel.slots(was: number, d: number): number
	local j: number
	if was * d > 0 then
		j = was - d
	elseif d == 0 then
		j = if was < 0 then was else 1
	else
		j = -d
	end
	return math.clamp(j, -Carousel.MAX_SLOTS, Carousel.MAX_SLOTS)
end

-- The class of the lane's `2 of 6` (and the phone tab's `2/6`) while a step
-- plays in that lane, with a leading space, or "": the number ticks in from
-- the side the open card came from (carousel.css).
function Carousel.tick(ctx: C.ViewCtx, lane: string): string
	local view = ctx.carousel
	local open = ctx.ui.open
	if view == nil or view.lane ~= lane or view.roll == nil or open == nil then
		return ""
	end
	local was = view.roll.prev["a" .. open]
	if was == nil or was == 0 then
		return ""
	end
	return " cs-tk-" .. (if was > 0 then "n" else "p") .. "-" .. string.sub(view.roll.tag, -1)
end

-- Called before the open card changes from `from` to `to` (panes). Starts a
-- roll when both were drawn in the open card's stack, `from` as its open card,
-- and returns whether it did (the caller renders again after the roll's `ms`).
function Carousel.step(state: State, from: number?, to: number, now: number): boolean
	if from == nil or from == to or state.seen["a" .. from] ~= 0 or state.seen["a" .. to] == nil then
		return false
	end
	local last = state.last
	state.speed = if last ~= nil and now >= last and now - last <= Carousel.QUICK_GAP
		then math.min(state.speed + 1, #Carousel.SPEEDS - 1)
		else 0
	state.last = now
	state.flip = not state.flip
	state.roll = {
		at = now,
		tag = if state.flip then "cs-roll-a" else "cs-roll-b",
		prev = table.clone(state.seen),
		speed = state.speed,
		ms = Carousel.SPEEDS[state.speed + 1] + LINGER,
	}
	return true
end

-- The panes above the open card in its lane, joined, by `orders` (lane ->
-- panes in display order), or nil when no lane holds it. roster.luau's adopt
-- compares it before and after a list and places the open card again when it
-- changed: Tern keeps a scrolled lane anchored while cards above come and go,
-- but not one at its top (sandbox, 2026-11-05: a card that came above pushed
-- the open card from 67 to 201 px below the lane's top).
function Carousel.above(open: number?, orders: { [string]: { number } }): string?
	if open == nil then
		return nil
	end
	for _, order in orders do
		local at = table.find(order, open)
		if at ~= nil then
			return table.concat(order, ",", 1, at - 1)
		end
	end
	return nil
end

-- The alignment of a reveal: in the agents view the open card's own reveal is
-- always "start", so no "nearest" one (a list update, a view switch, the
-- search) leaves it anywhere but under the header of the card before it.
function Carousel.align(ui: C.Ui, list: C.List?, path: string, align: string): string
	if align == "start" or ui.view ~= "agents" or ui.open == nil or ui.open_in_projects == true or list == nil then
		return align
	end
	for _, agent in list.agents do
		if agent.pane == ui.open then
			return if path == C.path_card(agent.lane, agent.pane) then "start" else align
		end
	end
	return align
end

-- The root's class, with a leading space, or "": `is-cs-quiet` while the
-- `quiet` setting fades the other lanes (their notices too).
function Carousel.root_class(ctx: C.ViewCtx): string
	local view = ctx.carousel
	return if view ~= nil and view.quiet then " is-cs-quiet" else ""
end

-- The open card's place in `lane` (1 = first; the lane header says `2 of 6`,
-- the phone's tab `2/6`), or nil when `lane` does not hold it.
function Carousel.place(ctx: C.ViewCtx, lane: C.Lane): number?
	local view = ctx.carousel
	if view == nil or view.lane ~= lane then
		return nil
	end
	return view.at
end

return Carousel
