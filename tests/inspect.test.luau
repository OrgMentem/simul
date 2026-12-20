--!nonstrict
-- Run with: luau tests/inspect.test.luau
-- lib/inspect.luau: one `tern inspect --json` look always ends in its
-- callback. The host sets `inspect_busy` (or `watching`) before a look and
-- clears it there: a raise before the callback (kv `tern` is read first, and
-- a kv read raises while another VM rewrites kv.json) left the flag set, and
-- no look ran again until the plugin reloaded.
local Inspect = require("../lib/inspect")

local T = require("./helpers/check")
local check = T.check

-- A fake `tern`. `kv_error`: how many kv reads still raise; `answer`: what the
-- process callback gets (nil: the callback never runs).
local function fake(options)
	local api = { ran = {}, existing = options.existing or {}, kv_error = options.kv_error or 0 }
	api.kv = {
		get = function(key)
			if api.kv_error > 0 then
				api.kv_error -= 1
				error("kv.json: read failed")
			end
			return options.kv and options.kv[key]
		end,
	}
	api.fs = {
		exists = function(path)
			return api.existing[path] == true
		end,
	}
	api.getenv = function(name)
		return if name == "HOME" then "/Users/x" else nil
	end
	api.json = {
		decode = function(text)
			if text == "not json" then
				error("bad json")
			end
			return { panes = {}, text = text }
		end,
	}
	api.process = {
		run = function(argv, opts, callback)
			if options.spawn_error then
				error("cannot spawn")
			end
			table.insert(api.ran, { argv = argv, opts = opts })
			if options.answer ~= nil then
				callback(options.answer, nil)
			end
		end,
	}
	return api
end

do
	local Hibernate = require("../lib/hibernate")
	local api = fake({ existing = { ["/saved.jsonl"] = true } })
	local states = Hibernate.snapshot({
		{ pane = 1, hibernated = true, can_sleep = false },
		{ pane = 2, can_sleep = true, omp_session_file = "/saved.jsonl" },
		{ pane = 3, can_sleep = true, omp_session_file = "/missing.jsonl" },
		{ pane = 4, can_sleep = true, keep_awake = true },
		{ pane = 5, can_sleep = true, working = true },
		{ pane = 6 },
	}, api.fs.exists, 100)
	check("inspect: only a resumable pane can sleep", states["1"] == "asleep" and states["2"] == "ready"
		and not states["3"] and not states["4"] and not states["5"] and not states["6"])
	api.kv.get = function() return states end
	local function attach(settings)
		local list = { { pane = 1, state = "idle" }, { pane = 2, state = "idle" }, { pane = 3, state = "idle" } }
		Hibernate.attach(api, { settings = settings, window_key = function() return "" end }, list, { [1] = true, [2] = true })
		return list
	end
	local off = attach({ get = function() return false end })
	check("inspect: disabling hibernation still allows wake", off[1].sleep == "asleep" and off[2].sleep == nil)
	local old = attach({ get = function() error("unknown setting") end })
	check("inspect: older windows cannot request hibernation", old[2].sleep == nil)
	local on = attach({ get = function() return true end })
	check("inspect: the local eligible agent can sleep", on[2].sleep == "ready")
end

do
	local Hibernate = require("../lib/hibernate")
	local Kv = require("../lib/kv")
	local store = {}
	local api = fake({ kv = store })
	api.kv.set = function(name, states) store[name] = states end
	local owner = true
	local function owns() return owner end
	local ready = { { pane = 7, can_sleep = true } }
	Hibernate.publish(api, "other", ready, owns, 100)
	Hibernate.publish(api, "other", { { pane = 7, hibernated = true } }, owns, 100)
	owner = false
	local successor = fake({ kv = store })
	successor.kv.set = api.kv.set
	Hibernate.publish(successor, "other", ready, function() return true end, 100)
	Kv.check(api)
	local agent = { pane = 7, state = "idle" }
	Hibernate.attach(api, { window_key = function() return "other" end, settings = { get = function() return true end } }, { agent }, { [7] = true })
	check("inspect: the previous host cannot undo its successor's wake", agent.sleep == "ready")
end

