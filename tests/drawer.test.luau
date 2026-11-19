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
-- tern.now (ms): native controls hold their drawn state for a while after a
-- change (lib/v_drawer.luau `native_checked`).
local clock_ms = 0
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
		return clock_ms
	end,
	-- Native controls draw again after their hold (lib/drawer.luau `change`).
	timer = function(_ms: number, _fn: () -> ()) end,
}

local Ask = require("../lib/ask")
local C = require("../lib/contracts")
local Drawer = require("../lib/drawer")
local Fake = require("./helpers/fake_ui")
local FormAnswers = require("../lib/form_answers")
local Model = require("../lib/model")
local U = require("../lib/ui")
local VDrawer = require("../lib/v_drawer")
local fixture = require("../prototype/fixture")
local sample = require("./samples/model")
getfenv(fixture.set).tern = globals.tern
getfenv(Drawer.after).tern = globals.tern
getfenv(VDrawer.card).tern = globals.tern
fixture.enabled = true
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
local root = find(all, function(node) return node.p.role == "omp.editor.ask" end)
check("omp's root is the drawer, keyed `drawer`", root ~= nil and root.node.p.key == "drawer"
	and root.path == C.path_card("needs", FORM) .. ".scroll.inner.ask.drawer", if root ~= nil then root.path else "no root")
-- A field's options: native radios or checks in rows that are their labels,
-- in a form in the field's `opts` wrapper (lib/v_drawer.luau `form_options`).
local function options_in(entries: { { node: any, path: string } }): ({ node: any, path: string })?
	for _, entry in entries do
		if entry.node.k == "el" and Fake.has_class(entry.node, "ar-dw-rows") and string.match(entry.path, "%.opts%.[^%.]+$") ~= nil then
			return entry
		end
	end
	return nil
end
local options = options_in(all)
check("the options sit in their wrapper", options ~= nil, "no rows in an `opts` wrapper")
local rows = if options ~= nil then options.node.c else {}
local function label(row: any): string
	local text = Fake.by_class(row, "ar-dw-label")[1]
	return if text ~= nil then tostring(text.p.text) else ""
end
local function input_of(row: any): any
	return Fake.find(row, function(node) return node.p.tag == "input" end)
