--!strict
-- The first-run tour (0.262.0; user, 2026-11-26: design A of
-- prototype/hints "with the tour"; its engine is the Spotlight design he
-- chose on 2026-11-16, prototype/onboarding). Six steps over the real
-- roster: the three lanes, the open card, its cache line (0.265.0), find,
-- a new agent, and on the Mac
-- where the keys live (so the dock need not show the base keys for good,
-- lib/hints.luau), on a touch layout the projects toggle and its hold
-- (0.264.0; the user: "the tour isn't meant to be just about keys"). The Mac
-- steps name keys, the touch steps taps and holds on the foot row's
-- controls; there the card sits above the row (`ar-tour-ph`).
--
-- It decorates the finished view tree (tern.ui nodes are mutable `{ k, p, c }`
-- tables; skill ui-engine.md, "Anchored callouts"): the target gets a ring,
-- the target and the card's anchor lift over a scrim on `.ar-app`, and the
-- anchor's other children dim. Nothing between them and `.ar-app` makes a
-- stacking context, and the card sits in an anchor that does not scroll.
-- The dock is its own region, out of the scrim's reach: it dims itself
-- (`is-toured`, lib/v_dock.luau), but for the last step, which points at it.
--
-- → and ⏎ go on, ← goes back; esc, Skip tour and Done end it and set kv
-- `tour_seen` (Kv.shared: the block can run in the daemon and the app), so
-- it never starts by itself again, in any window. Show the tour (the keys
-- sheet on the Mac, the projects toggle's hold on a touch layout) starts it
-- again (Tour.restart). The tour waits, drawing nothing
-- and taking no key, while a sheet, form, field, find, page or popover
-- holds the roster or another view is up; while its card shows, every
-- other plain key waits.
local Kv = require("./kv")
local Model = require("./model")
local Pop = require("./pop")
local U = require("./ui")

local Tour = {}

Tour.KEY = "tour_seen"
-- A new version shows the tour again to everyone who saw an older one.
local VERSION = 1

-- A body is a list of words and `{ cap }` keys.
type Step = { title: string, body: { any } }

-- The cache line, the same words on every device.
local CACHE: Step = { title = "Cache line", body = {
	"The line along the open card's top drains as the prompt cache ages and turns red in its last quarter. Once it is cold, the next reply makes the model reread the whole context. Needs you puts the soonest deadline first.",
} }

-- A phone's open card: a tap on it jumps to the agent on the Mac, not on
-- the phone (user, 2026-11-26: "doesn't work on mobile"), so no jump here.
local TOUCH: { Step } = {
	{ title = "Three lanes", body = {
		"Needs you: agents waiting for you. Working: turns in progress. Idle: the rest. Tap the lane toggle to switch lanes; touch and hold for Idle and agents you recently left.",
	} },
	{ title = "Open card", body = {
		"It shows the last turn. Tap its header to fold it, or the header above or below to switch cards. Touch and hold the card for more actions.",
	} },
	CACHE,
	{ title = "Find", body = { "Find filters cards by agent or project as you type." } },
	{ title = "New agent", body = { "Tap ＋ to start an agent in a project you choose." } },
	{ title = "Projects and settings", body = {
		"The projects toggle shows projects. Touch and hold it for Settings, the side the controls sit on, and this tour.",
	} },
}

-- Where each step's card sits (tour.css `ar-tour-s1` … `-s5`): the cache
-- step's beside the lane, as the open card's.
local PLACE = { 1, 2, 2, 3, 4, 5 }

local function steps(mode: string?, touch: boolean): { Step }
	if touch then
		return TOUCH
	end
	local last: Step = if mode == "off"
		then { title = "Hints off", body = {
			"Button tooltips show their keys. ", { "?" }, " lists every key.",
		} }
		elseif mode == "always" then { title = "Key hints", body = {
			"The line under this row shows the keys for what you are doing. ", { "?" }, " lists every key.",
		} }
		else { title = "Key hints", body = {
			"The line under this row shows the keys for what you are doing. Each hint goes after three uses of its key; new sheets and fields show their own. ",
			{ "?" }, " lists every key.",
		} }
	return {
		{ title = "Three lanes", body = {
			"Needs you: agents waiting for you. Working: turns in progress. Idle: the rest. ",
			{ "h" }, { "l" }, " switch lanes; ", { "j" }, { "k" }, " move between cards.",
		} },
		{ title = "Open card", body = {
			"It shows the last turn. ", { "⏎" }, " jumps to the agent's pane; ",
			{ "esc" }, " closes the card; ", { "x" }, " closes the agent.",
		} },
		CACHE,
		{ title = "Find", body = {
			{ "/" }, " finds agents or projects as you type. Use the eye to choose which areas appear.",
		} },
		{ title = "New agent", body = {
			{ "n" }, " starts an agent in a project you choose.",
		} },
		last,
	}
end

-- `forced`: Start over in this roster, whatever kv says. `drawn`: the last
-- render drew the card, so the tour may take keys.
type State = { step: number, on: boolean, placed: number, forced: boolean, drawn: boolean }

local states: { [any]: State } = setmetatable({}, { __mode = "k" }) :: any

local function seen(): boolean
	local ok, v = pcall(function() return tern.kv.get(Tour.KEY) end)
	return ok and v == VERSION
end

local function state(ui: any): State
	local s = states[ui]
	if s == nil then
		s = { step = 1, on = true, placed = 0, forced = false, drawn = false }
		states[ui] = s
	end
	return s
end

-- Whether the tour still runs here: not ended, nor ended in another window
-- (kv, read each time).
local function live(_ui: any, s: State): boolean
	return s.on and (s.forced or not seen())
end

-- Whether nothing else holds the roster: the tour waits while a sheet, a
-- form, find, a field, a project's page, the view menu, a popover or a
-- marked request's pop-out is up, and outside the agents view. It never
-- closes them: a form restored after a reload keeps its text (review of
-- 0.262.0). The cold choices take their keys before it (roster.luau).
local function free(ui: any): boolean
	return ui.view == "agents" and ui.sheet == nil and ui.search_open ~= true and ui.editing == nil
		and ui.page == nil and ui.layers_open ~= true and ui.leaving == nil and ui.ask_pop == nil
		and Pop.open_kind(ui) == nil
end

-- Start over: from the first step in this roster, whatever kv says; other
-- windows that saw it keep it ended.
function Tour.restart(ui: any)
	states[ui] = { step = 1, on = true, placed = 0, forced = true, drawn = false }
end

local function finish(s: State)
	s.on, s.forced, s.drawn = false, false, false
	pcall(Kv.shared, tern, Tour.KEY, VERSION)
end

local function go(s: State, n: number)
	if n > #PLACE then
		finish(s)
		return
	end
	s.step, s.placed = math.max(1, n), 0
end

-- Puts the roster where the step can point, once per step while nothing
-- else holds it: the needs lane, its first card open from step 2. Returns
-- that card when the tour opened it, so roster.luau brings it to its lane's
-- top; a card it only keeps open stays where it is. Opened in place, a card
-- kept the lane's old scroll, so on the phone its header and last turn sat
-- above the screen or under the tour's card (user, 2026-11-28: "it jumps
-- the scrollback position and obscures it"). roster.luau calls it before it
-- draws.
function Tour.prepare(roster: any): any?
	local ui = roster.ui
	local s = state(ui)
	if not live(ui, s) or not free(ui) or s.placed == s.step or roster.list == nil then
		return nil
	end
	ui.lane = "needs"
	local first = Model.lane(roster.list, "needs")[1]
	local before = ui.open
	ui.open = if s.step == 1 or first == nil then nil else first.pane
	if first ~= nil then
		ui.cursor.needs = first.pane
	end
	s.placed = s.step
	return if ui.open ~= nil and ui.open ~= before then first else nil
end

-- The card's buttons (`tour-next`, `tour-back`, `tour-end`).
function Tour.act(ui: any, act: string): boolean
	if string.sub(act, 1, 5) ~= "tour-" then
		return false
	end
	local s = state(ui)
	if act == "tour-end" then
		finish(s)
	elseif act == "tour-next" then
		go(s, s.step + 1)
	elseif act == "tour-back" then
		go(s, s.step - 1)
	end
	return true
end

-- While its card shows the tour has the plain keys: → ⏎ on, ← back, esc
-- ends it. A field, a sheet or a popover keeps its own (`free`).
function Tour.key(ui: any, key: any): boolean
	local s = state(ui)
	if not s.drawn or not live(ui, s) or not free(ui) or type(key) ~= "table" then
		return false
	end
	if key.meta or key.ctrl or key.alt then
		return false -- Tern's chords and the global ones
	end
	local name = key.name
	if name == "escape" or name == "esc" then
		finish(s)
	elseif name == "right" or name == "enter" then
		go(s, s.step + 1)
	elseif name == "left" then
		go(s, s.step - 1)
	end
	return true
end

-- Whether the dock dims: while the card shows, but for the last step,
-- which points at it.
function Tour.dims(ui: any): boolean
	local s = state(ui)
	return s.drawn and live(ui, s) and s.step < #PLACE
end

local function has(node: any, class: string): boolean
	return type(node) == "table" and node.p ~= nil
		and string.find(" " .. (node.p.class or "") .. " ", " " .. class .. " ", 1, true) ~= nil
end

local function find(node: any, class: string, also: string?): any
	if has(node, class) and (also == nil or has(node, also)) then
		return node
	end
	for _, child in node.c or {} do
		local hit = find(child, class, also)
		if hit ~= nil then
			return hit
		end
	end
	return nil
end

local function add(node: any, class: string)
	node.p = node.p or {}
	node.p.class = (node.p.class or "") .. " " .. class
end

local function body(parts: { any }): any
	local kids: { any } = {}
	for i, part in parts do
		if type(part) == "string" then
			table.insert(kids, U.text("", part, "w" .. i))
		else
			table.insert(kids, U.node("kbd", { key = "k" .. i, keys = part }))
		end
	end
	return U.div("ar-tour-b", kids, "body")
end

-- Marks the target's ancestors (`ar-tour-p`), so its anchor dims only the
-- branches that do not hold it.
local function path(node: any, target: any): boolean
	if node == target then
		return true
	end
	for _, child in node.c or {} do
		if path(child, target) then
			add(node, "ar-tour-p")
			return true
		end
	end
	return false
end

-- `inside`: no room beside the open card (Needs you alone fills the lanes,
-- or there is no such lane): the card sits low inside its anchor. `touch`:
-- the touch steps, the card above the foot row.
local function card(s: State, mode: string?, inside: boolean, touch: boolean): any
	local all = steps(mode, touch)
	local step = all[s.step]
	local dots: { any } = {}
	for i = 1, #all do
		table.insert(dots, U.el("span", { key = "d" .. i, class = if i == s.step then "is-on" else nil }))
	end
	return U.div("ar-tour-card ar-tour-s" .. PLACE[s.step] .. (if inside then " ar-tour-in" elseif touch then " ar-tour-ph" else ""), {
		U.div("ar-tour-top", { U.text("ar-tour-title", step.title, "title"), U.button("skip", "Skip tour", "tour-end") }, "top"),
		body(step.body),
		U.div("ar-tour-foot", {
			U.div("ar-tour-dots", dots, "dots"),
			U.button("back", "Back", "tour-back", { class = if s.step == 1 then "is-off" else nil }),
			U.button("next", if s.step == #all then "Done" else "Next", "tour-next", { class = "is-primary" }),
		}, "foot"),
	}, "tour")
end

-- The foot row's control with `class` and without `but` (a touch layout
-- shows the row's phone set: the projects toggle, find, ＋, the lane toggle).
local function control(row: any, class: string, but: string?): any
	for _, child in row.c or {} do
		if has(child, class) and (but == nil or not has(child, but)) then
			return child
		end
	end
	return nil
end

-- Marks `app` (the `.ar-app` node) for the step and adds the scrim and the card.
function Tour.decorate(app: any, ui: any, mode: string?)
	local s = state(ui)
	s.drawn = false
	if not live(ui, s) or not free(ui) then
		return
	end
	local lanes, row = find(app, "ar-lanes"), find(app, "ar-row")
	if lanes == nil or row == nil then
		return
	end
	local needs = find(lanes, "ar-lane", "is-needs")
	local open = if needs ~= nil then find(needs, "ar-card", "is-open") else nil
	local touch = ui.return_touch == true
	local targets: { any } = {
		if touch then control(row, "ar-row-lt", "ar-row-pt") or lanes else lanes,
		-- A phone's open card sits in the lane's carousel, which a lifted
		-- card cannot leave: the lane is the target there.
		if touch then needs or lanes else open or needs or lanes,
		(if open ~= nil then find(open, "ar-card-cache") else nil) or open or needs or lanes,
		find(row, "ar-row-find") or row,
		find(row, "ar-row-plus") or row,
		if touch then control(row, "ar-row-pt") or row else row,
	}
	-- Find and ＋ hold their own cards, so the arrow meets them at any width.
	-- A touch layout's card sits in the app, above the row, for every step;
	-- the cache line lifts with its lane (the carousel holds it there).
	local anchors: { any } = if touch then { targets[1], targets[2], needs or lanes, targets[4], targets[5], targets[6] }
		else { lanes, needs or lanes, needs or lanes, targets[4], targets[5], row }
	local target, anchor = targets[s.step], anchors[s.step]
	add(app, "ar-tour")
	add(target, "ar-tour-t")
	add(anchor, "ar-tour-at")
	path(app, target)
	app.c = app.c or {}
	table.insert(app.c, U.div("ar-tour-scrim", {}, "tour-scrim"))
	local holder = if touch then app else anchor
	holder.c = holder.c or {}
	table.insert(holder.c, card(s, mode, not touch and (s.step == 2 or s.step == 3) and (needs == nil or has(lanes, "n-1")), touch))
	s.drawn = true
end

return Tour
