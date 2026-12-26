--!strict
-- The `↳ NAME` mark of a closed card (0.121.0; CONTEXT.md: parent, reports
-- to, turn sender). Who stands behind the agent: its parent when something
-- spawned it and it is not drawn in that parent's crew card, else the agent
-- whose message began its working turn. The mark sits at the right end of
-- the card's last body line (user, 2026-11-15, of the from prototype: "i dont
-- think it needs to be in the header, so C"), and a tap opens that agent's
-- card. The open card names a turn sender in its prompt's caption
-- (lib/v_prompt.luau) instead.
local C = require("./contracts")
local U = require("./ui")
local simul = require("./simul")

local Marks = {}

local function short(agent: C.Agent): string
	return simul.short_title(agent.title)
end

-- An agent that answers its sender drops the mark for the rest of its turn.
-- Otherwise, each agent can name the other as its sender while the first
-- agent uses the answer and the second agent finishes its turn.
local function answered(agent: C.Agent, from: number): boolean
	local env = agent.prompt_env
	for _, hand in agent.hands or {} do
		if hand.to == from and (if env ~= nil and hand.id ~= nil then hand.reply_to == env.id
			else agent.turn_started ~= nil and hand.at >= agent.turn_started) then
			return true
		end
	end
	return false
end

local function find(list: C.List, pred: (C.Agent) -> boolean): C.Agent?
	for _, other in list.agents do
		if pred(other) then return other end
	end
	return nil
end

-- The mark for `agent`, or nil: a crew's members are drawn in its card.
function Marks.of(ctx: C.ViewCtx, agent: C.Agent): any?
	local list = ctx.list
	if list == nil or agent.crew ~= nil then
		return nil
	end
	-- An agent whose folder is gone says so, in place of who stands behind it.
	if agent.cwd_gone then
		local tip = "Its folder is gone: " .. agent.cwd
		return U.el("span", { key = "origin", class = "ar-origin is-gone", title = tip, attrs = { ["aria-label"] = tip } },
			{ U.icon("folder-minus"), U.text("ar-origin-n", "folder gone", "n") })
	end
	local lineage = agent.lineage
	if lineage ~= nil then
		local parent = C.stands_for(list.agents, lineage.parent_session, function(o) return o.pane ~= agent.pane end)
		if parent ~= nil then
			local to = if agent.reports_to == "parent" then short(parent) else "you"
			local tip = "Spawned by " .. parent.title .. "; reports to " .. to .. ": open its card"
			return U.el("button", {
				key = "origin", class = "ar-origin", title = tip, attrs = { ["aria-label"] = tip },
				actions = { click = "head=" .. tostring(parent.pane) },
			}, { U.icon("corner-down-right"), U.text("ar-origin-n", short(parent), "n") })
		end
		-- A worker whose lead closed has no mark: an idle agent like any other
		-- (a reply from you makes it yours).
	end
	local from = agent.prompt_sender
	if from == nil or from == agent.pane or agent.lane ~= "working" or answered(agent, from) then
		return nil
	end
	local sender = find(list, function(o) return o.pane == from end)
	if sender == nil then
		return nil
	end
	local tip = "Turn sender: " .. sender.title .. " · open its card"
	return U.el("button", {
		key = "origin", class = "ar-origin", title = tip, attrs = { ["aria-label"] = tip },
		actions = { click = "head=" .. tostring(sender.pane) },
	}, { U.icon("corner-down-right"), U.text("ar-origin-n", short(sender), "n") })
end

-- The body lines a mark never ends: the cache line.
local SKIP: { [string]: boolean } = { cache = true }

-- Puts `extra` at the right end of the card's last body line in its tap area
-- `main`, or after the title in its header row when it has none (a one-line
-- idle row).
local function at_line_end(main: any, extra: any)
	if main.c == nil then
		return
	end
	local at = #main.c
	while at > 1 do
		local kid = main.c[at]
		if type(kid) == "table" and kid.p ~= nil and not SKIP[kid.p.key or ""] then
			break
		end
		at -= 1
	end
	if at <= 1 then
		local head = main.c[1]
		-- A header row: after its title. A one-line row whose tap area holds
		-- only the title: after the title itself.
		if type(head) == "table" and head.c ~= nil and (head.p == nil or head.p.key ~= "title") then
			local after = #head.c
			for i, kid in head.c do
				if type(kid) == "table" and kid.p ~= nil and kid.p.key == "title" then after = i end
			end
			table.insert(head.c, after + 1, extra)
		else
			table.insert(main.c, 2, extra)
		end
		return
	end
	main.c[at] = U.el("div", { class = "ar-origin-line", key = "origin-line" }, { main.c[at], extra })
end

