--!nonstrict
-- Run with: luau tests/gateway.test.luau
-- The classifier's omp child (lib/gateway.luau) against a fake Tern: no omp
-- runs. The fake child records what is written to it; a test answers by
-- calling its stdout callback with reply lines, ends it with its exit
-- callback, and runs the timers by hand. The clock is the module's `os.time`.
local Gateway = require("../lib/gateway")
local C = require("../lib/contracts")
local json = require("./helpers/json")
local T = require("./helpers/check")
local check = T.check

local decode = json.decode

-- Pure parts -------------------------------------------------------------------

do
	check("object_of: a plain JSON object", (Gateway.object_of('{"requests":[]}', decode) or {}).requests ~= nil)
	check("object_of: in a code fence", (Gateway.object_of('```json\n{"requests":[],"waits":[]}\n```', decode) or {}).waits ~= nil)
	check("object_of: in prose, between its outermost braces", (Gateway.object_of('Here it is:\n{"a":{"b":1}}\nDone.', decode) or {}).a ~= nil)
	check("object_of: an array is no object", Gateway.object_of("[1, 2]", decode) == nil)
	check("object_of: cut-off JSON is none", Gateway.object_of('{"requests": [{"quote": "x",', decode) == nil)
	check("object_of: no text is none", Gateway.object_of(nil, decode) == nil)

	local function frame(status: number, body: string): any
		return decode('{"id":1,"status":' .. status .. ',"body":' .. body .. "}")
	end
	local ok = Gateway.result_of(frame(200, '{"model":"x/y","choices":[{"message":{"content":"{\\"requests\\":[]}"}}],"usage":{"completion_tokens":7}}'), decode)
	check("result_of: an answer keeps the object, the model and the usage", ok.error == nil and ok.via == "omp" and ok.model == "x/y" and ok.answer ~= nil and ok.usage.completion_tokens == 7)
	local prose = Gateway.result_of(frame(200, '{"choices":[{"message":{"content":"I cannot."}}]}'), decode)
	check("result_of: text with no object is `output`", prose.kind == "output" and prose.answer == nil)
	check("result_of: no choices is `output`", Gateway.result_of(frame(200, "{}"), decode).kind == "output")
	local missing = Gateway.result_of(frame(404, '{"error":{"message":"No available model matches \\"a/b\\""}}'), decode)
	check("result_of: 404 is `model`, with omp's message", missing.kind == "model" and string.find(missing.error, "status 404: No available model", 1, true) ~= nil)
	local refused = Gateway.result_of(frame(400, '{"error":{"message":"SECRET quoted by the provider"}}'), decode)
	check("result_of: 400 is `model`, by its number only (a provider's message can quote the request)", refused.kind == "model" and refused.error == "omp answered status 400")
	local down = Gateway.result_of(frame(503, '{"error":{"message":"SECRET upstream text"}}'), decode)
	check("result_of: another status is `transport`, by its number only", down.kind == "transport" and down.error == "omp answered status 503")

	local h = { timeouts = 0 }
	local h1, s1 = Gateway.health_after(h, "timeout", 100)
	local h2, s2 = Gateway.health_after(h1, "timeout", 101)
	local h3, s3 = Gateway.health_after(h2, "timeout", 102)
	check("health_after: two timeouts rest nothing; the third rests the classifier", not s1 and not s2 and s3 and h3.pause_until == 102 + Gateway.PAUSE_S and h3.timeouts == 0)
	local reset = Gateway.health_after(Gateway.health_after(h1, nil, 101), "timeout", 102)
	check("health_after: an answer ends a run of timeouts", reset.timeouts == 1 and reset.pause_until == nil)
	local _, transport = Gateway.health_after(h, "transport", 100)
	local _, model = Gateway.health_after(h, "model", 100)
	local _, output = Gateway.health_after(h, "output", 100)
	check("health_after: a transport failure rests at once; a refused model or no object rests nothing", transport and not model and not output)

	local was = { bin = "/omp", version = "19.3.0", config = "a" }
	check("changed: another binary or config", Gateway.changed(was, { bin = "/other", version = "19.3.0", config = "a" }) and Gateway.changed(was, { bin = "/omp", version = "19.3.0", config = "b" }))
	check("changed: a version only when both are known", Gateway.changed(was, { bin = "/omp", version = "19.4.0", config = "a" })
		and not Gateway.changed(was, { bin = "/omp", config = "a" }) and not Gateway.changed({ bin = "/omp", config = "a" }, was))

	local on = { ["/opt/tools/omp"] = true, ["/usr/bin/omp"] = true }
	check("find_on: the first omp on PATH, absolute folders only", Gateway.find_on("bin:/usr/local/bin:/opt/tools:/usr/bin", function(p) return on[p] == true end) == "/opt/tools/omp"
		and Gateway.find_on("/nowhere", function(p) return on[p] == true end) == nil and Gateway.find_on(nil, function() return true end) == nil)
