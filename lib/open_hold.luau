--!strict
-- The open card while its agent moves to another lane by itself (0.384.0;
-- user, 2026-12-11, option D: "go with D"). roster.luau `repair` decides
-- for a card the list moved; this module holds the card back first while
-- you use Simul:
--
-- * You type in it (its field is open, or its draft holds text): it follows
--   its agent to the new lane at once (`repair`).
-- * Your own act moved it a moment before (lib/own_moves.luau): the old
--   lane's nearest card opens and the new lane's cursor lands on the card
--   (`repair`).
-- * You tapped or pressed a key within TIME.open_hold_quiet_ms: the card
--   stays where it is with its last record and a "Now <lane>" chip that
--   follows it (`hold`). It goes when you stop for that long, after
--   TIME.open_hold_max_ms, or when you open another card; a lane switch
--   counts as your act, so the lane toggle lands on the card.
-- * Otherwise it follows its agent with no chip.
--
-- Simul sees taps and keys only (`touch`, from the block's hooks), not
-- scrolling. A crew card and a Focus that picks agents follow as before:
-- their lanes are the view's, not the list's. Any other act while a card is
-- held (`acts`) ends the hold first: the card goes along and the act meets
-- the agent as the list shows it now. An act on the held card itself (a
-- quick reply, a pick) goes too, so no control of the held record acts.
local C = require("./contracts")
local Model = require("./model")
local OwnMoves = require("./own_moves")
local Reply = require("./reply")
local U = require("./ui")

local OpenHold = {}

export type State = {
	pane: number?, -- the open card held in its old lane
	to: string?, -- the lane its agent is in now
	since: number?, -- tern.now() ms when the hold began
	key: string?, -- the list key the hold last took in
	real: C.List?, -- the list as the window wrote it, the card moved
	input_at: number, -- tern.now() ms of your last tap or key
	spent: number?, -- a card whose hold ran out: not held again until it moves
	handoff: number?, -- a lane switch ended the hold: `repair` hands this card on
}

function OpenHold.new(): State
	return { input_at = 0 }
end

-- The block's tap and key hooks: you use Simul.
function OpenHold.touch(roster: any)
	roster.open_hold.input_at = tern.now() :: number
end

-- Acts that move between cards and lanes, or follow: they keep the hold or
-- end it themselves. Any other act ends it first (roster.luau `perform`).
local KEEPS: { [string]: boolean } = {
	head = true, card = true, ["step-card"] = true, ["step-lane"] = true, lane = true,
	["open-follow"] = true, ["text-leave"] = true, ["pop-stay"] = true, ["pop-close"] = true,
}

-- The held card when `act` ends its hold, else nil.
function OpenHold.acts(s: State, act: string): number?
	return if KEEPS[act] then nil else s.pane
end

-- Acts on the open card that read its record when they name no card (a
-- key: ⌃1 for the first quick reply, ⏎ to send, a pick).
local ON_OPEN: { [string]: boolean } = {
	quick = true, reply = true, send = true, dismiss = true, ["dismiss-focused"] = true, snooze = true,
	wake = true, resume = true, unpark = true, ["stop-go"] = true, ["resend-cancel"] = true,
	["answer-back"] = true, ["answer-go"] = true, ["answer-other"] = true, ["dialog-focus"] = true,
	["dialog-leave"] = true, ["dialog-note"] = true, ["dialog-pick"] = true, ["dialog-send"] = true,
}

-- roster.luau `perform`, after the hold on `held` ended: whether `act` was
-- meant for the held card's last record (its value names the card, as
-- `quick=7:2` does, or it names none and acts on the open card), so it goes.
function OpenHold.stale(held: number, act: string, value: string?): boolean
	local pane = tonumber(string.match(value or "", "^(%d+)$") or string.match(value or "", "^(%d+):"))
	if pane ~= nil then
		return pane == held
	end
	return ON_OPEN[act] == true or C.MOVING_ACTS[act] == true
end

-- roster.luau `repair`: a lane switch ended the hold on `pane`.
function OpenHold.handed(s: State, pane: number): boolean
	return s.handoff == pane
