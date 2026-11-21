--!strict
-- View 2, "projects" (wave 2, Projects view slice; CSS in projects.css). It
-- answers: which projects have agents now, which needs the user first, how many
-- agents work, wait, idle or need care in each, what each working agent does,
-- and which projects have no working agent.
--
-- One card per project (0.20.0; the user: "the cards should be projects, with a
-- line for each agent in that project, and a plus icon on top right of each
-- project card"). A card is a header (the project's mark, its name, the
-- earliest cache deadline while it is warm, and the plus, `ar-ibtn is-plus`,
-- which opens the new-agent form in the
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
-- The plus keeps an invisible editor so a phone tap raises the keyboard.
-- The form takes the message while this editor keeps its stable path.
--
-- The last line is the project's last closed session (0.22.0; the user: "the last
-- line of each card show the last closed session (via omp session history?) and
-- a button (same line) to open older sessions"): the newest omp session of the
-- project's directory that no pane writes (ctx.past, lib/past.luau), with its
-- age and the `N older ›` button, which opens the session explorer of the
-- directory (lib/v_sessions.luau, 0.53.0). A tap on the line resumes that
-- session (`resume=<file>`); a session being resumed is a line with a spinner
-- at the top of the lines until its agent is listed.
--
-- Node keys: `projects` > `c<k>` (a column, Projects.COLUMNS of them) > `p<i>`
-- (one per Model.projects entry) > `head` and then `new.editor` (the hidden
-- plus overlay), `r<n>` (a session being resumed), `a<pane>`
-- (Contracts.path_project_agent), `past` (with its `older` button;
-- Contracts.path_past); a folded card keeps `head` and the plus overlay,
-- with `fold` (what it hides) in the header. A tap
-- on an agent's line (act `card=<pane>`) opens the agent's full card in place
-- of the line, under the same key (Card.render); the view stays. A tap on the
-- open card's header closes it back to its line, a tap on its text jumps
-- (lib/v_card.luau). Needs-you agents come first among the lines, as in the
-- agents view's lanes.
--
-- With domain_focus and GROUP_BY_AREA on, the poll areas file orders groups.
-- Each card occurs once. Past-only cards use the cached folder areas; live cards use their
-- agents' areas. Each group owns its masonry and then its repos card.
-- Grouped paths insert `g-<area>.body.cols` before a project's column;
-- repos live at `g-<area>.body.repos`. `g--` names the no-area group.
-- The projection already retains engaged targets: an out-of-view target
-- stays under its first own areas file area, never an unrelated area.

local C = require("./contracts")
local Carousel = require("./carousel")
local Card = require("./v_card")
local Model = require("./model")
local Menus = require("./menus")
local U = require("./ui")
local Layers = require("./layers")
local Facts = require("./facts")
local LayerCards = require("./v_layer_cards")
local Shapes = require("./v_layer_shapes")
local LayerViews = require("./layer_views")

local Page = require("./v_page")
local Search = require("./search")
local Areas = require("./areas")

local Projects = {}
Projects.GROUP_BY_AREA = true

local function grouped(ctx: C.ViewCtx): boolean
	return Projects.GROUP_BY_AREA and ctx.settings.domain_focus == true
end

local UNKNOWN = "Unknown project"


type Box = { index: number, ord: number, project: Model.Project, rows: { C.Agent }, col: number, group: string? }
-- The repos layer in cards by project: a card per repository with no project
-- card (dev/composable-projects-view.md: repos is a layer like the others).
type RepoBox = { repo: C.LayerRepo, ord: number, col: number, group: string? }
type Group = { name: string, boxes: { Box }, repos: { RepoBox }, other: { C.ClosedSession }? }

-- Areas file order belongs to the poll snapshot, not the order of Areas.which's
-- deepest-first membership. Reuse the roster cache when it is available.
local areas_file_text: string? = nil
local areas_file: Areas.AreasFile? = nil
local function group_areas_file(ctx: C.ViewCtx): Areas.AreasFile
	if ctx.focus_areas_file ~= nil then return ctx.focus_areas_file end
	local text = if ctx.list ~= nil then ctx.list.focus_areas_file else nil
	if areas_file == nil or areas_file_text ~= text then
		areas_file_text, areas_file = text, Areas.read(text)
	end
	return areas_file :: Areas.AreasFile
end

local function group_of(ctx: C.ViewCtx, reg: Areas.AreasFile, areas: { [string]: boolean }): string
	local view = if ctx.focus_view ~= nil then ctx.focus_view.areas else nil
	local first: string? = nil
	for _, area in reg.areas do
		if areas[area.name] then
			if first == nil then first = area.name end
			if view == nil or table.find(view, area.name) ~= nil then return area.name end
		end
	end
	-- The upstream projection retains an engaged target outside the view.
	-- Keep it under its first own areas file area until it releases the keys.
	return first or ""
end

local function folder_group(ctx: C.ViewCtx, reg: Areas.AreasFile, cwd: string?): string
	local folders = ctx.focus_folders or (if ctx.list ~= nil then ctx.list.folder_areas else nil)
	local areas: { [string]: boolean } = {}
	for _, name in if folders ~= nil and cwd ~= nil then folders[cwd] or {} else {} do areas[name] = true end
	return group_of(ctx, reg, areas)
end

local function project_group(ctx: C.ViewCtx, reg: Areas.AreasFile, box: Box): string
	-- Only a card with no live agents takes its folder's membership. In
	-- particular, a remote agent's empty membership must not become local.
	if #box.project.agents == 0 then return folder_group(ctx, reg, box.project.cwd) end
	local areas: { [string]: boolean } = {}
	for _, agent in box.project.agents do
		for _, name in agent.areas or {} do areas[name] = true end
	end
	return group_of(ctx, reg, areas)
end

-- Cards go into COLUMNS columns, each into the shortest so far (user,
-- 2026-11-01: rows of cards left holes under the short ones). The heights are
-- estimates in pixels from what a card holds. projects.css lays the columns
-- side by side on a wide window and dissolves them on a narrower one
-- (`display: contents`), where `ar-ord-<i>` puts the cards back in their
-- own order.
Projects.COLUMNS = 3
local HEIGHT = { head = 41, line = 28, open = 330, gap = 14, item = 30 }

-- A chip counts while it is on and while this machine has its source: forge
-- a forge read (Layers `have`), a provider's chip that provider, as the bar
-- shows only those chips.
local function layer_on(ctx: C.ViewCtx, name: string): boolean
	local layers = ctx.layers
	if layers == nil or ctx.ui.layers == nil or ctx.ui.layers[name] ~= true then return false end
	if name == "forge" then return layers.have.forge end
	return true
end

-- The fact table's columns that are on (lib/facts.luau), once per render:
-- both pivots and every card read the same cells. Projects.render starts a
-- new table, as a context can change in place between renders.
local columns_ctx: C.ViewCtx? = nil
local columns_of: { Facts.Column } = {}
local function columns(ctx: C.ViewCtx): { Facts.Column }
	if columns_ctx == ctx then return columns_of end
	local working: { [string]: number } = {}
	local carded: { [string]: boolean } = {}
	local folders: { string } = {}
	local areas: { [string]: string } = {}
	local lanes: { [string]: { needs: number, working: number, idle: number } } = {}
	local reg = if grouped(ctx) then group_areas_file(ctx) else nil
	if ctx.list ~= nil then
		for _, project in Model.projects(ctx.list, ctx.now) do
			if project.cwd ~= nil then
				working[project.cwd] = (working[project.cwd] or 0) + project.working
				if not carded[project.cwd] then
					table.insert(folders, project.cwd)
					-- The card's area, as layer_render groups its lines.
					if reg ~= nil then areas[project.cwd] = project_group(ctx, reg, { project = project } :: any) end
				end
				carded[project.cwd] = true
				local n = lanes[project.cwd] or { needs = 0, working = 0, idle = 0 }
				n.needs += project.needs
				n.working += project.working
				n.idle += project.idle
				lanes[project.cwd] = n
			end
		end
	end
	table.sort(folders)
	columns_ctx = ctx
	-- Agents and History are on until their chip turns them off.
	local on: { [string]: boolean } = table.clone(ctx.ui.layers or {})
	for name in ctx.ui.layers_off or {} do on[name] = false end
	columns_of = Facts.columns({
		layers = ctx.layers,
		on = on,
		working = function(cwd: string): number return working[cwd] or 0 end,
		age = function(t: number): string return Model.age(ctx.now - t, true) end,
		short_age = function(t: number): string return Model.age(math.max(ctx.now - t, 0)) end,
		carded = function(cwd: string): boolean return carded[cwd] == true end,
		now = ctx.now,
		recent_s = Layers.RECENT_S,
		lanes = lanes,
		past = ctx.past,
		probes = ctx.probes,
		folders = folders,
		budget = C.budget(ctx.settings),
		area = if reg ~= nil then function(cwd: string): string? return areas[cwd] end else nil,
		ui = ctx.ui,
	})
	return columns_of
end
Projects.columns = columns

local function column(ctx: C.ViewCtx, id: string): Facts.Column?
	for _, col in columns(ctx) do
		if col.id == id then return col end
	end
	return nil
end

-- A cell's facts: each bit's class names its kind (`is-branch`, `is-dirty`,
-- `is-push`, `is-pr`, `is-issue`) and its tone (`is-bad`, `is-warn`,
-- `is-accent`, `is-strong`). The built-ins keep their node keys.
local BIT_KEY: { [string]: string } = { branch = "br", dirty = "d", push = "a", pr = "pr", issue = "is" }
local function bit_nodes(cell: Facts.Cell): { any }
	local out: { any } = {}
	for i, b in cell.bits do
		local class = "ar-lb" .. (if b.kind ~= nil then " is-" .. b.kind else "") .. (if b.tone ~= nil then " is-" .. b.tone else "")
		table.insert(out, U.text(class, b.text, BIT_KEY[b.kind or ""] or tostring(i)))
	end
	return out
end
Projects.bit_nodes = bit_nodes
Projects.column = column

-- Each layer whose header slot has facts puts a widget beside the name:
-- its icon and those facts, in the layers' order (lib/layer_views.luau).
-- The name gives way first, then the widgets past the room wrap out of
-- sight (`.ar-pfacts`). A tap on a widget of a layer with a tap of its own
-- (git: the git block) does that; elsewhere it folds the card, as the
-- header does. `one_line`: a repo's card, which has no rows, so a layer
-- with no header facts shows its row's there (git's, by default).
local function header_widgets(cwd: string, ctx: C.ViewCtx, one_line: boolean?): { any }
	local out: { any } = {}
	for _, col in columns(ctx) do
		local cell = col.cells[cwd]
		if cell == nil then continue end
		local bits = cell.head
		if (bits == nil or #bits == 0) and one_line and not col.own_rows and col.slots ~= nil and #col.slots.row > 0 then bits = cell.bits end
		if bits == nil or #bits == 0 then continue end
		local shown = table.clone(cell)
		shown.bits = bits
		table.insert(out, U.el("span", {
			class = "ar-hwidget" .. (if cell.act ~= nil then " is-go" else ""),
			key = "w-" .. col.id,
			title = col.label .. ": " .. cell.title,
			actions = if cell.act ~= nil then { click = cell.act } else nil,
		}, {
			U.el("span", { class = "ar-picon" }, { U.icon(col.icon) }),
			U.div("ar-lbits", bit_nodes(shown), "bits"),
		}))
	end
	return out
end

local function header_facts(cwd: string?, ctx: C.ViewCtx, one_line: boolean?): any?
	if cwd == nil then return nil end
	local kids = header_widgets(cwd, ctx, one_line)
	if #kids == 0 then return nil end
	return U.el("span", { class = "ar-pfacts", key = "widgets" }, kids)
end

-- What a project card draws under its header, one section per layer in the
-- layers' order (lib/layer_views.luau): a layer whose row slot holds its own
-- lines (Agents' agent lines, History's last-session line) draws them
-- (`lines`); any other layer with facts there draws a row, whatever its
-- cell's quiet (quiet folds lines only in cards by layer).
type Section = { col: Facts.Column, cell: Facts.Cell?, lines: boolean }
local function sections(cwd: string?, ctx: C.ViewCtx): { Section }
	local out: { Section } = {}
	for _, col in columns(ctx) do
		if col.slots == nil then continue end
		if col.own_rows and table.find(col.slots.row, LayerViews.LINES) ~= nil then
			table.insert(out, { col = col, lines = true })
			continue
		end
		local cell = if cwd ~= nil then col.cells[cwd] else nil
		if cell == nil or #cell.bits == 0 then continue end
		for _, id in col.slots.row do
			if id ~= LayerViews.LINES then
				table.insert(out, { col = col, cell = cell, lines = false })
				break
			end
		end
	end
	return out
end

-- What a layer's row on a project card does, tapped or under ⏎: its cell's
-- own act (git: the git block), else the project's page, as its line in
-- cards by layer does.
local function row_act(cell: Facts.Cell, name: string): string
	return cell.act or ("page-open=" .. name)
end

-- A layer's row: the same facts as the folder's line in cards by layer,
-- with the layer's icon and name in place of the project's.
local function layer_row(col: Facts.Column, cell: Facts.Cell, cwd: string, name: string, ctx: C.ViewCtx): any
	local kids: { any } = {
		U.el("span", { class = "ar-picon" }, { U.icon(col.icon) }),
		U.text("ar-lrow-name", col.label, "name"),
	}
	for _, node in Shapes.facts(col, cell, bit_nodes, true) do table.insert(kids, node) end
	-- The folder's actions, then its items under the row (Health's failing
	-- checks).
	local acts = Shapes.actions(col, cwd, nil, cell.actions)
	if acts ~= nil then table.insert(kids, acts) end
	local cursor = ctx.ui.cursor_file == Shapes.stop_id(col.id, cwd)
	local items = Shapes.items(col, cwd, cell, row_act(cell, name))
	local node = U.el("div", {
		class = "ar-prow ar-lrow" .. (if cursor then " is-cursor" else ""),
		key = if #items > 0 then "row" else "lr-" .. col.id,
		title = cell.title,
		actions = { click = row_act(cell, name) },
	}, kids)
	if #items == 0 then return node end
	table.insert(items, 1, node)
	return U.div("ar-lblock", items, "lr-" .. col.id)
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

