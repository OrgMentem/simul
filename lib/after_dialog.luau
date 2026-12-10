--!strict
-- omp's context and model commands picked from a card's menu while its agent
-- waits on a dialog (user, 2026-12-10: run them after the answer). Keys typed
-- now would go to the dialog, so the pick waits here, one for each pane, and
-- goes as the same act once the agent is back at its prompt in the session
-- it was picked in: an answer mostly resumes the turn, where omp refuses a
-- compact beside text in the field, and a send still on its way (an Other…
-- answer's) would refuse the pick. The open card shows it, with a × that
-- drops it (lib/v_card.luau `answer_area`). Not saved: a reload drops it, as
-- it drops a role switch on its way.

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

-- The picks whose agents are back at their prompt, in the same session, with
-- no send of their card's on its way, taken out of the hold. A pick whose
-- agent is gone, closed or on another session goes without running. A pick
-- made before the list named the session takes the first one it names.
function AfterDialog.due(ui: C.Ui, agents: { C.Agent }?): { Entry }
	local out: { Entry } = {}
	local held = ui.after_dialog
	if held == nil then
		return out
	end
	for key, entry in table.clone(held) do
		local agent = Model.by_pane(agents, tonumber(key))
		if entry.session == nil and agent ~= nil then
			entry.session = agent.omp_session
		end
		local draft = ui.drafts[key]
		if agent == nil or agent.state == "exited" or agent.state == "parked" or agent.undrawn == true
			or (agent.omp_session ~= nil and agent.omp_session ~= entry.session) then
			held[key] = nil
		elseif agent.state == "idle" and Model.can_send(agent) and (draft == nil or not Reply.in_flight(draft)) then
			held[key] = nil
			table.insert(out, entry)
		end
	end
	return out
end

-- What runs a due pick and a tap's pick alike: roster.luau sets it to its
-- omp command and role switch, which do none of a tap's other effects (they
-- close no search, field or callout).
function AfterDialog.perform(_roster: any, _act: string, _value: string) end

-- Runs the due picks of `roster`'s list.
function AfterDialog.run(roster: any)
	if roster.ui.after_dialog == nil then
		return
	end
	for _, entry in AfterDialog.due(roster.ui, if roster.list ~= nil then roster.list.agents else nil) do
		AfterDialog.perform(roster, entry.act, entry.value)
	end
end

return AfterDialog
