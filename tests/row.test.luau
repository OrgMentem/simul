--!nonstrict
-- Run with: luau tests/row.test.luau
-- The one row (lib/v_row.luau, 0.84.0): which holds offer what. A hold costs
-- a hold and a tap, so a row is only offered where no tap gets there as fast.
local C = require("../lib/contracts")
local Fake = require("./helpers/fake_ui")
local Model = require("../lib/model")
local New = require("../lib/new_agent")
local Row = require("../lib/v_row")
local Sheets = require("../lib/v_sheets")
local U = require("../lib/ui")
local sample = require("./samples/model")

U.use(Fake.ui)

local failures = 0
local function check(name: string, ok: boolean, detail: string?)
	if ok then
		print("ok   " .. name)
	else
		failures += 1
		print("FAIL " .. name .. (if detail then ": " .. detail else ""))
	end
end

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
		ui = { view = over.view or "agents", lane = over.lane or "needs", cursor = {}, open = over.open, recent = over.recent, drafts = {}, layers = over.layers },
		settings = { thumb = over.thumb or "right" },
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
	check("a row says its agent's lane", rows[2].detail == "working" and rows[3].detail == "idle" and rows[4].detail == "fleet")
	local gone = ctx_of({ open = open, recent = { 9999, 105 } })
	check("an agent no longer listed is left out", ids(Row.left(gone)) == "row-open=105", ids(Row.left(gone)))
	local many = ctx_of({ recent = { 101, 102, 103, 104, 105, 106, 107, 108 } })
	check("＋'s hold lists at most Row.SHOWN", #Row.left(many) == Row.SHOWN)
	local projects = ctx_of({ view = "projects", open = 105, recent = { 105, 106, 101 } })
	check("in the projects view only the open card is left out", ids(Row.left(projects)) == "row-open=106,row-open=101", ids(Row.left(projects)))
	check("no recent agents, no rows", #Row.left(ctx_of()) == 0)
end

-- The lane toggle's hold: idle (or its two tiers) and the fleet, the lanes a
-- tap cannot reach; not the lane shown, not an empty lane.
do
	local ctx = ctx_of()
	local counts = { needs = 4, working = 3, idle = 2, fleet = 2 }
	check("from needs: idle and the fleet", ids(Row.lane_rows(ctx, counts, "needs")) == "lane=idle,lane=fleet", ids(Row.lane_rows(ctx, counts, "needs")))
	check("from the fleet: idle only", ids(Row.lane_rows(ctx, counts, "fleet")) == "lane=idle")
	check("from idle in one tier: the fleet only", ids(Row.lane_rows(ctx, counts, "idle")) == "lane=fleet")
	-- With no care card an empty fleet is left out; a care card alone (the
	-- sample has an older omp and a hot context) keeps it, unless a filter
	-- hides the care cards.
	local calm = ctx_of()
	calm.list.facts.outdated = 0
	for _, agent in calm.list.agents do
		agent.context = nil
	end
	local empty = { needs = 4, working = 3, idle = 2, fleet = 0 }
	check("an empty lane is left out", ids(Row.lane_rows(calm, empty, "needs")) == "lane=idle", ids(Row.lane_rows(calm, empty, "needs")))
	check("a fleet with only a care card is offered", ids(Row.lane_rows(ctx, empty, "needs")) == "lane=idle,lane=fleet", ids(Row.lane_rows(ctx, empty, "needs")))
	local filtered = ctx_of()
	filtered.matched_projects = {}
	check("a filter hides the care cards and the empty fleet", ids(Row.lane_rows(filtered, empty, "needs")) == "lane=idle", ids(Row.lane_rows(filtered, empty, "needs")))
	check("from the projects view: idle and the fleet", ids(Row.lane_rows(ctx, counts, nil)) == "lane=idle,lane=fleet")
	-- Two tiers: a warm card makes idle two tiers, each opening at its first.
	local warm = ctx_of()
	by_pane(warm.list, 109).cache = { deadline = os.time() + 1800, ttl = 3600 }
	local rows = Row.lane_rows(warm, counts, "needs")
	check("idle in two tiers is the two tiers, each at its first card, then the fleet", ids(rows) == "row-open=109,row-open=108,lane=fleet", ids(rows))
	check("the tier rows say their tier", rows[1].label == "idle: warm" and rows[2].label == "idle: cold")
	check("from idle the tiers stay (they jump within it)", ids(Row.lane_rows(warm, counts, "idle")) == "row-open=109,row-open=108,lane=fleet", ids(Row.lane_rows(warm, counts, "idle")))
end

-- The view switch's hold: other windows that need you, settings, the other
-- thumb, and the layers in the projects view.
do
	local ctx = ctx_of()
	check("the agents view: another window's need, settings, the left thumb", ids(Row.view_rows(ctx)) == "row-note,sheet-settings,row-thumb=left", ids(Row.view_rows(ctx)))
	check("the other window's row names it", Row.view_rows(ctx)[1].label == "window 2: 1 needs you")
	local left = ctx_of({ thumb = "left" })
	check("with the left thumb it offers the right", string.find(ids(Row.view_rows(left)), "row-thumb=right", 1, true) ~= nil)
	local calm = ctx_of()
	calm.list.facts.others = { { window = "2", needs = 0, working = 1, idle = 0, bar = false } }
	check("a window with nothing that needs you has no row", ids(Row.view_rows(calm)) == "sheet-settings,row-thumb=left")
	local projects = ctx_of({ view = "projects", layers = { git = true }, have = { have = { rumen = true } } })
	local rows = Row.view_rows(projects)
	check("the projects view adds the layers this machine has, each on or off", string.find(ids(rows), "layer=git,layer=rumen,layer=repos", 1, true) ~= nil and rows[#rows - 2].detail == "on" and rows[#rows - 1].detail == "off", ids(rows))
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
	check("a phone's pane is narrow", Row.narrow(47, 44))
	check("a phone on its side is short", Row.narrow(105, 20))
	check("a Mac pane is not", not Row.narrow(150, 45))
	check("an unknown size is not", not Row.narrow(nil, nil))
end

-- The pane's width classes the CSS reads (pane_css.py): a block beside a
-- shell in a 1728 px window (107 columns) takes the two stacks, not the
-- wide layout; the steps match the window widths a full tab had.
do
	local classes = C.pane_class
	check("a full 1728 px tab is wide", classes(217) == " pw-wide")
	check("1101 px is still wide, 1100 px is not", classes(137) == " pw-wide" and classes(136) == " pw-1100")
	check("a split beside a shell is the stacks", classes(107) == " pw-1100 pw-900")
	check("640 px takes the narrow layout too", classes(77) == " pw-1100 pw-900 pw-640")
	check("a phone takes every step", classes(47) == " pw-1100 pw-900 pw-640 pw-520")
	check("an unknown size is wide", classes(nil) == " pw-wide")
end

-- The row itself: the view switch goes to the other view; ＋ is the field of
-- the new-agent form's search; the search open in the row is ‹ and the field.
do
	local ctx = ctx_of({ recent = { 105, 108 } })
	local row = Row.render(ctx)
	check("the row is keyed row", row.p.key == "row")
	check("the view switch goes to the projects", Fake.act(Fake.by_key(row, "views")) == "view-projects")
	check("in the projects view it goes back", Fake.act(Fake.by_key(Row.render(ctx_of({ view = "projects" })), "views")) == "view-agents")
	local new = Fake.by_key(row, "new")
	-- Its tap must land on the field to raise the phone's keyboard; a click of
	-- its own would fire as well, and a hold would focus the field too.
	check("＋ is the form's search field over the button: no click, no hold", new.p.actions == nil and Fake.path(U.div("", { row }, "main"), "main.row.new.field.editor") ~= nil and New.ROW == "main.app.row.new.field.editor")
	local hold = Fake.by_key(row, "lane").p.actions.hold
	check("the lane toggle's hold: the agents you left oldest first, then its lanes, nearest the thumb", hold ~= nil and ids(hold) == "row-open=108,row-open=105,lane=idle,lane=fleet", if hold ~= nil then ids(hold) else "no hold")
	local warm = ctx_of({ recent = { 109, 105 } })
	by_pane(warm.list, 109).cache = { deadline = os.time() + 1800, ttl = 3600 }
	local tiers = Fake.by_key(Row.render(warm), "lane").p.actions.hold
	check("an agent a tier's row opens is not listed twice", tiers ~= nil and ids(tiers) == "row-open=105,row-open=109,row-open=108,lane=fleet", if tiers ~= nil then ids(tiers) else "no hold")
	-- Working's half: Tern's spinner while agents work and you look elsewhere,
	-- the starburst held still when none work, its word when you are on it.
	local function working_half(ctx): any
		return Fake.by_key(Fake.by_key(Row.render(ctx), "lane"), "working")
	end
	local busy = working_half(ctx_of())
	check("off the working lane, working agents spin Tern's starburst", Fake.find(busy, function(n) return n.k == "spinner" and n.p.style == "starburst" end) ~= nil)
	local calm_ctx = ctx_of()
	for _, agent in calm_ctx.list.agents do
		if agent.lane == "working" then
			agent.lane, agent.state = "idle", "idle"
		end
	end
	local still = working_half(calm_ctx)
	check("with nothing working, the starburst holds still", Fake.find(still, function(n) return n.k == "spinner" end) == nil and Fake.text(still) == "✳ 0", Fake.text(still))
	local on = working_half(ctx_of({ lane = "working" }))
	check("on the working lane, its half says working, no spinner", Fake.find(on, function(n) return n.k == "spinner" end) == nil and string.sub(Fake.text(on), 1, 7) == "working", Fake.text(on))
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
	check("the form in the row: back and the same field, nothing else", Fake.act(Fake.by_key(row, "back")) == "sheet-cancel" and Fake.by_key(row, "views") == nil and Fake.by_key(row, "lane") == nil and Fake.path(U.div("", { row }, "main"), "main.row.new.field.editor") ~= nil and Sheets.field_path(sheet) == New.ROW)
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
	-- Row.narrow reads the pane and the CSS the window: a narrow split in a
	-- wide window still shows the row that holds the field.
	local function shown(ui): boolean
		return string.find(" " .. C.root_class(ui, nil) .. " ", " has-row-field ", 1, true) ~= nil
	end
	local search = ctx_of().ui
	search.search_open = true
	local wide_ctx = form({ row = false })
	check("a field in the row keeps the row shown at any width", shown(ctx.ui) and shown(search) and not shown(message.ui) and not shown(wide_ctx.ui) and not shown(ctx_of().ui))
end

if failures > 0 then
	error(string.format("%d check(s) failed", failures))
end
print("all checks passed")
