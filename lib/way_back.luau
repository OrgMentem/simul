--!strict
-- The way back from a pane you opened on the phone (Jump.follow): your first
-- message in that pane brings the phone back to Simul, whose open card then
-- hands on to the next one (lib/own_moves.luau). The `phone_return` setting
-- turns it off.
--
-- Simul cannot see which tab the phone shows: Tern keeps that to itself. So
-- the way back holds for one pane and one message. Your next tap or key in
-- Simul ends it (you are back already), and so does TIME.way_back_s. It is
-- not taken when the message was typed elsewhere: the pane must still have a
-- phone's size, and a phone must be attached.
--
-- An agent of another Tern window gets none. Tern keeps the last `focus` of
-- each window, so one that brought the phone back to Simul would hide the next
-- pane you open in the other window (docs/reference/limits.md).
local C = require("./contracts")

local WayBack = {}

-- A message Simul itself sent starts its turn within this of leaving the
-- card's queue (epoch s).
local OWN_S = 3

-- `since`: only a prompt from then on is yours, typed in the pane (epoch s);
-- `till`: when the way back ends; `going`: the look at the phone is under way.
export type Back = { pane: number, since: number, till: number, going: boolean? }

-- You opened the pane of `agent` on the phone at `now` (epoch s, whole: a
-- prompt of the same second is an earlier one).
function WayBack.opened(roster: any, agent: C.Agent?, now: number): Back?
	roster.way_back = if agent ~= nil and agent.window == nil and roster.settings.phone_return ~= false
		then { pane = agent.pane, since = now + 1, till = now + C.TIME.way_back_s } :: Back
		else nil
	return roster.way_back
end

-- A pane that did not open has no way back: `back` is what `opened` gave.
function WayBack.failed(roster: any, back: Back?)
	if back ~= nil and roster.way_back == back then
		roster.way_back = nil
	end
end

-- The new-agent form opened `pane`: Tern holds the form's message until omp
-- can take it, and the agent's first turn is that message.
function WayBack.started(roster: any, pane: number)
	roster.way_started = roster.way_started or {}
	roster.way_started[pane] = true
end

-- Your tap or key in Simul.
function WayBack.touched(roster: any)
	roster.way_back = nil
end

-- Whether a message from Simul to `pane` is still on its way: the prompt it
-- becomes is not one you typed in the pane.
local function sending(roster: any, agent: C.Agent): boolean
	local pane = agent.pane
	if roster.way_started ~= nil and roster.way_started[pane] then
		return true
	end
	local draft = roster.ui.drafts[tostring(pane)]
	for _, flight in if draft ~= nil then draft.flights or {} else {} do
		if require("./reply").held(flight) then
			return true
		end
	end
	-- A dismissal or a read of the card's text sends nothing.
	for _, record in roster.outbox do
		if record.pane == pane and C.MOVING_ACTS[record.act] and record.act ~= "dismiss" then
			return true
		end
	end
	return false
end

-- Whether you have sent a message in the pane you opened, by the list the
-- roster holds. Ends a way back that ran out or whose agent is gone.
function WayBack.due(roster: any, now: number): boolean
	local Model = require("./model")
	local agents = if roster.list ~= nil then roster.list.agents else nil
	local back: Back? = roster.way_back
	for pane in roster.way_started or {} do
		local new = Model.by_pane(agents, pane)
		if new ~= nil and new.turn_started ~= nil then
			roster.way_started[pane] = nil
			if back ~= nil and back.pane == pane then
				back.since = now + OWN_S
			end
		end
	end
	if back == nil or back.going then
		return false
	end
	local agent = Model.by_pane(agents, back.pane)
	if agent == nil or now > back.till or roster.settings.phone_return == false then
		roster.way_back = nil
		return false
	end
	if sending(roster, agent) then
		back.since = now + OWN_S
		return false
	end
	return agent.user_prompt_at ~= nil and agent.user_prompt_at >= back.since
end

-- Whether a `tern inspect --json` answer shows `pane` at a phone's size, with
-- a phone attached: Tern gives a pane the size of the client that typed in it.
function WayBack.on_phone(info: any, pane: number): boolean
	local ReturnKey = require("./return_key")
	if ReturnKey.phone_attached(info) ~= true or type(info.panes) ~= "table" then
		return false
	end
	local id = require("./jump").cli_pane(pane)
	for _, row in info.panes do
		if type(row) == "table" and type(row.pane) == "number" and string.format("%.0f", row.pane) == id then
			return type(row.cols) == "number" and type(row.rows) == "number" and ReturnKey.touch(row.cols, row.rows)
		end
	end
	return false
end

-- The roster's timer: takes the way back once your message is in the list.
-- `api` is `tern`; `warn(key, ...)` the roster's warn_once.
function WayBack.look(api: any, roster: any, now: number, warn: (key: string, ...any) -> ())
	if not WayBack.due(roster, now) then
		return
	end
	local back = roster.way_back
	back.going = true
	local window = C.window_arg(roster.list.window)
	require("./inspect").run(api, 5000, warn, function(info: any?)
		if roster.way_back ~= back then
			return
		end
		roster.way_back = nil
		-- A roster refresh during inspect can withdraw a provisional prompt
		-- or remove its pane. Neither should take the phone away.
		local agent = if roster.list ~= nil then require("./model").by_pane(roster.list.agents, back.pane) else nil
		if agent == nil or agent.window ~= nil or roster.settings.phone_return == false
			or agent.user_prompt_at == nil or agent.user_prompt_at < back.since then return end
		if WayBack.on_phone(info, back.pane) then
			require("./jump").follow(api, roster.pane, window, function(why: string)
				warn("way_back", "cannot bring the phone back", why)
			end)
		end
	end, window)
end

return WayBack
