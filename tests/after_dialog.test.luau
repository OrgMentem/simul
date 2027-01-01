--!strict
-- Run with: luau tests/after_dialog.test.luau
-- A command picked from a card's menu while its agent waits on a dialog
-- (lib/after_dialog.luau): it waits through the dialog and the turn after
-- it, runs once the agent is at its prompt in the same session with room to
-- send, one a pass, and never runs for an agent that is gone, closed or on
-- another session.
local AfterDialog = require("../lib/after_dialog")
local T = require("./helpers/check")
local check = T.check

local function agent(pane: number, state: string, session: string?): any
	return { pane = pane, state = state, omp_session = session, lane = "needs", cwd = "/w", title = "a", since = 0 }
end

-- `due`'s room in the outbox, for every agent or none.
local function yes(_agent: any): boolean
	return true
end
local function no(_agent: any): boolean
	return false
end

-- What `due` said, and `due` with a pane the list lacks gone by default.
local said: { string } = {}
local function due(ui: any, agents: any, room: any, gone: boolean?): any
	said = {}
	return AfterDialog.due(ui, agents, room, function(_pane: number): boolean
		return gone ~= false
	end, said)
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
	local takes = agent(5, "waiting_input", "s1")
	takes.picks = true
	check("a role waits for the answer only when it goes as keys", AfterDialog.waits(agent(5, "waiting_input", "s1"), "role-switch")
		and not AfterDialog.waits(takes, "role-switch") and not AfterDialog.waits(takes, "effort-set") and AfterDialog.waits(takes, "cmd"))
end
check("an effort that waits is named without the model it is for", AfterDialog.label("effort-set", "5:low:anthropic/claude-opus-5-5") == "Set effort to low" and AfterDialog.label("effort-set", "5:low") == "Set effort to low")
check("a dialog whose session the list does not name takes no pick", not AfterDialog.waits(agent(5, "waiting_input", nil), "cmd"))

do
	local ui = picked()
	check("it holds while the dialog is open", due(ui, { agent(5, "waiting_input", "s1") }, yes) == nil and AfterDialog.of(ui, 5) ~= nil)
	check("it holds while the turn the answer resumed runs", due(ui, { agent(5, "working", "s1") }, yes) == nil and AfterDialog.of(ui, 5) ~= nil)
	ui.drafts["5"] = { state = "sending" }
	check("it holds while a send of the card's is on its way", due(ui, { agent(5, "idle", "s1") }, yes) == nil and AfterDialog.of(ui, 5) ~= nil)
	ui.drafts["5"] = { state = "unconfirmed" }
	check("it holds while a send of the card's may have arrived", due(ui, { agent(5, "idle", "s1") }, yes) == nil and AfterDialog.of(ui, 5) ~= nil)
	ui.drafts["5"] = nil
	check("it holds while the outbox has no room", due(ui, { agent(5, "idle", "s1") }, no) == nil and AfterDialog.of(ui, 5) ~= nil)
	check("it holds while the list names no session", due(ui, { agent(5, "idle", nil) }, yes) == nil and AfterDialog.of(ui, 5) ~= nil)
	local ready = due(ui, { agent(5, "idle", "s1") }, yes)
	check("it runs once, at the prompt", ready ~= nil and ready.act == "cmd" and ready.value == "5:compact"
		and due(ui, { agent(5, "idle", "s1") }, yes) == nil)
end

do
	local ui: any = { drafts = {} }
	AfterDialog.put(ui, agent(5, "waiting_input", "s1"), "cmd", "5:compact", 100)
	AfterDialog.put(ui, agent(6, "waiting_input", "s6"), "cmd", "6:compact", 100)
	local agents = { agent(5, "idle", "s1"), agent(6, "idle", "s6") }
	local first = due(ui, agents, yes)
	local second = due(ui, agents, yes)
	check("two ready picks go one a pass", first ~= nil and second ~= nil and first.value ~= second.value
		and due(ui, agents, yes) == nil)
end