end
check("the rows are omp's: Beta, Stable, Both at once, Other…", #rows == 4 and label(rows[1]) == "Beta" and label(rows[2]) == "Stable" and label(rows[4]) == "Other…",
	#rows .. " rows")
local stable_in, beta_in = input_of(rows[2]), input_of(rows[1])
check("each row is a native radio of the field's group, valued by its option",
	stable_in ~= nil and stable_in.p.type == "radio" and string.match(stable_in.p.name, "^dw:" .. FORM .. ":%d+:1r$") ~= nil and stable_in.p.value == "2" and input_of(rows[4]).p.value == "other")
check("the card's pick checks Stable, not omp's Beta", stable_in ~= nil and stable_in.p.checked == true and beta_in ~= nil and beta_in.p.checked ~= true)
local tap = find(all, function(node) return node.p.key == "keep-drawer-other=" .. FORM .. ":1" end)
check("Other… has its tap field, so a tap raises the phone's keyboard", tap ~= nil and Fake.has_class(tap.node, "ar-keep-tap"))

-- A native control's change, Other… and a tab: the card's acts.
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
local roster = { ui = ctx.ui, list = list, forms = {}, cx = { render = function() end } }
do
	local group = stable_in.p.name
	calls = {}
	check("a native row's change is the drawer's", Drawer.change(roster, { ev = "change", id = options and options.path .. ".x.in", name = group, value = "3", checked = true, values = { [group] = "3" } }))
	check("it picks the option on the card", calls[1] == "answer-field=" .. FORM .. ":1:3", calls[1])
	calls = {}
	Drawer.change(roster, { ev = "change", id = options and options.path .. ".o.in", name = group, value = "other", checked = true, values = { [group] = "other" } })
	check("Other…'s change opens its field on the card", calls[1] == "other-field=1", calls[1])
	check("a change of another control is not the drawer's", not Drawer.change(roster, { ev = "change", id = "main.app.x", name = "theme", value = "dark" }))
	local gen = tonumber(string.match(group, "^dw:%d+:(%d+):")) :: number
	local stale = string.format("dw:%d:%d:1r", FORM, gen - 1)
	calls = {}
	check("a change from a control of another tab or ask changes nothing", Drawer.change(roster, { ev = "change", id = "x.opts.y.in", name = stale, value = "1", checked = true, values = { [stale] = "1" } }) and #calls == 0)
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
	check("a fold of another ask leaves this one open", open ~= nil and find(paths(open, FORM), function(node) return node.p.role == "omp.editor.ask" end) ~= nil)
	VDrawer.hide(ctx.ui, FORM, nil)
end

-- Two rosters (two windows) show the same agent under their own card paths:
-- each keeps its own drawer, tabs and fields.
do
	local at_a = "main.app.body.lanes.a.needs.body.inner.a" .. FORM
	local at_b = "main.app.body.projects.inner.p1.body.a" .. FORM
	local ctx_a = ctx_of(list, FORM)
	ctx_a.card_path = function(_agent: any): string return at_a end
	local ctx_b = ctx_of(list, FORM)
	ctx_b.card_path = function(_agent: any): string return at_b end
	local drawn_a = VDrawer.card(ctx_a, agent, stub_field)
	local drawn_b = VDrawer.card(ctx_b, agent, stub_field)
	local function tabs_in(entries: { { node: any, path: string } }): ({ node: any, path: string })?
		return find(entries, function(node) return node.k == "tabs" end)
	end
	local list_a = tabs_in(paths_at(drawn_a, at_a .. ".scroll.inner"))
	local list_b = tabs_in(paths_at(drawn_b, at_b .. ".scroll.inner"))
	check("a roster finds its drawer's tabs after another roster drew the same agent", list_a ~= nil and VDrawer.target(ctx_a.ui, list_a.path) == FORM)
	check("a roster does not take another roster's tabs", list_a ~= nil and VDrawer.target(ctx_b.ui, list_a.path) == nil)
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
	local list_m = if drawn_m ~= nil then find(paths(drawn_m, FORM), function(node) return node.k == "tabs" end) else nil
	check("a crew member's drawer answers to the roster's own ui", list_m ~= nil and VDrawer.target(root_ctx.ui, list_m.path) == FORM)
	check("not to the copy the member drew with", list_m ~= nil and VDrawer.target(member_ctx.ui, list_m.path) == nil)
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
	-- A plain ask keeps omp's list (its rows' select is the drawer's).
	local list_entry = find(ship_all, function(node) return node.k == "list" and node.p.role == "omp.ask.options" end)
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
		make_action = function(_roster, act, pane, _identity, payload)
			table.insert(sent, { act = act, pane = pane, payload = payload })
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
	local html = '<form><p>Context line before the questions.</p><fieldset><legend>Pick one channel</legend><label><input type="radio" name="channel" value="stable" checked> Stable</label><label><input type="radio" name="channel" value="beta"> Beta</label></fieldset><fieldset><legend>Checks to run</legend><label><input type="checkbox" name="checks" value="lint"> Lint</label><label><input type="checkbox" name="checks" value="tests"> Tests</label></fieldset><fieldset><legend>Text</legend><label>Comment <input type="text" name="comment"></label><label>Tier <select name="tier"><option value="free">Free</option><option value="pro">Pro</option></select></label></fieldset></form>'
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
	-- The native inputs drawn (lib/v_drawer.luau: rows and pills).
	local function inputs(kind: string): { any }
		local out = {}
		for _, entry in card_all do
			if entry.node.p.tag == "input" and entry.node.p.type == kind then
				table.insert(out, entry.node)
			end
		end
		return out
	end
	local opened = in_role("omp.ask.open")
	local legend = in_role("omp.ask.legend")[1]
	local radios = inputs("radio")
	check("card: omp's open field is open in the card, with its legend and native radios",
		#opened == 1 and legend ~= nil and legend.p.spans[1].t == "Pick one channel" and #radios >= 3 and radios[1].p.checked == true
			and string.match(radios[1].p.name, "^dw:" .. CARD .. ":%d+:1r$") ~= nil, tostring(#radios))
	-- The card's answers draw over omp's even when the agent this render
	-- holds carries omp's dialog (the user's iPhone: the store held Beta, the
	-- rows drew omp's Stable).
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
				if entry.node.p.tag == "input" and entry.node.p.type == "radio" and string.match(entry.node.p.name or "", ":1r$") ~= nil then
					table.insert(stored_radios, entry.node)
				end
			end
			check("card: the rows draw the card's answers, not the agent's copy of omp's",
				#stored_radios >= 3 and stored_radios[1].p.checked ~= true and stored_radios[2].p.checked == true, tostring(#stored_radios))
		end
	end
	local pills = {}
	for _, entry in card_all do
		if Fake.has_class(entry.node, "ar-dw-pill") then
			table.insert(pills, entry.node)
		end
	end
	local tests_pill = pills[2]
	local tests_in = if tests_pill ~= nil then Fake.find(tests_pill, function(node) return node.p.tag == "input" end) else nil
	check("card: a folded choice's pills are native checks of its group; a checked one is on",
		#pills == 4 and Fake.text(tests_pill):find("Tests", 1, true) ~= nil and tests_in ~= nil and tests_in.p.checked == true
			and string.match(tests_in.p.name, "^dw:" .. CARD .. ":%d+:2p$") ~= nil and tests_in.p.value == "2" and tests_pill.p.actions.click == "drawer-none")
	local folds = in_role("omp.ask.fold")
	check("card: a folded field opens in the card", #folds == 3 and folds[1].p.actions.click == string.format("drawer-open=%d:2", CARD))
	local buttons = in_role("omp.btn")
	check("card: Cancel, Note and Submit for a choice", #buttons == 3)
	VDrawer.open(card_ctx.ui, CARD, 2, tostring((Ask.dialog(read).tree :: any).id))
	drawn_card = VDrawer.card(card_ctx, card_agent, stub_field)
	card_all = if drawn_card ~= nil then paths(drawn_card, CARD) else {}
	local checks = inputs("checkbox")
	check("card: the checks open in full from the form (Other included), Tests checked",
		#checks == 3 and checks[2].p.checked == true and checks[3].p.value == "other", tostring(#checks))
	check("card: the field it left is folded again", #in_role("omp.ask.open") == 1 and #in_role("omp.ask.fold") == 3)
	VDrawer.open(card_ctx.ui, CARD, 3, tostring((Ask.dialog(read).tree :: any).id))
	drawn_card = VDrawer.card(card_ctx, card_agent, stub_field)
	card_all = if drawn_card ~= nil then paths(drawn_card, CARD) else {}
	check("card: a text field opens as the card's own field, and Note goes", Fake.by_key(drawn_card, "f3") ~= nil and #in_role("omp.btn") == 2)
	-- A radio change in the open field moves on to the next field with no
	-- answer, skipping answered ones (Checks to run holds Tests): Comment.
	-- The stub takes each pick into the pane's fields, as the card's answers do.
	local card_live = (card_agent.dialog :: C.Dialog).live :: C.Live
	local card_roster = { ui = card_ctx.ui, list = card_list, forms = {}, cx = { render = function() end } }
	calls = {}
	Drawer.wire({
		perform = function(_roster, act, value)
			table.insert(calls, act .. "=" .. tostring(value))
			local j, n = string.match(tostring(value), "^%d+:(%d+):(%d+)$")
			local field = if act == "answer-field" and j ~= nil then (card_live.fields or {})[tonumber(j) :: number] else nil
			if field ~= nil then
				local at = tonumber(n) :: number
				-- Checks to run (field 2) reads as radios while folded (omp shows
				-- no sign of checkboxes there); the form says it takes checks.
				if field.kind == "many" or tonumber(j) == 2 then
					field.picked[at] = not field.picked[at]
				else
					for k in field.picked do
						field.picked[k] = k == at
					end
				end
			end
		end,
		form_change = function() return "changed" end,
		send_answer = function() return true end,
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
	local function group_of(kind: string, value: string): string
		for _, node in inputs(kind) do
			if node.p.value == value then
				return node.p.name
			end
		end
		return ""
	end
	VDrawer.open(card_ctx.ui, CARD, 1, tostring((Ask.dialog(read).tree :: any).id))
	card_all = paths(VDrawer.card(card_ctx, card_agent, stub_field), CARD)
	local group = group_of("radio", "2")
	Drawer.change(card_roster, { ev = "change", id = "x.opts.f1.o1.in", name = group, value = "2", checked = true, values = { [group] = "2" } })
	drawn_card = VDrawer.card(card_ctx, card_agent, stub_field)
	check("card: a radio pick picks and opens the next field with no answer", calls[1] == string.format("answer-field=%d:1:2", CARD) and Fake.by_key(drawn_card, "f3") ~= nil, tostring(calls[1]))
	-- A check, or a pill of a folded field, stays where it is; the next frame
	-- draws the answers, each control whose `checked` changed anew.
	VDrawer.open(card_ctx.ui, CARD, 2, tostring((Ask.dialog(read).tree :: any).id))
	card_all = paths(VDrawer.card(card_ctx, card_agent, stub_field), CARD)
	local checks_group = group_of("checkbox", "1")
	local lint_key = inputs("checkbox")[1].p.key
	Drawer.change(card_roster, { ev = "change", id = "x.opts.f2.o1.in", name = checks_group, value = "1", checked = true, values = { [checks_group] = { "1", "2" } } })
	local tier_group = group_of("radio", "1")
	Drawer.change(card_roster, { ev = "change", id = "x.sum.p1.in", name = tier_group, value = "1", checked = true, values = { [tier_group] = "1" } })
	card_all = paths(VDrawer.card(card_ctx, card_agent, stub_field), CARD)
	check("card: a check, or a folded field's pill, keeps the open field", #inputs("checkbox") == 3)
	check("card: the next frame draws the answers (Lint checked), drawn anew", inputs("checkbox")[1].p.checked == true and inputs("checkbox")[1].p.key ~= lint_key, tostring(inputs("checkbox")[1].p.key))
	local tests_key = inputs("checkbox")[2].p.key
	card_all = paths(VDrawer.card(card_ctx, card_agent, stub_field), CARD)
	check("card: a frame that changes nothing keeps each key", inputs("checkbox")[2].p.key == tests_key and inputs("checkbox")[1].p.key ~= lint_key)
	-- A change the card did not take (here refused outright): the control the
	-- phone shows otherwise is drawn anew, with a new key.
	Drawer.refuse(card_roster, { ev = "change", id = "x.opts.f2.o2.in", name = checks_group, value = "2", checked = false, values = { [checks_group] = { "1" } } })
	card_all = paths(VDrawer.card(card_ctx, card_agent, stub_field), CARD)
	local tests_box = inputs("checkbox")[2]
	check("card: a refused change draws the control anew with the answer", tests_box.p.checked == true and tests_box.p.key ~= "in", tostring(tests_box.p.key))
	-- A check the answers already show as the phone does (the dialog keys set
	-- it within the round trip) takes no toggle.
	calls = {}
	Drawer.change(card_roster, { ev = "change", id = "x.opts.f2.o2.in", name = checks_group, value = "2", checked = true, values = { [checks_group] = { "1", "2" } } })
	check("card: a check already as the phone shows it takes no toggle", #calls == 0 and card_live.fields[2].picked[2] == true, tostring(calls[1]))
	-- A field moved on to after a radio pick: a change from a row of the field
	-- that just folded (a quick second tap before the phone drew the fold)
	-- still counts, and moves nothing.
	VDrawer.open(card_ctx.ui, CARD, 4, tostring((Ask.dialog(read).tree :: any).id), true)
	card_all = paths(VDrawer.card(card_ctx, card_agent, stub_field), CARD)
	Drawer.change(card_roster, { ev = "change", id = "x.opts.f2.o1.in", name = checks_group, value = "1", checked = false, values = { [checks_group] = { "2" } } })
	card_all = paths(VDrawer.card(card_ctx, card_agent, stub_field), CARD)
	local still_open = 0
	for _, node in inputs("checkbox") do
		if string.match(node.p.name, ":2r$") ~= nil then
			still_open += 1
		end
	end
	check("card: after a move on, a row of the field that just folded still counts, and moves nothing",
		calls[1] == string.format("answer-field=%d:2:1", CARD) and card_live.fields[2].picked[1] == false and still_open == 0, tostring(calls[1]))
	card_live.fields[2].picked[1] = true
	-- A field opened by a tap: a change from a row of the field that folded,
	-- on its way, changes nothing (Tier's rows, open until the tap).
	local tier_rows = ""
	for _, node in inputs("radio") do
		if string.match(node.p.name, ":4r$") ~= nil then
			tier_rows = node.p.name
		end
	end
	calls = {}
	VDrawer.open(card_ctx.ui, CARD, 1, tostring((Ask.dialog(read).tree :: any).id))
	Drawer.change(card_roster, { ev = "change", id = "x.opts.f4.o2.in", name = tier_rows, value = "2", checked = true, values = { [tier_rows] = "2" } })
	check("card: after a tap opened another field, a row of the one that folded changes nothing", tier_rows ~= "" and #calls == 0, tostring(calls[1]))
	check("card: no note on a folded field omp shows none", #in_role("omp.ask.fold.note") == 0)
	-- omp's note on a folded field: read as the fold's (it names no option),
	-- drawn at the end of its pills, whitespace collapsed as omp shows it.
	local NOTED = 9241
	local noted_tree = json.decode(cards.pills)
	check("card: the pills sample has Tests checked in a folded row", require("./helpers/fold_note")(noted_tree, "Tests", "only\n  CI runs"))
	local noted_read = Ask.read(noted_tree) :: Ask.Read
	local noted_field = ((Ask.dialog(noted_read).live :: C.Live).fields or {})[2]
	check("card: omp's fold note is the field's, not an option's",
		noted_field ~= nil and noted_field.fold_note == "only CI runs" and noted_field.notes == nil, if noted_field ~= nil then tostring(noted_field.fold_note) else "no field")
	local noted_list = list_with(NOTED, Ask.dialog(noted_read))
	local noted_drawn = VDrawer.card(ctx_of(noted_list, NOTED), Model.by_pane(noted_list.agents, NOTED) :: C.Agent, stub_field)
	local noted_all = if noted_drawn ~= nil then paths(noted_drawn, NOTED) else {}
	local drawn_notes = {}
	for _, entry in noted_all do
		if entry.node.p.role == "omp.ask.fold.note" then
			table.insert(drawn_notes, entry)
		end
	end
	local drawn_note = drawn_notes[1]
	check("card: the note ends the folded field's pills, on one line",
		#drawn_notes == 1 and drawn_note.node.p.spans[2].t == "only CI runs" and drawn_note.node.p.spans[2].s == "em" and drawn_note.node.p.lines == 1
			and string.find(drawn_note.path, "%.sum%.note$") ~= nil,
		if drawn_note ~= nil then drawn_note.path else tostring(#drawn_notes))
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
	FormAnswers.source = was
end

if failures > 0 then
	error(string.format("%d check(s) failed", failures))
end
