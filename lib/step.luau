--!strict
-- The step that a hook is in, so that the log can name it when Tern stops
-- the hook. Tern logs "timer exceeded 50 ms" without a stack, and the timings
-- (lib/perf.luau) hold only calls that returned. So each half wraps the
-- functions it hands to Tern (`Step.install`) and keeps, in memory only, which
-- call runs and the last step it reached; lib/perf.luau and
-- lib/slow_render.luau set the steps. A call that Tern stopped, or that
-- failed, never clears this. The next call finds it and logs one line.
--
-- `Step.install(tern)` runs before the file that uses `tern.timer` and the
-- like loads, or that file shadows `tern` with what it returns: Luau looks up
-- `tern.timer` of a global when the file loads, not at the call.
-- The callback of an awaitable (`:next`) goes through `Step.next`.

local Step = {}

-- The last step boundary of the running call: its name, whether the step is
-- over (else the call is in it), and when that was (ms). Written on every
-- step, so plain fields.
Step.at = ""
Step.over = false
Step.reached = 0
-- The timed parts so far of the poll or the render that the call runs. The
-- list of its owner, not a copy: read only for the line.
Step.trail = nil :: { string }?

-- The same function at the same step gets a line at most this often. Tern's
-- shortest pause is 5 s, so each stop gets its line, and a function that
-- fails on every call does not fill the log.
Step.EVERY_MS = 4000

local api: any = nil
local hook: string? = nil -- the call that runs now, or the one that did not end
local running: any = nil
local began = 0
local logged: { [string]: number } = {}
-- The wrapper of each function, by hook: Tern keeps one held timer for each
-- function while it pauses the timers, so a function keeps its wrapper.
local wrappers: { [string]: { [any]: any } } = {}

-- The function of the call that did not end: its file, line and name.
local function where(): string
	local source, at, name = debug.info(running, "sln")
	local out = string.format("%s:%d", string.match(tostring(source), "[^/\\]+$") or "?", tonumber(at) or 0)
	return if type(name) == "string" and name ~= "" then out .. " " .. name else out
end

-- The line about the call that did not end.
local function line(now: number, place: string): string
	local step = if Step.at == ""
		then "at no known step"
		else string.format("%s %s, reached at %.0f ms", if Step.over then "after" else "in", Step.at, Step.reached - began)
	local trail = Step.trail
	return string.format(
		"%s (%s) did not end, stopped by Tern or failed: %s; the next call came %.0f ms after its start%s",
		hook or "?", place, step, now - began,
		if trail ~= nil and #trail > 0 then "; parts: " .. table.concat(trail, ", ") else ""
	)
end

local function report()
	local now, place = api.now(), where()
	local key = string.format("%s %s %s", hook or "", place, Step.at)
	local last = logged[key]
	if last ~= nil and now - last < Step.EVERY_MS then return end
	logged[key] = now
	pcall(api.log.warn, "simul step", line(now, place))
end

local function done(outer: string?, outer_running: any, outer_began: number, ...: any): ...any
	hook, running, began = outer, outer_running, outer_began
	return ...
end

-- `fn` as hook `name`. A hook that Tern calls inside another one has a
-- caller on the stack (level 2); one that finds an unfinished call without a
-- caller comes after it.
function Step.wrap(name: string, fn: any): any
	local of = wrappers[name]
	if of == nil then
		of = setmetatable({}, { __mode = "kv" }) :: any
		wrappers[name] = of
	end
	if of[fn] ~= nil then return of[fn] end
	local function wrapper(...: any): ...any
		local outer, outer_running, outer_began = hook, running, began
		if outer ~= nil and debug.info(2, "l") == nil then
			report()
			outer, outer_running, outer_began = nil, nil, 0
		end
		hook, running, began = name, fn, api.now()
		Step.at, Step.over, Step.trail = "", false, nil
		return done(outer, outer_running, outer_began, fn(...))
	end
	of[fn] = wrapper
	return wrapper
end

-- `awaitable:next(fn)`, with `fn` as an `await` hook.
function Step.next(awaitable: any, fn: any)
	awaitable:next(if api ~= nil then Step.wrap("await", fn) else fn)
end

-- The functions of `tern` that take a hook, and the name in the line: the
-- first argument for `true` (an event), else this one.
local TAKES: { { path: { string }, name: string | true } } = {
	{ path = { "timer" }, name = "timer" },
	{ path = { "on" }, name = true },
	{ path = { "command" }, name = "command" },
	{ path = { "bind" }, name = "bind" },
	{ path = { "override" }, name = "override" },
	{ path = { "fetch" }, name = "fetch" },
	{ path = { "process", "run" }, name = "process" },
	{ path = { "process", "spawn" }, name = "process" },
	{ path = { "route", "open" }, name = "route.open" },
	{ path = { "route", "link" }, name = "route.link" },
	{ path = { "chrome", "tab_title" }, name = "chrome.tab_title" },
	{ path = { "chrome", "window_title" }, name = "chrome.window_title" },
	{ path = { "chrome", "status" }, name = "chrome.status" },
	{ path = { "chrome", "widget" }, name = "chrome.widget" },
	{ path = { "files", "button" }, name = "files.button" },
	{ path = { "git", "button" }, name = "git.button" },
	{ path = { "git", "file_item" }, name = "git.file_item" },
	{ path = { "git", "line_item" }, name = "git.line_item" },
	{ path = { "block", "define" }, name = true },
	{ path = { "lens", "define" }, name = true },
}

-- `value` with each function in it as a hook: a callback, or the functions of
-- a definition (a command's `run`, a block's `view`); anything else as it is.
local function hooked(name: string, value: any): any
	if type(value) == "function" then return Step.wrap(name, value) end
	if type(value) ~= "table" then return value end
	local out: any = nil
	for key, item in value do
		if type(item) == "function" then
			out = out or table.clone(value)
			out[key] = Step.wrap(string.format("%s.%s", name, tostring(key)), item)
		end
	end
	return out or value
end

-- Wraps every hook that goes to `tern` from now on, in place; returns `tern`.
-- A half lacks the functions of the other one; those stay absent.
function Step.install<T>(tern: T): T
	api = tern
	local all = true
	for _, take in TAKES do
		local ok = pcall(function()
			local owner: any = tern
			for i = 1, #take.path - 1 do
				owner = owner[take.path[i]]
				if owner == nil then return end
			end
			local key = take.path[#take.path]
			local register = owner[key]
			if type(register) ~= "function" then return end
			owner[key] = function(...: any): ...any
				local args = table.pack(...)
				local name = if take.name == true then tostring(args[1]) else take.name :: string
				for i = 1, args.n do
					args[i] = hooked(name, args[i])
				end
				return register(table.unpack(args, 1, args.n))
			end
		end)
		all = all and ok
	end
	if not all then
		pcall(api.log.warn, "simul step", "cannot follow every hook; a stopped one can stay without its step")
	end
	return tern
end

return Step
