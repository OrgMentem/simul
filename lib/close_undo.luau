--!strict
-- Closing with an undo instead of a confirmation (0.97.0; user, 2026-11-12:
-- "prototype a version that closes without a confirmation prompt, but instead
-- shows an undo toast/banner momentarily"; of the prototype's designs: "I
-- prefer B"; "6s").
--
-- The close × (and `x`, and the menu's close) in needs you, working and idle
-- opens no sheet: the card folds at once to one line where it was (its title,
-- Undo and a line that drains for the undo time; lib/v_card.luau draws it from
-- ctx.held), and the next card opens, as after the sheet's confirm (0.94.2).
-- The close itself waits: nothing goes to the window until the undo time ends.
-- An undo (the line's button, `u`, or ⌘Z) sends nothing; the card comes back
-- and opens again. A working agent keeps the close sheet: its close ends a
-- turn in progress ("maybe only the working lane should have a confirmation
-- prompt"). A background agent's close keeps its sheet as well.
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

local function forget(s: State, pane: number)
	s.held[pane] = nil
	local at = table.find(s.order, pane)
	if at ~= nil then
		table.remove(s.order, at)
	end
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
		forget(s, pane)
		if h ~= nil then
			pcall(hooks.confirm, roster, h.sheet, nil)
		end
	end
	pcall(hooks.refresh, roster)
	render(roster)
end

-- Starts the shared clock again; each held card stays folded until it ends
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

-- roster.luau perform, after open_confirm made the close sheet for `pane`:
-- true when the close is held (the sheet is gone, the card folded, and the
-- card out of the lane's keyboard order: hooks.refresh); false leaves the
-- sheet up (a working agent, a background agent, a crew's card, whose crew
-- drawing replaces a card's own, or the projects view, whose agent lines
-- draw no undo line).
function CloseUndo.hold(roster: any, sheet: any, pane: number, hooks: Hooks): boolean
	local extra = Route.extra(sheet)
	if extra.background ~= nil or roster.ui.view ~= "agents" then
		return false
	end
	for _, agent in (if roster.list ~= nil then roster.list.agents else {}) do
		if agent.pane == pane and (agent.lane == "working" or agent.crew ~= nil) then
			return false
		end
	end
	hooks.confirm(roster, nil, true)
	local s = state_of(roster)
	s.hooks = hooks
	forget(s, pane)
	s.held[pane] = { sheet = sheet, title = extra.title or "the agent", gen = 0 }
	table.insert(s.order, pane)
	restart(roster, hooks)
	hooks.refresh(roster)
	return true
end

-- Takes a held close back, the newest without a pane: nothing was sent, and
-- the others wait a whole undo time again. The pane taken back (the caller
-- puts it back in the lane's order and opens it), or nil with none.
function CloseUndo.undo(roster: any, pane: number?, hooks: Hooks): number?
	local s = state_of(roster)
	local p = pane or s.order[#s.order]
	if p == nil or s.held[p] == nil then
		return nil
	end
	forget(s, p)
	roster.leaving_at[p], roster.leaving_from[p] = nil, nil
	restart(roster, hooks)
	return p
end

-- Whether `pane` waits for its undo time (roster.luau leaves it out of the
-- lanes' keyboard order, so j and k never land on its undo line).
function CloseUndo.held(roster: any, pane: number): boolean
	local s = roster.close_undo
	return s ~= nil and s.held[pane] ~= nil
end

-- roster.luau select_pane: a held card selected on purpose (the one row's
-- history or tier menu, its line in the projects view) is taken back, as
-- its Undo does, so no path selects a card that draws only its undo line.
function CloseUndo.claim(roster: any, pane: number)
	local s = roster.close_undo
	if s == nil or s.held[pane] == nil or s.hooks == nil then
		return
	end
	local hooks = s.hooks
	CloseUndo.undo(roster, pane, hooks)
	pcall(hooks.refresh, roster)
end

-- What the view draws (ctx.held): the held cards by pane; nil with none.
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

return CloseUndo
