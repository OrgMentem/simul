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
	local api = fake({})
	local states = Hibernate.snapshot({
		{ pane = 1, hibernated = true },
		{ pane = 2, can_sleep = true },
		{ pane = 3, hibernated = true, exited = 0 },
		{ pane = 4 },
	})
	check("inspect: only a sleeping pane is noted", states["1"] == "asleep" and not states["2"] and not states["3"] and not states["4"])
	api.kv.get = function() return states end
	local list = { { pane = 1, state = "idle", model = "the frozen dock's model" }, { pane = 2, state = "idle" } }
	Hibernate.attach(api, { window_key = function() return "" end }, list, { [1] = true, [2] = true })
	check("inspect: the local sleeping agent shows asleep", list[1].sleep == "asleep" and list[2].sleep == nil)
	local remote = { { pane = 1, state = "idle" } }
	Hibernate.attach(api, { window_key = function() return "" end }, remote, { [2] = true })
	check("inspect: another window's pane is not marked", remote[1].sleep == nil)
	Hibernate.woke(1, os.time())
	local woken = { { pane = 1, state = "idle" } }
	Hibernate.attach(api, { window_key = function() return "" end }, woken, { [1] = true })
	check("inspect: a pane Simul woke is awake before the host's next look", woken[1].sleep == nil)
	Hibernate.woke(1, os.time())
	local asleep_states = states
	states = {}
	Hibernate.attach(api, { window_key = function() return "" end }, { { pane = 1, state = "idle" } }, { [1] = true })
	states = asleep_states
	local again = { { pane = 1, state = "idle" } }
	Hibernate.attach(api, { window_key = function() return "" end }, again, { [1] = true })
	check("inspect: a pane that sleeps again after a look had it awake shows asleep", again[1].sleep == "asleep")
	Hibernate.woke(1, os.time() - 60)
	Hibernate.attach(api, { window_key = function() return "" end }, woken, { [1] = true })
	check("inspect: a later look counts again", woken[1].sleep == "asleep")
	local why
	local waker = fake({ answer = { status = 1, stderr = "tern wake: Nothing resumes its program\n" } })
	Hibernate.wake(waker, "w2", "/bin/tern", 9, function(reason) why = reason end)
	check("inspect: a wake names the pane and its window, and gives Tern's reason", table.concat(waker.ran[1].argv, " ") == "/bin/tern wake 9 --window w2 --json"
		and why == "Nothing resumes its program")
	local high = fake({ answer = { status = 0, stdout = "{}", stderr = "" } })
	Hibernate.wake(high, "", "/bin/tern", 2 ^ 52 + 0x100000 * 2 ^ 20 + 1, function() end)
	check("inspect: a wake gives Tern the daemon's own number of a pane past connection 2^20", high.ran[1].argv[3] == "4503599627370497", high.ran[1].argv[3])
end

