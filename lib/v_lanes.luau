--!strict
-- View 1, "agents" (wave 2, Agents view slice; CSS in lanes.css): four
-- exclusive lanes in two stacks, `a` (needs you above working) and `b` (idle
-- above fleet). CSS decides the layout: four columns above 1100 px, two stacks
-- to 641 px, one lane at a time at 640 px or less (root class is-lane-<lane>).
--
-- Node keys: `lanes` > `a` | `b` > `<lane>` > `head` | `body` > `a<pane>`
-- (Contracts.path_card). Each lane body scrolls on its own. Agents come in
-- Model.lane order; the header shows the name, the count and Model.fact. When
-- nobody needs the user the needs-you body holds the all-clear panel and gives
-- its width to the others (root class is-all-clear).

local C = require("./contracts")

local Lanes = {}

-- The lanes (key `lanes`); roster.luau puts it in `main.app.body`.
function Lanes.render(ctx: C.ViewCtx): any
	error("not built yet: Lanes.render (wave 2, Agents view slice)")
end

return Lanes