-- How many past-session lines a card shows: the last one, if any.
local function past_count(project: Model.Project, ctx: C.ViewCtx): number
	return if #past_of(project, ctx) > 0 then 1 else 0
end

local function height_of(box: Box, ctx: C.ViewCtx): number
	local h = HEIGHT.head + HEIGHT.gap
	if folded(box.project, ctx) then
		return h
	end
	local cwd = box.project.cwd
	for _, s in sections(cwd, ctx) do
		if not s.lines then
			h += HEIGHT.line + #(if s.cell ~= nil then s.cell.items or {} else {}) * HEIGHT.item
		elseif s.col.id == "agents" then
			for _, agent in box.rows do
				h += if ctx.ui.open == agent.pane and ctx.ui.open_in_projects == true then HEIGHT.open else HEIGHT.line
			end
		else
			h += past_count(box.project, ctx) * HEIGHT.line
		end
	end
	h += #resumes_of(box.project, ctx) * HEIGHT.line
	return h
end

-- The boxes with their lines, in reading order, then the repos layer's
-- cards. Lines follow the lane order of the agents view (needs in queue
-- order, working, idle), so one project's agents read the same in both
-- views. A repository gets a card while the repos chip is on, no project
-- card has its folder, no search is active and its last commit is within
-- Layers.RECENT_S; older ones are quiet (the repos layer's card in cards by
-- layer folds them).
local function layout(ctx: C.ViewCtx): ({ Box }, { number }, { RepoBox })
	local list = ctx.list
	if list == nil then
		return {}, table.create(Projects.COLUMNS, 0), {}
	end
	local rank: { [C.Agent]: number } = {}
	local n = 0
	for _, lane in C.LANES do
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
		table.insert(boxes, { index = i, ord = 0, project = project, rows = rows, col = 1 })
	end
	-- A pinned project's card comes first (its page's switch, `settings.pins`);
	-- the rest, and the pinned ones among themselves, keep their order.
	local pins = ctx.settings.pins
	if pins ~= nil and next(pins) ~= nil then
		local first: { Box } = {}
		for _, box in boxes do
			if pins[box.project.name] == true then
				table.insert(first, box)
			end
		end
		if #first > 0 and #first < #boxes then
			for _, box in boxes do
				if pins[box.project.name] ~= true then
					table.insert(first, box)
				end
			end
			boxes = first
		end
	end
	local repos: { RepoBox } = {}
	if layer_on(ctx, "repos") and ctx.layers ~= nil and not Search.active(ctx.ui) then
		local shown: { [string]: boolean } = {}
		for _, box in boxes do
			if box.project.cwd ~= nil then shown[box.project.cwd] = true end
		end
		for _, repo in ctx.layers.repos do
			if not shown[repo.c] and repo.t >= ctx.now - Layers.RECENT_S then
				shown[repo.c] = true
				table.insert(repos, { repo = repo, ord = 0, col = 1 })
			end
		end
	end
	-- Reading order: each area's project cards, then its repos' cards.
	local items: { { box: Box?, repo: RepoBox?, group: string? } } = {}
	if grouped(ctx) then
		local reg = group_areas_file(ctx)
		local by: { [string]: { Box } } = {}
		local repos_by: { [string]: { RepoBox } } = {}
		for _, box in boxes do
			local name = project_group(ctx, reg, box)
			box.group = name
			if by[name] == nil then by[name] = {} end
			table.insert(by[name], box)
		end
		for _, r in repos do
			local name = folder_group(ctx, reg, r.repo.c)
			r.group = name
			if repos_by[name] == nil then repos_by[name] = {} end
			table.insert(repos_by[name], r)
		end
		boxes = {}
		local names: { string } = {}
		for _, area in reg.areas do table.insert(names, area.name) end
		table.insert(names, "")
		for _, name in names do
			for _, box in by[name] or {} do
				table.insert(boxes, box)
				table.insert(items, { box = box, group = name })
			end
			for _, r in repos_by[name] or {} do table.insert(items, { repo = r, group = name }) end
		end
	else
		for _, box in boxes do table.insert(items, { box = box }) end
		for _, r in repos do table.insert(items, { repo = r }) end
	end
	-- Columns and ordinals restart in each area: its grid is its own, and
	-- projects.css orders a narrow layout by ordinal (`ar-ord-<i>`, to 40).
	local heights: { number } = table.create(Projects.COLUMNS, 0)
	local previous: string? = nil
	local ord = 0
	for _, item in items do
		if item.group ~= previous then
			previous = item.group
			heights = table.create(Projects.COLUMNS, 0)
			ord = 0
		end
		ord += 1
		local col = 1
		for k = 2, Projects.COLUMNS do
			if heights[k] < heights[col] then
				col = k
			end
		end
		local box, r = item.box, item.repo
		if box ~= nil then
			box.ord, box.col = ord, col
			heights[col] += height_of(box, ctx)
		elseif r ~= nil then
			r.ord, r.col = ord, col
			heights[col] += HEIGHT.line + HEIGHT.gap
		end
	end
	return boxes, heights, repos
