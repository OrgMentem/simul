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
local radar = require("../radar")

local Marks = {}

local function short(agent: C.Agent): string
	return radar.short_title(agent.title)
end

-- An agent that has answered its sender works for itself for the rest of the
-- turn, so it drops the mark. Without that, an asker running the answer and
-- the answerer still finishing its turn each named the other (user,
-- 2026-11-12: "both HOME and THUMB show "started by" each other"; THUMB
-- replied to HOME's question and worked on for 77 s).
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
	local lineage = agent.lineage
	if lineage ~= nil then
		local session = lineage.parent_session
		local parent = find(list, function(o) return o.omp_session == session and o.pane ~= agent.pane end)
		if parent ~= nil then
			local to = if agent.reports_to == "parent" then short(parent) else "you"
			local tip = "Spawned by " .. parent.title .. "; reports to " .. to .. ": open its card"
			return U.el("button", {
				key = "origin", class = "ar-origin", title = tip, attrs = { ["aria-label"] = tip },
				actions = { click = "head=" .. tostring(parent.pane) },
			}, { U.icon("corner-down-right"), U.text("ar-origin-n", short(parent), "n") })
		end
		if agent.loose then
			local tip = "Its lead closed: land its work or close it"
			return U.el("span", { key = "origin", class = "ar-origin is-loose", title = tip, attrs = { ["aria-label"] = tip } },
				{ U.icon("corner-down-right"), U.text("ar-origin-n", "Lead closed", "n") })
		end
	end
	local from = agent.prompt_sender
	if from == nil or from == agent.pane or agent.lane ~= "working" or answered(agent, from) then
		return nil
	end
	local sender = find(list, function(o) return o.pane == from end)
	if sender == nil then
		return nil
	end
	local tip = "Started by " .. sender.title .. ": open its card"
	return U.el("button", {
		key = "origin", class = "ar-origin", title = tip, attrs = { ["aria-label"] = tip },
		actions = { click = "head=" .. tostring(sender.pane) },
	}, { U.icon("corner-down-right"), U.text("ar-origin-n", short(sender), "n") })
end

-- The body lines a mark never ends: the cache line.
local SKIP: { [string]: boolean } = { cache = true }

-- The card's tap area (`main`), at most four levels down.
local function find_main(node: any, depth: number): any?
	if type(node) ~= "table" or depth > 4 then
		return nil
	end
	if node.p ~= nil and node.p.key == "main" then
		return node
	end
	for _, child in node.c or {} do
		local found = find_main(child, depth + 1)
		if found ~= nil then return found end
	end
	return nil
end

-- Puts `extra` at the right end of the card's last body line, or after the
-- title in its header row when it has none (a one-line idle row).
local function at_line_end(node: any, extra: any)
	local main = find_main(node, 0)
	if main == nil or main.c == nil then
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

-- The context mark (0.133.0, in the fleet lane's context card's place): an
-- agent at C.THRESHOLD.context_bad or more (omp auto-compacts there) shows its
-- share in the error tone; its open card's context line and quick actions
-- (hand off) take it from there.
function Marks.context(agent: C.Agent): any?
	local value = agent.context
	if value == nil or value < C.THRESHOLD.context_bad then
		return nil
	end
	local pct = tostring(math.floor(value * 100 + 0.5)) .. "%"
	local tip = "Context at " .. pct .. ": open the card to hand off"
	return U.el("span", { key = "ctx", class = "ar-ctx-mark", title = tip, attrs = { ["aria-label"] = tip } }, { U.text("", pct, "p") })
end

-- A closed card of the agents view gets its marks: who stands behind it, and
-- its context when it is high.
function Marks.decorate(ctx: C.ViewCtx, agent: C.Agent, node: any)
	if ctx.ui.view == "projects" or ctx.ui.open == agent.pane then
		return
	end
	local mark, context = Marks.of(ctx, agent), Marks.context(agent)
	if mark ~= nil and context ~= nil then
		at_line_end(node, U.el("span", { key = "marks", class = "ar-marks" }, { context, mark }))
	elseif mark ~= nil or context ~= nil then
		at_line_end(node, mark or context)
	end
end

return Marks