end

-- The child --------------------------------------------------------------------

-- Wall time (`os.time`, for `pause_until`) and Tern's monotonic clock (the rest
-- itself) move together, except where a test sets the wall clock back.
local now = 1000000
local mono = 5000
local function advance(seconds: number)
	now += seconds
	mono += seconds * 1000
end
local timers: { any } = {}
local spawned: { any } = {}
local files: { [string]: string } = { ["/home/.omp/agent/config.yml"] = "modelRoles: {}" }
local vars = { HOME = "/home", PATH = "/usr/bin:/bin" }
local encoded: { any } = {}
local fake_write_fails = 0
local fake_spawn_fails = 0
local fake_encode_fails = 0

local function new_child(argv: { string }, opts: any)
	if fake_spawn_fails > 0 then
		fake_spawn_fails -= 1
		error("exec format error")
	end
	local child = { argv = argv, opts = opts, lines = {}, killed = false, pid = #spawned + 100 }
	function child:write(line: string)
		if fake_write_fails > 0 then
			fake_write_fails -= 1
			error("stdin closed")
		end
		table.insert(self.lines, line)
	end
	function child:close_stdin() end
	function child:kill(signal)
		-- The fake provider refuses a graceful stop while a request hangs.
		if signal == "kill" then self.killed = true end
	end
	table.insert(spawned, child)
	return child
end

local env = getfenv(Gateway.ask)
env.os = { time = function() return now end, date = os.date }
env.tern = {
	now = function() return mono end,
	getenv = function(k: string): string? return vars[k] end,
	fs = {
		read = function(path: string): string
			local text = files[path]
			if text == nil then error("no file") end
			return text
		end,
		exists = function(path: string): boolean
			return files[path] ~= nil
		end,
	},
	json = {
		decode = decode,
		-- The request as a table; the line is its id, so a test can read it back.
		encode = function(value: any): string
			if fake_encode_fails > 0 then
				fake_encode_fails -= 1
				error("cannot encode")
			end
			table.insert(encoded, value)
			return "REQ" .. tostring(value.id)
		end,
	},
	timer = function(ms: number, fn: () -> ())
		local t = { ms = ms, fn = fn, cancelled = false }
		function t:cancel()
			self.cancelled = true
		end
		table.insert(timers, t)
		return t
	end,
	process = { spawn = new_child },
	log = { warn = function() end },
}

-- Runs, oldest first, the queued timers due within `ms` (0: the next-tick
-- ones); a timer runs once.
local function run_timers(ms: number)
	local due = {}
	for _, t in timers do
		if not t.cancelled and t.ms <= ms then
			table.insert(due, t)
		end
	end
	for _, t in due do
		t.cancelled = true
		t.fn()
	end
end

local function last_request(): any
	return encoded[#encoded]
end

local function newest(): any
	return spawned[#spawned]
end

local function reply(child: any, id: number, status: number, body: string)
	child.opts.stdout('{"id":' .. id .. ',"status":' .. status .. ',"body":' .. body .. "}")
end

local function answer_body(content: string): string
	return '{"model":"commandcode/z-ai/glm-5.3-flash","choices":[{"message":{"content":' .. json.quote(content) .. '}}],"usage":{"completion_tokens":40}}'
end

local function answer(child: any, id: number?)
	reply(child, id or last_request().id, 200, answer_body('{"requests":[]}'))
end

local results: { any } = {}
local function ask(tag: string, bin: string?, version: string?)
	return Gateway.ask({ model = "m", messages = { { role = "user", content = "SECRET" } } }, if bin == nil and tag ~= "nobin" then "/bin/omp" else bin, version, function(r)
		table.insert(results, { tag = tag, r = r })
	end)
end

local function result(tag: string): any
	for _, x in results do
		if x.tag == tag then
			return x.r
		end
	end
	return nil
end

local function lines_sent(): number
	local n = 0
	for _, c in spawned do
		n += #c.lines
	end
	return n
end

local ROUND = C.TIME.classify_omp_s * 1000

do
	ask("a")
	local child = spawned[1]
	check("the first request starts one child: omp auth-gateway stdio, with the usual bin folders on PATH",
		#spawned == 1 and child.argv[1] == "/bin/omp" and child.argv[2] == "auth-gateway" and child.argv[3] == "stdio"
			and string.find(child.opts.env.PATH, "/opt/homebrew/bin", 1, true) ~= nil)
	local req = last_request()
	check("the request is one line: /v1/chat/completions with the body and the prompt-cache key",
		#child.lines == 1 and child.lines[1] == "REQ" .. req.id .. "\n" and req.path == "/v1/chat/completions"
			and req.body.model == "m" and req.body.prompt_cache_key == Gateway.CACHE_KEY)
	check("and no answer yet", result("a") == nil)
	ask("b")
	ask("c")
	check("requests in flight share the child", #spawned == 1 and #child.lines == 3)
	local ids = {}
	for i = #encoded - 2, #encoded do
		table.insert(ids, encoded[i].id)
	end
	reply(child, ids[3], 200, answer_body('{"requests":[]}'))
	reply(child, ids[1], 200, answer_body('```json\n{"requests":[],"waits":[]}\n```'))
	check("each reply goes to its own request, in the order omp sends them",
		result("c") ~= nil and result("c").answer ~= nil and result("a") ~= nil and result("a").answer.waits ~= nil and result("b") == nil)
	reply(child, ids[2], 404, '{"error":{"message":"No available model matches \\"m\\""}}')
	check("a refused model is `model`, with no rest", result("b").kind == "model" and result("b").pause_until == nil and not Gateway.resting())
	ask("d")
	check("a refused model sends the next request to a new child; the old one, holding nothing, is ended", #spawned == 2 and child.killed and #spawned[2].lines == 1)
end

do
	-- Timeouts: one alone rests nothing, a late reply changes nothing, and
	-- the child that let a request time out takes no more.
	local child = spawned[2]
	local id = last_request().id
	run_timers(ROUND)
	local r = result("d")
	check("a request with no reply in TIME.classify_omp_s times out, with no rest", r ~= nil and r.error == Gateway.TIMED_OUT and r.kind == "transport" and r.pause_until == nil)
	check("and the child that held it is ended at once, with nothing else in it", child.killed)
	local before = #results
	reply(child, id, 200, answer_body('{"requests":[]}'))
	check("its late reply is dropped", #results == before)
	ask("e")
	check("the next request starts a new child", #spawned == 3)
	run_timers(ROUND)
	check("a second timeout in a row rests nothing", result("e").pause_until == nil)
	ask("f")
	run_timers(ROUND)
	check("the third in a row rests the classifier", result("f").pause_until == now + Gateway.PAUSE_S and Gateway.resting())
	local sent = lines_sent()
	ask("g")
	run_timers(0)
	check("a request during the rest is skipped on the next tick: omp is not asked",
		result("g").kind == "skipped" and result("g").pause_until == now + Gateway.PAUSE_S and lines_sent() == sent)
	advance(Gateway.PAUSE_S)
	ask("h")
	check("after the rest, a new child", #spawned == 5 and #newest().lines == 1 and not Gateway.resting())
	answer(newest())
	check("and its answer comes back", result("h").answer ~= nil)
end

do
	-- A child that exits: with requests open, a real failure; idle, nothing.
	local child = newest()
	child.opts.exit({ pid = child.pid, status = 0, stderr = "" })
	ask("i")
	check("a child that exited idle is started again at the next request, with no failure", #spawned == 6 and result("i") == nil)
	local open = newest()
	ask("j")
	open.opts.exit({ pid = open.pid, status = 1, stderr = "" })
	check("a child that exits with requests open fails each with a rest",
		result("i").kind == "transport" and string.find(result("i").error, "exited (status 1)", 1, true) ~= nil
			and result("j").pause_until == now + Gateway.PAUSE_S)
	local count = #results
	run_timers(ROUND)
	check("and their timers end nothing more", #results == count)
	advance(Gateway.PAUSE_S)
	-- An exit that has not come yet when the next request is written.
	ask("k")
	local dying = newest()
	local k = last_request().id
	fake_write_fails = 1
	ask("l")
	local fresh = newest()
	check("a child that takes no request gives way: the request goes to a new child, and the old one keeps its own",
		fresh ~= dying and #fresh.lines == 1 and result("k") == nil and result("l") == nil and not dying.killed)
	reply(dying, k, 200, answer_body('{"requests":[]}'))
	check("a reply it wrote before it ended still counts, and then it is ended", result("k").answer ~= nil and dying.killed and not Gateway.resting())
	dying.opts.exit({ pid = dying.pid, status = 1, stderr = "" })
	answer(fresh)
	check("its exit then fails nothing; the new child answers", result("l").answer ~= nil and #results == count + 2)
	ask("k2")
	local second = newest()
	fake_write_fails = 1
	ask("l2")
	second.opts.exit({ pid = second.pid, status = 1, stderr = "" })
	check("a child that gave way and exits with a request in it fails that one with a rest",
		result("k2").kind == "transport" and result("k2").pause_until == now + Gateway.PAUSE_S and Gateway.resting())
	answer(newest())
	check("while the request sent to the new child still answers", result("l2").answer ~= nil)
	advance(Gateway.PAUSE_S)
end

do
	-- A child that gives way with requests still in it takes no more, and is
	-- ended when its last request ends.
	local count = #results
	ask("m1")
	local old = newest()
	local m1_timer = timers[#timers]
	local m1 = last_request().id
	ask("m2")
	local m2 = last_request().id
	m1_timer.cancelled = true
	local old_lines = #old.lines
	m1_timer.fn()
	check("one timeout while another request runs rests nothing", result("m1").error == Gateway.TIMED_OUT and result("m1").pause_until == nil)
	ask("m3")
	local new = newest()
	check("the next request goes to a new child; the old one keeps its request and takes no more", new ~= old and #new.lines == 1 and not old.killed and #old.lines == old_lines)
	answer(old, m2)
	check("the old child is ended once its last request answered", result("m2").answer ~= nil and old.killed)
	reply(old, m1, 200, answer_body('{"requests":[]}'))
	answer(new)
	check("the timed-out request's late reply changes nothing; the new child answers", result("m3").answer ~= nil and #results == count + 3)
end

do
	-- A config change, a new version and the age.
	ask("n")
	local child = newest()
	files["/home/.omp/agent/config.yaml"] = "modelRoles: { smol: other }"
	ask("o")
	check("a config change sends the next request to a new child (config.yaml counts), and the old one keeps its request", newest() ~= child and not child.killed)
	answer(child, encoded[#encoded - 1].id)
	check("and is ended once it answered", child.killed)
	answer(newest())
	local count = #spawned
	ask("p", nil, "19.3.0")
	answer(newest())
	check("a version that becomes known keeps the child", #spawned == count)
	ask("q", nil, "19.4.0")
	check("a new version starts a new child", #spawned == count + 1)
	answer(newest())
	advance(Gateway.MAX_AGE_S)
	ask("r", nil, "19.4.0")
	check("a child MAX_AGE_S old is started again", #spawned == count + 2)
	answer(newest())
end

do
	vars.OMP_PROFILE, vars.PI_CODING_AGENT_DIR = "work", "/override"
	local model_path = "/home/.omp/profiles/work/agent/models.yml"
	files[model_path] = "model-a: {}"
	ask("profile-first")
	local child = newest()
	answer(child)

	files["/override/models.yml"] = "another: {}"
	ask("outside-edit")
	check("a named profile ignores changes in PI_CODING_AGENT_DIR", newest() == child)
	answer(newest())
	child = newest()

	files[model_path] = "model-b: {}"
	ask("profile-edit")
	check("changing the active profile's models.yml replaces the warm child", newest() ~= child and child.killed)
	answer(newest())
	vars.OMP_PROFILE, vars.PI_CODING_AGENT_DIR = nil, nil
end

do
	-- Idle: the child stops after IDLE_S with nothing to do.
	local child = newest()
	advance(Gateway.IDLE_S)
	run_timers(Gateway.IDLE_S * 1000 + 1000)
	check("a child with nothing to do for IDLE_S stops", child.killed)
	-- A child that cannot take the request with none in it: one new child gets one more try.
	ask("s", nil, "19.4.0")
	answer(newest())
	local count = #spawned
	fake_write_fails = 1
	ask("t", nil, "19.4.0")
	check("a write that fails with nothing in flight starts one new child and sends again", #spawned == count + 1 and #newest().lines == 1 and result("t") == nil)
	answer(newest())
	newest().opts.exit({ pid = newest().pid, status = 0, stderr = "" })
	fake_write_fails = 2
	ask("u", nil, "19.4.0")
	run_timers(0)
	check("two failed writes are a transport failure, with a rest", result("u").kind == "transport" and result("u").error == "omp took no request" and result("u").pause_until == now + Gateway.PAUSE_S)
	-- The rest runs on the monotonic clock: a wall clock set back neither
	-- revives it nor stretches it.
	mono += Gateway.PAUSE_S * 1000
	now -= 3600
	ask("v", nil, "19.4.0")
	check("a rest is over when its monotonic time is, whatever the wall clock says", result("v") == nil and not Gateway.resting())
	answer(newest())
	now += 3600
	ask("nobin")
	run_timers(0)
	check("no omp is a transport failure, with a rest", result("nobin").error == "omp not found" and result("nobin").pause_until == now + Gateway.PAUSE_S)
	-- The Mac slept through the rest: the wall clock moved on, the monotonic
	-- one did not. The rest ends with the wall-clock end the sheet shows.
	now += Gateway.PAUSE_S
	ask("woke", nil, "19.4.0")
	check("a rest is over when its wall-clock end is, though the monotonic clock stood still", result("woke") == nil and not Gateway.resting())
	answer(newest())
	mono += Gateway.PAUSE_S * 1000
	local leaked: { string } = {}
	for _, x in results do
		if string.find((x.r.error or "") .. tostring(x.r.model), "SECRET", 1, true) ~= nil then
			table.insert(leaked, x.tag)
		end
	end
	check("no result holds the request text", #leaked == 0, table.concat(leaked, ", "))
end

do
	-- Unload ends every child: the one in service and one that gave way.
	advance(Gateway.PAUSE_S)
	ask("y1", nil, "19.4.0")
	local old = newest()
	local y1_timer = timers[#timers]
	ask("y2", nil, "19.4.0")
	y1_timer.cancelled = true
	y1_timer.fn()
	ask("y3", nil, "19.4.0")
	local new = newest()
	check("before unload: one child gave way with a request in it, one serves", new ~= old and not old.killed and not new.killed)
	Gateway.unload()
	check("unload ends both", old.killed and new.killed)
end

do
	-- A request that cannot be encoded fails as output, starts no rest, and
	-- the next request goes through.
	local count = #spawned
	fake_encode_fails = 1
	ask("enc", nil, "19.4.0")
	run_timers(0)
	check("a request that cannot be encoded is `output`, with no rest", result("enc") ~= nil and result("enc").error == "the request could not be encoded"
		and result("enc").kind == "output" and result("enc").pause_until == nil and not Gateway.resting() and #spawned == count)
	ask("after-enc", nil, "19.4.0")
	check("the request after one that could not be encoded is sent", #spawned == count + 1 and #newest().lines == 1)
	answer(newest())
	run_timers(0)
	check("the request after one that could not be encoded is answered", result("after-enc") ~= nil and result("after-enc").error == nil)
	Gateway.unload()

	-- omp is on disk but cannot start: a transport failure with a rest, and no child kept.
	count = #spawned
	fake_spawn_fails = 1
	ask("nostart", nil, "19.4.0")
	run_timers(0)
	local r = result("nostart")
	check("an omp that cannot start is a transport failure, with a rest", r ~= nil and r.kind == "transport"
		and string.sub(r.error, 1, #"omp could not start:") == "omp could not start:" and r.pause_until == now + Gateway.PAUSE_S and Gateway.resting())
	advance(Gateway.PAUSE_S)
	ask("after-nostart", nil, "19.4.0")
	check("after the rest, a new child starts: none was kept from the failed start", #spawned == count + 1 and #newest().lines == 1 and result("after-nostart") == nil)
	answer(newest())
	Gateway.unload()
end

do
	local cancel = ask("cancelled")
	local child, id = newest(), last_request().id
	ask("sibling")
	local sibling = last_request().id
	cancel()
	reply(child, id, 503, "{}")
	ask("replacement")
	check("a cancelled call leaves its sibling alone but takes the child out of service",
		newest() ~= child and not child.killed and not Gateway.resting())
	answer(child, sibling)
	check("the last sibling's reply ends the draining child", child.killed and result("sibling").answer ~= nil)
	answer(newest())
	local last = ask("last")
	local active = newest()
	last()
	run_timers(ROUND)
	check("cancelling the last request ends its child without a failure or a late callback",
		active.killed and result("cancelled") == nil and result("last") == nil and not Gateway.resting())

	ask("idle")
	local idle = newest()
	answer(idle)
	local old = timers[#timers]
	ask("new-work")
	answer(idle)
	old.fn()
	check("an idle timer that already fired cannot stop a later idle spell", not idle.killed)
	now -= 3600
	mono += Gateway.IDLE_S * 1000
	run_timers(Gateway.IDLE_S * 1000)
	check("a wall-clock rollback cannot leave the idle child behind", idle.killed)
end

do
	-- The daemon-PATH fallback reads the fake Tern's PATH and fs.exists.
	local path, exists = vars.PATH, env.tern.fs.exists
	vars.PATH = "/nowhere:/opt/omp/bin"
	files["/opt/omp/bin/omp"] = "bin"
	check("on_path: the omp on the daemon's PATH", Gateway.on_path() == "/opt/omp/bin/omp")
	files["/opt/omp/bin/omp"] = nil
	check("on_path: none on the daemon's PATH", Gateway.on_path() == nil)
	env.tern.fs.exists = function(): boolean error("denied") end
	check("on_path: a folder that cannot be read counts as none", Gateway.on_path() == nil)
	vars.PATH, env.tern.fs.exists = path, exists
end

T.done()
