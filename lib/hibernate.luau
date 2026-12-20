--!strict
-- Only `tern inspect` distinguishes a sleeping chat from an omp whose surface
-- Tern lost. Reuse the host's looks, including those at the other open windows.
-- Tern sleeps and wakes panes itself (Settings › Agents › Hibernation): a
-- reply through `cx.agents:ask` wakes the pane and waits for it, and opening
-- the pane wakes it too. Simul only shows which panes sleep.
local C = require("./contracts")
local Kv = require("./kv")
local Hibernate = {}

local function key(window: string): string
	return "hibernate_v1:" .. C.window_name(window)
end

function Hibernate.snapshot(rows: { any }): { [string]: string }
	local states: { [string]: string } = {}
	for _, row in rows do
		if type(row) == "table" and type(row.pane) == "number" and row.exited == nil and row.hibernated == true then
			states[tostring(row.pane)] = "asleep"
		end
	end
	return states
end

function Hibernate.publish(api: any, window: string, rows: { any }, owns: (number?) -> boolean)
	local name = key(window)
	local states = Hibernate.snapshot(rows)
	local old = api.kv.get(name)
	if old == nil and next(states) == nil then return end
	if not Kv.equal(old, states) and owns(nil) then
		-- Window keys are discovered at inspect time. Fence their repairs too:
		-- a successor's wake can look like a rollback of our last sleep.
		Kv.fence(api, name, owns)
		Kv.set(api, name, states)
	end
end

function Hibernate.attach(api: any, cx: any, list: { any }, locals: { [number]: boolean }?)
	if locals == nil or #list == 0 then return end
	local ok, states = pcall(api.kv.get, key(cx:window_key()))
	if not ok or type(states) ~= "table" or next(states) == nil then return end
	for _, agent in list do
		-- A sleeping pane's frozen dock can still show its model: only the
		-- host's look tells. It can lag a wake by one look (10 s).
		if locals[agent.pane] and not agent.parked and agent.state ~= "working"
			and states[tostring(agent.pane)] == "asleep" then
			agent.sleep = "asleep"
		end
	end
end

return Hibernate
