--!strict
-- Only `tern inspect` distinguishes a sleeping chat from an omp whose surface
-- Tern lost. Reuse the host's looks, including those at the other open windows.
-- Tern sleeps and wakes panes itself (Settings › Agents › Hibernation): a
-- reply through `cx.agents:ask` wakes the pane and waits for it, and opening
-- the pane wakes it too. Cards do not say which panes sleep (user,
-- 2026-12-23): Simul wakes one itself for what needs a live omp, a rewind
-- from its card (lib/rewind_card.luau) and the acts of lib/actions.luau
-- `needs_wake` (`step`), and says so at the control while it waits.
local C = require("./contracts")
local Kv = require("./kv")
local require = require("./once")(function(path: string): any return (require(path)) end)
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

-- Tern hibernates a pane by itself only after a minute idle or more, by its
-- settings; a little less, as the two count from different moments.
Hibernate.IDLE_S = 50

-- Whether `pane`, idle `since` then, may sleep though the list has it awake:
-- it was idle long enough since the host's last look, or Simul woke it so
-- lately that the list calls it awake whatever that look says. An act that
-- needs a live omp then looks for itself (`step`): the frozen screen can
-- still show omp's composer, and Tern drops what goes there.
function Hibernate.unsure(pane: number, now: number, since: number?): boolean
	local at = woken[pane]
	return (at ~= nil and now - at <= WOKEN_S) or (since ~= nil and now - since >= Hibernate.IDLE_S)
end

-- Asks Tern to wake `pane` of window `window` (its key). `done` gets nil once Tern took it
-- (its program is still starting then), or why it did not. Tern's palette
-- action wakes the focused pane only, so this goes through the CLI.
function Hibernate.wake(api: any, window: string, cli: string, pane: number, done: (string?) -> ())
	local id = require("./jump").cli_pane(pane)
	if id == nil then return done("the agent is on another host") end
	api.process.run({ cli, "wake", id, "--window", window, "--json" }, { timeout_ms = 5000 }, function(result: any)
		if result.status == 0 then return done(nil) end
		local reason = if type(result.stderr) == "string" then string.match(result.stderr, "[^\r\n]+") else nil
		done(if result.timed_out then "Tern did not answer" elseif reason ~= nil then (string.gsub(reason, "^tern wake: ", "")) else "Tern could not wake the pane")
	end)
end

-- How long an omp whose program drew may take to write Simul's outline; one
-- without Simul's extension never does.
Hibernate.FEED_S = 4

-- Longer than Tern takes to stop the program of a pane it hibernates: 4 s after
-- it asks and 4 s after SIGTERM; then it kills it or leaves the pane awake. So
-- one that ran this long ago and still runs is awake.
Hibernate.STOP_S = 10

-- Whether `pane` still sleeps or wakes in a `tern inspect --json` answer; nil
-- when the answer does not hold the pane.
function Hibernate.asleep(info: any, pane: number): boolean?
	for _, row in if type(info) == "table" and type(info.panes) == "table" then info.panes else {} do
		if type(row) == "table" and row.pane == pane then return row.hibernated == true end
	end
	return nil
end

-- One look at the wake of `pane` for an act that types into omp or clicks in
-- its transcript; the first starts it, with its state in `wake`. Until the
-- resumed program drew, Tern shows the frozen screen, which drops both, and
-- only `tern inspect` tells the two apart. Then the act waits for the outline
-- of Simul's extension too, so its feed can confirm a command. A refused wake
-- fails only while the pane still sleeps: it may have woken by itself. A pane
-- the list does not call asleep (`listed` false) is looked at first, and
-- woken unless it is awake. When Tern's CLI is missing (`cli` nil) or does not
-- answer the look after the wake either, the omp of the extension's feed
-- decides: Tern stops the program of a pane it hibernates, so the pane where
-- the same one runs for STOP_S is awake (the session can run in another pane).
function Hibernate.step(api: any, window: string, cli: string?, pane: number, session: string?, wake: any, now: number, listed: boolean): (string?, string?)
	local RC = require("./rewind_card")
	local function look(done: (asleep: boolean?) -> ())
		local started = cli ~= nil and pcall(api.process.run, { cli, "inspect", "--window", window, "--json" }, { timeout_ms = 5000 }, function(result: any)
			local ok, info = pcall(api.json.decode, if result.status == 0 then result.stdout else "null")
			done(if ok then Hibernate.asleep(info, pane) else nil)
		end)
		if not started then done(nil) end
	end
	if wake.at == nil then
		wake.at = now
		local function begin()
			RC.begin_wake(api, wake, session, function(done: (string?) -> ())
				if cli == nil then
					done("the host half has not found the Tern CLI")
				elseif not pcall(Hibernate.wake, api, window, cli, pane, done) then
					done("Tern's CLI did not run")
				end
			end)
		end
		if listed then
			begin()
			return nil, nil
		end
		look(function(asleep: boolean?)
			if asleep == false then
				wake.awake = true
				return
			end
			-- The list may show the sleep again, and the card that it wakes.
			woken[pane] = nil
			begin()
		end)
		return nil, nil
	end
	if wake.awake then
		return "ready", nil
	elseif wake.drew ~= nil then
		local data = RC.read_outline(api, session)
		if (data ~= nil and (wake.since == nil or data.at >= wake.since)) or now - wake.drew >= Hibernate.FEED_S then
			Hibernate.woke(pane, now)
			return "ready", nil
		end
		return nil, nil
	elseif wake.refused ~= nil then
		return "failed", "the agent did not wake: " .. wake.refused
	elseif now - wake.at > RC.WAKE_S then
		return "failed", "the agent did not wake: open its pane"
	elseif wake.finished and not wake.looking then
		wake.looking = true
		local why = wake.why
		look(function(asleep: boolean?)
			if asleep == false then
				wake.looking, wake.drew = false, os.time()
				return
			elseif asleep or wake.omp == nil then
				wake.looking, wake.refused = false, why
				return
			end
			RC.running(api, session, function(pid: number?, at: number?)
				wake.looking = false
				if pid ~= wake.omp or at ~= pane then
					wake.refused = why
				elseif os.time() - wake.ran >= Hibernate.STOP_S then
					wake.awake = true
				end
			end)
		end)
	end
	return nil, nil
end

-- Whether the host's last look has `pane` asleep.
function Hibernate.listed_asleep(api: any, cx: any, pane: number): boolean
	local ok, states = pcall(api.kv.get, key(cx:window_key()))
	return ok and type(states) == "table" and states[tostring(pane)] == "asleep"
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
