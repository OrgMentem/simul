--!nonstrict
-- Run with: luau tests/publish.test.luau
-- publish.channel (the atomic write of attention.json, one in flight, sends
-- coalesced into the latest payload, a timeout, a late callback that leaves a
-- newer write alone) and publish.dir (the same order as the SketchyBar item
-- and the hotkey) on a fake `tern`. The fake spawn keeps the callback; the
-- test calls it when the shell would have ended.
local T = require("./helpers/check")
local check = T.check

local clock = 1000
local kv: { [string]: any } = {}
local env: { [string]: string } = {}
local existing: { [string]: boolean } = {}
local runs: { { argv: { string }, opts: any, cb: (any, any) -> () } } = {}
local warns, infos = 0, 0
local spawn_fails = false

local function reset()
	clock = 1000
	kv, env, existing = {}, {}, {}
	runs = {}
	warns, infos = 0, 0
	spawn_fails = false
end

local fake = {
	now = function()
		return clock
	end,
	kv = {
		get = function(key: string)
			return kv[key]
		end,
	},
	getenv = function(name: string)
		return env[name]
	end,
	fs = {
		exists = function(path: string)
			return existing[path] == true
		end,
	},
	process = {
		run = function(argv: { string }, opts: any, cb: (any, any) -> ())
			if spawn_fails then
				error("cannot spawn")
			end
			table.insert(runs, { argv = argv, opts = opts, cb = cb })
		end,
	},
	json = {
		encode = function(value: any)
			return tostring(value)
		end,
	},
	log = {
		warn = function(...)
			warns += 1
		end,
		info = function(...)
			infos += 1
		end,
	},
}

local publish = require("../lib/publish")
-- A module has its own globals: the fake goes where publish looks for `tern`.
getfenv(publish.channel).tern = fake

-- The shell gets the folder, the tmp file, the final path and the payload
-- on stdin. Only a successful write can start the separate trigger.
local function body_of(run): string?
	return run.opts.stdin
end
local function done(run, status: number?)
	run.cb({ status = status or 0, stdout = "", stderr = "" }, nil)
end

-- (a) sends made while a write is in flight become one write of the last.
reset()
local ch = publish.channel()
ch.send("/d", "A")
check("a: the first send runs at once", #runs == 1 and body_of(runs[1]) == "A")
ch.send("/d", "B")
ch.send("/d", "C")
check("a: sends while busy start no second run", #runs == 1)
done(runs[1])
check("a: after the callback exactly one more run", #runs == 2)
check("a: that run writes the last payload", runs[2] ~= nil and body_of(runs[2]) == "C")
check("a: the final path reaches the shell", runs[1].argv[5] == "/d" and runs[1].argv[7] == "/d/attention.json")
done(runs[2])
check("a: nothing is left to write", #runs == 2)

-- (b) a write with no answer counts as ended after the timeout; its late
-- callback leaves the newer write's busy flag alone.
reset()
ch = publish.channel()
ch.send("/d", "A")
clock += runs[1].opts.timeout_ms + require("../lib/deadline").MARGIN_MS + 999
ch.send("/d", "B")
check("b: just inside the timeout the send waits", #runs == 1)
clock += 2
ch.send("/d", "D")
check("b: after the timeout the next send runs", #runs == 2 and body_of(runs[2]) == "D")
done(runs[1]) -- A answers late
ch.send("/d", "E")
check("b: a late callback does not clear the newer write", #runs == 2)
done(runs[2])
check("b: the newer write's callback releases the channel", #runs == 3 and body_of(runs[3]) == "E")

-- (c) exit 1 (the write or the move failed): warned, the channel free again.
-- The shell removes its own tmp file (tests/publish.test.sh).
reset()
ch = publish.channel()
ch.send("/d", "A")
check("c: the tmp file is in the final file's folder", string.match(runs[1].argv[6], "^/d/%.attention%.json%.%d+%.%d+%.tmp$") ~= nil)
done(runs[1], 1)
check("c: a failed write warns", warns == 1)
ch.send("/d", "B")
check("c: the channel is free after a failed move", #runs == 2)

-- (d) Only successful writes trigger the bar. Its callback never holds or
-- releases a write, and a refused trigger is said once per channel.
reset()
kv.sketchybar = "/x/sketchybar"
ch = publish.channel()
ch.send("/d", "A")
ch.send("/d", "B")
done(runs[1], -1)
check("d: a failed write skips the trigger and starts the next write", #runs == 2 and body_of(runs[2]) == "B" and warns == 1)
done(runs[2])
check("d: the bar gets the event", table.concat(runs[3].argv, " ") == "/x/sketchybar --trigger simul_changed" and body_of(runs[3]) == nil)
ch.send("/d", "C")
check("d: the next write starts while the trigger waits", #runs == 4 and body_of(runs[4]) == "C")
done(runs[3], 1)
ch.send("/d", "D")
check("d: the trigger callback does not release a write", #runs == 4)
done(runs[4])
done(runs[5], 1)
check("d: a refused trigger is logged once", infos == 1 and warns == 1, tostring(infos))
check("d: the pending write runs without waiting for the trigger", #runs == 6 and body_of(runs[6]) == "D")

-- (e) a spawn that raises frees the channel.
reset()
ch = publish.channel()
spawn_fails = true
ch.send("/d", "A")
check("e: a failed spawn warns", warns == 1)
spawn_fails = false
ch.send("/d", "B")
check("e: the next send runs at once", #runs == 1 and body_of(runs[1]) == "B")

-- The spawn carries the timeout the channel counts on.
reset()
ch = publish.channel()
ch.send("/d", "A")
check("the run has a timeout of 5 s", runs[1].opts.timeout_ms == 5000)

-- (f) publish.dir: kv export_dir, then XDG_STATE_HOME, then HOME.
reset()
env.HOME = "/home/u"
check("f: HOME is the last default", publish.dir() == "/home/u/.local/state/simul")
env.XDG_STATE_HOME = "/xdg"
check("f: XDG_STATE_HOME beats HOME", publish.dir() == "/xdg/simul")
env.XDG_STATE_HOME = ""
check("f: an empty XDG_STATE_HOME is ignored", publish.dir() == "/home/u/.local/state/simul")
env.XDG_STATE_HOME = "/xdg"
kv.export_dir = "/custom"
check("f: kv export_dir beats both", publish.dir() == "/custom")
kv.export_dir = ""
check("f: an empty export_dir is ignored", publish.dir() == "/xdg/simul")

-- publish.sketchybar: kv, then the first Homebrew path that exists.
reset()
check("sketchybar: none found is nil", publish.sketchybar() == nil)
existing["/usr/local/bin/sketchybar"] = true
check("sketchybar: the Intel path", publish.sketchybar() == "/usr/local/bin/sketchybar")
existing["/opt/homebrew/bin/sketchybar"] = true
check("sketchybar: Apple silicon first", publish.sketchybar() == "/opt/homebrew/bin/sketchybar")
kv.sketchybar = "/x/sketchybar"
check("sketchybar: kv beats both", publish.sketchybar() == "/x/sketchybar")

T.done()
