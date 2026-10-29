--!strict
-- To-do progress (wave 1, Transcript slice): normalizes an omp `todo` tool
-- result's `details` (phases, tasks, status) into `Progress`
-- (lib/contracts.luau). Raw details never leave this function.

local C = require("./contracts")

local Progress = {}

-- nil when `details` is not a todo result; `tasks` only when `with_tasks`.
function Progress.from_details(details: any, with_tasks: boolean): C.Progress?
	error("not built yet: Progress.from_details (wave 1, Transcript slice)")
end

return Progress
