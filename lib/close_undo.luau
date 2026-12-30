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
-- prompt"). So does a crew's lead: its close breaks the crew up and releases
-- its workers. A crew's worker, a line of the projects view and a
-- closed window's row (a background agent) close with an undo as any card
-- does (user, 2026-12-10: "A, and yes include projects view and background
-- rows"): the crew card drops the worker's tab and lamp (lib/v_crew.luau
-- Crew.shown, Crew.picked skip ui.close_held), the projects view its line
-- (lib/v_projects.luau), the lanes the row (lib/v_top.luau Top.background).
-- The close of a crew's last worker ends the crew at once: its lead has a
-- card of its own (Links.without_ending, in lib/search.luau's list). A worker
-- closed through the sheet (it worked) leaves the same way, from the confirm.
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

local Links = require("./links")
local Model = require("./model")
local OwnMoves = require("./own_moves")
local Route = require("./route")
local require = require("./once")(function(path: string): any return (require(path)) end)

local CloseUndo = {}

CloseUndo.MS = 6000
-- A close sent at the clock's end keeps its card, tab, line or row out of
-- sight until the window answered it and the list drops the agent, SENT_MS
-- after the answer at most: the base folded a
-- lane's card the same way (roster.luau LEAVING_MS), and a crew's tab, an
-- Arena line or a closed window's row would otherwise come back for the
-- moment between the send and the next list.
CloseUndo.SENT_MS = 8000
-- A close with no answer hides its agent no longer (the window answers each
-- within 90 s, lib/actions.luau LATE_WAIT_S).
CloseUndo.ANSWER_MS = 120000

type Held = { sheet: any, title: string, gen: number }
-- `hooks`: the last caller's (a hold's), for `claim`, which roster.luau's
-- select_pane calls before its hooks exist in the file. `sent`: the panes
-- whose close went at the clock's end, each to the time it shows again.
-- `dial`: where the row draws the ring now, and how far along it started there
-- (lib/v_row.luau `undo_half`); each start of the clock begins a new one.
export type Dial = { place: string?, age: number }
export type State = { held: { [number]: Held }, order: { number }, gen: number, hooks: any?, sent: { [number]: number }?, at: number?, dial: Dial? }

-- What a held close needs from its caller (roster.luau is at Luau's local
-- limit, so it comes in as arguments): `api` is `tern` (a test's fake: now
-- and timer), `confirm(roster, held, hold)` the roster's sheet_confirm,
-- `refresh(roster)` its refilter (the lanes' keyboard order again),
-- `order(roster)` its derive_search (that order alone: no card moves).
export type Hooks = { api: any, confirm: (any, any?, boolean?) -> (), refresh: (any) -> (), order: ((any) -> ())? }

local function state_of(roster: any): State
	local s = roster.close_undo
	if s == nil then
		s = { held = {}, order = {}, gen = 0 }
		roster.close_undo = s
	end
	return s
end

-- `ui.close_held`: the held and the sent panes, for what reads ui alone
-- (Crew.picked, the crew card's tabs, Arena's layer memo); nil with none.
local function mirror(roster: any, s: State)
	local set: { [number]: boolean }? = nil
	for pane in s.held do
		set = set or {}
		(set :: any)[pane] = true
	end
	for pane in s.sent or {} do
		set = set or {}
		(set :: any)[pane] = true
	end
	roster.ui.close_held = set
end

-- Whether closing `agent` needs the sheet: it would stop a turn or break up
-- the agent's crew. A crew's lead stands in its crew's lane (its own is
-- `own_lane`), and a working agent that waits for you mid-turn in Needs you.
local function guarded(agent: any): boolean
	return agent.state == "working" or agent.parked_state == "working" or (agent.own_lane or agent.lane) == "working" or agent.crew == agent.pane
end

-- Whether the close a held sheet names now needs the sheet: the agent began
-- a turn during the undo time (its close would stop it), or a worker became
-- a crew's lead (its close would break the crew up). A closed window's row
-- is as fresh as the last list.
local function busy(roster: any, pane: number, sheet: any): boolean
	local list = roster.list
	if list == nil then
		return false
	end
	if Route.extra(sheet).background ~= nil then
		for _, row in list.background or {} do
			if row.pane == pane then
				return row.working == true
			end
		end
		return false
	end
	for _, agent in list.agents or {} do
		if agent.pane == pane then
			return guarded(agent)
		end
	end
	return false
end

local function forget(roster: any, s: State, pane: number)
	s.held[pane] = nil
	local at = table.find(s.order, pane)
	if at ~= nil then
		table.remove(s.order, at)
	end
	mirror(roster, s)
