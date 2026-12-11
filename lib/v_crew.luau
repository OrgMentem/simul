--!strict
-- One card identity, with actions and text owned by its picked member.
local C = require("./contracts")
local U = require("./ui")
local Model = require("./model")
local Marks = require("./v_marks")
local Crew = {}

function Crew.find(list: C.List?, root: number?): C.Crew?
	for _, crew in if list ~= nil then list.crews or {} else {} do
		if crew.root == root then return crew end
	end
	return nil
end

-- A member as its tab draws it: the root in its own lane, not its crew's
-- (Links.project).
function Crew.agent(list: C.List?, pane: number?): C.Agent?
	local agent = Model.by_pane(if list ~= nil then list.agents else nil, pane)
	if agent == nil or agent.own_lane == nil then return agent end
	local own = table.clone(agent)
	own.lane, own.own_lane = agent.own_lane :: C.Lane, nil
	return own
end

-- The crew as its card draws it: without the workers whose close waits for
-- its undo time (`ui.close_held`, lib/close_undo.luau), so their tabs,
-- lamps and count go at once, as a card leaves its lane. The lead is never
-- held (its close keeps the sheet).
function Crew.shown(ui: C.Ui, crew: C.Crew): C.Crew
	local held = (ui :: any).close_held
	if held == nil then return crew end
	local function keep(panes: { number }): { number }
		local out = {}
		for _, pane in panes do
			if not held[pane] then table.insert(out, pane) end
		end
		return out
	end
	local out = table.clone(crew)
	out.members, out.needs = keep(crew.members), keep(crew.needs)
	return out
end

function Crew.picked(ui: C.Ui, crew: C.Crew): number
	crew = Crew.shown(ui, crew)
	local pane = if ui.crew_pick ~= nil then ui.crew_pick[crew.root] else nil
	if pane ~= nil and table.find(crew.members, pane) ~= nil then return pane end
	for _, need in crew.needs do
		local key = tostring(need)
		local draft = ui.drafts[key]
		local sending = draft ~= nil and (draft.state == "sending" or draft.state == "queued" or draft.state == "confirming")
		if (ui.answers == nil or ui.answers[key] == nil) and not sending then return need end
	end
	return crew.needs[1] or crew.root
end

function Crew.sync(ui: C.Ui, list: C.List?)
	local crew = if ui.view == "agents" then Crew.find(list, ui.open) else nil
	ui.crew_active = if crew ~= nil then Crew.picked(ui, crew) else nil
end

function Crew.choose(ui: C.Ui, list: C.List?, root: number, pane: number): boolean
	local crew = Crew.find(list, root)
	if crew == nil or table.find(crew.members, pane) == nil then return false end
	local picks = ui.crew_pick or {}
	picks[root] = pane
	ui.crew_pick = picks
	ui.open, ui.open_in_projects, ui.lane, ui.cursor[crew.lane] = root, nil, crew.lane, root
	ui.editing = nil
	Crew.sync(ui, list)
	return true
end

function Crew.clear(ui: C.Ui, list: C.List?, pane: number)
	for _, crew in if list ~= nil then list.crews or {} else {} do
		if table.find(crew.members, pane) ~= nil and ui.crew_pick ~= nil then ui.crew_pick[crew.root] = nil end
	end
	Crew.sync(ui, list)
end

function Crew.short(agent: C.Agent): string
	return string.match(agent.title, "([%w_-]+):") or string.match(agent.title, "[%w_-]+") or tostring(agent.pane)
end

