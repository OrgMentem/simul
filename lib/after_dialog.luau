--!strict
-- omp's context and model commands picked from a card's menu while its agent
-- waits on a dialog (user, 2026-12-10: run them after the answer). Keys typed
-- now would go to the dialog, so the pick waits here, one for each pane, and
-- goes as the same act once the dialog has closed (answered or cancelled: the
-- pick asked for the command, the dialog only stood in its way) and the agent
-- is back at its prompt in the session it was picked in: an answer mostly
-- resumes the turn, where omp refuses a compact beside text in the field, and
-- a send still on its way (an Other… answer's) or one that may have arrived
-- would refuse the pick. A full outbox keeps it waiting too. The open card
-- shows it, with a × that drops it (lib/v_card.luau `answer_area`). Not
-- saved: a reload drops it, as it drops a role switch on its way.

local C = require("./contracts")
local Model = require("./model")
local Reply = require("./reply")

local AfterDialog = {}

export type Entry = { act: string, value: string, label: string, session: string?, at: number }

-- The acts that wait: omp's commands (`cmd`) and its role switch.
local ACTS: { [string]: boolean } = { cmd = true, ["role-switch"] = true, ["role-level"] = true }

local CMD_LABEL: { [string]: string } = { handoff = "Hand off context", compact = "Compact context" }

-- Whether `act` picked for `agent` waits for its dialog's answer.
function AfterDialog.waits(agent: C.Agent?, act: string): boolean
	return agent ~= nil and ACTS[act] == true and agent.state == "waiting_input" and agent.undrawn ~= true
end

-- What the card says the pick does: the menu entry's verb and object.
function AfterDialog.label(act: string, value: string): string
	local rest = string.match(value, "^%d+:(.+)$") or ""
	if act == "cmd" then
		return CMD_LABEL[rest] or ("/" .. rest)
	end
	if act == "role-level" then
		return "Put back " .. rest .. "'s level"
	end
	return "Switch to " .. rest
end

-- Keeps `act=value` for `agent`'s pane, in place of an earlier pick.
function AfterDialog.put(ui: C.Ui, agent: C.Agent, act: string, value: string, now: number)
	local held = ui.after_dialog or {}
	held[tostring(agent.pane)] = { act = act, value = value, label = AfterDialog.label(act, value), session = agent.omp_session, at = now }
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
-- picked in, with no send of its card's on its way or in doubt, taken out of
-- the hold; none while `room` is false (a full outbox refuses a send). One a
-- pass: each send takes room, and the next pass looks again. A pick whose
-- agent is gone, closed or on another session goes without running. A pick
-- made before the list named the session takes the one it names while the
-- dialog is open; a session named first after it, where you may have resumed
-- another one, drops it.
function AfterDialog.due(ui: C.Ui, agents: { C.Agent }?, room: boolean): Entry?
	local held = ui.after_dialog
	if held == nil then
		return nil
	end
	local found: Entry? = nil
	for key, entry in table.clone(held) do
		local agent = Model.by_pane(agents, tonumber(key))
		if entry.session == nil and agent ~= nil and agent.state == "waiting_input" then
			entry.session = agent.omp_session
		end
		local draft = ui.drafts[key]
		if agent == nil or agent.state == "exited" or agent.state == "parked" or agent.undrawn == true
			or (agent.omp_session ~= nil and agent.omp_session ~= entry.session) then
			held[key] = nil
		elseif found == nil and room and agent.state == "idle" and agent.omp_session == entry.session and Model.can_send(agent)
			and (draft == nil or (not Reply.in_flight(draft) and draft.state ~= "unconfirmed")) then
			held[key] = nil
			found = entry
		end
	end
	return found
end

-- What runs a due pick and a tap's pick alike: roster.luau sets it to its
-- omp command and role switch, which do none of a tap's other effects (they
-- close no search, field or callout).
function AfterDialog.perform(_roster: any, _act: string, _value: string) end

-- Whether `roster`'s outbox takes one more small record, by count and by
-- bytes: roster.luau sets it, as the bytes need its outbox's encoding.
function AfterDialog.room(_roster: any): boolean
	return true
end

-- Runs the first due pick of `roster`'s list; whether one ran. Called where
-- the list changes or an ack lands (`send_stopped`), and on each look while
-- picks wait, so a way cleared by hand (a draft cleared) is not missed.
function AfterDialog.run(roster: any): boolean
	local held = roster.ui.after_dialog
	if held == nil or next(held) == nil or roster.list == nil then
		return false
	end
	local entry = AfterDialog.due(roster.ui, if roster.list ~= nil then roster.list.agents else nil, AfterDialog.room(roster))
	if entry == nil then
		return false
	end
	AfterDialog.perform(roster, entry.act, entry.value)
	return true
end

return AfterDialog