end

-- Whether a sent close of `pane` still waits for the window's answer.
function CloseUndo.closing(roster: any, pane: number, now: number): boolean
	for _, close in roster.closing or {} do
		if close.pane == pane and close.at ~= nil and now - close.at < CloseUndo.ANSWER_MS then
			return true
		end
	end
	return false
end

local function render(roster: any)
	pcall(function()
		roster.cx:render()
	end)
end

-- Marks `panes` sent: out of sight until the list drops them, or SENT_MS
-- after the answer at most (`view`); one the list still holds then shows
-- again.
local function mark_sent(roster: any, hooks: Hooks, panes: { number })
	local s = state_of(roster)
	local now = hooks.api.now() :: number
	local marks = s.sent or {}
	s.sent = marks
	for _, pane in panes do marks[pane] = now + CloseUndo.SENT_MS end
	mirror(roster, s)
	local waiting = panes
	local shown_again: () -> ()
	-- Looks again when the first mark ends: each draw before the window's
	-- answer moves a mark on (`view`), so its end is not known in advance.
	local function look_again()
		local first = math.huge
		for _, pane in waiting do first = math.min(first, (s.sent :: any)[pane]) end
		hooks.api.timer(math.ceil(first - hooks.api.now()) + 50, shown_again)
	end
	function shown_again()
		CloseUndo.view(roster)
		-- Each one whose mark ended shows now; the others wait on.
		local ended: { number }, still: { number } = {}, {}
		for _, pane in waiting do
			table.insert(if s.sent ~= nil and s.sent[pane] ~= nil then still else ended, pane)
		end
		waiting = still
		if #still > 0 then look_again() end
		if #ended == 0 then return end
		local list = roster.list
		local listed, worker = false, false
		for _, agent in (if list ~= nil then list.agents else nil) or {} do
			if table.find(ended, agent.pane) ~= nil then
				listed, worker = true, worker or agent.hidden_in_crew == true
				-- Its close did not end it: a crew that comes back is no move
				-- of yours, as after a refusal.
				OwnMoves.forget(roster.acted_at, agent.pane, list, nil)
			end
		end
		if worker then
			-- Its crew can come back, which moves the open card (`refresh`).
			pcall(hooks.refresh, roster)
		elseif listed and hooks.order ~= nil then
			-- Still listed: its card shows again, so the keys reach it.
			pcall(hooks.order, roster)
		end
		render(roster)
	end
	look_again()
end

-- The clock ran out with no newer close or undo: every held close goes, as
-- the sheet's confirm sends it, but for an agent that began to work in the
-- meantime: that close is dropped and its card comes back, as an undo's
-- does. The cards go back into the lanes' keyboard order (hooks.refresh);
-- a sent one stays out of sight (`sent`) until the list drops it.
local function commit_all(roster: any, hooks: Hooks, gen: number)
	local s = state_of(roster)
	if gen ~= s.gen then
		return
	end
	local sending: { Held } = {}
	local panes: { number } = {}
	for _, pane in table.clone(s.order) do
		local h = s.held[pane]
		forget(roster, s, pane)
		if h ~= nil and busy(roster, pane, h.sheet) then
			roster.leaving_at[pane], roster.leaving_from[pane] = nil, nil
			require("./recent_closed").landed(roster.rc_landing, pane, nil)
		elseif h ~= nil then
			table.insert(sending, h)
			table.insert(panes, pane)
		end
	end
	if #panes > 0 then
		-- Marked first: a confirm that cannot send calls `refused`.
		mark_sent(roster, hooks, panes)
		for _, h in sending do pcall(hooks.confirm, roster, h.sheet, nil) end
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
	s.at, s.dial = now, { age = 0 }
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

-- The close of a crew's last worker takes the lead's card to its own lane at
-- once, by your act: the open card hands on to its old lane's next card.
-- Only when the lane changes, so the note never outlives the refresh that
-- follows. A picked worker's tab goes, a picked lead's stays: a crew that
-- comes back stays on the lead you picked or type to (an undo picks its
-- worker itself).
local function note_ending(roster: any, pane: number, now: number)
	local shown: any = roster.focus_scope or roster.list
	for _, crew in (if shown ~= nil then shown.crews else nil) or {} do
		if table.find(crew.members, pane) == nil or not Links.ending(crew, roster.ui.close_held) then continue end
		local ui = roster.ui
		if ui.crew_pick ~= nil and ui.crew_pick[crew.root] ~= crew.root then ui.crew_pick[crew.root] = nil end
		if ui.crew_follow ~= nil and ui.crew_follow.root == crew.root then ui.crew_follow = nil end
		local lead = Model.by_pane(shown.agents, crew.root)
		if lead ~= nil and lead.own_lane ~= nil and lead.own_lane ~= lead.lane then
			OwnMoves.note(roster.acted_at, { lead.pane }, nil, shown, now)
		end
	end
