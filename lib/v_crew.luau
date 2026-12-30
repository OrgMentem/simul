--!strict
-- One card identity, with actions and text owned by its picked member.
local C = require("./contracts")
local U = require("./ui")
local Model = require("./model")
local Marks = require("./v_marks")
local Menus = require("./menus")
local require = require("./once")(function(path: string): any return (require(path)) end)
local Crew = {}

-- A member's menu on its tab and its open parts: a card of its own's
-- (Menus.agent), less the crew's Snooze and Wake, which the crew's header
-- offers (Menus.crew).
local function member_menu(ctx: C.ViewCtx, member: C.Agent): any?
	return Menus.agent(member, ctx.ui.view, ctx.now, ctx.model_roles, ctx.model_cycle, Menus.place(ctx.ui, "tab"), ctx.omp_keys,
		require("./run_layer").agent_menu(ctx, member), ctx.list, true)
end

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

-- The member a closed card shows: the first that needs you and has no answer
-- or send of yours on its way, else the first; nil when none needs you.
function Crew.need(ui: C.Ui, crew: C.Crew): number?
	for _, need in crew.needs do
		local key = tostring(need)
		local draft = ui.drafts[key]
		local sending = draft ~= nil and (draft.state == "sending" or draft.state == "queued" or draft.state == "confirming")
		sending = sending or require("./field").sending(ui, need)
		if (ui.answers == nil or ui.answers[key] == nil) and not sending then return need end
	end
	return crew.needs[1]
end

-- The member the card shows and its keys act on. A closed card draws no tab,
-- so the tab picked or followed counts only while the card is open.
function Crew.picked(ui: C.Ui, crew: C.Crew): number
	crew = Crew.shown(ui, crew)
	if ui.open == crew.root then
		local follow = ui.crew_follow
		if follow ~= nil and follow.root == crew.root and table.find(crew.members, follow.pane) ~= nil then return follow.pane end
		local pane = if ui.crew_pick ~= nil then ui.crew_pick[crew.root] else nil
		if pane ~= nil and table.find(crew.members, pane) ~= nil then return pane end
		-- While a field of the open card is open (a key, the pen, a quote), its
		-- member stays: another that starts to need you does not take the card
		-- from the text you type.
		local editing = ui.editing
		if ui.view == "agents" and editing ~= nil and table.find(crew.members, editing) ~= nil then return editing end
		-- A new need can also change the default tab without moving the
		-- card. Keep the text on screen until the reader returns to rest.
		local reading = if ui.crew_active ~= nil then require("./v_history").crew_reader(ui) else nil
		if reading ~= nil and table.find(crew.members, reading) ~= nil then return reading end
	end
	return Crew.need(ui, crew) or crew.root
end

-- The agent the open card shows: its crew card's picked member, else the
-- card's own; nil with no card open. Read before a new list drops the crew
-- (roster.luau `repair`).
function Crew.seen(ui: C.Ui, list: C.List?): number?
	local crew = Crew.find(list, ui.open)
	local active = ui.crew_active
	return if crew ~= nil and active ~= nil and table.find(crew.members, active) ~= nil then active else ui.open
end

-- The agent a card's node `.a<pane>.` stands for: a crew card's nodes carry
-- its root for every member.
function Crew.of_card(ui: C.Ui, list: C.List?, pane: number): number
	local crew = if ui.view == "agents" then Crew.find(list, pane) else nil
	return if crew ~= nil then Crew.picked(ui, crew) else pane
end

function Crew.sync(ui: C.Ui, list: C.List?)
	if ui.crew_follow ~= nil and ui.open ~= (ui.crew_follow :: any).root then ui.crew_follow = nil end
	local crew = if ui.view == "agents" then Crew.find(list, ui.open) else nil
	ui.crew_active = if crew ~= nil then Crew.picked(ui, crew) else nil
end

function Crew.choose(ui: C.Ui, list: C.List?, root: number, pane: number): boolean
	local crew = Crew.find(list, root)
	if crew == nil or table.find(crew.members, pane) == nil then return false end
	local picks = ui.crew_pick or {}
	picks[root] = pane
	ui.crew_pick, ui.crew_follow = picks, nil
	ui.open, ui.open_in_projects, ui.lane, ui.cursor[crew.lane] = root, nil, crew.lane, root
	ui.editing = nil
	Crew.sync(ui, list)
	return true
