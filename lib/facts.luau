--!strict
-- The fact table (dev/composable-projects-view.md): what the projects view's
-- layers say about each folder, in one shape for every layer. Rows are
-- folders, columns are layers (the built-in git and forge, and each layer
-- provider), a cell is one layer's facts about one folder. Both pivots of the
-- projects view read it: cards by project show a folder's cells, cards by
-- layer a layer's column. Pure: no tern, no I/O.
local C = require("./contracts")

local Facts = {}

-- `kind`: a built-in fact's own look (branch, dirty, push, pr, issue), as
-- the CSS class `is-<kind>`; `tone` as a provider's (bad, warn, accent,
-- strong).
export type Bit = { text: string, tone: string?, kind: string? }
-- `weight`: the order of a layer card's lines, highest first (Facts.weight).
-- `act`: what a tap on the facts does, or nil. `quiet`: the layer says the
-- facts need no look now; cards by layer fold the quiet folders into one
-- line. The layer decides, not Simul.
export type Cell = { bits: { Bit }, title: string, act: string?, weight: number, quiet: boolean }
-- `place`: how cards by project show the column: `head` beside the name
-- (git), `line` on the line under the header (the providers, forge),
-- `cards` a card of its own for each folder (repos).
export type Column = { id: string, label: string, icon: string, title: string, place: string, cells: { [string]: Cell } }

-- The built-in columns' chips (lib/v_top.luau draws them).
Facts.GIT = { id = "git", label = "Git", icon = "branch", title = "Branch, changed files, commits to push" }
Facts.FORGE = { id = "forge", label = "Forge", icon = "merge", title = "Open pull requests and issues" }
Facts.REPOS = { id = "repos", label = "Repos", icon = "folder", title = "Repositories without a project card" }

local TONE_WEIGHT: { [string]: number } = { bad = 3, warn = 2, accent = 1 }

-- A cell's weight from its worst tone: bad 3, warn 2, accent 1, else 0.
function Facts.weight(bits: { Bit }): number
	local w = 0
	for _, b in bits do
		w = math.max(w, TONE_WEIGHT[b.tone or ""] or 0)
	end
	return w
end

local function plural(n: number, one: string, many: string): string
	return tostring(n) .. " " .. (if n == 1 then one else many)
end

-- Git: a non-default branch, changed files and commits to push; nothing for
-- a clean default branch. Changed files take the warning tone only while no
-- agent works in the folder (`working`). `age`: the last commit's age text,
-- or nil.
function Facts.git_cell(cwd: string, g: C.LayerGit, working: number, age: string?): Cell?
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
	return { bits = bits, title = title, act = "git=" .. cwd, weight = weight, quiet = not unattended and g.a == 0 }
end

-- Forge: open PRs and issues; nothing when both are 0. Quiet: issues alone
-- (no PR waits for a review or a merge).
function Facts.forge_cell(f: C.LayerForge): Cell?
	if f.pr <= 0 and f.is <= 0 then return nil end
	local bits: { Bit } = {}
	if f.pr > 0 then table.insert(bits, { text = plural(f.pr, "PR", "PRs"), kind = "pr" }) end
	if f.is > 0 then table.insert(bits, { text = plural(f.is, "issue", "issues"), kind = "issue" }) end
	return { bits = bits, title = plural(f.pr, "open PR", "open PRs") .. " · " .. plural(f.is, "open issue", "open issues"), weight = if f.pr > 0 then 1 else 0, quiet = f.pr == 0 }
end

-- A provider's facts as they came (lib/layers.luau checked them), quiet
-- when the provider says so.
function Facts.provider_cell(p: C.LayerProvider, facts: C.LayerFacts): Cell
	local bits: { Bit } = {}
	local texts: { string } = {}
	for _, b in facts.bits do
		table.insert(bits, { text = b.text, tone = b.tone })
		table.insert(texts, b.text)
	end
	return { bits = bits, title = facts.title or (p.label .. ": " .. table.concat(texts, " · ")), weight = Facts.weight(bits), quiet = facts.quiet == true }
