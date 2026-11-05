--!strict
-- Transient, per-roster motion. A reload starts empty; saved UI never holds a ghost.
local C = require("./contracts")
local Glide = {}
Glide.LEAVE_MS = 320
local ENTER_MS = 1240 -- 140 ms delay + 1100 ms animation
local HANDOFF_MS = 500
local KEEP_MS = 2800 -- suppress the ordinary needs-you arrival for this move

type Move = {
	pane: number, from: C.Lane, to: C.Lane, at: number,
	index: number, order: { number }, node: any,
	handed: number?, up: boolean?, cancelled: boolean?,
	followed: boolean?, -- the selection went with the card (it was its lane's last)
}
export type State = {
	seen: { pane: number?, node: any? },
	move: Move?,
}

function Glide.new(): State
	return { seen = {} }
end

local function find(list: C.List?, pane: number?): C.Agent?
	if list ~= nil and pane ~= nil then
		for _, agent in list.agents do
			if agent.pane == pane then return agent end
		end
	end
	return nil
end

-- Called before selection repair. Only the card actually drawn open can leave.
function Glide.note(state: State, before: C.List?, after: C.List, order: { [string]: { number } }, ui: C.Ui, leaving: { [number]: number }, now: number): boolean
	local pane = ui.open
	if before == nil or pane == nil or ui.view ~= "agents" or ui.open_in_projects or leaving[pane] ~= nil then
		return false
	end
	local old, new = find(before, pane), find(after, pane)
	if old == nil or new == nil or old.lane == new.lane or state.seen.pane ~= pane or state.seen.node == nil then
		return false
	end
	local lane_order = order[old.lane] or {}
	local index = table.find(lane_order, pane)
	if index == nil then return false end
	state.move = {
		pane = pane, from = old.lane, to = new.lane, at = now,
		index = index, order = table.clone(lane_order), node = state.seen.node,
	}
	return true
end

-- Selection remains in the old lane while it has cards: its next card waits
-- for the outgoing one. The card that was its lane's last takes the selection
-- along (roster.luau repair) and opens in its new lane at once.
function Glide.apply(state: State, ui: C.Ui): string?
	local move = state.move
	if move == nil then return nil end
	move.handed = ui.open
	move.followed = ui.open == move.pane
	local index = if ui.open ~= nil then table.find(move.order, ui.open) else nil
	move.up = index ~= nil and index > move.index
	return C.path_card(move.to, move.pane)
end

local WIDE: { [string]: number } = { needs = 1, working = 2, idle = 3, fleet = 4 }
local COL: { [string]: number } = { needs = 1, working = 1, idle = 2, fleet = 2 }
local ROW: { [string]: number } = { needs = 0, working = 1, idle = 0, fleet = 1 }
local function direction(x: number, y: number): string
	if x < 0 then return "left" elseif x > 0 then return "right" end
	return if y < 0 then "up" else "down"
end
local function dirs(move: Move, stacked: boolean): string
	local from = if stacked and move.from == "fleet" then 3 else WIDE[move.from]
	local to = if stacked and move.to == "fleet" then 3 else WIDE[move.to]
	local y = (if stacked and move.to == "fleet" then 1 else 0) - (if stacked and move.from == "fleet" then 1 else 0)
	return "glide-wide-" .. direction(to - from, y)
		.. " glide-narrow-" .. direction(COL[move.to] - COL[move.from], ROW[move.to] - ROW[move.from])
		.. " glide-flat-" .. direction(WIDE[move.to] - WIDE[move.from], 0)
		.. " glide-from-" .. move.from .. " glide-to-" .. move.to
end

function Glide.decorate(state: State, ctx: C.ViewCtx, now: number)
	-- Card.member records the exact drawn node, including Markdown and replies.
	state.seen.pane, state.seen.node = nil, nil
	if ctx.ui.view == "agents" then ctx.glide_capture = state.seen end
	local move = state.move
	if move == nil then return end
	local current = find(ctx.visible or ctx.list, move.pane)
	local age = now - move.at
	if age < 0 or age >= KEEP_MS or current == nil or current.lane ~= move.to then
		state.move = nil
		return
	end
	if ctx.arrived ~= nil then ctx.arrived[move.pane] = nil end
	-- A user selection, filter or view change must never reopen an old card.
	if ctx.ui.view ~= "agents" or ctx.ui.open ~= move.handed or ctx.ui.open_in_projects then
		move.cancelled = true
	end
	if move.cancelled then return end
	local classes = dirs(move, ctx.settings.stack == true)
	if age < Glide.LEAVE_MS then
		local node = table.clone(move.node)
		node.p = table.clone(move.node.p)
		-- A successor can move again before its own entrance ends, and the
		-- card may leave in the middle of a carousel roll: neither replays.
		local class = string.gsub(node.p.class, "is%-glide%-%S+", "")
		class = string.gsub(class, "glide%-%S+", "")
		class = string.gsub(class, "cs%-from%-%S+", "")
		class = string.gsub(class, "cs%-roll%-%S+", "")
		node.p.class = class .. " is-glide-ghost " .. classes
		ctx.glide_ghost = { lane = move.from, index = move.index, node = node, pane = move.pane }
		if not move.followed then ctx.glide_hold = move.handed end
	elseif move.handed ~= nil and not move.followed and age < Glide.LEAVE_MS + HANDOFF_MS then
		ctx.glide_handed = { pane = move.handed, class = if move.up then "glide-up" else "glide-down" }
	end
	if age < ENTER_MS then ctx.glide_came = { pane = move.pane, class = classes } end
	if age >= Glide.LEAVE_MS and age < Glide.LEAVE_MS + 700 then ctx.glide_caught = move.to end
end

return Glide