end

function Crew.clear(ui: C.Ui, list: C.List?, pane: number)
	for _, crew in if list ~= nil then list.crews or {} else {} do
		if table.find(crew.members, pane) == nil then continue end
		if ui.crew_pick ~= nil then ui.crew_pick[crew.root] = nil end
		if ui.crew_follow ~= nil and (ui.crew_follow :: any).root == crew.root then ui.crew_follow = nil end
		if ui.open == crew.root then ui.crew_active = nil end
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

-- The member `;` `'` step to from the picked one (`n` -1 or 1): the next in
-- Crew.order, held at the first and the last tab, so a step past an end
-- never jumps to the other end (user, 2026-12-11: "cycling tabs back to
-- the start should not overshoot and go back to the end"). Nil at an end.
function Crew.step(order: { number }, picked: number, n: number): number?
	local at = table.find(order, picked) or 1
	local to = math.clamp(at + n, 1, #order)
	return if to ~= at then order[to] else nil
end

-- Each member's name on its tab, lamp and buttons: its tag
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
-- card parts (Card.body_parts). Card.finish gives it the outer node every card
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
	-- The header leads with the lead's own mark, as the lead's card of its
	-- own would (Card.head_parts in its own lane: its project tile, with its
	-- reason badge; the project's name in the tile's tooltip). The star on it
	-- is the crew's (Crew.star).
	-- Nothing else marks the crew: the worker lamps and count say it closed,
	-- the member tabs open (user, 2026-12-12, prototype crew-head design A:
	-- "a crew card should not have a different logo at the start of it's
	-- header; it should show the project logo of the lead").
	local parts = Card.head_parts(ctx, Crew.agent(ctx.list, root.pane) or root, Crew.star(ctx.list, crew, names))
	local head_lead = if parts ~= nil then parts.lead else {}
	local lamps = Crew.lamps(ctx, crew, names, if open and picked ~= nil then picked.pane else nil)
	-- With its workers closing, the lead alone is left to close.
	local close = U.ibutton("close-crew", "x", if #crew.members == 1 then "Close (ends its program)" else "Close all " .. #crew.members .. " crew members",
		"crew-close=" .. root.pane, "ar-card-x is-close ar-press")
	-- In the idle lane the header is the one-line row of every idle card
	-- (v_card.luau idle_row), with the × only while open; a snoozed crew
	-- keeps the needs-you header, as a snoozed card does.
	local is_row = crew.lane == "idle" and sleeper == nil
	local heading: any? = nil
	local head = {}
	if not is_row then
		table.insert(head_lead, U.text("ar-crew-title-t", root.title, "t"))
		local row = { U.div("ar-card-title ar-crew-title", head_lead, "title"), lamps }
		if open and picked ~= nil then
			for _, icon in require("./snooze").corner(ctx, picked, {}) do table.insert(row, icon) end
		end
		table.insert(row, close)
		heading = U.div("ar-crew-heading", row, "head")
		table.insert(head, heading)
	end
	local asking = if open then nil else Crew.need(ctx.ui, crew)
	if asking ~= nil then
		local need = Crew.agent(ctx.list, asking)
		if need ~= nil then
			local ask = if need.dialog ~= nil then need.dialog.question elseif need.reason ~= nil then need.reason.need else nil
			local preview = { U.text("ar-crew-ask", (names[need.pane] or Crew.short(need)) .. ": " .. (ask or need.text or "Needs you"), "ask") }
			if #crew.needs > 1 then table.insert(preview, U.text("ar-crew-more", "+" .. (#crew.needs - 1) .. " more", "more")) end
			table.insert(head, U.div("ar-crew-preview", preview, "preview"))
		end
	elseif not open and not is_row then
		local line = Crew.lead_line(ctx, crew, root, names)
		if line ~= nil then table.insert(head, line) end
	end
	if cache ~= nil then
		-- A snoozed crew's wake point, as on a card of its own (lib/snooze.luau).
		if place.lane and sleeper ~= nil then require("./snooze").tick(ctx, sleeper, cache) end
		table.insert(kids, cache)
	end
	local main_props = { key = "main", class = "ar-card-main ar-crew-head" .. (if is_row then " is-row" else ""), actions = { click = "head=" .. root.pane } }
	local main = if is_row
		then Card.head_row(main_props, U.text("ar-card-title", root.title, "title"), nil, head_lead, if open then { lamps, close } else { lamps }, "button")
		else U.el("button", main_props, head)
	table.insert(kids, main)
	-- The member list in place of the tabs (the header dots, Crew.lamps).
	local listing = open and picked ~= nil and ctx.ui.info == "crew-titles-" .. root.pane
	-- The crew's own menu (Menus.crew): on its header, cache line and tab
	-- row, and on all of it while closed. Each tab carries its member's
	-- (user, 2026-12-21: "hold a tab of a crew card and get the same header
	-- menu as a normal card"), and the open tab's parts the picked member's.
	local crew_menu = Menus.crew(root, ctx.ui.view, ctx.now, Menus.place(ctx.ui, "card"), require("./run_layer").agent_menu(ctx, root), ctx.list)
	local crew_parts = { main }
	if cache ~= nil then table.insert(crew_parts, cache) end
	if open and picked ~= nil then
		-- The member tabs: Simul's own buttons in Tern's segmented look (a
		-- native tab's label takes spans only), each with its cache's time
		-- left as a line along its top edge (user, 2026-11-29: "just the top
		-- line for cache ttl", prototype/crew-tab-meters).
		local tabs = {}
		local picked_menu: any? = nil
		-- The list's worker rows, under the lead's row (user, 2026-12-13:
		-- "we should distinguish the lead from the workers").
		local workers = {}
		local body = {}
		-- A crew whose members run from more than one project gives each tab
		-- its member's project mark, as the card header draws it (its tile
		-- with the reason or spinner badge, Card.head_parts), in place of the
		-- lane dot, and the project in the tab's title (user, 2026-12-11,
		-- prototype/crew-tabs design A: "shouldnt we match card headers?").
		-- A member whose folder is gone names no project: its mark says the
		-- folder is gone (Crew.gone_mark).
		local seen: { [string]: boolean }, projects = {}, 0
		for _, pane in crew.members do
			local member = Crew.agent(ctx.list, pane)
			if member ~= nil and not member.cwd_gone and not seen[member.project] then
				seen[member.project], projects = true, projects + 1
			end
		end
		local mixed = projects > 1
		local function header_mark(member: C.Agent): any?
			local parts = Card.head_parts(ctx, member)
			local first = if parts ~= nil then parts.lead[1] else nil
			return if first ~= nil and first.p ~= nil and first.p.key == "mark" then first else nil
		end
		for _, pane in Crew.order(crew) do
			local member = Crew.agent(ctx.list, pane)
			if member ~= nil then
				local line = Model.cache_line(member.cache, ctx.now)
				local name = names[pane] or Crew.short(member)
				local gone = member.cwd_gone == true
				local mark = if gone then Crew.gone_mark(member) elseif mixed then header_mark(member) else nil
				local label = {}
				table.insert(label, mark or U.lane_mark(member.lane, member, ctx.settings.palette, "ar-crew-dot", "dot"))
				local caption = if listing and member.title ~= Crew.short(member) then member.title else name
				table.insert(label, U.text(if listing then "ar-ct-full" else "", caption, "name"))
				-- Land, with no state word, only for a worker its lead never took
				-- a report from nor used (Links.unreported).
				if listing and member.unreported then
					local land = Crew.land(ctx, member, names)
					if land ~= nil then table.insert(label, land) end
				end
				if line ~= nil then
					table.insert(label, U.el("i", { key = "ttl", class = "ar-crew-ttl" .. (if line.tone == "expiring" then " is-expiring" else "") }, {
						U.el("i", { key = "f", class = Model.width_class(line.value) }),
					}))
				end
				if pane == picked.pane then
					local member_ctx = table.clone(ctx)
					member_ctx.ui = table.clone(ctx.ui)
					member_ctx.ui.open, member_ctx.ui.crew_active = pane, nil
					body = Card.body_parts(member_ctx, picked, {}, label)
					ctx.ui.loading_until = member_ctx.ui.loading_until -- the roster draws again at this time
				end
				-- Every row of the list closes its member only, the lead's too
				-- (user, 2026-12-13: "the lead has no x to close"): a lead's close
				-- asks first, and its workers stay open (lib/close_undo.luau). The
				-- header's × closes them all.
				local lead = pane == root.pane
				if listing or pane == picked.pane then
					table.insert(label, U.ibutton("close", "x", "Close " .. name .. " only", "sheet-close=" .. pane, "ar-ct-x is-close ar-press"))
				end
				local cache = if line ~= nil then " · cache " .. line.left .. " left" else ""
				local title = name .. (if lead then " · lead" else "") .. (if gone then " · its folder is gone" elseif mixed then " · " .. C.project_label(ctx.settings, member.project) else "") .. cache
				local tab = U.el("button", {
					key = "t" .. pane,
					class = "ar-ct" .. (if lead then " is-lead" else "") .. (if pane == picked.pane then " is-on" else "") .. (if gone then " is-gone" else ""),
					title = title,
					actions = { click = "crew-pick=" .. root.pane .. ":" .. pane },
				}, label)
				local menu = member_menu(ctx, member)
				if pane == picked.pane then picked_menu = menu end
				if menu ~= nil then tab.p.actions.menu = menu end
				table.insert(if listing and not lead then workers else tabs, tab)
				-- The tabs set the lead's apart from its workers' with a rule.
				if lead and not listing and #crew.members > 1 then table.insert(tabs, U.el("i", { key = "sep", class = "ar-ct-sep" })) end
			end
		end
		-- The list is Tern's scroll node: its thumb shows on each scroll, also
		-- on a phone, where a plain scroller's bar never shows (it waits for a
		-- pointer; user, 2026-12-13: "there's no scrollbar here, even though it
		-- does scroll"). Its worker rows sit in a group under the lead's row.
		local members: any
		if listing then
			-- `tabs` holds the lead's row alone here (Crew.order puts it first).
			table.insert(tabs, U.div("ar-crew-workers", workers, "workers"))
			members = U.node("scroll", { key = "members", role = "ar-crew-scroll" }, tabs)
		else
			members = U.div("ar-crew-members", tabs, "members")
		end
		local tab_row = U.el("div", { key = "crew-tabs", role = "ar.crew-tabs", class = if listing then "ar-crew-list" else nil }, { members })
		table.insert(crew_parts, tab_row)
		table.insert(kids, tab_row)
		for _, child in body do
			-- Only a need or a work update can remain in the member's tap area.
			if child.p.key == "main" then child.p.key = "member-info" end
			table.insert(kids, child)
		end
		-- The open tab's parts that hold no field carry its member's menu,
		-- each copy row named after its part, as on a card of its own.
		U.menu_around_fields(body, picked_menu)
		Menus.label_parts(body, picked_menu)
		-- Its text box's parts: the prompt, answers and response (Card.hold_text).
		for _, child in body do
			if type(child) == "table" and child.p ~= nil and child.p.hidden ~= true and Card.is_box(child.p.key) then
				Card.hold_text(picked, child)
			end
		end
		U.menu_around_fields(crew_parts, crew_menu)
		Menus.label_parts(crew_parts, crew_menu, { cache = "cache line", main = "header", ["crew-tabs"] = "tab row" })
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
	-- A closed crew card is one part: the crew's menu sits on all of it.
	local whole = if not (open and picked ~= nil) then Card.closed_menu(kids, crew_menu) else nil
	-- One check for a copy from any of its menus (C11): the newest of its
	-- members' (the header's copies name the lead's pane).
	local stamp: number? = nil
	for _, pane in crew.members do
		local at = if ctx.copied ~= nil then ctx.copied["a" .. pane] else nil
		if at ~= nil and (stamp == nil or at > stamp) then stamp = at end
	end
	if stamp ~= nil then table.insert(kids, U.copied_mark(stamp)) end
	-- A crew that a worker's snooze holds takes a snoozed card's look too.
	local look = root
	if (sleeper ~= nil and not root.snoozed) or root.state == "parked" then
		look = table.clone(root)
		look.snoozed = root.snoozed or sleeper ~= nil
		-- The card holds its workers too: it looks as the lead's work does, not
		-- as a parked agent's row (Card.classes).
		if root.state == "parked" then look.state = root.parked_state or "idle" end
	end
	local class = Card.classes(ctx, look, place, edge, false) .. " ar-crew" .. (if listing then " is-listing" else "")
	if open and picked ~= nil and (picked.dialog ~= nil or picked.reason ~= nil and picked.reason.kind == "dialog") then
		class ..= " is-dialog"
	end
	-- An open snoozed crew's wake row sets the wake time of all its snoozed
	-- members (roster `snooze-alert`).
	local wake = if place.lane and open and sleeper ~= nil then require("./snooze").row(ctx, sleeper) else nil
	return Card.finish(ctx, root, kids, class, place, nil, main, heading, wake, whole)
end

-- The most workers whose dots the header draws one by one: three rows of four
-- (cards.css `.ar-crew-grid`).
local DOTS_MAX = 12
-- The order of the dots by state: the workers that wait for your answer first.
local STATES = { "needs", "done", "working", "waits", "idle" }

-- A worker's dot: its state alone (U.dot_state), as a project's dot. One that
-- needs you has no icon of its kind: marks of one size and centre make a grid
-- that reads as one shape. The kind is in the title, the card and the tabs.
local function dot(state: string, key: string, title: string?): any
	return U.el("span", { key = key, class = "ar-crew-dot is-" .. state, title = title })
end

-- One dot per state, with how many workers share it when more than one. A
-- dot's title names its workers.
local function state_marks(groups: { [string]: { C.Agent } }, said: (C.Agent) -> string): { any }
	local out = {}
	for _, state in STATES do
		local group, lines = groups[state], {}
		if group == nil then continue end
		for _, member in group do table.insert(lines, said(member)) end
		local parts = { dot(state, "mark") }
		if #group > 1 then table.insert(parts, U.text("ar-crew-state-n", tostring(#group), "n")) end
		table.insert(out, U.el("span", { key = state, class = "ar-crew-state", title = table.concat(lines, "\n") }, parts))
	end
	return out
end

-- The dots' columns: the grid grows as a square (2 by 2, 3 by 3), then to
-- four columns, and fills row by row from the left, so only its last row can
-- be short.
local function columns(n: number): number
	return if n < 2 then 1 elseif n < 5 then 2 elseif n < 10 then 3 else 4
end

-- The crew header's right end: a dot per worker, in the order of STATES; past
-- DOTS_MAX workers, a dot per state with its count (state_marks). The total
-- is in the tooltip. On an open card these toggle the member list.
function Crew.lamps(ctx: C.ViewCtx, crew: C.Crew, names: { [number]: string }, picked: number?): any
	local count, groups: { [string]: { C.Agent } }, policies, failed = 0, {}, nil, false
	for _, pane in Crew.order(crew) do
		local member = Crew.agent(ctx.list, pane)
		if member ~= nil and pane ~= picked then
			local tip = Marks.policy_tip(member)
			if tip ~= nil then
				policies = policies or {}
				table.insert(policies, (names[pane] or Crew.short(member)) .. ": " .. tip)
				failed = failed or Marks.policy_failed(member)
			end
		end
		if pane ~= crew.root and member ~= nil then
			local state = U.dot_state(member.lane, member)
			groups[state] = groups[state] or {}
			table.insert(groups[state], member)
			count += 1
		end
	end
	local function said(member: C.Agent): string
		local lane = member.lane
		local state = if lane == "needs" then Model.reason_label(member) or lane elseif U.waits(lane, member) then "waiting" else lane
		return (names[member.pane] or Crew.short(member)) .. ": " .. state
	end
	local n = #crew.members - 1
	local kids: { any }? = nil
	if count > DOTS_MAX then
		-- Four states make a square, as four dots do.
		local marks = state_marks(groups, said)
		kids = { U.el("span", { key = "marks", class = "ar-crew-marks" .. (if #marks == 4 then " is-w2" else "") }, marks) }
	elseif count > 0 then
		local dots = {}
		for _, state in STATES do
			for _, member in groups[state] or {} do table.insert(dots, dot(state, "d" .. member.pane, said(member))) end
		end
		kids = { U.el("span", { key = "dots", class = "ar-crew-grid is-w" .. columns(#dots) }, dots) }
	end
	local out = {}
	-- Every worker closing (the undo time): no lamps.
	if kids ~= nil then
		table.insert(out, U.el("span", { key = "lamps", class = "ar-crew-lamps", title = n .. (if n == 1 then " worker" else " workers") }, kids))
	end
	if policies ~= nil then table.insert(out, 1, Marks.policy_mark(table.concat(policies, "\n"), failed)) end
	if picked ~= nil and n > 0 then
		local id = "crew-titles-" .. crew.root
		local listing = ctx.ui.info == id
		return U.el("button", {
			key = "count", class = "ar-crew-count ar-crew-titles ar-press", title = if listing then "Show tabs" else "Show members",
			attrs = { ["aria-expanded"] = tostring(listing) }, actions = { click = "info=" .. id },
		}, out)
	end
	return U.el("span", { key = "count", class = "ar-crew-count" }, out)
end

-- The crew's star: it moves while any member works, and stands still when the
-- members that go on only wait. The dots and tabs say who does which.
function Crew.star(list: C.List?, crew: C.Crew, names: { [number]: string }): { work: string?, title: string }
	local who: { [string]: { string } } = { works = {}, waits = {} }
	for _, pane in Crew.order(crew) do
		local member = Crew.agent(list, pane)
		local work = if member ~= nil then U.work(member) else nil
		if member ~= nil and work ~= nil then table.insert(who[work], names[pane] or Crew.short(member)) end
	end
	local work = if #who.works > 0 then "works" elseif #who.waits > 0 then "waits" else nil
	return { work = work, title = if work == nil then "" else (if work == "works" then "Working: " else "Waiting: ") .. table.concat(who[work], ", ") }
end

-- What a member at work does, as a card of its own says it: its open to-do
-- and their count (the second value), else what it waits for or its last
-- step, else its title.
local function doing(ctx: C.ViewCtx, member: C.Agent, names: { [number]: string }): (string, string?)
	local Card, Steps = require("./v_card"), require("./steps")
	local name = names[member.pane] or Crew.short(member)
	local progress = member.progress
	if progress ~= nil and progress.current ~= nil and progress.current ~= "" then
		return name .. ": " .. progress.current, if progress.total > 0 and not progress.unavailable then progress.done .. "/" .. progress.total else nil
	end
	local waits = Steps.waiting(member.step, member.tool)
	local from = if waits ~= nil then Card.owed(ctx, waits.from, names) else nil
	local said: string? = nil
	if waits == nil then
		said = Steps.step(member.step, member.tool)
	elseif from ~= nil or Steps.tells(waits) then
		said = Steps.wait_text(waits, if from ~= nil then "Reply from " .. from else nil)
	end
	if said ~= nil then return name .. ": " .. said, nil end
	-- A title starts with the name, unless two members share it (Crew.names).
	if string.sub(member.title, 1, #name) == name then return member.title, nil end
	return name .. ": " .. (string.match(member.title, "^[%w_-]+:%s*(.+)$") or member.title), nil
end

-- The members it waits for, a line each: a name alone says nothing of the
-- work. Past MEMBER_LINES the last line counts the rest and its tooltip
-- names them.
Crew.MEMBER_LINES = 3
local function member_lines(ctx: C.ViewCtx, panes: { number }, names: { [number]: string }): { any }
	local out = {}
	for i = 1, math.min(#panes, Crew.MEMBER_LINES) do
		local member = Crew.agent(ctx.list, panes[i]) :: C.Agent
		local text, count = doing(ctx, member, names)
		local row = { dot(U.dot_state(member.lane, member), "dot", nil), U.text("ar-crew-ask", text, "ask") }
		if count ~= nil then table.insert(row, U.text("ar-crew-more", count, "count")) end
		if i == Crew.MEMBER_LINES and #panes > i then
			local rest = U.text("ar-crew-more", "+" .. (#panes - i) .. " more", "more")
			local _, all = require("./v_card").owed(ctx, table.move(panes, i + 1, #panes, 1, {}), names)
			rest.p.title = all
			table.insert(row, rest)
		end
		table.insert(out, U.el("span", { key = "m" .. member.pane, class = "ar-crew-line", title = member.title }, row))
	end
	return out
end

-- A closed crew's lines when nobody needs you: the lead's step while it
-- works, with what it waits for at the end, then the workers it waits for.
function Crew.lead_line(ctx: C.ViewCtx, crew: C.Crew, root: C.Agent, names: { [number]: string }): any?
	local Card, Steps = require("./v_card"), require("./steps")
	local text: string? = nil
	local works = U.activity(root) == "working"
	local waits = if works then Steps.waiting(root.step, root.tool) else nil
	if works then
		local progress, tool = root.progress, root.tool
		if progress ~= nil and progress.current ~= nil and progress.current ~= "" then
			text = progress.current
		elseif tool ~= nil and waits == nil then
			text = tool.name .. (if tool.target ~= nil then " " .. tool.target else "")
		end
	end
	-- `busy`: awaited workers at work; `others`: awaited agents that have no line here.
	local busy: { number }, others: { number } = {}, {}
	local awaited: { [number]: boolean } = {}
	if waits ~= nil then
		for _, pane in waits.from or {} do awaited[pane] = true end
	elseif not works then
		-- A working member is waited for only on an open message that awaits it
		-- (CONTEXT.md: agent wait), the lead's or another member's.
		for _, e in crew.edges do
			if e.awaits then awaited[e.to] = true end
		end
	end
	for _, pane in Crew.order(crew) do
		local member = if pane ~= crew.root and awaited[pane] then Crew.agent(ctx.list, pane) else nil
		if member ~= nil and member.lane == "working" then
			table.insert(busy, pane)
			awaited[pane] = nil
		end
	end
	local kids = {}
	if text ~= nil then table.insert(kids, U.text("ar-crew-ask", (names[root.pane] or Crew.short(root)) .. ": " .. text, "ask")) end
	if waits ~= nil then
		for _, pane in waits.from or {} do
			if awaited[pane] then table.insert(others, pane) end
		end
		local owed, all = Card.owed(ctx, others, names)
		if owed ~= nil then owed, all = "Reply from " .. owed, "Reply from " .. all :: string end
		local said, bad = Steps.wait_text(waits, owed)
		-- The workers' lines say the wait: a line of its own only for more than that.
		if #busy == 0 or owed ~= nil or Steps.tells(waits) then
			table.insert(kids, Card.wait_line(said, bad, Steps.wait_tip(waits, all), Steps.helped(waits)))
		end
	end
	local lines = member_lines(ctx, busy, names)
	if #lines == 0 then return if #kids > 0 then U.div("ar-crew-preview", kids, "preview") else nil end
	if #kids > 0 then table.insert(lines, 1, U.div("ar-crew-line", kids, "lead")) end
	return U.div("ar-crew-preview is-lines", lines, "preview")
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

-- A tab's mark for a member whose folder is gone, in place of its dot.
function Crew.gone_mark(member: C.Agent): any
	return U.el("span", { key = "dot", class = "ar-crew-gone", title = "Its folder is gone: " .. member.cwd }, { U.icon("folder-minus") })
end

-- An unreported worker's Land: close lives on the tab. Only a live parent
-- can take the land prompt.
function Crew.land(ctx: C.ViewCtx, member: C.Agent, names: { [number]: string }): any?
	local parent = Crew.parent(ctx.list, member)
	if parent == nil then return nil end
	local name = names[member.pane] or Crew.short(member)
	return U.el("button", {
		key = "land", class = "ar-crew-act ar-press", actions = { click = "crew-land=" .. member.pane },
		title = "Ask " .. (names[parent.pane] or Crew.short(parent)) .. " to land " .. name,
	}, { U.text("", "Land", "t") })
end

return Crew
