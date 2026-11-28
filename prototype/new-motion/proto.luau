--!strict
-- PROTOTYPE (new-motion, 2026-11-28). The user: "opening simul's new agent sheet
-- looks quite janky (i'm viewing mobile). how can you smooth and animate these
-- changes to open/close and back/forth between the new agent pages?"
--   0 today   the roster vanishes as the form rises; the pages cut; on close
--             the row is empty for 200 ms, then the roster pops back
--   A motion  the roster stays drawn under the rising form and fades out; the
--             page that comes in slides from its side (forward from the
--             right, back from the left) and the fields rise; on close the
--             roster and the row fade back in under the sinking form
--
-- The design code lives in lib/v_new.luau and roster.luau behind
-- `NewView.motion`, its CSS in prototype/new-motion/motion.css; this file
-- only sets the switch from the bar and wires the bar. Delete this folder
-- with the prototype.
local Bar = require("./protobar")
local NewView = require("../../lib/v_new")

local P = {}

Bar.setup({
	name = "new-motion",
	kv = "proto_new_motion",
	default = "a",
	designs = {
		{ key = "today", letter = "0", label = "today" },
		{ key = "a", letter = "A", label = "crossfade, pages slide" },
	},
})

local enabled = tern ~= nil and Bar.enabled() and tern.getenv("SIMUL_FIXTURE") == "1"

-- Before the roster draws: the design to draw.
function P.sync()
	NewView.motion = enabled and Bar.design() == "a"
end

function P.render_bar(rerender: () -> ()): any?
	return if enabled then Bar.render(rerender) else nil
end

function P.resized(rerender: () -> ())
	if enabled then
		Bar.resized(rerender)
	end
end

function P.key(key: any, rerender: () -> ()): boolean
	return enabled and Bar.key(key, rerender)
end

function P.act(act: string?, value: string?, rerender: () -> ()): boolean
	return enabled and Bar.act(act, value, rerender)
end

return P
