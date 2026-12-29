--!strict
-- The built-in layers and layer providers use the same source shape.
-- A source names its chip and says where project cards can show it.
-- It supplies facts by folder in the provider's JSON shape
-- (docs/reference/layer-providers.md), so Facts.columns only merges answers.
-- Built-in sources include agents, Git and forge.
-- Pure: no tern, no I/O.
--
-- What the built-ins still do that the provider contract cannot say yet:
-- a fact's `act`; ready facts by id (`parts`); `default_on` and `own_rows`
-- (agents); an answer's `notes`.
local C = require("./contracts")
local LayerViews = require("./layer_views")

local Sources = {}

-- `kind`: a named fact look (branch, dirty, push, pr, issue, age);
-- `tone`: bad, warn, accent or strong; built-ins also use live for running work.
export type Bit = C.LayerBit
-- One folder's facts: a provider's `dirs.*` (bits, title, quiet, vals,
-- tones, weight, items, lines, tap, actions), plus what only a built-in
-- gives: `act` (what a tap does; nil: the project's page), `parts` (its
-- facts by id, ready to draw: you pick them as a provider's values) and
-- `many` (a fact that is several bits, Run's runs). `items`: lines under
-- the folder whatever you pick; `lines`: the lines of each fact, under the
-- folder while that fact is in the row (its row form: Health's failing
-- checks, Git's changed files; a provider's since `simul_layer: 3`);
-- `actions`: buttons at its line. A provider gives items and actions since
-- `simul_layer: 2`.
export type Fact = { bits: { Bit }, title: string?, quiet: boolean?, vals: { [string]: any }?, act: string?, weight: number?, tones: { [string]: string }?, parts: { [string]: Bit }?, many: { [string]: { Bit } }?, items: { Item }?, lines: { [string]: { Item } }?, tap: Action?, actions: { Action }? }
-- A button and a line under a folder (lib/contracts.luau LayerAction and
-- LayerItem).
export type Action = C.LayerAction
export type Item = C.LayerItem
-- A source's answer: a provider's answer without its chip fields, and the
-- options it offers (its describe answer's). `fact_cols`: the facts you can
-- pick when they are not its `cols` (a built-in's parts). `actions`: the
-- buttons on its card's header (Health's Probe all). `notes`: a short note
-- for each sphere group of its card in cards by layer (Context: what the
-- folders above add), by sphere name (Context.sphere).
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
	-- A commit's age as long text and a past session's age as short text.
	age: (t: number) -> string,
	short_age: (t: number) -> string,
	-- Whether a folder has a project card.
	carded: (cwd: string) -> boolean,
	-- Now, and how recent a past session must be not to be quiet.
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
	-- A folder's sphere while the view groups by sphere (Answer.notes' keys);
	-- nil when it does not.
	sphere: ((cwd: string) -> string?)?,
	-- The roster's ui: your choices of each layer's facts and of the
	-- layers' order (lib/layer_views.luau); nil: the layers' own.
	ui: any?,
	-- The roster's home window, by name (Contracts.window_name): Run shows
	-- only the runs this window started, which it alone can act on.
	window: string?,
}

-- `default_on`: on until its chip turns it off
-- (`ui.layers_off`); else off until turned on (`ui.layers`). `own_rows`: as
-- a row, the layer draws lines of its own (agent lines, the last-session
-- line), not a fact row (LayerViews.LINES). `wants`: the context it reads
-- (Context: lanes, past, carded, probes, folders, budget, sphere). `shown`:
-- whether its chip shows (forge: this machine can read one). `answer`: its
-- facts, or nil while it has none to give (no store yet). `refresh`: runs
-- the source now for these folders in the given roster (a `refresh` action,
-- lib/layer_act.luau); nil when it cannot. `weighs`: the rule its weights
-- follow, for the ⓘ of a card on Heaviest first (lib/line_order.luau;
-- user, 2026-11-24: one rule per layer). Keep it in step with the weights
-- the source sets; a provider has none and the ⓘ says the layer's general rule.
export type Source = {
	id: string,
	label: string,
	icon: string,
	title: string,
	default_on: boolean,
	own_rows: boolean,
	wants: { string },
	shown: (layers: C.Layers?) -> boolean,
	answer: (ctx: Context) -> Answer?,
	refresh: ((cwds: { string }, ui: C.Ui?) -> ())?,
	weighs: string?,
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

-- Agents: the counts by lane, then the last closed session's age and
-- title, how many older, and sessions per day over the last 7 days (oldest
-- first; History, its own layer until 0.221.0). Past sessions count only in
-- folders with a project card. Quiet: nothing needs you, nothing works and
-- no session in `recent_s`. Nil with no agent and no past session.
-- In the header the counts by lane are dots (`kind = "lane"`): a dot for
-- each agent in that lane under the project's name, which lib/v_projects.luau
-- draws (user, 2026-11-27); in cards by layer they are dots too, from these
-- counts (bit_nodes). `new` and
-- `session` are no counts, and lib/v_projects.luau draws them too: `new`
-- the button that opens the new-agent form in the project's primary
-- folder, in the header or as a line after the agent lines; `session` the
-- last-session line, the row form of `last` (one line in the sheet, Last
-- session: its age in the header, its line in the row). The session's
-- title and how many are older are in the header's tooltip, and with Last
-- session checked in cards by layer (its col's `card`), not facts of their
-- own in the sheet. Agents' card in cards by layer shows only what its
-- header and row have checked (LayerViews.card_facts; user, 2026-11-27:
-- the session title showed there with that toggle off).
local AGENT_FACTS = { "needs", "working", "idle", "last", "title", "older" }
Sources.LANES = LayerViews.LANES
Sources.NEW_AGENT = "new"
Sources.SESSION_LINE = "session"
local function agents_fact(n: Lanes?, sessions: { C.PastSession }, now: number, recent_s: number, age: (t: number) -> string): Fact?
	local parts: { [string]: Bit } = {}
	local needs, working, idle = if n ~= nil then n.needs else 0, if n ~= nil then n.working else 0, if n ~= nil then n.idle else 0
	if needs > 0 then parts.needs = { text = tostring(needs) .. (if needs == 1 then " needs you" else " need you"), tone = "warn", kind = "lane" } end
	if working > 0 then parts.working = { text = tostring(working) .. " working", tone = "live", kind = "lane" } end
	if idle > 0 then parts.idle = { text = tostring(idle) .. " idle", kind = "lane" } end
	-- The words of the dots' tooltip (lib/v_projects.luau dots_of).
	local done, waits = if n ~= nil then n.done or 0 else 0, if n ~= nil then n.waits or 0 else 0
	local titles: { string } = {}
	if needs + working + idle > 0 then
		table.insert(titles, string.format("%d %s%s · %d working%s · %d idle", needs - done, if needs - done == 1 then "needs you" else "need you",
			if done > 0 then " · " .. done .. " done" else "", working - waits, if waits > 0 then " · " .. waits .. " waiting" else "", idle))
	end
	local week = table.create(7, 0)
	local last = sessions[1]
	if last ~= nil then
		for _, s in sessions do
			local day = 7 - math.floor(math.max(now - s.at, 0) / 86400)
			if day >= 1 then week[day] += 1 end
		end
		parts.last = { text = age(last.at) }
		parts.title = { text = last.title }
		if #sessions > 1 then parts.older = { text = tostring(#sessions - 1) .. " older" } end
		table.insert(titles, string.format("Last session: %s · %d in all", last.title, #sessions))
	end
	local bits = bits_of(parts, AGENT_FACTS)
	if #bits == 0 then return nil end
	return {
		bits = bits,
		title = table.concat(titles, " · "),
		weight = if needs > 0 then 2 elseif working > 0 then 1 else 0,
		quiet = needs == 0 and working == 0 and (last == nil or now - last.at > recent_s),
		vals = { needs = needs, done = done, working = working, waits = waits, idle = idle, n = #sessions, week = week },
		parts = parts,
	}
end

-- Git: a non-default branch, changed files and commits to push; nothing for
-- a clean default branch, unless you picked its last commit (`last`), which
-- it then shows alone, quiet. Changed files take the warning tone only while
-- no agent works in the folder (`working`). `age`: the last commit's age
-- text, or nil. Each count's row form is its lines (user, 2026-11-27):
-- the changed files (a tap opens one in Tern's editor; one that is gone
-- does not open), the commits to push, and the last commit's subject; past
-- what the read gives (8), one line says how many more and opens the Git
-- block, as every line without a tap of its own does.
local GIT_FACTS = { "branch", "changed", "push" }
-- The counts beside the name, as the agents' dots are; each count's lines
-- when you put it in the row (user, 2026-11-27).
local GIT_VIEW: C.LayerView = { shape = "list", bar = "changed", facts = GIT_FACTS, head = table.clone(GIT_FACTS), row = {} }
-- A changed file's status letter (porcelain v2 XY: the index's, else the
-- work tree's) in the tone Tern's own Git card and editor gutter give it:
-- added `ok` (green), modified `warn`, deleted and conflicted `bad`,
-- untracked none (user, 2026-12-01: "context matters"; DESIGN.md, The
-- Context Rule).
local GIT_TONE: { [string]: string } = { A = "ok", R = "ok", C = "ok", M = "warn", T = "warn", D = "bad", U = "bad" }
local function git_lead(x: string): Bit
	local ch = string.match(x, "[^%.]") or "?"
	return { text = ch, tone = GIT_TONE[ch] }
end
local function git_fact(cwd: string, g: C.LayerGit, working: number, age: string?, last: boolean): Fact?
	local parts: { [string]: Bit } = {}
	if not g.def then parts.branch = { text = g.b, kind = "branch" } end
	if g.d > 0 then parts.changed = { text = "●" .. tostring(g.d), kind = "dirty", tone = if working == 0 then "warn" else nil } end
	if g.a > 0 then parts.push = { text = "↑" .. tostring(g.a), kind = "push" } end
	local bits = bits_of(parts, GIT_FACTS)
	if #bits == 0 and not (last and age ~= nil) then return nil end
	if age ~= nil then parts.last = { text = age } end
	local title = string.format("%s · %d changed", g.b, g.d)
	-- No count at zero.
	if g.a > 0 then title ..= string.format(" · %d to push", g.a) end
	if age ~= nil then title ..= " · last commit " .. age end
	local files: { Item } = {}
	for _, f in g.f or {} do
		local gone = string.find(f.x, "D", 1, true) ~= nil or string.sub(f.p, 1, 1) == '"' or f.cut == true
			-- U+FFFD stands for bytes that are not UTF-8: no such file.
			or string.find(f.p, "\239\191\189", 1, true) ~= nil
		table.insert(files, {
			key = "f:" .. f.p, lead = git_lead(f.x), text = f.p,
			tap = if gone then nil else { kind = "open", label = "", title = "Open " .. f.p, path = cwd .. "/" .. f.p, key = "f:" .. f.p },
		})
	end
	if g.d > #files and #files > 0 then table.insert(files, { key = "f:more", text = plural(g.d - #files, "more file", "more files") }) end
	local commits: { Item } = {}
	for _, c in g.c or {} do table.insert(commits, { key = "c:" .. c.h, lead = { text = c.h }, text = c.s }) end
	if g.a > #commits and #commits > 0 then table.insert(commits, { key = "c:more", text = plural(g.a - #commits, "more commit", "more commits") }) end
	local lines: { [string]: { Item } } = { changed = files, push = commits }
	if g.s ~= nil then lines.last = { { key = "last", text = g.s } } end
	-- Unattended changes first, then anything to commit or push. Quiet: a
	-- branch alone, or changes an agent is working on, with nothing to push.
	local unattended = g.d > 0 and working == 0
	local weight = if unattended then 2 elseif g.d > 0 or g.a > 0 then 1 else 0
	return { bits = bits, title = title, act = "git=" .. cwd, weight = weight, quiet = not unattended and g.a == 0, vals = { changed = g.d, push = g.a }, parts = parts, lines = lines }
end

-- Forge: open PRs and issues; nothing when both are 0. Quiet: issues alone
-- (no PR waits for a review or a merge). With its repository (`u`, Simul's
-- own read), the row opens Forge Queue filtered to it, and each count its
-- page on the forge (GitHub and Forgejo share `/pulls` and `/issues`).
-- Each count's row form is a line for each open PR or issue that the read
-- gives (the 8 updated last), which opens its page.
local function forge_lines(list: { { n: number, t: string, u: string } }?, prefix: string, more: number, word: string, web: string?): { Item }
	local out: { Item } = {}
	for _, x in list or {} do
		table.insert(out, { key = prefix .. tostring(x.n), lead = { text = "#" .. tostring(x.n) }, text = x.t,
			tap = { kind = "link", label = "", title = "Open #" .. tostring(x.n), url = x.u, key = prefix .. tostring(x.n) } })
	end
	local rest = more - #out
	if rest > 0 and #out > 0 then
		table.insert(out, { key = prefix .. "more", text = plural(rest, "more " .. word, "more " .. word .. "s"),
			tap = if web ~= nil then { kind = "link", label = "", title = "Open them all", url = web, key = prefix .. "more" } else nil })
	end
	return out
end
local function forge_fact(f: C.LayerForge): Fact?
	if f.pr <= 0 and f.is <= 0 then return nil end
	local u = f.u
	local web = if u ~= nil then "open-url=https://" .. u else nil
	local parts: { [string]: Bit } = {}
	if f.pr > 0 then parts.pr = { text = plural(f.pr, "PR", "PRs"), kind = "pr", act = if web then web .. "/pulls" else nil } end
	if f.is > 0 then parts.is = { text = plural(f.is, "issue", "issues"), kind = "issue", act = if web then web .. "/issues" else nil } end
	local repo = if u ~= nil then string.match(u, "^[^/]+/(.+)$") else nil
	local site = if u ~= nil then "https://" .. u else nil
	return {
		bits = bits_of(parts, { "pr", "is" }),
		title = plural(f.pr, "open PR", "open PRs") .. " · " .. plural(f.is, "open issue", "open issues"),
		act = if repo ~= nil then "open-url=tern-forge-queue://queue?repo=" .. repo else nil,
		weight = if f.pr > 0 then 1 else 0,
		quiet = f.pr == 0,
		vals = { pr = f.pr, is = f.is },
		parts = parts,
		lines = {
			pr = forge_lines(f.prs, "pr:", f.pr, "PR", if site then site .. "/pulls" else nil),
			is = forge_lines(f.iss, "is:", f.is, "issue", if site then site .. "/issues" else nil),
		},
	}
end

local AGENTS: Source = {
	id = "agents",
	label = "Agents",
	icon = "users",
	title = "The agents in each project, and its past sessions",
	weighs = "Projects with agents that need you first, then those with working agents.",
	default_on = true,
	own_rows = true,
	wants = { "lanes", "past", "carded" },
	shown = always,
	answer = function(ctx: Context): Answer?
		local dirs: { [string]: Fact } = {}
		local lanes = ctx.lanes or {}
		local past = ctx.past or {}
		local none: { C.PastSession } = {}
		local function add(cwd: string)
			if dirs[cwd] ~= nil then return end
			local sessions = if ctx.carded(cwd) then past[cwd] or none else none
			local fact = agents_fact(lanes[cwd], sessions, ctx.now, ctx.recent_s, ctx.short_age)
			-- With an agent that needs you, a tap opens the card of the one
			-- that needs you most (roster.luau `agent-needs`).
			if fact ~= nil and lanes[cwd] ~= nil and lanes[cwd].needs > 0 then fact.act = "agent-needs=" .. cwd end
			dirs[cwd] = fact
		end
		for cwd in lanes do add(cwd) end
		for cwd in past do add(cwd) end
		local cols = {
			{ id = "needs", label = "Needs you" }, { id = "working", label = "Working" }, { id = "idle", label = "Idle" },
			{ id = "n", label = "Sessions" }, { id = "week", label = "Per day", kind = "trend" },
		}
		local fact_cols = {
			{ id = Sources.NEW_AGENT, label = "New agent", kind = "action" },
			{ id = "needs", label = "Needs you", lane = true }, { id = "working", label = "Working", lane = true }, { id = "idle", label = "Idle", lane = true },
			{ id = "last", label = "Last session", row = Sources.SESSION_LINE, card = { "last", "title", "older" } },
		}
		return {
			cols = cols,
			fact_cols = fact_cols,
			-- The dots of every lane alone by default (user, 2026-11-27): a
			-- card is its header until you pick the agent lines, the
			-- new-agent button or the last-session line in the sheet. The
			-- start page shows what it showed before it had a slot: the
			-- agents of every lane and the past sessions (0.293.0).
			view = { shape = "list", bar = "needs", place = "row", facts = AGENT_FACTS, head = table.clone(Sources.LANES), row = {},
				start = { "needs", "working", "idle", Sources.SESSION_LINE } },
			dirs = dirs,
		}
	end,
}

local GIT: Source = {
	id = "git",
	label = "Git",
	icon = "branch",
	title = "Branch, changed files, commits to push",
	weighs = "Changes no agent is working on first, then commits to push. A branch alone, or changes an agent is working on, are quiet when there is nothing to push.",
	default_on = false,
	own_rows = false,
	wants = { "lanes" },
	shown = always,
	answer = function(ctx: Context): Answer?
		local layers = ctx.layers
		if layers == nil then return nil end
		local dirs: { [string]: Fact } = {}
		-- Whether you picked the last commit, which a clean repo then shows.
		local slots = LayerViews.slots(ctx.ui or {}, { id = "git", own_rows = false, view = GIT_VIEW })
		local last = table.find(slots.head, "last") ~= nil or table.find(slots.row, "last") ~= nil
		for cwd, g in layers.git do
			dirs[cwd] = git_fact(cwd, g, ctx.working(cwd), if g.t > 0 then ctx.age(g.t) else nil, last)
		end
		return {
			-- Its values share their facts' ids, so a pick chooses the bars.
			cols = { { id = "changed", label = "Changed files" }, { id = "push", label = "Commits to push" } },
			fact_cols = {
				{ id = "branch", label = "Branch", solo = true }, { id = "changed", label = "Changed files", lines = true },
				{ id = "push", label = "Commits to push", lines = true }, { id = "last", label = "Last commit", lines = true },
			},
			view = GIT_VIEW,
			dirs = dirs,
		}
	end,
}

local FORGE: Source = {
	id = "forge",
	label = "Forge",
	icon = "merge",
	title = "Open pull requests and issues",
	weighs = "Projects with open PRs first.",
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
			fact_cols = { { id = "pr", label = "PRs", lines = true }, { id = "is", label = "Issues", lines = true } },
			-- The counts beside the name; their lines when you put them in
			-- the row (user, 2026-11-27).
			view = { shape = "list", bar = "pr", facts = { "pr", "is" }, head = { "pr", "is" }, row = {} },
			dirs = dirs,
		}
	end,
}

-- Health and Context (0.198.0): the project page's checks and start, from
-- the host's probes (lib/health_layers.luau, which cannot require this
-- module: it would be a cycle).
local HealthLayers = require("./health_layers")
local HEALTH = HealthLayers.HEALTH :: Source
local CONTEXT = HealthLayers.CONTEXT :: Source

-- Run (0.244.0): the commands of each folder and the runs Simul started
-- (lib/run_layer.luau; the windows run them, lib/runs.luau). On by default.
local RunLayer = require("./run_layer")
local RUN: Source = {
	id = RunLayer.ID,
	label = "Run",
	icon = "play",
	title = "Commands to run in each project, and the runs Simul started",
	weighs = "Projects with a failed run first, then those with a run going.",
	default_on = true,
	own_rows = false,
	wants = { "carded" },
	shown = always,
	answer = function(ctx: Context): Answer?
		return RunLayer.answer(ctx)
	end,
}

-- The built-ins, in their order; their ids are no provider's to take.
Sources.BUILTIN = { AGENTS, GIT, RUN, HEALTH, CONTEXT, FORGE } :: { Source }

-- The providers a `refresh` action asked to run now, by id (the host runs
-- each at once: Layers.kicked).
local kicks: { [string]: boolean } = {}

-- A provider as a source: its chip and its checked facts as they came
-- (lib/layers.luau). A refresh, for one folder or all, runs it now for all
-- its folders (a run replaces all its facts). A pushed layer has no program
-- to run, so no refresh (lib/v_layer_shapes.luau leaves its refresh
-- buttons out). One that names values but not its row's facts
-- (`view.facts`) shows those values, each once (user, 2026-11-27: no
-- "Layer facts" beside the same values); one that names none shows its
-- own bits (LayerViews.OWN).
local function provider_view(p: C.LayerProvider): C.LayerView?
	local view = p.view
	if view ~= nil and view.facts ~= nil then return view end
	local ids: { string } = {}
	for _, c in p.cols or {} do
		if c.kind ~= "trend" then table.insert(ids, c.id) end
	end
	if #ids == 0 then return view end
	local out: C.LayerView = if view ~= nil then table.clone(view) else { shape = "list" }
	out.facts = ids
	return out
end

function Sources.provider(p: C.LayerProvider): Source
	local view = provider_view(p)
	return {
		id = p.id,
		label = p.label,
		icon = p.icon,
		title = p.title,
		default_on = false,
		own_rows = false,
		wants = {},
		shown = always,
		answer = function(): Answer?
			return { cols = p.cols, totals = p.totals, view = view, dirs = p.dirs :: any, options = p.options, actions = p.actions }
		end,
		refresh = if p.pushed then nil else function(_cwds: { string }, _ui: C.Ui?)
			kicks[p.id] = true
		end,
	}
end

-- Whether a refresh asked provider `id` to run now; asking clears it.
function Sources.kicked(id: string): boolean
	local was = kicks[id] == true
	kicks[id] = nil
	return was
end

-- Every layer in the order the chips and the views show them: agents,
-- git, run, the providers by id, health, context, forge.
function Sources.list(layers: C.Layers?): { Source }
	local out: { Source } = { AGENTS, GIT, RUN }
	for _, p in if layers ~= nil then layers.providers else {} do
		table.insert(out, Sources.provider(p))
	end
	table.insert(out, HEALTH)
	table.insert(out, CONTEXT)
	table.insert(out, FORGE)
	return out
end

return Sources
