--!strict
-- A dismissal belongs to the need on the card, not just its pane. Keep the
-- check after the window answers: a newer need can arrive before the move.
local C = require("./contracts")
local CloseUndo = require("./close_undo")
local Model = require("./model")
local Reply = require("./reply")
local Search = require("./search")
local simul = require("./simul")

local Fold = {}

-- Choose before folding: a dismissal with a successor can go at once.
function Fold.target(roster: any, agent: C.Agent, nearest: ({ number }, number, { number }) -> number?): number?
	local ui, order = roster.ui, roster.order[agent.lane]
	if ui.open ~= agent.pane or ui.view ~= "agents" or ui.open_in_projects == true or order == nil then return nil end
	local rest: { number } = {}
	for _, pane in order do
		if pane ~= agent.pane and roster.leaving_at[pane] == nil then table.insert(rest, pane) end
	end
	return nearest(order, agent.pane, rest)
end

-- Only the successor rolls. A header left in the lane takes a slot until
-- the roll ends, then jumps out from under the new open card.
function Fold.hide(ctx: C.ViewCtx, pane: number)
	local held = ctx.held or {}
	held[pane] = { title = "", gen = 0 }
	ctx.held = held
end

function Fold.guard(agent: C.Agent): (C.Agent?) -> boolean
	local session, omp, file = agent.session, agent.omp_session, agent.exact_session or agent.session_file
	local cwd, window, turn, crew = agent.cwd, agent.window, agent.turn_started, agent.crew
	local request = Model.mid_turn(agent)
	local at = if request ~= nil then request.at else nil
	-- Use the window's rule for a new wait. Another wait behind the one
	-- still on the card does not replace it.
	local spell: simul.Spell = {
		state = agent.state, at = agent.since, seen = os.time(), dismissed = true,
		dismissed_waits = agent.waits, dismissed_waits_at = agent.waits_at,
	}
	return function(current: C.Agent?): boolean
		if current == nil or current.lane ~= "needs" or current.crew ~= crew
			or current.session ~= session or current.omp_session ~= omp or (current.exact_session or current.session_file) ~= file
			or current.cwd ~= cwd or current.window ~= window or current.turn_started ~= turn
			or current.state ~= spell.state or current.since ~= spell.at or simul.waits_on(spell, current.waits, current.waits_at) then
			return false
		end
		local now = Model.mid_turn(current)
		return (if now ~= nil then now.at else nil) == at
	end
end

-- Ending a close leaves an earlier dismissal's timer alone.
function Fold.clear(roster: any, pane: number)
	local out = roster.folds[pane]
	if out ~= nil and roster.dismissing[pane] == out then roster.dismissing[pane] = nil end
	roster.folds[pane] = nil
	roster.leaving_at[pane], roster.leaving_from[pane] = nil, nil
end

-- Reopen a failed card only if the handoff still owns the selection.
-- A new pick, typing, Find, a sheet or a pending close takes precedence.
function Fold.restore(roster: any, out: { pane: number, hand_to: number?, picks: number, last: boolean }, failed: boolean, select_pane: any)
	if roster.folds[out.pane] ~= out then return end
	local ui = roster.ui
	Fold.clear(roster, out.pane)
	local here = if ui.open ~= nil then ui.drafts[tostring(ui.open)] else nil
	local owns = out.hand_to ~= nil or (out.last and ui.lane == "needs")
	if failed and owns and ui.open == out.hand_to and roster.picks == out.picks and ui.view == "agents" and ui.page == nil and ui.sheet == nil
		and ui.editing == nil and (here == nil or Reply.typed(here) == "") and not Search.active(ui)
		and not CloseUndo.held(roster, out.pane)
	then
		select_pane(roster, out.pane, "start")
	end
end

return Fold
