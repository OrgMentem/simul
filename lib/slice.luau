--!strict
-- One poll over several calls. Tern stops a window-half call after 50 ms of
-- Lua and pauses that kind of call (5 s, doubling up to 5 min); a poll it
-- stops stores nothing, and the next poll starts again from the top. When
-- macOS puts the Tern app in App Nap (a locked screen, a hidden window), its
-- Lua runs about four times slower: in the user's Tern on 2026-11-05 the main
-- window's poll went from a 12 ms median to 48 ms, every poll ran past its
-- budget in `publish`, and no list was stored for 47 minutes.
--
-- A run is a coroutine. At each safe point (`check`), a call that has run MS
-- or more ends its part there; the next call (`step`) goes on from that point
-- with its own cx, as a callback's cx is gone once the callback returns.
-- The poll puts safe points only between its parts, never between a read of a
-- shared value and the write that follows it. Pure: the window passes the
-- clock (`tern.now`).

local Slice = {}

-- A call ends its part at the first safe point after this many ms. A whole
-- poll of a large window takes about 12 ms awake (one call) and 48 ms in App
-- Nap (several calls: since 0.55.1 the poll has a safe point after each of
-- its parts and after each agent).
Slice.MS = 12

export type State = {
	clock: () -> number, -- ms
	thread: thread?, -- the run that waits or runs; nil between runs
	began: number, -- clock() when this call's part began
	calls: number, -- the calls of the current (or last) run
}

export type Status = "done" | "waiting" | "failed" | "busy"

function Slice.new(clock: () -> number): State
	return { clock = clock, thread = nil, began = 0, calls = 0 }
end

-- Whether a run waits for its next call.
function Slice.waiting(state: State): boolean
	local thread = state.thread
	return thread ~= nil and coroutine.status(thread) == "suspended"
end

-- A safe point of the run. When this call has run MS or more, the run waits
-- here for the next call and returns that call's cx and true; else it returns
-- `cx` and false. Code that runs outside the run (the same function called
-- from another hook) passes through at once.
function Slice.check<C>(state: State, cx: C): (C, boolean)
	local thread = state.thread
	if thread == nil or coroutine.running() ~= thread then
		return cx, false
	end
	if state.clock() - state.began < Slice.MS then
		return cx, false
	end
	local next_cx: C = coroutine.yield()
	return next_cx, true
end

-- Starts a run of `body(cx)`, or goes on with the run that waits, which then
-- gets this call's cx. "done": the run ended in this call; "waiting": the next
-- call goes on with it; "failed": it raised `err`, and the run is over;
-- "busy": called from inside the run, which goes on as it was. A run that
-- Tern stopped in the middle of a call (its thread died with no answer here)
-- is dropped, and a new one starts.
function Slice.step<C>(state: State, cx: C, body: (C) -> ()): (Status, any)
	local waiting = state.thread
	if waiting ~= nil then
		local status = coroutine.status(waiting)
		if status == "running" or status == "normal" then
			return "busy", nil
		end
	end
	local thread: thread
	if waiting ~= nil and coroutine.status(waiting) == "suspended" then
		thread = waiting
	else
		thread = coroutine.create(body)
		state.thread = thread
		state.calls = 0
	end
	state.began = state.clock()
	state.calls += 1
	local ok, err = coroutine.resume(thread, cx)
	if coroutine.status(thread) ~= "dead" then
		return "waiting", nil
	end
	state.thread = nil
	if not ok then
		return "failed", err
	end
	return "done", nil
end

return Slice