end

-- You type in the card: its field is open or its draft holds text.
function OpenHold.composing(ui: C.Ui, pane: number): boolean
	if ui.editing == pane then
		return true
	end
	local draft = ui.drafts[tostring(pane)]
	return draft ~= nil and string.find(Reply.typed(draft), "%S") ~= nil
end

local function clear(s: State)
	s.pane, s.to, s.since, s.key, s.real = nil, nil, nil, nil, nil
end

-- roster.luau look, with each list it reads, before Arrival.hold: the list
-- to pass on (a copy with the open card's last record while it is held),
-- whether the card is held, and whether that copy is new (a held list with
-- the key of the last one need not be taken in again).
function OpenHold.hold(roster: any, list: C.List, key: string, now: number): (C.List, boolean, boolean)
	local s: State = roster.open_hold
	local ui: C.Ui = roster.ui
	local before: C.List? = roster.list
	local pane = ui.open
	local old = if before ~= nil and pane ~= nil then Model.by_pane(before.agents, pane) else nil
	local new = if pane ~= nil then Model.by_pane(list.agents, pane) else nil
	if s.spent ~= nil and (s.spent ~= pane or (old ~= nil and new ~= nil and old.lane == new.lane)) then
		s.spent = nil
	end
	local focus = roster.focus_view
	if pane ~= nil and s.pane == pane and s.since ~= nil and now - (s.since :: number) >= C.TIME.open_hold_max_ms then
		s.spent = pane
	end
	if pane == nil or old == nil or new == nil or old.lane == new.lane or new.dismissed or s.spent == pane
		or old.crew ~= nil or new.crew ~= nil or (focus ~= nil and focus.kind ~= "all")
		or ui.view ~= "agents" or ui.open_in_projects == true or ui.lane ~= old.lane
		or roster.leaving_at[pane] ~= nil
		or OwnMoves.yours(roster.acted_at, pane, now) or OpenHold.composing(ui, pane)
		or now - s.input_at >= C.TIME.open_hold_quiet_ms then
		clear(s)
		return list, false, false
	end
	if s.pane ~= pane then
		clear(s)
		s.pane, s.since = pane, now
	end
	s.to, s.real = new.lane, list
	local fresh = key ~= s.key
	s.key = key
	local agents: { C.Agent } = {}
	for _, agent in list.agents do
		table.insert(agents, if agent.pane == pane then old else agent)
	end
	local copy = table.clone(list)
	copy.agents = agents
	copy.facts = table.clone(list.facts)
	copy.facts.counts = C.lane_counts(agents)
	copy.rev = list.rev + 0.5
	return copy, true, fresh
end

-- Ends the hold: the held card and the list with it moved (nil: no hold),
-- for the roster to take in now. Not `follow` (a lane switch): `repair`
-- hands the card on until `settle`.
function OpenHold.release(s: State, follow: boolean): (number?, C.List?)
	local pane, real = s.pane, s.real
	clear(s)
	if not follow then
		s.handoff = pane
	end
	return pane, real
end

function OpenHold.settle(s: State)
	s.handoff = nil
end

-- The held card and the lane its agent went to, for the view.
function OpenHold.view(s: State): { pane: number, to: string }?
	if s.pane == nil or s.to == nil then
		return nil
	end
	return { pane = s.pane :: number, to = s.to :: string }
end

local LANE_WORDS: { [string]: string } = { needs = "Needs you", working = "Working", idle = "Idle" }

-- v_card.luau: the chip at the held card's header row; a tap follows.
function OpenHold.chip(held: { pane: number, to: string }): any
	local word: string = LANE_WORDS[held.to] or held.to
	return U.el("button", {
		key = "of-" .. tostring(held.pane),
		class = "ar-of",
		title = "Follow to " .. word,
		attrs = { ["aria-label"] = "Follow to " .. word },
		actions = { click = "open-follow" },
	}, {
		U.text("ar-of-t", "Now " .. word, "t"),
		U.icon("arrow-right"),
	})
end

return OpenHold
