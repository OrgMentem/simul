--!strict
-- Run with: luau tests/after_dialog.test.luau
-- A command picked from a card's menu while its agent waits on a dialog
-- (lib/after_dialog.luau): it waits through the dialog and the turn after
-- it, runs once the agent is at its prompt in the same session with room to
-- send, and never runs for an agent that is gone, closed or on another
-- session.
local AfterDialog = require("../lib/after_dialog")
local T = require("./helpers/check")
local check = T.check

local function agent(pane: number, state: string, session: string?): any
	return { pane = pane, state = state, omp_session = session, lane = "needs", cwd = "/w", title = "a", since = 0 }
end

local function picked(session: string?): any
	local ui: any = { drafts = {} }
	AfterDialog.put(ui, agent(5, "waiting_input", session or "s1"), "cmd", "5:compact", 100)
	return ui
end

check("a command on a dialog waits; one at the prompt does not",
	AfterDialog.waits(agent(5, "waiting_input", "s1"), "cmd") and not AfterDialog.waits(agent(5, "idle", "s1"), "cmd")
		and not AfterDialog.waits(agent(5, "waiting_input", "s1"), "dismiss"))

do
	local ui = picked()
	check("it holds while the dialog is open", #AfterDialog.due(ui, { agent(5, "waiting_input", "s1") }, true) == 0 and AfterDialog.of(ui, 5) ~= nil)
	check("it holds while the turn the answer resumed runs", #AfterDialog.due(ui, { agent(5, "working", "s1") }, true) == 0 and AfterDialog.of(ui, 5) ~= nil)
	ui.drafts["5"] = { state = "sending" }
	check("it holds while a send of the card's is on its way", #AfterDialog.due(ui, { agent(5, "idle", "s1") }, true) == 0 and AfterDialog.of(ui, 5) ~= nil)
	ui.drafts["5"] = { state = "unconfirmed" }
	check("it holds while a send of the card's may have arrived", #AfterDialog.due(ui, { agent(5, "idle", "s1") }, true) == 0 and AfterDialog.of(ui, 5) ~= nil)
	ui.drafts["5"] = nil
	check("it holds while the outbox is full", #AfterDialog.due(ui, { agent(5, "idle", "s1") }, false) == 0 and AfterDialog.of(ui, 5) ~= nil)
	check("it holds while the list names no session", #AfterDialog.due(ui, { agent(5, "idle", nil) }, true) == 0 and AfterDialog.of(ui, 5) ~= nil)
	local due = AfterDialog.due(ui, { agent(5, "idle", "s1") }, true)
	check("it runs once, at the prompt", #due == 1 and due[1].act == "cmd" and due[1].value == "5:compact"
		and #AfterDialog.due(ui, { agent(5, "idle", "s1") }, true) == 0)
end

do
	local ui: any = { drafts = {} }
	AfterDialog.put(ui, agent(5, "waiting_input", nil), "cmd", "5:handoff", 100)
	check("a pick made before the session was known takes the one the turn names",
		#AfterDialog.due(ui, { agent(5, "waiting_input", "s1") }, true) == 0 and AfterDialog.of(ui, 5) ~= nil
			and #AfterDialog.due(ui, { agent(5, "idle", "s1") }, true) == 1)
	ui = { drafts = {} }
	AfterDialog.put(ui, agent(5, "waiting_input", nil), "cmd", "5:handoff", 100)
	check("a session named first at the prompt drops it",
		#AfterDialog.due(ui, { agent(5, "idle", "s2") }, true) == 0 and AfterDialog.of(ui, 5) == nil)
	ui = { drafts = {} }
	AfterDialog.put(ui, agent(5, "waiting_input", nil), "cmd", "5:handoff", 100)
	check("with no session ever named it runs at the prompt", #AfterDialog.due(ui, { agent(5, "idle", nil) }, true) == 1)
end

do
	local ui = picked()
	check("another session drops it", #AfterDialog.due(ui, { agent(5, "idle", "s2") }, true) == 0 and AfterDialog.of(ui, 5) == nil)
	ui = picked()
	check("a gone agent drops it", #AfterDialog.due(ui, {}, true) == 0 and AfterDialog.of(ui, 5) == nil)
	ui = picked()
	check("an exited agent drops it", #AfterDialog.due(ui, { agent(5, "exited", "s1") }, true) == 0 and AfterDialog.of(ui, 5) == nil)
	ui = picked()
	AfterDialog.drop(ui, 5)
	check("the × drops it", #AfterDialog.due(ui, { agent(5, "idle", "s1") }, true) == 0)
end

do
	local ui = picked()
	AfterDialog.put(ui, agent(5, "waiting_input", "s1"), "role-switch", "5:slow", 101)
	local held = AfterDialog.of(ui, 5)
	check("a later pick replaces the earlier", held ~= nil and held.act == "role-switch" and held.label == "Switch to slow")
	check("labels name the menu's verb", AfterDialog.label("cmd", "5:handoff") == "Hand off context" and AfterDialog.label("cmd", "5:compact") == "Compact context"
		and AfterDialog.label("role-level", "5:default") == "Put back default's level")
end

T.done()
