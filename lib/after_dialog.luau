--!strict
-- omp's context and model commands picked from a card's menu while its agent
-- waits on a dialog (user, 2026-12-10: run them after the answer). Keys typed
-- now would go to the dialog, so the pick waits here, one for each pane, and
-- goes as the same act once the dialog has closed (answered or cancelled: the
-- pick asked for the command, the dialog only stood in its way) and the agent
-- is back at its prompt in the session it was picked in: an answer mostly
-- resumes the turn, where omp refuses a compact beside text in the field, and
-- a send still on its way (an Other… answer's) would refuse the pick, as a
-- send that may have arrived refuses a command. A full outbox or a stale list
-- keeps it waiting too. Only an agent whose session the list names takes a
-- pick, so it can never go to another session. The open card shows it, with
-- a way to drop it: a row with a × beside the dialog (lib/v_card.luau
-- `answer_area`), a mark in the reply field once it is back
-- (lib/composer_mark.luau). Not saved: a reload drops it, as it drops a role
-- switch on its way.

local C = require("./contracts")
local Commands = require("./commands")
local Gone = require("./gone")
local Model = require("./model")
local Reply = require("./reply")

local AfterDialog = {}

export type Entry = { act: string, value: string, label: string, session: string?, before: string?, at: number }

-- The acts that wait: omp's commands (`cmd`) and, for an omp that takes it only
-- as keys (lib/picks.luau), a role switch.
local ACTS: { [string]: boolean } = { cmd = true, ["role-switch"] = true, ["role-level"] = true, ["effort-set"] = true }

local CMD_LABEL: { [string]: string } = { handoff = "Hand off context", compact = "Compact context" }

-- Whether `act` picked for `agent` waits for its dialog's answer: an agent
-- on a dialog whose session the list names (lib/menus.luau offers no pick
-- for one it does not).
function AfterDialog.waits(agent: C.Agent?, act: string): boolean
	return agent ~= nil and ACTS[act] == true and agent.state == "waiting_input" and agent.undrawn ~= true
		and agent.omp_session ~= nil and (act == "cmd" or agent.picks ~= true)
end

-- What the card says the pick does: the menu entry's verb and object.
function AfterDialog.label(act: string, value: string): string
	local rest = string.match(value, "^%d+:(.+)$") or ""
	if act == "cmd" then
		local method = if CMD_LABEL[rest] == nil then Commands.compact_method(rest) else nil
		return CMD_LABEL[rest] or (if method ~= nil then "Compact context: " .. method.label else "/" .. rest)
	end
	if act == "role-level" then
		return "Put back " .. rest .. "'s level"
	end
	if act == "effort-set" then
		return "Set effort to " .. (string.match(rest, "^[^:]+") or "")
	end
	return "Switch to " .. rest
end

-- Keeps `act=value` for `agent`'s pane, in place of an earlier pick.
function AfterDialog.put(ui: C.Ui, agent: C.Agent, act: string, value: string, now: number)
	local held = ui.after_dialog or {}
	local entry: Entry = { act = act, value = value, label = AfterDialog.label(act, value), session = agent.omp_session, at = now }
	if agent.exact_session ~= entry.session then entry.before = agent.exact_session end
	held[tostring(agent.pane)] = entry
	ui.after_dialog = held
end

function AfterDialog.of(ui: C.Ui, pane: number): Entry?
	local held = ui.after_dialog
	return if held ~= nil then held[tostring(pane)] else nil
end

function AfterDialog.drop(ui: C.Ui, pane: number)
	local held = ui.after_dialog
	if held ~= nil then
		held[tostring(pane)] = nil
	end
end

-- The first pick whose agent is back at its prompt, in the session it was
-- picked in, with no send of its card's on its way (nor, for a command, in
-- doubt) and `room(agent)` in the outbox for its record, taken out of the
-- hold. One a pass: each send takes room, and the next pass looks again. A
-- pick whose agent is gone, closed or on another session goes without
-- running, room or not, so a session left and come back to while the outbox
-- was full does not run it; `said` takes a line for each. A pane the list
-- lacks keeps its pick until `gone`.
function AfterDialog.due(ui: C.Ui, agents: { C.Agent }?, room: (C.Agent) -> boolean, gone: (number) -> boolean, said: { string }): Entry?
	local held = ui.after_dialog
	if held == nil then
		return nil
	end
	local found: Entry? = nil
	for key, pick in table.clone(held) do
		local entry: Entry = pick
		local agent = Model.by_pane(agents, tonumber(key))
		local draft = ui.drafts[key]
		if agent == nil and not gone(tonumber(key) :: number) then
			continue
		end
		-- The feed can lead Tern at the pick. Once the file catches up,
		-- a change back to the old file is a real switch, even when the
		-- command is still waiting for room or for the turn to end.
		local file = if agent ~= nil then agent.exact_session else nil
		if file == entry.session then entry.before = nil end
		local why = if agent == nil then "the agent left the list"
			elseif agent.state == "exited" or agent.state == "parked" or agent.undrawn == true then "the agent stopped"
			elseif (agent.omp_session ~= nil and agent.omp_session ~= entry.session)
				or (file ~= nil and file ~= entry.session and file ~= entry.before) then "its session changed"
			else nil
		if agent == nil or why ~= nil then
			held[key] = nil
			table.insert(said, entry.label .. " not run: " .. (why :: string))
		elseif found == nil and not require("./field").sending(ui, agent.pane) and agent.state == "idle" and agent.omp_session == entry.session and Model.can_send(agent)
			and (draft == nil or (not Reply.in_flight(draft) and (entry.act ~= "cmd" or draft.state ~= "unconfirmed")))
			and room(agent) then
			held[key] = nil
			found = entry
		end
	end
	return found
end

-- What runs a due pick and a tap's pick alike: roster.luau sets it to its
-- omp command and role switch, which do none of a tap's other effects (they
-- close no search or callout). `picked`: the session a due pick belongs
-- to. A due pick also leaves no field of another agent.
function AfterDialog.perform(_roster: any, _act: string, _value: string, _picked: string?) end

-- Whether `roster`'s list is fresh (a stale one may be out of date, and a
-- send refuses it), and whether its outbox takes one more record for
-- `agent`, by count and by bytes (the record carries the agent's identity,
-- its folder and session among them). roster.luau sets both, as they need
-- its own checks.
function AfterDialog.fresh(_roster: any): boolean
	return true
end
function AfterDialog.room(_roster: any, _agent: C.Agent): boolean
	return true
end

-- Runs the first due pick of `roster`'s list; whether one ran. Called where
-- the list changes or an ack lands (`send_stopped`), and on each look while
-- picks wait, so a way cleared by hand (a draft cleared) is not missed. A
-- stale list changes nothing.
function AfterDialog.run(roster: any): boolean
	local held = roster.ui.after_dialog
	if held == nil or next(held) == nil or roster.list == nil or not AfterDialog.fresh(roster) then
		return false
	end
	local entry = AfterDialog.due(roster.ui, roster.list.agents, function(agent: C.Agent): boolean
		return AfterDialog.room(roster, agent)
	end, function(pane: number): boolean
		-- Only for a short gap: a command run minutes later, after other
		-- turns, is not the one you picked.
		local now = os.time()
		return Gone.is(roster.absent, roster.list, pane, now, tern) or now - roster.absent[pane] >= Gone.GRACE_S
	end, roster.lost_said)
	if entry == nil then
		return false
	end
	AfterDialog.perform(roster, entry.act, entry.value, entry.session)
	return true
end

return AfterDialog