end

-- roster.luau perform, after open_confirm or open_background made the close
-- sheet for `pane`: true when the close is held (the sheet is gone, and the
-- card out of its lane and of the lane's keyboard order: hooks.refresh);
-- false leaves the sheet up (a working agent, a crew's lead, another view).
function CloseUndo.hold(roster: any, sheet: any, pane: number, hooks: Hooks): boolean
	local extra = Route.extra(sheet)
	-- A stale tap can leave the previous confirmation open.
	if sheet.pane ~= pane or extra.members ~= nil or extra.stops ~= nil then return false end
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
			if agent.pane == pane and guarded(agent) then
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
	note_ending(roster, pane, hooks.api.now())
	hooks.refresh(roster)
	return true
end

-- roster.luau sheet_confirm, after a sheet's confirm sent the close of a
-- crew's worker: its tab goes now, not when the list drops it.
function CloseUndo.sent(roster: any, pane: number, hooks: Hooks)
	state_of(roster).hooks = hooks
	mark_sent(roster, hooks, { pane })
	note_ending(roster, pane, hooks.api.now())
	hooks.refresh(roster)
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

-- roster.luau: the window refused a sent close (or no record could go): its
-- card, tab, line or row shows again at once.
function CloseUndo.refused(roster: any, pane: number)
	local s = roster.close_undo
	if s == nil or s.sent == nil or s.sent[pane] == nil then
		return
	end
	s.sent[pane] = nil
	if next(s.sent) == nil then
		s.sent = nil
	end
	mirror(roster, s)
end

-- The lanes' keyboard order without the cards that the view leaves out for
-- their close, held or sent: j and k never land on one.
function CloseUndo.order(roster: any, order: { [string]: { number } }): { [string]: { number } }
	local hidden = if roster.close_undo ~= nil then CloseUndo.view(roster) else nil
	if hidden == nil then return order end
	for lane, panes in order do
		local kept: { number } = {}
		for _, pane in panes do
			if hidden[pane] == nil then table.insert(kept, pane) end
		end
		order[lane] = kept
	end
	return order
end

-- What the view leaves out (ctx.held): the held closes, and the sent ones
-- the list still holds within SENT_MS, by pane; nil with none. Each render
-- calls it, so `ui.close_held` follows the sent ones as they go.
function CloseUndo.view(roster: any): { [number]: { title: string, gen: number } }?
	local s = roster.close_undo
	if s == nil then
		return nil
	end
	local out: { [number]: { title: string, gen: number } }? = nil
	if s.sent ~= nil then
		local now = if s.hooks ~= nil then s.hooks.api.now() :: number else math.huge
		local listed: { [number]: boolean } = {}
		local list = roster.list
		for _, agent in (if list ~= nil then list.agents else nil) or {} do
			listed[agent.pane] = true
		end
		for _, row in (if list ~= nil then list.background else nil) or {} do
			listed[row.pane] = true
		end
		for pane, until_ms in s.sent do
			if CloseUndo.closing(roster, pane, now) then
				until_ms = now + CloseUndo.SENT_MS
				s.sent[pane] = until_ms
			end
			if now >= until_ms or not listed[pane] then
				s.sent[pane] = nil
			else
				out = out or {}
				(out :: any)[pane] = { title = "", gen = 0 }
			end
		end
		if next(s.sent) == nil then
			s.sent = nil
		end
		mirror(roster, s)
	end
	for pane, h in s.held do
		out = out or {}
		(out :: any)[pane] = { title = h.title, gen = h.gen }
	end
	return out
end

-- What the row's Undo shows (ctx.undo): the newest held close, which a tap
-- takes back, the clock's gen (it keys the draining parts), how many closes
-- wait, the clock's age in ms and its dial; nil with none.
function CloseUndo.newest(roster: any): { pane: number, title: string, gen: number, count: number, age: number, dial: Dial }?
	local s = roster.close_undo
	local pane = if s ~= nil then s.order[#s.order] else nil
	local h = if pane ~= nil then s.held[pane] else nil
	if h == nil then
		return nil
	end
	return { pane = pane :: number, title = h.title, gen = h.gen, count = #s.order,
		age = s.hooks.api.now() - s.at, dial = s.dial :: Dial }
end

return CloseUndo
