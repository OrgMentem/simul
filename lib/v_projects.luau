--!strict
-- View 2, "projects" (wave 2, Projects view slice; CSS in projects.css). It
-- answers: which projects have agents now, which needs the user first, how many
-- agents work, wait, idle or need care in each, what each working agent does,
-- and which projects have no working agent.
--
-- Node keys: `projects` > `needs` > `a<pane>` (the needs-you strip:
-- Card.render(ctx, agent, "compact") in queue order) and `projects` > `p<i>` >
-- `a<pane>` (one box per Model.projects entry; Contracts.path_project_agent).
-- A box header (`head`, act `unfold=<i>`) shows the state counts and the
-- earliest cache deadline; its rows show the lamp or dot, the title and the
-- state or progress (act `card=<pane>`); care notes (older omp, parked,
-- exited); `+ new` opens the new-agent sheet with the project's directory.
-- The unknown project comes last and has `+ new` disabled.
--
-- The box is the header, then the nodes of its sections, then the foot. Every
-- node after the header carries the class `ar-pb`: on the phone CSS folds a
-- box to its header by hiding them, unless `ui.unfolded[<i>]` adds `is-open`.
-- A section is a function that returns nodes; the rows must stay direct
-- children of the box, because their node path is fixed. Later sections (git,
-- Rumen findings, Forge Queue pull requests) join by adding a function to
-- SECTIONS; this view reads none of those sources.

local C = require("./contracts")
local Card = require("./v_card")
local Model = require("./model")
local Keys = require("./keys")
local U = require("./ui")

local Projects = {}

local UNKNOWN = "unknown project"

local LANES: { C.Lane } = { "needs", "working", "idle", "fleet" }

type Box = { index: number, project: Model.Project, rows: { C.Agent } }
type Layout = { strip: { C.Agent }, boxes: { Box } }

-- The strip and the boxes with their rows, in reading order. Rows follow the
-- lane order of the agents view (needs in queue order, working, idle, fleet),
-- so one project's agents read the same in both views.
local function layout(ctx: C.ViewCtx): Layout
	local list = ctx.list
	if list == nil then
		return { strip = {}, boxes = {} }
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
		local rows = table.clone(project.agents)
		table.sort(rows, function(a: C.Agent, b: C.Agent): boolean
			return (rank[a] or math.huge) < (rank[b] or math.huge)
		end)
		table.insert(boxes, { index = i, project = project, rows = rows })
	end
	return { strip = Model.lane(list, "needs"), boxes = boxes }
end

-- Header --------------------------------------------------------------------------

-- A count chip. A zero is muted; the warning colour is for needs you alone,
-- and only above 0.
local function count_chip(key: string, n: number, label: string, warn: boolean): any
	local class = "ar-chip ar-pc"
	if n == 0 then
		class ..= " is-zero"
	elseif warn then
		class ..= " is-warn"
	end
	return U.el("span", { class = class, key = key, text = string.format("%d %s", n, label) })
end

-- "cold in 4m" from the earliest deadline, "cold" once it has passed. Under a
-- minute reads "1m", never "now": the cache is still warm.
local function deadline_label(deadline: number, now: number): string
	local left = deadline - now
	if left <= 0 then
		return "cold"
	end
	return "cold in " .. Model.age(math.max(left, 60))
end

-- Whether the phone shows the box's body (the Mac always does).
local function is_open(box: Box, ctx: C.ViewCtx): boolean
	local unfolded = ctx.ui.unfolded
	return unfolded ~= nil and unfolded[tostring(box.index)] == true
end

local function header(box: Box, ctx: C.ViewCtx): any
	local project = box.project
	local children = {
		U.dot(project.color),
		U.text("ar-pname", if project.name == "" then UNKNOWN else project.name, "name"),
	}
	if project.deadline ~= nil then
		table.insert(children, U.text("ar-pdl", deadline_label(project.deadline, ctx.now), "deadline"))
	end
	table.insert(children, U.text("ar-pfold", if is_open(box, ctx) then "▾" else "▸", "fold"))
	table.insert(
		children,
		U.div("ar-pcounts", {
			count_chip("c-needs", project.needs, "needs you", true),
			count_chip("c-working", project.working, "working", false),
			count_chip("c-idle", project.idle, "idle", false),
			count_chip("c-care", project.care, "care", false),
		}, "counts")
	)
	return U.el("button", {
		key = "head",
		class = "ar-phead",
		actions = { click = "unfold=" .. tostring(box.index) },
	}, children)
end

-- Rows ----------------------------------------------------------------------------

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