-- A closed card marks context at the error step from its own omp feed.
-- Older omp builds omit that step, so their cards keep no warning mark.
function Marks.context(agent: C.Agent): any?
	local value, thresholds = agent.context, agent.context_thresholds
	if value == nil or thresholds == nil or value < thresholds.bad then
		return nil
	end
	local pct = tostring(math.floor(value * 100 + 0.5)) .. "%"
	local tip = "Context at " .. pct .. ": open the card to hand off"
	return U.el("span", { key = "ctx", class = "ar-ctx-mark", title = tip, attrs = { ["aria-label"] = tip } }, { U.text("", pct, "p") })
end

local POLICY_REASON: { [string]: string } = {
	unreadable = "omp could not read the spheres file",
	invalid_file = "the spheres file is invalid",
	wrong_version = "the spheres file has the wrong version",
	plan_failed = "omp could not prepare the sphere policy",
	rollback_failed = "omp could not undo a partial change",
	extension_unavailable = "the sphere extension did not load",
	deny_skipped = "omp skipped a deny or restriction",
	rewrite_failed = "omp could not update a model role or chain",
	needs_restart = "a new deny needs an agent restart",
}

-- "skill:spheres-kit" -> "skill spheres-kit".
local function item_name(item: string): string
	return (string.gsub(item, ":", " ", 1))
end

-- The touch tip names the items and what closed them: the spheres of the
-- touched files, and "@project" (spheres/src/which.ts PROJECT_DENY) for a
-- project's deny entry. A restart in the start folder does not close them:
-- startup applies only the start folder's denies.
local function restart_tip(items: { C.RestartItem }): string
	local names, spheres, seen, project = {}, {}, {}, false
	for _, entry in items do
		table.insert(names, item_name(entry.item))
		for _, name in entry.spheres do
			if name == "@project" then
				project = true
			elseif not seen[name] then
				seen[name] = true
				table.insert(spheres, name)
			end
		end
	end
	local by = {}
	if #spheres == 1 then table.insert(by, "sphere " .. spheres[1])
	elseif #spheres > 1 then table.insert(by, "spheres " .. table.concat(spheres, ", ")) end
	if project then table.insert(by, "a project deny entry") end
	local cause = if #by == 0 then "a touched file" else table.concat(by, " and ")
	local it = if #items == 1 then "it" else "them"
	return table.concat(names, ", ") .. " closed by " .. cause .. ", but this session loaded " .. it .. " at startup and can still use " .. it
end

function Marks.policy_tip(agent: C.Agent): string?
	local policy = agent.sphere_policy
	if policy == nil then return nil end
	local prefix = if policy.state == "unavailable" then "Sphere denies did not load"
		elseif policy.state == "degraded" then "Sphere policy is incomplete" else nil
	if prefix == nil then return nil end
	if policy.restart ~= nil then return prefix .. ": " .. restart_tip(policy.restart) end
	local reason = if policy.reason ~= nil then POLICY_REASON[policy.reason] else nil
	return if reason ~= nil then prefix .. ": " .. reason else prefix
end

-- An item that a touch closed and the session keeps is the policy working
-- as designed: a warning (amber), not a failure (red).
function Marks.policy_failed(agent: C.Agent): boolean
	local policy = agent.sphere_policy
	return policy ~= nil and policy.reason ~= "needs_restart"
end

function Marks.policy_mark(tip: string, failed: boolean): any
	return U.el("span", {
		key = "sphere-policy", class = "ar-sphere-policy ar-marks " .. (if failed then "ar-fail" else "is-warn"),
		title = tip, attrs = { ["aria-label"] = tip },
	}, { U.icon("shield-alert") })
end

function Marks.policy(agent: C.Agent): any?
	local tip = Marks.policy_tip(agent)
	return if tip ~= nil then Marks.policy_mark(tip, Marks.policy_failed(agent)) else nil
end

function Marks.header_policy(agent: C.Agent, head: any?)
	if head == nil or head.c == nil then return end
	local mark = Marks.policy(agent)
	if mark == nil then return end
	for i, child in head.c do
		if child.p ~= nil and child.p.key == "title" then
			table.insert(head.c, i + 1, mark)
			return
		end
	end
	table.insert(head.c, mark)
end

-- A closed card of the agents view gets its marks: who stands behind it, and
-- its context when it is high. The card places them as it builds (Card.member,
-- with its tap area `main`).
function Marks.place(ctx: C.ViewCtx, agent: C.Agent, main: any?, head: any?)
	if main == nil or ctx.ui.view == "projects" or ctx.ui.open == agent.pane then
		return
	end
	local origin, context = Marks.of(ctx, agent), Marks.context(agent)
	local policy = nil
	if agent.lane == "working" then
		-- The step and progress lines come and go during a turn.
		Marks.header_policy(agent, head)
	else
		policy = Marks.policy(agent)
	end
	local first = context or policy or origin
	if first == nil then return end
	local rest = if first == context then policy or origin elseif first == policy then origin else nil
	if rest == nil then
		at_line_end(main, first)
	else
		local marks = { first, rest }
		if context ~= nil and policy ~= nil and origin ~= nil then table.insert(marks, origin) end
		at_line_end(main, U.el("span", { key = "marks", class = "ar-marks" }, marks))
	end
end

return Marks
