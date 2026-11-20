--!strict
-- The one row (key `row`; CSS in top.css): the roster's header on every
-- window. On a narrow screen (640 px wide or less, or 500 px high or less) it
-- sits at the roster's foot, so one thumb reaches everything (0.84.0; user,
-- 2026-11-10: "a single row in which all the options need to be"); on a wide
-- window it sits on top with the Mac's set of controls (0.93.0; user,
-- 2026-11-12, of the full-width start bar at the foot: "a waste of space",
-- then design B of the header prototype at 34 px). Every control of both
-- sets is drawn; CSS shows one set: the Mac's is the view tabs, find with
-- its `/` cap, the layers, ＋ new agent and settings; the phone's is below.
--
--   views   a tap goes agents ⇄ projects (its icon is the view it goes to);
--           a hold lists other windows whose agents need you (a closed
--           one's row finds its agents), settings, the restart of agents on
--           an older omp (0.133.0: the fleet's care card, which went), the
--           other thumb and, in the projects view, the layers
--   find    the search's field in the row (Search.ROW): a tap raises the
--           keyboard and typing filters the lanes; ‹ or ⏎ keeps the filter
--           and opens the first match. No hold: it is a field, and a hold in
--           a field opened the pane's menu on the iPhone (Stencil item 21)
--   new     ＋, the new-agent form; its search's field lies over it, so the
--           tap raises the keyboard, and the row becomes ‹ and that field as
--           find's does (user, 2026-11-11: "pop the keyboard to filter on
--           first press ... the input row should replace the menu row, as it
--           does on the find"). No hold: it is a field
--   undo    while a close waits for its undo time (lib/close_undo.luau), its
--           Undo, before ＋ (0.161.0; user, 2026-11-18, of the undo-nav
--           prototype: "A1 ... we'll need to contract to A2 then A3 as space
--           decreases"). The Mac: a pill with Undo and the title. The phone,
--           by the room the row leaves it (top.css, `plus_box`): in the gap
--           between find and ＋ a pill, `↶ Undo`; a narrower gap, a round
--           button whose ring runs out over the undo time; no room for that
--           (find holds a search, a wide lane toggle, a narrow screen), that
--           button in ＋'s place
--   lane    the lane toggle: the lane shown (lit, its word and place) and the
--           one a tap goes to (its glyph and count): needs ⇄ working, from
--           idle back to needs; a hold lists the agents you left, then idle
--           (or its warm and cold tiers), nearest the thumb
--
-- A hold (Tern 0.9.14 `actions.hold`) opens a sheet whose rows still take a
-- tap, and a lift over a row does not choose it: a hold row is there only
-- when no tap path is as short (the user: "there is little point in having a
-- hold menu if the same action can occur in the same number of taps without
-- holding"). The `thumb` setting mirrors the row and the lane rail (root
-- class is-thumb-left, CSS).

local C = require("./contracts")
local Carousel = require("./carousel")
local Model = require("./model")
local Card = require("./v_card")
local NewFolder = require("./new_folder")
local Route = require("./route")
local Search = require("./search")
local Snooze = require("./snooze")
local TextEdit = require("./textedit")
local Top = require("./v_top")
local U = require("./ui")
local FocusControls = require("./focus_controls")

local Row = {}

-- How many agents you left are kept (saved in `ui.recent`), and shown.
Row.KEEP = 8
Row.SHOWN = 5

-- A lane's icon where only a name fits (the hold sheet's rows); the lane
-- toggle draws working as Tern's spinner instead (`lane_mark`).
local ICON: { [string]: string } = { needs = "bell", working = "run", idle = "pause" }
local SHORT: { [string]: string } = { needs = "Needs", working = "Working", idle = "Idle" }
local TIER_ICON: { [number]: string } = { [0] = "sun", [1] = "pause" }

-- An agent's title without the icon omp puts first (a private-use glyph,
-- which a sheet's font may not have).
function Row.title(title: string): string
	local ok, code = pcall(function(): number
		return utf8.codepoint(title, 1)
	end)
	if ok and type(code) == "number" and ((code >= 0xE000 and code <= 0xF8FF) or code >= 0xF0000) then
		local rest = string.sub(title, (utf8.offset(title, 2) or (#title + 1)) :: number)
		return string.match(rest, "^%s*(.-)$") or rest
	end
	return title
end

local function need_words(n: number): string
	return if n == 1 then "1 needs you" else tostring(n) .. " need you"
end

-- The agents you left ---------------------------------------------------------------

-- `recent` with `open` first (the cards opened last, newest first).
function Row.note_open(recent: { number }?, open: number?): { number }
	local list = recent or {}
	if open == nil or list[1] == open then
		return list
	end
	local out = { open }
	for _, pane in list do
		if pane ~= open and #out < Row.KEEP then
			table.insert(out, pane)
		end
	end
	return out
end

-- What one tap reaches in the agents view: the open card, and the cards above
-- and below it in its lane, whose headers the carousel shows.
function Row.on_screen(ctx: C.ViewCtx): { [number]: boolean }
	local out: { [number]: boolean } = {}
	local ui = ctx.ui
	local open = ui.open
	if open == nil then
		return out
	end
	out[open] = true
	local list = ctx.visible or ctx.list
	if ui.view ~= "agents" or list == nil then
		return out
	end
	local lane = Model.lane(list, ui.lane)
	for i, agent in lane do
		if agent.pane == open then
			for _, near in { lane[i - 1], lane[i + 1] } do
				out[near.pane] = true
			end
			break
		end
	end
	return out
end

-- The agents you left, newest first, each with its lane's icon and no word
-- (user, 2026-11-16: "rather use icon status consistent with elsewhere to
-- free space"), without the ones
-- one tap reaches; the lane toggle's hold lists them above its lanes, the
-- newest nearest them. A row opens the agent in its lane. (0.84.0 held them
-- on ＋, which is now a field: a hold on a field focuses it too, so the form
-- opened behind the sheet.)
function Row.left(ctx: C.ViewCtx): { any }
	local rows: { any } = {}
	local skip = Row.on_screen(ctx)
	for _, pane in ctx.ui.recent or {} do
		local agent = if not skip[pane] then Model.by_pane(if ctx.list ~= nil then ctx.list.agents else nil, pane) else nil
		if agent ~= nil then
			table.insert(rows, { id = "row-open=" .. tostring(pane), label = Row.title(agent.title), icon = ICON[agent.lane] or "user" })
			if #rows >= Row.SHOWN then
				break
			end
		end
	end
	return rows
end

-- The lane toggle ------------------------------------------------------------------

-- Its hold: what no tap reaches. Needs and working are a tap away (from idle
-- working is two taps, as the hold is two actions); the lane shown and an
-- empty lane are left out. Idle in two tiers is the two tiers, each at its
-- first card, also from the idle lane.
function Row.lane_rows(ctx: C.ViewCtx, counts: { [string]: number }, cur: string?): { any }
	local out: { any } = {}
	local list = ctx.visible or ctx.list
	local tiers = if list ~= nil then Snooze.tiers(list, ctx.now) else {}
	if #tiers > 1 then
		for _, tier in tiers do
			table.insert(out, { id = "row-open=" .. tostring(tier.agents[1].pane), label = "Idle: " .. (if tier.n == 0 then "warm" else "cold"), icon = TIER_ICON[tier.n] or "pause", detail = tostring(#tier.agents) })
		end
	elseif cur ~= "idle" and counts.idle > 0 then
		table.insert(out, { id = "lane=idle", label = Top.LABEL.idle, icon = ICON.idle, detail = tostring(counts.idle) })
	end
	return out
end

-- The mark of the lane a tap goes to: its icon, but working is Tern's own
-- spinner while agents work (the lamp of a working card, U.lamp), and the
-- same starburst held still when none do (user, 2026-11-12: "use the tern
-- loader when user is not on working pane and agents are working. else a
-- static variant").
local function lane_mark(lane: string, n: number): any
	if lane ~= "working" then
		return U.icon(ICON[lane])
	elseif n > 0 then
		return U.node("spinner", { key = "i", style = "starburst", tone = "accent" })
	end
	return U.text("ar-row-still", "✳", "i")
end

-- Two halves: the lane shown, lit, with its word and the open card's place
-- (`2/6`, ticking as the carousel rolls), and the lane a tap goes to, its
-- glyph and count. A count that went up pops (keyed by the count).
local function lane_toggle(ctx: C.ViewCtx): any
	local list = ctx.visible or ctx.list
	local counts = Top.counts(list, Top.background(ctx, list))
	local ui = ctx.ui
	local agents = ui.view ~= "projects"
	local cur: string? = if agents then ui.lane else nil
	local pair = if cur == "idle" then { "idle", "needs" } else { "needs", "working" }
	local kids: { any } = {}
	for _, lane in pair do
		local on = cur == lane
		-- Cards on their way out no longer count (Model.settled_count).
		local n = if list ~= nil then Model.settled_count(ctx, list, lane :: C.Lane, counts[lane]) else counts[lane]
		local up = ctx.bumped ~= nil and ctx.bumped[lane] == true
		local place = if on and list ~= nil and #(list.crews or {}) == 0 then Carousel.place(ctx, lane :: C.Lane) else nil
		local at = if place ~= nil and list ~= nil then Model.settled_place(ctx, list, lane :: C.Lane, place) else nil
		local class = "ar-row-half is-" .. lane .. (if on then " is-on" else "") .. (if n == 0 then " is-zero" elseif lane == "needs" then " is-hot" else "") .. Snooze.lane_class(ctx, lane)
		table.insert(kids, U.div(class, {
			if on then U.text("ar-row-l", SHORT[lane], "l") else lane_mark(lane, n),
			U.text("ar-row-n" .. (if up then " is-up" else "") .. (if on then Carousel.tick(ctx, lane) else ""), (if at ~= nil then tostring(at) .. "/" else "") .. tostring(n), "n" .. (if up then tostring(n) else "")),
		}, lane))
	end
	local next_lane = if cur == "needs" then "working" else "needs"
	-- Its hold: the agents you left, then the lanes no tap reaches. Tern opens
	-- the sheet's menu above the row and keeps the order given, so the lanes
	-- come last, nearest the thumb, and the agents run oldest to newest, the
	-- newest right above them (user, 2026-11-11: "current items near the
	-- thumb, agents list above it"). An agent a tier's row already opens is
	-- left out.
	local lanes = Row.lane_rows(ctx, counts, cur)
	local held: { [string]: boolean } = {}
	for _, row in lanes do
		held[row.id] = true
	end
	local left = Row.left(ctx)
	local hold: { any } = {}
	for i = #left, 1, -1 do
		if not held[left[i].id] then
			table.insert(hold, left[i])
		end
	end
	for _, row in lanes do
		table.insert(hold, row)
	end
	return U.el("button", {
		key = "lane",
		class = "ar-row-lane ar-row-lt" .. (if not agents then " is-off" else ""),
		title = (if agents then "Show " .. (if next_lane == "working" then "working" else "needs you") else "Back to the agents") .. (if #hold > 0 then " · touch and hold for " .. (if #left > 0 then "the agents you left and idle" else "idle") else ""),
		attrs = { ["aria-label"] = if agents then "Lanes: show " .. (if next_lane == "working" then "working" else "needs you") else "Agents" },
		actions = { click = if agents then "lane=" .. next_lane else "view-agents", hold = if #hold > 0 then hold else nil },
	}, kids)
end

-- The view switch --------------------------------------------------------------------

-- Its hold: what the header and its settings icon offer and the row has no
-- room for: the note's windows (a closed one's row finds its agents),
-- settings and the restart review of agents on an older omp.
function Row.view_rows(ctx: C.ViewCtx): { any }
	local rows: { any } = {}
	for _, w in Top.note_windows(ctx) do
		if w.closed then
			table.insert(rows, { id = "find-window=" .. w.window, label = Top.window_name(w.window) .. " is closed: " .. need_words(w.needs), icon = "bell" })
		else
			table.insert(rows, { id = "row-note", label = "Window " .. tostring(w.window) .. ": " .. need_words(w.needs), icon = "bell" })
		end
	end
	table.insert(rows, { id = "sheet-settings", label = "Settings", icon = "sliders" })
	local list = ctx.list
	if list ~= nil and list.facts.outdated > 0 then
		table.insert(rows, { id = "sheet-restart", label = "Restart older omp", icon = "download", detail = tostring(list.facts.outdated) })
	end
	local other = if ctx.settings.thumb == "left" then "right" else "left"
	table.insert(rows, { id = "row-thumb=" .. other, label = (if other == "right" then "Right" else "Left") .. " thumb", icon = "arrow-" .. other })
	if ctx.ui.view == "projects" then
		for _, layer in Top.layer_list(ctx) do
			table.insert(rows, { id = "layer=" .. layer.name, label = layer.label, icon = layer.icon, detail = if layer.on then "On" else "Off" })
		end
	end
	return rows
end

local function view_switch(ctx: C.ViewCtx): any
	local projects = ctx.ui.view == "projects"
	local others = Top.note(ctx) ~= nil
	return U.el("button", {
		key = "views",
		class = "ar-row-btn ar-row-views" .. (if others then " has-dot" else ""),
		title = (if projects then "Agents (1)" else "Projects (2)") .. " · touch and hold for settings and the thumb side",
		attrs = { ["aria-label"] = if projects then "Agents" else "Projects" },
		actions = { click = if projects then "view-agents" else "view-projects", hold = Row.view_rows(ctx) },
	}, { U.icon(if projects then "users" else "folder") })
end

-- The projects toggle (dev/composable-projects-view.md; user, 2026-11-20:
-- "the projects and agents toggles stick to their respective sides"): on the
-- view switch's side, as the lane toggle is on the other, and it works as
-- the lane toggle does ("so it doesn't matter which side you click it will
-- always toggle"): one button with two halves, cards by project and cards by
-- layer. In Projects the shown pivot is lit and a tap anywhere switches to
-- the other; from Agents nothing is lit and a tap opens Projects as it was
-- left. It holds the view switch's hold.
local function projects_toggle(ctx: C.ViewCtx): any
	local projects = ctx.ui.view == "projects"
	local current = require("./v_projects").pivot(ctx)
	local other = if current == "layer" then "project" else "layer"
	local kids: { any } = {}
	-- The lit half shows its word, the other its icon, as the lane toggle does.
	for _, p in Top.PIVOTS do
		local on = projects and current == p.id
		table.insert(kids, U.div("ar-row-half is-pivot" .. (if on then " is-on" else ""), { if on then U.text("ar-row-l", p.label, "l") else U.icon(p.icon) }, p.id))
	end
	local act = if projects then "pivot=" .. other else "pivot=" .. current
	local title = if projects then (if other == "layer" then "Cards by layer" else "Cards by project") else "Projects"
	return U.el("button", {
		key = "views",
		class = "ar-row-lane ar-row-lt ar-row-pt" .. (if not projects then " is-off" else "") .. (if Top.note(ctx) ~= nil then " has-dot" else ""),
		title = title .. " · touch and hold for settings and the thumb side",
		attrs = { ["aria-label"] = title },
		actions = { click = act, hold = Row.view_rows(ctx) },
	}, kids)
end

-- Find ---------------------------------------------------------------------------------

-- A field of the row: closed, it lies over its control, so the tap lands on
-- the field and raises the keyboard (phone.md); open, it is the field.
local function field(text: string, cursor: number, placeholder: string, closed: boolean): any
	return U.div("ar-row-field" .. (if closed then " is-closed" else ""), {
		U.node("input", { key = "editor", text = text, cursor = cursor, placeholder = placeholder }),
	}, "field")
end

-- Find's closed sessions (0.134.0; design C of prototype/closed-find, the user,
-- 2026-11-16): a chip in the open field, before ×, while closed sessions
-- match. Off it says how many ("+6 closed"; the phone drops the word, so no
-- new row); on, lit ("6 closed"), the lanes' History section and the project
-- cards show them. It turns on by itself when nothing live matches
-- (lib/search.luau). Its tap keeps the keyboard up.
local function closed_chip(ctx: C.ViewCtx): any?
	local closed = ctx.closed
	if closed == nil or #closed.all == 0 then
		return nil
	end
	local n = tostring(#closed.all)
	local title = if closed.on
		then n .. " closed sessions shown" .. (if closed.auto then " (nothing live matches)" else "") .. ": tap to hide"
		else "Show " .. n .. " closed sessions that match"
	return U.keep_tap(U.el("button", {
		key = "closed",
		class = "ar-row-closed" .. (if closed.on then " is-lit" else ""),
		title = title,
		attrs = { ["aria-label"] = (if closed.on then "Hide " else "Show ") .. n .. " closed sessions", ["aria-pressed"] = tostring(closed.on) },
	}, {
		U.icon("history"),
		U.text("ar-row-closed-n", (if closed.on then "" else "+") .. n, "n"),
		U.text("ar-row-closed-l", "closed", "l"),
	}), "closed-toggle")
end

-- The pill: closed, a magnifier, and on the Mac the hint that names both
-- jobs (user, 2026-11-11: "find/filter"); the phone draws the magnifier
-- alone in a round button (0.98.0; user, 2026-11-12: icons "might look
-- better than text"). A filter shows as a funnel and its text with its ×.
-- Open: the field alone, its × keeps the keyboard up.
local function find_pill(ctx: C.ViewCtx, open: boolean): any
	local ui = ctx.ui
	local buf = Search.buffer(ui)
	local active = Search.active(ui)
	local kids: { any } = {}
	local scope = FocusControls.scope(ctx)
	if scope ~= nil then table.insert(kids, scope) end
	if not open then
		local look: { any } = { U.icon(if active then "funnel" else "search") }
		-- With closed sessions shown, a history mark after the funnel.
		if active and ctx.closed ~= nil and ctx.closed.on then
			table.insert(look, U.div("ar-row-hist", { U.icon("history") }, "hist"))
		end
		table.insert(look, U.text("ar-row-ph" .. (if active then " is-q" else ""), if active then buf.text else "Find/filter", "t"))
		table.insert(kids, U.div("ar-row-look", look, "look"))
	end
	-- The Mac's closed pill shows its key (CSS hides it on a narrow screen).
	local cap = if not open and not active then Card.key("search", "views") else nil
	if cap ~= nil then
		table.insert(kids, U.div("ar-row-wk", { U.keycap(cap) }, "wk"))
	end
	table.insert(kids, field(buf.text, TextEdit.cursor16(buf), if open then "find/filter" else "", not open))
	local chip = if open and active then closed_chip(ctx) else nil
	if chip ~= nil then table.insert(kids, chip) end
	if open and buf.text ~= "" then
		table.insert(kids, U.keep_tap(U.ibutton("x", "x", "Clear the text", "row-clear", "ar-row-x"), "row-clear"))
	elseif not open and active then
		table.insert(kids, U.ibutton("x", "x", "Clear the search (esc)", "search-clear", "ar-row-x"))
	end
	table.insert(kids, FocusControls.panel(ctx))
	return U.div("ar-row-find" .. (if open then " is-open" else "") .. (if active then " is-active" else "") .. (if scope ~= nil then " has-focus" else ""), kids, "find")
end

-- New ----------------------------------------------------------------------------------

-- ＋, closed: the form's search field over the button (NewAgent.ROW; its
-- focus opens the form, roster.luau `on_focus`), and no click of its own (a
-- mouse click would fire both). The Mac shows its word and key too.
local function plus(): any
	local kids: { any } = { U.icon("plus"), U.text("ar-row-wl", "New agent", "wl") }
	local cap = Card.key("sheet-new", "agents")
	if cap ~= nil then
		table.insert(kids, U.div("ar-row-wk", { U.keycap(cap) }, "wk"))
	end
	table.insert(kids, field("", 0, "", true))
	return U.el("button", {
		key = "new",
		class = "ar-row-btn ar-row-new",
		title = "Start an agent (n)",
		attrs = { ["aria-label"] = "Start an agent" },
	}, kids)
end

-- Undo ---------------------------------------------------------------------------------

-- The ring that runs out over the undo time, clockwise from the top: two half
-- discs in the spent colour, the left one turning, and a mask that hides it
-- until it passes the bottom (Tern's CSS animates no conic angle).
local function ring_button(key: string, act: string, label: string, u: any): any
	local kids: { any } = {
		U.el("span", { key = "dial" .. u.gen, class = "ar-un-dial" }, {
			U.el("span", { key = "s", class = "ar-un-rs" }),
			U.el("span", { key = "f", class = "ar-un-rf" }),
			U.el("span", { key = "m", class = "ar-un-rm" }),
		}),
		U.el("span", { key = "face", class = "ar-un-face" }, { U.icon("undo") }),
	}
	if u.count > 1 then
		table.insert(kids, U.text("ar-un-n", tostring(u.count), "n"))
	end
	return U.el("button", { key = key, class = "ar-un-ring", title = label, attrs = { ["aria-label"] = label }, actions = { click = act } }, kids)
end

-- ＋ and, while a close waits (ctx.undo), its Undo, in one box (`plus`;
-- top.css): the ring in ＋'s place (`undo3`), then the gap (`undo`: the ring
-- or the pill), then ＋. The box shows the first or the other two by its
-- own width, and the gap the ring or the pill by its own, so the step
-- follows the room the row leaves, however wide the lane toggle is. The
-- form's field at step 1 takes ＋'s place in the same box (`new_row`), so
-- the field keeps its path (NewAgent.ROW) and the keyboard stays up.
local function plus_box(ctx: C.ViewCtx): any
	local u = ctx.undo
	if u == nil then
		return U.div("ar-row-plus", { plus() }, "plus")
	end
	local act = "close-undo=" .. u.pane
	local label = "Undo the close of " .. u.title .. (if u.count > 1 then string.format(" (%d wait; each takes the newest back)", u.count) else "") .. " (u)"
	local pill: { any } = { U.icon("undo"), U.text("ar-un-l", "Undo", "l"), U.text("ar-un-t", u.title, "t") }
	if u.count > 1 then
		table.insert(pill, U.text("ar-un-n", tostring(u.count), "n"))
	end
	table.insert(pill, U.el("span", { key = "drain" .. u.gen, class = "ar-un-drain" }))
	return U.div("ar-row-plus has-undo", {
		U.div("ar-row-undo3", { ring_button("ring", act, label, u) }, "undo3"),
		U.div("ar-row-undo", {
			ring_button("ring", act, label, u),
			U.el("button", { key = "pill", class = "ar-un-pill", title = label, attrs = { ["aria-label"] = label }, actions = { click = act } }, pill),
		}, "undo"),
		plus(),
	}, "plus")
end

-- The form at step 1 on a narrow screen (`row`): ‹, then the same field, the
-- project search or a new project's name, which ⟶ takes on to the message.
-- The × and ⟶ carry fields, so their taps keep the keyboard up.
local function new_row(sheet: C.Sheet): { any }
	local extra = Route.extra(sheet)
	local naming = extra.naming == true
	local buf = extra.filter
	local kids: { any } = {
		U.el("button", {
			key = "back",
			class = "ar-row-btn",
			title = if naming then "Back to the projects (esc)" else "Close (esc)",
			attrs = { ["aria-label"] = if naming then "Back to the projects" else "Close" },
			actions = { click = if naming then "new-name-off" else "sheet-cancel" },
		}, { U.icon("arrow-left") }),
	}
	local inner: { any } = { field(buf.text, TextEdit.cursor16(buf), if naming then (require("./areas_editor").placeholder(sheet) or "Name the new project") else "Find a project", false) }
	if not naming and buf.text ~= "" then
		table.insert(inner, U.keep_tap(U.ibutton("x", "x", "Clear the text", "new-filter-clear", "ar-row-x"), "new-filter-clear"))
	end
	table.insert(kids, U.div("ar-row-plus", { U.div("ar-row-find is-open" .. (if buf.text ~= "" then " is-active" else ""), inner, "new") }, "plus"))
	if naming then
		local named = NewFolder.resolve(buf.text, extra.root or NewFolder.DEFAULT_ROOT) ~= nil
		table.insert(kids, U.keep_tap(U.el("button", {
			key = "next",
			class = "ar-row-btn" .. (if named then " is-on" else ""),
			title = "Next: the message (⏎)",
			attrs = { ["aria-label"] = "Next" },
			actions = { click = "new-next" },
		}, { U.icon("arrow-right") }), "new-next"))
	end
	return kids
end

-- The Mac's view tabs: a segmented control in the lane toggle's look, each
-- half with its key cap, its view and its count.
local function view_tabs(ctx: C.ViewCtx): any
	local list = ctx.list
	local kids: { any } = {}
	for _, v in { { id = "agents", act = "view-agents" }, { id = "projects", act = "view-projects" } } do
		local inner: { any } = {}
		local cap = Card.key(v.act, "views")
		if cap ~= nil then
			table.insert(inner, U.keycap(cap))
		end
		table.insert(inner, U.text("ar-row-l", if v.id == "agents" then "Agents" else "Projects", "l"))
		if list ~= nil then
			-- With `all_windows` on, the closed windows' agents count too.
			local agents = #list.agents + (if ctx.settings.all_windows then #(list.background or {}) else 0)
			table.insert(inner, U.text("ar-row-n", tostring(if v.id == "agents" then agents else list.facts.projects), "n"))
		end
		local node = U.el("button", {
			key = v.id,
			class = "ar-row-half ar-row-tab" .. (if ctx.ui.view == v.id then " is-on" else ""),
			title = if v.id == "agents" then "Agents" else "Projects",
			actions = { click = v.act },
		}, inner)
		table.insert(kids, if ctx.ui.search_open then U.keep_tap(node, v.act) else node)
	end
	return U.div("ar-row-lane ar-row-tabs", kids, "tabs")
end

-- The row ----------------------------------------------------------------------------

-- `main.app.row`, after the new-agent form. Every control of both sets, in
-- one order; top.css shows the Mac's on a wide window and the phone's on a
-- narrow one. The search open makes the phone's row ‹ and the field (the
-- Mac keeps its other controls), and so does the form at step 1 (`row`).
function Row.render(ctx: C.ViewCtx): any
	local ui = ctx.ui
	local sheet = ui.sheet
	if sheet ~= nil and sheet.kind == "new" and Route.extra(sheet).row == true and (Route.extra(sheet).step or 1) == 1 then
		return U.div("ar-row is-open", new_row(sheet), "row")
	end
	local open = ui.search_open == true
	local kids: { any } = {}
	if open then
		table.insert(kids, U.el("button", {
			key = "back",
			class = "ar-row-btn ar-row-back",
			title = "Done: close the keyboard, keep the search (⏎)",
			attrs = { ["aria-label"] = "Done" },
			actions = { click = "row-back" },
		}, { U.icon("arrow-left") }))
	end
	-- PROTOTYPE (layer cards): the projects toggle takes the view switch's
	-- place, so each view's toggle keeps its own side.
	table.insert(kids, if require("../prototype/layer-cards/proto").toggle() then projects_toggle(ctx) else view_switch(ctx))
	table.insert(kids, view_tabs(ctx))
	table.insert(kids, find_pill(ctx, open))
	if ui.view == "projects" then
		table.insert(kids, Top.layers(ctx))
	end
	table.insert(kids, U.div("ar-fill ar-row-fill", {}, "fill"))
	table.insert(kids, plus_box(ctx))
	table.insert(kids, lane_toggle(ctx))
	table.insert(kids, U.ibutton("cfg", "sliders", "Settings (,)", "sheet-settings", "ar-row-btn ar-row-cfg"))
	local idle = not open and not Search.active(ui)
	return U.div("ar-row" .. (if open then " is-open" else "") .. (if idle then " is-find-idle" else ""), kids, "row")
end

return Row
