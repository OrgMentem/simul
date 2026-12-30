--!strict
-- View 2, "projects" (wave 2, Projects view slice; CSS in projects.css). It
-- answers: which projects have agents now, which needs the user first, how many
-- agents work, wait, idle or need care in each, what each working agent does,
-- and which projects have no working agent.
--
-- One card per project (0.20.0; the user: "the cards should be projects, with a
-- line for each agent in that project"). A card is a header (the project's
-- mark and its name, both of which open the project's page, and its layer
-- widgets, right-aligned) over one line per agent: the lamp or spinner, the
-- title, and the state, progress or why it needs you. No state counts, no care
-- notes: each line says its own state. The unknown project has no directory,
-- so no new-agent button and no mark.
--
-- The new-agent button is Agents' `new` fact (0.207.0; user, 2026-11-22:
-- "remove the + by default - the new agent can be a widget/item itself under
-- the agents provider/layer"; 0.208.0: "make new agent on in header by
-- default"): in the header (the plus, `ar-ibtn is-plus`, at its right end)
-- unless its sheet takes it out, and in the row (a `New agent` line after
-- the agent lines) when the sheet adds it, each opening the new-agent form in the
-- project's primary folder.
--
-- A tap on a card's header (act `fold=p:<project name>`, not on its buttons)
-- folds the card to its header, and a tap on the folded header unfolds it
-- (0.25.0; user, 2026-11-02: "I'd also like to collapse a project card by
-- tapping its header"; `ui.folded`, saved). A folded card's header is the
-- same header the layers' settings make, and no more (0.305.0; user,
-- 2026-11-30: headers honour the user setting when collapsed).
-- Its lines leave j/k (Projects.order).
--
-- A Tern session's project with no agent is a card too (0.23.0; user,
-- 2026-11-01: "what about projects with no active agents? perhaps derive from
-- tern's own session list?", lib/places.luau): its header and its past
-- sessions, after the cards with agents. Its new-agent button and its
-- resumes go into that session.
--
-- The header's plus keeps an invisible editor over it so a phone tap raises
-- the keyboard; the form takes the message while this editor keeps its
-- stable path. The `New agent` line carries its own (U.keep_tap).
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
-- (one per Model.projects entry) > `head` and, with the plus in the header,
-- the folder-keyed plus field (`keep-new-here=….editor`), `r<n>` (a session
-- being resumed), `a<pane>` (Contracts.path_project_agent), `new` (the
-- `New agent` line), `past` (with its `older` button; Contracts.path_past);
-- a folded card keeps `head` and the plus overlay. A tap
-- on an agent's line (act `card=<pane>`) opens the agent's full card in place
-- of the line, under the same key (Card.render); the view stays. A tap on the
-- open card's header closes it back to its line. A tap on its text leaves it open
-- (lib/v_card.luau). Needs-you agents come first among the lines, as in the
-- agents view's lanes.
--
-- The spheres file orders the groups. Each project card uses its display
-- sphere, even while it sits outside the view to keep an open card in reach.
-- Grouped paths insert `g-<sphere>.body.cols` before a project's column.
-- `g--` names the Other group.

local Archive = require("./archive")
local C = require("./contracts")
local Marks = require("./v_marks")
local Carousel = require("./carousel")
local Card = require("./v_card")
local Model = require("./model")
local Menus = require("./menus")
local U = require("./ui")
local Kv = require("./kv")
local Layers = require("./layers")
local Facts = require("./facts")
local LayerCards = require("./v_layer_cards")
local Shapes = require("./v_layer_shapes")
local LayerViews = require("./layer_views")
local Sources = require("./layer_sources")

local Page = require("./v_page")
local Past = require("./past")
local Search = require("./search")
local Spheres = require("./spheres")
local SphereView = require("./v_spheres_edit")
local ReturnKey = require("./return_key")
local require = require("./once")(function(path: string): any return (require(path)) end)

local Projects = {}
Projects.GROUP_BY_SPHERE = true

local UNKNOWN = "Unknown project"


type Box = { index: number, ord: number, project: Model.Project, rows: { C.Agent }, col: number, group: string?, folded: boolean? }
type Group = { name: string, boxes: { Box }, other: { C.ClosedSession }? }

-- Reuse the poll's spheres file from the roster cache when it is available.
local spheres_file_text: string? = nil
local spheres_file: Spheres.SpheresFile? = nil
export type SphereCtx = { list: C.List?, focus_spheres_file: any?, focus_folders: { [string]: { string } }?,
	project_spheres: C.ProjectSpheres? }
local function group_spheres_file(ctx: SphereCtx): Spheres.SpheresFile
	if ctx.project_spheres ~= nil then return ctx.project_spheres.reg end
	if ctx.focus_spheres_file ~= nil then return ctx.focus_spheres_file end
	local text = if ctx.list ~= nil then ctx.list.focus_spheres_file else nil
	if spheres_file == nil or spheres_file_text ~= text then
		spheres_file_text, spheres_file = text, Spheres.read(text)
	end
	return spheres_file :: Spheres.SpheresFile
end

Projects.spheres_file = group_spheres_file

