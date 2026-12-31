--!strict
-- A needs-you card you read in Simul (0.388.0; the owner agreed "read in
-- Simul"). Until then a card counted as seen only once its Tern pane had the
-- focus during its spell, but you read and answer cards in Simul without
-- that, so the rail's dimmed pips and the bar's dimmed markers said nothing.
-- Now a card's spell counts as seen (`simul.seen`) once you:
--
-- * read it here: it is the open card (`ui.open`) for HOLD_MS while the
--   agents view shows it with nothing over it (no sheet, no project page,
--   no move sheet, search closed; typing in its composer is fine). The
--   clock starts only from your tap or key in Simul: the one that opened it
--   counts (it came since the last draw), but a card that became open with
--   no input (the card before it left, an arrival, a list change) waits
--   for your next tap or key while it is open. Rolling past cards marks
--   none of them;
-- * act on it (send, answer, interrupt, dismiss), as before;
-- * focus its Tern pane (`looked`, `simul.track`), as before.
--
-- A new spell (any state change) is unread again. A crew card marks the
-- member it shows (Rail.subject). The roster sends a `read` action once per
-- spell (`at` = the card's `since`, with its `state`); the window marks the
-- spell in the shared `since` map (`simul.mark_read`, so the Mac and the
-- phone agree), clears Tern's alert where Tern lets it, and exports, so the
-- bar dims at once. The rail dims the pip at once from `pending`
-- (ctx.read_pending), before the window's list comes back. A read the
-- window refused (the spell moved on, or it has no such spell) or that
-- could not be stored brightens the pip again and is not sent again for
-- that spell. Its ack shows nothing.

local C = require("./contracts")
local Model = require("./model")
local Rail = require("./rail")

local Read = {}

-- How long a card must stay open (ms).
Read.HOLD_MS = 1500

export type State = {
	input_at: number, -- tern.now() ms of your last tap or key in Simul
	used: number, -- the input the last `step` took in
	pane: number?, -- the card being read (a crew's member shown)
	since: number?, -- and its spell's start
	state: string?, -- and its state
	start: number?, -- when its clock started (your tap or key), nil until one
	-- A mid-turn request's card (Model.mid_turn) is read per request: its
	-- `at` names it here and in `sent`, so a second request in the same
	-- working spell is read again.
	request: number?,
	sent: { [number]: { since: number, state: string, request: number?, listed: boolean? } },
	pending: { [number]: number }, -- pane -> the spell the rail dims until the list says
	due: number?, -- the render asked for at the clock's end
}

function Read.new(): State
	return { input_at = -math.huge, used = -math.huge, sent = {}, pending = {} }
end

-- The block's tap and key hooks: you use Simul.
function Read.touch(s: State, now: number)
	s.input_at = now
end

-- The card being read, if it is one that counts: the open card of the agents
-- view with nothing over it, in the needs-you lane, as the agent its header
-- shows (a crew's member, Rail.subject), when that agent needs you. Nil
-- otherwise.
function Read.subject(ctx: C.ViewCtx): C.Agent?
	local ui = ctx.ui
	if ui.open == nil or ui.view ~= "agents" or ui.sheet ~= nil or ui.page ~= nil or ui.search_open == true or (ctx :: any).move_open == true then
		return nil
	end
	local list = ctx.visible or ctx.list
	local agent = if list ~= nil then Model.by_pane(list.agents, ui.open) else nil
	if list == nil or agent == nil or agent.lane ~= "needs" then
		return nil
	end
	local subject = Rail.subject(ctx, list :: C.List, agent)
	return if subject.lane == "needs" then subject else nil
end

-- One look at the card being read (`subject`, nil for none) at `now` (ms).
-- Returns the pane and spell to mark read now (once per spell: it is noted
-- in `sent`; a caller that could not send it yet takes it out, and the next
-- step returns it again), or nil and when the clock ends (ms) while it runs.
-- The same card with another `since` in the same state keeps its clock: the
-- host's transcript time can move a card's start while it is open
-- (`simul.state_began`), and a card that leaves needs you to start a new
-- spell leaves the subject. Another state is another spell: a new clock.
function Read.step(s: State, subject: C.Agent?, now: number): (number?, number?, number?)
	local fresh = s.input_at > s.used
	s.used = s.input_at
	local request = if subject ~= nil then Model.mid_turn(subject) else nil
	local at = if request ~= nil then request.at else nil
	local sent = if subject ~= nil then s.sent[subject.pane] else nil
	-- Two states can begin in the same second. Within a working spell,
	-- each request has its own read, even if the spell's start moves.
	if subject == nil or subject.seen or (sent ~= nil and sent.state == subject.state
		and sent.request == at and (at ~= nil or sent.since == subject.since)) then
		s.pane, s.since, s.state, s.start, s.request = nil, nil, nil, nil, nil
		return nil, nil, nil
	end
	if subject.pane ~= s.pane or subject.state ~= s.state or at ~= s.request then
		s.pane, s.state, s.request = subject.pane, subject.state, at
		s.start = if fresh then s.input_at else nil
	elseif s.start == nil and fresh then
		s.start = s.input_at
	end
	s.since = subject.since
	local start = s.start
	if start == nil then
		return nil, nil, nil
	end
	local due = start + Read.HOLD_MS
	if now < due then
		return nil, nil, due
	end
	s.sent[subject.pane] = { since = subject.since, state = subject.state, request = at }
	s.pending[subject.pane] = nil
	return subject.pane, subject.since, nil
end

-- The window refused or failed a read (roster.luau `absorb`). Keep a dim
-- for a later spell or request. Older actions name only the start.
function Read.settle(s: State, pane: number?, payload: any)
	if pane == nil or payload == nil or s.pending[pane] ~= payload.at then return end
	local sent = s.sent[pane]
	if sent ~= nil and ((payload.state ~= nil and sent.state ~= payload.state)
		or (payload.request ~= nil and sent.request ~= payload.request)) then return end
	s.pending[pane] = nil
end

-- roster.luau `view`: one step, a render at the clock's end, and the action
-- when it ends. `send(pane, since, state, request)` stores the action
-- (`request`: a mid-turn card's request `at`, which alone it marks): true when it
-- went, nil when it cannot go yet (a stale list, a full outbox; tried again
-- at the next render), false when storing it failed (not tried again).
function Read.view(roster: any, ctx: C.ViewCtx, send: (number, number, string, number?) -> boolean?)
	local s: State = roster.read
	local now = tern.now() :: number
	local subject = Read.subject(ctx)
	local pane, since, due = Read.step(s, subject, now)
	if pane ~= nil and since ~= nil and subject ~= nil then
		local request = Model.mid_turn(subject)
		local went = send(pane, since, subject.state, if request ~= nil then request.at else nil)
		if went == nil then
			s.sent[pane] = nil
		elseif went then
			s.pending[pane] = since
		end
	end
	if due ~= nil and s.due ~= due then
		s.due = due
		tern.timer(math.max(0, math.ceil(due - now)) + 20, function()
			if s.due == due then
				s.due = nil
				pcall(function()
					roster.cx:render()
				end)
			end
		end)
	end
	-- Only the panes the list still holds: the maps stay small. A dim the
	-- list now says itself, or that names a spell the card no longer shows,
	-- has done its work.
	local list = ctx.raw_list or ctx.list
	if list ~= nil and next(s.sent) ~= nil then
		for _, agent in list.agents do
			local sent = s.sent[agent.pane]
			if sent == nil then continue end
			sent.listed = true
			if s.pending[agent.pane] == nil then continue end
			local request = Model.mid_turn(agent)
			if agent.seen or agent.since ~= sent.since or agent.state ~= sent.state
				or (if request ~= nil then request.at else nil) ~= sent.request then
				s.pending[agent.pane] = nil
			end
		end
		for id, sent in s.sent do
			if not sent.listed then s.sent[id], s.pending[id] = nil, nil end
			sent.listed = nil
		end
	end
	(ctx :: any).read_pending = s.pending
end

return Read
