--!strict
-- View 2, "projects" (wave 2, Projects view slice; CSS in projects.css). It
-- answers: which projects have agents now, which needs the user first, how many
-- agents work, wait, idle or need care in each, what each working agent does,
-- and which projects have no working agent.
--
-- One card per project (0.20.0; the user: "the cards should be projects, with a
-- line for each agent in that project, and a plus icon on top right of each
-- project card"). A card is a header (the project's mark, its name, the
-- earliest cache deadline while it is warm, one older omp pill for the card,
-- and the plus, `ar-ibtn is-plus`, which adds a line for a new agent in the
-- project's directory) over one line per agent: the lamp or spinner, the
-- title, and the state, progress or why it needs you. No state counts, no care
-- notes and no `+ new` button: each line says its own state. The unknown
-- project has no directory, so no plus and no mark.
--
-- A tap on a card's header (act `fold=p:<project name>`, not on its buttons)
-- folds the card to its header, and a tap on the folded header unfolds it
-- (0.25.0; user, 2026-11-02: "I'd also like to collapse a project card by
-- tapping its header"; `ui.folded`, saved). A folded card's header says what
-- it hides: how many agents and, in the warning colour, how many need you.
-- Its lines leave j/k (Projects.order).
--
-- A Tern session's project with no agent is a card too (0.23.0; user,
-- 2026-11-01: "what about projects with no active agents? perhaps derive from
-- tern's own session list?", lib/places.luau): its header and its past
-- sessions, after the cards with agents. Its plus and its resumes go into that
-- session.
--
-- The plus's line is an input for the new agent's first message; no agent
-- runs until it is sent (0.22.1; user, 2026-11-01: "it should only spawn the
-- agent when the user sends the prompt"). The send starts the agent with that
-- message, and the line becomes a `starting` line with a spinner until the
-- agent is listed (then its own line takes over).
--
-- The last line is the project's last closed session (0.22.0; the user: "the last
-- line of each card show the last closed session (via omp session history?) and
-- a button (same line) to open older sessions"): the newest omp session of the
-- project's directory that no pane writes (ctx.past, lib/past.luau), with its
-- age and the `older` button, which shows the older ones under it. A tap on
-- either kind of line resumes that session (`resume=<file>`); a session being
-- resumed is a line with a spinner at the top of the lines until its agent is
-- listed.
--
-- Node keys: `projects` > `c<k>` (a column, Projects.COLUMNS of them) > `p<i>`
-- (one per Model.projects entry) > `head` and then `new` (the new agent's
-- input line: `editor`, `send`), `s<n>` (a new agent starting), `r<n>` (a
-- session being resumed), `a<pane>` (Contracts.path_project_agent), `past`
-- (with its `older` button) and `o<n>` (Contracts.path_past, path_older); a
-- folded card has `head` alone, with `fold` (what it hides) in it. A tap
-- on an agent's line (act `card=<pane>`) opens the agent's full card in place
-- of the line, under the same key (Card.render); the view stays. A tap on the
-- open card's header closes it back to its line, a tap on its text jumps
-- (lib/v_card.luau). Needs-you agents come first among the lines, as in the
-- agents view's lanes.

local C = require("./contracts")
local Carousel = require("./carousel")
local Images = require("./images")
local Card = require("./v_card")
local Model = require("./model")
local Menus = require("./menus")
local U = require("./ui")
local Layers = require("./layers")
local Search = require("./search")

local Projects = {}

local UNKNOWN = "unknown project"

local LANES: { C.Lane } = { "needs", "working", "idle", "fleet" }

type Box = { index: number, project: Model.Project, rows: { C.Agent }, col: number }

-- Cards go into COLUMNS columns, each into the shortest so far (user,
-- 2026-11-01: rows of cards left holes under the short ones). The heights are
-- estimates in pixels from what a card holds. projects.css lays the columns
-- side by side on a wide window and dissolves them on a narrower one
-- (`display: contents`), where `ar-ord-<i>` puts the cards back in their
-- own order.
Projects.COLUMNS = 3
local HEIGHT = { head = 41, line = 28, new = 35, open = 330, gap = 14 }

-- A chip counts while it is on and, for rumen and forge, while this machine
-- has the source (Layers `have`), as the bar shows only those chips.
local function layer_on(ctx: C.ViewCtx, name: string): boolean
	local layers = ctx.layers
	if layers == nil or ctx.ui.layers == nil or ctx.ui.layers[name] ~= true then return false end
	if name == "rumen" or name == "forge" then return (layers.have :: any)[name] == true end
	return true
end

local function bit(class: string, text: string, key: string): any
	return U.text("ar-lb " .. class, text, key)
end

-- A clean default branch adds no visual noise. Counts never shrink before
-- the branch, and changed files need attention only when nobody works here.
local function header_facts(cwd: string?, working: number, ctx: C.ViewCtx): any?
	if cwd == nil or not layer_on(ctx, "git") or ctx.layers == nil then return nil end
	local g = ctx.layers.git[cwd]
	if g == nil then return nil end
	local kids: { any } = {}
	if not g.def then table.insert(kids, bit("is-branch", g.b, "br")) end
	if g.d > 0 then
		table.insert(kids, bit("is-dirty" .. (if working == 0 then " is-warn" else ""), "●" .. tostring(g.d), "d"))
	end
	if g.a > 0 then table.insert(kids, bit("is-push", "↑" .. tostring(g.a), "a")) end
	if #kids == 0 then return nil end
	local title = string.format("%s · %d changed · %d to push", g.b, g.d, g.a)
	if g.t > 0 then title ..= " · last commit " .. Layers.ago(g.t, ctx.now) .. " ago" end
	-- A tap on the facts (not the free space after them, which folds the
	-- card) opens the folder in Tern's git block.
	return U.el("span", { class = "ar-pfacts", key = "git", title = title }, {
		U.el("span", { class = "ar-pfacts-go", key = "go", title = title .. " · open in the git block", actions = { click = "git=" .. cwd } }, kids),
	})
end

-- The line under a card's header: rumen's beads, then the forge's PRs and
-- issues, each group with its own icon and only while its chip is on. Nil
-- when neither has anything open.
local function plural(n: number, one: string, many: string): string
	return tostring(n) .. " " .. (if n == 1 then one else many)
end

local function has_work(cwd: string?, ctx: C.ViewCtx): boolean
	if cwd == nil or ctx.layers == nil then return false end
	local r = if layer_on(ctx, "rumen") then ctx.layers.rumen[cwd] else nil
	local f = if layer_on(ctx, "forge") then ctx.layers.forge[cwd] else nil
	return (r ~= nil and r.o > 0) or (f ~= nil and (f.pr > 0 or f.is > 0))
end

local function work_line(cwd: string?, ctx: C.ViewCtx): any?
	if cwd == nil or ctx.layers == nil or not has_work(cwd, ctx) then return nil end
	local groups: { any } = {}
	local titles: { string } = {}
	local r = if layer_on(ctx, "rumen") then ctx.layers.rumen[cwd] else nil
	if r ~= nil and r.o > 0 then
		local bits: { any } = {}
		if r.p0 > 0 then table.insert(bits, bit("is-p0", "P0 " .. tostring(r.p0), "p0")) end
		if r.p1 > 0 then table.insert(bits, bit("is-p1", "P1 " .. tostring(r.p1), "p1")) end
		table.insert(bits, bit("is-open", tostring(r.o) .. " open", "o"))
		table.insert(groups, U.el("span", { class = "ar-lgroup is-rumen", key = "rumen" }, {
			U.el("span", { class = "ar-picon" }, { U.icon("list-checks") }),
			U.div("ar-lbits", bits, "bits"),
		}))
		table.insert(titles, string.format("%s · %d opened this week", plural(r.o, "open bead", "open beads"), r.n7))
	end
	local f = if layer_on(ctx, "forge") then ctx.layers.forge[cwd] else nil
	if f ~= nil and (f.pr > 0 or f.is > 0) then
		local bits: { any } = {}
		if f.pr > 0 then table.insert(bits, bit("is-pr", plural(f.pr, "PR", "PRs"), "pr")) end
		if f.is > 0 then table.insert(bits, bit("is-issue", plural(f.is, "issue", "issues"), "is")) end
		table.insert(groups, U.el("span", { class = "ar-lgroup is-forge", key = "forge" }, {
			U.el("span", { class = "ar-picon" }, { U.icon("merge") }),
			U.div("ar-lbits", bits, "bits"),
		}))
		table.insert(titles, plural(f.pr, "open PR", "open PRs") .. " · " .. plural(f.is, "open issue", "open issues"))
	end
	if #groups == 0 then return nil end
	return U.el("div", { class = "ar-player is-work", key = "work", title = table.concat(titles, " · ") }, groups)
end

-- The past sessions a card shows: its directory's, newest first; none for the
-- unknown project.
local function past_of(project: Model.Project, ctx: C.ViewCtx): { C.PastSession }
	local cwd = project.cwd
	if cwd == nil or ctx.past == nil then
		return {}
	end
	return ctx.past[cwd] or {}
end

-- Whether a card shows its older sessions (its `older` button is on).
local function older_open(project: Model.Project, ctx: C.ViewCtx): boolean
	local older = ctx.ui.older
	return project.cwd ~= nil and older ~= nil and older[project.cwd] == true
end

-- Whether a card is folded to its header (`ui.folded`, by project name).
local function folded(project: Model.Project, ctx: C.ViewCtx): boolean
	local set = ctx.ui.folded
	return set ~= nil and set[project.name] == true
end

-- The sessions being resumed in a project's directory, oldest first.
local function resumes_of(project: Model.Project, ctx: C.ViewCtx): { C.Resume }
	local out: { C.Resume } = {}
	local cwd = project.cwd
	if cwd == nil or ctx.ui.resumes == nil then
		return out
	end
	for _, resume in ctx.ui.resumes do
		if resume.cwd == cwd then
			table.insert(out, resume)
		end
	end
	table.sort(out, function(a: C.Resume, b: C.Resume): boolean
		if a.at ~= b.at then
			return a.at < b.at
		end
		return a.file < b.file
	end)
	return out
end

-- The new agents starting in a project's directory (first message sent, agent
-- not listed yet), oldest first.
local function starting_of(project: Model.Project, ctx: C.ViewCtx): { C.Starting }
	local out: { C.Starting } = {}
	local cwd = project.cwd
	if cwd == nil or ctx.ui.starting == nil then
		return out
	end
	for _, starting in ctx.ui.starting do
		if starting.cwd == cwd then
			table.insert(out, starting)
		end
	end
	table.sort(out, function(a: C.Starting, b: C.Starting): boolean
		if a.at ~= b.at then
			return a.at < b.at
		end
		return a.id < b.id
	end)
	return out
end

-- How many past-session lines a card shows: the last one, and the older ones
-- while its button is on.
local function past_count(project: Model.Project, ctx: C.ViewCtx): number
	local sessions = past_of(project, ctx)
	if #sessions == 0 then
		return 0
	end
	return if older_open(project, ctx) then #sessions else 1
end

local function height_of(box: Box, ctx: C.ViewCtx): number
	local h = HEIGHT.head + HEIGHT.gap
	if folded(box.project, ctx) then
		return h
	end
	local cwd = box.project.cwd
	if has_work(cwd, ctx) then h += HEIGHT.line end
	if cwd ~= nil and ctx.ui.starts ~= nil and ctx.ui.starts[cwd] ~= nil then
		h += HEIGHT.new
	end
	for _, agent in box.rows do
		h += if ctx.ui.open == agent.pane and ctx.ui.open_in_projects == true then HEIGHT.open else HEIGHT.line
	end
	h += (#starting_of(box.project, ctx) + #resumes_of(box.project, ctx) + past_count(box.project, ctx)) * HEIGHT.line
	return h
end

-- The boxes with their lines, in reading order. Lines follow the lane order of
-- the agents view (needs in queue order, working, idle, fleet), so one
-- project's agents read the same in both views.
local function layout(ctx: C.ViewCtx): ({ Box }, { number })
	local list = ctx.list
	if list == nil then
		return {}, table.create(Projects.COLUMNS, 0)
	end
	local rank: { [C.Agent]: number } = {}
	local n = 0
	for _, lane in LANES do
		for _, agent in Model.lane(list, lane) do
			n += 1
			rank[agent] = n
		end
	end
	local boxes: { Box } = {}
	for i, project in Model.projects(list, ctx.now) do
		local matched = if ctx.matched_projects ~= nil then ctx.matched_projects[project.name] else project.agents
		if matched == nil then continue end
		local rows = table.clone(matched)
		table.sort(rows, function(a: C.Agent, b: C.Agent): boolean
			return (rank[a] or math.huge) < (rank[b] or math.huge)
		end)
		table.insert(boxes, { index = i, project = project, rows = rows, col = 1 })
	end
	local heights: { number } = table.create(Projects.COLUMNS, 0)
	for _, box in boxes do
		local col = 1
		for k = 2, Projects.COLUMNS do
			if heights[k] < heights[col] then
				col = k
			end
		end
		box.col = col
		heights[col] += height_of(box, ctx)
	end
	return boxes, heights
end

type RepoCard = { repos: { C.LayerRepo }, hidden: number, col: number, height: number }

-- Encode the folder, not its array position: refreshing or expanding the
-- list must not give an existing editor another repo's identity.
local function repo_key(cwd: string): string
	return "g" .. (string.gsub(cwd, ".", function(char: string): string
		return string.format("%02x", string.byte(char))
	end))
end

local function repos_of(ctx: C.ViewCtx, boxes: { Box }, heights: { number }): RepoCard?
	if ctx.list == nil or not layer_on(ctx, "repos") or ctx.layers == nil or Search.active(ctx.ui) then return nil end
	local shown: { [string]: boolean } = {}
	for _, box in boxes do
		if box.project.cwd ~= nil then shown[box.project.cwd] = true end
	end
	local repos: { C.LayerRepo } = {}
	local hidden = 0
	local height = HEIGHT.head + HEIGHT.gap
	for _, repo in ctx.layers.repos do
		if shown[repo.c] then continue end
		local recent = repo.t >= ctx.now - Layers.RECENT_S
		if not recent then hidden += 1 end
		if recent or ctx.ui.repos_all then
			table.insert(repos, repo)
			height += HEIGHT.line
			if ctx.ui.starts ~= nil and ctx.ui.starts[repo.c] ~= nil then height += HEIGHT.new end
			for _, starting in ctx.ui.starting or {} do
				if starting.cwd == repo.c then height += HEIGHT.line end
			end
		end
	end
	if #repos == 0 and hidden == 0 then return nil end
	if hidden > 0 then height += HEIGHT.line end
	local col = 1
	for k = 2, Projects.COLUMNS do
		if heights[k] < heights[col] then col = k end
	end
	heights[col] += height
	return { repos = repos, hidden = hidden, col = col, height = height }
end

-- Header --------------------------------------------------------------------------

-- "cold in 4m" from the earliest deadline while the cache is warm; under a
-- minute reads "1m", never "now". Once it has passed, nothing: cold is the
-- normal state, and six headers saying it said nothing (user, 2026-11-01).
local function deadline_label(deadline: number, now: number): string?
	local left = deadline - now
	if left <= 0 then
		return nil
	end
	return "cold in " .. Model.age(math.max(left, 60))
end

-- The project's mark before its name (user, 2026-11-01: "would be nice if it
-- showed the logo of each project"): its logo, the PNG whose path the
-- settings give for the project (ctx.logos holds the blob ids the roster
-- made), else the first letter or digit of its name as written. Never a dot:
-- a dot is an agent's lamp. The unknown project has none.
-- `Projects.tile` also marks the new-agent form's project cards.
function Projects.tile(name: string, ctx: C.ViewCtx): any?
	if name == "" then
		return nil
	end
	local blob = if ctx.logos ~= nil then ctx.logos[name] else nil
	if blob ~= nil then
		return U.el("span", { class = "ar-ptile is-logo", key = "tile" }, { U.node("image", { blob = blob }) })
	end
	return U.text("ar-ptile", string.match(name, "%w") or string.sub(name, 1, 1), "tile")
end

-- Whether version `a` is older than `b` ("18.13.3" before "18.14.0"):
-- numeric parts compared in turn.
local function older(a: string, b: string): boolean
	local pa, pb = string.split(a, "."), string.split(b, ".")
	for i = 1, math.max(#pa, #pb) do
		local x, y = tonumber(pa[i]) or 0, tonumber(pb[i]) or 0
		if x ~= y then
			return x < y
		end
	end
	return false
end

-- One older omp pill per card, in its header (user, 2026-11-01: the same
-- version stood on 16 of 19 lines): the oldest version among the agents whose
-- cache is cold (the card pill's rule, Card's omp_pill) and, from two on, how
-- many. A tap opens the restart review for those agents alone
-- (`sheet-restart=p:<project>`, Route.targets).
-- How many agents of a card run an older omp with a cold cache, and the
-- oldest version among them (nil when none names one).
local function outdated_of(box: Box, ctx: C.ViewCtx): (number, string?)
	local count = 0
	local oldest: string? = nil
	for _, agent in box.rows do
		local omp = agent.omp
		if omp ~= nil and omp.outdated then
			local _, tone = Model.clock(agent.cache, ctx.now)
			if tone == "cold" then
				count += 1
				local version = omp.version
				if version ~= nil and (oldest == nil or older(version, oldest)) then
					oldest = version
				end
			end
		end
	end
	return count, oldest
end

local function project_pill(box: Box, ctx: C.ViewCtx): any?
	local count, oldest = outdated_of(box, ctx)
	if count == 0 then
		return nil
	end
	return U.el("button", {
		class = "ar-chip ar-card-omp",
		key = "omp",
		text = (oldest or "older omp") .. (if count > 1 then " · " .. tostring(count) else ""),
		title = string.format("%d agent%s on an older omp with a cold cache: review the restart", count, if count == 1 then "" else "s"),
		actions = { click = "sheet-restart=p:" .. box.project.name },
	})
end

-- What the project's right-click menus (menus.luau) offer.
local function facts_of(box: Box): Menus.ProjectFacts
	local needs = 0
	for _, agent in box.rows do
		if agent.lane == "needs" then
			needs += 1
		end
	end
	return { name = box.project.name, cwd = box.project.cwd, needs = needs }
end

-- What a folded card hides, after its name: how many agents and, in the
-- warning colour, how many of them need you. A card with no agent says
-- nothing (only its past sessions are folded away). The new-agent form's
-- project cards say the same (`Projects.summary`).
function Projects.summary(agents: { C.Agent }): any?
	local n = #agents
	if n == 0 then
		return nil
	end
	local needs = 0
	for _, agent in agents do
		if agent.lane == "needs" then
			needs += 1
		end
	end
	local kids: { any } = { U.text("ar-pfold-n", string.format("%d agent%s", n, if n == 1 then "" else "s"), "n") }
	if needs > 0 then
		table.insert(kids, U.text("ar-pfold-sep", "·", "sep"))
		table.insert(kids, U.text("ar-pfold-need", string.format("%d need%s you", needs, if needs == 1 then "s" else ""), "need"))
	end
	return U.el("span", { class = "ar-pfold", key = "fold" }, kids)
end

-- The header folds the card to itself and unfolds it again: a tap anywhere
-- on it but its buttons (the pill and the plus keep their own acts). It
-- carries the card's right-click menu too (`menu`), so a right-click on it
-- never meets the fold alone.
local function header(box: Box, ctx: C.ViewCtx, menu: { any }?): any
	local project = box.project
	local fold = folded(project, ctx)
	local children: { any } = {}
	local mark = Projects.tile(project.name, ctx)
	if mark ~= nil then
		table.insert(children, mark)
	end
	table.insert(children, U.text("ar-pname", if project.name == "" then UNKNOWN else project.name, "name"))
	local git = header_facts(project.cwd, project.working, ctx)
	if git ~= nil then table.insert(children, git) end
	if fold then
		local summary = Projects.summary(box.rows)
		if summary ~= nil then
			table.insert(children, summary)
		end
	end
	local left = if project.deadline ~= nil then deadline_label(project.deadline, ctx.now) else nil
	if left ~= nil then
		table.insert(children, U.text("ar-pdl", left, "deadline"))
	end
	local pill = project_pill(box, ctx)
	if pill ~= nil then
		table.insert(children, pill)
	end
	-- The plus adds a line for a new agent in the project's directory; the
	-- unknown project has none, so no plus (the new agent would not know where
	-- to run).
	if project.cwd ~= nil and (fold or ctx.ui.starts == nil or ctx.ui.starts[project.cwd] == nil) then
		table.insert(
			children,
			U.ibutton("plus", "plus", "new agent in " .. project.name, "new-here=" .. project.cwd, "is-plus")
		)
	end
	return U.el("div", {
		class = "ar-phead" .. (if git ~= nil then " has-git" else ""),
		key = "head",
		title = if fold then "expand the card" else "collapse the card",
		attrs = { ["aria-expanded"] = if fold then "false" else "true" },
		actions = { click = "fold=p:" .. project.name, menu = menu },
	}, children)
end

-- Lines ---------------------------------------------------------------------------

-- "phase 2 of 3 · 4/9". A single phase adds nothing, so only the counts show.
local function progress_text(progress: C.Progress?): string
	if progress == nil then
		return "working"
	end
	if progress.unavailable then
		return "progress unavailable"
	end
	local parts: { string } = {}
	local phase_i, phase_n = progress.phase_i, progress.phase_n
	if phase_i ~= nil and phase_n ~= nil and phase_n >= 2 then
		table.insert(parts, string.format("phase %d of %d", math.floor(phase_i), math.floor(phase_n)))
	end
	if progress.total > 0 then
		table.insert(parts, string.format("%d/%d", math.floor(progress.done), math.floor(progress.total)))
	end
	if #parts == 0 then
		return "working"
	end
	return table.concat(parts, " · ")
end

local function age_of(agent: C.Agent, now: number): string
	return Model.age(math.max(now - agent.since, 0))
end

-- What the line says about the agent: why it needs the user (or whom it waits
-- on), the progress, or how long it has been idle, parked or exited. A loop's
-- ⇄ is not in the warning colour (that is for needs-you reasons): a loop
-- waiter or a stopped loop gets the chip CSS draws muted, as on the cards.
local function state_node(agent: C.Agent, now: number): any
	local waiting = agent.lane == "working" and agent.loop ~= nil and not agent.loop.holds
	if agent.lane == "needs" or waiting then
		local kind = if waiting then "loop" elseif agent.reason ~= nil then agent.reason.kind else nil
		if kind == "loop" or kind == "loop_stopped" then
			local label = Model.reason_label(agent)
			if label ~= nil then
				return U.el("span", { class = "ar-reason is-loop" }, {
					U.text("ar-reason-i", U.GLYPH[kind] or "⇄"),
					U.text("ar-reason-l", label),
				})
			end
		end
		local reason = U.reason(agent)
		if reason ~= nil then
			return reason
		end
		return U.text("ar-pstate", "needs you")
	elseif agent.lane == "working" then
		return U.text("ar-pstate", progress_text(agent.progress))
	elseif agent.lane == "fleet" then
		return U.text("ar-pstate", agent.state .. " " .. age_of(agent, now))
	end
	return U.text("ar-pstate", age_of(agent, now))
end

-- `d`: the line's signed distance from the open card when its project card
-- holds the open card (the carousel, lib/carousel.luau), else nil.
local function row(agent: C.Agent, ctx: C.ViewCtx, d: number?): any
	local class = "ar-prow"
	if ctx.ui.cursor.projects == agent.pane then
		class ..= " is-cursor"
	end
	class ..= Carousel.classes(ctx.carousel, "a" .. tostring(agent.pane), d)
	-- The spinner of a working agent, the rings of a parked or exited one, a
	-- plain dot for the rest.
	local lamp = if agent.lane == "working" or agent.lane == "fleet" then U.lamp(agent.state) else U.lamp("idle")
	local kids = { lamp, U.text("ar-ptitle", agent.title) }
	local window = U.window_tag(agent.window)
	if window ~= nil then
		table.insert(kids, window)
	end
	table.insert(kids, state_node(agent, ctx.now))
	return U.el("button", {
		key = "a" .. tostring(agent.pane),
		class = class,
		actions = { click = "card=" .. tostring(agent.pane), menu = Menus.agent(agent, "projects", ctx.now) },
	}, kids)
end

-- The new agent's line (the plus): the plus icon where a lamp would be (no
-- agent runs yet), the first-message input (focused as it opens) and, once it
-- has text, the send button (the reply field's, with its key cap). After a send
-- that started nothing, `not started` (the cause is its title and the toast's).
local function new_line(cwd: string, start: C.Start?, ctx: C.ViewCtx, closed: boolean): any
	local draft = if start ~= nil then start.draft else nil
	local text = if draft ~= nil then draft.buf.text else ""
	local editing = not closed and ctx.ui.editing_new == cwd
	local kids: { any } = {
		U.el("span", { class = "ar-picon" }, { U.icon("plus") }),
		U.node("editor", {
			key = "editor",
			class = if editing then "ar-editor is-active" else "ar-editor",
			text = text,
			cursor = if draft ~= nil then draft.buf.cursor else 0,
			anchor = if draft ~= nil then draft.buf.anchor else nil,
			decor = Images.decor(text),
			placeholder = if closed then "" else "first message to the new agent…",
		}),
	}
	if not closed then
		local images = Images.strip(ctx, if draft ~= nil then draft.buf else { text = text }, "s" .. cwd)
		if images ~= nil then
			table.insert(kids, images)
		end
	end
	if start ~= nil and start.error ~= nil then
		table.insert(kids, U.el("span", { key = "error", class = "ar-draft-state", text = "not started", title = start.error }))
	end
	if string.find(text, "%S") ~= nil then
		table.insert(
			kids,
			U.button("send", "send", "send-new=" .. cwd, { class = "is-primary", caps = Card.key("send", "editor") })
		)
	end
	return U.div("ar-pnew" .. (if closed then " is-closed" elseif editing then " is-active" else ""), kids, "new")
end

-- A line that waits for its agent: Tern's spinner, a title and a state
-- (`starting` for a new agent whose first message was sent, `resuming` for a
-- past session), at the top of the lines until the agent is listed (then the
-- agent's own line takes over).
local function pending_line(title: string, state: string, key: string): any
	return U.div("ar-pres", {
		U.node("spinner", { style = "braille", tone = "accent" }),
		U.text("ar-ptitle", title),
		U.text("ar-pstate", state),
	}, key)
end

-- A sent first message as a title: its first line with text.
local function first_line(text: string): string
	for line in string.gmatch(text, "[^\r\n]+") do
		local trimmed = string.match(line, "^%s*(.-)%s*$")
		if trimmed ~= nil and trimmed ~= "" then
			return trimmed
		end
	end
	return ""
end

-- Past sessions -----------------------------------------------------------------------

-- The `older` button at the end of the last line: shows or hides the older
-- sessions under it.
local function older_button(cwd: string, open: boolean): any
	return U.el("button", {
		key = "older",
		class = if open then "ar-pold is-on" else "ar-pold",
		text = "older",
		title = if open then "hide the older sessions" else "show the older sessions",
		actions = { click = "older=" .. cwd },
	})
end

-- A past session's line: the history icon on the last one (a session, not an
-- agent: no lamp) and a slot as wide on the older ones, the title, how long
-- ago the session was last written and, on the last line, the `older` button
-- when there are older sessions. A tap resumes the session. `d` as for an
-- agent's line; `j` its place among the past lines (1 the last session's).
local function session_line(session: C.PastSession, key: string, ctx: C.ViewCtx, button: any?, facts: Menus.ProjectFacts, j: number, d: number?): any
	local last = key == "past"
	local class = if last then "ar-prow ar-ppast" else "ar-prow ar-ppast is-older"
	class ..= Carousel.classes(ctx.carousel, "p" .. tostring(j), d)
	if ctx.ui.cursor_file == session.file then
		class ..= " is-cursor"
	end
	local kids: { any } = {
		U.el("span", { class = "ar-picon" }, if last then { U.icon("history") } else nil),
		U.text("ar-ptitle", session.title),
		U.text("ar-pstate", Model.age(math.max(ctx.now - session.at, 0))),
	}
	if button ~= nil then
		table.insert(kids, button)
	end
	return U.el("button", {
		key = key,
		class = class,
		title = "resume this session",
		actions = { click = "resume=" .. session.file, menu = Menus.past(session, facts) },
	}, kids)
end

-- A project card: the plain band of a card header and the plain line. Its
-- class names its colour (`is-c<n>`, for the mark's tile) and its order
-- (`ar-ord-<i>`, for the narrow layout where the columns dissolve); a folded
-- card is its header alone (`is-folded`).
local function box_node(box: Box, ctx: C.ViewCtx): any
	local project = box.project
	local class = "ar-pbox ar-ord-" .. tostring(box.index)
	if project.name == "" then
		class ..= " is-unknown"
	else
		class ..= " is-c" .. tostring(project.color)
	end
	local facts = facts_of(box)
	local menu = Menus.project(facts)
	local children: { any } = { header(box, ctx, menu) }
	local start = if project.cwd ~= nil and ctx.ui.starts ~= nil then ctx.ui.starts[project.cwd] else nil
	-- Pending agents stay directly below the header. The persistent plus
	-- editor follows them, even while its closed overlay has no layout height.
	if not folded(project, ctx) then
		local work = work_line(project.cwd, ctx)
		if work ~= nil then table.insert(children, work) end
		for n, starting in starting_of(project, ctx) do
			table.insert(children, pending_line(first_line(starting.text), "starting", "s" .. tostring(n)))
		end
		for n, resume in resumes_of(project, ctx) do
			table.insert(children, pending_line(resume.title, "resuming", "r" .. tostring(n)))
		end
	end
	if project.cwd ~= nil then
		table.insert(children, new_line(project.cwd, start, ctx, start == nil or folded(project, ctx)))
	end
	if folded(project, ctx) then
		return U.el("div", { class = class .. " is-folded", key = "p" .. tostring(box.index) }, U.menu_around_fields(children, menu))
	end
	-- The carousel: the lines of the project card that holds the open card
	-- shrink and fade by their distance from it (agent lines, then the past
	-- sessions' lines after them), and a step between its agent lines rolls them.
	local at: number? = nil
	if ctx.ui.open_in_projects == true then
		for i, agent in box.rows do
			if agent.pane == ctx.ui.open then
				at = i
			end
		end
	end
	for i, agent in box.rows do
		local d = if at ~= nil then i - at else nil
		if ctx.ui.open == agent.pane and ctx.ui.open_in_projects == true then
			table.insert(children, Card.render(ctx, agent, d))
		else
			table.insert(children, row(agent, ctx, d))
		end
	end
	local sessions = past_of(project, ctx)
	local cwd = project.cwd
	-- A past line's distance: past the card's last agent line.
	local past = if at ~= nil then #box.rows - at else nil
	if #sessions > 0 and cwd ~= nil then
		local open = older_open(project, ctx)
		table.insert(children, session_line(sessions[1], "past", ctx, if #sessions > 1 then older_button(cwd, open) else nil, facts, 1, if past ~= nil then past + 1 else nil))
		if open then
			for i = 2, #sessions do
				table.insert(children, session_line(sessions[i], "o" .. tostring(i - 1), ctx, nil, facts, i, if past ~= nil then past + i else nil))
			end
		end
	end
	-- A right-click on the card outside a line (a line has its own menu) and
	-- outside its text fields, which keep their own (U.menu_around_fields).
	return U.el("div", { class = class, key = "p" .. tostring(box.index) }, U.menu_around_fields(children, menu))
end

local function repos_card(extra: RepoCard, ctx: C.ViewCtx): any
	local lines: { any } = {
		U.div("ar-phead is-static", {
			U.el("span", { class = "ar-ptile is-repos" }, { U.icon("folder") }),
			U.text("ar-pname", "repos", "name"),
		}, "head"),
	}
	for _, repo in extra.repos do
		local start = if ctx.ui.starts ~= nil then ctx.ui.starts[repo.c] else nil
		local kids: { any } = {
			U.text("ar-ptile", string.match(repo.n, "%w") or string.sub(repo.n, 1, 1), "tile"),
			U.text("ar-pname", repo.n, "name"),
		}
		local git = header_facts(repo.c, 0, ctx)
		if git ~= nil then table.insert(kids, git) end
		table.insert(kids, U.text("ar-pstate", if repo.t > 0 then Layers.ago(repo.t, ctx.now) else "", "age"))
		if start == nil then
			table.insert(kids, U.ibutton("plus", "plus", "new agent in " .. repo.n, "new-here=" .. repo.c, "is-plus"))
		end
		-- A tap on the line opens the repo in Tern's git block; its plus keeps its own act.
		local wrap: { any } = { U.el("div", {
			class = "ar-prow ar-prepo" .. (if git ~= nil then " has-git" else ""),
			key = "row",
			title = "open " .. repo.n .. " in the git block",
			actions = { click = "git=" .. repo.c },
		}, kids) }
		for _, starting in ctx.ui.starting or {} do
			if starting.cwd == repo.c then
				table.insert(wrap, pending_line(first_line(starting.text), "starting", "s" .. starting.id))
			end
		end
		table.insert(wrap, new_line(repo.c, start, ctx, start == nil))
		table.insert(lines, U.div("ar-rline is-c" .. tostring(Model.color(repo.n)), wrap, repo_key(repo.c)))
	end
	if extra.hidden > 0 then
		table.insert(lines, U.el("button", {
			key = "more", class = "ar-prow ar-repos-more",
			text = if ctx.ui.repos_all then "fewer" else tostring(extra.hidden) .. " more",
			actions = { click = "repos-more" },
		}))
	end
	return U.div("ar-pbox is-repos", lines, "repos")
end

-- The view ---------------------------------------------------------------------------

-- The plan 3.8 states: no model yet, and no agent and no session project at all.
local function empty_state(list: C.List?): any
	if list == nil then
		return U.div("ar-pempty", { U.text("ar-pempty-t", "loading agents…", "title") }, "empty")
	end
	return U.div("ar-pempty", {
		U.text("ar-pempty-t", "no agents run", "title"),
	}, "empty")
end

-- The view (key `projects`, in every state); roster.luau puts it in
-- `main.app.body`.
function Projects.render(ctx: C.ViewCtx): any
	local list = ctx.list
	local boxes, heights = layout(ctx)
	local repos = repos_of(ctx, boxes, heights)
	if list == nil or (#boxes == 0 and repos == nil and not Search.active(ctx.ui)) then
		return U.div("ar-projects", { empty_state(list) }, "projects")
	end
	if #boxes == 0 and repos == nil then
		return U.div("ar-projects", { U.div("ar-pempty", { U.text("ar-pempty-t", "the filter hides projects", "title") }, "empty") }, "projects")
	end
	local columns: { { any } } = {}
	for k = 1, Projects.COLUMNS do
		columns[k] = {}
	end
	for _, box in boxes do
		table.insert(columns[box.col], box_node(box, ctx))
	end
	if repos ~= nil then table.insert(columns[repos.col], repos_card(repos, ctx)) end
	local children: { any } = {}
	for k, cards in columns do
		table.insert(children, U.div("ar-pcol", cards, "c" .. tostring(k)))
	end
	return U.div("ar-projects", children, "projects")
end

-- A line j/k can move to: an agent's (`pane`) or a past session's (`file`),
-- with its node path, so roster.luau can reveal the cursor, and its card.
export type Entry = { pane: number?, file: string?, path: string, box: number }

-- The lines in reading order: each card's agents, then its past sessions on
-- screen (the last one, and the older ones while its button is on). A folded
-- card has none.
function Projects.order(ctx: C.ViewCtx): { Entry }
	local out: { Entry } = {}
	local boxes = layout(ctx)
	for _, box in boxes do
		if folded(box.project, ctx) then
			continue
		end
		for _, agent in box.rows do
			table.insert(out, { pane = agent.pane, path = C.path_project_agent(box.col, box.index, agent.pane), box = box.index })
		end
		local sessions = past_of(box.project, ctx)
		for i = 1, past_count(box.project, ctx) do
			local path = if i == 1 then C.path_past(box.col, box.index) else C.path_older(box.col, box.index, i - 1)
			table.insert(out, { file = sessions[i].file, path = path, box = box.index })
		end
	end
	return out
end

-- The node path of project card `index`'s new-agent line (its `editor` and
-- `send` are children), in the card's column.
function Projects.new_line_path(ctx: C.ViewCtx, index: number): string?
	local boxes = layout(ctx)
	for _, box in boxes do
		if box.index == index then
			return C.path_new_line(box.col, index)
		end
	end
	return nil
end

-- Closed overlays resolve too: the phone focuses the editor before the
-- roster creates its draft. Both helpers use the rendered placement.
function Projects.repo_line_path(ctx: C.ViewCtx, cwd: string): string?
	local boxes, heights = layout(ctx)
	local repos = repos_of(ctx, boxes, heights)
	if repos == nil then return nil end
	for _, repo in repos.repos do
		if repo.c == cwd then
			return "main.app.body.projects.c" .. tostring(repos.col) .. ".repos." .. repo_key(cwd) .. ".new"
		end
	end
	return nil
end

function Projects.repo_cwd_of_path(ctx: C.ViewCtx, id: string): string?
	local boxes, heights = layout(ctx)
	local repos = repos_of(ctx, boxes, heights)
	if repos == nil then return nil end
	local prefix = "main.app.body.projects.c" .. tostring(repos.col) .. ".repos."
	for _, repo in repos.repos do
		if id == prefix .. repo_key(repo.c) .. ".new.editor" then return repo.c end
	end
	return nil
end

-- The project card of an index: its directory, for the plus and `n`.
function Projects.cwd_of(list: C.List?, index: number, now: number): string?
	if list == nil then
		return nil
	end
	local project = Model.projects(list, now)[index]
	return if project ~= nil then project.cwd else nil
end

return Projects
