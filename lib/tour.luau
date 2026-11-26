--!strict
-- The first-run tour (0.262.0; user, 2026-11-26: design A of
-- prototype/hints "with the tour"; its engine is the Spotlight design he
-- chose on 2026-11-16, prototype/onboarding). Five steps teach the base keys
-- once, so the dock need not show them for good (lib/hints.luau): the three
-- lanes, the open card, find, a new agent, and where the keys live. The Mac
-- only (`ui.return_touch` off): a phone has no keys to teach.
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
-- it never starts by itself again. Settings › Display › Start over shows it
-- again (Tour.restart). While it runs every other key waits.
local Kv = require("./kv")
local Model = require("./model")
local U = require("./ui")

local Tour = {}

Tour.KEY = "tour_seen"
-- A new version shows the tour again to everyone who saw an older one.
local VERSION = 1

-- A body is a list of words and `{ cap }` keys.
type Step = { title: string, body: { any } }

local function steps(mode: string?): { Step }
	local last: Step = if mode == "off"
		then { title = "Every key is one press away", body = {
			"Buttons name their key in their tooltip. ", { "?" }, " shows every key for what you do now, at any time.",
		} }
		elseif mode == "always" then { title = "Keys when you need them", body = {
			"The line under this row shows the keys for what you do now. ", { "?" }, " shows every key.",
		} }
		else { title = "Keys when you need them", body = {
			"The line under this row shows the keys for what you do now. A hint goes once you have used its key three times; a new sheet or field brings its own. ",
			{ "?" }, " shows every key.",
		} }
	return {
		{ title = "Three lanes", body = {
			"Needs you holds the agents that wait for you, Working the turns in progress, Idle the rest. ",
			{ "h" }, { "l" }, " move between lanes, ", { "j" }, { "k" }, " between cards.",
		} },
		{ title = "The open card", body = {
			"It shows the agent's last turn and what it asks. ", { "⏎" }, " jumps to its pane, ",
			{ "esc" }, " closes the card, ", { "x" }, " closes the agent.",
		} },
		{ title = "Find and what you see", body = {
			{ "/" }, " finds an agent or a project as you type. The eye chooses the areas you see.",
		} },
		{ title = "Start an agent", body = {
			{ "n" }, " starts a new agent in a project you choose.",
		} },
		last,
	}
end

type State = { step: number, on: boolean, placed: number }

local states: { [any]: State } = setmetatable({}, { __mode = "k" }) :: any

local function seen(): boolean
	local ok, v = pcall(function() return tern.kv.get(Tour.KEY) end)
	return ok and v == VERSION
end

local function state(ui: any): State
	local s = states[ui]
	if s == nil then
		s = { step = 1, on = not seen(), placed = 0 }
		states[ui] = s
	end
	return s
end

local function live(ui: any, s: State): boolean
	return s.on and ui.return_touch ~= true
end

-- Whether the tour runs over this roster now.
function Tour.running(ui: any): boolean
	return live(ui, state(ui))
end

-- Start over: from the first step, whatever kv says.
function Tour.restart(ui: any)
	pcall(Kv.shared, tern, Tour.KEY, nil)
	states[ui] = { step = 1, on = true, placed = 0 }
end

local function finish(s: State)
	s.on = false
	pcall(Kv.shared, tern, Tour.KEY, VERSION)
end

local function go(s: State, n: number)
	if n > 5 then
		finish(s)
		return
	end
	s.step, s.placed = math.max(1, n), 0
end

-- Puts the roster where the step can point, once per step: the agents
-- view, the needs lane, no sheet, find or field; the lane's first card open
-- from step 2. roster.luau calls it before it draws.
function Tour.prepare(roster: any)
	local ui = roster.ui
	local s = state(ui)
	if not live(ui, s) or s.placed == s.step or roster.list == nil then
		return
	end
	ui.view, ui.lane = "agents", "needs"
	ui.search_open, ui.editing, ui.page, ui.sheet, ui.layers_open = false, nil, nil, nil, nil
	local first = Model.lane(roster.list, "needs")[1]
	ui.open = if s.step == 1 or first == nil then nil else first.pane
	if first ~= nil then
		ui.cursor.needs = first.pane
	end
	s.placed = s.step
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

-- While the tour runs it has every key: → ⏎ on, ← back, esc ends it.
function Tour.key(ui: any, key: any): boolean
	local s = state(ui)
	if not live(ui, s) or ui.sheet ~= nil or type(key) ~= "table" then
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

-- Whether the dock dims: every step but the last, which points at it.
function Tour.dims(ui: any): boolean
	local s = state(ui)
	return live(ui, s) and ui.sheet == nil and s.step < 5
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

local function card(s: State, mode: string?): any
	local all = steps(mode)
	local step = all[s.step]
	local dots: { any } = {}
	for i = 1, #all do
		table.insert(dots, U.el("span", { key = "d" .. i, class = if i == s.step then "is-on" else nil }))
	end
	return U.div("ar-tour-card ar-tour-s" .. s.step, {
		U.div("ar-tour-top", { U.text("ar-tour-title", step.title, "title"), U.button("skip", "Skip tour", "tour-end") }, "top"),
		body(step.body),
		U.div("ar-tour-foot", {
			U.div("ar-tour-dots", dots, "dots"),
			U.button("back", "Back", "tour-back", { class = if s.step == 1 then "is-off" else nil }),
			U.button("next", if s.step == #all then "Done" else "Next", "tour-next", { class = "is-primary" }),
		}, "foot"),
	}, "tour")
end

-- Marks `app` (the `.ar-app` node) for the step and adds the scrim and the card.
function Tour.decorate(app: any, ui: any, mode: string?)
	local s = state(ui)
	if not live(ui, s) or ui.sheet ~= nil then
		return
	end
	local lanes, row = find(app, "ar-lanes"), find(app, "ar-row")
	if lanes == nil or row == nil then
		return
	end
	local needs = find(lanes, "ar-lane", "is-needs")
	local open = if needs ~= nil then find(needs, "ar-card", "is-open") else nil
	local targets: { any } = {
		lanes,
		open or needs or lanes,
		find(row, "ar-row-find") or row,
		find(row, "ar-row-plus") or row,
		row,
	}
	-- Find and ＋ hold their own cards, so the arrow meets them at any width.
	local anchors: { any } = { lanes, needs or lanes, targets[3], targets[4], row }
	local target, anchor = targets[s.step], anchors[s.step]
	add(app, "ar-tour")
	add(target, "ar-tour-t")
	add(anchor, "ar-tour-at")
	path(app, target)
	app.c = app.c or {}
	table.insert(app.c, U.div("ar-tour-scrim", {}, "tour-scrim"))
	anchor.c = anchor.c or {}
	table.insert(anchor.c, card(s, mode))
end

return Tour