-- The wake for an act that needs a live omp: Tern takes it, the pane's program
-- draws, then the outline of Simul's extension is a new one.
do
	local Hibernate = require("../lib/hibernate")
	local RC = require("../lib/rewind_card")
	local read_outline = RC.read_outline
	local outline: any = nil
	RC.read_outline = function() return outline, nil end
	-- `wake`: what `tern wake` ends with; `hibernated`: what a look says of the
	-- pane (nil: the answer lacks it).
	local function world(wake, hibernated)
		local api = fake({})
		api.answer = { wake = wake, hibernated = hibernated }
		api.fs.read = function() error("no feed") end
		api.json.decode = function(text)
			if text == "null" then return nil end
			return { panes = { { pane = 8, hibernated = false }, if api.answer.hibernated ~= nil then { pane = 9, hibernated = api.answer.hibernated } else nil } }
		end
		api.process.run = function(argv, _opts, callback)
			table.insert(api.ran, argv[2])
			callback(if argv[2] == "wake" then api.answer.wake else { status = 0, stdout = "{}" }, nil)
		end
		return api
	end
	local taken = { status = 0, stdout = "" }
	local now = os.time()
	local function step(api, wake, at, listed)
		return Hibernate.step(api, "w2", "/bin/tern", 9, "s1", wake, at, listed ~= false)
	end

	local api, wake = world(taken, true), {}
	check("wake: the first look starts it", step(api, wake, now) == nil and table.concat(api.ran, " ") == "wake")
	outline = { at = now + 100 }
	step(api, wake, now + 1)
	check("wake: it waits while Tern shows the frozen screen, an outline or not", step(api, wake, now + 2) == nil and table.concat(api.ran, " ") == "wake inspect inspect")
	api.answer.hibernated = false
	outline = { at = now - 100 }
	step(api, wake, now + 3)
	wake.drew = now + 3
	check("wake: the outline of the omp that was stopped does not count", step(api, wake, now + 4) == nil)
	outline = { at = now + 4 }
	check("wake: a new outline ends it", step(api, wake, now + 5) == "ready")

	api, wake, outline = world(taken, false), {}, nil
	step(api, wake, now)
	step(api, wake, now + 1)
	wake.drew = now + 1
	check("wake: an omp without the extension is ready soon after it drew", step(api, wake, now + 2) == nil and step(api, wake, now + 1 + Hibernate.FEED_S) == "ready")

	local refusal = { status = 1, stderr = "Nothing resumes its program\n" }
	api, wake = world(refusal, true), {}
	step(api, wake, now)
	step(api, wake, now + 1)
	local status, why = step(api, wake, now + 2)
	check("wake: a refusal ends it with Tern's reason", status == "failed" and why == "the agent did not wake: Nothing resumes its program", tostring(why))
	api, wake = world(refusal, false), {}
	step(api, wake, now)
	step(api, wake, now + 1)
	check("wake: a refusal for a pane that is awake already is none", step(api, wake, now + 1 + Hibernate.FEED_S + 1) == "ready")
	api, wake = world(taken, nil), {}
	step(api, wake, now)
	step(api, wake, now + 1)
	check("wake: a pane Tern does not name is not taken as awake", wake.drew == nil and step(api, wake, now + RC.WAKE_S) == nil)
	check("wake: a wake with no end fails", step(api, wake, now + RC.WAKE_S + 1) == "failed")

	-- The list has the pane awake; the host's look can miss a new sleep.
	api, wake = world(taken, false), {}
	check("wake: a pane that is awake is only looked at", step(api, wake, now + 2, false) == nil and step(api, wake, now + 3, false) == "ready" and table.concat(api.ran, " ") == "inspect")
	api, wake = world(taken, true), {}
	Hibernate.woke(9, now)
	step(api, wake, now + 4, false)
	check("wake: a pane that sleeps unlisted wakes, and the list may say so", table.concat(api.ran, " ") == "inspect wake" and not Hibernate.unsure(9, now + 4)
		and step(api, wake, now + 5, false) == nil)
	Hibernate.woke(9, now)
	-- A CLI that is missing (`cli` nil), raises at every run (`answer`
	-- "raises"), or whose first `fails` looks end without an answer. `omp`: the
	-- pid and the pane of the extension's feed at each `ps`, the last for all
	-- later ones; false: that omp does not run; nil: there is no feed.
	-- Returns the end, after how many seconds, why, and the commands run.
	local function blind(cli, omp, fails, answer, hibernated)
		local dark, state = world(answer, hibernated), {}
		local run, decode, looks, probes = dark.process.run, dark.json.decode, 0, 0
		local function feed() return omp[math.min(probes + 1, #omp)] end
		if omp ~= nil then dark.fs.read = function() return "feed" end end
		dark.json.decode = function(text)
			if text ~= "feed" then return decode(text) end
			return { pid = if feed() then feed()[1] else 42, pane = if feed() then feed()[2] else 9 }
		end
		dark.process.run = function(argv, opts, callback)
			if argv[1] == "/bin/ps" then
				local runs = feed()
				probes += 1
				return callback({ status = if runs then 0 else 1, stdout = "" }, nil)
			end
			assert(argv[1] == "/bin/tern")
			if argv[2] == "inspect" then looks += 1 end
			if answer == "raises" or argv[2] == "inspect" and looks <= fails then
				table.insert(dark.ran, argv[2])
				if answer == "raises" then error("cannot spawn") end
				return callback({ status = nil, timed_out = true }, nil)
			end
			return run(argv, opts, callback)
		end
		for s = 0, 16 do
			if state.ran ~= nil then state.ran = os.time() - s end
			local status, why = Hibernate.step(dark, "w2", cli, 9, "s1", state, now + s, false)
			if status ~= nil then return status, s, why, dark.ran end
		end
		return nil, nil, nil, dark.ran
	end
	local silent = { status = nil, timed_out = true }
	local here, gone = { { 42, 9 } }, { false }
	for name, case in { ["is missing"] = { nil, "raises" }, ["does not start"] = { "/bin/tern", "raises" }, ["does not answer"] = { "/bin/tern", silent }, ["fails only its looks"] = { "/bin/tern", taken } } do
		local ended, after = blind(case[1], here, 99, case[2])
		check("wake: with a CLI that " .. name .. " an omp that keeps running is awake", ended == "ready" and after > 8 and after < 14, tostring(after))
		for what, omp in { ["in no feed"] = {}, ["stopped"] = gone, ["stopping"] = { { 42, 9 }, { 42, 9 }, false }, ["resumed anew"] = { { 42, 9 }, { 43, 9 } }, ["in another pane"] = { { 42, 8 } } } do
			local failed, _, why = blind(case[1], if what == "in no feed" then nil else omp, 99, case[2])
			-- A wake that Tern took goes on until its own limit.
			check("wake: with a CLI that " .. name .. " an omp " .. what .. " is not",
				if case[2] == taken then failed == nil else failed == "failed" and string.find(why or "", "^the agent did not wake: ") ~= nil, tostring(failed) .. " " .. tostring(why))
		end
	end
	local ended, _, reason, ran = blind("/bin/tern", gone, 1, taken, true)
	check("wake: a pane that sleeps wakes after a look that failed", ended == nil and ran[1] == "inspect" and ran[2] == "wake" and ran[3] == "inspect")
	ended, _, reason, ran = blind("/bin/tern", here, 1, refusal, false)
	check("wake: a pane that is awake goes on after a look that failed", ended == "ready" and table.concat(ran, " ") == "inspect wake inspect", table.concat(ran, " "))
	ended, _, reason = blind("/bin/tern", here, 1, refusal, true)
	check("wake: a pane that Tern has asleep is never taken as awake", ended == "failed" and reason == "the agent did not wake: Nothing resumes its program", reason)
	Hibernate.woke(9, 0)
	check("wake: an agent idle for less than Tern's shortest wait is awake, a longer one may not be", not Hibernate.unsure(9, now, now - 40)
		and Hibernate.unsure(9, now, now - 60) and not Hibernate.unsure(9, now, nil))
	Hibernate.woke(9, now)
	check("wake: the host's look counts again later", Hibernate.unsure(9, now + 20) and not Hibernate.unsure(9, now + 21))
	RC.read_outline = read_outline
end

do
	local Hibernate = require("../lib/hibernate")
	local Kv = require("../lib/kv")
	local store = {}
	local api = fake({ kv = store })
	api.kv.set = function(name, states) store[name] = states end
	local owner = true
	local function owns() return owner end
	Hibernate.publish(api, "other", { { pane = 7, hibernated = true } }, owns)
	owner = false
	local successor = fake({ kv = store })
	successor.kv.set = api.kv.set
	Hibernate.publish(successor, "other", { { pane = 7 } }, function() return true end)
	Kv.check(api)
	local agent = { pane = 7, state = "idle" }
	Hibernate.attach(api, { window_key = function() return "other" end }, { agent }, { [7] = true })
	check("inspect: the previous host cannot undo its successor's wake", agent.sleep == nil)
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
