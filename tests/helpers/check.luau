--!strict
-- The one check harness for the Luau suites. run.sh reads the `ok` / `FAIL`
-- line prefixes and the exit status, so a suite ends with `T.done()`.
local failures = 0

local T = {}

function T.check(name: string, ok: boolean, detail: string?)
	if ok then
		print("ok   " .. name)
	else
		failures += 1
		print("FAIL " .. name .. (if detail then ": " .. detail else ""))
	end
end

-- `run` returns true and takes under `limit` seconds. The best of five tries
-- counts: a busy machine slows some tries, a slow algorithm slows them all. A
-- try far over the limit is the algorithm's, so none follows it.
function T.fast(name: string, limit: number, run: () -> boolean)
	local best = math.huge
	for _ = 1, 5 do
		local from = os.clock()
		local right = run()
		best = math.min(best, os.clock() - from)
		if not right then
			T.check(name, false, "wrong result")
			return
		end
		if best < limit or best > 20 * limit then
			break
		end
	end
	T.check(name, best < limit, string.format("%.2f s", best))
end

-- Ends the suite: errors if any check failed, so the exit status is non-zero.
function T.done()
	if failures > 0 then
		error(failures .. " check(s) failed")
	end
	print("all checks passed")
end

return T