end

-- Encode the folder, not its array position: refreshing the list must not
-- give an existing editor another repo's identity.
local function repo_key(cwd: string): string
	return "g" .. (string.gsub(cwd, ".", function(char: string): string
		return string.format("%02x", string.byte(char))
	end))
end

-- The area groups: each area's project cards and repo cards (layout put them
-- in order and in columns), and Find's closed sessions in folders with no
-- project card, while on (lib/search.luau), on their area's "Other folders"
-- card.
local function groups_of(ctx: C.ViewCtx, boxes: { Box }, repos: { RepoBox }): { Group }
	local reg = group_areas_file(ctx)
	local by: { [string]: Group } = {}
	local function group(name: string): Group
		if by[name] == nil then by[name] = { name = name, boxes = {}, repos = {} } end
		return by[name]
	end
	for _, box in boxes do
		table.insert(group(box.group :: string).boxes, box)
	end
	for _, r in repos do
		table.insert(group(r.group :: string).repos, r)
	end
	for _, entry in if ctx.closed ~= nil and ctx.closed.on then ctx.closed.orphans else {} do
		local g = group(folder_group(ctx, reg, entry.cwd))
		if g.other == nil then g.other = {} end
		table.insert(g.other :: { C.ClosedSession }, entry)
	end
	local out: { Group } = {}
	for _, area in reg.areas do
		if by[area.name] ~= nil then table.insert(out, by[area.name]) end
	end
	if by[""] ~= nil then table.insert(out, by[""]) end
	return out
