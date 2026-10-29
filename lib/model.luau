--!strict
-- Block-side presentation model (wave 1, Model slice). Reads the window's list
-- (lib/contracts.luau `List`) and derives what the views draw. Pure: no `tern`
-- calls, so tests/model.test.luau runs it with plain `luau`.

local C = require("./contracts")

local Model = {}

export type Project = {
	name: string, -- "" for the unknown project
	color: number, -- 1..8, stable per name
	cwd: string?, -- the directory `+ new` uses; nil disables `+ new`
	agents: { C.Agent },
	needs: number,
	working: number,
	idle: number,
	care: number, -- parked, exited or outdated agents
	deadline: number?, -- the earliest cache deadline of its needs-you agents
	outdated: number,
	parked: number,
}

-- Reads a kv value as a List; nil when absent, malformed or another schema.
function Model.read(raw: any): C.List?
	error("not built yet: Model.read (wave 1, Model slice)")
end

-- Whether a list is too old to act on (Contracts.TIME.list_stale_s).
function Model.stale(list: C.List?, now: number): boolean
	error("not built yet: Model.stale (wave 1, Model slice)")
end

-- One lane's agents in display order: needs in queue order; working with each
-- loop holder right before the partner that waits on it; idle most recent
-- first; fleet parked before exited.
function Model.lane(list: C.List, lane: C.Lane): { C.Agent }
	error("not built yet: Model.lane (wave 1, Model slice)")
end

-- The lane header's one fact ("next cold in 1m", "1 at 70% context",
-- "oldest 2d", "2 parked"); nil when there is none.
function Model.fact(list: C.List, lane: C.Lane, now: number): string?
	error("not built yet: Model.fact (wave 1, Model slice)")
end

-- "now", "3m", "2h", "2d": never seconds.
function Model.age(seconds: number): string
	error("not built yet: Model.age (wave 1, Model slice)")
end

-- The cache clock at `now`: its fill (0..1, rounded to 5 %) and its tone, by
-- the bar's rule (amber while warm or unknown, red in the last quarter, cold).
function Model.clock(cache: C.Cache?, now: number): (number, C.Tone)
	error("not built yet: Model.clock (wave 1, Model slice)")
end

-- The base.css width class for a fill 0..1 ("ar-w-0" .. "ar-w-100").
function Model.width_class(fill: number): string
	error("not built yet: Model.width_class (wave 1, Model slice)")
end

-- View 2's projects: needs-you projects first by their earliest deadline, then
-- by agent count, then by name; the unknown project last.
function Model.projects(list: C.List, now: number): { Project }
	error("not built yet: Model.projects (wave 1, Model slice)")
end

-- A stable colour index 1..8 for a project name ("" gets 7, slate).
function Model.color(project: string): number
	error("not built yet: Model.color (wave 1, Model slice)")
end

-- The card's reason text: "asks", "offers", "blocked", "done", "unsure",
-- "dialog", "waiting", "failed", "loop stopped", "waiting on <title>"; with
-- open to-dos appended ("asks · 4 of 6 to-dos open" uses progress when known).
function Model.reason_label(agent: C.Agent): string?
	error("not built yet: Model.reason_label (wave 1, Model slice)")
end

-- Whether the roster may send text to this agent: idle (finished or not) and
-- not waiting for input, not working, not exited, not parked.
function Model.can_send(agent: C.Agent): boolean
	error("not built yet: Model.can_send (wave 1, Model slice)")
end

return Model