-- What the row says about the agent: why it needs the user (or whom it waits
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

local function row(agent: C.Agent, project: Model.Project, ctx: C.ViewCtx): any
	local class = "ar-prow ar-pb"
	-- A needs-you agent's cursor is on its strip card, not on this row.
	if agent.lane ~= "needs" and ctx.ui.cursor.projects == agent.pane then
		class ..= " is-cursor"
	end
	local marker = if agent.lane == "working" or agent.lane == "fleet" then U.lamp(agent.state) else U.dot(project.color)
	return U.el("button", {
		key = "a" .. tostring(agent.pane),
		class = class,
		actions = { click = "card=" .. tostring(agent.pane) },
	}, {
		marker,
		U.text("ar-ptitle", agent.title),
		state_node(agent, ctx.now),
	})
end

-- Sections -------------------------------------------------------------------------

type Section = (ctx: C.ViewCtx, box: Box) -> { any }

-- One row per agent, then a note when nobody in the project works.
local function agents_section(ctx: C.ViewCtx, box: Box): { any }
	local out: { any } = {}
	for _, agent in box.rows do
		table.insert(out, row(agent, box.project, ctx))
	end
	if box.project.working == 0 then
		table.insert(out, U.text("ar-pnote ar-pb", "no working agent", "none"))
	end
	return out
end

-- The fleet-care notes: agents on an older omp, parked, exited. These are the
-- agents the header's care chip counts.
local function care_section(ctx: C.ViewCtx, box: Box): { any }
	local project = box.project
	local exited = 0
	for _, agent in box.rows do
		if agent.state == "exited" then
			exited += 1
		end
	end
	local notes: { any } = {}
	if project.outdated > 0 then
		table.insert(notes, U.text("ar-pcare-n", string.format("%d on an older omp", project.outdated), "outdated"))
	end
	if project.parked > 0 then
		table.insert(notes, U.text("ar-pcare-n", string.format("%d parked", project.parked), "parked"))
	end
	if exited > 0 then
		table.insert(notes, U.text("ar-pcare-n", string.format("%d exited", exited), "exited"))
	end
	if #notes == 0 then
		return {}
	end
	return { U.div("ar-pcare ar-pb", notes, "care") }
end

local SECTIONS: { Section } = { agents_section, care_section }

-- `+ new` starts an agent in the project's directory; the unknown project has
-- none, so the button stays and does nothing. The phone hides the button and
-- shows `start agents on the Mac` instead (CSS).
local function foot(box: Box): any
	local cwd = box.project.cwd
	local button = if cwd ~= nil
		then U.button("new", "+ new", "sheet-new=" .. cwd)
		else U.button("new", "+ new", nil, { class = "is-off", title = "no directory known" })
	return U.div("ar-pfoot ar-pb", { button, U.text("ar-pmac", "start agents on the Mac", "mac") }, "foot")
end

local function box_node(box: Box, ctx: C.ViewCtx): any
	local project = box.project
	local class = "ar-pbox"
	if project.name == "" then
		class ..= " is-unknown"
	end
	if is_open(box, ctx) then
		class ..= " is-open"
	end
	local children: { any } = { header(box, ctx) }
	for _, section in SECTIONS do
		for _, node in section(ctx, box) do
			table.insert(children, node)
		end
	end
	table.insert(children, foot(box))
	return U.div(class, children, "p" .. tostring(box.index))
end

-- The view ---------------------------------------------------------------------------

-- The plan 3.8 states: no model yet, and no agent at all.
local function empty_state(list: C.List?): any
	if list == nil then
		return U.div("ar-pempty", { U.text("ar-pempty-t", "loading agents…", "title") }, "empty")
	end
	local caps: Keys.Key? = nil
	for _, row in Keys do
		if row.scope == "projects" and row.act == "sheet-new" then
			caps = row
		end
	end
	return U.div("ar-pempty", {
		U.text("ar-pempty-t", "no agents run", "title"),
		U.button("start", "start one with", "sheet-new", { caps = caps }),
	}, "empty")
end

-- The view (key `projects`, in every state); roster.luau puts it in
-- `main.app.body`.
function Projects.render(ctx: C.ViewCtx): any
	local list = ctx.list
	if list == nil or #list.agents == 0 then
		return U.div("ar-projects", { empty_state(list) }, "projects")
	end
	local lay = layout(ctx)
	local children: { any } = {}
	if #lay.strip > 0 then
		local strip: { any } = {
			U.div("ar-pnh", {
				U.text("ar-pnt", "needs you", "title"),
				U.text("ar-pnc", tostring(#lay.strip), "count"),
			}, "head"),
		}
		for _, agent in lay.strip do
			table.insert(strip, Card.render(ctx, agent, "compact"))
		end
		table.insert(children, U.div("ar-pneeds", strip, "needs"))
	end
	for _, box in lay.boxes do
		table.insert(children, box_node(box, ctx))
	end
	return U.div("ar-projects", children, "projects")
end

-- The panes in reading order (the strip, then each box) for j/k, with the
-- node path of each, so roster.luau can reveal the cursor. Each pane is listed
-- once: a needs-you agent only in the strip (its box row still shows, but the
-- cursor lives on the card). `box` is the box index, nil for the strip, so the
-- phone can unfold the box of a selected row.
function Projects.order(ctx: C.ViewCtx): { { pane: number, path: string, box: number? } }
	local lay = layout(ctx)
	local out: { { pane: number, path: string, box: number? } } = {}
	for _, agent in lay.strip do
		table.insert(out, { pane = agent.pane, path = "main.app.body.projects.needs.a" .. tostring(agent.pane), box = nil })
	end
	for _, box in lay.boxes do
		for _, agent in box.rows do
			if agent.lane ~= "needs" then
				table.insert(out, { pane = agent.pane, path = C.path_project_agent(box.index, agent.pane), box = box.index })
			end
		end
	end
	return out
end

return Projects
