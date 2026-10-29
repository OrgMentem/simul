--!strict
-- The dock (wave 2, Shell and sheets slice; CSS in sheets.css): only the keys
-- valid for the current focus (the `when` of each lib/keys.luau row), and a
-- summary of the selected agent with its cache deadline. `send` shows only
-- while the selected agent's draft has text.

local C = require("./contracts")
local Keys = require("./keys")

local Dock = {}

-- The dock node.
function Dock.render(ctx: C.ViewCtx): any
	error("not built yet: Dock.render (wave 2, Shell and sheets slice)")
end

-- The KEYS rows whose `when` holds for `ctx` (the keys sheet marks them too).
function Dock.valid(ctx: C.ViewCtx): { Keys.Key }
	error("not built yet: Dock.valid (wave 2, Shell and sheets slice)")
end

return Dock
