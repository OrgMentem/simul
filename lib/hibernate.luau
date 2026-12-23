--!strict
-- Only `tern inspect` distinguishes a sleeping chat from an omp whose surface
-- Tern lost. Reuse the host's looks, including those at the other open windows.
-- Tern sleeps and wakes panes itself (Settings › Agents › Hibernation): a
-- reply through `cx.agents:ask` wakes the pane and waits for it, and opening
-- the pane wakes it too. Simul shows which panes sleep, and wakes one itself
-- only for a rewind from its card (lib/rewind_card.luau).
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

-- Panes whose omp came back after Simul woke them, and when (epoch s): the
-- host's look can still say asleep until its next one (10 s). A look that
-- has the pane awake ends it, so a new sleep shows.
local woken: { [number]: number } = {}
local WOKEN_S = 20

function Hibernate.woke(pane: number, now: number)
	woken[pane] = now
end

-- Asks Tern to wake `pane` of window `window` (its key). `done` gets nil once Tern took it
-- (its program is still starting then), or why it did not. Tern's palette
-- action wakes the focused pane only, so this goes through the CLI.
function Hibernate.wake(api: any, window: string, cli: string, pane: number, done: (string?) -> ())
	api.process.run({ cli, "wake", tostring(pane), "--window", window, "--json" }, { timeout_ms = 5000 }, function(result: any)
		if result.status == 0 then return done(nil) end
		local reason = if type(result.stderr) == "string" then string.match(result.stderr, "[^\r\n]+") else nil
		done(if result.timed_out then "Tern did not answer" else reason or "Tern could not wake the pane")
	end)
end

function Hibernate.attach(api: any, cx: any, list: { any }, locals: { [number]: boolean }?)
	if locals == nil or #list == 0 then return end
	local ok, states = pcall(api.kv.get, key(cx:window_key()))
	if not ok then return end
	if type(states) ~= "table" then states = {} end
	local now = os.time()
	for pane, at in woken do
		if now - at > WOKEN_S or states[tostring(pane)] ~= "asleep" then woken[pane] = nil end
	end
	if next(states) == nil then return end
	for _, agent in list do
		-- A sleeping pane's frozen dock can still show its model: only the
		-- host's look tells. It can lag a wake by one look (10 s).
		if locals[agent.pane] and not agent.parked and agent.state ~= "working"
			and states[tostring(agent.pane)] == "asleep" and woken[agent.pane] == nil then
			agent.sleep = "asleep"
		end
	end
end

return Hibernate
