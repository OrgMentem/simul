--!strict
-- The layer (wave 2, Shell and sheets slice; CSS in sheets.css): one sheet at
-- a time over a scrim. Kinds (Contracts SheetKind): settings, keys (rows from
-- lib/keys.luau), restart, close, interrupt, new agent.
--
-- Node keys: `layer` > `scrim` > `sheet` > `head` | `body` | `foot`; the
-- cursor rows are `body` > `row-<n>` (Contracts.path_sheet_row). Close,
-- interrupt and deleting a draft name the agent and start on Cancel. Clicks
-- reach the sheet without pointer-events overrides (Tern 0.9.6 and later).

local C = require("./contracts")

local Sheets = {}

-- The layer node; nil when no sheet is open.
function Sheets.render(ctx: C.ViewCtx): any?
	error("not built yet: Sheets.render (wave 2, Shell and sheets slice)")
end

-- How many rows the open sheet's cursor moves over (0 when none is open).
function Sheets.rows(ctx: C.ViewCtx): number
	error("not built yet: Sheets.rows (wave 2, Shell and sheets slice)")
end

return Sheets
