--!strict
-- Run with: luau tests/slice.test.luau
-- One poll over several calls (lib/slice.luau): a call ends its part at the
-- first safe point after Slice.MS, the next call goes on from there with its
-- own cx, and code outside the run passes the safe points.
local Slice = require("../lib/slice")

local failures = 0
local function check(name: string, ok: boolean, detail: string?)
	if ok then
		print("ok   " .. name)
	else
		failures += 1
		print("FAIL " .. name .. (if detail then ": " .. detail else ""))
	end
end

-- A clock the test moves by hand, in ms.
local ms = 0
local function new(): Slice.State
	ms = 0
	return Slice.new(function()
		return ms
	end)
end

-- A poll of three parts, each `cost` ms long, with a safe point after each of
-- the first two. It records which cx each part ran with.
type Cx = { name: string }
local function poll_of(state: Slice.State, cost: number, seen: { string }): (cx: Cx) -> ()
	return function(cx: Cx)
		for part = 1, 3 do
			ms += cost
			table.insert(seen, string.format("%d:%s", part, cx.name))
			if part < 3 then
				cx = Slice.check(state, cx)
			end
		end
	end
end

do
	local state = new()
	local seen: { string } = {}
	local status = Slice.step(state, { name = "a" }, poll_of(state, 3, seen))
	check("a fast poll ends in its first call", status == "done" and state.calls == 1, status)
	check("a fast poll runs every part with the first cx", table.concat(seen, ",") == "1:a,2:a,3:a", table.concat(seen, ","))
	check("no run waits after a done one", not Slice.waiting(state))
end

do
	local state = new()
	local seen: { string } = {}
	local body = poll_of(state, Slice.MS, seen)
	local first = Slice.step(state, { name = "a" }, body)
	check("a slow call ends its part at the first safe point past MS", first == "waiting" and Slice.waiting(state), first)
	local second = Slice.step(state, { name = "b" }, body)
	local third = Slice.step(state, { name = "c" }, body)
	check("the next calls go on from the safe point, one part each", second == "waiting" and third == "done", second .. "," .. third)
	check("each part runs with the cx of its own call", table.concat(seen, ",") == "1:a,2:b,3:c", table.concat(seen, ","))
	check("the run counts its calls", state.calls == 3, tostring(state.calls))
end

do
	local state = new()
	local seen: { string } = {}
	-- 5 ms parts: the first safe point is at 5 ms, the second at 10 ms, both
	-- under MS (12), so the run ends in one call.
	local status = Slice.step(state, { name = "a" }, poll_of(state, 5, seen))
	check("parts that stay under MS together share one call", status == "done" and state.calls == 1, status)
	-- 7 ms parts: 7 ms at the first safe point (go on), 14 ms at the second
	-- (wait), so the third part runs in the second call.
	local again: { string } = {}
	local body = poll_of(state, 7, again)
	local first = Slice.step(state, { name = "a" }, body)
	local second = Slice.step(state, { name = "b" }, body)
	check("a call ends at the first safe point that comes after MS", first == "waiting" and second == "done" and table.concat(again, ",") == "1:a,2:a,3:b", table.concat(again, ","))
end

do
	local state = new()
	local cx = { name = "x" }
	local back, waited = Slice.check(state, cx)
	check("a safe point outside any run passes at once", back == cx and waited == false)
	-- The same code called from another hook while a run waits.
	local body = poll_of(state, Slice.MS, {})
	Slice.step(state, { name = "a" }, body)
	ms += 100
	local outside, outside_waited = Slice.check(state, cx)
	check("a safe point outside the run that waits passes at once", outside == cx and outside_waited == false and Slice.waiting(state))
end

do
	local state = new()
	local status, err = Slice.step(state, { name = "a" }, function(_cx: Cx)
		error("no list", 0)
	end)
	check("a run that raises is failed, with the error", status == "failed" and err == "no list", tostring(err))
	check("a failed run is over", not Slice.waiting(state) and state.thread == nil)
	local seen: { string } = {}
	local next_status = Slice.step(state, { name = "b" }, poll_of(state, 1, seen))
	check("the next call starts a new run", next_status == "done" and table.concat(seen, ",") == "1:b,2:b,3:b", table.concat(seen, ","))
end

do
	local state = new()
	local body = poll_of(state, Slice.MS, {})
	Slice.step(state, { name = "a" }, body)
	local second, err = Slice.step(state, { name = "b" }, function(_cx: Cx)
		error("the waiting run must go on, not this one", 0)
	end)
	check("a run that waits goes on; the body of the call is not started", second == "waiting", tostring(err))
end

do
	local state = new()
	local inner: Slice.Status? = nil
	local status = Slice.step(state, { name = "a" }, function(cx: Cx)
		inner = Slice.step(state, cx, function(_: Cx) end)
	end)
	check("a step from inside the run is busy and changes nothing", inner == "busy" and status == "done", tostring(inner))
end

do
	-- Tern stops a call over its budget from inside the run: the run's
	-- thread dies, and the step that resumed it never returns to the window.
	local state = new()
	local seen: { string } = {}
	local body = poll_of(state, Slice.MS, seen)
	Slice.step(state, { name = "a" }, body)
	local stopped = state.thread :: thread
	coroutine.close(stopped)
	check("a run whose thread died no longer waits", not Slice.waiting(state))
	local fresh: { string } = {}
	local status = Slice.step(state, { name = "b" }, poll_of(state, 1, fresh))
	check("the next call starts a new run in its place", status == "done" and table.concat(fresh, ",") == "1:b,2:b,3:b", table.concat(fresh, ","))
end

if failures > 0 then
	print(string.format("%d check(s) failed", failures))
	error("slice tests failed")
end
print("all slice checks passed")