-- The crew's members in the order its tabs, lamps and `;` `'` take them: the
-- lead, then each member that needs you, then the rest in pane order. On a
-- phone the tab row scrolls sideways, so a tab past its right edge is never
-- one that needs you (user, 2026-11-26, "yes do option 1").
function Crew.order(crew: C.Crew): { number }
	local out = { crew.root }
	for _, pane in crew.needs do
		if table.find(out, pane) == nil then table.insert(out, pane) end
	end
	for _, pane in crew.members do
		if table.find(out, pane) == nil then table.insert(out, pane) end
	end
	return out
end

-- Each member's name on its tab, lamp, loose mark and buttons: its tag
-- (Crew.short). Members that share a tag (a forked session, two titles that
-- start the same, untitled `omp`s) add the first word of 3 to 12 letters
-- that no other such member's title holds; when any of them has no such
-- word, all of them take a number in pane order (`omp 1`, `omp 2`), so a
-- group never mixes words and numbers. The cap keeps a long word from pushing the question
-- out of a closed crew's one-line preview. User, 2026-11-26: "two agents
-- with the same title beginning (happens for forked sessions, or just
-- because omp gives two sessions the same start)".
function Crew.names(list: C.List?, crew: C.Crew): { [number]: string }
	local names: { [number]: string } = {}
	local groups: { [string]: { C.Agent } } = {}
	for _, pane in crew.members do
		local member = Crew.agent(list, pane)
		if member ~= nil then
			local tag = Crew.short(member)
			names[pane] = tag
			groups[tag] = groups[tag] or {}
			table.insert(groups[tag], member)
		end
	end
	for tag, group in groups do
		if #group < 2 then continue end
		local words: { { string } } = {}
		for i, member in group do
			local rest = string.match(member.title, "[%w_-]+:%s*(.*)$") or string.match(member.title, "[%w_-]+(.*)$") or ""
			words[i] = {}
			for word in string.gmatch(rest, "%a[%w_-]*") do table.insert(words[i], word) end
		end
		local said: { [number]: string } = {}
		local numbered = false
		for i in group do
			for _, word in words[i] do
				if #word < 3 or #word > 12 then continue end
				local shared = false
				for j, other in words do
					if j == i then continue end
					for _, w in other do
						if string.lower(w) == string.lower(word) then shared = true end
					end
				end
				if not shared then
					said[i] = word
					break
				end
			end
			if said[i] == nil then numbered = true end
		end
		for i, member in group do
			names[member.pane] = tag .. " " .. (if numbered then tostring(i) else said[i])
		end
	end
	return names
end

-- A crew's card, built in place of its root's (lib/links.luau): the crew's
-- cache line as its top edge, as on every card, a header with the crew's
-- title and lamps, then, open, the members' tabs and the picked member's own
-- card parts (Card.render). Card.finish gives it the outer node every card
-- has; `place` as Card.member's.
function Crew.card(ctx: C.ViewCtx, root: C.Agent, crew: C.Crew, place: any): any
	local Card = require("./v_card")
	local open = ctx.ui.open == root.pane
	-- The roster's scroller: the crew's, until the picked tab's text box takes
	-- it (Card.member, below).
	local scroll_box = (ctx :: any).card_scroll_box
	if open and scroll_box ~= nil then
		scroll_box.pane, scroll_box.suffix = root.pane, nil
	end
	local picked = Crew.agent(ctx.list, Crew.picked(ctx.ui, crew))
	local names = Crew.names(ctx.list, crew)
	local kids = {}
	-- Its top edge, by the rule of every card (Card.top_edge), drawn for the
	-- member it stands for (Model.face): its most urgent, else the root; of
	-- the members it draws (`crew` is Crew.shown: no held close).
	-- A snoozed crew's line is the member that wakes it first (Model.idle_face).
	local face = Model.by_pane(if ctx.list ~= nil then ctx.list.agents else nil, crew.needs[1]) or root
	local sleeper: C.Agent? = nil
	if crew.lane == "idle" then
		local first = Model.idle_face(ctx.list, root, ctx.now)
		if first.snoozed then
			sleeper, face = first, first
		end
	end
	local cache: any?, edge: string
	if face.pane ~= root.pane then
		cache, edge = Card.cache_edge(face, ctx.now, root.pane)
	else
		cache, edge = Card.top_edge(ctx, root)
	end
	local heading = U.div("ar-crew-heading", {
		U.div("ar-card-title ar-crew-title", {
			U.icon("tree"),
			U.text("ar-crew-title-t", C.project_label(ctx.settings, root.project) .. " · " .. (string.match(root.title, ":%s*(.+)$") or root.title), "t"),
		}, "title"),
		Crew.lamps(ctx, crew, names, if open and picked ~= nil then picked.pane else nil),
	}, "head")
	local head = { heading }
	if not open and crew.needs[1] ~= nil then
		local need = Crew.agent(ctx.list, crew.needs[1])
		if need ~= nil then
			local ask = if need.dialog ~= nil then need.dialog.question elseif need.reason ~= nil then need.reason.need else nil
			local preview = { U.text("ar-crew-ask", (names[need.pane] or Crew.short(need)) .. ": " .. (ask or need.text or "Needs you"), "ask") }
			if #crew.needs > 1 then table.insert(preview, U.text("ar-crew-more", "+" .. (#crew.needs - 1) .. " more", "more")) end
			table.insert(head, U.div("ar-crew-preview", preview, "preview"))
		end
	elseif not open then
		local line = Crew.lead_line(ctx, crew, root, names)
		if line ~= nil then table.insert(head, line) end
	end
	if cache ~= nil then
		-- A snoozed crew's wake point, as on a card of its own (lib/snooze.luau).
		if place.lane and sleeper ~= nil then require("./snooze").tick(ctx, sleeper, cache) end
		table.insert(kids, cache)
	end
	local main = U.el("button", { key = "main", class = "ar-card-main ar-crew-head", actions = { click = "head=" .. root.pane } }, head)
	table.insert(kids, main)
	if open and picked ~= nil then
		-- The member tabs: Simul's own buttons in Tern's segmented look (a
		-- native tab's label takes spans only), each with its cache's time
		-- left as a line along its top edge (user, 2026-11-29: "just the top
		-- line for cache ttl", prototype/crew-tab-meters).
		local tabs = {}
		-- PROTOTYPE (crew tabs): the project's mark on a member's tab when the
		-- crew's members run from more than one project
		-- (prototype/crew-tabs/proto.luau). `proto`: nil or "today" draws
		-- today's tabs; "all" a mark on every tab; "others" on the tabs of
		-- members outside the lead's project; "lamp" the mark in place of the
		-- lane dot, the dot as its badge; "groups" the tabs grouped by project
		-- behind one mark each.
		local proto: string? = (ctx :: any).proto_crew_tabs
		local order = Crew.order(crew)
		local seen: { [string]: boolean }, projects = {}, 0
		for _, pane in order do
			local member = Crew.agent(ctx.list, pane)
			if member ~= nil and not seen[member.project] then
				seen[member.project], projects = true, projects + 1
			end
		end
		if projects < 2 or proto == "today" then proto = nil end
		local function tile(project: string, key: string, class: string): any?
			local label = C.project_label(ctx.settings, project)
			local mark = U.tile(project, ctx.logos, label, ctx.settings)
			if mark == nil then return nil end
			return U.el("span", { key = key, class = class .. " is-c" .. tostring(U.tile_color(project, ctx.settings)), title = "Project: " .. label }, { mark })
		end
		if proto == "groups" then
			local groups: { { string } } = {}
			local grouped: { [string]: { number } } = {}
			for _, pane in order do
				local member = Crew.agent(ctx.list, pane)
				local project = if member ~= nil then member.project else ""
				if grouped[project] == nil then
					grouped[project] = {}
					table.insert(groups, { project })
				end
				table.insert(grouped[project], pane)
			end
			order = {}
			for _, group in groups do
				for _, pane in grouped[group[1]] do table.insert(order, pane) end
			end
		end
		local last_project: string? = nil
		for _, pane in order do
			local member = Crew.agent(ctx.list, pane)
			if member ~= nil then
				local needs = table.find(crew.needs, pane) ~= nil
				local line = Model.cache_line(member.cache, ctx.now)
				local name = names[pane] or Crew.short(member)
				local dot = U.lane_mark(member.lane, member, ctx.settings.palette, "ar-crew-dot", "dot")
				local label = { dot, U.text("", name, "name") }
				if proto == "all" or (proto == "others" and member.project ~= root.project) then
					local mark = tile(member.project, "tile", "ar-ct-tile")
					if mark ~= nil then table.insert(label, 2, mark) end
				elseif proto == "lamp" then
					local mark = tile(member.project, "tile", "ar-ct-tile has-dot")
					if mark ~= nil then
						dot.p.class ..= " ar-ct-badge"
						table.insert(mark.c, dot)
						label[1] = mark
					end
				elseif proto == "groups" and member.project ~= last_project then
					local head = tile(member.project, "g" .. pane, "ar-ct-group" .. (if last_project ~= nil then " is-next" else ""))
					if head ~= nil then table.insert(tabs, head) end
				end
				last_project = member.project
				if member.loose and not needs then table.insert(label, U.text("is-n", "· loose", "n")) end
				if line ~= nil then
					table.insert(label, U.el("i", { key = "ttl", class = "ar-crew-ttl" .. (if line.tone == "expiring" then " is-expiring" else "") }, {
						U.el("i", { key = "f", class = Model.width_class(line.value) }),
					}))
				end
				local title = if line ~= nil then name .. " · cache " .. line.left .. " left" else name
				if proto ~= nil then title = name .. " · " .. C.project_label(ctx.settings, member.project) .. (if line ~= nil then " · cache " .. line.left .. " left" else "") end
				table.insert(tabs, U.el("button", {
					key = "t" .. pane,
					class = "ar-ct" .. (if pane == picked.pane then " is-on" else ""),
					title = title,
					actions = { click = "crew-pick=" .. root.pane .. ":" .. pane },
				}, label))
			end
		end
		table.insert(kids, U.el("div", { key = "crew-tabs", role = "ar.crew-tabs", class = if proto ~= nil then "is-proto-" .. proto else nil }, tabs))
		if picked.loose then table.insert(kids, Crew.loose_actions(ctx, picked, names)) end
		local member_ctx = table.clone(ctx)
		member_ctx.ui = table.clone(ctx.ui)
		member_ctx.ui.open, member_ctx.ui.crew_active = picked.pane, nil
		-- Its text box is keyed by the member (Card.box_key), so each tab keeps
		-- its own place (lib/scroll_memory.luau).
		local marked: any = member_ctx
		marked.crew_member = root.pane
		-- Its parts carry no top edge: the crew's line stands for it (Card.member).
		local body = Card.render(member_ctx, picked)
		for _, child in body.c or {} do
			local key = if type(child) == "table" and child.p ~= nil then child.p.key else nil
			-- The member's header must not share the crew header's key.
			if key == "main" then child.p.key = "member-main" end
			table.insert(kids, child)
		end
		-- The tabs you are not on keep the form tabs omp draws for them
		-- (lib/v_drawer.luau V.remember).
		local VDrawer = require("./v_drawer")
		for _, pane in crew.members do
			local member = if pane ~= picked.pane then Crew.agent(ctx.list, pane) else nil
			if member ~= nil then VDrawer.remember(ctx, member) end
		end
	end
	-- The tabs you left keep their text boxes, hidden, at their paths, while
	-- the crew card is open or closed (lib/scroll_memory.luau).
	local memory = (ctx :: any).scroll_memory
	if memory ~= nil then
		local ScrollMemory = require("./scroll_memory")
		for _, pane in crew.members do
			local member = if open and picked ~= nil and pane == picked.pane then nil else Crew.agent(ctx.list, pane)
			local detail = if member ~= nil then ScrollMemory.card(memory, ctx, member, false) else nil
			local box = if member ~= nil and detail ~= nil then Card.kept_box(ctx, member, detail, Card.box_key(member, true)) else nil
			if box ~= nil then table.insert(kids, box) end
		end
	end
	-- Its menu and copy check are the picked member's (Card.finish: one check,
	-- also while the crew is closed and draws no member parts).
	local class = Card.classes(ctx, root, place, edge, false) .. " ar-crew"
	if open and picked ~= nil and (picked.dialog ~= nil or picked.reason ~= nil and picked.reason.kind == "dialog") then
		class ..= " is-dialog"
	end
	-- An open snoozed crew's wake row sets the wake time of all its snoozed
	-- members (roster `snooze-alert`).
	local wake = if place.lane and open and sleeper ~= nil then require("./snooze").row(ctx, sleeper) else nil
	return Card.finish(ctx, root, kids, class, place, picked or root, main, heading, wake)
end

-- The crew header's right end: a mark per worker (U.lane_mark: its lane's
-- dot, or the kind's icon of one that needs you, its reason in the title),
-- their count, and first its loose workers (CONTEXT.md: loose
-- child): one by name, several by count with the names in the title, so the
-- mark keeps one width however many there are (six untagged `omp` workers
-- spelt out squeezed the crew's title to a column of letters on a phone).
function Crew.lamps(ctx: C.ViewCtx, crew: C.Crew, names: { [number]: string }, picked: number?): any
	local kids, loose, policies = {}, {}, nil
	for _, pane in Crew.order(crew) do
		local member = Crew.agent(ctx.list, pane)
		if member ~= nil and pane ~= picked then
			local tip = Marks.policy_tip(member)
			if tip ~= nil then
				policies = policies or {}
				table.insert(policies, (names[pane] or Crew.short(member)) .. ": " .. tip)
			end
		end
		if pane == crew.root then continue end
		if member ~= nil then
			local lane = member.lane
			local said = if lane == "needs" then Model.reason_label(member) or lane elseif U.waits(lane, member) then "waiting on another agent" else lane
			local name = names[pane] or Crew.short(member)
			table.insert(kids, U.lane_mark(lane, member, ctx.settings.palette, "ar-crew-dot", "d" .. pane, name .. ": " .. said))
			if member.loose then table.insert(loose, name) end
		end
	end
	local n = #crew.members - 1
	table.insert(kids, U.text("ar-crew-n", tostring(n), "n"))
	local out = { U.el("span", { key = "lamps", class = "ar-crew-lamps", title = n .. (if n == 1 then " worker" else " workers") }, kids) }
	if policies ~= nil then table.insert(out, 1, Marks.policy_mark(table.concat(policies, "\n"))) end
	if #loose > 0 then
		local names = table.concat(loose, ", ")
		local said = if #loose == 1 then loose[1] else tostring(#loose)
		table.insert(out, 1, U.el("span", { key = "loose", class = "ar-crew-loose", title = names .. ": the lead finished without " .. (if #loose == 1 then "it" else "them") },
			{ U.icon("warn"), U.text("ar-crew-loose-t", said .. " loose", "t") }))
	end
	return U.el("span", { key = "count", class = "ar-crew-count" }, out)
end

-- A closed crew's line when nobody needs you: the lead's step while it
-- works, else whom it waits on (user, 2026-11-15: "yes" to the lead's step
-- line on a working crew card).
function Crew.lead_line(ctx: C.ViewCtx, crew: C.Crew, root: C.Agent, names: { [number]: string }): any?
	local text: string? = nil
	if root.state == "working" then
		local progress, tool = root.progress, root.tool
		if progress ~= nil and progress.current ~= nil and progress.current ~= "" then
			text = progress.current
		elseif tool ~= nil then
			text = tool.name .. (if tool.target ~= nil then " " .. tool.target else "")
		end
	else
		local busy = {}
		for _, pane in Crew.order(crew) do
			local member = if pane ~= crew.root then Crew.agent(ctx.list, pane) else nil
			if member ~= nil and member.lane == "working" then table.insert(busy, names[pane] or Crew.short(member)) end
		end
		if #busy > 0 then text = "Waits on " .. table.concat(busy, ", ") end
	end
	if text == nil then
		return nil
	end
	return U.div("ar-crew-preview", { U.text("ar-crew-ask", (names[root.pane] or Crew.short(root)) .. ": " .. text, "ask") }, "preview")
end

-- The live agent a worker reports to (its parent's omp session, or one that
-- continues it, in a live pane: Contracts.stands_for), or nil: a resumed
-- parent can leave an exited copy of its session.
function Crew.parent(list: C.List?, agent: C.Agent): C.Agent?
	local lineage = agent.lineage
	if list == nil or lineage == nil then return nil end
	return C.stands_for(list.agents, lineage.parent_session, function(other)
		return other.pane ~= agent.pane and other.state ~= "exited" and other.state ~= "parked"
	end)
end

-- A loose worker's ways out, under the tabs while its tab is picked: close
-- it, or ask its parent to land its work (CONTEXT.md: land, close), only while
-- a live parent can take that prompt.
function Crew.loose_actions(ctx: C.ViewCtx, member: C.Agent, names: { [number]: string }): any
	local name = names[member.pane] or Crew.short(member)
	local pane = tostring(member.pane)
	local kids = {
		U.el("button", { key = "close", class = "ar-crew-act", actions = { click = "sheet-close=" .. pane } },
			{ U.icon("x"), U.text("", "Close " .. name, "t") }),
	}
	local parent = Crew.parent(ctx.list, member)
	if parent ~= nil then
		table.insert(kids, U.el("button", { key = "land", class = "ar-crew-act", actions = { click = "crew-land=" .. pane } },
			{ U.icon("check"), U.text("", "Ask " .. (names[parent.pane] or Crew.short(parent)) .. " to land " .. name, "t") }))
	end
	return U.div("ar-crew-acts", kids, "acts")
end

return Crew
