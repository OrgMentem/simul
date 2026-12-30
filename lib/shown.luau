--!strict
-- What a button showed when it was drawn. A tap takes a trip to this machine
-- (from a phone, up to a second on a weak link), and the card can change on
-- the way: the agent asks something else, its next turn starts, the reply
-- field's slot goes from stop to send, a send turns out to need a second one.
-- So these buttons name what they showed after an `@` in their value, and
-- `admit` refuses a tap that no longer means it (roster.luau `perform`). A
-- key acts on what the roster holds now: its value has no `@`.

local C = require("./contracts")
local Model = require("./model")
local Reply = require("./reply")
local simul = require("./simul")
local require = require("./once")(function(path: string): any return (require(path)) end)

local Shown = {}

-- A finger that was down when the warning was drawn lifts within this time
-- (ms), on a button that names the warning by then.
Shown.SETTLE_MS = 350

local CHANGED = "The card changed as you tapped. Nothing was done"

local function stamp(at: number?): string
	return if at ~= nil then string.format("%.3f", at) else ""
end

-- The ids of what the agent waits for, safe inside a mark.
local function waits(agent: C.Agent): { string }?
	if agent.waits == nil then return nil end
	local out: { string } = {}
	for _, id in agent.waits do
		table.insert(out, (string.gsub(id, "%W", function(c) return string.format("_%02x", string.byte(c)) end)))
	end
	return out
end

local function request_at(agent: C.Agent): string
	local request = Model.mid_turn(agent)
	return stamp(if request ~= nil then request.at else nil)
end

-- What the card of `agent` asks: the pane, its spell, its mid-turn request
-- and what it waits for. No comma, colon or `=` in it.
function Shown.need(agent: C.Agent): string
	return table.concat({ tostring(agent.pane), stamp(agent.since), agent.state, request_at(agent), stamp(agent.waits_at), table.concat(waits(agent) or {}, "+") }, ";")
end

-- Whether the card of `agent` still asks what `mark` names. A further wait
-- behind the ones it showed is no new need, as in the window
-- (`simul.waits_on`). A bare pane names no need.
function Shown.asks(mark: string, agent: C.Agent): boolean
	local part = string.split(mark, ";")
	if part[1] ~= tostring(agent.pane) then return false end
	if #part == 1 then return true end
	if part[2] ~= stamp(agent.since) or part[3] ~= agent.state or part[4] ~= request_at(agent) then return false end
	local spell: simul.Spell = {
		state = agent.state, at = agent.since, seen = agent.since, dismissed = true,
		dismissed_waits = if part[6] ~= nil and part[6] ~= "" then string.split(part[6], "+") else nil,
		dismissed_waits_at = tonumber(part[5]),
	}
	return not simul.waits_on(spell, waits(agent), agent.waits_at)
end

local function dismissal(agent: C.Agent): string
	return tostring(agent.pane) .. ";" .. stamp(agent.dismissed_at)
end

local function marks(agents: { C.Agent }, mark: (C.Agent) -> string): string
	local out: { string } = {}
	for _, agent in agents do table.insert(out, mark(agent)) end
	return table.concat(out, ",")
end

-- The values of the buttons and menu entries ----------------------------------------------

function Shown.dismiss(agent: C.Agent): string
	return agent.pane .. "@" .. Shown.need(agent)
end

-- `targets`: the agents it takes, a crew's several (Snooze.targets).
function Shown.snooze(agent: C.Agent, targets: { C.Agent }): string
	return agent.pane .. "@" .. marks(targets, Shown.need)
end

-- `targets`: the snoozed agents it takes back (Snooze.snoozed_in).
function Shown.wake(agent: C.Agent, targets: { C.Agent }): string
	return agent.pane .. "@" .. marks(targets, dismissal)
end

-- `field`: the stop in the empty reply field's slot, where send goes.
function Shown.stop(agent: C.Agent, field: boolean): string
	return agent.pane .. "@" .. (if field then "f" else "") .. stamp(agent.since)
end

-- `value`, a send's, with the warning its draft shows (Reply.arm). Without
-- one it stays bare: the button was drawn before any.
function Shown.send(value: string, draft: C.Draft?): string
	local armed = if draft ~= nil then draft.armed else nil
	return if armed ~= nil and armed.id ~= nil then value .. "@" .. armed.id else value
end

-- The check -------------------------------------------------------------------------------

local SENDS: { [string]: boolean } = { send = true, quick = true, ["quick-opt"] = true, ["quick-done"] = true }
local MARKED: { [string]: boolean } = { interrupt = true, dismiss = true, snooze = true, wake = true }

local function has_text(draft: C.Draft?): boolean
	return draft ~= nil and string.find(Reply.text(draft), "%S") ~= nil
end

-- Whether each of `agents` is still as one of `drawn` names it.
local function all(agents: { C.Agent }, drawn: { string }, same: (string, C.Agent) -> boolean): boolean
	for _, agent in agents do
		local found = false
		for _, mark in drawn do
			if same(mark, agent) then found = true; break end
		end
		if not found then return false end
	end
	return true
end

-- The value of a tap's `act` without its mark, or nil when the tap is too
-- late, with what to say of it (nil: what the card shows now says it).
-- `now`: tern.now() ms.
function Shown.admit(roster: any, act: string, value: string, now: number): (string?, string?)
	local ui: C.Ui = roster.ui
	if SENDS[act] then
		local bare, id = string.match(value, "^(.*)@(%d+)$")
		local pane = tonumber(string.match(value, "^%d+"))
		local agent = if act == "send" then Model.by_pane(if roster.list ~= nil then roster.list.agents else nil, pane) else nil
		local draft = if agent ~= nil then require("./field").get(ui, agent) else ui.drafts[tostring(pane)]
		local armed = if draft ~= nil then draft.armed else nil
		if armed ~= nil and armed.id ~= nil and (tostring(armed.id) ~= id or now - (armed.at or 0) < Shown.SETTLE_MS) then
			return nil, nil
		end
		return bare or value, nil
	end
	if not MARKED[act] then return value, nil end
	local pane_text, mark = string.match(value, "^(%d+)@(.*)$")
	if pane_text == nil or mark == nil then return value, nil end
	local pane = tonumber(pane_text) :: number
	if act == "interrupt" then
		local agent = Model.by_pane(if roster.list ~= nil then roster.list.agents else nil, pane)
		local since = string.match(mark, "^f(.*)$")
		if since ~= nil and has_text(ui.drafts[pane_text]) then return nil, nil end
		if agent ~= nil and agent.state == "working" and stamp(agent.since) ~= (since or mark) then
			return nil, "It is in another turn now. Stop it again to end that one"
		end
		return pane_text, nil
	end
	local list: C.List? = require("./search").current(roster, os.time())
	local agent = Model.by_pane(if list ~= nil then list.agents else nil, pane)
	if agent == nil then return pane_text, nil end
	local drawn = string.split(mark, ",")
	local same = true
	if act == "dismiss" then
		same = Shown.asks(mark, agent)
	elseif act == "snooze" then
		same = all(require("./snooze").targets(list, agent, os.time()), drawn, Shown.asks)
	elseif act == "wake" then
		same = all(require("./snooze").snoozed_in(list, agent), drawn, function(one, member) return one == dismissal(member) end)
	end
	if same then return pane_text, nil end
	return nil, CHANGED
end

return Shown
