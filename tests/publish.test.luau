--!nonstrict
-- Run with: luau tests/publish.test.luau
-- publish.channel (the atomic write of attention.json, one in flight, sends
-- coalesced into the latest payload, a timeout, a late callback that leaves a
-- newer write alone) and publish.dir (the same order as the SketchyBar item
-- and the hotkey) on a fake `tern`. The fake spawn keeps the callback; the
-- test calls it when the shell would have ended.
local failures = 0
local function check(name: string, ok: boolean, detail: string?)
	if ok then
		print("ok   " .. name)
	else
		failures += 1
		print("FAIL " .. name .. (if detail then ": " .. detail else ""))
	end
end

local clock = 1000
local kv: { [string]: any } = {}
local env: { [string]: string } = {}
local existing: { [string]: boolean } = {}
local runs: { { argv: { string }, opts: any, cb: (any, any) -> () } } = {}
local removed: { string } = {}
local written: { [string]: string } = {}
local warns, infos = 0, 0
local spawn_fails = false
local write_fails = false

local function reset()
	clock = 1000
	kv, env, existing = {}, {}, {}
	runs, removed, written = {}, {}, {}
	warns, infos = 0, 0
	spawn_fails, write_fails = false, false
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
		mkdir = function(_path: string) end,
		write = function(path: string, text: string)
			if write_fails then
				error("disk full")
			end
			written[path] = text
		end,
		remove = function(path: string)
			table.insert(removed, path)
		end,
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

local publish = require("../publish")
-- A module has its own globals: the fake goes where publish looks for `tern`.
getfenv(publish.channel).tern = fake

local function body_of(run): string?
	return written[run.argv[5]]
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
check("a: the final path and the event reach the shell", runs[1].argv[6] == "/d/attention.json" and runs[1].argv[8] == publish.EVENT)
done(runs[2])
check("a: nothing is left to write", #runs == 2)

-- (b) a write with no answer counts as ended after the timeout; its late
-- callback leaves the newer write's busy flag alone.
reset()
ch = publish.channel()
ch.send("/d", "A")
clock += 5999
ch.send("/d", "B")
check("b: just inside the timeout the send waits", #runs == 1)
clock += 2 -- 6001 ms since A
ch.send("/d", "D")
check("b: after the timeout the next send runs", #runs == 2 and body_of(runs[2]) == "D")
done(runs[1]) -- A answers late
ch.send("/d", "E")
check("b: a late callback does not clear the newer write", #runs == 2)
done(runs[2])
check("b: the newer write's callback releases the channel", #runs == 3 and body_of(runs[3]) == "E")

-- (c) exit 1 (the move failed): warned, the tmp file removed, the channel
-- free again.
reset()
ch = publish.channel()
ch.send("/d", "A")
local tmp = runs[1].argv[5]
done(runs[1], 1)
check("c: a failed move removes the tmp file", removed[1] == tmp)
check("c: a failed move warns", warns == 1)
ch.send("/d", "B")
check("c: the channel is free after a failed move", #runs == 2)

-- (d) exit 2 (SketchyBar did not take the trigger) is said once per channel.
reset()
ch = publish.channel()
ch.send("/d", "A")
done(runs[1], 2)
ch.send("/d", "B")
done(runs[2], 2)
check("d: a refused trigger is logged once", infos == 1, tostring(infos))
check("d: a refused trigger keeps the tmp file (it was moved)", #removed == 0)

-- (e) a spawn that raises frees the channel and removes the tmp file.
reset()
ch = publish.channel()
spawn_fails = true
ch.send("/d", "A")
check("e: a failed spawn warns", warns == 1)
check("e: a failed spawn removes the tmp file", #removed == 1)
spawn_fails = false
ch.send("/d", "B")
check("e: the next send runs at once", #runs == 1 and body_of(runs[1]) == "B")

-- (e2) a write that raises starts no run, removes the tmp file and frees the
-- channel.
reset()
ch = publish.channel()
write_fails = true
ch.send("/d", "A")
check("e2: a failed write starts no run", #runs == 0 and warns == 1)
check("e2: a failed write removes the tmp file", #removed == 1)
write_fails = false
ch.send("/d", "B")
check("e2: the next send runs", #runs == 1)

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

if failures > 0 then
	error(string.format("%d check(s) failed", failures))
end
