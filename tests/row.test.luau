--!nonstrict
-- Run with: luau tests/row.test.luau
-- The one row (lib/v_row.luau, 0.84.0): which holds offer what. A hold costs
-- a hold and a tap, so a row is only offered where no tap gets there as fast.
local C = require("../lib/contracts")
local Fake = require("./helpers/fake_ui")
local Model = require("../lib/model")
local New = require("../lib/new_agent")
local Route = require("../lib/route")
local Row = require("../lib/v_row")
local Sheets = require("../lib/v_sheets")
local U = require("../lib/ui")
local sample = require("./samples/model")

U.use(Fake.ui)

local T = require("./helpers/check")
local check = T.check

local function clone(value)
	if type(value) ~= "table" then
		return value
	end
	local out = {}
	for key, item in value do
		out[key] = clone(item)
	end
	return out
end

local function ctx_of(over)
	over = over or {}
	local list = clone(sample.list)
	return {
		list = list,
		ui = { view = over.view or "agents", lane = over.lane or "needs", cursor = {}, open = over.open, recent = over.recent, drafts = {}, layers = over.layers, pivot = over.pivot },
		settings = {},
		now = os.time(),
		layers = over.have,
	}
end

local function ids(rows): string
	local out = {}
	for _, row in rows do
		table.insert(out, row.id)
	end
	return table.concat(out, ",")
end

local function by_pane(list, pane)
	for _, agent in list.agents do
		if agent.pane == pane then
			return agent
		end
	end
	return nil
end

