--!strict
-- Your own moves: when the list shows the open card's agent in another lane,
-- the card goes along to that lane (roster.luau `repair`), unless your act on
-- it moved it. Then the open card hands on to the nearest card of its old
-- lane, as a close does, and the new lane's cursor lands on the agent, so the
-- lane toggle opens it (user, 2026-12-11: "when reading i was yanked to the
-- top card"; 2026-12-13: "a user prompt to a needs you card should never
-- follow the card to working ... and a working card should not remain in
-- the needs you lane").
--
-- An act counts when its outbox record names an act that can move an agent
-- (Contracts.MOVING_ACTS), and so does a crew change (`crew-leave`,
-- `crew-join`), which goes to kv instead. A send to a working agent steers or
-- queues, and an alert time or a snooze outside needs you keeps the card in
-- its lane: they move nothing. A jump to the agent's pane counts too: a
-- prompt you type there is your act, until your next tap or key in Simul
-- (`touched`); it does not replace the note of an act that still waits.
--
-- Each note keeps the lane its card was in. It holds for one move out of that
-- lane (`landed` drops it): an act's part at most TIME.own_move_ms (`till`),
-- a jump's at most own_jump_ms or until your next tap or key (`jump`).
local C = require("./contracts")
local Model = require("./model")

local OwnMoves = {}

export type Note = { lane: string?, till: number, jump: number? }
export type Notes = { [number]: Note }

local function live(note: Note, now: number): boolean
	return now <= note.till or (note.jump ~= nil and now <= note.jump :: number)
end

-- The panes that the act of `record` can move to another lane: its pane, and
-- a restart's targets (the sheet names them in the payload, not the pane).
-- `raw` (the list taken in): a send to an agent that works moves nothing.
function OwnMoves.panes(record: C.Action, raw: C.List?): { number }
	local out: { number } = {}
	if not C.MOVING_ACTS[record.act] then
		return out
	end
	if record.pane ~= nil then
		local agent = Model.by_pane(if raw ~= nil then raw.agents else nil, record.pane)
		local mode = if type(record.payload) == "table" then record.payload.mode else nil
		local still = (record.act == "send" and agent ~= nil and agent.state == "working")
			or (record.act == "dismiss" and (mode == "alert" or (mode ~= "wake" and agent ~= nil and agent.lane ~= "needs")))
		if not still then
			table.insert(out, record.pane)
		end
	end
	local targets = if type(record.payload) == "table" then record.payload.targets else nil
	if type(targets) == "table" then
		for _, target in targets do
			if type(target) == "table" and type(target.pane) == "number" then
				table.insert(out, target.pane)
			end
		end
	end
	return out
end

-- The card of `pane` in `raw` (the list taken in) and in `shown` (the list
-- the roster draws: a Focus view rebuilds a crew under a lead it shows): its
-- own, and the crew card it sits on in each. The open card is that crew's.
local function cards(pane: number, raw: C.List?, shown: C.List?): { number }
	local out = { pane }
	for _, list in { raw, shown } do
		local agent = Model.by_pane(if list ~= nil then list.agents else nil, pane)
		if agent ~= nil and agent.crew ~= nil and not table.find(out, agent.crew) then
			table.insert(out, agent.crew)
		end
	end
	return out
end

-- Notes your act at `now` (tern.now() ms) on each of `panes` and on the crew
-- card each one sits on, with the lane the card is in now. `jump`: you went
-- to the agent's pane: the act's part of a note stays. Expired notes go.
-- `ended`: the leads whose crew a close has ended (Links.without_ending): an
-- act on such a worker cannot move its lead.
function OwnMoves.note(acted: Notes, panes: { number }, raw: C.List?, shown: C.List?, now: number, jump: boolean?, ended: { [number]: string }?)
	for pane, note in acted do
		if not live(note, now) then
			acted[pane] = nil
		end
	end
	for _, pane in panes do
		for _, card in cards(pane, raw, shown) do
			if card ~= pane and ended ~= nil and ended[card] ~= nil then continue end
			local agent = Model.by_pane(if shown ~= nil then shown.agents else nil, card)
				or Model.by_pane(if raw ~= nil then raw.agents else nil, card)
			local was = acted[card]
			local lane = if agent ~= nil then agent.lane else nil
			if jump then
				acted[card] = { lane = lane, till = if was ~= nil then was.till else 0, jump = now + C.TIME.own_jump_ms }
			else
				acted[card] = { lane = lane, till = now + C.TIME.own_move_ms, jump = if was ~= nil then was.jump else nil }
			end
		end
	end
end

-- The crews of `ended` (each lead to its crew's lane) that `list` holds
-- again: a close did not end them after all. That is no move of yours, so a
-- note on the lead stands for the crew's lane.
function OwnMoves.back(acted: Notes, ended: { [number]: string }, list: C.List?)
	for _, crew in (if list ~= nil then list.crews else nil) or {} do
		local note, lane = acted[crew.root], ended[crew.root]
		if note ~= nil and lane ~= nil then note.lane = lane end
	end
end

-- An act that did not happen after all: a refused or failed send.
function OwnMoves.forget(acted: Notes, pane: number, raw: C.List?, shown: C.List?)
	for _, card in cards(pane, raw, shown) do
		acted[card] = nil
	end
end

-- Your tap or key in Simul: a prompt in a pane you jumped to no longer counts.
function OwnMoves.touched(acted: Notes)
	for pane, note in acted do
		if note.jump ~= nil then
			note.jump = nil
			if note.till == 0 then
				acted[pane] = nil
			end
		end
	end
end

-- Whether your act moved the card of `pane` out of `lane`.
function OwnMoves.yours(acted: Notes, pane: number, lane: string, now: number): boolean
	local note = acted[pane]
	return note ~= nil and live(note, now) and (note.lane == nil or note.lane == lane)
end

-- roster.luau `repair`, after it placed the open card, with the lanes' orders:
-- each noted card now in another lane than its note's, and that lane. Its note
-- goes (it held for this move), and so does every expired one.
function OwnMoves.landed(acted: Notes, order: { [string]: { number } }, now: number): { [number]: string }
	local out: { [number]: string } = {}
	for pane, note in acted do
		if not live(note, now) then
			acted[pane] = nil
			continue
		end
		if note.lane == nil then
			continue
		end
		for _, lane in C.LANES do
			if lane ~= note.lane and table.find(order[lane] or {}, pane) ~= nil then
				out[pane] = lane
				acted[pane] = nil
				break
			end
		end
	end
	return out
end

return OwnMoves
