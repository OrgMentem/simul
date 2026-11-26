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

-- Ends the suite: errors if any check failed, so the exit status is non-zero.
function T.done()
	if failures > 0 then
		error(failures .. " check(s) failed")
	end
	print("all checks passed")
end

return T
