--!nonstrict
-- Run with: luau tests/drawer.test.luau
-- omp's drawer in the open card (lib/v_drawer.luau, lib/drawer.luau): the
-- fixture's omp 18.22 form dock (prototype/fixture.luau, scenario askdrawer)
-- read as the window reads it (lib/ask.luau), published with its nodes
-- (`tree`), read back as the roster reads the list (lib/model.luau), kept
-- through the card's own answers (lib/form_answers.luau), drawn by the open
-- card over those answers, and its rows, tabs, Cancel and tab moves.
local store: { [string]: any } = {}
local env: { [string]: string } = {
	SIMUL_FIXTURE = "1",
	TERN_CONFIG_DIR = "/tmp/tern-sandbox/simul/drawer-test",
}
local globals = getfenv(0) :: any
globals.tern = {
	getenv = function(name: string): string?
		return env[name]
	end,
	kv = {
		get = function(key: string): any
			return store[key]
		end,
		set = function(key: string, value: any)
			store[key] = value
		end,
	},
	plugin = { dir = "/tmp/ar-drawer-test" },
	now = function(): number
		return 0
	end,
}

local Ask = require("../lib/ask")
local C = require("../lib/contracts")
local Drawer = require("../lib/drawer")
local Fake = require("./helpers/fake_ui")
local FormAnswers = require("../lib/form_answers")
local Model = require("../lib/model")
local U = require("../lib/ui")
local VDrawer = require("../lib/v_drawer")
local AskKeys = require("../lib/ask_keys")
local fixture = require("../prototype/fixture")
local sample = require("./samples/model")
getfenv(fixture.set).tern = globals.tern
getfenv(Drawer.after).tern = globals.tern
fixture.enabled = true
U.use(Fake.ui)

local T = require("./helpers/check")
local check = T.check

local function clone(value: any): any
	if type(value) ~= "table" then
		return value
	end
	local out = {}
	for key, item in value do
		out[key] = clone(item)
	end
	return out
end

local FORM, SHIP = 9230, 9205
check("the askdrawer scenario switches on", fixture.set("askdrawer") and fixture.scenario() == "askdrawer")

local function read(pane: number): Ask.Read
	local found = Ask.read(fixture.verbs.dialog(pane))
	assert(found ~= nil, "no dialog in pane " .. pane)
	return found
end

-- The list as the window publishes it and the roster reads it: the sample
-- list with its first card the agent of `pane`, waiting on its dialog.
local function list_with(pane: number, dialog: C.Dialog): C.List
	local raw = clone(sample.list)
	local agent = raw.agents[1]
	agent.pane = pane
	agent.dialog = clone(dialog)
	local list = Model.read(raw)
	assert(list ~= nil, "the list does not read")
	return list
end

-- The open card's context, over `list`.
local function ctx_of(list: C.List, pane: number, ui: any?): any
	local view = ui or {}
	view.view, view.lane, view.open = "agents", "needs", pane
	view.cursor = view.cursor or { needs = pane }
	view.drafts = view.drafts or {}
	view.gen, view.counter = "g1", 1
	return { list = list, raw_list = list, ui = view, settings = { actions = C.default_actions() }, now = sample.now }
end

local function stub_field(_ctx: any, _agent: any, key: string, placeholder: string, active: boolean): any
	return U.div("stub-field" .. (if active then " is-open" else ""), { U.text("stub-ph", placeholder, "ph") }, key)
end