end

local function group_key(name: string): string
	return "g-" .. (if name == "" then "-" else name)
end

local function box_path(box: Box, path: string): string
	if box.group == nil then return path end
	return (string.gsub(path, "%.inner%.", ".inner." .. group_key(box.group) .. ".body.cols.", 1))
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
	return "Cold in " .. Model.age(math.max(left, 60))
end

-- What the project's right-click menus (menus.luau) offer.
local function facts_of(box: Box, settings: C.Settings): Menus.ProjectFacts
	local needs = 0
	for _, agent in box.rows do
		if agent.lane == "needs" then
			needs += 1
		end
	end
	return { name = box.project.name, label = C.project_label(settings, box.project.name), cwd = box.project.cwd, needs = needs, key = tostring(box.index) }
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
-- on it but its buttons (the plus keeps its own act). It
-- carries the card's right-click menu too (`menu`), so a right-click on it
-- never meets the fold alone.
local function header(box: Box, ctx: C.ViewCtx, menu: { any }?): any
	local project = box.project
	local fold = folded(project, ctx)
	local children: { any } = {}
	-- A tap on the mark or the name opens the project's page; the rest of the
	-- header still folds the card.
	local page = if project.name ~= "" then "page-open=" .. project.name else nil
	local label = C.project_label(ctx.settings, project.name)
	local mark = U.tile(project.name, ctx.logos, label, ctx.settings)
	if mark ~= nil then
		if page ~= nil then
			mark.p.actions = { click = page }
			mark.p.title = if mark.p.title then mark.p.title .. " · open the project's page" else "Open the project's page"
		end
		table.insert(children, mark)
	end
	local name_node = U.text("ar-pname", if project.name == "" then UNKNOWN else label, "name")
	if page ~= nil then
		name_node.p.actions = { click = page }
		name_node.p.title = "Open the project's page"
	end
	table.insert(children, name_node)
	local widgets = header_facts(project.cwd, ctx)
	if widgets ~= nil then table.insert(children, widgets) end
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
	-- The page's icon (user, 2026-11-09: "you haven't put the settings icon
	-- on the project UI"), then the plus, which opens the form in the primary
	-- folder; the unknown project has no page and no directory.
	if page ~= nil then
		table.insert(children, U.ibutton("page", "sliders", "Settings for " .. label, page, "is-plus"))
	end
	local primary = Page.primary(ctx, project)
	if primary ~= nil then
		table.insert(
			children,
			U.ibutton("plus", "plus", "New agent in " .. label, "new-here=" .. primary, "is-plus")
		)
	end
	local node = U.el("div", {
		-- `has-widgets`: the widgets keep their facts whole (projects.css).
		class = "ar-phead" .. (if widgets ~= nil then " has-widgets" else ""),
		key = "head",
		title = if fold then "Expand the card" else "Collapse the card",
		attrs = { ["aria-expanded"] = if fold then "false" else "true" },
		actions = { click = "fold=p:" .. project.name, menu = menu },
	}, children)
	return if ctx.ui.search_open then U.keep_tap(node, "fold=p:" .. project.name) else node
