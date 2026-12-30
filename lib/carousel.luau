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

type Reveal = { path: string, align: string }
type Placement = { view: C.View, lane: C.Lane, pane: number?, reveal: Reveal, pending: boolean }

export type State = {
	-- The record itself identifies this selection, even on a return to the same pane.
	placement: Placement?,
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
	local view: View = { seen = seen, roll = roll }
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
end

-- A line's classes, with a leading space, or "": `d` its signed distance from
-- the open card (nil: its stack has none). Records `d` in `seen` under `key`.
function Carousel.classes(view: View?, key: string, d: number?): string
	if d == nil then
		return ""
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

-- The class of the lane's `2 of 6` while a step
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

-- Only automatic placements replace one another. A recovery (resize, list
-- change) waits in the frame queue; a selection travels with its first draw.
function Carousel.cancel(state: State, reveals: { Reveal })
	local place = state.placement
	if place == nil then return end
	local at = table.find(reveals, place.reveal)
	if at ~= nil then table.remove(reveals, at) end
	state.placement = nil
end

function Carousel.request(state: State, ui: C.Ui, reveals: { Reveal }, reveal: Reveal, pending: boolean)
	Carousel.cancel(state, reveals)
	state.placement = { view = ui.view, lane = ui.lane, pane = ui.open, reveal = reveal, pending = pending }
end

-- The last operation of a successful view. Tern's worker puts the tree diff
-- in its output before draining cx:frame, even for a view called by a queued
-- render (the frame waits for the next round of the same flush).
function Carousel.drawn(state: State, ctx: C.ViewCtx, cx: BlockCx, frame: { reveals: { Reveal }, focus: string?, restore: (() -> ())? })
	local place = state.placement
	if place == nil then return end
	local ui = ctx.ui
	if ui.view ~= place.view or ui.open ~= place.pane or ui.lane ~= place.lane then
		Carousel.cancel(state, frame.reveals)
		return
	end
	local view, pane = ctx.carousel, place.pane
	if not place.pending or pane == nil or view == nil or view.lane ~= place.lane or view.seen["a" .. pane] ~= 0 then return end
	cx:frame({ { "reveal", place.reveal.path, "start" } })
	place.pending = false
	-- A field, deck or other explicit reveal must still go last.
	if frame.focus ~= nil or frame.restore ~= nil or #frame.reveals > 0 then state.placement = nil end
end

-- The lane is a CSS scroller, not a reporting scroll node. A second
-- reveal can undo a drag. Keep the old correction only for opens without
-- a roll and the final two slots of a long lane.
function Carousel.correct(order: { number }, pane: number, roll: Roll?): boolean
	return roll == nil or (#order >= 8 and (order[#order] == pane or order[#order - 1] == pane))
end

-- A parked row can sit among taller headers. In Idle a snoozed agent
-- keeps a header rather than the usual one-line row.
local function special_rows(list: C.List?, lane: string): { [number]: string }?
	local rows: { [number]: string }? = nil
	if list ~= nil then
		for _, agent in list.agents do
			if agent.lane == lane and (agent.state == "parked" or agent.snoozed) then
				rows = rows or {}
				rows[agent.pane] = if agent.state == "parked" then "parked" else "snoozed"
			end
		end
	end
	return rows
end

-- CloseUndo.order already leaves out held closes. A folded pane can
-- still be listed until the window reports its move, but takes no slot.
local function next_slot(order: { number }, i: number, folded: { [number]: any }?): number
	if folded ~= nil then
		while i <= #order and folded[order[i]] ~= nil do i += 1 end
	end
	return i
end

-- Tern anchors a scrolled lane, but not one at its top. Re-place the
-- open card on a change above it or to its last edge, not when the same
-- headers trade equal slots. Only a permutation needs a membership set.
function Carousel.shifted(open: number, prev: { [string]: { number } }, orders: { [string]: { number } },
	before: C.List?, after: C.List?, folded: { [number]: any }?, leaving: { [number]: any }?): boolean
	for lane, order in orders do
		local at = table.find(order, open)
		if at == nil then continue end
		local old = prev[lane]
		local was_at = if old then table.find(old, open) else nil
		if old == nil or was_at == nil then return true end
		if (next_slot(old, was_at + 1, folded) > #old) ~= (next_slot(order, at + 1, leaving) > #order) then return true end
		local was, now = special_rows(before, lane), special_rows(after, lane)
		local members: { [number]: boolean }? = nil
		local i, j = 1, 1
		while true do
			i, j = next_slot(old, i, folded), next_slot(order, j, leaving)
			if i > was_at or j > at then return (i > was_at) ~= (j > at) end
			local a, b = old[i], order[j]
			if (if was then was[a] else nil) ~= (if now then now[b] else nil) then return true end
			if a == open or b == open then return a ~= b end
			if a ~= b then
				local held = members
				if held == nil then
					held = {}
					for k = i, was_at - 1 do
						if folded == nil or folded[old[k]] == nil then held[old[k]] = true end
					end
					members = held
				end
				if not held[b] then return true end
			end
			i += 1
			j += 1
		end
	end
	return false
end

-- Whether a card folded at the last render (`folded`, by pane) shows again
-- above the open card without a new list.
function Carousel.returned(open: number?, orders: { [string]: { number } }, folded: { [number]: any }?, now: { [number]: any }?): boolean
	if open == nil or folded == nil then
		return false
	end
	for _, order in orders do
		local at = table.find(order, open)
		for i = 1, (at or 1) - 1 do
			if folded[order[i]] ~= nil and (now == nil or now[order[i]] == nil) then
				return true
			end
		end
	end
	return false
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
