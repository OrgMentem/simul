--!strict
-- The cached `require` of lib/once.luau, and the files on a render, key or poll
-- path: one that requires inside a function must have it (Tern's `require` asks
-- the file system on every call).
local once = require("../lib/once")
local T = require("./helpers/check")

local loads: { [string]: number } = {}
local failing = true
local cached = once(function(path: string): any
	loads[path] = (loads[path] or 0) + 1
	if path == "./cycle" and failing then
		error("cycle")
	end
	return { path = path }
end)

T.check("a path loads once", cached("./a") == cached("./a") and loads["./a"] == 1)
T.check("each path has its own module", cached("./b").path == "./b" and cached("./a").path == "./a")
T.check("a failed load raises", not pcall(cached, "./cycle"))
failing = false
T.check("and is not kept", cached("./cycle").path == "./cycle" and loads["./cycle"] == 2)

T.done()