end

export type Inputs = {
	layers: C.Layers?,
	on: C.LayersOn?,
	-- Agents working in a folder (git's warning tone).
	working: (cwd: string) -> number,
	-- A last-commit epoch second as an age text: long (git's title) and short
	-- (a repo's fact, `3d`).
	age: (t: number) -> string,
	short_age: (t: number) -> string,
	-- Whether a folder has a project card (the repos layer leaves it out).
	carded: (cwd: string) -> boolean,
	-- Now, and how recent a repo's last commit must be not to be quiet.
	now: number,
	recent_s: number,
}

-- Repos: a repository with no project card, its last commit's age; quiet
-- when that commit is older than `recent_s` (cards by project then give it
-- no card of its own).
function Facts.repo_cell(repo: C.LayerRepo, age: string?, recent: boolean): Cell
	return {
		bits = { { text = age or "no commit", kind = "age" } },
		title = repo.n .. (if age ~= nil then " · last commit " .. age else " · no commit") .. " · open in the git block",
		act = "git=" .. repo.c,
		weight = 0,
		quiet = not recent,
	}
end

-- The columns that are on, in the order the views show them: git, the
-- providers by id, forge, repos. A chip counts while it is on and this
-- machine has its source (forge: `have.forge`). Repos is a layer like the
-- others; its place `cards` says that cards by project give each of its
-- folders a card of its own rather than a line on one.
function Facts.columns(input: Inputs): { Column }
	local layers, on = input.layers, input.on or {}
	local out: { Column } = {}
	if layers == nil then return out end
	if on.git == true then
		local cells: { [string]: Cell } = {}
		for cwd, g in layers.git do
			local cell = Facts.git_cell(cwd, g, input.working(cwd), if g.t > 0 then input.age(g.t) else nil)
			if cell ~= nil then cells[cwd] = cell end
		end
		table.insert(out, { id = "git", label = Facts.GIT.label, icon = Facts.GIT.icon, title = Facts.GIT.title, place = "head", cells = cells })
	end
	for _, p in layers.providers do
		if on[p.id] ~= true then continue end
		local cells: { [string]: Cell } = {}
		for cwd, facts in p.dirs do
			cells[cwd] = Facts.provider_cell(p, facts)
		end
		table.insert(out, { id = p.id, label = p.label, icon = p.icon, title = p.title, place = "line", cells = cells })
	end
	if on.forge == true and layers.have.forge then
		local cells: { [string]: Cell } = {}
		for cwd, f in layers.forge do
			local cell = Facts.forge_cell(f)
			if cell ~= nil then cells[cwd] = cell end
		end
		table.insert(out, { id = "forge", label = Facts.FORGE.label, icon = Facts.FORGE.icon, title = Facts.FORGE.title, place = "line", cells = cells })
	end
	if on.repos == true then
		local cells: { [string]: Cell } = {}
		for _, repo in layers.repos do
			if not input.carded(repo.c) and cells[repo.c] == nil then
				cells[repo.c] = Facts.repo_cell(repo, if repo.t > 0 then input.short_age(repo.t) else nil, repo.t >= input.now - input.recent_s)
			end
		end
		table.insert(out, { id = "repos", label = Facts.REPOS.label, icon = Facts.REPOS.icon, title = Facts.REPOS.title, place = "cards", cells = cells })
	end
	return out
end

-- One column's lines for a layer card: the folders in `order` (the project
-- cards' order) that have a cell, highest weight first, then that order.
export type Line = { cwd: string, rank: number, cell: Cell }
function Facts.lines(column: Column, order: { string }): { Line }
	local out: { Line } = {}
	for rank, cwd in order do
		local cell = column.cells[cwd]
		if cell ~= nil then table.insert(out, { cwd = cwd, rank = rank, cell = cell }) end
	end
	table.sort(out, function(a: Line, b: Line): boolean
		if a.cell.weight ~= b.cell.weight then return a.cell.weight > b.cell.weight end
		return a.rank < b.rank
	end)
	return out
end

return Facts
