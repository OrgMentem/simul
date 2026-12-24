--!strict
-- Tern's `require` asks the file system (stats and canonicalize, 50-70 us)
-- before it looks in its module cache, on every call. A file that requires
-- inside a function on each render, poll or tick keeps the results here:
--   local require = require("./lib/once")(function(path: string): any return (require(path)) end)
-- The loader is written in the calling file because `require` resolves a path
-- relative to the chunk that calls it; the parentheses keep it from being a
-- tail call, which would lose that chunk.
return function(load: (path: string) -> any): (path: string) -> any
	local loaded: { [string]: any } = {}
	return function(path: string): any
		local module = loaded[path]
		if module == nil then
			-- An error leaves nothing behind: a load cycle can succeed later.
			module = load(path)
			loaded[path] = module
		end
		return module
	end
end
