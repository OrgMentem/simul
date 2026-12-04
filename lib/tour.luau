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
-- → and ⏎ go on, ← goes back; esc, Skip tour and Done end it. Each layout
-- has its own tour and its own kv key (`tour_seen` on the Mac,
-- `tour_seen_touch` on a touch layout; Kv.shared: the block can run in the
-- daemon and the app), so neither starts by itself again, in any window
-- (2026-11-29: with one key, the phone's taps and holds went untaught once
-- the Mac's tour was seen, and the phone needs the Mac first). A layout
-- whose tour comes after the other's shows only its `delta` steps, the
-- ones the other tour did not teach. The phone and the Mac show one pane,
-- so the layout follows the client that holds it, and a switch starts that
-- layout's tour from its first step. Show the tour (the keys sheet on the
-- Mac, the projects toggle's hold on a touch layout) starts this layout's
-- whole tour again (Tour.restart). The tour waits, drawing nothing
-- and taking no key, while a sheet, form, field, find, page or popover
-- holds the roster or another view is up; while its card shows, every
-- other plain key waits.
local Kv = require("./kv")
local Model = require("./model")
local Pop = require("./pop")
local U = require("./ui")

local Tour = {}

-- Each layout's seen key.
local KEYS = { desk = "tour_seen", touch = "tour_seen_touch" }
-- A new version shows the tour again to everyone who saw an older one.
local VERSION = 1

-- A body is a list of words, `{ cap }` keys and `{ icon = name }`, a
-- control's own icon in the line (tour.css `.ar-tour-ic`). `delta`: the step teaches
-- what the other layout's tour does not, so it also shows in the short tour
-- a layout gets after the other one's.
type Step = { title: string, body: { any }, delta: boolean? }

-- The cache line, the same words on every device.
local CACHE: Step = { title = "Cache line", body = {
	"When a line appears at the top of the card, it shows how long the model can reuse its saved input. Red means little time remains. After that, your next message can cost more. Needs you gives priority to agents whose cache is close to expiring.",
} }

-- A phone's open card: a tap on it jumps to the agent on the Mac, not on
-- the phone (user, 2026-11-26: "doesn't work on mobile"), so no jump here.
local TOUCH: { Step } = {
	{ title = "Three lanes", delta = true, body = {
		"Needs you: agents that need your attention. Working: agents at work. Idle: other agents. Tap this button to switch between Needs you and Working. Touch and hold to see Idle or recent agents when available.",
	} },
	{ title = "Open card", delta = true, body = {
		"An open card shows the latest activity. Tap the top of the card to close it. Tap the top of another card to open it. Touch and hold the card header for more actions.",
	} },
	CACHE,
	{ title = "Find", body = { "Tap ", { icon = "search" }, " and type an agent name, project name, or folder path. Results update as you type." } },
	{ title = "New agent", body = { "Tap ", { icon = "plus" }, " to choose a project for a new agent." } },
	{ title = "Projects and settings", delta = true, body = {
		"Tap this button to open Projects. Touch and hold it to open Settings, move the controls to the other side, or show the tour again.",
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
		then { title = "Hints off", delta = true, body = {
			"Point at a button to see its shortcut, if it has one. Press ", { "?" }, " to see the shortcut list.",
		} }
		elseif mode == "always" then { title = "Key hints", delta = true, body = {
			"Look below this row for shortcuts you can use. Press ", { "?" }, " to see the shortcut list.",
		} }
		else { title = "Key hints", delta = true, body = {
			"Look below this row for shortcuts you can use. Hints disappear as you learn the shortcuts. Forms and text fields can show different hints. Press ",
			{ "?" }, " to see the shortcut list.",
		} }
	return {
		{ title = "Three lanes", delta = true, body = {
			"Shortcuts work after the tour. Needs you: agents that need your attention. Working: agents at work. Idle: other agents. Use ",
			{ "h" }, " or ", { "l" }, " to switch lanes. Use ", { "j" }, " or ", { "k" }, " to move between cards.",
		} },
		{ title = "Open card", delta = true, body = {
			"An open card shows the latest activity. Use ", { "⏎" }, " to go to the agent or ",
			{ "esc" }, " to close the card. Press ", { "x" }, " to close the agent. If the agent is working, Simul asks first.",
		} },
		CACHE,
		{ title = "Find", delta = true, body = {
			"Press ", { "/" }, " to open Find. Type an agent name, project name, or folder path. Select ", { icon = "eye" }, " to choose which spheres to show.",
		} },
		{ title = "New agent", delta = true, body = {
			"Press ", { "n" }, " to choose a project for a new agent.",
		} },
		last,
	}
end

-- `layout`: "desk" or "touch", whose steps run. `order`: the indexes of the
-- steps this tour shows in that layout's list (all, or its delta steps),
-- chosen when its first card is about to show (`order`); `step` is a place
-- in it. `ended`: the layouts whose tour ended in this roster. `forced`:
-- Show the tour in this roster, whatever kv says. `drawn`: the last render
-- drew the card, so the tour may take keys.
type State = {
	layout: string, order: { number }?, step: number, placed: number, drawn: boolean,
	ended: { [string]: boolean }, forced: { [string]: boolean },
}

local states: { [any]: State } = setmetatable({}, { __mode = "k" }) :: any

local function seen(layout: string): boolean
	local ok, v = pcall(function() return tern.kv.get(KEYS[layout]) end)
	return ok and v == VERSION
end

-- From the first step of `layout`'s tour; its steps are chosen later.
local function begin(s: State, layout: string)
	s.layout, s.order, s.step, s.placed, s.drawn = layout, nil, 1, 0, false
end

-- The tour's steps: every step, but only the delta steps once the other
-- layout's tour was seen, unless Show the tour asked. Chosen when the first
-- card is about to show, not when the roster first drew (it may wait in
-- Projects while another window ends the other tour), then kept.
local function order(s: State): { number }
	local have = s.order
	if have ~= nil then
		return have
	end
	local full = s.forced[s.layout] == true or not seen(if s.layout == "touch" then "desk" else "touch")
	local list: { number } = {}
	for i, step in steps(nil, s.layout == "touch") do
		if full or step.delta == true then
			table.insert(list, i)
		end
	end
	s.order = list
	return list
end

-- This roster's tour, on the layout of the client that holds the pane.
local function state(ui: any): State
	local layout = if ui.return_touch == true then "touch" else "desk"
	local s = states[ui]
	if s == nil then
		local made: State = { layout = layout, step = 1, placed = 0, drawn = false, ended = {}, forced = {} }
		states[ui] = made
		return made
	end
	if s.layout ~= layout then
		begin(s, layout)
	end
	return s
end

-- The step's index in its layout's list (`PLACE`, the targets).
local function index(s: State): number
	return order(s)[s.step]
end

-- Whether the tour still runs here: not ended, nor ended in another window
-- (kv, read each time).
local function live(s: State): boolean
	return not s.ended[s.layout] and (s.forced[s.layout] == true or not seen(s.layout))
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

-- Show the tour: this layout's whole tour from its first step, whatever kv
-- says; other windows that saw it keep it ended.
function Tour.restart(ui: any)
	local s = state(ui)
	s.forced[s.layout], s.ended[s.layout] = true, nil
	begin(s, s.layout)
end

-- Ends `layout`'s tour: the one on screen, or the one whose card a click
-- came from before the pane changed layout.
local function finish(s: State, layout: string)
	s.ended[layout], s.forced[layout] = true, nil
	if layout == s.layout then
		s.drawn = false
	end
	pcall(Kv.shared, tern, KEYS[layout], VERSION)
end

local function go(s: State, n: number)
	if n > #order(s) then
		finish(s, s.layout)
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
	if not live(s) or not free(ui) or s.placed == s.step or roster.list == nil then
		return nil
	end
	ui.lane = "needs"
	local first = Model.lane(roster.list, "needs")[1]
	local before = ui.open
	ui.open = if index(s) == 1 or first == nil then nil else first.pane
	if first ~= nil then
		ui.cursor.needs = first.pane
	end
	s.placed = s.step
	return if ui.open ~= nil and ui.open ~= before then first else nil
end

-- The card's buttons (`tour-next`, `tour-back`, `tour-end`), each with the
-- layout that drew it (`value`). A click that arrives after the pane changed
-- layout still ends the tour it came from, and moves no other tour.
function Tour.act(ui: any, act: string, value: any): boolean
	if string.sub(act, 1, 5) ~= "tour-" then
		return false
	end
	local s = state(ui)
	if act == "tour-end" and (value == "desk" or value == "touch") then
		finish(s, value)
	elseif value ~= s.layout then
		return true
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
	if not s.drawn or not live(s) or not free(ui) or type(key) ~= "table" then
		return false
	end
	if key.meta or key.ctrl or key.alt then
		return false -- Tern's chords and the global ones
	end
	local name = key.name
	if name == "escape" or name == "esc" then
		finish(s, s.layout)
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
	return s.drawn and live(s) and index(s) < #PLACE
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

-- A step's copy (see `Step`), also the Edit spheres tour's. An icon before
-- a stop or comma sits close to it (tour.css `.ar-tour-ic.is-tight`).
function Tour.body(parts: { any }, key: string?): any
	local kids: { any } = {}
	for i, part in parts do
		if type(part) == "string" then
			table.insert(kids, U.text("", part, "w" .. i))
		elseif part.icon ~= nil then
			local after = parts[i + 1]
			local tight = type(after) == "string" and string.match(after, "^[%.,;:]") ~= nil
			table.insert(kids, U.el("span", { key = "i" .. i, class = "ar-tour-ic" .. (if tight then " is-tight" else "") }, { U.icon(part.icon) }))
		else
			table.insert(kids, U.node("kbd", { key = "k" .. i, keys = part }))
		end
	end
	return U.div("ar-tour-b", kids, key or "body")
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
-- the touch steps, the card above the foot row. Each button names the
-- layout (`Tour.act`).
local function card(s: State, mode: string?, inside: boolean, touch: boolean): any
	local i, all = index(s), order(s)
	local step = steps(mode, touch)[i]
	local dots: { any } = {}
	for n = 1, #all do
		table.insert(dots, U.el("span", { key = "d" .. n, class = if n == s.step then "is-on" else nil }))
	end
	local from = "=" .. s.layout
	return U.div("ar-tour-card ar-tour-s" .. PLACE[i] .. (if inside then " ar-tour-in" elseif touch then " ar-tour-ph" else ""), {
		U.div("ar-tour-top", { U.text("ar-tour-title", step.title, "title"), U.button("skip", "Skip tour", "tour-end" .. from) }, "top"),
		Tour.body(step.body),
		U.div("ar-tour-foot", {
			U.div("ar-tour-dots", dots, "dots"),
			U.button("back", "Back", "tour-back" .. from, { class = if s.step == 1 then "is-off" else nil }),
			U.button("next", if s.step == #all then "Done" else "Next", "tour-next" .. from, { class = "is-primary" }),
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
	if not live(s) or not free(ui) then
		return
	end
	local lanes, row = find(app, "ar-lanes"), find(app, "ar-row")
	if lanes == nil or row == nil then
		return
	end
	local needs = find(lanes, "ar-lane", "is-needs")
	local open = if needs ~= nil then find(needs, "ar-card", "is-open") else nil
	local touch = s.layout == "touch"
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
	local i = index(s)
	local target, anchor = targets[i], anchors[i]
	add(app, "ar-tour")
	add(target, "ar-tour-t")
	add(anchor, "ar-tour-at")
	path(app, target)
	app.c = app.c or {}
	table.insert(app.c, U.div("ar-tour-scrim", {}, "tour-scrim"))
	local holder = if touch then app else anchor
	holder.c = holder.c or {}
	table.insert(holder.c, card(s, mode, not touch and (i == 2 or i == 3) and (needs == nil or has(lanes, "n-1")), touch))
	s.drawn = true
end

return Tour
