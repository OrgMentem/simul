--!strict
-- The top bar, the notes under it and the phone's lane tabs (wave 2, Agents
-- view slice; CSS in top.css). Both views show them.
--
-- Node keys under `main.app`: `top`, `note`, `banner`, `tabs` > `t-<lane>`
-- (Contracts.path_tab). roster.luau places them in that order above `body`.

local C = require("./contracts")

local Top = {}

-- The bar (key `top`): the brand, the view tabs (1 agents · 2 projects), one
-- chip per lane with its count (amber only for needs you; a zero count is
-- muted), the sync status (`synced 11:52`, `refreshing…`, `refresh failed`)
-- and the settings and keys icon buttons.
function Top.render(ctx: C.ViewCtx): any
	error("not built yet: Top.render (wave 2, Agents view slice)")
end

-- The other-window note (key `note`): `window 2: 1 needs you · open the
-- roster there`, from `facts.others`; nil when no other summary is fresh.
function Top.note(ctx: C.ViewCtx): any?
	error("not built yet: Top.note (wave 2, Agents view slice)")
end

-- The banner (key `banner`) over the last good lanes: `not updating` when the
-- list is stale (actions off), or the listing error with `next try in Ns` and
-- retry (`r`); nil otherwise.
function Top.banner(ctx: C.ViewCtx): any?
	error("not built yet: Top.banner (wave 2, Agents view slice)")
end

-- The lane tabs (key `tabs`, children `t-<lane>` with their counts); CSS shows
-- them only at 640 px or less, where one lane shows at a time.
function Top.tabs(ctx: C.ViewCtx): any
	error("not built yet: Top.tabs (wave 2, Agents view slice)")
end

return Top