-- The agents you left: the newest first, each once, at most Row.KEEP.
do
	local recent = Row.note_open(nil, 101)
	recent = Row.note_open(recent, 105)
	recent = Row.note_open(recent, 101)
	check("an opened agent goes first, once", table.concat(recent, ",") == "101,105", table.concat(recent, ","))
	check("the same open card changes nothing", Row.note_open(recent, 101) == recent)
	check("no open card changes nothing", Row.note_open(recent, nil) == recent)
	for pane = 1, 20 do
		recent = Row.note_open(recent, pane)
	end
	check("the list keeps the newest Row.KEEP", #recent == Row.KEEP and recent[1] == 20, table.concat(recent, ","))
end

-- ＋'s hold leaves out what one tap reaches: the open card and its neighbours
-- in its lane (their headers show); it lists the rest with their lane.
do
	local base = ctx_of()
	local needs = Model.lane(base.list, "needs")
	local open = needs[2].pane
	local ctx = ctx_of({ open = open, recent = { open, needs[1].pane, needs[3].pane, needs[4].pane, 105, 108, 110 } })
	local rows = Row.left(ctx)
	local want = "row-open=" .. needs[4].pane .. ",row-open=105,row-open=108,row-open=110"
	check("＋'s hold skips the open card and the cards above and below it", ids(rows) == want, ids(rows))
	check("a row shows its agent's lane as the lane's icon, with no word", rows[2].icon == "run" and rows[3].icon == "pause" and rows[4].icon == "pause" and rows[2].detail == nil and rows[3].detail == nil)
	local gone = ctx_of({ open = open, recent = { 9999, 105 } })
	check("an agent no longer listed is left out", ids(Row.left(gone)) == "row-open=105", ids(Row.left(gone)))
	local many = ctx_of({ recent = { 101, 102, 103, 104, 105, 106, 107, 108 } })
	check("＋'s hold lists at most Row.SHOWN", #Row.left(many) == Row.SHOWN)
	local projects = ctx_of({ view = "projects", open = 105, recent = { 105, 106, 101 } })
	check("in the projects view only the open card is left out", ids(Row.left(projects)) == "row-open=106,row-open=101", ids(Row.left(projects)))
	check("no recent agents, no rows", #Row.left(ctx_of()) == 0)
end

-- The lane toggle's hold offers idle, or its tiers, when a tap cannot reach it.
do
	local ctx = ctx_of()
	local counts = { needs = 4, working = 3, idle = 3 }
	check("from needs: idle", ids(Row.lane_rows(ctx, counts, "needs")) == "lane=idle")
	check("from working: idle", ids(Row.lane_rows(ctx, counts, "working")) == "lane=idle")
	check("from idle in one tier: no lane row", #Row.lane_rows(ctx, counts, "idle") == 0)
	check("an empty idle lane is left out", #Row.lane_rows(ctx, { needs = 4, working = 3, idle = 0 }, "needs") == 0)
	check("from the projects view: idle", ids(Row.lane_rows(ctx, counts, nil)) == "lane=idle")
	local warm = ctx_of()
	by_pane(warm.list, 109).cache = { deadline = os.time() + 1800, ttl = 3600 }
	local rows = Row.lane_rows(warm, counts, "needs")
	check("idle in two tiers offers each first card", ids(rows) == "row-open=109,row-open=108", ids(rows))
	check("the tier rows say their tier", rows[1].label == "Idle: warm" and rows[2].label == "Idle: cold")
	check("from idle the tiers stay", ids(Row.lane_rows(warm, counts, "idle")) == "row-open=109,row-open=108")
end

-- The last idle agent closed while another agent kept working.
do
	local ctx = ctx_of()
	ctx.list.agents = { by_pane(ctx.list, 105) }
	ctx.list.facts.outdated = 0
	ctx.recent_closed = { rows = { { id = 1, file = "/s/1", title = "Old", cwd = "/w", at = ctx.now - 60 } }, open = false, all = false, new = false }
	local function held(lane)
		ctx.ui.lane = lane
		return ids(Fake.by_key(Row.render(ctx), "lane").p.actions.hold or {})
	end
	check("the hold reaches closed sessions from Needs and Working", held("needs") == "lane=idle" and held("working") == "lane=idle")
	check("the hold skips the closed sessions already on screen", held("idle") == "")
	ctx.matched_projects = {}
	check("the hold skips Idle when Find hides the closed sessions", held("working") == "")
end

-- The view switch's hold: other windows that need you, the tour and settings.
do
	local ctx = ctx_of()
	check("the agents view: another window's need, the tour and settings", ids(Row.view_rows(ctx)) == "row-note,show-tour,sheet-settings", ids(Row.view_rows(ctx)))
	local restart = Row.restart_row(ctx)
	check("the older omp row gives the count", restart ~= nil and restart.id == "sheet-restart" and restart.label == "Restart older omp" and restart.icon == "download" and restart.detail == tostring(ctx.list.facts.outdated))
	check("the other window's row names it", Row.view_rows(ctx)[1].label == "Window 2: 1 needs you")
	local calm = ctx_of()
	calm.list.facts.others = { { window = "2", needs = 0, working = 1, idle = 0, bar = false } }
	check("a window with nothing that needs you has no row", ids(Row.view_rows(calm)) == "show-tour,sheet-settings")
	calm.list.facts.outdated = 0
	check("no older omp means no restart row", Row.restart_row(calm) == nil)
	local projects = ctx_of({ view = "projects", layers = { git = true } })
	check("the projects view adds no layer rows: the floating button has them", string.find(ids(Row.view_rows(projects)), "layer=", 1, true) == nil, ids(Row.view_rows(projects)))
end

-- The review behind the older omp row names every agent the row counts: two
-- working ones gave "2" and then "No idle agents" (user, 2026-12-23).
do
	local ctx = ctx_of()
	for _, agent in ctx.list.agents do
		agent.omp = nil
	end
	local a, b = ctx.list.agents[1], ctx.list.agents[2]
	local function review(first, second)
		a.state, b.state = first, second
		for _, agent in { a, b } do
			agent.omp = { version = "19.8.10", latest = "19.8.11", outdated = true }
		end
		ctx.ui.sheet = Route.sheet("restart")
		Route.extra(ctx.ui.sheet).targets = Route.targets(ctx.list)
		return Sheets.render(ctx)
	end
	local tree = review("working", "waiting_input")
	check("busy agents on an older omp are named with the reason",
		string.find(Fake.text(Fake.by_key(tree, "why-" .. a.pane)), "It is working", 1, true) ~= nil
			and string.find(Fake.text(Fake.by_key(tree, "why-" .. b.pane)), "It waits for an answer", 1, true) ~= nil
			and Fake.by_key(tree, "none") == nil)
	tree = review("idle", "working")
	check("an idle one is a target, a working one is below it",
		Fake.by_key(tree, "row-1") ~= nil and Fake.by_key(tree, "later-" .. a.pane) == nil and Fake.by_key(tree, "later-" .. b.pane) ~= nil)
	check("with no running work a target has no such line and restarts at once", Fake.by_key(tree, "work-1") == nil and Route.restart_at_once(Route.targets(ctx.list, a.pane)))
	a.omp.stops = "Its background job stops: make test"
	check("work that started after the review opened is not agreed to",
		Fake.by_key(Sheets.render(ctx), "work-1") == nil and Route.outcome(ctx.ui.sheet).payload.targets[1].stops == nil)
	check("one idle agent with running work gets the review", not Route.restart_at_once(Route.targets(ctx.list, a.pane)))
	Route.extra(ctx.ui.sheet).targets = Route.targets(ctx.list)
	a.omp.stops = nil
	local sent = Route.outcome(ctx.ui.sheet).payload
	check("the review names a target's running job, and the confirm sends what it named",
		string.find(Fake.text(Fake.by_key(Sheets.render(ctx), "work-1")), "make test", 1, true) ~= nil
			and sent.targets[1].stops == "Its background job stops: make test" and sent.idle == true)
	b.state = "idle"
	check("one that turned idle since the review opened says to open it again",
		string.find(Fake.text(Fake.by_key(Sheets.render(ctx), "why-" .. b.pane)), "open this again", 1, true) ~= nil)
	a.omp, b.omp = nil, nil
	ctx.ui.sheet = Route.sheet("restart")
	check("with none left the review says so", Fake.by_key(Sheets.render(ctx), "none") ~= nil)
end

-- A sheet's font may lack omp's title icon (a private-use glyph); other text
-- keeps its first character.
do
	check("the title icon goes", Row.title("\u{eafe} LEDGER: Pick a path") == "LEDGER: Pick a path")
	check("a plane-15 icon goes too", Row.title("\u{f0453} SHIP: Choose") == "SHIP: Choose")
	check("a title in another script keeps its first character", Row.title("修复导出") == "修复导出")
	check("a plain title stays", Row.title("Draft the post") == "Draft the post")
end

-- The row shows on the CSS's narrow (640 px) and short (500 px) layouts.
do
	check("a phone's pane is narrow", C.narrow(47, 44))
	check("a phone on its side is short", C.narrow(105, 20))
	check("a Mac pane is not", not C.narrow(150, 45))
	check("an unknown size is not", not C.narrow(nil, nil))
end

-- The pane's width classes the CSS reads (pane_css.py): a block beside a
-- shell in a 1728 px window (107 columns) takes the two stacks; the steps
-- match the window widths a full tab had; the phone's layouts are `@media`.
do
	local classes = C.pane_class
	check("a full 1728 px tab has no class", classes(217) == "")
	check("1101 px has none, 1100 px is the stacks", classes(137) == "" and classes(136) == " pw-1100")
	check("a split beside a shell is the stacks", classes(107) == " pw-1100 pw-900")
	check("a phone's pane has the same two, no more", classes(47) == " pw-1100 pw-900")
	check("an unknown size has none", classes(nil) == "")
end

-- The Mac's size (Contracts.note_size, Contracts.desk): while the iPhone
-- holds the pane, `cx.cols` is the phone's; the Mac's layout keeps the last
-- size that is not a phone's (user, 2026-11-18: the Mac's open card went to
-- half its height while he used Simul on the phone).
do
	local ui: any = {}
	C.note_size(ui, 217, 60)
	C.note_size(ui, 47, 44)
	local cols, rows = C.desk(ui)
	check("the phone holding the pane keeps the Mac's size and classes", cols == 217 and rows == 60 and C.pane_class(cols) == "", tostring(cols) .. "x" .. tostring(rows))
	check("what the phone needs follows the phone", ui.settings_cols == 47 and ui.return_touch == true)
	C.note_size(ui, 102, 19)
	check("the phone on its side keeps it too", (C.desk(ui)) == 217)
	C.note_size(ui, 107, 60)
	check("a Mac split beside a shell is the Mac's new size", C.pane_class((C.desk(ui))) == " pw-1100 pw-900" and ui.return_touch == false)
	check("before the pane had a Mac size, the current size", (C.desk({ settings_cols = 47, settings_rows = 44 } :: any)) == 47)
end

-- Arena's toggle remembers the last page; the form's plus and Find keep
-- their own fields.
do
	local ctx = ctx_of({ recent = { 105, 108 } })
	local row = Row.render(ctx)
	check("the row is keyed row", row.p.key == "row")
	check("from Agents the phone toggle opens Projects with neither side lit", Fake.act(Fake.by_key(row, "views")) == "view-projects" and #Fake.by_class(Fake.by_key(row, "views") :: Fake.Node, "is-on") == 0)
	local projects = ctx_of({ view = "projects", pivot = "layer" })
	local toggle = Fake.by_key(Row.render(projects), "views") :: Fake.Node
	check("cards by layer still belong to Projects; the toggle opens Kit", Fake.act(toggle) == "view-kit" and Fake.text(Fake.by_class(toggle, "is-on")[1]) == "Projects")
	local remembered = ctx_of()
	;(remembered.ui :: any).arena_kit = true
	check("the phone toggle returns to Kit from Agents", Fake.act(Fake.by_key(Row.render(remembered), "views")) == "view-kit")
	remembered.ui.view = "projects"
	check("Kit switches back to Projects", Fake.act(Fake.by_key(Row.render(remembered), "views")) == "view-projects")
	check("from Projects the lane toggle goes back to the agents", Fake.act(Fake.by_key(Row.render(ctx_of({ view = "projects" })), "lane")) == "view-agents")
	local new = Fake.by_key(row, "new")
	-- Its tap must land on the field to raise the phone's keyboard; a click of
	-- its own would fire as well, and a hold would focus the field too.
	check("＋ is the form's search field over the button: no click, no hold", new.p.actions == nil and Fake.path(U.div("", { row }, "main"), "main.row.plus.new.field.editor") ~= nil and New.ROW == "main.app.row.plus.new.field.editor")
	local hold = Fake.by_key(row, "lane").p.actions.hold
	check("the lane toggle's hold: the older omp review, the agents you left oldest first, then idle", hold ~= nil and ids(hold) == "sheet-restart,row-open=108,row-open=105,lane=idle", if hold ~= nil then ids(hold) else "no hold")
	local warm = ctx_of({ recent = { 109, 105 } })
	by_pane(warm.list, 109).cache = { deadline = os.time() + 1800, ttl = 3600 }
	local tiers = Fake.by_key(Row.render(warm), "lane").p.actions.hold
	check("an agent a tier's row opens is not listed twice", tiers ~= nil and ids(tiers) == "sheet-restart,row-open=105,row-open=109,row-open=108", if tiers ~= nil then ids(tiers) else "no hold")
	-- Working's half: Tern's spinner while agents work and you look elsewhere,
	-- the starburst held still when none work, its word when you are on it.
	local function working_half(ctx): any
		return Fake.by_key(Fake.by_key(Row.render(ctx), "lane"), "working")
	end
	local busy = working_half(ctx_of())
	check("off the working lane, working agents spin Tern's starburst", Fake.find(busy, function(n) return n.k == "spinner" and n.p.style == "starburst" end) ~= nil)
	check("a Simul wait does not borrow the working starburst", Fake.find(U.wait_spinner("Saving"), function(n) return n.k == "spinner" and n.p.style == "braille" end) ~= nil)
	local calm_ctx = ctx_of()
	for _, agent in calm_ctx.list.agents do
		if agent.lane == "working" then
			agent.lane, agent.state = "idle", "idle"
		end
	end
	local still = working_half(calm_ctx)
	check("with nothing working, the starburst holds still", Fake.find(still, function(n) return n.k == "spinner" end) == nil and Fake.text(still) == "✻ 0", Fake.text(still))
	local on = working_half(ctx_of({ lane = "working" }))
	check("on the working lane, its half says working, no spinner", Fake.find(on, function(n) return n.k == "spinner" end) == nil and string.sub(Fake.text(on), 1, 7) == "Working", Fake.text(on))
	check("the find field keeps one path, closed", Fake.path(U.div("", { row }, "app"), "app.row.find.field.editor") ~= nil)
	local open = ctx_of()
	open.ui.search_open = true
	local typing = Row.render(open)
	check("open: back for the phone, and the field at the same path", Fake.by_key(typing, "back") ~= nil and Fake.has_class(typing, "is-open") and Fake.path(U.div("", { typing }, "app"), "app.row.find.field.editor") ~= nil)
	check("closed: no back", Fake.by_key(row, "back") == nil)
	local tabs = Fake.by_key(row, "tabs")
	check("the Mac's view tabs go to each view, settings opens its sheet", tabs ~= nil and Fake.act(Fake.by_key(tabs, "agents")) == "view-agents" and Fake.act(Fake.by_key(tabs, "projects")) == "view-projects" and Fake.act(Fake.by_key(row, "cfg")) == "sheet-settings")
	check("the layers sit in the row in the projects view only", Fake.by_key(row, "layers") == nil and Fake.by_key(Row.render(ctx_of({ view = "projects" })), "layers") ~= nil)
end

-- The new-agent form at step 1 on a narrow screen: its search (or a new
-- project's name) is the row's field, the one ＋ laid over its button.
do
	local function form(over)
		local ctx = ctx_of()
		ctx.ui.sheet = { kind = "new", sel = 1, step = over.step or 1, row = over.row, naming = over.naming, root = "/tmp/projects", filter = { text = over.text or "", cursor = 0 } }
		return ctx, ctx.ui.sheet
	end
	local ctx, sheet = form({ row = true, text = "led" })
	local row = Row.render(ctx)
	check("the form in the row: back and the same field, nothing else", Fake.act(Fake.by_key(row, "back")) == "sheet-cancel" and Fake.by_key(row, "views") == nil and Fake.by_key(row, "lane") == nil and Fake.path(U.div("", { row }, "main"), "main.row.plus.new.field.editor") ~= nil and Sheets.field_path(sheet) == New.ROW)
	check("its × clears the text and keeps the keyboard up", Fake.find(row, function(n)
		return n.p ~= nil and n.p.key == "keep-new-filter-clear"
	end) ~= nil)
	local naming = Row.render((form({ row = true, naming = true, text = "zen" })))
	local next = Fake.by_key(naming, "next")
	check("naming: back to the projects, and ⟶ lit by a name, keeping the keyboard up", Fake.act(Fake.by_key(naming, "back")) == "new-name-off" and next ~= nil and Fake.has_class(next, "is-on") and Fake.has_class(next, "ar-keep-control"))
	local _, wide = form({ row = false })
	check("on a wide screen the form keeps its own field", Sheets.field_path(wide) == "main.app.new.body.prompt.editor")
	local message, step2 = form({ row = true, step = 2 })
	check("at step 2 the message is the form's field, and the row is the row again", Sheets.field_path(step2) == "main.app.new.body.prompt.editor" and Fake.by_key(Row.render(message), "views") ~= nil)
	-- C.narrow reads the pane and the CSS the window: a narrow split in a
	-- wide window still shows the row that holds the field.
	local function shown(ui): boolean
		return string.find(" " .. C.root_class(ui, nil) .. " ", " has-row-field ", 1, true) ~= nil
	end
	local search = ctx_of().ui
	search.search_open = true
	local wide_ctx = form({ row = false })
	check("a field in the row keeps the row shown at any width", shown(ctx.ui) and shown(search) and not shown(message.ui) and not shown(wide_ctx.ui) and not shown(ctx_of().ui))
end

-- Undo while a close waits (0.464.0): the lit half of the lit toggle takes
-- the close back, the rest of the toggle still switches, and ＋ stays.
do
	local function waiting(over, age, dial)
		local ctx = ctx_of(over)
		ctx.undo = { pane = 101, title = "SHIP", gen = 1, count = (over or {}).count or 1, age = age or 0, dial = dial or { age = 0 } }
		return ctx
	end
	local function dial_of(half)
		return Fake.find(half, function(n) return n.p ~= nil and Fake.has_class(n, "ar-un-dial") end)
	end
	for _, case in { { lane = "needs", other = "lane=working" }, { lane = "working", other = "lane=needs" }, { lane = "idle", other = "lane=needs" } } do
		local lane = Fake.by_key(Row.render(waiting({ lane = case.lane })), "lane")
		local half = Fake.by_key(lane, case.lane)
		check(case.lane .. ": the lit half undoes, the toggle still switches", Fake.act(half) == "close-undo=101" and dial_of(half) ~= nil and Fake.act(lane) == case.other)
	end
	local ctx = waiting({ view = "projects" })
	local row = Row.render(ctx)
	check("in Arena the lit half of its toggle undoes, not a lane", Fake.act(Fake.by_key(Fake.by_key(row, "views"), "projects")) == "close-undo=101" and dial_of(Fake.by_key(row, "lane")) == nil)
	ctx.ui.arena_kit = true
	row = Row.render(ctx)
	check("in Kit, Kit's half", Fake.act(Fake.by_key(Fake.by_key(row, "views"), "kit")) == "close-undo=101")
	local dial = { age = 0 }
	Row.render(waiting({ lane = "needs" }, 0, dial))
	local kept = dial_of(Fake.by_key(Row.render(waiting({ lane = "needs" }, 3000, dial)), "lane"))
	check("a render in between leaves the running ring alone", not string.find(kept.p.class, "is-s", 1, true), kept.p.class)
	local moved = dial_of(Fake.by_key(Row.render(waiting({ lane = "working" }, 3000, dial)), "lane"))
	check("the other half takes the ring over where the clock is", Fake.has_class(moved, "is-s6"), moved.p.class)
	check("no close waits: no Undo", Fake.act(Fake.by_key(Fake.by_key(Row.render(ctx_of()), "lane"), "needs")) == nil)
end

T.done()