-- No sphere yet: no group headers, not one "Other" header over every card.
local function grouped(ctx: C.ViewCtx): boolean
	return Projects.GROUP_BY_SPHERE and (#group_spheres_file(ctx).spheres > 0 or (ctx.repo_projects and #ctx.repo_projects > 0) == true)
end

local function known_group(reg: Spheres.SpheresFile, name: string?): string
	if name ~= nil then
		for _, sphere in reg.spheres do if sphere.name == name then return name end end
	end
	return ""
end

local function folder_spheres(ctx: SphereCtx): { [string]: { string } }?
	return ctx.focus_folders or (if ctx.list ~= nil then ctx.list.folder_spheres else nil)
end

local function project_group(ctx: SphereCtx, reg: Spheres.SpheresFile, project: Model.Project): string
	local local_view, cwd = ctx.project_spheres, project.cwd
	if local_view ~= nil and cwd ~= nil then
		for _, agent in project.agents do
			if (agent.home or agent.cwd) == cwd then
				local names = if agent.sphere_local then local_view.agents[agent.pane] else agent.spheres
				return known_group(reg, if names ~= nil then names[1] else nil)
			end
		end
		local names = local_view.folders[cwd]
		return known_group(reg, if names ~= nil then names[1] else nil)
	end
	return known_group(reg, Model.project_sphere(project, folder_spheres(ctx)))
end

-- The provider gets the same display sphere as the card, with no key for Other.
function Projects.sphere_for(ctx: SphereCtx, project: Model.Project): string?
	local name = project_group(ctx, group_spheres_file(ctx), project)
	return if name ~= "" then name else nil
end

-- Cards go into COLUMNS columns, each into the shortest so far (user,
-- 2026-11-01: rows of cards left holes under the short ones). The heights are
-- estimates in pixels from what a card holds. projects.css lays the columns
-- side by side on a wide window and dissolves them on a narrower one
-- (`display: contents`), where the cards' ordinals restore reading order.
Projects.COLUMNS = 3
local HEIGHT = { head = 41, line = 28, open = 330, gap = 14, item = 30 }

-- Keep facts with the context that built them. Their refresh actions can
-- retain its UI. Each render starts fresh because a context can change.
type FactCtx = C.ViewCtx & { project_columns: { Facts.Column }?, project_columns_for: C.ViewCtx? }
local function columns(ctx: C.ViewCtx): { Facts.Column }
	local cache = ctx :: FactCtx
	local cached = cache.project_columns
	if cache.project_columns_for == ctx and cached ~= nil then return cached end
	local working: { [string]: number } = {}
	local carded: { [string]: boolean } = {}
	local folders: { string } = {}
	local spheres: { [string]: string } = {}
	local lanes: { [string]: C.LayerLanes } = {}
	local reg = if grouped(ctx) then group_spheres_file(ctx) else nil
	if ctx.list ~= nil then
		for _, project in Model.projects(ctx.list, ctx.now, ctx.repo_projects) do
			if project.cwd ~= nil then
				working[project.cwd] = (working[project.cwd] or 0) + project.working
				if not carded[project.cwd] then
					table.insert(folders, project.cwd)
					-- The card's sphere, as layer_render groups its lines.
					if reg ~= nil then spheres[project.cwd] = project_group(ctx, reg, project) end
				end
				carded[project.cwd] = true
				local n: C.LayerLanes = lanes[project.cwd] or { needs = 0, working = 0, idle = 0 }
				n.needs += project.needs
				n.working += project.working
				n.idle += project.idle
				for _, agent in project.agents do
					local state = U.dot_state(agent.lane, agent)
					if state == "done" then n.done = (n.done or 0) + 1 elseif state == "waits" then n.waits = (n.waits or 0) + 1 end
				end
				lanes[project.cwd] = n
			end
		end
	end
	table.sort(folders)
	-- Agents is on until its chip turns it off.
	local on: { [string]: boolean } = table.clone(ctx.ui.layers or {})
	for name in ctx.ui.layers_off or {} do on[name] = false end
	local found = Facts.columns({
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
		sphere = if reg ~= nil then function(cwd: string): string? return spheres[cwd] end else nil,
		ui = ctx.ui,
		window = if ctx.list ~= nil then ctx.list.window else nil,
	})
	cache.project_columns, cache.project_columns_for = found, ctx
	return found
end
Projects.columns = columns

local function column(ctx: C.ViewCtx, id: string): Facts.Column?
	for _, col in columns(ctx) do
		if col.id == id then return col end
	end
	return nil
end

-- Where Agents places its new-agent button (Sources.NEW_AGENT): the
-- header, the row (after the agent lines), both or neither. Neither while
-- Agents is off.
local function new_agent_slots(ctx: C.ViewCtx): (boolean, boolean)
	local col = column(ctx, "agents")
	if col == nil then return false, false end
	return table.find(col.slots.head, Sources.NEW_AGENT) ~= nil, table.find(col.slots.row, Sources.NEW_AGENT) ~= nil
end

-- The lanes whose agents Agents draws as dots under the project's name
-- (Sources.LANES in its header), or nil for none. Not while Agents is off.
local function agent_dots(ctx: C.ViewCtx): { [string]: boolean }?
	local col = column(ctx, "agents")
	if col == nil then return nil end
	local lanes: { [string]: boolean }? = nil
	for _, id in Sources.LANES do
		if table.find(col.slots.head, id) ~= nil then
			lanes = lanes or {}
			;(lanes :: any)[id] = true
		end
	end
	return lanes
end

-- An agent's lane for Agents' facts: a parked agent goes with idle.
local function lane_of(agent: C.Agent): string
	if agent.state ~= "parked" and (agent.lane == "needs" or agent.lane == "working") then return agent.lane end
	return "idle"
end

-- The agents whose lines Agents draws: those of the lanes in its row
-- (Sources.LANES), in the card's order; none while Agents is off.
local function lane_agents(col: Facts.Column?, rows: { C.Agent }): { C.Agent }
	local out: { C.Agent } = {}
	if col == nil then return out end
	for _, agent in rows do
		if table.find(col.slots.row, lane_of(agent)) ~= nil then table.insert(out, agent) end
	end
	return out
end

-- Whether Agents' row holds any lane's lines.
local function agent_lines(col: Facts.Column): boolean
	for _, id in Sources.LANES do
		if table.find(col.slots.row, id) ~= nil then return true end
	end
	return false
end

-- Whether Agents' row holds the last-session line (Sources.SESSION_LINE).
local function session_row(col: Facts.Column): boolean
	return table.find(col.slots.row, Sources.SESSION_LINE) ~= nil
end

-- Agents' dots: one per agent (`list`: each one's state, that of U.dot_state
-- or parked) in the order of DOT_WORDS, coloured by that state (cards.css),
-- at most MAX_DOTS and then a count. They take no tap. nil with no agent.
local MAX_DOTS = 12
local DOT_ORDER: { [string]: number } = { needs = 1, done = 2, working = 3, waits = 4, idle = 5, parked = 6 }
local DOT_WORDS = { { "needs", "need you" }, { "done", "done" }, { "working", "working" }, { "waits", "waiting" }, { "idle", "idle" }, { "parked", "parked" } }
local function dots_of(list: { string }): any?
	if #list == 0 then return nil end
	table.sort(list, function(a: string, b: string): boolean return DOT_ORDER[a] < DOT_ORDER[b] end)
	local n: { [string]: number } = { needs = 0, done = 0, working = 0, waits = 0, idle = 0, parked = 0 }
	for _, state in list do n[state] += 1 end
	local kids: { any } = {}
	for i = 1, math.min(#list, MAX_DOTS) do
		table.insert(kids, U.el("span", { class = "ar-pdot is-" .. list[i], key = tostring(i) }))
	end
	if #list > MAX_DOTS then table.insert(kids, U.text("ar-pdots-more", "+" .. tostring(#list - MAX_DOTS), "more")) end
	local said: { string } = {}
	for _, part in DOT_WORDS do
		if n[part[1]] > 0 then table.insert(said, tostring(n[part[1]]) .. " " .. (if part[1] == "needs" and n.needs == 1 then "needs you" else part[2])) end
	end
	local title = table.concat(said, " · ")
	return U.el("span", { class = "ar-pdots", key = "dots", title = title, attrs = { ["aria-label"] = title } }, kids)
end

-- A cell's facts: each bit's class names its kind (`is-branch`, `is-dirty`,
-- `is-push`, `is-pr`, `is-issue`) and its tone (`is-bad`, `is-warn`,
-- `is-accent`, `is-strong`, `is-live`). The built-ins keep their node keys.
-- A bit with an act of its own (the forge counts: their pages) is a link (`is-link`).
local BIT_KEY: { [string]: string } = { branch = "br", dirty = "d", push = "a", pr = "pr", issue = "is" }
local function fact_range(bits: { Facts.Bit }, first: number, last: number, title: string?): { any }
	local out: { any } = table.create(last - first + 1)
	for i = first, last do
		local b = bits[i]
		-- A header slot kept for a fact this folder lacks (Facts gaps).
		if b.kind == "gap" then continue end
		if b.kind == "probe-wait" then
			table.insert(out, U.wait_spinner("Probing this folder", tostring(i)))
			continue
		end
		local class = "ar-lb" .. (if b.kind ~= nil then " is-" .. b.kind else "") .. (if b.tone ~= nil then " is-" .. b.tone else "") .. (if b.act ~= nil then " is-link" .. Shapes.mac(b.act) else "")
		local key = BIT_KEY[b.kind or ""]
		if key ~= nil then
			for j = 1, i - 1 do
				if bits[j].kind == b.kind then key = nil; break end
			end
		end
		-- Git's counts: Tern's `files` and `push` icons with the number, no
		-- dot or arrow glyph (user, 2026-11-27: the dot and the colours
		-- meant other things; projects.css keeps them quiet). `files`, not
		-- `diff` (its ± read as plus or minus) nor `file` (sharp corners):
		-- The user's pick from a probe of the icons that render, 2026-12-01.
		local text: string? = b.text
		local kids: { any }? = nil
		if b.kind == "dirty" or b.kind == "push" then
			text = nil
			kids = { U.icon(if b.kind == "dirty" then "files" else "push"), U.el("span", { key = "n", text = string.match(b.text, "%d+") or b.text }) }
		end
		table.insert(out, U.el("span", { class = class, text = text, title = if b.act ~= nil then "Open " .. b.text else title or b.text, key = key or tostring(i), actions = if b.act ~= nil then { click = b.act } else nil }, kids))
	end
	return out
end

-- Agents' counts by lane (`kind = "lane"`) are dots in cards by layer too,
-- as under the project's name (user, 2026-11-27): one dots node where the
-- first of them was, a dot per agent of each lane picked, a ring for a working
-- one that only waits. The counts carry no parked agents of their own: those
-- go with idle.
local function bit_nodes(cell: Facts.Cell): { any }
	local title = if cell.tap then cell.title else nil
	local parts, vals = cell.parts, cell.vals
	if parts == nil or vals == nil then return fact_range(cell.bits, 1, #cell.bits, title) end
	local rest: { Facts.Bit } = {}
	local list: { string } = {}
	local at: number? = nil
	for _, b in cell.bits do
		if b.kind ~= "lane" then
			table.insert(rest, b)
			continue
		end
		if at == nil then at = #rest + 1 end
		for _, id in Sources.LANES do
			if (parts :: any)[id] == b then
				-- The part of the lane that has a dot of its own (U.dot_state).
				local look = if id == "needs" then "done" elseif id == "working" then "waits" else id
				local marked = if look ~= id then (vals :: any)[look] or 0 else 0
				for i = 1, (vals :: any)[id] or 0 do table.insert(list, if i <= marked then look else id) end
			end
		end
	end
	local out = fact_range(rest, 1, #rest, title)
	local dots = dots_of(list)
	if dots ~= nil then table.insert(out, at :: number, dots) end
	return out
end
Projects.bit_nodes = bit_nodes
Projects.column = column
Projects.sort_columns = function(ctx: C.ViewCtx): { Facts.Column } return columns(ctx) end -- lib/project_sort.luau

-- A header widget's facts in pairs of like length
-- (user, 2026-11-27: "such pairings (same/similar length) are a
-- readability improvement if consistent"). A solo fact (the branch, a
-- provider's `solo`) stands on its own; the other facts pair in the
-- sheet's order, one over the other, and an odd one stands on its own. A
-- pair keeps the slot of a fact the folder lacks (a `gap`: an empty
-- line), so each fact keeps its place. Always stacked, whatever the room.
local function stacked_bits(bits: { Facts.Bit }, first: number, last: number, title: string?): any
	local groups: { any } = {}
	local i = first
	while i <= last do
		local key = "g" .. tostring(i)
		local b = bits[i]
		if not b.solo and i < last and not bits[i + 1].solo then
			if b.kind ~= "gap" or bits[i + 1].kind ~= "gap" then
				table.insert(groups, U.div("ar-hs-pair", {
					U.div("ar-hs-line", fact_range(bits, i, i, title), "top"),
					U.div("ar-hs-line", fact_range(bits, i + 1, i + 1, title), "low"),
				}, key))
			end
			i += 2
		else
			if b.kind ~= "gap" then table.insert(groups, U.div("ar-hs-line", fact_range(bits, i, i, title), key)) end
			i += 1
		end
	end
	return U.div("ar-lbits is-hs-stack", groups, "bits")
end

-- A layer's header widget does what its row does: the layer's own act, or
-- nothing (user, 2026-11-25: a row that opened the project's page "is not
-- helpful"). The project's page opens from the header's tile and name.
-- In the header, Git and Forge show no layer icon: their facts say what
-- they are (user, 2026-11-30). A layer with one fact in the header puts
-- its icon above that fact (`is-glyph-top`: Context's start), so it takes
-- the width of the fact alone. A gap's empty slot goes with it: a pair
-- with one fact (P1 with no P0) stood the fact on its low line, the icon
-- on its left (user, 2026-12-01).
local NO_HEAD_ICON: { [string]: boolean } = { git = true, forge = true }
local function header_widget(col: Facts.Column, cell: Facts.Cell, bits: { Facts.Bit }, first: number, last: number, prefix: string): any
	local act = cell.act
	local head = prefix == "preview-"
	local kids: { any } = {}
	if not (head and NO_HEAD_ICON[col.id]) then table.insert(kids, U.el("span", { class = "ar-picon" }, { U.icon(col.icon) })) end
	local only: number? = nil
	if head and #kids == 1 then
		for i = first, last do
			if bits[i].kind == "gap" then continue end
			if only ~= nil then
				only = nil
				break
			end
			only = i
		end
	end
	if only ~= nil then first, last = only, only end
	table.insert(kids, if head
		then stacked_bits(bits, first, last, if cell.tap then cell.title else nil)
		else U.div("ar-lbits", fact_range(bits, first, last, if cell.tap then cell.title else nil), "bits"))
	return U.el("span", {
		class = "ar-hwidget" .. (if only ~= nil then " is-glyph-top" else "") .. (if act ~= nil and cell.tap == nil then " is-go" else "") .. Shapes.mac(act, if cell.tap then cell.tap.kind else nil),
		key = prefix .. col.id,
		title = if cell.tap then cell.title else col.label .. ": " .. cell.title,
		actions = if act ~= nil then { click = act } else nil,
	}, kids)
end

-- Six facts share the sticky title line across all layers (a pair takes
-- about one fact's width). A disclosure opens only the remaining facts. It
-- never repeats the preview below.
local HEAD_FACTS = 6
function Projects.toggle_header_facts(ui: C.Ui, name: string)
	local open = ui.header_facts_open or {}
	ui.header_facts_open = open
	local folded = ui.folded
	if folded ~= nil and folded[name] then
		folded[name] = nil
		open[name] = true
	else
		open[name] = if open[name] then nil else true
	end
end

local function header_facts(project: Model.Project, ctx: C.ViewCtx): (any?, any?)
	local cwd, name = project.cwd, project.name
	if cwd == nil then return nil, nil end
	local open = ctx.ui.header_facts_open ~= nil and ctx.ui.header_facts_open[name] and not (ctx.ui.folded and ctx.ui.folded[name])
	local count = 0
	local cap = HEAD_FACTS
	local preview: { any } = {}
	local rest: { any }? = nil
	local cols = columns(ctx)
	local header_order = require("./layout").header_order()
	if header_order ~= nil then
		local by: { [string]: any } = {}
		local ids: { string } = {}
		for _, col in cols do
			by[col.id] = col
			table.insert(ids, col.id)
		end
		cols = {}
		for _, id in LayerViews.ordered({ layer_order = header_order }, ids) do table.insert(cols, by[id]) end
	end
	for _, col in cols do
		local cell = col.cells[cwd]
		if cell == nil then continue end
		-- Agents' counts by lane are its dots under the name (dots_node).
		-- Its gaps hold a pair's slot; a missing solo fact takes no room.
		local bits: { Facts.Bit } = {}
		local real = 0
		for _, b in cell.head or {} do
			if b.kind == "lane" then continue end
			if b.kind == "gap" then
				if not b.solo then table.insert(bits, b) end
				continue
			end
			table.insert(bits, b)
			real += 1
		end
		if real == 0 then continue end
		-- The preview's facts end at the cap's last fact, with the slots
		-- that follow it.
		local room, shown = cap - count, 0
		for i, b in bits do
			if b.kind ~= "gap" then
				if room == 0 then break end
				room -= 1
			end
			shown = i
		end
		if room == cap - count then shown = 0 end
		if shown > 0 then
			-- A thin rule between the layers' widgets (user, 2026-11-30).
			if #preview > 0 then
				table.insert(preview, U.el("span", { class = "ar-hsep", key = "sep-" .. col.id, attrs = { ["aria-hidden"] = "true" } }))
			end
			table.insert(preview, header_widget(col, cell, bits, 1, shown, "preview-"))
		end
		if open and shown < #bits then
			if rest == nil then rest = {} end
			table.insert(rest, header_widget(col, cell, bits, shown + 1, #bits, "w-"))
		end
		count += real
	end
	if count == 0 then return nil, nil end
	if count > cap then
		local more = tostring(count - cap)
		table.insert(preview, U.el("button", {
			key = "fact-count", class = "ar-pfact-count", text = if open then "Less" else "+" .. more,
			title = (if open then "Hide " else "Show ") .. more .. " more facts",
			actions = { click = "header-facts=" .. name },
		}))
	end
	return U.div("ar-pfact-preview", preview, "preview"), if rest ~= nil then U.div("ar-pfacts", rest, "widgets") else nil
end

-- What a project card draws under its header, one section per layer in the
-- layers' order (lib/layer_views.luau): a layer whose row slot holds its own
-- lines (Agents' agent lines, its new-agent line, its last-session line)
-- draws them (`lines`); any other layer with facts there draws a row,
-- whatever its cell's quiet (quiet folds lines only in cards by layer).
type Section = { col: Facts.Column, cell: Facts.Cell?, lines: boolean }
local function sections(cwd: string?, ctx: C.ViewCtx): { Section }
	local out: { Section } = {}
	for _, col in columns(ctx) do
		if col.slots == nil then continue end
		if col.own_rows and (agent_lines(col) or session_row(col) or table.find(col.slots.row, Sources.NEW_AGENT) ~= nil) then
			table.insert(out, { col = col, lines = true })
			continue
		end
		local cell = if cwd ~= nil then col.cells[cwd] else nil
		if cell == nil or (#cell.bits == 0 and cell.tap == nil and not (cell.actions and #cell.actions > 0) and not (cell.items and #cell.items > 0)) then continue end
		for _, id in col.slots.row do
			if id ~= LayerViews.LINES then
				table.insert(out, { col = col, cell = cell, lines = false })
				break
			end
		end
	end
	return out
end

-- A layer's row: the same facts as the folder's line in cards by layer,
-- with the layer's icon and name in place of the project's. A tap or ⏎ on
-- it does the cell's own act (git: the git block; a provider's tap), else
-- nothing: the project's page opens from the card's header.
local function layer_row(col: Facts.Column, cell: Facts.Cell, cwd: string, ctx: C.ViewCtx): any
	local kids: { any } = {
		U.el("span", { class = "ar-picon" }, { U.icon(col.icon) }),
		U.el("span", { class = "ar-lrow-name", text = col.label, title = if cell.tap then cell.title else col.label, key = "name" }),
	}
	for _, node in Shapes.facts(col, cell, bit_nodes, true) do table.insert(kids, node) end
	-- A value made of parts in the row is its stacked bar (Context's start:
	-- every project, the folders above, the project), on the bars card's
	-- scale and with its mark.
	if cell.vals ~= nil then
		for _, id in col.slots.row do
			for _, c in col.fact_cols do
				if c.id == id and c.stack ~= nil and type(cell.vals[id]) == "number" then
					table.insert(kids, Shapes.stacked(col, c, cell.vals, Shapes.max_of(col, id)))
				end
			end
		end
	end
	-- The folder's actions, then its items under the row (Health's failing
	-- checks).
	local acts = Shapes.actions(col, cwd, nil, cell.actions)
	if acts ~= nil then table.insert(kids, acts) end
	local cursor = ctx.ui.cursor_keys == true and ctx.ui.cursor_file == Shapes.stop_id(col.id, cwd)
	local items = Shapes.items(col, cwd, cell, ctx.ui)
	local act = cell.act
	local node = U.el("div", {
		class = "ar-prow ar-lrow" .. (if cursor then " is-cursor" else "") .. (if act == nil then " is-still" else "") .. Shapes.mac(act, if cell.tap then cell.tap.kind else nil),
		key = if #items > 0 then "row" else "lr-" .. col.id,
		title = cell.title,
		actions = if act ~= nil then { click = act } else nil,
	}, kids)
	if #items == 0 then return node end
	table.insert(items, 1, node)
	-- `is-layer`: the second section's first block draws its hairline
	-- (projects.css), as a layer's bare row does.
	return U.div("ar-lblock is-layer", items, "lr-" .. col.id)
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
			h += HEIGHT.line
			if cwd and s.cell and s.cell.items then
				local count, more = Shapes.visible_items(s.col.id, cwd, #s.cell.items, ctx.ui)
				h += (count + (if more then 1 else 0)) * HEIGHT.item
			end
		else
			for _, agent in lane_agents(s.col, box.rows) do
				h += if ctx.ui.open == agent.pane and ctx.ui.open_in_projects == true then HEIGHT.open else HEIGHT.line
			end
			if cwd ~= nil and table.find(s.col.slots.row, Sources.NEW_AGENT) ~= nil then h += HEIGHT.line end
			if session_row(s.col) then h += past_count(box.project, ctx) * HEIGHT.line end
		end
	end
	h += #resumes_of(box.project, ctx) * HEIGHT.line
	return h
end

-- A project's agent lines: a search's matches, else all; never one whose
-- close waits for its undo time (ctx.held, lib/close_undo.luau).
local function matched_rows(ctx: C.ViewCtx, project: Model.Project): { C.Agent }?
	local rows = if ctx.matched_projects ~= nil then ctx.matched_projects[project.name] else project.agents
	local held = ctx.held
	if rows == nil or held == nil then return rows end
	local out = {}
	for _, agent in rows do
		if held[agent.pane] == nil then table.insert(out, agent) end
	end
	return out
end

-- Found cards (a project with no agent yet, lib/repo_projects.luau) fold:
-- all of Other's behind its count, and a sphere's past the first
-- FOUND_SHOWN behind "N more found". A search shows them all. Layout marks
-- them `folded` before it gives columns, so the grid and the key order
-- (`order`) both leave them out.
local FOUND_SHOWN = 6
local function fold_found(ctx: C.ViewCtx, boxes: { Box })
	local q = Search.active(ctx.ui)
	local open = (ctx.ui :: any).sph_found_open or {}
	local seen: { [string]: number } = {}
	for _, box in boxes do
		local group = box.group
		if q or not box.project.repo or group == nil then continue end
		seen[group] = (seen[group] or 0) + 1
		if group == "" then
			if (ctx.ui :: any).sph_repos_grid ~= true then box.folded = true end
		elseif seen[group] > FOUND_SHOWN and not open[group] then
			box.folded = true
		end
	end
end

-- Project lines follow the lane order of the agents view. `sorted`: apply
-- the view menu's sort in cards by layer too (their Project order).
local function layout(ctx: C.ViewCtx, sorted: boolean?): ({ Box }, { number })
	local list = ctx.list
	if list == nil then
		return {}, table.create(Projects.COLUMNS, 0)
	end
	local layer_pivot = ctx.ui.pivot == "layer"
	-- By pane: a crew's lead is a copy here (Model.projects). Its members are
	-- in no lane, and come after the others of theirs.
	local rank: { [number]: number }, lanes: { [string]: number } = {}, {}
	if not layer_pivot then
		local n = 0
		for i, lane in C.LANES do
			lanes[lane] = i
			for _, agent in Model.lane(list, lane) do
				n += 1
				rank[agent.pane] = n
			end
		end
	end
	local boxes: { Box } = {}
	for i, project in Model.projects(list, ctx.now, ctx.repo_projects) do
		local matched = matched_rows(ctx, project)
		if matched == nil then continue end
		local rows = matched
		if not layer_pivot then
			rows = table.clone(matched)
			table.sort(rows, function(a: C.Agent, b: C.Agent): boolean
				local x, y = lanes[a.lane] or math.huge, lanes[b.lane] or math.huge
				if x ~= y then return x < y end
				x, y = rank[a.pane] or math.huge, rank[b.pane] or math.huge
				if x ~= y then return x < y end
				return a.pane < b.pane
			end)
		end
		table.insert(boxes, { index = i, ord = 0, project = project, rows = rows, col = 1 })
	end
	-- The view menu's sort (lib/project_sort.luau), for cards by project.
	-- Cards by layer keep the order before it under their own line orders
	-- (lib/line_order.luau), except Project order, which asks for it.
	if not layer_pivot or sorted then require("./project_sort").apply(boxes, ctx) end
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
	if grouped(ctx) then
		local reg = group_spheres_file(ctx)
		local by: { [string]: { Box } } = {}
		for _, box in boxes do
			local name = project_group(ctx, reg, box.project)
			box.group = name
			if by[name] == nil then by[name] = {} end
			table.insert(by[name], box)
		end
		boxes = {}
		local names: { string } = {}
		for _, sphere in reg.spheres do table.insert(names, sphere.name) end
		table.insert(names, "")
		for _, name in names do
			for _, box in by[name] or {} do
				table.insert(boxes, box)
			end
		end
		fold_found(ctx, boxes)
	end
	-- Layer cards only use project order, not the project cards' positions.
	if layer_pivot then return boxes, {} end
	-- Columns and ordinals restart in each sphere: its grid is its own, and
	-- projects.css orders a narrow layout by the card's ordinal.
	local heights: { number } = table.create(Projects.COLUMNS, 0)
	local previous: string? = nil
	local ord = 0
	for _, box in boxes do
		if box.folded then continue end
		if box.group ~= previous then
			previous = box.group
			ord = 0
		end
		if ord % LayerCards.BAND == 0 then
			for k = 1, Projects.COLUMNS do heights[k] = 0 end
		end
		ord += 1
		local col = 1
		for k = 2, Projects.COLUMNS do
			if heights[k] < heights[col] then
				col = k
			end
		end
		box.ord, box.col = ord, col
		heights[col] += height_of(box, ctx)
	end
	return boxes, heights
end

-- Find's closed sessions without a project share a sphere's "Other folders" card.
local function groups_of(ctx: C.ViewCtx, boxes: { Box }): { Group }
	local reg = group_spheres_file(ctx)
	local by: { [string]: Group } = {}
	local function group(name: string): Group
		if by[name] == nil then by[name] = { name = name, boxes = {} } end
		return by[name]
	end
	local folders = folder_spheres(ctx)
	for _, box in boxes do
		table.insert(group(box.group :: string).boxes, box)
	end
	for _, entry in if ctx.closed ~= nil and ctx.closed.on then ctx.closed.orphans else {} do
		local membership = if folders ~= nil then folders[entry.cwd] else nil
		local g = group(known_group(reg, if membership ~= nil then membership[1] else nil))
		if g.other == nil then g.other = {} end
		table.insert(g.other :: { C.ClosedSession }, entry)
	end
	local out: { Group } = {}
	for _, sphere in reg.spheres do
		if by[sphere.name] ~= nil then table.insert(out, by[sphere.name]) end
	end
	if by[""] ~= nil then table.insert(out, by[""]) end
	return out
end

local function group_key(name: string): string
	return "g-" .. (if name == "" then "-" else name)
end

local function box_path(box: Box, path: string): string
	local prefix = LayerCards.band_prefix(box.ord)
	if box.group ~= nil then prefix = group_key(box.group) .. ".body." .. (if prefix == "" then "cols." else prefix) end
	if prefix == "" then return path end
	local root = "main.app.body.projects.inner."
	return root .. prefix .. string.sub(path, #root + 1)
end

-- Header --------------------------------------------------------------------------

-- What the project's right-click menus (menus.luau) offer. The Run
-- submenu names this roster's runs (its home window's).
local function facts_of(box: Box, ctx: C.ViewCtx): Menus.ProjectFacts
	local needs: { string } = {}
	for _, agent in box.rows do
		if agent.lane == "needs" then
			table.insert(needs, require("./shown").need(agent))
		end
	end
	local project = box.project
	local run = if project.cwd ~= nil and project.name ~= "" then require("./run_layer").menu_in(ctx, project.cwd, project.name) else nil
	return { name = project.name, label = C.project_label(ctx.settings, project.name), cwd = project.cwd, needs = needs, key = tostring(box.index), run = run }
end

-- Agents' dots under the project's name: one per agent of the lanes it
-- shows (`lanes`: Needs you, Working, Idle in its header; a parked agent
-- goes with Idle). They take no tap: the header's fold does.
local function dots_node(agents: { C.Agent }, lanes: { [string]: boolean }): any?
	local list: { string } = {}
	for _, agent in agents do
		local state = if agent.state == "parked" then "parked" elseif agent.lane == "needs" or agent.lane == "working" then agent.lane else "idle"
		local shown = if state == "parked" then "idle" else state
		if lanes[shown] then table.insert(list, if state == "parked" then state else U.dot_state(state, agent)) end
	end
	return dots_of(list)
end

-- The host of a project whose agents all run on one other host, by name.
local function host_of(project: Model.Project): string?
	local name: string? = nil
	for _, agent in project.agents do
		local host = if agent.remote ~= nil then agent.remote.host else nil
		if host == nil or (name ~= nil and name ~= host) then return nil end
		name = host
	end
	return name
end

-- The header folds the card to itself and unfolds it again: a tap anywhere
-- on it but its buttons (the plus keeps its own act). It
-- carries the card's right-click menu too (`menu`), so a right-click on it
-- never meets the fold alone. `new_here`: the plus's act, nil while Agents
-- does not place it in the header. `dots`: the lanes whose agents go
-- under the name as dots (agent_dots), inside the header's height
-- (`ar-pnamecol`); nil for none.
local function header(box: Box, ctx: C.ViewCtx, menu: { any }?, new_here: string?, widgets: any?, dots: { [string]: boolean }?): any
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
	-- No settings button (user, 2026-11-22: "users can just tap the project
	-- name"): the mark and the name open the page.
	local dot_row = if dots ~= nil then dots_node(box.rows, dots) else nil
	table.insert(children, if dot_row ~= nil then U.div("ar-pnamecol", { name_node, dot_row }, "namecol") else name_node)
	local host = host_of(project)
	if host ~= nil then
		local node = U.text("ar-phost", host, "host")
		node.p.title = "Its agents run on " .. host
		table.insert(children, node)
	end
	-- The widgets stand right-aligned (projects.css), then the plus at the
	-- right end, under its tap field (`ar-pnew`).
	if widgets ~= nil then table.insert(children, widgets) end
	if new_here ~= nil then
		table.insert(children, U.ibutton("plus", "plus", "New agent in " .. label, new_here, "is-plus"))
	end
	local node = U.el("div", {
		class = "ar-phead",
		key = "head",
		title = if fold then "Expand the card" else "Collapse the card",
		attrs = { ["aria-expanded"] = if fold then "false" else "true" },
		actions = { click = "fold=p:" .. project.name, menu = menu },
	}, children)
	return if ctx.ui.search_open then U.keep_tap(node, "fold=p:" .. project.name) else node
end

-- Lines ---------------------------------------------------------------------------

-- The progress wording is the card's (Model.progress_text).
local function progress_text(agent: C.Agent): string
	local progress = agent.progress
	if progress ~= nil and progress.unavailable then
		return "Progress unavailable"
	end
	return (if progress ~= nil then Model.progress_text(progress) else nil)
		or (if U.work(agent) == "waits" then "Waiting" else "Working")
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
		return U.text("ar-pstate", progress_text(agent))
	elseif agent.state == "parked" then
		return U.text("ar-pstate", "Parked " .. age_of(agent, now))
	end
	return U.text("ar-pstate", age_of(agent, now))
end

-- `d`: the line's signed distance from the open card when its project card
-- holds the open card (the carousel, lib/carousel.luau), else nil.
-- `host`: the header names the one host of every agent, so the line does not.
local function row(agent: C.Agent, ctx: C.ViewCtx, d: number?, host: string?): any
	local class = "ar-prow"
	-- The cursor line shows only once a key moved it (lib/cursor_mark.luau).
	if ctx.ui.cursor_keys == true and ctx.ui.cursor.projects == agent.pane then
		class ..= " is-cursor"
	end
	class ..= Carousel.classes(ctx.carousel, "a" .. tostring(agent.pane), d)
	if ctx.started ~= nil and ctx.started[agent.pane] then
		class ..= " is-started"
	end
	-- The spinner of a working agent, the ring of a parked one, the needs
	-- colour for one that needs you (its title semibold, projects.css), a
	-- plain dot for the rest (0.219.0; the needs lamp was a plain dot).
	local needs = agent.lane == "needs" and agent.state ~= "parked"
	if needs then
		class ..= " is-needs"
	end
	local lamp = if agent.state ~= "parked" and U.work(agent) == "waits" then U.star("waits") elseif agent.lane == "working" or agent.state == "parked" then U.lamp(agent.state) elseif needs then U.lamp("needs") else U.lamp("idle")
	local trail = { state_node(agent, ctx.now, ctx.settings.palette) }
	local policy = Marks.policy(agent)
	if policy ~= nil then table.insert(trail, 1, policy) end
	if agent.remote ~= nil and host == nil then table.insert(trail, 1, U.text("ar-phost", agent.remote.host, "host")) end
	-- A copy from this line's menu: a check pops on it (C11).
	local copied = Card.copied(ctx, "a" .. tostring(agent.pane))
	if copied ~= nil then
		table.insert(trail, copied)
	end
	local node = Card.head_row({
		key = "a" .. tostring(agent.pane),
		class = class,
		actions = { click = "card=" .. tostring(agent.pane), menu = Menus.agent(agent, "projects", ctx.now, ctx.model_roles, ctx.model_cycle, Menus.place(ctx.ui, "line"), ctx.omp_keys, require("./run_layer").agent_menu(ctx, agent), ctx.list) },
	}, U.text("ar-ptitle", agent.title), agent.window, { lamp }, trail, "button")
	return if ctx.ui.search_open then U.keep_tap(node, "card=" .. agent.pane) else node
end

-- A resumed session waits here until its agent is listed.
local function pending_line(title: string, key: string): any
	return U.div("ar-pres", {
		U.wait_spinner("Resuming " .. title),
		U.text("ar-ptitle", title),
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
	if ctx.ui.cursor_keys == true and ctx.ui.cursor_file == session.file then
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

-- Agents' `New agent` line, after the agent lines: opens the new-agent form
-- in the project's primary folder. Its tap field raises the phone keyboard,
-- as the header plus's does.
local function new_line(act: string, label: string): any
	return U.keep_tap(U.el("button", {
		key = "new",
		class = "ar-prow ar-pnewline",
		title = "New agent in " .. label,
		actions = { click = act },
	}, {
		U.el("span", { class = "ar-picon" }, { U.icon("plus") }),
		U.text("ar-ptitle", "New agent"),
	}), act)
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

-- A project card: the band of a card header over its lines. Its class
-- names its colour (`is-c<n>`, for the mark's tile); a folded card is its
-- header alone (`is-folded`).
local function box_node_drawn(box: Box, ctx: C.ViewCtx): any
	local project = box.project
	local Slow = require("./slow_render")
	local t0 = Slow.clock()
	local class = "ar-pbox" .. LayerCards.order_class(box.ord)
	if project.name == "" then
		class ..= " is-unknown"
	else
		class ..= " is-c" .. tostring(U.tile_color(project.name, ctx.settings, project.color))
	end
	local facts = facts_of(box, ctx)
	local menu = Menus.project(facts, Menus.place(ctx.ui, "header"))
	local t1 = Slow.clock()
	Slow.tally("card facts+menu", t1 - t0)
	local primary = Page.primary(ctx, project)
	local new_here = if primary ~= nil then "new-here=" .. primary else nil
	local new_head, new_row = new_agent_slots(ctx)
	local summary, details = header_facts(project, ctx)
	local t2 = Slow.clock()
	Slow.tally("card header facts", t2 - t1)
	local children: { any } = { header(box, ctx, menu, if new_head then new_here else nil, summary, agent_dots(ctx)) }
	Slow.tally("card header", Slow.clock() - t2)
	if details ~= nil then table.insert(children, details) end
	if ctx.copied ~= nil and ctx.copied["p" .. tostring(box.index)] ~= nil then
		table.insert(children, U.copied_mark(ctx.copied["p" .. tostring(box.index)]))
	end
	-- Resumed sessions stay below the header. The persistent plus editor
	-- follows them, with no layout height.
	if not folded(project, ctx) then
		for n, resume in resumes_of(project, ctx) do
			table.insert(children, pending_line(resume.title, "r" .. tostring(n)))
		end
	end
	if new_here ~= nil and new_head then
		table.insert(children, U.action_field("ar-pnew is-closed", new_here))
	end
	if folded(project, ctx) then
		return U.el("div", { class = class .. " is-folded", key = "p" .. tostring(box.index) }, project_parts(children, menu))
	end
	-- The carousel: the lines of the project card that holds the open card
	-- shrink and fade by their distance from it (agent lines, then the last
	-- line after them), and a step between its agent lines rolls them.
	local shown = lane_agents(column(ctx, "agents"), box.rows)
	local at: number? = nil
	if ctx.ui.open_in_projects == true then
		for i, agent in shown do
			if agent.pane == ctx.ui.open then
				at = i
			end
		end
	end
	-- Each layer's lines or row, in the layers' order (sections).
	local cwd = project.cwd
	local after_agents = false
	local before = #children
	for _, s in sections(cwd, ctx) do
		if s.lines then
			if #shown > 0 then
				for i, agent in shown do
					local d = if at ~= nil then i - at else nil
					if ctx.ui.open == agent.pane and ctx.ui.open_in_projects == true then
						table.insert(children, Card.render(ctx, agent, d))
					else
						table.insert(children, row(agent, ctx, d, host_of(box.project)))
					end
				end
				after_agents = true
			end
			if new_row and new_here ~= nil then
				table.insert(children, new_line(new_here, C.project_label(ctx.settings, project.name)))
			end
			-- The last line's distance: past the card's last agent line.
			local sessions = past_of(project, ctx)
			if session_row(s.col) and #sessions > 0 and cwd ~= nil then
				local button = if #sessions > 1 then older_button(cwd, #sessions - 1) else nil
				table.insert(children, session_line(sessions[1], ctx, button, facts, if at ~= nil and after_agents then #shown - at + 1 else nil))
			end
		elseif s.cell ~= nil and cwd ~= nil then
			table.insert(children, layer_row(s.col, s.cell, cwd, ctx))
		end
	end
	-- A card with nothing under its header (Agents' dots alone, its default)
	-- closes under it as a folded one does (`is-bare`, projects.css).
	local bare = #children == before and details == nil and #resumes_of(project, ctx) == 0
	-- A right-click on the card outside a line (a line has its own menu) and
	-- outside its text fields, which keep their own (U.menu_around_fields).
	return U.el("div", { class = class .. (if bare then " is-bare" else ""), key = "p" .. tostring(box.index) }, project_parts(children, menu))
end

-- A card, timed for the slow-render line (lib/slow_render.luau).
local function box_node(box: Box, ctx: C.ViewCtx): any
	local Slow = require("./slow_render")
	local t0 = Slow.clock()
	local node = box_node_drawn(box, ctx)
	Slow.item(box.project.name, Slow.clock() - t0)
	return node
end

-- Find's closed sessions in folders with no project card (0.134.0): one card,
-- a line per session (its title, folder and age) that resumes it, as a
-- project card's last line does. At most SHOWN lines; the rest are a count.
local SHOWN = 50
local function other_card(entries: { C.ClosedSession }, ctx: C.ViewCtx): any
	local lines: { any } = {
		U.div("ar-phead is-static", {
			U.el("span", { class = "ar-ptile" }, { U.icon("history") }),
			U.text("ar-pname", "Other folders", "name"),
			U.text("ar-pstate", tostring(#entries), "n"),
		}, "head"),
	}
	for i, entry in entries do
		if i > SHOWN then
			table.insert(lines, U.text("ar-prow ar-other-more", string.format("%d more · add more text to Find", #entries - SHOWN), "more"))
			break
		end
		table.insert(lines, U.el("button", { key = "o" .. tostring(i), class = "ar-prow ar-ppast ar-pother", title = "Resume this session in " .. entry.cwd, actions = { click = "resume=" .. entry.file } }, {
			U.el("span", { class = "ar-picon" }, { U.icon("history") }),
			U.text("ar-ptitle", entry.title, "title"),
			U.text("ar-pfolder", string.match(entry.cwd, "([^/]+)/*$") or "", "folder"),
			U.text("ar-pstate", Model.age(math.max(ctx.now - entry.at, 0)), "age"),
		}))
	end
	return U.div("ar-pbox is-other", lines, "other")
end

-- The view ---------------------------------------------------------------------------

-- The plan 3.8 states: no model yet, and no agent and no session project at all.
local function empty_state(ctx: C.ViewCtx): any
	local list = ctx.list
	if list == nil then
		return U.div("ar-pempty", { U.text("ar-pempty-t", "Loading agents…", "title") }, "empty") -- c11-ok: C5 first load, before the pane has any content.
	end
	-- Agents that run outside the shown spheres are hidden, not absent.
	local hidden = if ctx.focus_counts ~= nil then ctx.focus_counts.hidden else 0
	return U.div("ar-pempty", {
		U.text("ar-pempty-t", if hidden > 0 then "No projects in the shown spheres" else "No agents run", "title"),
		if hidden > 0 then U.text("ar-pempty-t", require("./v_top").hidden_note(hidden), "hidden") else nil,
	}, "empty")
end

local function project_grid(boxes: { Box }, ctx: C.ViewCtx, other: any?, other_col: number?): { any }
	return LayerCards.grid(#boxes, Projects.COLUMNS, function(stacks, first, last)
		for i = first, last do
			local box = boxes[i]
			table.insert(stacks[box.col], box_node(box, ctx))
		end
		if other ~= nil and last == #boxes then table.insert(stacks[other_col :: number], other) end
	end, boxes[1] ~= nil and boxes[1].group ~= nil)
end

-- Normal cards and Edit spheres share the grid header.
local function project_head(ctx: C.ViewCtx, spheres: any?): any
	local head = require("./project_sort").grid_head(ctx) or U.div("ar-grid-sort", {}, "grid-sort")
	table.insert(head.c, 1, require("./spheres_roster").toggle(ctx, spheres))
	return head
end

local function add_parked_move(children: { any })
	local repair = require("./v_move").parked_card("Simul")
	if not repair then return end
	if #children == 1 and children[1].p.key == "empty" then children[1] = repair else table.insert(children, 1, repair) end
end

local function project_view(ctx: C.ViewCtx, class: string, children: { any }): any
	add_parked_move(children)
	if ctx.list ~= nil or (ctx.ui :: any).spheres_status ~= nil then table.insert(children, 1, project_head(ctx)) end
	return U.keep_scroll(class, children, "projects", ctx.ui.search_open == true)
end

-- The view (key `projects`, in every state); roster.luau puts it in
-- `main.app.body`.
local function grouped_render(ctx: C.ViewCtx, groups: { Group }): any
	local children: { any } = {}
	local q = Search.active(ctx.ui)
	for _, group in groups do
		local shown, found, hidden = {}, 0, 0
		for _, box in group.boxes do
			if box.project.repo then found += 1 end
			if box.folded then hidden += 1 else table.insert(shown, box) end
		end
		local body = if #shown > 0 then project_grid(shown, ctx, nil, nil) else {}
		if group.name == "" and found > 0 and not q then
			local expanded = (ctx.ui :: any).sph_repos_grid == true
			local label = U.plural(found, "repository", "repositories")
			table.insert(body, U.el("button", {
				key = "repos-toggle", class = "sph-repos", actions = { click = "sph:repos-grid" },
				title = (if expanded then "Fold " else "Show ") .. label,
				attrs = { ["aria-expanded"] = tostring(expanded) },
			}, { U.icon("branch"), U.text("", label, "t"), U.icon(if expanded then "chev" else "chev-r") }))
		elseif group.name ~= "" and found > FOUND_SHOWN and not q then
			local expanded = hidden == 0
			local label = if expanded then "Fewer found" else hidden .. " more found"
			table.insert(body, U.el("button", {
				key = "found-toggle", class = "sph-repos", actions = { click = "sph:found-grid=" .. group.name },
				title = (if expanded then "Fold the cards found in " else "Show every card found in ") .. group.name,
				attrs = { ["aria-expanded"] = tostring(expanded) },
			}, { U.icon("search"), U.text("", label, "t"), U.icon(if expanded then "chev" else "chev-r") }))
		end
		if group.other ~= nil then table.insert(body, other_card(group.other, ctx)) end
		local logo = if ctx.sphere_logos ~= nil then ctx.sphere_logos[group.name] else nil
		local title = U.text("ar-pgname", if group.name == "" then "Other" else group.name, "name")
		table.insert(children, U.div("ar-pgroup", {
			U.div("ar-pghead" .. (if group.name == "" then " is-none" else ""), {
				if logo ~= nil then U.div("ar-pgtitle", { U.logo(logo), title }, "title") else title,
				U.text("ar-pgcount", U.plural(#group.boxes, "project", "projects"), "count"),
			}, "head"),
			U.div("ar-pgbody", body, "body"),
		}, group_key(group.name)))
	end
	return project_view(ctx, "ar-projects is-grouped", children)
end

-- Each card represents a project or a layer (lib/v_layer_cards.luau).
-- The view saves that choice as `ui.pivot`.
function Projects.pivot(ctx: C.ViewCtx): string
	return if ctx.ui.pivot == "layer" then "layer" else "project"
end

-- Only the roster supplies a revision for its project projection.
local VIEW_FIELDS = { "layers", "layers_off", "layer_order", "layer_views", "vm_lines", "vm_sort", "vm_sort_rev", "run_open", "close_held" }
type LayerMemo = {
	now: number,
	gen: string,
	rev: number,
	window: string,
	spheres_file: string?,
	projection_rev: number?,
	probes_rev: number?,
	filtered_history: boolean?,
	full_layers: boolean?,
	past_rev: number,
	archive_rev: number,
	view: { [string]: any },
	pins: any?,
	budget: number?,
	layers_rev: number,
	runs_rev: number,
	expansion_rev: number,
	grouped: boolean,
	fit: string,
	band: number,
	recent_s: number,
	order: { LayerCards.Entry },
}
local layer_memo: { [C.Ui]: LayerMemo } = setmetatable({}, { __mode = "k" }) :: any
local NO_LAYER_STOPS = table.freeze({} :: { LayerCards.Entry })
local runs_rev = 0

function Projects.runs_changed()
	runs_rev += 1
end

local function copy_choice(value: any): any
	if type(value) ~= "table" then return value end
	local out = {}
	for k, v in value do out[k] = copy_choice(v) end
	return out
end

-- Cards by layer: the Mac's column count and the pane's size for their
-- placement (LayerCards.Fit). The count follows the Mac's size, as the pane
-- classes do (Contracts.desk, pane_class): three, or two in a pane of 1100
-- px or less, where layers.css keeps them as columns. A phone in landscape
-- that holds the pane while the Mac has three gets two of its own; a phone
-- held upright (640 px or less) dissolves the columns into one.
-- Cells: 8.1 px on the Mac (Contracts PANE_STEPS), about 8.7 px on an
-- iPhone (a landscape pane of 85 columns is about 737 px). 20 px of the
-- scroller's padding and 10 px between columns.
local MAC_CELL, PHONE_CELL = 8.1, 8.7
local function layer_fit(ctx: C.ViewCtx): (number, LayerCards.Fit)
	local desk = C.desk(ctx.ui)
	local wide = string.find(C.pane_class(desk), "pw-1100", 1, true) == nil
	local columns = if wide then Projects.COLUMNS else LayerCards.NARROW_COLUMNS
	local width = if desk ~= nil then (desk * MAC_CELL - 20 - 10 * (columns - 1)) / columns else nil
	local cols = ctx.ui.settings_cols
	local phone = if wide and cols ~= nil and ReturnKey.key_touch(ctx.ui) and not C.narrow(cols)
		then (cols * PHONE_CELL - 30) / LayerCards.NARROW_COLUMNS else nil
	return columns, { width = width, phone = phone }
end

local function fit_key(columns: number, fit: LayerCards.Fit): string
	return string.format("%d/%s/%s", columns, tostring(fit.width), tostring(fit.phone))
end

local function remember_order(ctx: C.ViewCtx, list: C.List, order: { LayerCards.Entry })
	if ctx.projects_projection_rev == nil then return end
	local view = {}
	for _, key in VIEW_FIELDS do view[key] = copy_choice((ctx.ui :: any)[key]) end
	layer_memo[ctx.ui_root or ctx.ui] = {
		now = ctx.now, gen = list.gen, rev = list.rev, window = list.window, spheres_file = list.focus_spheres_file,
		projection_rev = ctx.projects_projection_rev, probes_rev = ctx.projects_probes_rev,
		filtered_history = ctx.projects_filtered_history, past_rev = Past.rev(), archive_rev = Archive.revision(),
		full_layers = ctx.projects_full_layers,
		view = view, pins = copy_choice(ctx.settings.pins), budget = C.budget(ctx.settings),
		layers_rev = Layers.rev(), runs_rev = runs_rev, expansion_rev = Shapes.expansion_rev(ctx.ui),
		grouped = Projects.GROUP_BY_SPHERE, fit = fit_key(layer_fit(ctx)), band = LayerCards.BAND, recent_s = Layers.RECENT_S,
		order = order,
	}
end

local function same_order_inputs(ctx: C.ViewCtx, list: C.List, memo: LayerMemo): boolean
	if memo.now ~= ctx.now or memo.gen ~= list.gen or memo.rev ~= list.rev or memo.window ~= list.window
		or memo.spheres_file ~= list.focus_spheres_file or memo.projection_rev ~= ctx.projects_projection_rev
		or memo.probes_rev ~= ctx.projects_probes_rev or memo.filtered_history ~= ctx.projects_filtered_history
		or memo.full_layers ~= ctx.projects_full_layers
		or memo.past_rev ~= Past.rev() or memo.archive_rev ~= Archive.revision()
		or memo.layers_rev ~= Layers.rev() or memo.runs_rev ~= runs_rev or memo.expansion_rev ~= Shapes.expansion_rev(ctx.ui)
		or memo.grouped ~= Projects.GROUP_BY_SPHERE or memo.fit ~= fit_key(layer_fit(ctx)) or memo.band ~= LayerCards.BAND
		or memo.recent_s ~= Layers.RECENT_S or memo.budget ~= C.budget(ctx.settings)
		or not Kv.equal(memo.pins, ctx.settings.pins) then return false end
	for _, key in VIEW_FIELDS do
		if not Kv.equal(memo.view[key], (ctx.ui :: any)[key]) then return false end
	end
	return true
end

-- Cards by layer use the same projects, search, pins and spheres as cards by project.
local function layer_render(ctx: C.ViewCtx, drawn: boolean): (any, { LayerCards.Entry })
	local list = ctx.list
	if list == nil then
		if drawn then LayerCards.clear(ctx.ui_root or ctx.ui) end
		return project_view(ctx, "ar-projects", { empty_state(ctx) }), NO_LAYER_STOPS
	end
	local rows: { LayerCards.Row } = {}
	local shown: { [string]: boolean } = {}
	-- Each folder's sphere while the view groups by sphere (the layer cards
	-- group their lines by it).
	local reg = if grouped(ctx) then group_spheres_file(ctx) else nil
	-- Rank the project, not its folder: two project cards can share a folder.
	local cols = columns(ctx)
	local sorted: { [string]: number }? = nil
	local picks = ctx.ui.vm_lines
	if picks ~= nil then
		for _, col in cols do
			local pick = picks[col.id]
			if pick ~= nil and pick.key == "project" then
				local at: { [string]: number } = {}
				for i, box in layout(ctx, true) do at[box.project.name] = i end
				sorted = at
				break
			end
		end
	end
	local boxes = layout(ctx)
	for _, box in boxes do
		local cwd = box.project.cwd
		if cwd ~= nil and box.project.name ~= "" and not shown[cwd] then
			shown[cwd] = true
			local group = if reg ~= nil then project_group(ctx, reg, box.project) else nil
			table.insert(rows, { cwd = cwd, name = box.project.name, page = "page-open=" .. box.project.name, group = group, sorted = if sorted ~= nil then sorted[box.project.name] else nil })
		end
	end
	local columns, fit = layer_fit(ctx)
	local children, order = LayerCards.render(ctx, cols, rows, columns, bit_nodes, drawn, fit)
	remember_order(ctx, list, order)
	if not drawn then return nil, order end
	if children == nil then
		local text = if #cols == 0 then "No layer is on" elseif #boxes == 0 and Search.active(ctx.ui) then "No matching projects" else "No layer has facts about these projects"
		children = { U.div("ar-pempty", { U.text("ar-pempty-t", text, "title") }, "empty") }
	end
	add_parked_move(children)
	if (ctx.ui :: any).spheres_status ~= nil then table.insert(children, 1, project_head(ctx)) end
	local class = "ar-projects is-layers" .. (if columns == LayerCards.NARROW_COLUMNS then " is-l2" else "")
	return U.keep_scroll(class, children, "projects", ctx.ui.search_open == true), order
end

function Projects.render(ctx: C.ViewCtx): any
	(ctx :: FactCtx).project_columns = nil
	local edit = SphereView.mode.get(ctx.ui)
	if edit or Projects.pivot(ctx) ~= "layer" then
		LayerCards.clear(ctx.ui_root or ctx.ui)
	end
	if edit then
		local function sort(boxes: { any })
			require("./project_sort").apply(boxes, ctx)
		end
		return SphereView.board(edit, ctx, project_head(ctx, edit), sort)
	end
	if Projects.pivot(ctx) == "layer" then
		local body = layer_render(ctx, true)
		return body
	end
	local list = ctx.list
	local Slow = require("./slow_render")
	Slow.mark("projects start")
	local boxes, heights = layout(ctx)
	Slow.mark("projects layout")
	if grouped(ctx) and list ~= nil then
		local groups = groups_of(ctx, boxes)
		Slow.mark("projects groups")
		if #groups > 0 then return grouped_render(ctx, groups) end
	end
	local other = if ctx.closed ~= nil and ctx.closed.on and #ctx.closed.orphans > 0 then ctx.closed.orphans else nil
	if list == nil or (#boxes == 0 and not Search.active(ctx.ui)) then
		return project_view(ctx, "ar-projects", { empty_state(ctx) })
	end
	if #boxes == 0 and other == nil then
		return project_view(ctx, "ar-projects", { U.div("ar-pempty", { U.text("ar-pempty-t", "No matching projects", "title") }, "empty") })
	end
	local col = 1
	if other ~= nil then
		for k = 2, Projects.COLUMNS do
			if heights[k] < heights[col] then col = k end
		end
	end
	local children = project_grid(boxes, ctx, if other ~= nil then other_card(other, ctx) else nil, col)
	return project_view(ctx, "ar-projects", children)
end

-- A page or the Agents view replaced the project body without rendering it.
function Projects.hide_layer(ui: C.Ui)
	LayerCards.clear(ui)
end

export type Entry = LayerCards.Entry

-- The lines in reading order. Cards by project: each card's sections in
-- the layers' order (its agents, its layers' rows, its last closed
-- session); a folded card has none. Cards by layer: each card's lines as
-- the roster last drew them, unless an input changed in the meantime.
function Projects.order(ctx: C.ViewCtx): { Entry }
	if Projects.pivot(ctx) == "layer" then
		local list = ctx.list
		if list == nil then return NO_LAYER_STOPS end
		local memo = if ctx.projects_projection_rev ~= nil then layer_memo[ctx.ui_root or ctx.ui] else nil
		if memo ~= nil and same_order_inputs(ctx, list, memo) then return memo.order end
		(ctx :: FactCtx).project_columns = nil
		-- A missed cache still serves the key now. Do not publish the
		-- computed paths as targets for taps from the previous body.
		local _, order = layer_render(ctx, false)
		return order
	end
	local out: { Entry } = {}
	local boxes = layout(ctx)
	for _, box in boxes do
		if box.folded then continue end
		if folded(box.project, ctx) then
			continue
		end
		local cwd = box.project.cwd
		for _, s in sections(cwd, ctx) do
			if s.lines then
				for _, agent in lane_agents(s.col, box.rows) do
					table.insert(out, { pane = agent.pane, path = box_path(box, C.path_project_agent(box.col, box.index, agent.pane)), box = box.index })
				end
				local last = if session_row(s.col) then past_of(box.project, ctx)[1] else nil
				if last ~= nil then
					table.insert(out, { file = last.file, path = box_path(box, C.path_past(box.col, box.index)), box = box.index })
				end
			elseif s.cell ~= nil and cwd ~= nil then
				table.insert(out, {
					file = Shapes.stop_id(s.col.id, cwd),
					path = box_path(box, string.format("main.app.body.projects.inner.c%d.p%d.lr-%s", box.col, box.index, s.col.id)),
					box = box.index,
					act = s.cell.act,
				})
			end
		end
	end
	return out
end

-- A layer row can outlive the facts that drew it. Check the current cell
-- before acting, without laying out cards or replacing the drawn stops.
function Projects.layer_action(ctx: C.ViewCtx, stop: string): string?
	local list = ctx.list
	if list == nil or ctx.ui.view ~= "projects" or SphereView.mode.get(ctx.ui) ~= nil then return nil end
	local layer, cwd = string.match(stop, "^layer:([^:]+):(.+)$")
	if layer == nil or cwd == nil then return nil end
	local col = column(ctx, layer)
	local cell = if col ~= nil then col.cells[cwd] else nil
	if cell == nil or cell.act == nil or (cell.quiet and not Shapes.is_open(ctx.ui, "quiet:" .. layer)) then return nil end
	for _, project in Model.projects(list, ctx.now, ctx.repo_projects) do
		if project.cwd == cwd and project.name ~= "" and matched_rows(ctx, project) ~= nil then return cell.act end
	end
	return nil
end

-- Focus can arrive after the card moved or disappeared. Only accept a
-- folder that a visible card's new-agent button (the header's plus or the
-- `New agent` line) still offers.
function Projects.has_plus(ctx: C.ViewCtx, cwd: string): boolean
	if ctx.ui.view ~= "projects" or ctx.ui.page ~= nil or ctx.ui.sheet ~= nil
		or Projects.pivot(ctx) ~= "project" or ctx.list == nil then return false end
	local head, row = new_agent_slots(ctx)
	if not head and not row then return false end
	for _, project in Model.projects(ctx.list, ctx.now, ctx.repo_projects) do
		if matched_rows(ctx, project) ~= nil and Page.primary(ctx, project) == cwd then return true end
	end
	return false
end

return Projects
