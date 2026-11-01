--!strict
-- View 2, "projects" (wave 2, Projects view slice; CSS in projects.css). It
-- answers: which projects have agents now, which needs the user first, how many
-- agents work, wait, idle or need care in each, what each working agent does,
-- and which projects have no working agent.
--
-- One card per project (0.20.0; the user: "the cards should be projects, with a
-- line for each agent in that project, and a plus icon on top right of each
-- project card"). A card is a header (the colour dot, the name, the earliest
-- cache deadline and the plus, `ar-ibtn is-plus`, which starts an agent in the
-- project's directory) over one line per agent: the lamp or spinner, the title,
-- the older omp pill, and the state, progress or why it needs you. No state
-- counts, no care notes and no `+ new` button: each line says its own state.
-- The unknown project has no directory, so no plus. No folding.
--
-- Node keys: `projects` > `p<i>` (one per Model.projects entry) > `head` and
-- then `new` (the line of an agent being started: lamp, `editor`, `send`) and
-- `a<pane>` (Contracts.path_project_agent). A tap on a line (act
-- `card=<pane>`) opens the agent's full card in place of the line, under the
-- same key (Card.render); the view stays. A tap on the open card jumps.
-- Needs-you agents come first among the lines, as in the agents view's lanes.

local C = require("./contracts")
local Card = require("./v_card")
local Model = require("./model")
local Keys = require("./keys")
local U = require("./ui")

local Projects = {}

local UNKNOWN = "unknown project"

local LANES: { C.Lane } = { "needs", "working", "idle", "fleet" }

type Box = { index: number, project: Model.Project, rows: { C.Agent } }

-- The boxes with their lines, in reading order. Lines follow the lane order of
-- the agents view (needs in queue order, working, idle, fleet), so one
-- project's agents read the same in both views.
local function layout(ctx: C.ViewCtx): { Box }
	local list = ctx.list
	if list == nil then
		return {}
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
	return boxes
end

-- Header --------------------------------------------------------------------------

-- "cold in 4m" from the earliest deadline, "cold" once it has passed. Under a
-- minute reads "1m", never "now": the cache is still warm.
local function deadline_label(deadline: number, now: number): string
	local left = deadline - now
	if left <= 0 then
		return "cold"
	end
	return "cold in " .. Model.age(math.max(left, 60))
end

local function header(box: Box, ctx: C.ViewCtx): any
	local project = box.project
	-- No colour dot: a dot reads as an agent's lamp (user, 2026-11-01: "no dot
	-- colour - mixes semantics with agent status"). The card's band and edge
	-- carry the project's colour (`is-c<n>`, set in box_node).
	local children = {
		U.text("ar-pname", if project.name == "" then UNKNOWN else project.name, "name"),
	}
	if project.deadline ~= nil then
		table.insert(children, U.text("ar-pdl", deadline_label(project.deadline, ctx.now), "deadline"))
	end
	-- The plus starts an agent in the project's directory; the unknown project
	-- has none, so no plus (the new agent would not know where to run).
	if project.cwd ~= nil then
		table.insert(
			children,
			U.ibutton("plus", "plus", "new agent in " .. project.name, "new-here=" .. project.cwd, "is-plus")
		)
	end
	return U.div("ar-phead", children, "head")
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

local function row(agent: C.Agent, ctx: C.ViewCtx): any
	local class = "ar-prow"
	if ctx.ui.cursor.projects == agent.pane then
		class ..= " is-cursor"
	end
	-- The spinner of a working agent, the rings of a parked or exited one, a
	-- plain dot for the rest.
	local lamp = if agent.lane == "working" or agent.lane == "fleet" then U.lamp(agent.state) else U.lamp("idle")
	local kids = { lamp, U.text("ar-ptitle", agent.title) }
	local pill = Card.omp_pill(agent, ctx.now)
	if pill ~= nil then
		table.insert(kids, pill)
	end
	table.insert(kids, state_node(agent, ctx.now))
	return U.el("button", {
		key = "a" .. tostring(agent.pane),
		class = class,
		actions = { click = "card=" .. tostring(agent.pane) },
	}, kids)
end

-- The line of an agent being started (the plus): a starting spinner, the
-- first-message input (focused as it opens) and, once it has text, the send
-- button (the reply field's, with its key cap). A sent message waits for the
-- agent to reach its idle prompt.
local function new_line(start: C.Start, ctx: C.ViewCtx): any
	local draft = start.draft
	local text = draft.buf.text
	local editing = ctx.ui.editing_new == start.cwd
	local kids: { any } = {
		U.node("spinner", { style = "braille", tone = "accent" }),
		U.node("editor", {
			key = "editor",
			class = if editing then "ar-editor is-active" else "ar-editor",
			text = text,
			cursor = draft.buf.cursor,
			anchor = draft.buf.anchor,
			placeholder = "first message to the new agent…",
		}),
	}
	if start.queued then
		table.insert(kids, U.text("ar-draft-state", "sends when it is ready", "wait"))
	elseif string.find(text, "%S") ~= nil then
		table.insert(
			kids,
			U.button("send", "send", "send-new=" .. start.cwd, { class = "is-primary", caps = Card.key("send", "editor") })
		)
	end
	return U.div(if editing then "ar-pnew is-active" else "ar-pnew", kids, "new")
end

-- A project card takes its project's colour on its header band and its edge
-- (user, 2026-11-01: "separation between cards is too indistinct", then the
-- colour variant of six). The unknown project has no colour: the plain band.
local function box_node(box: Box, ctx: C.ViewCtx): any
	local project = box.project
	local class = "ar-pbox"
	if project.name == "" then
		class ..= " is-unknown"
	else
		class ..= " is-c" .. tostring(project.color)
	end
	local children: { any } = { header(box, ctx) }
	local start = if project.cwd ~= nil and ctx.ui.starts ~= nil then ctx.ui.starts[project.cwd] else nil
	if start ~= nil then
		table.insert(children, new_line(start, ctx))
	end
	for _, agent in box.rows do
		-- The agent being started has its line above until the message is sent.
		if start == nil or agent.pane ~= start.pane then
			if ctx.ui.open == agent.pane and ctx.ui.open_in_projects == true then
				table.insert(children, Card.render(ctx, agent))
			else
				table.insert(children, row(agent, ctx))
			end
		end
	end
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
		if row.scope == "projects" and row.act == "new-here" then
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
	local children: { any } = {}
	for _, box in layout(ctx) do
		table.insert(children, box_node(box, ctx))
	end
	return U.div("ar-projects", children, "projects")
end

-- The panes in reading order (each box's lines) for j/k, with the node path of
-- each, so roster.luau can reveal the cursor.
function Projects.order(ctx: C.ViewCtx): { { pane: number, path: string, box: number } }
	local out: { { pane: number, path: string, box: number } } = {}
	for _, box in layout(ctx) do
		for _, agent in box.rows do
			table.insert(out, { pane = agent.pane, path = C.path_project_agent(box.index, agent.pane), box = box.index })
		end
	end
	return out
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
