--!strict
-- View 2, "projects" (wave 2, Projects view slice; CSS in projects.css). It
-- answers: which projects have agents now, which needs the user first, how many
-- agents work, wait, idle or need care in each, what each working agent does,
-- and which projects have no working agent.
--
-- Node keys: `projects` > `needs` > `a<pane>` (the needs-you strip:
-- Card.render(ctx, agent, "compact") in queue order) and `projects` > `p<i>` >
-- `a<pane>` (one box per Model.projects entry; Contracts.path_project_agent).
-- A box header shows the state counts and the earliest cache deadline; its
-- rows show the lamp, the title and the state or progress; care notes (older
-- omp, parked); `+ new` opens the new-agent sheet with the project's directory.
-- The unknown project comes last and has `+ new` disabled.

local C = require("./contracts")

local Projects = {}

-- The view (key `projects`); roster.luau puts it in `main.app.body`.
function Projects.render(ctx: C.ViewCtx): any
	error("not built yet: Projects.render (wave 2, Projects view slice)")
end

-- The panes in reading order (the strip, then each box) for j/k, with the
-- node path of each, so roster.luau can reveal the cursor.
function Projects.order(ctx: C.ViewCtx): { { pane: number, path: string } }
	error("not built yet: Projects.order (wave 2, Projects view slice)")
end

return Projects
