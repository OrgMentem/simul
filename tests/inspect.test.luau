--!nonstrict
-- Run with: luau tests/inspect.test.luau
-- lib/inspect.luau: one `tern inspect --json` look always ends in its
-- callback. The host sets `inspect_busy` (or `watching`) before a look and
-- clears it there: a raise before the callback (kv `tern` is read first, and
-- a kv read raises while another VM rewrites kv.json) left the flag set, and
-- no look ran again until the plugin reloaded.
local Inspect = require("../lib/inspect")

local failures = 0
local function check(name: string, ok: boolean, detail: string?)
	if ok then
		print("ok   " .. name)
	else
		failures += 1
		print("FAIL " .. name .. (if detail then ": " .. detail else ""))
	end
end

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

if failures > 0 then
	error(string.format("%d check(s) failed", failures))
end
