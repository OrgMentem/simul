--!strict
-- The host keeps one `omp auth-gateway stdio` child ready for classification
-- to avoid starting omp for each request. One host child also avoids a
-- second classifier path in every session and can finish a request after
-- the session exits.
--
-- Each request is one JSON line `{ id, path, body }`; omp answers each line by
-- `id` as its reply comes, so several requests run at once (MAX_IN_FLIGHT, the
-- host's limit, one per pane). Simul holds no key and names no provider: omp
-- resolves the model the body names (a selector or a role) and holds its
-- credentials. No request text reaches a log or an error: an error names a
-- status, and omp's message only for 404 and 422 (the model it could not use).
--
-- When the classifier rests (PAUSE_S): at once after a real failure (no omp, a
-- child that cannot start or exits with requests open, a status other than
-- 200, 400, 404 or 422); after TIMEOUTS timeouts in a row. One slow answer
-- does not pause classification. Any answer ends a run of timeouts.
-- A refusal (400, 404, 422) does not pause classification. A pause ends
-- at the earlier of its end on Tern's monotonic clock, so setting the wall clock
-- back cannot stretch it, or `pause_until` in wall time, the end the settings
-- sheet shows, since the monotonic clock can stop while the Mac sleeps. The
-- rest lives in this VM: a reload ends it, and the next turn asks omp again.
--
-- omp reads its config and credentials when it starts, and the gateway does
-- not watch its config files. So the child gives way: at the next request
-- once the binary, its installed version or omp's config files changed, or
-- MAX_AGE_S after its start; at once after a rest, a timeout or a refused
-- model. A child that gave way takes no more requests; it is ended at once
-- with nothing in flight, else as soon as its last request answered or timed
-- out (requests that timed out die with it), and the next request starts a
-- new one. A child with nothing to do for IDLE_S stops (the setting is off,
-- or no turn ended). A reload or turning the plugin off ends every child
-- (`unload`); the next VM reads the turns they held again.
local C = require("./contracts")
local OmpAgent = require("./omp_agent")
local trim = require("./trim")

local Gateway = {}

Gateway.MAX_IN_FLIGHT = 3
Gateway.TIMEOUTS = 3
Gateway.PAUSE_S = 600
Gateway.MAX_AGE_S = 6 * 3600
Gateway.IDLE_S = 30 * 60
-- Every request carries one prompt-cache key, so a provider that routes its
-- cache by key (openai-codex) can read the instructions, the same at the head
-- of every prompt, from cache.
Gateway.CACHE_KEY = "simul-classifier"
Gateway.TIMED_OUT = "omp timed out"
Gateway.SKIPPED = "omp skipped after a recent failure"
-- omp's own config files, under its agent folder: a change starts a new child.
Gateway.CONFIG_FILES = { "config.yml", "config.yaml", "models.yml" }
Gateway.CONFIG_MAX_BYTES = 262144

-- What one request gave: an answer (`via`, `model`, `answer`, `usage`), or
-- `error` with its `kind`: `transport`, `model` (omp or the model refused the
-- request), `output` (omp answered with no JSON object) or `skipped` (the
-- classifier rests; omp was not asked). `pause_until`: when the rest that this
-- failure started, or that skipped it, ends (wall time).
export type Result = {
	via: string?, model: string?, answer: { [string]: any }?, usage: any?,
	error: string?, kind: string?, pause_until: number?,
}

-- The timeouts in a row, and when the rest ends (wall time).
export type Health = { timeouts: number, pause_until: number? }

-- What a child runs as: the omp binary, the version Tern installed (nil when
-- not known), and the text of omp's config files.
export type Who = { bin: string, version: string?, config: string }

-- The JSON object in a model's text, or nil: the text itself, without a code
-- fence around it, else the text between its outermost braces.
function Gateway.object_of(text: any, decode: (string) -> any): { [string]: any }?
	if type(text) ~= "string" then
		return nil
	end
	local t = trim(text)
	t = string.gsub(t, "^```[%a]*%s*", "")
	if string.sub(t, -3) == "```" then
		t = string.match(string.sub(t, 1, -4), "^.*%S") or ""
	end
	local function object(s: string): { [string]: any }?
		local ok, v = pcall(decode, s)
		if ok and type(v) == "table" and v[1] == nil then
			return v
		end
		return nil
	end
	local found = object(t)
	if found ~= nil then
		return found
	end
	local first = string.find(t, "{", 1, true)
	local last: number? = nil
	for i = #t, 1, -1 do
		if string.byte(t, i) == 125 then -- `}`
			last = i
			break
		end
	end
	if first ~= nil and last ~= nil and last > first then
		return object(string.sub(t, first, last))
	end
	return nil
end

-- The result of one reply frame (`{ id, status, body }`, decoded). Only a 404
-- or a 422 keeps omp's message, which names the model; any other status gives
-- its number alone, as a provider's message can quote the request.
function Gateway.result_of(frame: any, decode: (string) -> any): Result
	local status = if type(frame) == "table" then frame.status else nil
	local body = if type(frame) == "table" and type(frame.body) == "table" then frame.body else {}
	if status == 200 then
		local choice = if type(body.choices) == "table" then body.choices[1] else nil
		local message = if type(choice) == "table" then choice.message else nil
		local answer = Gateway.object_of(if type(message) == "table" then message.content else nil, decode)
		if answer == nil then
			return { error = "the answer is not a JSON object", kind = "output" }
		end
		return { via = "omp", model = if type(body.model) == "string" then body.model else nil, answer = answer, usage = body.usage }
	end
	local err = if type(body.error) == "table" then body.error.message else nil
	if (status == 404 or status == 422) and type(err) == "string" then
		return { error = string.format("omp answered status %d: %s", status, string.sub(err, 1, 160)), kind = "model" }
	elseif status == 400 or status == 404 or status == 422 then
		return { error = "omp answered status " .. tostring(status), kind = "model" }
	end
	return { error = "omp answered status " .. tostring(status), kind = "transport" }
end

-- The health after a request that ended with `kind` (nil: an answer; `timeout`
-- for the timer), and whether this one started a rest.
function Gateway.health_after(h: Health, kind: string?, now: number): (Health, boolean)
	if kind == "transport" then
		return { timeouts = 0, pause_until = now + Gateway.PAUSE_S }, true
	elseif kind == "timeout" then
		local n = h.timeouts + 1
		if n >= Gateway.TIMEOUTS then
			return { timeouts = 0, pause_until = now + Gateway.PAUSE_S }, true
		end
		return { timeouts = n, pause_until = h.pause_until }, false
	end
	return { timeouts = 0, pause_until = h.pause_until }, false
end

-- Whether a child that runs as `was` must give way to one that runs as `now`:
-- another binary or config; a version only when both are known.
function Gateway.changed(was: Who, now: Who): boolean
	return now.bin ~= was.bin or now.config ~= was.config
		or (now.version ~= nil and was.version ~= nil and now.version ~= was.version)
end

-- The first `omp` in the folders of `path` (a PATH value) that `exists` finds.
function Gateway.find_on(path: string?, exists: (string) -> boolean): string?
	for dir in string.gmatch(path or "", "[^:]+") do
		local candidate = dir .. "/omp"
		if string.sub(dir, 1, 1) == "/" and exists(candidate) then
			return candidate
		end
	end
	return nil
end

-- The process -----------------------------------------------------------------

-- A request in flight: who gets its Result, its timer, and the child (pid)
-- that holds it.
type Waiting = { done: (Result) -> (), timer: any, pid: number }

local S = {
	child = nil :: any,
	pid = nil :: number?,
	who = nil :: Who?,
	started = 0,
	idle = nil :: any,
	stale = false,
	next_id = 0,
	waiting = {} :: { [number]: Waiting },
	-- Children that gave way with requests still in them, by pid.
	draining = {} :: { [number]: any },
	health = { timeouts = 0 } :: Health,
	rest_ms = nil :: number?, -- when the rest ends, on tern.now()'s clock
}

-- Whether the classifier rests now (see the header for its two clocks). A
-- call that ends meanwhile (an answer, a timeout, another failure) keeps the
-- failure that started the rest on the settings sheet (host.luau `note`).
function Gateway.resting(): boolean
	local wall = S.health.pause_until
	return S.rest_ms ~= nil and tern.now() < (S.rest_ms :: number) and (wall == nil or os.time() < wall)
end

-- The omp on the daemon's PATH, for when none of the usual places has one.
function Gateway.on_path(): string?
	return Gateway.find_on(tern.getenv("PATH"), function(path: string): boolean
		local ok, found = pcall(tern.fs.exists, path)
		return ok and found == true
	end)
end

-- The text of omp's config files, one after the other ("" for one it cannot read).
local function config_text(): string
	local dir = OmpAgent.dir(tern.getenv)
	if dir == nil then return "" end
	local parts: { string } = {}
	for _, name in Gateway.CONFIG_FILES do
		local ok, text = pcall(tern.fs.read, dir .. "/" .. name, Gateway.CONFIG_MAX_BYTES)
		table.insert(parts, if ok and type(text) == "string" then text else "")
	end
	return table.concat(parts, "\0")
end

local function call(done: (Result) -> (), result: Result)
	local ok, failure = pcall(done, result)
	if not ok then
		tern.log.warn("simul host: the classifier's answer could not be applied", tostring(failure))
	end
end

-- Calls `done` on the next tick: a result known at once never runs inside the
-- caller.
local function later(done: (Result) -> (), result: Result)
	tern.timer(0, function()
		call(done, result)
	end)
end

-- Starts a rest now; returns its end in wall time.
local function rest(now: number): number
	S.health = { timeouts = 0, pause_until = now + Gateway.PAUSE_S }
	S.rest_ms = tern.now() + Gateway.PAUSE_S * 1000
	return now + Gateway.PAUSE_S
end

local function kill(child: any)
	pcall(function()
		-- No live request needs this child. A hung provider can ignore TERM.
		child:kill("kill")
	end)
end

local function cancel_timer(timer: any)
	if timer ~= nil then
		pcall(function() timer:cancel() end)
	end
end

-- Whether child `pid` holds a request.
local function holds(pid: number?): boolean
	for _, w in S.waiting do
		if w.pid == pid then
			return true
		end
	end
	return false
end

-- Takes the current child out of service: ended at once when it holds
-- nothing, else kept until its requests end.
local function retire()
	local child, pid = S.child, S.pid
	cancel_timer(S.idle)
	S.child, S.pid, S.who, S.stale, S.idle = nil, nil, nil, false, nil
	if child == nil then
		return
	end
	if pid ~= nil and holds(pid) then
		S.draining[pid] = child
	else
		kill(child)
	end
end

-- Ends one request: the health moves; a rest, a timeout or a refused model
-- retires the child that held it at once (ended now when it holds nothing
-- else, so a request that timed out dies with it, as the old per-call omp
-- did); a retired child goes with its last request; and `done` gets the
-- result (with `pause_until` when it started a rest).
-- A cancelled request has no result. It neither changes health nor calls
-- back, but its child must drain too: omp cannot cancel a single request.
local function finish(id: number, result: Result?, kind: string?)
	local w = S.waiting[id]
	if w == nil then
		return -- answered, timed out or failed already
	end
	S.waiting[id] = nil
	cancel_timer(w.timer)
	local started = false
	if result ~= nil then
		S.health, started = Gateway.health_after(S.health, kind, os.time())
		if started then
			result.pause_until = S.health.pause_until
			S.rest_ms = tern.now() + Gateway.PAUSE_S * 1000
		end
	end
	if w.pid == S.pid then
		if result == nil or started or kind == "timeout" or kind == "model" then
			retire()
		elseif not holds(w.pid) then
			-- One timer per idle spell. A wall-clock change cannot strand
			-- the child, and an old timer cannot stop a later spell.
			local timer: any
			timer = tern.timer(Gateway.IDLE_S * 1000, function()
				if S.idle == timer then retire() end
			end)
			S.idle = timer
		end
	end
	local old = S.draining[w.pid]
	if old ~= nil and not holds(w.pid) then
		S.draining[w.pid] = nil
		kill(old)
	end
	if result ~= nil then call(w.done, result) end
end

-- Fails every request child `pid` holds as a transport failure (`why`).
local function fail_held(pid: number, why: string)
	local ids: { number } = {}
	for id, w in S.waiting do
		if w.pid == pid then
			table.insert(ids, id)
		end
	end
	table.sort(ids)
	for _, id in ids do
		finish(id, { error = why, kind = "transport" }, "transport")
	end
end

local function on_line(line: string)
	local ok, frame = pcall(tern.json.decode, line)
	if not ok or type(frame) ~= "table" or type(frame.id) ~= "number" then
		return -- the ready line, or noise
	end
	if S.waiting[frame.id] == nil then return end
	local result = Gateway.result_of(frame, tern.json.decode)
	finish(frame.id, result, if result.error == nil then nil else result.kind)
end

local function on_exit(pid: number, status: number)
	if pid == S.pid then
		cancel_timer(S.idle)
		S.child, S.pid, S.who, S.idle = nil, nil, nil, nil
	elseif S.draining[pid] ~= nil then
		S.draining[pid] = nil
	else
		return -- a child that was ended on purpose
	end
	fail_held(pid, string.format("omp exited (status %d)", status))
end

-- Starts a child as `who`; returns why it could not.
local function start(who: Who): string?
	local home = tern.getenv("HOME") or ""
	local ok, child = pcall(tern.process.spawn, { who.bin, "auth-gateway", "stdio" }, {
		-- The daemon's PATH is short; omp may run helpers from these.
		env = { PATH = (tern.getenv("PATH") or "/usr/bin:/bin") .. ":" .. home .. "/.local/bin:/opt/homebrew/bin:/usr/local/bin" },
		stdout = function(line: string)
			on_line(line)
		end,
		stderr = function(_line: string) end, -- omp's own log; never the request
		exit = function(result: any)
			on_exit(result.pid, result.status)
		end,
	})
	if not ok then
		return string.sub(tostring(child), 1, 100)
	end
	S.child, S.pid, S.who, S.started, S.stale = child, child.pid, who, os.time(), false
	return nil
end

local function send(line: string): boolean
	return (pcall(function()
		S.child:write(line)
	end))
end

-- Sends one chat-completions `body` to omp `bin` (Tern's installed `version`
-- of it, nil when not known) and calls `done` once, on a later tick, with its
-- Result, within TIME.classify_omp_s. Returns a cancellation function
-- while a child holds the request.
function Gateway.ask(body: { [string]: any }, bin: string?, version: string?, done: (Result) -> ()): (() -> ())?
	local now = os.time()
	if S.rest_ms ~= nil and not Gateway.resting() then
		S.rest_ms = nil
		S.health = { timeouts = S.health.timeouts, pause_until = nil }
	end
	if Gateway.resting() then
		later(done, { error = Gateway.SKIPPED, kind = "skipped", pause_until = S.health.pause_until })
		return nil
	end
	if bin == nil then
		later(done, { error = "omp not found", kind = "transport", pause_until = rest(now) })
		return nil
	end
	S.next_id += 1
	local id = S.next_id
	local copy: { [string]: any } = { prompt_cache_key = Gateway.CACHE_KEY }
	for k, v in body do
		copy[k] = v
	end
	local encoded, json = pcall(tern.json.encode, { id = id, path = "/v1/chat/completions", body = copy })
	if not encoded or type(json) ~= "string" then
		later(done, { error = "the request could not be encoded", kind = "output" })
		return nil
	end
	local line = json .. "\n"
	local who: Who = { bin = bin, version = version, config = config_text() }
	if S.who ~= nil then
		if Gateway.changed(S.who :: Who, who) then
			S.stale = true
		elseif (S.who :: Who).version == nil then
			(S.who :: Who).version = version
		end
	end
	if S.child ~= nil and (S.stale or now - S.started >= Gateway.MAX_AGE_S) then
		retire()
	end
	for try = 1, 2 do
		if S.child == nil then
			local why = start(who)
			if why ~= nil then
				later(done, { error = "omp could not start: " .. why, kind = "transport", pause_until = rest(now) })
				return nil
			end
		end
		if send(line) then
			break
		end
		-- The child ended and its exit has not come yet: it takes no more. Its
		-- exit, after any reply it wrote first, fails what it still holds; one
		-- new child gets this request.
		retire()
		if try == 2 then
			later(done, { error = "omp took no request", kind = "transport", pause_until = rest(now) })
			return nil
		end
	end
	cancel_timer(S.idle)
	S.idle = nil
	S.waiting[id] = {
		done = done,
		pid = S.pid :: number,
		timer = tern.timer(C.TIME.classify_omp_s * 1000, function()
			finish(id, { error = Gateway.TIMED_OUT, kind = "transport" }, "timeout")
		end),
	}
	return function() finish(id, nil, nil) end
end

-- Ends every child before a reload or when the plugin is turned off: a
-- child left behind would run on with a request that hangs, and the next VM
-- reads the turns it held again.
function Gateway.unload()
	cancel_timer(S.idle)
	S.idle = nil
	for _, w in S.waiting do cancel_timer(w.timer) end
	if S.child ~= nil then
		kill(S.child)
	end
	for _, child in S.draining do
		kill(child)
	end
	S.child, S.pid, S.who, S.draining, S.waiting = nil, nil, nil, {}, {}
end

return Gateway
