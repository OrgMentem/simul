--!strict
-- Closing with an undo instead of a confirmation (0.97.0; user, 2026-11-12:
-- "prototype a version that closes without a confirmation prompt, but instead
-- shows an undo toast/banner momentarily"; of the prototype's designs: "I
-- prefer B"; "6s").
--
-- The close × (and `x`, and the menu's close) in needs you, working and idle
-- opens no sheet: the card leaves its lane at once (lib/v_lanes.luau leaves
-- ctx.held out), the next card opens, as after the sheet's confirm (0.94.2),
-- and Undo waits in the one row (lib/v_row.luau, from ctx.undo; 0.161.0,
-- user, 2026-11-18, of the undo-nav prototype: the undo line in the card's
-- place "blocks the user from tapping in that direction (prev/next)").
-- The close itself waits: nothing goes to the window until the undo time ends.
-- An undo (the row's Undo, `u`, or ⌘Z) sends nothing; the card comes back
-- and opens again. A working agent keeps the close sheet: its close ends a
-- turn in progress ("maybe only the working lane should have a confirmation
-- prompt"). So does a crew's lead: its close breaks the crew up and leaves
-- its workers loose. A crew's worker, a line of the projects view and a
-- closed window's row (a background agent) close with an undo as any card
-- does (user, 2026-12-10: "A, and yes include projects view and background
-- rows"): the crew card drops the worker's tab and lamp (lib/v_crew.luau
-- Crew.shown, Crew.picked skip ui.close_held), the projects view its line
-- (lib/v_projects.luau), the lanes the row (lib/v_top.luau Top.background).
--
-- Several closes share one clock (the user: "i can close 5 agents in quick
-- succession, and likewise undo in quick succession?"): each close and each
-- undo starts it again, so nothing goes while you keep closing or undoing;
-- when it runs out every held close goes, oldest first. `u` takes the newest
-- back, one press each. A clock per close (the prototype's first round) sent
-- the first of five while the undos were on their way.
--
-- A roster that reloads during the undo time drops its held closes: the
-- agents stay open, the safe side.

local Route = require("./route")

local CloseUndo = {}

CloseUndo.MS = 6000

type Held = { sheet: any, title: string, gen: number }
-- `hooks`: the last caller's (a hold's), for `claim`, which roster.luau's
-- select_pane calls before its hooks exist in the file.
export type State = { held: { [number]: Held }, order: { number }, gen: number, hooks: any? }

-- What a held close needs from its caller (roster.luau is at Luau's local
-- limit, so it comes in as arguments): `api` is `tern` (a test's fake: now
-- and timer), `confirm(roster, held, hold)` the roster's sheet_confirm,
-- `refresh(roster)` its refilter (the lanes' keyboard order again).
export type Hooks = { api: any, confirm: (any, any?, boolean?) -> (), refresh: (any) -> () }

local function state_of(roster: any): State
	local s = roster.close_undo
	if s == nil then
		s = { held = {}, order = {}, gen = 0 }
		roster.close_undo = s
	end
	return s
end

-- `ui.close_held`: the held panes, for what reads ui alone (Crew.picked, the
-- crew card's tabs, the projects view's layer memo); nil with none.
local function mirror(roster: any, s: State)
	local set: { [number]: boolean }? = nil
	for pane in s.held do
		set = set or {}
		(set :: any)[pane] = true
	end
	roster.ui.close_held = set
end

local function forget(roster: any, s: State, pane: number)
	s.held[pane] = nil
	local at = table.find(s.order, pane)
	if at ~= nil then
		table.remove(s.order, at)
	end
	mirror(roster, s)
end

local function render(roster: any)
	pcall(function()
		roster.cx:render()
	end)
end

-- The clock ran out with no newer close or undo: every held close goes, as
-- the sheet's confirm sends it. The cards go back into the lanes' keyboard
-- order (hooks.refresh): a sent one folds until the list drops it, as a
-- confirmed close always did, and one the window refused shows again.
local function commit_all(roster: any, hooks: Hooks, gen: number)
	local s = state_of(roster)
	if gen ~= s.gen then
		return
	end
	for _, pane in table.clone(s.order) do
		local h = s.held[pane]
		forget(roster, s, pane)
		if h ~= nil then
			pcall(hooks.confirm, roster, h.sheet, nil)
		end
	end
	pcall(hooks.refresh, roster)
	render(roster)
end

-- Starts the shared clock again; each held card stays out of its lane until it ends
-- (its leaving mark, roster.luau `recent`, is stamped to the clock's end).
local function restart(roster: any, hooks: Hooks)
	local s = state_of(roster)
	if #s.order == 0 then
		return
	end
	local now = hooks.api.now() :: number
	s.gen += 1
	local gen = s.gen
	for _, pane in s.order do
		local h = s.held[pane]
		if h ~= nil then
			h.gen = gen
		end
		if roster.leaving_at[pane] ~= nil then
			roster.leaving_at[pane] = now + CloseUndo.MS
		end
	end
	hooks.api.timer(CloseUndo.MS, function()
		commit_all(roster, hooks, gen)
	end)
end

-- roster.luau perform, after open_confirm or open_background made the close
-- sheet for `pane`: true when the close is held (the sheet is gone, and the
-- card out of its lane and of the lane's keyboard order: hooks.refresh);
-- false leaves the sheet up (a working agent, a crew's lead, another view).
function CloseUndo.hold(roster: any, sheet: any, pane: number, hooks: Hooks): boolean
	local extra = Route.extra(sheet)
	local view = roster.ui.view
	if view ~= "agents" and view ~= "projects" then
		return false
	end
	local row = extra.background
	if row ~= nil then
		if row.working then
			return false
		end
	else
		for _, agent in (if roster.list ~= nil then roster.list.agents else {}) do
			-- A crew's lead stands in its crew's lane: its own is `own_lane`.
			if agent.pane == pane and ((agent.own_lane or agent.lane) == "working" or agent.crew == agent.pane) then
				return false
			end
		end
	end
	hooks.confirm(roster, nil, true)
	local s = state_of(roster)
	s.hooks = hooks
	forget(roster, s, pane)
	s.held[pane] = { sheet = sheet, title = extra.title or "the agent", gen = 0 }
	table.insert(s.order, pane)
	mirror(roster, s)
	restart(roster, hooks)
	hooks.refresh(roster)
	return true
end

-- Takes a held close back, the newest without a pane: nothing was sent, and
-- the others wait a whole undo time again; its row in the idle lane's closed
-- sessions goes (lib/recent_closed.luau, landings). The pane taken back (the
-- caller puts it back in the lane's order and opens it), or nil with none.
function CloseUndo.undo(roster: any, pane: number?, hooks: Hooks): number?
	local s = state_of(roster)
	local p = pane or s.order[#s.order]
	if p == nil or s.held[p] == nil then
		return nil
	end
	forget(roster, s, p)
	roster.leaving_at[p], roster.leaving_from[p] = nil, nil
	require("./recent_closed").landed(roster.rc_landing, p, nil)
	restart(roster, hooks)
	return p
end

-- Whether `pane` waits for its undo time (roster.luau leaves it out of the
-- lanes' keyboard order, as the view leaves it out of the lanes).
function CloseUndo.held(roster: any, pane: number): boolean
	local s = roster.close_undo
	return s ~= nil and s.held[pane] ~= nil
end

-- roster.luau select_pane: a held card selected on purpose (the one row's
-- history or tier menu, its line in the projects view) is taken back, as
-- its Undo does, so no path selects a card the lanes do not draw.
function CloseUndo.claim(roster: any, pane: number)
	local s = roster.close_undo
	if s == nil or s.held[pane] == nil or s.hooks == nil then
		return
	end
	local hooks = s.hooks
	CloseUndo.undo(roster, pane, hooks)
	pcall(hooks.refresh, roster)
end

-- What the view leaves out of the lanes (ctx.held): the held cards by pane;
-- nil with none.
function CloseUndo.view(roster: any): { [number]: { title: string, gen: number } }?
	local s = roster.close_undo
	if s == nil or #s.order == 0 then
		return nil
	end
	local out: { [number]: { title: string, gen: number } } = {}
	for pane, h in s.held do
		out[pane] = { title = h.title, gen = h.gen }
	end
	return out
end

-- What the row's Undo shows (ctx.undo): the newest held close, which a tap
-- takes back, the clock's gen (it keys the draining parts) and how many
-- closes wait; nil with none.
function CloseUndo.newest(roster: any): { pane: number, title: string, gen: number, count: number }?
	local s = roster.close_undo
	local pane = if s ~= nil then s.order[#s.order] else nil
	local h = if pane ~= nil then s.held[pane] else nil
	if h == nil then
		return nil
	end
	return { pane = pane :: number, title = h.title, gen = h.gen, count = #s.order }
end

return CloseUndo