do
	local Hibernate = require("../lib/hibernate")
	local store = {}
	local api = fake({ kv = store, answer = { status = 0 } })
	api.kv.set = function(name, value) store[name] = value end
	local window = { window_key = function() return "" end, settings = { get = function() return true end } }
	local function look(pane, state, started_s)
		Hibernate.publish(api, "", { { pane = pane, hibernated = state == "asleep", can_sleep = state == "ready" } },
			function() return true end, started_s)
		local agent = { pane = pane, state = "idle", model = "model from the awake list" }
		Hibernate.attach(api, window, { agent }, { [pane] = true })
		Hibernate.published({ agent })
		return agent.sleep
	end
	for _, pane in { 41, 42 } do
		local before = os.time() - 1
		Hibernate.run(api, window, "tern", pane, false, function(reason) assert(reason == nil) end)
		look(pane, "ready", before)
		check("inspect: a delayed ready look cannot release a reply", Hibernate.blocks_send(pane))
		local after = os.time() + 1
		if pane == 41 then
			look(pane, "asleep", after)
			check("inspect: the old model prevented publication of sleep", Hibernate.blocks_send(pane))
		end
		local sleep = look(pane, "ready", after + 1)
		check("inspect: a newer ready look releases replies after a wake outside Simul", sleep == "ready" and not Hibernate.blocks_send(pane))
	end
end

-- `run` through its process answer: how often `done` ran, what it got and
-- what was warned.
local function run(api)
	local result = { calls = 0, warned = {} }
	local ok, err = pcall(Inspect.run, api, 5000, function(key, ...)
		table.insert(result.warned, key)
	end, function(info)
		result.calls += 1
		result.info = info
	end)
	result.raised = not ok and tostring(err) or nil
	return result
end

-- The failure the finding names: the kv read that names the CLI raises.
do
	local api = fake({ kv_error = 1, kv = { tern = "/opt/tern" }, answer = { status = 0, stdout = "{}" } })
	local busy = true
	local got = nil
	local ok, err = pcall(Inspect.run, api, 5000, function() end, function(info)
		busy = false
		got = info
	end)
	check("a kv read that raises does not raise out of the look", ok, tostring(err))
	check("the look ends in its callback, so the busy flag clears", busy == false and got == nil)
	check("no process ran for it", #api.ran == 0)
	local second = run(api)
	check("the next look runs", second.calls == 1 and #api.ran == 1 and second.info ~= nil and second.raised == nil)
end

do
	local result = run(fake({ kv_error = 1 }))
	check("the callback runs once, with nil, and the failure is logged", result.calls == 1 and result.info == nil and result.warned[1] == "cli-lookup", table.concat(result.warned, ","))
end

-- The CLI: kv `tern`, else the first place that exists.
do
	local api = fake({ kv = { tern = "/opt/tern" }, answer = { status = 0, stdout = "{}" } })
	local result = run(api)
	check("kv `tern` names the CLI", api.ran[1].argv[1] == "/opt/tern" and api.ran[1].argv[2] == "inspect" and api.ran[1].argv[3] == "--json" and result.calls == 1)
	check("the look has the timeout", api.ran[1].opts.timeout_ms == 5000)
	check("the answer is decoded", result.info ~= nil and result.info.text == "{}")
	local path = fake({ existing = { ["/Users/x/.local/bin/tern"] = true, ["/usr/bin/tern"] = true }, answer = { status = 0, stdout = "{}" } })
	run(path)
	check("else the first place that exists, the home's before the system's", path.ran[1].argv[1] == "/Users/x/.local/bin/tern", path.ran[1] and path.ran[1].argv[1])
	local none = run(fake({}))
	check("no CLI anywhere: nil, said once by key", none.calls == 1 and none.info == nil and none.warned[1] == "cli")
	check("kv `tern` that is empty is ignored", Inspect.cli(fake({ kv = { tern = "" }, existing = { ["/usr/bin/tern"] = true } })) == "/usr/bin/tern")
end

-- Every other failure ends in the callback as well.
do
	local spawn = run(fake({ kv = { tern = "/opt/tern" }, spawn_error = true }))
	check("a spawn that raises ends in nil", spawn.calls == 1 and spawn.info == nil and spawn.warned[1] == "inspect-spawn" and spawn.raised == nil)
	local failed = run(fake({ kv = { tern = "/opt/tern" }, answer = { status = 1, stdout = "", stderr = "boom" } }))
	check("a failed look ends in nil", failed.calls == 1 and failed.info == nil and failed.warned[1] == "inspect")
	local json = run(fake({ kv = { tern = "/opt/tern" }, answer = { status = 0, stdout = "not json" } }))
	check("an answer that is no JSON ends in nil", json.calls == 1 and json.info == nil and json.warned[1] == "inspect-json")
	local pending = run(fake({ kv = { tern = "/opt/tern" } }))
	check("a look that has no answer yet has not called back", pending.calls == 0 and pending.raised == nil)
end

T.done()
