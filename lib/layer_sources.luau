--!strict
-- The layer seam (dev/composable-projects-view.md, "The seam"): every layer
-- of the projects view is a source with one shape, the built-ins (agents,
-- history, git, forge, repos) and each layer provider alike. A source names
-- its chip, says where project cards may show it, and answers facts by
-- folder in the shape a provider's JSON answer has
-- (docs/reference/layer-providers.md), so Facts.columns only merges answers.
-- Pure: no tern, no I/O.
--
-- What the built-ins still do that the provider contract cannot say yet:
-- a fact's `act`, `kind`, `weight` and `widget`; the places `head` (git) and
-- `cards` (repos); `default_on` and `own_rows` (agents, history); and the
-- context in `wants`. lib/layers.luau drops those fields from a provider's
-- answer.
local C = require("./contracts")

local Sources = {}

-- `kind`: a built-in fact's own look (branch, dirty, push, pr, issue, age),
-- as the CSS class `is-<kind>`; `tone` as a provider's (bad, warn, accent,
-- strong).
export type Bit = { text: string, tone: string?, kind: string? }
-- One folder's facts: a provider's `dirs.*` (bits, title, quiet, vals), plus
-- what only a built-in gives today: `act` (what a tap does; nil: the
-- project's page), `weight` (nil: from the worst tone, Facts.weight) and
-- `widget` (the bits its widget on the header line shows; nil: the first).
export type Fact = { bits: { Bit }, title: string?, quiet: boolean?, vals: { [string]: any }?, act: string?, weight: number?, widget: { Bit }? }
-- A source's answer: a provider's answer without its chip fields.
export type Answer = { cols: { C.LayerCol }?, totals: { C.LayerTotal }?, view: C.LayerView?, dirs: { [string]: Fact } }

-- An agent count by lane for one folder (lib/v_projects.luau sums them).
export type Lanes = { needs: number, working: number, idle: number }

-- What a source may read besides its own data: Simul's state at this render.
export type Context = {
	-- The store lib/layers.luau fills (git, forge, repos, the providers).
	layers: C.Layers?,
	-- The chips that are on (Facts.columns reads it, no source does).
	on: C.LayersOn?,
	-- Agents working in a folder (git's warning tone).
	working: (cwd: string) -> number,
	-- A last-commit epoch second as an age text: long (git's title) and short
	-- (a repo's fact, `3d`).
	age: (t: number) -> string,
	short_age: (t: number) -> string,
	-- Whether a folder has a project card.
	carded: (cwd: string) -> boolean,
	-- Now, and how recent a repo's last commit or a past session must be not
	-- to be quiet.
	now: number,
	recent_s: number,
	-- The agents by lane, and the past sessions (newest first), by folder.
	lanes: { [string]: Lanes }?,
	past: { [string]: { C.PastSession } }?,
	-- The host's probes by folder (kv `probes_v1`, lib/probe.luau), as the
	-- roster holds them: today only while a project's page is open. Health
	-- and Context will read them (the HEALTH session, 2026-11-21).
	probes: { [string]: any }?,
}

-- `place`: where project cards show the layer when neither you nor the
-- layer chose (lib/layer_views.luau): `head` beside the name, `line` (a
-- provider's: a row unless its view says line), `row` a row of its own, or
-- `cards` a card of its own for each folder (repos). `places`: the places a
-- layer's sheet offers (none for `cards`). `default_on`: on until its chip
-- turns it off (`ui.layers_off`); else off until turned on (`ui.layers`).
-- `own_rows`: as a row, the layer draws lines of its own (agent lines, the
-- last-session line), not a fact row; `row_label` names that place in its
-- sheet. `wants`: the context it reads (Context: lanes, past, carded).
-- `shown`: whether its chip shows (forge: this machine can read one).
-- `answer`: its facts, or nil while it has none to give (no store yet).
export type Source = {
	id: string,
	label: string,
	icon: string,
	title: string,
	place: string,
	places: { string },
	default_on: boolean,
	own_rows: boolean,
	row_label: string?,
	wants: { string },
	shown: (layers: C.Layers?) -> boolean,
	answer: (ctx: Context) -> Answer?,
}

local LINE_PLACES = { "line", "row", "off" }
local HEAD_PLACES = { "head", "row", "off" }
local NO_PLACES: { string } = {}

local function always(): boolean
	return true
end

local function plural(n: number, one: string, many: string): string
	return tostring(n) .. " " .. (if n == 1 then one else many)
end

-- Agents: the counts by lane. Its widget shows what needs you and what
-- works, never idle (user, 2026-11-21: "probably needs and working
-- only"). Quiet: nothing needs you and nothing works. Nil with no agent.
local function agents_fact(n: Lanes): Fact?
	local widget: { Bit } = {}
	if n.needs > 0 then table.insert(widget, { text = tostring(n.needs) .. " need you", tone = "warn" }) end
	if n.working > 0 then table.insert(widget, { text = tostring(n.working) .. " working", tone = "accent" }) end
	local bits = table.clone(widget)
	if n.idle > 0 then table.insert(bits, { text = tostring(n.idle) .. " idle" }) end
	if #bits == 0 then return nil end
	return {
		bits = bits,
		title = string.format("%d need you · %d working · %d idle", n.needs, n.working, n.idle),
		quiet = n.needs == 0 and n.working == 0,
		vals = { needs = n.needs, working = n.working, idle = n.idle },
		widget = widget,
	}
end

-- History: the last session's age and title, how many older, and sessions
-- per day over the last 7 days (oldest first). Quiet: none in `recent_s`.
local function history_fact(sessions: { C.PastSession }, now: number, recent_s: number, age: (t: number) -> string): Fact?
	local last = sessions[1]
	if last == nil then return nil end
	local week = table.create(7, 0)
	for _, s in sessions do
		local day = 7 - math.floor(math.max(now - s.at, 0) / 86400)
		if day >= 1 then week[day] += 1 end
	end
	local bits: { Bit } = { { text = age(last.at) }, { text = last.title } }
	if #sessions > 1 then table.insert(bits, { text = tostring(#sessions - 1) .. " older" }) end
	return {
		bits = bits,
		title = string.format("Last session: %s · %d in all", last.title, #sessions),
		quiet = now - last.at > recent_s,
		vals = { n = #sessions, week = week },
	}
end

-- Git: a non-default branch, changed files and commits to push; nothing for
-- a clean default branch. Changed files take the warning tone only while no
-- agent works in the folder (`working`). `age`: the last commit's age text,
-- or nil.
local function git_fact(cwd: string, g: C.LayerGit, working: number, age: string?): Fact?
	local bits: { Bit } = {}
	if not g.def then table.insert(bits, { text = g.b, kind = "branch" }) end
	if g.d > 0 then table.insert(bits, { text = "●" .. tostring(g.d), kind = "dirty", tone = if working == 0 then "warn" else nil }) end
	if g.a > 0 then table.insert(bits, { text = "↑" .. tostring(g.a), kind = "push" }) end
	if #bits == 0 then return nil end
	local title = string.format("%s · %d changed · %d to push", g.b, g.d, g.a)
	if age ~= nil then title ..= " · last commit " .. age end
	-- Unattended changes first, then anything to commit or push. Quiet: a
	-- branch alone, or changes an agent is working on, with nothing to push.
	local unattended = g.d > 0 and working == 0
	local weight = if unattended then 2 elseif g.d > 0 or g.a > 0 then 1 else 0
	return { bits = bits, title = title, act = "git=" .. cwd, weight = weight, quiet = not unattended and g.a == 0, vals = { d = g.d, a = g.a } }
end

-- Forge: open PRs and issues; nothing when both are 0. Quiet: issues alone
-- (no PR waits for a review or a merge).
local function forge_fact(f: C.LayerForge): Fact?
	if f.pr <= 0 and f.is <= 0 then return nil end
	local bits: { Bit } = {}
	if f.pr > 0 then table.insert(bits, { text = plural(f.pr, "PR", "PRs"), kind = "pr" }) end
	if f.is > 0 then table.insert(bits, { text = plural(f.is, "issue", "issues"), kind = "issue" }) end
	return { bits = bits, title = plural(f.pr, "open PR", "open PRs") .. " · " .. plural(f.is, "open issue", "open issues"), weight = if f.pr > 0 then 1 else 0, quiet = f.pr == 0, vals = { pr = f.pr, is = f.is } }
end

-- Repos: a repository with no project card, its last commit's age; quiet
-- when that commit is older than `recent_s` (cards by project then give it
-- no card of its own).
local function repo_fact(repo: C.LayerRepo, age: string?, recent: boolean): Fact
	return {
		bits = { { text = age or "no commit", kind = "age" } },
		title = repo.n .. (if age ~= nil then " · last commit " .. age else " · no commit") .. " · open in the git block",
		act = "git=" .. repo.c,
		quiet = not recent,
	}
end

local AGENTS: Source = {
	id = "agents",
	label = "Agents",
	icon = "users",
	title = "The agents in each project",
	place = "row",
	places = LINE_PLACES,
	default_on = true,
	own_rows = true,
	row_label = "Rows",
	wants = { "lanes" },
	shown = always,
	answer = function(ctx: Context): Answer?
		local dirs: { [string]: Fact } = {}
		for cwd, n in ctx.lanes or {} do
			dirs[cwd] = agents_fact(n)
		end
		return {
			cols = { { id = "needs", label = "Need you" }, { id = "working", label = "Working" }, { id = "idle", label = "Idle" } },
			view = { shape = "list", span = 1, bar = "needs", place = "row" },
			dirs = dirs,
		}
	end,
}

local HISTORY: Source = {
	id = "history",
	label = "History",
	icon = "history",
	title = "Past sessions in each project's folder",
	place = "row",
	places = LINE_PLACES,
	default_on = true,
	own_rows = true,
	wants = { "past", "carded" },
	shown = always,
	answer = function(ctx: Context): Answer?
		local dirs: { [string]: Fact } = {}
		for cwd, sessions in ctx.past or {} do
			if ctx.carded(cwd) then dirs[cwd] = history_fact(sessions, ctx.now, ctx.recent_s, ctx.short_age) end
		end
		return {
			cols = { { id = "n", label = "Sessions" }, { id = "week", label = "Per day", kind = "trend" } },
			view = { shape = "list", span = 1, bar = "n", place = "row" },
			dirs = dirs,
		}
	end,
}

local GIT: Source = {
	id = "git",
	label = "Git",
	icon = "branch",
	title = "Branch, changed files, commits to push",
	place = "head",
	places = HEAD_PLACES,
	default_on = false,
	own_rows = false,
	wants = { "lanes" },
	shown = always,
	answer = function(ctx: Context): Answer?
		local layers = ctx.layers
		if layers == nil then return nil end
		local dirs: { [string]: Fact } = {}
		for cwd, g in layers.git do
			dirs[cwd] = git_fact(cwd, g, ctx.working(cwd), if g.t > 0 then ctx.age(g.t) else nil)
		end
		return {
			cols = { { id = "d", label = "Changed" }, { id = "a", label = "To push" } },
			view = { shape = "list", span = 1, bar = "d" },
			dirs = dirs,
		}
	end,
}

local FORGE: Source = {
	id = "forge",
	label = "Forge",
	icon = "merge",
	title = "Open pull requests and issues",
	place = "line",
	places = LINE_PLACES,
	default_on = false,
	own_rows = false,
	wants = {},
	-- gh, a Forgejo token or a provider that fills forge.
	shown = function(layers: C.Layers?): boolean
		return layers ~= nil and layers.have.forge
	end,
	answer = function(ctx: Context): Answer?
		local layers = ctx.layers
		if layers == nil then return nil end
		local dirs: { [string]: Fact } = {}
		for cwd, f in layers.forge do
			dirs[cwd] = forge_fact(f)
		end
		return {
			cols = { { id = "pr", label = "PRs" }, { id = "is", label = "Issues" } },
			view = { shape = "list", span = 1, bar = "pr" },
			dirs = dirs,
		}
	end,
}

-- Repos brings folders of its own: the repositories under the roots that no
-- project card shows (the first entry for a folder wins).
local REPOS: Source = {
	id = "repos",
	label = "Repos",
	icon = "folder",
	title = "Repositories without a project card",
	place = "cards",
	places = NO_PLACES,
	default_on = false,
	own_rows = false,
	wants = { "carded" },
	shown = always,
	answer = function(ctx: Context): Answer?
		local layers = ctx.layers
		if layers == nil then return nil end
		local dirs: { [string]: Fact } = {}
		for _, repo in layers.repos do
			if not ctx.carded(repo.c) and dirs[repo.c] == nil then
				dirs[repo.c] = repo_fact(repo, if repo.t > 0 then ctx.short_age(repo.t) else nil, repo.t >= ctx.now - ctx.recent_s)
			end
		end
		return { view = { shape = "list", span = 1 }, dirs = dirs }
	end,
}

-- The built-ins, in their order; their ids are no provider's to take.
Sources.BUILTIN = { AGENTS, HISTORY, GIT, FORGE, REPOS } :: { Source }

-- A provider as a source: its chip and its checked facts as they came
-- (lib/layers.luau).
function Sources.provider(p: C.LayerProvider): Source
	return {
		id = p.id,
		label = p.label,
		icon = p.icon,
		title = p.title,
		place = "line",
		places = LINE_PLACES,
		default_on = false,
		own_rows = false,
		wants = {},
		shown = always,
		answer = function(): Answer?
			return { cols = p.cols, totals = p.totals, view = p.view, dirs = p.dirs :: any }
		end,
	}
end

-- Every layer in the order the chips and the views show them: agents,
-- history, git, the providers by id, forge, repos.
function Sources.list(layers: C.Layers?): { Source }
	local out: { Source } = { AGENTS, HISTORY, GIT }
	for _, p in if layers ~= nil then layers.providers else {} do
		table.insert(out, Sources.provider(p))
	end
	table.insert(out, FORGE)
	table.insert(out, REPOS)
	return out
end

return Sources