-- Each node of `drawn` (the card's `ask` node) with its full node path, under
-- `prefix` (the card's scroller).
local function paths_at(drawn: any, prefix: string): { { node: any, path: string } }
	local out = {}
	local function go(node: any, above: string)
		if type(node) ~= "table" or type(node.k) ~= "string" then
			return
		end
		local path = if node.p.key ~= nil then above .. "." .. node.p.key else above
		table.insert(out, { node = node, path = path })
		for _, child in node.c or {} do
			go(child, path)
		end
	end
	go(drawn, prefix)
	return out
end

local function paths(drawn: any, pane: number): { { node: any, path: string } }
	return paths_at(drawn, C.path_card("needs", pane) .. ".scroll.inner")
end

local function find(all: { { node: any, path: string } }, pred: (any) -> boolean): ({ node: any, path: string })?
	for _, entry in all do
		if pred(entry.node) then
			return entry
		end
	end
	return nil
end

-- The form's dock: read, published, read back, kept by the card's answers.
local shown = read(FORM)
local published = Ask.dialog(shown)
do
	local tree = published.tree
	check("the read publishes omp's drawer nodes with the dialog", tree ~= nil and tree.p.role == "omp.editor.ask", if tree ~= nil then tostring(tree.p.role) else "no tree")
	local list = list_with(FORM, published)
	local agent = Model.by_pane(list.agents, FORM)
	check("the roster's list reader keeps the drawer's nodes", agent ~= nil and agent.dialog ~= nil and agent.dialog.tree ~= nil
		and agent.dialog.tree.id == (tree :: any).id)
end

-- Ask.tree copies at most 500 nodes: past that the card keeps its own rows.
do
	local function chain(n: number): any
		local root = { id = "r", k = "col", p = { role = "omp.editor.ask" }, c = {} }
		local at = root
		for i = 2, n do
			local kid = { id = "n" .. i, k = "col", p = {}, c = {} }
			table.insert(at.c, kid)
			at = kid
		end
		return root
	end
	local small = Ask.tree(chain(3))
	check("a small drawer is copied whole", small ~= nil and small.c[1].id == "n2" and small.c[1].c[1].id == "n3")
	check("a drawer over 500 nodes is not copied", Ask.tree(chain(501)) == nil)
end

-- The card's own answers: a pick on tab 1, drawn over omp's rows.
local state = FormAnswers.start(fixture.ask_form(FORM), published, published.live :: C.Live)
assert(state ~= nil, "the card's answers do not start")
check("picking Stable changes the card's answer", FormAnswers.apply(state, { field = 1, pick = 2 }) == "changed")
local mine = FormAnswers.dialog(state)
check("the card's own dialog keeps omp's drawer", mine.tree ~= nil and mine.tree.id == (published.tree :: any).id)

local list = list_with(FORM, mine)
local agent = Model.by_pane(list.agents, FORM) :: C.Agent
local ctx = ctx_of(list, FORM)
local drawn = VDrawer.card(ctx, agent, stub_field)
check("the open card draws the drawer", drawn ~= nil and Fake.has_class(drawn, "ar-dw") and drawn.p.key == "ask")
local all = paths(drawn, FORM)
local root = find(all, function(node) return node.p.role == "ar.dw.ask" end)
check("omp's root is the drawer, keyed `drawer`", root ~= nil and root.node.p.key == "drawer"
	and root.path == C.path_card("needs", FORM) .. ".scroll.inner.ask.drawer", if root ~= nil then root.path else "no root")
-- A field's options: the list in its wrapper (omp 18.22's form body is an
-- options list too, holding the form's col).
local function options_in(entries: { { node: any, path: string } }): ({ node: any, path: string })?
	for _, entry in entries do
		if entry.node.k == "list" and entry.node.p.role == "omp.ask.options" and string.match(entry.path, "%.opts%.[^%.]+$") ~= nil then
			return entry
		end
	end
	return nil
end
local options = options_in(all)
check("the options sit in their wrapper", options ~= nil, "no list in an `opts` wrapper")
local rows = if options ~= nil then options.node.c else {}
local function label(item: any): string
	local out = {}
	for _, span in item.p.label or {} do
		table.insert(out, span.t)
	end
	return table.concat(out)
end
check("the rows are omp's: Beta, Stable, Both at once, Other…", #rows == 4 and label(rows[1]) == "Beta" and label(rows[2]) == "Stable" and label(rows[4]) == "Other…",
	#rows .. " rows")
check("the card's pick lights Stable, not omp's Beta", rows[2] ~= nil and rows[2].p.tone == "accent" and rows[1].p.tone == nil)
local tap = find(all, function(node) return node.p.key == "keep-drawer-other=" .. FORM .. ":1" end)
check("Other… has its tap field, so a tap raises the phone's keyboard", tap ~= nil and Fake.has_class(tap.node, "ar-keep-tap"))

do
	local moved = FormAnswers.start(fixture.ask_form(FORM), published, published.live :: C.Live)
	assert(moved ~= nil, "the card's answers do not start")
	FormAnswers.apply(moved, { go = true })
	local folded_list = list_with(FORM, published)
	local folded_agent = Model.by_pane(folded_list.agents, FORM) :: C.Agent
	local folded_ctx = ctx_of(folded_list, FORM)
	folded_ctx.ui.open = nil
	folded_ctx.forms = { [FORM] = moved }
	local folded = VDrawer.folded(folded_ctx, folded_agent)
	local summary = find(paths(folded, FORM), function(node) return node.p.role == "omp.ask.summary" end)
	local title = if summary ~= nil then summary.node.p.spans[2].t else nil
	check("the closed drawer names the card's tab while omp still shows the first tab", title == "Checks", tostring(title))
end

-- A tap on a row, on Other… and on a tab: the card's acts.
local calls: { string } = {}
Drawer.wire({
	perform = function(_roster, act, value)
		table.insert(calls, act .. "=" .. tostring(value))
	end,
	form_change = function(_roster, _agent, change)
		table.insert(calls, "form-tab=" .. tostring(change.tab))
		return "changed"
	end,
	send_answer = function(_roster, _agent, _dialog, _live, payload)
		table.insert(calls, "send=" .. (if payload.cancel then "cancel" else tostring(payload.tab_to)))
		return true
	end,
	make_action = function() return nil end,
	identity = function() return {} end,
	answer_form_field = function(_roster, _agent, fi)
		table.insert(calls, "other-field=" .. fi)
	end,
	open_field = function() end,
	commit = function() return false end,
	find_agent = function(found: any, pane: number?)
		return Model.by_pane(if found ~= nil then found.agents else nil, pane)
	end,
	drop_form = function(_roster, pane)
		table.insert(calls, "drop=" .. pane)
	end,
})
local roster = { ui = ctx.ui, list = list, forms = {} }
do
	local both = if options ~= nil then options.path .. "." .. rows[3].p.key else ""
	calls = {}
	check("a tap on a row is the drawer's", Drawer.select(roster, { ev = "select", id = options and options.path, item = both }))
	check("it picks the option on the card", calls[1] == "answer-field=" .. FORM .. ":1:3", calls[1])
	calls = {}
	Drawer.select(roster, { ev = "select", id = options and options.path, item = options and (options.path .. "." .. rows[4].p.key) })
	check("a tap on Other… opens its field on the card", calls[1] == "other-field=1", calls[1])
	local tabs = find(all, function(node) return node.k == "tabs" end)
	calls = {}
	local items = if tabs ~= nil then tabs.node.p.items else {}
	Drawer.select(roster, { ev = "select", id = tabs and tabs.path, item = items[2] and items[2].id })
	check("a tap on tab 2 moves the card's tab forward", calls[1] == "form-tab=1", calls[1])
	calls = {}
	check("the tabs' stray select (its own path) does nothing", Drawer.select(roster, { ev = "select", id = tabs and tabs.path, item = tabs and tabs.path }) and #calls == 0)
	check("a select elsewhere is not the drawer's", not Drawer.select(roster, { ev = "select", id = "main.app.other", item = "x" }))
end

-- Hide folds this ask's drawer on the card; the next ask shows open.
do
	VDrawer.hide(ctx.ui, FORM, tostring((mine.tree :: any).id))
	local folded = VDrawer.card(ctx, agent, stub_field)
	local bar = folded ~= nil and find(paths(folded, FORM), function(node) return node.p.role == "omp.editor.ask.hidden" end)
	check("Hide draws omp's hidden bar", bar ~= nil and bar ~= false)
	VDrawer.hide(ctx.ui, FORM, "another ask")
	local open = VDrawer.card(ctx, agent, stub_field)
	check("a fold of another ask leaves this one open", open ~= nil and find(paths(open, FORM), function(node) return node.p.role == "ar.dw.ask" end) ~= nil)
	VDrawer.hide(ctx.ui, FORM, nil)
end

-- Two rosters (two windows) show the same agent under their own card paths:
-- each keeps its own drawer, rows and fields.
do
	local at_a = "main.app.body.lanes.a.needs.body.inner.a" .. FORM
	local at_b = "main.app.body.projects.inner.p1.body.a" .. FORM
	local ctx_a = ctx_of(list, FORM)
	ctx_a.card_path = function(_agent: any): string return at_a end
	local ctx_b = ctx_of(list, FORM)
	ctx_b.card_path = function(_agent: any): string return at_b end
	local drawn_a = VDrawer.card(ctx_a, agent, stub_field)
	local drawn_b = VDrawer.card(ctx_b, agent, stub_field)
	local list_a = options_in(paths_at(drawn_a, at_a .. ".scroll.inner"))
	local list_b = options_in(paths_at(drawn_b, at_b .. ".scroll.inner"))
	check("a roster finds its drawer's rows after another roster drew the same agent", list_a ~= nil and VDrawer.target(ctx_a.ui, list_a.path) == FORM)
	check("a roster does not take another roster's rows", list_a ~= nil and VDrawer.target(ctx_b.ui, list_a.path) == nil)
	check("the other roster finds its own", list_b ~= nil and VDrawer.target(ctx_b.ui, list_b.path) == FORM)
end

-- A crew member draws with a copy of the roster's `ui` (lib/v_crew.luau): its
-- drawer's state still goes by the roster's own, which the taps use.
do
	local root_ctx = ctx_of(list, FORM)
	root_ctx.ui_root = root_ctx.ui
	local member_ctx = table.clone(root_ctx)
	member_ctx.ui = table.clone(root_ctx.ui)
	local drawn_m = VDrawer.card(member_ctx, agent, stub_field)
	local list_m = if drawn_m ~= nil then options_in(paths(drawn_m, FORM)) else nil
	check("a crew member's drawer answers to the roster's own ui", list_m ~= nil and VDrawer.target(root_ctx.ui, list_m.path) == FORM)
	check("not to the copy the member drew with", list_m ~= nil and VDrawer.target(member_ctx.ui, list_m.path) == nil)
end

-- A form tab omp drew while you were on another tab of the crew stays at
-- hand: back on the lead's tab the card draws it, not omp's other tab dimmed
-- and inert (VDrawer.remember from Crew.card; until 0.266 the lead's thrown
-- away card did this).
do
	local Crew = require("../lib/v_crew")
	local function on_tab(dialog: any, n: number): any
		local moved = clone(dialog)
		local function go(node: any): boolean
			if type(node) ~= "table" then return false end
			if node.k == "tabs" and type(node.p) == "table" and node.p.role == "omp.ask.questions" then
				node.p.active = node.p.items[n].id
				return true
			end
			for _, kid in node.c or {} do
				if go(kid) then return true end
			end
			return false
		end
		assert(go(moved.tree), "no question tabs in the drawer")
		return moved
	end
	local function crew_of(): (C.List, C.Agent)
		local crew_list = list_with(FORM, mine)
		local lead = Model.by_pane(crew_list.agents, FORM) :: C.Agent
		local worker = Model.by_pane(crew_list.agents, 101) :: C.Agent
		lead.crew, worker.crew, worker.hidden_in_crew = FORM, FORM, true
		crew_list.crews = { { root = FORM, members = { FORM, 101 }, needs = { 101 }, lane = "needs", edges = {} } }
		return crew_list, lead
	end
	local function stale_after(first_on_worker: boolean): number
		local crew_list, lead = crew_of()
		local crew_ctx = ctx_of(crew_list, FORM)
		crew_ctx.ui_root = crew_ctx.ui
		if first_on_worker then
			Crew.card(crew_ctx, lead, (crew_list.crews :: any)[1], {})
		end
		lead.dialog = on_tab(lead.dialog, 2)
		crew_ctx.ui.crew_pick = { [FORM] = FORM }
		local back = Crew.card(crew_ctx, lead, (crew_list.crews :: any)[1], {})
		return #Fake.by_class(back, "ar-dw-stale")
	end
	check("omp on another tab, with no copy of the card's tab, the drawer draws dimmed", stale_after(false) > 0)
	check("a tab omp drew while you were on the worker's tab is still there", stale_after(true) == 0)
end

-- No drawer nodes: the card draws its own rows.
do
	local bare = clone(mine)
	bare.tree = nil
	local plain_list = list_with(FORM, bare)
	check("without omp's nodes the card keeps its own rows", VDrawer.card(ctx_of(plain_list, FORM), Model.by_pane(plain_list.agents, FORM) :: C.Agent, stub_field) == nil)
end

-- A plain ask (omp 18.15's shape): its options in their wrapper, Other…'s tap
-- field, and the field's path kept for omp's own field step.
do
	local plain = Ask.dialog(read(SHIP))
	local ship_list = list_with(SHIP, plain)
	local ship = Model.by_pane(ship_list.agents, SHIP) :: C.Agent
	local ship_ctx = ctx_of(ship_list, SHIP)
	local ship_drawn = VDrawer.card(ship_ctx, ship, stub_field)
	local ship_all = if ship_drawn ~= nil then paths(ship_drawn, SHIP) else {}
	check("a plain ask's drawer draws", ship_drawn ~= nil)
	check("its Other… has its tap field", find(ship_all, function(node) return node.p.key == "keep-drawer-other=" .. SHIP end) ~= nil)
	local list_entry = options_in(ship_all)
	local parent = if list_entry ~= nil then string.gsub(list_entry.path, "%.opts%.[^%.]+$", "") else ""
	ship_ctx.ui.editing = SHIP
	ship_ctx.ui.answer_input = { pane = SHIP, key = "other", question = plain.question }
	ship_ctx.ui.answers = { [tostring(SHIP)] = { question = plain.question, pick = "other" } }
	check("Other's field has its path before it draws", VDrawer.field_base(ship_ctx.ui, ship) == parent .. ".opts.g0.other", tostring(VDrawer.field_base(ship_ctx.ui, ship)))
	-- omp opens its own field (another root, the editor one level down): the
	-- card's field keeps the same path, so the focus and the keyboard stay.
	local before = read(SHIP)
	local events = Ask.plan(before, { question = plain.question, step = "question", pick = "other" })
	for _, ev in events or {} do
		fixture.verbs.event(SHIP, ev)
	end
	local step = Ask.dialog(read(SHIP))
	check("omp shows its own field for Other…", step.live ~= nil and step.live.step == "custom", if step.live ~= nil then step.live.step else "no live")
	local custom_list = list_with(SHIP, step)
	local custom = Model.by_pane(custom_list.agents, SHIP) :: C.Agent
	local custom_ctx = ctx_of(custom_list, SHIP, ship_ctx.ui)
	custom_ctx.ui.answer_input = { pane = SHIP, key = "other", question = step.question }
	local custom_drawn = VDrawer.card(custom_ctx, custom, stub_field)
	check("the field step draws the card's field", custom_drawn ~= nil and find(paths(custom_drawn, SHIP), function(node) return node.p.key == "other" and Fake.has_class(node, "stub-field") end) ~= nil)
	check("the card's field keeps its path through omp's field step", VDrawer.field_base(custom_ctx.ui, custom) == parent .. ".opts.g0.other", tostring(VDrawer.field_base(custom_ctx.ui, custom)))
	-- A focus queued for the card's own field before the drawer drew the card
	-- (a tap on a closed card's field) goes to the drawer's field instead.
	local card_other = C.path_card("needs", SHIP) .. ".scroll.inner.ask.other.editor"
	check("a focus queued for the card's own field goes to the drawer's", VDrawer.focus_now(custom_ctx.ui, custom, card_other) == parent .. ".opts.g0.other.editor")
	check("a focus elsewhere stays", VDrawer.focus_now(custom_ctx.ui, custom, "main.app") == "main.app")
	-- omp's note step opened in its pane: the card's field has the default key
	-- (`other`), so its path has no `target`, as the card's field draws it.
	local noting = clone(step)
	noting.live.step = "note"
	local note_list = list_with(SHIP, noting)
	local note_agent = Model.by_pane(note_list.agents, SHIP) :: C.Agent
	local note_ctx = ctx_of(note_list, SHIP, { editing = SHIP })
	VDrawer.card(note_ctx, note_agent, stub_field)
	check("a note step's field with the default key has no target", VDrawer.field_base(note_ctx.ui, note_agent) == parent .. ".opts.g0.other", tostring(VDrawer.field_base(note_ctx.ui, note_agent)))
end

-- A form's note step from omp's pane: its Save sends the card's field.
do
	local tree = { id = "n1", k = "col", p = { role = "omp.overlay.hook-editor" }, c = {
		{ id = "n1e", k = "col", p = { role = "omp.hook-editor.line" }, c = { { id = "n1e.input", k = "editor", p = { text = "" } } } },
		{ id = "n1.actions", k = "row", p = { role = "omp.actions" }, c = {
			{ id = "n1.actions/cancel", k = "button", p = { role = "omp.btn", text = "Keep", actions = { click = "cancel" } } },
			{ id = "n1.actions/save-note", k = "button", p = { role = "omp.btn", text = "Save", actions = { click = "save-note" } } },
		} },
	} }
	local dialog = { question = "Channel", options = {}, live = { step = "note", form = nil, picked = {}, multi = false, other = false }, tree = tree }
	local raw = clone(sample.list)
	local noted = clone(raw.agents[1])
	noted.pane, noted.dialog = 9300, dialog
	local note_list = { agents = { noted } }
	local note_ctx = ctx_of(note_list :: any, 9300, { editing = 9300 })
	local drawn_note = VDrawer.card(note_ctx, noted :: any, stub_field)
	local save = drawn_note ~= nil and find(paths(drawn_note, 9300), function(node) return node.k == "button" and node.p.text == "Save" end)
	check("a form note's Save sends the card's field", save ~= nil and save ~= false and save.node.p.actions ~= nil and save.node.p.actions.click == "send=9300")
end

-- Note goes on the row a tap touched last, in whichever field; a new ask
-- starts again (its root's id is new).
do
	local two = {
		question = "Two fields",
		options = {},
		live = { step = "question", form = true, at = 1, of = 1, picked = {}, multi = false, other = false, fields = {
			{ kind = "one", label = "First", options = { "a", "b" }, picked = { true }, other = false },
			{ kind = "one", label = "Second", options = { "c", "d", "e" }, picked = {}, other = false },
		} },
		tree = { id = "t2", k = "col", p = { role = "omp.editor.ask" }, c = {} },
	}
	local agent2 = clone(sample.list.agents[1])
	agent2.pane, agent2.state, agent2.dialog = 9301, "waiting_input", two
	local list2 = { agents = { agent2 } }
	local ctx2 = ctx_of(list2 :: any, 9301)
	local roster2 = { ui = ctx2.ui, list = list2, forms = {} }
	VDrawer.card(ctx2, agent2 :: any, stub_field)
	VDrawer.touch(roster2.ui, 9301, 2, 3)
	calls = {}
	Drawer.act(roster2, "drawer-note", "9301")
	check("Note notes the row touched last, in the second field", calls[1] == "answer-note=9301:2:3", calls[1])
	two.tree = { id = "t3", k = "col", p = { role = "omp.editor.ask" }, c = {} }
	VDrawer.card(ctx2, agent2 :: any, stub_field)
	calls = {}
	Drawer.act(roster2, "drawer-note", "9301")
	check("a new ask forgets the old ask's touched row", calls[1] == "answer-note=9301:1:1", calls[1])
end

-- omp's tab follows the card's form tab: once per tab, again when omp's dialog
-- changed, and again after the form went and came back.
do
	local moved = FormAnswers.start(fixture.ask_form(FORM), published, published.live :: C.Live)
	assert(moved ~= nil, "the card's answers do not start")
	FormAnswers.apply(moved, { go = true })
	local tab2 = list_with(FORM, FormAnswers.dialog(moved))
	local form_agent = Model.by_pane(tab2.agents, FORM) :: C.Agent
	local sent: { any } = {}
	local roster3 = { ui = ctx_of(tab2, FORM).ui, list = tab2, forms = { [FORM] = moved } }
	local hooks_seen = {
		perform = function() end,
		form_change = function() return "changed" end,
		send_answer = function() return true end,
		make_action = function(roster, act, pane, _identity, payload)
			table.insert(sent, { roster = roster, act = act, pane = pane, payload = payload })
			return nil
		end,
		identity = function() return {} end,
		answer_form_field = function() end,
		open_field = function() end,
		commit = function() return false end,
		find_agent = function(found: any, pane: number?)
			return Model.by_pane(if found ~= nil then found.agents else nil, pane)
		end,
		drop_form = function() end,
	}
	Drawer.wire(hooks_seen)
	Drawer.after(roster3)
	check("the card on tab 2 moves omp's tab", #sent == 1 and sent[1].act == "answer" and sent[1].payload.tab_to == 2, tostring(#sent))
	Drawer.after(roster3)
	check("the same move does not go twice at once", #sent == 1, tostring(#sent))
	local newer = clone(moved.truth)
	newer.question = "Checks"
	moved.truth = newer
	Drawer.after(roster3)
	check("a move goes again once omp's dialog changed", #sent == 2 and sent[2].payload.question == "Checks", tostring(#sent))
	local gone = form_agent.dialog
	form_agent.dialog = nil
	Drawer.after(roster3)
	form_agent.dialog = gone
	moved.truth = newer
	Drawer.after(roster3)
	check("a form that went and came back moves again at once", #sent == 3, tostring(#sent))

	local second_store = FormAnswers.start(fixture.ask_form(FORM), newer, newer.live)
	assert(second_store ~= nil, "the second card's answers do not start")
	FormAnswers.apply(second_store, { go = true })
	local second_list = list_with(FORM, FormAnswers.dialog(second_store))
	local second = { ui = ctx_of(second_list, FORM).ui, list = second_list, forms = { [FORM] = second_store } }
	Drawer.after(second)
	check("two rosters can each send a quiet tab move to the same pane", #sent == 4 and sent[4].roster == second and sent[4].payload.tab_to == 2,
		tostring(#sent) .. " moves")
	second.list = { agents = {} }
	Drawer.after(second)
	local count = #sent
	Drawer.after(roster3)
	check("losing a pane in one roster does not clear another roster's pending move", #sent == count, tostring(#sent - count) .. " extra moves")

	local focused = 0
	hooks_seen.perform = function(_, act)
		assert(act == "answer-go")
		FormAnswers.apply(moved, { go = true })
		FormAnswers.show(moved, form_agent)
	end
	hooks_seen.answer_form_field = function(r, a, field)
		r.ui.editing = a.pane
		r.ui.answer_input = { pane = a.pane, question = a.dialog.question, key = "f" .. field }
	end
	hooks_seen.open_field = function() focused += 1 end
	Drawer.wire(hooks_seen)
	Drawer.act(roster3, "drawer-next", tostring(FORM))
	Drawer.after(roster3)
	check("Next enters the text field but waits for omp's tab before focusing", roster3.ui.editing == FORM and focused == 0)
	local tabs = find(paths(moved.truth.tree, FORM), function(node) return node.k == "tabs" end)
	assert(tabs ~= nil)
	tabs.node.p.active = tabs.node.p.items[3].id
	FormAnswers.show(moved, form_agent)
	Drawer.after(roster3)
	Drawer.after(roster3)
	check("the text field takes focus once when its tab arrives", focused == 1)
end

-- The plans the drawer adds: omp's tab by its place, and omp's Cancel.
do
	local now = read(FORM)
	local events = Ask.plan(now, { question = published.question, step = "question", tab_to = 2 })
	check("tab_to selects omp's tab 2", events ~= nil and #events == 1 and events[1].ev == "select" and events[1].id == now.tabs_id and events[1].item == now.tab_ids[2])
	if events ~= nil then
		fixture.verbs.event(FORM, events[1])
	end
	check("the pane then draws tab 2", read(FORM).active == 2, tostring(read(FORM).active))
	local refused = Ask.plan(read(FORM), { question = published.question, step = "question", tab_to = 9 })
	check("a tab the drawer lacks is refused", refused == nil)
	local after = read(FORM)
	local cancel = Ask.plan(after, { question = Ask.dialog(after).question, step = "question", cancel = true })
	check("Cancel plans omp's own cancel", cancel ~= nil and #cancel == 1 and cancel[1].act == "cancel", if cancel ~= nil then tostring(cancel[1].act) else "refused")
	if cancel ~= nil then
		fixture.verbs.event(FORM, cancel[1])
	end
	check("the pane's ask is gone after Cancel", fixture.verbs.dialog(FORM) == nil)
end

-- omp 19's card (tests/samples/cards.luau): drawn as omp draws it, its
-- fields from the card's answers, one open in the card and the rest folded
-- with their pills; a tap on a folded field opens it in the card only.
do
	local json = require("./helpers/json")
	local cards = require("./samples/cards")
	local Form = require("../lib/form")
	local CARD = 9240
	local html = '<form><p>Context line before the questions.</p><fieldset><legend>Pick one channel</legend><p>Stable gets fixes first.</p><label><input type="radio" name="channel" value="stable" checked> Stable</label><label><input type="radio" name="channel" value="beta"> Beta</label></fieldset><fieldset><legend>Checks to run</legend><label><input type="checkbox" name="checks" value="lint"> Lint</label><label><input type="checkbox" name="checks" value="tests"> Tests</label></fieldset><fieldset><legend>Text</legend><label>Comment <input type="text" name="comment"></label><label>Tier <select name="tier"><option value="free">Free</option><option value="pro">Pro</option></select></label></fieldset></form>'
	local spec = Form.parse(html)
	local was = FormAnswers.source
	FormAnswers.source = function(_pane: number): any
		return spec
	end
	local read = Ask.read(json.decode(cards.pills)) :: Ask.Read
	local card_list = list_with(CARD, Ask.dialog(read))
	local card_agent = Model.by_pane(card_list.agents, CARD) :: C.Agent
	local card_ctx = ctx_of(card_list, CARD)
	local drawn_card = VDrawer.card(card_ctx, card_agent, stub_field)
	local card_all = if drawn_card ~= nil then paths(drawn_card, CARD) else {}
	local root_card = find(card_all, function(node) return node.p.role == "omp.ask.card" end)
	check("card: omp 19's card is the drawer", root_card ~= nil and root_card.path == C.path_card("needs", CARD) .. ".scroll.inner.ask.drawer")
	local function in_role(role: string): { any }
		local out = {}
		for _, entry in card_all do
			if entry.node.p.role == role then
				table.insert(out, entry.node)
			end
		end
		return out
	end
	local opened = in_role("omp.ask.open")
	local legends = {}
	for _, node in in_role("omp.ask.legend") do
		table.insert(legends, node.p.spans[1].t)
	end
	local radios = in_role("omp.ask.option")
	check("card: every field is open in the card, each fieldset with its legend, and nothing folds",
		#opened == 3 and table.concat(legends, "|") == "Pick one channel|Checks to run|Text" and #in_role("omp.ask.fold") == 0 and #in_role("omp.ask.pill") == 0,
		table.concat(legends, "|"))
	check("card: the channel's radios (Other included) and the tier's, Stable picked",
		#radios == 5 and radios[1].p.tone == "accent", tostring(#radios))
	-- A fieldset's own text, which omp's tree shows only for its open
	-- fieldset, comes from the form, under its legend (2026-11-25, ARENA's
	-- 19 fieldsets each said what to judge in a <p>).
	local said_in_fieldset = false
	for _, node in opened[1] ~= nil and opened[1].c or {} do
		if node.p.role == "omp.ask.text" and node.p.spans[1].t == "Stable gets fixes first." then
			said_in_fieldset = true
		end
	end
	check("card: a fieldset's text shows under its legend", said_in_fieldset)
	-- A fieldset's table, code and list, which omp 19.4 draws only for the
	-- fieldset it shows open, come from the form too, in omp's roles.
	do
		local rich = string.gsub(html, "<legend>Checks to run</legend>",
			"<legend>Checks to run</legend><table><tr><th>Check</th><th>Time</th></tr><tr><td>Lint</td><td>1 min</td></tr></table>"
				.. "<pre>make check</pre><ul><li>Runs on CI</li><li>Blocks merge</li></ul><img src=\"x.png\" alt=\"Last run\">")
		local rich_spec = Form.parse(rich)
		FormAnswers.source = function(_pane: number): any
			return rich_spec
		end
		local drawn_rich = VDrawer.card(ctx_of(card_list, CARD), card_agent, stub_field)
		local by_role: { [string]: any } = {}
		for _, entry in (if drawn_rich ~= nil then paths(drawn_rich, CARD) else {}) do
			local role = entry.node.p.role
			if role ~= nil and by_role[role] == nil then
				by_role[role] = entry.node
			end
		end
		local tbl, pre, bullets = by_role["omp.ask.table"], by_role["omp.ask.pre"], by_role["omp.ask.bullets"]
		-- The table wraps its cells as a reply's table does: every column
		-- stays (Tern's `table` node hid the ones too wide for a phone).
		local grid = tbl ~= nil and tbl.c ~= nil and tbl.c[1] or nil
		local thead = grid ~= nil and grid.c[1] or nil
		local tbody = grid ~= nil and grid.c[2] or nil
		check("card: a fieldset's table draws with its header and rows",
			tbl ~= nil and tbl.k == "el" and tbl.p.class == "ar-mk-tbl" and grid.p.tag == "table"
				and thead.c[1].c[2].p.tag == "th" and thead.c[1].c[2].p.text == "Time"
				and #tbody.c == 1 and tbody.c[1].c[1].p.tag == "td" and tbody.c[1].c[1].p.text == "Lint")
		check("card: its code and its list draw as omp's", pre ~= nil and pre.k == "code" and pre.p.text == "make check" and bullets ~= nil and #bullets.c == 2)
		local alt = false
		for _, entry in (if drawn_rich ~= nil then paths(drawn_rich, CARD) else {}) do
			if entry.node.k == "text" and type(entry.node.p.spans) == "table" and entry.node.p.spans[1] ~= nil and entry.node.p.spans[1].t == "▣ Last run" then
				alt = true
			end
		end
		check("card: a picture shows its alt text", alt)
		FormAnswers.source = function(_pane: number): any
			return spec
		end
	end
	-- A form without fieldsets: omp 19.4 draws its <p> and <ul> in the
	-- first field's group, not in its intro, so they come from the form
	-- (2026-12-04: the card showed only "Your sentence" and its field).
	do
		local radios = ""
		for n = 1, 8 do
			radios ..= string.format('<label><input type="radio" name="many" value="%d"> Option %d</label>', n, n)
		end
		local loose_spec = Form.parse('<form><p>The branch is pushed.</p><ul><li>Idea one</li><li>Idea two</li></ul>'
			.. '<label>First <input name="first" required></label><label>Long <textarea name="long"></textarea></label>'
			.. '<p>Many</p>' .. radios .. '<p>Closing note.</p></form>')
		FormAnswers.source = function(_pane: number): any
			return loose_spec
		end
		local LOOSE = 9243
		local loose_list = list_with(LOOSE, Ask.dialog(Ask.read(json.decode(cards.more)) :: Ask.Read))
		local drawn_loose = VDrawer.card(ctx_of(loose_list, LOOSE), Model.by_pane(loose_list.agents, LOOSE) :: C.Agent, stub_field)
		local order: { string } = {}
		for _, entry in (if drawn_loose ~= nil then paths(drawn_loose, LOOSE) else {}) do
			local p = entry.node.p
			if (p.role == "omp.ask.text" or p.role == "omp.ask.label") and type(p.spans) == "table" then
				local line = ""
				for _, s in p.spans do
					line ..= s.t
				end
				table.insert(order, line)
			end
		end
		local seen = table.concat(order, "|")
		check("card: a loose form's text and list lead its first field, its closing text follows the last",
			string.find(seen, "^The branch is pushed%.|• Idea one|• Idea two|First %*|Long|.*Closing note%.$") ~= nil, seen)
		FormAnswers.source = function(_pane: number): any
			return spec
		end
	end
	-- The card's answers draw over omp's even when the agent this render
	-- holds carries omp's dialog. The stored pick and the pane's pick can
	-- differ.
	do
		local STORED = 9242
		local stored_list = list_with(STORED, Ask.dialog(read))
		local stored_agent = Model.by_pane(stored_list.agents, STORED) :: C.Agent
		local truth = stored_agent.dialog :: C.Dialog
		local state = FormAnswers.start(spec, truth, truth.live :: C.Live)
		check("card: a store starts from the sample", state ~= nil)
		if state ~= nil then
			FormAnswers.apply(state, { field = 1, pick = 2 })
			local stored_ctx = ctx_of(stored_list, STORED)
			stored_ctx.forms = { [STORED] = state }
			local drawn = VDrawer.card(stored_ctx, stored_agent, stub_field)
			local stored_radios = {}
			for _, entry in (if drawn ~= nil then paths(drawn, STORED) else {}) do
				if entry.node.p.role == "omp.ask.option" then
					table.insert(stored_radios, entry.node)
				end
			end
			check("card: the rows draw the card's answers, not the agent's copy of omp's",
				#stored_radios == 5 and stored_radios[1].p.tone == nil and stored_radios[2].p.tone == "accent", tostring(#stored_radios))
		end
	end
	local checks = in_role("omp.ask.check")
	check("card: the checks show in full from the form (Other included), Tests checked",
		#checks == 3 and checks[2].p.icon == "check" and checks[2].p.tone == "accent", tostring(#checks))
	local comment = Fake.by_key(drawn_card, "f3")
	check("card: the text field is the card's own field, its hint the form's question",
		comment ~= nil and Fake.by_key(comment, "ph") ~= nil and Fake.by_key(comment, "ph").p.text == "Comment…")
	check("card: Cancel, Note and Submit while a field is a choice", #in_role("omp.btn") == 3)
	local NOTED = 9241
	local noted_list = list_with(NOTED, Ask.dialog(read))
	-- A tap the card could not take: the failure line sits in the card,
	-- right above omp's buttons, for that question only.
	local refused_ctx = ctx_of(noted_list, NOTED)
	local noted_agent = Model.by_pane(noted_list.agents, NOTED) :: C.Agent
	refused_ctx.ui.form_refused = { pane = NOTED, question = (noted_agent.dialog :: C.Dialog).question, id = tostring(((noted_agent.dialog :: C.Dialog).tree :: any).id), at = 0 }
	local function refusal(drawn: any): (any?, any?)
		local function go(node: any): (any?, any?)
			if type(node) ~= "table" or type(node.c) ~= "table" then
				return nil, nil
			end
			for i, kid in node.c do
				if type(kid) == "table" and type(kid.p) == "table" and type(kid.p.class) == "string" and string.find(kid.p.class, "ar-dw-refused", 1, true) then
					return kid, node.c[i + 1]
				end
			end
			for _, kid in node.c do
				local found, next_kid = go(kid)
				if found ~= nil then
					return found, next_kid
				end
			end
			return nil, nil
		end
		return go(drawn)
	end
	local line, after = refusal(VDrawer.card(refused_ctx, noted_agent, stub_field))
	check("card: a refused tap's line sits right above omp's buttons",
		line ~= nil and after ~= nil and type(after.p) == "table" and after.p.role == "omp.actions")
	refused_ctx.ui.form_refused = { pane = NOTED, question = (noted_agent.dialog :: C.Dialog).question, id = "an earlier ask", at = 0 }
	check("card: no line for another ask with the same question", (refusal(VDrawer.card(refused_ctx, noted_agent, stub_field))) == nil)
	-- A pick changes its row only: every field stays open, and the next
	-- field does not take its place (user, 2026-11-20: "no auto advance").
	do
		local PICK = 9243
		local pick_list = list_with(PICK, Ask.dialog(read))
		local pick_agent = Model.by_pane(pick_list.agents, PICK) :: C.Agent
		local truth = pick_agent.dialog :: C.Dialog
		local state = FormAnswers.start(spec, truth, truth.live :: C.Live) :: any
		FormAnswers.show(state, pick_agent)
		local pick_ctx = ctx_of(pick_list, PICK)
		pick_ctx.forms = { [PICK] = state }
		Drawer.wire({
			perform = function(_roster, act, value)
				local fi, n = string.match(value or "", "^%d+:(%d+):(%d+)$")
				if act == "answer-field" and fi ~= nil then
					FormAnswers.apply(state, { field = tonumber(fi), pick = tonumber(n) })
					FormAnswers.show(state, pick_agent)
				end
			end,
			commit = function() return false end,
			find_agent = function(found: any, pane: number?)
				return Model.by_pane(if found ~= nil then found.agents else nil, pane)
			end,
		} :: any)
		local pick_roster = { ui = pick_ctx.ui, list = pick_list, forms = pick_ctx.forms }
		-- The open groups, the channel's list and its rows.
		local function drawn_card(): (number, any?, { any })
			local drawn = VDrawer.card(pick_ctx, pick_agent, stub_field)
			local groups, list, rows = 0, nil, {}
			for _, entry in (if drawn ~= nil then paths(drawn, PICK) else {}) do
				local role = entry.node.p.role
				if role == "omp.ask.open" then
					groups += 1
				elseif role == "omp.ask.options" and list == nil then
					list = entry
				elseif role == "omp.ask.option" and list ~= nil and #rows < 3 and string.sub(entry.path, 1, #list.path) == list.path then
					table.insert(rows, entry.node)
				end
			end
			return groups, list, rows
		end
		local _, list, rows = drawn_card()
		check("card pick: the channel's rows draw", list ~= nil and #rows == 3, tostring(#rows))
		Drawer.select(pick_roster, { ev = "select", id = list and list.path, item = list and (list.path .. "." .. rows[2].p.key) })
		local groups
		groups, list, rows = drawn_card()
		check("card pick: Beta is picked and every field stays open",
			groups == 3 and #rows == 3 and rows[2].p.tone == "accent" and rows[1].p.tone == nil, tostring(groups))
	end
	-- An empty text field's hint is the form's placeholder.
	do
		local HINT = 9244
		local hinted = string.gsub(html, 'name="comment">', 'name="comment" placeholder="Say why">')
		local hint_spec = Form.parse(hinted)
		FormAnswers.source = function(_pane: number): any
			return hint_spec
		end
		local hint_list = list_with(HINT, Ask.dialog(read))
		local drawn = VDrawer.card(ctx_of(hint_list, HINT), Model.by_pane(hint_list.agents, HINT) :: C.Agent, stub_field)
		local field = if drawn ~= nil then Fake.by_key(drawn, "f3") else nil
		local ph = if field ~= nil then Fake.by_key(field, "ph") else nil
		check("card: an empty text field's hint is the form's placeholder", ph ~= nil and ph.p.text == "Say why", if ph ~= nil then ph.p.text else "none")
	end
	FormAnswers.source = was
end

-- omp 19.4's swipe deck (scenario deck): omp's card drawn as it is, its
-- buttons and swipes the card's acts, each act one answer to omp at once,
-- through to the tally and Submit.
do
	local DECK = 9240
	check("the deck scenario switches on", fixture.set("deck") and fixture.scenario() == "deck")
	local function drawn_deck(): (any?, C.Dialog, C.Agent)
		local dialog = Ask.dialog(read(DECK))
		local deck_list = list_with(DECK, dialog)
		local agent = Model.by_pane(deck_list.agents, DECK) :: C.Agent
		return VDrawer.card(ctx_of(deck_list, DECK), agent, stub_field), dialog, agent
	end
	local drawn, dialog, agent = drawn_deck()
	local _, live = Model.live(agent)
	check("the deck reads back from the list", live ~= nil and live.deck ~= nil and live.deck.at == 1 and live.deck.of == 3 and #dialog.options == 3)
	local all = if drawn ~= nil then paths(drawn, DECK) else {}
	local clicks: { [string]: string } = {}
	local swipe: any = nil
	local card_path: string? = nil
	local undo_off: any = nil
	local keys_shown, title = false, nil
	for _, entry in all do
		local p = entry.node.p
		if entry.node.k == "button" and type(p.actions) == "table" then
			clicks[p.text] = p.actions.click
			if p.text == "↺" then
				undo_off = p.disabled
			end
		elseif p.role == "omp.swipe.card" then
			swipe, card_path = p.actions and p.actions.swipe, entry.path
		elseif p.role == "omp.swipe.done.keys" then
			keys_shown = true
		elseif p.role == "omp.swipe.title" and card_path ~= nil and string.sub(entry.path, 1, #card_path) == card_path then
			title = p.spans[1].t
		end
	end
	check("the card on top is omp's, with its title", title == "N+1 queries in /orders", tostring(title))
	-- Each act names the pane, the card on top and omp's card (the ask) it was drawn for.
	local one = DECK .. ":1:d" .. DECK
	check("omp's buttons are the card's acts, each naming card 1 of this ask; Undo off on the first card",
		clicks["♥"] == "drawer-yes=" .. one and clicks["✕"] == "drawer-no=" .. one and clicks["↑"] == "drawer-skip=" .. one
			and clicks.Submit == "drawer-submit=" .. one and clicks.Cancel == "drawer-cancel=" .. one
			and clicks["↺"] == "drawer-undo=" .. one and undo_off == "Nothing to undo yet",
		tostring(clicks["♥"]) .. " " .. tostring(undo_off))
	check("the card swipes right for yes and left for no, not up (the roster scrolls)",
		swipe ~= nil and swipe.right == "drawer-yes=" .. one and swipe.left == "drawer-no=" .. one and swipe.up == nil)
	check("a deck gives the dialog keys no cursor stops (⌃1–⌃3 answer it)", #AskKeys.stops(dialog, live :: C.Live) == 0)

	-- Each act: Drawer.act's payload, planned on a fresh read, sent to the fixture's omp.
	local sent: { any } = {}
	Drawer.wire({
		perform = function() end,
		form_change = function() return nil end,
		send_answer = function(_roster, _agent, d, l, payload)
			payload.question, payload.step = d.question, l.step
			if payload.at == nil and l.deck ~= nil then
				payload.at = l.deck.at
			end
			table.insert(sent, payload)
			local events, why = Ask.plan(read(DECK), payload)
			for _, ev in events or {} do
				fixture.verbs.event(DECK, ev)
			end
			if events == nil then
				table.insert(sent, why)
			end
			return events ~= nil
		end,
		make_action = function() return nil end,
		identity = function() return {} end,
		answer_form_field = function() end,
		open_field = function() end,
		commit = function() return false end,
		find_agent = function(found: any, pane: number?)
			return Model.by_pane(if found ~= nil then found.agents else nil, pane)
		end,
		drop_form = function() end,
	})
	-- The act as the drawn card names it: the card on top and the ask it was drawn for.
	local function act(name: string, at: number?, answers: any?, ask: string?)
		local _, _, now_agent = drawn_deck()
		local roster_list = { agents = { now_agent } }
		local ui = ctx_of(roster_list :: any, DECK).ui
		ui.answers = answers
		local _, l = Model.live(now_agent)
		local card = at or (if l ~= nil and l.deck ~= nil then l.deck.at else 1)
		Drawer.act({ ui = ui, list = roster_list, forms = {} }, name, tostring(DECK) .. ":" .. card .. ":" .. (ask or ("d" .. DECK)))
	end
	act("drawer-yes")
	check("yes decides card 1: card 2 is on top", read(DECK).deck.at == 2 and sent[1].verdict == "yes" and sent[1].at == 1 and sent[1].ask == "d" .. DECK)
	act("drawer-no", 1)
	check("a swipe drawn for card 1 that arrives once card 2 is on top refuses", read(DECK).deck.at == 2 and sent[#sent] == "the deck moved on", tostring(sent[#sent]))
	local count = #sent
	act("drawer-no", nil, { [tostring(DECK)] = { id = "r1", question = Ask.dialog(read(DECK)).question, step = "question", done = false, at = 0 } })
	check("one answer at a time: a verdict while one is on its way sends nothing", #sent == count and read(DECK).deck.at == 2)
	act("drawer-no", nil, nil, "main/99")
	check("an act drawn for another ask sends nothing", #sent == count and read(DECK).deck.at == 2)
	-- A stamped deck act on a pane that shows no deck any more: dropped.
	do
		local card_read = Ask.read(require("./helpers/json").decode(require("./samples/cards").start)) :: Ask.Read
		local plain_list = list_with(DECK, Ask.dialog(card_read))
		local plain_agent = Model.by_pane(plain_list.agents, DECK) :: C.Agent
		Drawer.act({ ui = ctx_of(plain_list, DECK).ui, list = { agents = { plain_agent } }, forms = {} }, "drawer-cancel", tostring(DECK) .. ":2:d" .. DECK)
		Drawer.act({ ui = ctx_of(plain_list, DECK).ui, list = { agents = { plain_agent } }, forms = {} }, "drawer-submit", tostring(DECK) .. ":2:d" .. DECK)
		check("a deck's Cancel or Submit that finds another dialog sends nothing", #sent == count)
	end
	act("drawer-undo")
	check("undo takes it back", read(DECK).deck.at == 1)
	-- omp's own guard: a verdict on a card's node once that card is gone does nothing.
	fixture.verbs.event(DECK, { ev = "action", id = "d" .. DECK .. "/body/deck/k1", act = "yes" })
	check("a verdict on a card that is not on top changes nothing", read(DECK).deck.at == 1)
	act("drawer-no")
	act("drawer-skip")
	act("drawer-yes")
	local done = read(DECK)
	check("three verdicts: the tally's review", done.step == "review" and done.deck.done and #done.answers == 3)
	drawn = drawn_deck()
	keys_shown, clicks = false, {}
	for _, entry in (if drawn ~= nil then paths(drawn, DECK) else {}) do
		local p = entry.node.p
		if p.role == "omp.swipe.done.keys" then
			keys_shown = true
		elseif entry.node.k == "button" and type(p.actions) == "table" then
			clicks[p.text] = p.actions.click
		end
	end
	local tally = DECK .. ":4:d" .. DECK
	check("the done card leaves omp's keys out; Undo and Submit stay, naming the tally's place", not keys_shown and clicks["↺"] == "drawer-undo=" .. tally and clicks.Submit == "drawer-submit=" .. tally)
	act("drawer-undo", 3)
	check("an Undo drawn on the last card refuses once omp shows the tally", read(DECK).deck.done and sent[#sent] == "the deck moved on", tostring(sent[#sent]))
	act("drawer-submit")
	check("Submit sends the deck: the agent works", Ask.read(fixture.verbs.dialog(DECK)) == nil and sent[#sent].submit == true)
end

T.done()