end

-- Lines ---------------------------------------------------------------------------

-- The progress wording is the card's (Model.progress_text).
local function progress_text(progress: C.Progress?): string
	if progress == nil then
		return "Working"
	end
	if progress.unavailable then
		return "Progress unavailable"
	end
	return Model.progress_text(progress) or "Working"
end

local function age_of(agent: C.Agent, now: number): string
	return Model.age(math.max(now - agent.since, 0))
end

-- What the line says about the agent: why it needs the user (or whom it waits
-- on), the progress, or how long it has been idle, parked or exited. An
-- `awaits` reason (a crew member waiting on another member, lib/links.luau) is
-- not in the warning colour (that is for needs-you reasons): CSS draws it muted,
-- as on the cards.
local function state_node(agent: C.Agent, now: number, palette: string?): any
	local kind = if agent.reason ~= nil then agent.reason.kind else nil
	if agent.lane == "needs" or kind == "awaits" then
		local reason = U.reason(agent, palette)
		if reason ~= nil then
			return reason
		end
	end
	if agent.lane == "needs" then
		return U.text("ar-pstate", "Needs you")
	elseif agent.lane == "working" then
		return U.text("ar-pstate", progress_text(agent.progress))
	elseif agent.state == "parked" then
		return U.text("ar-pstate", "Parked " .. age_of(agent, now))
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
	if ctx.started ~= nil and ctx.started[agent.pane] then
		class ..= " is-started"
	end
	-- The spinner of a working agent, the ring of a parked one, a plain dot
	-- for the rest.
	local lamp = if agent.lane == "working" or agent.state == "parked" then U.lamp(agent.state) else U.lamp("idle")
	local trail = { state_node(agent, ctx.now, ctx.settings.palette) }
	-- A copy from this line's menu: a check pops on it (C11).
	if ctx.copied ~= nil and ctx.copied["a" .. tostring(agent.pane)] ~= nil then
		table.insert(trail, U.copied_mark(ctx.copied["a" .. tostring(agent.pane)]))
	end
	local node = Card.head_row({
		key = "a" .. tostring(agent.pane),
		class = class,
		actions = { click = "card=" .. tostring(agent.pane), menu = Menus.agent(agent, "projects", ctx.now, ctx.model_roles, ctx.model_cycle, Menus.place(ctx.ui, "line")) },
	}, U.text("ar-ptitle", agent.title), agent.window, { lamp }, trail, "button")
	return if ctx.ui.search_open then U.keep_tap(node, "card=" .. agent.pane) else node
end

-- The phone taps this field over the plus. The form routes its keys without
-- moving focus away from the stable overlay path.
local function plus_overlay(): any
	return U.div("ar-pnew is-closed", {
		U.node("editor", {
			key = "editor",
			class = "ar-editor",
			text = "",
			cursor = 0,
			placeholder = "",
		}),
	}, "new")
end

-- A resumed session waits here until its agent is listed.
local function pending_line(title: string, state: string, key: string): any
	return U.div("ar-pres", {
		U.node("spinner", { style = "braille", tone = "accent" }),
		U.text("ar-ptitle", title),
		U.text("ar-pstate", state),
	}, key)
end

-- Past sessions -----------------------------------------------------------------------

-- The `N older ›` button at the end of the last line (0.53.0; user,
-- 2026-11-05: "B explorer for older"): opens the session explorer of the
-- card's directory (lib/v_sessions.luau), as `o` does. `n`: how many sessions
-- come before the last one.
local function older_button(cwd: string, n: number): any
	return U.el("button", {
		key = "older",
		class = "ar-pold",
		title = "Explore the past sessions (o)",
		actions = { click = "older=" .. cwd },
	}, { U.text("ar-pold-l", tostring(n) .. " older", "l"), U.icon("chev-r") })
end

