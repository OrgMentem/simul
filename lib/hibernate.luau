--!strict
-- Only `tern inspect` distinguishes a sleeping chat from an omp whose surface
-- Tern lost. Reuse the host's looks, including those at the other open windows.
local C = require("./contracts")
local Kv = require("./kv")
local Hibernate = {}

local function key(window: string): string
	return "hibernate_v1:" .. C.window_name(window)
end

-- A new omp can name a session before it writes a file. Tern lets that pane
-- sleep, but then refuses to wake it: “Session file was moved or deleted”.
function Hibernate.snapshot(rows: { any }, exists: (string) -> boolean, started_s: number): { [string]: string | number }
	local states: { [string]: string | number } = {}
	for _, row in rows do
		if type(row) ~= "table" or type(row.pane) ~= "number" or row.exited ~= nil then continue end
		if row.hibernated == true then
			states[tostring(row.pane)] = "asleep"
		elseif row.can_sleep == true and not row.keep_awake and not row.working then
			local file = row.omp_session_file
			if file == nil or (type(file) == "string" and exists(file)) then
				states[tostring(row.pane)] = "ready"
				-- A sleep and an external wake can both happen between looks.
				-- Even an unchanged ready list needs the look's start time.
				states.started_s = started_s
			end
		end
	end
	return states
end

function Hibernate.publish(api: any, window: string, rows: { any }, owns: (number?) -> boolean, started_s: number)
	local name = key(window)
	local states = Hibernate.snapshot(rows, api.fs.exists, started_s)
	local old = api.kv.get(name)
	if old == nil and next(states) == nil then return end
	if not Kv.equal(old, states) and owns(nil) then
		-- Window keys are discovered at inspect time. Fence their repairs too:
		-- a successor's wake can look like a rollback of our last sleep.
		Kv.fence(api, name, owns)
		Kv.set(api, name, states)
	end
end

local function enabled(cx: any): boolean
	local ok, value = pcall(function() return cx.settings:get("hibernate.enabled") end)
	return ok and value == true
end

-- A successful command takes effect before the host's next inspect. Bridge
-- that gap in this window only, at most two looks, never a reload.
local recent: { [number]: { asleep: boolean, finished_s: number, inspected: boolean? } } = {}
local BRIDGE_S = 20
local pending: { [number]: boolean } = {}

-- Tern reports idle throughout hibernation. A different roster can send while
-- the command runs, and a poll already in progress can still list a ready pane.
function Hibernate.blocks_send(pane: number): boolean
	local change = recent[pane]
	return pending[pane] == true or (change ~= nil and change.asleep and change.finished_s + BRIDGE_S > os.time())
end

-- A disabled setting prevents new sleeps, not waking an already sleeping pane.
function Hibernate.attach(api: any, cx: any, list: { any }, locals: { [number]: boolean }?)
	if locals == nil or #list == 0 then return end
	local ok, states = pcall(api.kv.get, key(cx:window_key()))
	if not ok or type(states) ~= "table" then return end
	if next(states) == nil and next(recent) == nil then return end
	local now = os.time()
	for pane, change in recent do
		local state = states[tostring(pane)]
		-- A wake outside Simul can precede publication of the sleeping card.
		-- Host and window have different monotonic clocks. Treat a look in
		-- the same wall-clock second as the command as inconclusive.
		local woke = state == "ready" and type(states.started_s) == "number" and states.started_s > change.finished_s
		if woke or change.finished_s + BRIDGE_S <= now or (not change.asleep and state ~= "asleep") then
			recent[pane] = nil
		elseif change.asleep then
			change.inspected = state == "asleep"
		end
	end
	local on = enabled(cx)
	for _, agent in list do
		if not locals[agent.pane] or agent.parked or agent.state == "working" then continue end
		local state = states[tostring(agent.pane)]
		local change = recent[agent.pane]
		if change ~= nil then state = if change.asleep then "asleep" else nil end
		if state == "asleep" and agent.model == nil then
			agent.sleep = "asleep"
		elseif on and state == "ready" and agent.state == "idle" then
			agent.sleep = "ready"
		end
	end
end

-- A poll can yield after reading the sleeping pane. Only hand the send guard
-- to the list once dispatch actually sees that list, and the host agrees.
function Hibernate.published(agents: { any })
	if next(recent) == nil then return end
	for _, agent in agents do
		local change = recent[agent.pane]
		if change ~= nil and change.inspected and agent.sleep == "asleep" then
			recent[agent.pane] = nil
		end
	end
end

-- Running the focused-pane action would hibernate the roster, not the chat.
function Hibernate.run(api: any, cx: any, cli: string?, pane: number, wake: boolean, done: (string?) -> ())
	if cli == nil then return done("The Tern CLI is unavailable") end
	if not wake and not enabled(cx) then return done("Hibernate idle panes is off") end
	if pending[pane] then return done("A pane command is already in progress") end
	local verb = if wake then "wake" else "hibernate"
	local args = { cli, verb, tostring(pane), "--window", cx:window_key(), "--json" }
	pending[pane] = true
	local started, err = pcall(api.process.run, args, { timeout_ms = 5000 }, function(result: any)
		pending[pane] = nil
		if result.status == 0 then
			recent[pane] = { asleep = not wake, finished_s = os.time() }
			return done(nil)
		end
		local reason = string.match(result.stderr, "[^\r\n]+")
		done(if result.timed_out then "Tern timed out" else reason or "Tern could not " .. verb .. " this pane")
	end)
	if not started then
		pending[pane] = nil
		done(tostring(err))
	end
end

return Hibernate
