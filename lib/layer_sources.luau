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
-- a fact's `act`, `kind` and `weight`; ready facts by id (`parts`); the
-- place `cards` (repos); `default_on` and `own_rows` (agents, history).
-- lib/layers.luau drops those fields from a provider's answer.
local C = require("./contracts")
local LayerViews = require("./layer_views")

local Sources = {}

-- `kind`: a built-in fact's own look (branch, dirty, push, pr, issue, age),
-- as the CSS class `is-<kind>`; `tone` as a provider's (bad, warn, accent,
-- strong).
export type Bit = { text: string, tone: string?, kind: string? }
-- One folder's facts: a provider's `dirs.*` (bits, title, quiet, vals,
-- tones), plus what only a built-in gives: `act` (what a tap does; nil: the
-- project's page), `weight` (nil: from the worst tone, Facts.weight),
-- `parts` (its facts by id, ready to draw: you pick them as a provider's
-- values), `items` (lines under the folder: Health's failing checks) and
-- `actions` (buttons at its line). Items and actions are built-in only
-- until `simul_layer: 2` (dev/composable-projects-view.md rows 16 and 17,
-- the plan's step 3).
export type Fact = { bits: { Bit }, title: string?, quiet: boolean?, vals: { [string]: any }?, act: string?, weight: number?, tones: { [string]: string }?, parts: { [string]: Bit }?, items: { Item }?, actions: { Action }? }
-- A button (lib/layer_act.luau): `draft` opens the new-agent sheet in `cwd`
-- (else the folder's) with `prompt` and never sends; `open` opens the file
-- `path`; `refresh` runs the source now (Source.refresh) for `cwd`, the
-- folder, or every folder of the card when on its header. `label` may be
-- empty (an icon button); `title` is its tooltip. `key`: found by it, not
-- its place, when the act comes back (a leftover worktree's path).
export type Action = { kind: string, label: string, icon: string?, title: string?, prompt: string?, cwd: string?, path: string?, key: string? }
-- A line under a folder: its text, an optional second line, a tone and its
-- own actions. `key` is stable while the item stands (the act names it).
export type Item = { key: string, text: string, sub: string?, tone: string?, actions: { Action }? }
-- A source's answer: a provider's answer without its chip fields, and the
-- options it offers (its describe answer's). `fact_cols`: the facts you can
-- pick when they are not its `cols` (a built-in's parts). `actions`: the
-- buttons on its card's header (Health's Probe all). `notes`: a short note
-- for each area group of its card in cards by layer (Context: what the
-- folders above add), by area name (Context.area).
export type Answer = { cols: { C.LayerCol }?, totals: { C.LayerTotal }?, view: C.LayerView?, dirs: { [string]: Fact }, options: { C.LayerOption }?, fact_cols: { C.LayerCol }?, actions: { Action }?, notes: { [string]: string }? }

-- An agent count by lane for one folder (lib/v_projects.luau sums them).
export type Lanes = C.LayerLanes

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
	-- roster holds them: while a project's page is open or Health or
	-- Context is on.
	probes: { [string]: any }?,
	-- The folders that have a project card, sorted (the carded ones).
	folders: { string }?,
	-- The start budget in tokens (Contracts.budget), nil when it is off.
	budget: number?,
	-- A folder's area while the view groups by area (Answer.notes' keys);
	-- nil when it does not.
	area: ((cwd: string) -> string?)?,
	-- The roster's ui: your choices of each layer's facts and of the
	-- layers' order (lib/layer_views.luau); nil: the layers' own.
	ui: any?,
}

-- `place`: `cards` for a layer whose folders get cards of their own
-- (repos), else `row`. `default_on`: on until its chip turns it off
-- (`ui.layers_off`); else off until turned on (`ui.layers`). `own_rows`: as
-- a row, the layer draws lines of its own (agent lines, the last-session
-- line), not a fact row (LayerViews.LINES). `wants`: the context it reads
-- (Context: lanes, past, carded, probes, folders, budget, area). `shown`:
-- whether its chip shows (forge: this machine can read one). `answer`: its
-- facts, or nil while it has none to give (no store yet). `refresh`: runs
-- the source now for these folders (a `refresh` action, lib/layer_act.luau);
-- nil when it cannot.
export type Source = {
	id: string,
	label: string,
	icon: string,
	title: string,
	place: string,
	default_on: boolean,
	own_rows: boolean,
	wants: { string },
	shown: (layers: C.Layers?) -> boolean,
	answer: (ctx: Context) -> Answer?,
	refresh: ((cwds: { string }) -> ())?,
}

local function always(): boolean
	return true
end

local function plural(n: number, one: string, many: string): string
	return tostring(n) .. " " .. (if n == 1 then one else many)
end

-- The facts of `order` that `parts` has, in that order (a built-in's bits
-- are its parts in its own pick's order).
local function bits_of(parts: { [string]: Bit }, order: { string }): { Bit }
	local out: { Bit } = {}
	for _, id in order do
		if parts[id] ~= nil then table.insert(out, parts[id]) end
	end
	return out
end

-- Agents: the counts by lane. Quiet: nothing needs you and nothing works.
-- Nil with no agent.
local AGENT_FACTS = { "needs", "working", "idle" }
local function agents_fact(n: Lanes): Fact?
	local parts: { [string]: Bit } = {}
	if n.needs > 0 then parts.needs = { text = tostring(n.needs) .. " need you", tone = "warn" } end
	if n.working > 0 then parts.working = { text = tostring(n.working) .. " working", tone = "accent" } end
	if n.idle > 0 then parts.idle = { text = tostring(n.idle) .. " idle" } end
	local bits = bits_of(parts, AGENT_FACTS)
	if #bits == 0 then return nil end
	return {
		bits = bits,
		title = string.format("%d need you · %d working · %d idle", n.needs, n.working, n.idle),
		quiet = n.needs == 0 and n.working == 0,
		vals = { needs = n.needs, working = n.working, idle = n.idle },
		parts = parts,
	}
end

-- History: the last session's age and title, how many older, and sessions
-- per day over the last 7 days (oldest first). Quiet: none in `recent_s`.
local HISTORY_FACTS = { "last", "title", "older" }
local function history_fact(sessions: { C.PastSession }, now: number, recent_s: number, age: (t: number) -> string): Fact?
	local last = sessions[1]
	if last == nil then return nil end
	local week = table.create(7, 0)
	for _, s in sessions do
		local day = 7 - math.floor(math.max(now - s.at, 0) / 86400)
		if day >= 1 then week[day] += 1 end
	end
	local parts: { [string]: Bit } = { last = { text = age(last.at) }, title = { text = last.title } }
	if #sessions > 1 then parts.older = { text = tostring(#sessions - 1) .. " older" } end
	return {
		bits = bits_of(parts, HISTORY_FACTS),
		title = string.format("Last session: %s · %d in all", last.title, #sessions),
		quiet = now - last.at > recent_s,
		vals = { n = #sessions, week = week },
		parts = parts,
	}
end

-- Git: a non-default branch, changed files and commits to push; nothing for
-- a clean default branch, unless you picked its last commit (`last`), which
-- it then shows alone, quiet. Changed files take the warning tone only while
-- no agent works in the folder (`working`). `age`: the last commit's age
-- text, or nil.
local GIT_FACTS = { "branch", "changed", "push" }
local function git_fact(cwd: string, g: C.LayerGit, working: number, age: string?, last: boolean): Fact?
	local parts: { [string]: Bit } = {}
	if not g.def then parts.branch = { text = g.b, kind = "branch" } end
	if g.d > 0 then parts.changed = { text = "●" .. tostring(g.d), kind = "dirty", tone = if working == 0 then "warn" else nil } end
	if g.a > 0 then parts.push = { text = "↑" .. tostring(g.a), kind = "push" } end
	local bits = bits_of(parts, GIT_FACTS)
	if #bits == 0 and not (last and age ~= nil) then return nil end
	if age ~= nil then parts.last = { text = age } end
	local title = string.format("%s · %d changed · %d to push", g.b, g.d, g.a)
	if age ~= nil then title ..= " · last commit " .. age end
	-- Unattended changes first, then anything to commit or push. Quiet: a
	-- branch alone, or changes an agent is working on, with nothing to push.
	local unattended = g.d > 0 and working == 0
	local weight = if unattended then 2 elseif g.d > 0 or g.a > 0 then 1 else 0
	return { bits = bits, title = title, act = "git=" .. cwd, weight = weight, quiet = not unattended and g.a == 0, vals = { changed = g.d, push = g.a }, parts = parts }
end

-- Forge: open PRs and issues; nothing when both are 0. Quiet: issues alone
-- (no PR waits for a review or a merge).
local function forge_fact(f: C.LayerForge): Fact?
	if f.pr <= 0 and f.is <= 0 then return nil end
	local parts: { [string]: Bit } = {}
	if f.pr > 0 then parts.pr = { text = plural(f.pr, "PR", "PRs"), kind = "pr" } end
	if f.is > 0 then parts.is = { text = plural(f.is, "issue", "issues"), kind = "issue" } end
	return { bits = bits_of(parts, { "pr", "is" }), title = plural(f.pr, "open PR", "open PRs") .. " · " .. plural(f.is, "open issue", "open issues"), weight = if f.pr > 0 then 1 else 0, quiet = f.pr == 0, vals = { pr = f.pr, is = f.is }, parts = parts }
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
	default_on = true,
	own_rows = true,
	wants = { "lanes" },
	shown = always,
	answer = function(ctx: Context): Answer?
		local dirs: { [string]: Fact } = {}
		for cwd, n in ctx.lanes or {} do
			dirs[cwd] = agents_fact(n)
		end
		return {
			cols = { { id = "needs", label = "Need you" }, { id = "working", label = "Working" }, { id = "idle", label = "Idle" } },
			view = { shape = "list", bar = "needs", place = "row", facts = AGENT_FACTS },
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
			fact_cols = { { id = "last", label = "Last session" }, { id = "title", label = "Title" }, { id = "older", label = "Older" } },
			view = { shape = "list", bar = "n", place = "row", facts = HISTORY_FACTS },
			dirs = dirs,
		}
	end,
}

local GIT: Source = {
	id = "git",
	label = "Git",
	icon = "branch",
	title = "Branch, changed files, commits to push",
	place = "row",
	default_on = false,
	own_rows = false,
	wants = { "lanes" },
	shown = always,
	answer = function(ctx: Context): Answer?
		local layers = ctx.layers
		if layers == nil then return nil end
		local dirs: { [string]: Fact } = {}
		-- Whether you picked the last commit, which a clean repo then shows.
		local slots = LayerViews.slots(ctx.ui or {}, { id = "git", place = "row", own_rows = false, view = { facts = GIT_FACTS } })
		local last = table.find(slots.head, "last") ~= nil or table.find(slots.row, "last") ~= nil
		for cwd, g in layers.git do
			dirs[cwd] = git_fact(cwd, g, ctx.working(cwd), if g.t > 0 then ctx.age(g.t) else nil, last)
		end
		return {
			-- Its values share their facts' ids, so a pick chooses the bars.
			cols = { { id = "changed", label = "Changed" }, { id = "push", label = "To push" } },
			fact_cols = { { id = "branch", label = "Branch" }, { id = "changed", label = "Changed" }, { id = "push", label = "To push" }, { id = "last", label = "Last commit" } },
			view = { shape = "list", bar = "changed", facts = GIT_FACTS },
			dirs = dirs,
		}
	end,
}

local FORGE: Source = {
	id = "forge",
	label = "Forge",
	icon = "merge",
	title = "Open pull requests and issues",
	place = "row",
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
			view = { shape = "list", bar = "pr", facts = { "pr", "is" } },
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
		return { view = { shape = "list" }, dirs = dirs }
	end,
}

-- Health and Context (0.198.0): the project page's checks and start, from
-- the host's probes (lib/health_layers.luau, which cannot require this
-- module: it would be a cycle).
local HealthLayers = require("./health_layers")
local HEALTH = HealthLayers.HEALTH :: Source
local CONTEXT = HealthLayers.CONTEXT :: Source

-- The built-ins, in their order; their ids are no provider's to take.
Sources.BUILTIN = { AGENTS, HISTORY, GIT, HEALTH, CONTEXT, FORGE, REPOS } :: { Source }

-- A provider as a source: its chip and its checked facts as they came
-- (lib/layers.luau).
function Sources.provider(p: C.LayerProvider): Source
	return {
		id = p.id,
		label = p.label,
		icon = p.icon,
		title = p.title,
		place = "row",
		default_on = false,
		own_rows = false,
		wants = {},
		shown = always,
		answer = function(): Answer?
			return { cols = p.cols, totals = p.totals, view = p.view, dirs = p.dirs :: any, options = p.options }
		end,
	}
end

-- Every layer in the order the chips and the views show them: agents,
-- history, git, the providers by id, health, context, forge, repos.
function Sources.list(layers: C.Layers?): { Source }
	local out: { Source } = { AGENTS, HISTORY, GIT }
	for _, p in if layers ~= nil then layers.providers else {} do
		table.insert(out, Sources.provider(p))
	end
	table.insert(out, HEALTH)
	table.insert(out, CONTEXT)
	table.insert(out, FORGE)
	table.insert(out, REPOS)
	return out
end

return Sources