-- The last line: the history icon (a session, not an agent: no lamp), the
-- title, how long ago the session was last written and, when there are older
-- sessions, the `N older ›` button. A tap resumes the session. `d` as for an
-- agent's line.
local function session_line(session: C.PastSession, ctx: C.ViewCtx, button: any?, facts: Menus.ProjectFacts, d: number?): any
	local class = "ar-prow ar-ppast" .. Carousel.classes(ctx.carousel, "p1", d)
	if ctx.ui.cursor_file == session.file then
		class ..= " is-cursor"
	end
	local kids: { any } = {
		U.el("span", { class = "ar-picon" }, { U.icon("history") }),
		U.text("ar-ptitle", session.title),
		U.text("ar-pstate", Model.age(math.max(ctx.now - session.at, 0))),
	}
	if button ~= nil then
		table.insert(kids, button)
	end
	if ctx.copied ~= nil and facts.key ~= nil and ctx.copied["s" .. facts.key] ~= nil then
		table.insert(kids, U.copied_mark(ctx.copied["s" .. facts.key]))
	end
	local node = U.el("button", {
		key = "past",
		class = class,
		title = "Resume this session",
		actions = { click = "resume=" .. session.file, menu = Menus.past(session, facts, Menus.place(ctx.ui, "line")) },
	}, kids)
	return if ctx.ui.search_open then U.keep_tap(node, "resume=" .. session.file) else node
end

-- The card's menu on each part outside its fields and lines, its copy row
-- named after that part: Tern copies only the held part, the header, one
-- line (the work line of provider and forge facts, a session being resumed) or
-- an agent's card opened in place when it holds no field.
local function project_parts(children: { any }, menu: { any }?): { any }
	U.menu_around_fields(children, menu)
	local parts: { [string]: string } = { head = "header" }
	for _, child in children do
		local key = if type(child) == "table" and child.p ~= nil then child.p.key else nil
		if type(key) == "string" and string.match(key, "^a%d+$") ~= nil then
			parts[key] = "card"
		end
	end
	Menus.label_parts(children, menu, parts, "line")
	return children
end