do
	-- Room is per record: a long folder may not fit where a short one does.
	local ui: any = { drafts = {} }
	AfterDialog.put(ui, agent(5, "waiting_input", "s1"), "cmd", "5:compact", 100)
	AfterDialog.put(ui, agent(6, "waiting_input", "s6"), "cmd", "6:compact", 100)
	local agents = { agent(5, "idle", "s1"), agent(6, "idle", "s6") }
	local ready = due(ui, agents, function(a: any): boolean
		return a.pane == 6
	end)
	check("room is asked for each pick's own record", ready ~= nil and ready.value == "6:compact" and AfterDialog.of(ui, 5) ~= nil)
end

do
	local ui = picked()
	AfterDialog.put(ui, agent(5, "waiting_input", "s1"), "role-switch", "5:slow", 101)
	ui.drafts["5"] = { state = "unconfirmed" }
	check("a role switch does not wait on a send in doubt: it types keys, not text",
		due(ui, { agent(5, "idle", "s1") }, yes) ~= nil)
end

do
	local ui = picked()
	check("another session drops it", due(ui, { agent(5, "idle", "s2") }, yes) == nil and AfterDialog.of(ui, 5) == nil)
	ui = picked()
	check("a list that lacks the agent keeps it, unsaid", due(ui, {}, yes, false) == nil and AfterDialog.of(ui, 5) ~= nil and #said == 0)
	check("it runs once the agent is listed again", due(ui, { agent(5, "idle", "s1") }, yes) ~= nil)
	ui = picked()
	check("a gone agent drops it and says so", due(ui, {}, yes) == nil and AfterDialog.of(ui, 5) == nil
		and said[1] == "Compact context not run: the agent left the list")
	ui = picked()
	check("an exited agent drops it", due(ui, { agent(5, "exited", "s1") }, yes) == nil and AfterDialog.of(ui, 5) == nil)
	ui = picked()
	AfterDialog.drop(ui, 5)
	check("the × drops it", due(ui, { agent(5, "idle", "s1") }, yes) == nil)
	ui = picked()
	check("another session drops it with no room too", due(ui, { agent(5, "idle", "s2") }, no) == nil and AfterDialog.of(ui, 5) == nil)
end

do
	local ui = picked()
	local ran = {}
	local perform = AfterDialog.perform
	local fresh = AfterDialog.fresh
	local room = AfterDialog.room
	local is_fresh = false
	AfterDialog.perform = function(_roster: any, act: string, value: string)
		table.insert(ran, act .. "=" .. value)
	end
	AfterDialog.fresh = function(_roster: any): boolean
		return is_fresh
	end
	AfterDialog.room = function(_roster: any, _agent: any): boolean
		return true
	end
	local roster: any = { ui = ui, list = nil }
	check("a roster with no list yet keeps the pick", not AfterDialog.run(roster) and AfterDialog.of(ui, 5) ~= nil)
	roster.list = { agents = { agent(5, "idle", "s2") } }
	check("a stale list changes nothing, even a session it names", not AfterDialog.run(roster) and AfterDialog.of(ui, 5) ~= nil)
	is_fresh = true
	roster.list = { agents = { agent(5, "idle", "s1") } }
	check("a look at the prompt runs it", AfterDialog.run(roster) and #ran == 1 and ran[1] == "cmd=5:compact" and not AfterDialog.run(roster))
	AfterDialog.perform = perform
	AfterDialog.fresh = fresh
	AfterDialog.room = room
end

do
	local ui = picked()
	AfterDialog.put(ui, agent(5, "waiting_input", "s1"), "role-switch", "5:slow", 101)
	local held = AfterDialog.of(ui, 5)
	check("a later pick replaces the earlier", held ~= nil and held.act == "role-switch" and held.label == "Switch to slow")
	check("labels name the menu's verb", AfterDialog.label("cmd", "5:handoff") == "Hand off context" and AfterDialog.label("cmd", "5:compact") == "Compact context"
		and AfterDialog.label("cmd", "5:compact smolscan") == "Compact context: Smolscan"
		and AfterDialog.label("role-level", "5:default") == "Put back default's level")
end

T.done()