-- A project card: the plain band of a card header and the plain line. Its
-- class names its colour (`is-c<n>`, for the mark's tile) and its order
-- (`ar-ord-<i>`, for the narrow layout where the columns dissolve); a folded
-- card is its header alone (`is-folded`).
local function box_node(box: Box, ctx: C.ViewCtx): any
	local project = box.project
	local class = "ar-pbox ar-ord-" .. tostring(box.ord)
	if project.name == "" then
		class ..= " is-unknown"
	else
		class ..= " is-c" .. tostring(U.tile_color(project.name, ctx.settings, project.color))
	end
	local facts = facts_of(box, ctx.settings)
	local menu = Menus.project(facts, Menus.place(ctx.ui, "header"))
	local children: { any } = { header(box, ctx, menu) }
	if ctx.copied ~= nil and ctx.copied["p" .. tostring(box.index)] ~= nil then
		table.insert(children, U.copied_mark(ctx.copied["p" .. tostring(box.index)]))
	end
	-- Resumed sessions stay below the header. The persistent plus editor
	-- follows them, with no layout height.
	if not folded(project, ctx) then
		for n, resume in resumes_of(project, ctx) do
			table.insert(children, pending_line(resume.title, "resuming", "r" .. tostring(n)))
		end
	end
	if project.cwd ~= nil then
		table.insert(children, plus_overlay())
	end
	if folded(project, ctx) then
		return U.el("div", { class = class .. " is-folded", key = "p" .. tostring(box.index) }, project_parts(children, menu))
	end
	-- The carousel: the lines of the project card that holds the open card
	-- shrink and fade by their distance from it (agent lines, then the last
	-- line after them), and a step between its agent lines rolls them.
	local at: number? = nil
	if ctx.ui.open_in_projects == true then
		for i, agent in box.rows do
			if agent.pane == ctx.ui.open then
				at = i
			end
		end
	end
	-- Each layer's lines or row, in the layers' order (sections).
	local cwd = project.cwd
	local after_agents = false
	for _, s in sections(cwd, ctx) do
		if s.lines and s.col.id == "agents" then
			for i, agent in box.rows do
				local d = if at ~= nil then i - at else nil
				if ctx.ui.open == agent.pane and ctx.ui.open_in_projects == true then
					table.insert(children, Card.render(ctx, agent, d))
				else
					table.insert(children, row(agent, ctx, d))
				end
			end
			after_agents = true
		elseif s.lines then
			-- The last line's distance: past the card's last agent line.
			local sessions = past_of(project, ctx)
			if #sessions > 0 and cwd ~= nil then
				local button = if #sessions > 1 then older_button(cwd, #sessions - 1) else nil
				table.insert(children, session_line(sessions[1], ctx, button, facts, if at ~= nil and after_agents then #box.rows - at + 1 else nil))
			end
		elseif s.cell ~= nil and cwd ~= nil then
			table.insert(children, layer_row(s.col, s.cell, cwd, project.name, ctx))
		end
	end
	-- A right-click on the card outside a line (a line has its own menu) and
	-- outside its text fields, which keep their own (U.menu_around_fields).
	return U.el("div", { class = class, key = "p" .. tostring(box.index) }, project_parts(children, menu))
end

-- A repo's card (the repos layer in cards by project): one line, the repo's
-- mark and name, the layers' widgets (git's facts by default), the last
-- commit's age and the plus. A tap on the line opens the repo in Tern's git
-- block; its plus keeps its own act.
local function repo_card(r: RepoBox, ctx: C.ViewCtx): any
	local repo = r.repo
	local label = C.project_label(ctx.settings, repo.n)
	local kids: { any } = {
		U.tile(repo.n, ctx.logos, label, ctx.settings),
		U.text("ar-pname", label, "name"),
	}
	local widgets = header_facts(repo.c, ctx, true)
	if widgets ~= nil then table.insert(kids, widgets) end
	table.insert(kids, U.text("ar-pstate", if repo.t > 0 then Model.age(ctx.now - repo.t) else "", "age"))
	table.insert(kids, U.ibutton("plus", "plus", "New agent in " .. label, "new-here=" .. repo.c, "is-plus"))
	local row = U.el("div", {
		class = "ar-prow ar-prepo" .. (if widgets ~= nil then " has-widgets" else ""),
		key = "row",
		title = "Open " .. label .. " in the git block",
		actions = { click = "git=" .. repo.c },
	}, kids)
	local class = "ar-pbox ar-rline is-repo ar-ord-" .. tostring(r.ord) .. " is-c" .. tostring(U.tile_color(repo.n, ctx.settings))
	return U.div(class, { row, plus_overlay() }, repo_key(repo.c))
end

-- Find's closed sessions in folders with no project card (0.134.0): one card,
-- a line per session (its title, folder and age) that resumes it, as a
-- project card's last line does. At most SHOWN lines; the rest are a count.
local SHOWN = 50
local function other_card(entries: { C.ClosedSession }, ctx: C.ViewCtx): any
	local lines: { any } = {
		U.div("ar-phead is-static", {
			U.el("span", { class = "ar-ptile is-repos" }, { U.icon("history") }),
			U.text("ar-pname", "Other folders", "name"),
			U.text("ar-pstate", tostring(#entries), "n"),
		}, "head"),
	}
	for i, entry in entries do
		if i > SHOWN then
			table.insert(lines, U.text("ar-prow ar-repos-more", string.format("%d more · narrow the search", #entries - SHOWN), "more"))
			break
		end
		table.insert(lines, U.el("button", { key = "o" .. tostring(i), class = "ar-prow ar-ppast ar-pother", title = "Resume this session in " .. entry.cwd, actions = { click = "resume=" .. entry.file } }, {
			U.el("span", { class = "ar-picon" }, { U.icon("history") }),
			U.text("ar-ptitle", entry.title, "title"),
			U.text("ar-pfolder", string.match(entry.cwd, "([^/]+)/*$") or "", "folder"),
			U.text("ar-pstate", Model.age(math.max(ctx.now - entry.at, 0)), "age"),
		}))
	end
	return U.div("ar-pbox is-repos is-other", lines, "other")
end

-- The view ---------------------------------------------------------------------------

-- The plan 3.8 states: no model yet, and no agent and no session project at all.
local function empty_state(list: C.List?): any
	if list == nil then
		return U.div("ar-pempty", { U.text("ar-pempty-t", "Loading agents…", "title") }, "empty")
	end
	return U.div("ar-pempty", {
		U.text("ar-pempty-t", "No agents run", "title"),
	}, "empty")
end

-- The view (key `projects`, in every state); roster.luau puts it in
-- `main.app.body`.
local function grouped_render(ctx: C.ViewCtx, groups: { Group }): any
	local children: { any } = {}
	for _, group in groups do
		local columns: { { any } } = {}
		for k = 1, Projects.COLUMNS do columns[k] = {} end
		for _, box in group.boxes do table.insert(columns[box.col], box_node(box, ctx)) end
		for _, r in group.repos do table.insert(columns[r.col], repo_card(r, ctx)) end
		local cols: { any } = {}
		for k, cards in columns do table.insert(cols, U.div("ar-pcol", cards, "c" .. tostring(k))) end
		local body: { any } = {}
		if #group.boxes > 0 or #group.repos > 0 then table.insert(body, U.div("ar-pgcols", cols, "cols")) end
		if group.other ~= nil then table.insert(body, other_card(group.other, ctx)) end
		table.insert(children, U.div("ar-pgroup", {
			U.div("ar-pghead" .. (if group.name == "" then " is-none" else ""), {
				U.text("ar-pgname", if group.name == "" then "No area" else group.name, "name"),
				U.text("ar-pgcount", U.plural(#group.boxes, "project", "projects"), "count"),
			}, "head"),
			U.div("ar-pgbody", body, "body"),
		}, group_key(group.name)))
	end
	return U.keep_scroll("ar-projects is-grouped", children, "projects", ctx.ui.search_open == true)
end

-- What one card stands for (dev/composable-projects-view.md): `project`
-- (today's cards) or `layer` (lib/v_layer_cards.luau), `ui.pivot`, saved.
function Projects.pivot(ctx: C.ViewCtx): string
	return if ctx.ui.pivot == "layer" then "layer" else "project"
end

-- The cards by layer: the rows are the project cards' folders in their
-- order (find, pins and areas applied), then, with the repos chip on and no
-- search, the repositories without a card.
local function layer_render(ctx: C.ViewCtx): any
	local list = ctx.list
	if list == nil then
		return U.keep_scroll("ar-projects", { empty_state(list) }, "projects", ctx.ui.search_open == true)
	end
	local rows: { LayerCards.Row } = {}
	local shown: { [string]: boolean } = {}
	-- Each folder's area while the view groups by area (the layer cards
	-- group their lines by it).
	local reg = if grouped(ctx) then group_areas_file(ctx) else nil
	for _, box in layout(ctx) do
		local cwd = box.project.cwd
		if cwd ~= nil and box.project.name ~= "" and not shown[cwd] then
			shown[cwd] = true
			local group = if reg ~= nil then project_group(ctx, reg, box) else nil
			table.insert(rows, { cwd = cwd, name = box.project.name, act = "page-open=" .. box.project.name, group = group })
		end
	end
	if layer_on(ctx, "repos") and ctx.layers ~= nil and not Search.active(ctx.ui) then
		for _, repo in ctx.layers.repos do
			if not shown[repo.c] then
				shown[repo.c] = true
				table.insert(rows, { cwd = repo.c, name = repo.n, act = "git=" .. repo.c, group = if reg ~= nil then folder_group(ctx, reg, repo.c) else nil })
			end
		end
	end
	local cols = columns(ctx)
	local children = LayerCards.render(ctx, cols, rows, Projects.COLUMNS, bit_nodes)
	if children == nil then
		local text = if #cols == 0 then "No layer is on" elseif Search.active(ctx.ui) then "The filter hides projects" else "No layer has facts about these projects"
		return U.keep_scroll("ar-projects is-layers", { U.div("ar-pempty", { U.text("ar-pempty-t", text, "title") }, "empty") }, "projects", ctx.ui.search_open == true)
	end
	return U.keep_scroll("ar-projects is-layers", children, "projects", ctx.ui.search_open == true)
end

function Projects.render(ctx: C.ViewCtx): any
	columns_ctx = nil
	if Projects.pivot(ctx) == "layer" then return layer_render(ctx) end
	local list = ctx.list
	local boxes, heights, repos = layout(ctx)
	if grouped(ctx) and list ~= nil then
		local groups = groups_of(ctx, boxes, repos)
		if #groups > 0 then return grouped_render(ctx, groups) end
	end
	local other = if ctx.closed ~= nil and ctx.closed.on and #ctx.closed.orphans > 0 then ctx.closed.orphans else nil
	if list == nil or (#boxes == 0 and #repos == 0 and not Search.active(ctx.ui)) then
		return U.keep_scroll("ar-projects", { empty_state(list) }, "projects", ctx.ui.search_open == true)
	end
	if #boxes == 0 and #repos == 0 and other == nil then
		return U.keep_scroll("ar-projects", { U.div("ar-pempty", { U.text("ar-pempty-t", "The filter hides projects", "title") }, "empty") }, "projects", ctx.ui.search_open == true)
	end
	local columns: { { any } } = {}
	for k = 1, Projects.COLUMNS do
		columns[k] = {}
	end
	for _, box in boxes do
		table.insert(columns[box.col], box_node(box, ctx))
	end
	for _, r in repos do
		table.insert(columns[r.col], repo_card(r, ctx))
	end
	if other ~= nil then
		local col = 1
		for k = 2, Projects.COLUMNS do
			if heights[k] < heights[col] then col = k end
		end
		table.insert(columns[col], other_card(other, ctx))
	end
	local children: { any } = {}
	for k, cards in columns do
		table.insert(children, U.div("ar-pcol", cards, "c" .. tostring(k)))
	end
	return U.keep_scroll("ar-projects", children, "projects", ctx.ui.search_open == true)
end

-- A line j/k can move to, with its node path, so roster.luau can reveal the
-- cursor, and its card: an agent's (`pane`), a past session's (`file`) or a
-- layer stop (`file` its Shapes.stop_id, `act` what ⏎ does).
export type Entry = { pane: number?, file: string?, path: string, box: number, act: string? }

-- The lines in reading order. Cards by project: each card's sections in
-- the layers' order (its agents, its layers' rows, its last closed
-- session); a folded card has none. Cards by layer: each card's lines as
-- LayerCards.render placed them (LayerCards.stops).
function Projects.order(ctx: C.ViewCtx): { Entry }
	local out: { Entry } = {}
	if Projects.pivot(ctx) == "layer" then
		layer_render(ctx)
		for _, s in LayerCards.stops do
			table.insert(out, { file = s.file, path = s.path, box = 0, act = s.act })
		end
		return out
	end
	local boxes = layout(ctx)
	for _, box in boxes do
		if folded(box.project, ctx) then
			continue
		end
		local cwd = box.project.cwd
		for _, s in sections(cwd, ctx) do
			if s.lines and s.col.id == "agents" then
				for _, agent in box.rows do
					table.insert(out, { pane = agent.pane, path = box_path(box, C.path_project_agent(box.col, box.index, agent.pane)), box = box.index })
				end
			elseif s.lines then
				local last = past_of(box.project, ctx)[1]
				if last ~= nil then
					table.insert(out, { file = last.file, path = box_path(box, C.path_past(box.col, box.index)), box = box.index })
				end
			elseif s.cell ~= nil and cwd ~= nil then
				table.insert(out, {
					file = Shapes.stop_id(s.col.id, cwd),
					path = box_path(box, string.format("main.app.body.projects.inner.c%d.p%d.lr-%s", box.col, box.index, s.col.id)),
					box = box.index,
					act = row_act(s.cell, box.project.name),
				})
			end
		end
	end
	return out
end

-- Resolve a repo card's hidden plus editor from its rendered placement. The
-- column is not checked: a poll can move a card to another column between
-- the render and the tap, and the folder key alone names the repo.
local function pattern(s: string): string
	return (string.gsub(s, "[%^%$%(%)%%%.%[%]%*%+%-%?]", "%%%0"))
end
function Projects.repo_cwd_of_path(ctx: C.ViewCtx, id: string): string?
	local _, _, repos = layout(ctx)
	for _, r in repos do
		local prefix = if r.group ~= nil then "main.app.body.projects.inner." .. group_key(r.group) .. ".body.cols" else "main.app.body.projects.inner"
		if string.match(id, "^" .. pattern(prefix) .. "%.c%d+" .. pattern("." .. repo_key(r.repo.c) .. ".new.editor") .. "$") ~= nil then
			return r.repo.c
		end
	end
	return nil
end

-- The project card of an index: its directory, for the plus and `n`.
-- With `ctx`, the project's primary folder (its page's setting).
function Projects.cwd_of(list: C.List?, index: number, now: number, ctx: C.ViewCtx?): string?
	if list == nil then
		return nil
	end
	local project = Model.projects(list, now)[index]
	if project == nil then
		return nil
	end
	return if ctx ~= nil then Page.primary(ctx, project) else project.cwd
end

return Projects
