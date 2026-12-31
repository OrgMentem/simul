--!nonstrict
-- Kit with the keyboard alone: the marked cell, Tab's ring, the reviews, Find, esc and the sheets' keys.
local Kit = require("../lib/kit_state")
local View = require("../lib/kit_view")
local Keys = require("../lib/kit_keys")
local Model = require("../lib/kit_model")
local Write = require("../lib/kit_write")

local function check(label, ok)
	assert(ok, label)
	print("ok " .. label)
end

local requests, inputs, kv, captured = {}, {}, {}, nil
local clock = 0
local api = {
	plugin = { id = "spheres", dir = "/spheres" }, getenv = function() return nil end, now = function() return clock end,
	timer = function() end,
	kv = { get = function(k) return kv[k] end, set = function(k, v) kv[k] = v end },
	json = { decode = function(k) return inputs[k] end, encode = function(value) captured = value; return "request" end },
	process = { run = function(argv, opts, done)
		table.insert(requests, { argv = argv, input = opts.stdin and captured, done = done })
	end },
}
local function reply(request, raw)
	inputs.reply = raw
	request.done({ status = 0, stdout = "reply" })
end
-- The newest request of command `cmd`, taken out of the queue.
local function take(cmd)
	for i = #requests, 1, -1 do
		if table.concat(requests[i].argv, " "):find(" " .. cmd .. " ", 1, true) then return table.remove(requests, i) end
	end
	return nil
end
local function wrote()
	return take("plan") or take("apply") or take("owner")
end

-- Answers a plan with a refusal and drops what it left on the page.
local function refuse(st, request, render)
	reply(request, { version = 1, refused = "not now" })
	st.write, st.optimistic, st.write_busy, st.recover_id, st.recover_op = {}, nil, false, nil, nil
	render(st)
end

local function scan(opts)
	opts = opts or {}
	local columns = {
		{ name = "alpha", project = "/home/alpha", checked = true, cells = {
			["1"] = { state = "open", tokens = 70 }, ["2"] = { state = "open", tokens = 70 },
			["3"] = { state = "open", tokens = 70 }, ["4"] = { state = "open", tokens = 70 } } },
		{ name = "beta", project = "/home/beta", checked = true, cells = {
			["1"] = { state = "closed", list = "Publishing", reason = "Closed by list Publishing" }, ["2"] = { state = "open", tokens = 70 },
			["3"] = { state = "open", tokens = 70 }, ["4"] = { state = "open", tokens = 70 } } },
	}
	if opts.swap then columns[1], columns[2] = columns[2], columns[1] end
	local raw = {
		version = 1, home = "/home", notices = {}, managedOn = opts.managed, omp = { status = "ready", version = "19.6.1" },
		bundles = {
			{ kind = "global", path = "/g", owner = { kind = "consented" } },
			{ kind = "shelf", path = "/shelf", owner = { kind = "consented" } },
			{ kind = "sphere", path = "/home/alpha/.agents", owner = { kind = "consented" }, spheres = { "alpha" } },
			{ kind = "learned", path = "/learned", owner = { kind = "unmanaged", reason = "omp owns Learned" } },
		},
		items = {
			{ name = "code-review", kind = "skill", path = "/g/skills/code-review/SKILL.md", bundle = "/g" },
			{ name = "deploy", kind = "skill", path = "/g/skills/deploy/SKILL.md", bundle = "/g" },
			{ name = "old-jest", kind = "skill", path = "/g/skills/old-jest/SKILL.md", bundle = "/g", disabled = true, mtime = 5 },
			{ name = "annotation", kind = "skill", path = "/learned/annotation/SKILL.md", bundle = "/learned", mtime = 7 },
		},
		columns = columns, kitFolder = "/kit",
	}
	if opts.bundles then
		columns[1].folders = { "/home/alpha/tool" }
		if opts.bare then raw.columns = {} end
		table.insert(raw.bundles, { kind = "sphere", path = "/kit/docs", plainDirectory = true, exists = true })
		table.insert(raw.items, { name = "draft", kind = "rule", path = "/kit/docs/rules/draft.md", bundle = "/kit/docs" })
		table.insert(raw.bundles, { kind = "sphere", path = "/kit/shared", plainDirectory = true, exists = true,
			projects = { "/private/tmp/app" } })
		table.insert(raw.bundles, { kind = "sphere", path = "/kit/gone", plainDirectory = false, exists = false,
			projects = { "/home/old" } })
		table.insert(raw.bundles, { kind = "sphere", path = "/kit/linked", plainDirectory = false, exists = true })
		table.insert(raw.bundles, { kind = "sphere", path = "/kit/source", plainDirectory = true, exists = true, managedSource = true })
	end
	if opts.rule then
		table.insert(raw.items, { name = "lint", kind = "rule", path = "/g/rules/lint.md", bundle = "/g" })
		for _, column in columns do column.cells["5"] = { state = "open" } end
	end
	if opts.without then
		for i, item in raw.items do
			if item.name ~= opts.without then continue end
			local count = #raw.items
			table.remove(raw.items, i)
			for _, column in columns do
				for j = i, count do column.cells[tostring(j)] = column.cells[tostring(j + 1)] end
			end
			break
		end
	end
	return raw
end

local foot
local function body(st)
	local tree = View.body(st, nil, { cols = 140, rows = 45 })
	local find = View.find(st)
	local hints = View.hints(st)
	foot = { c = { find, hints, table.unpack(View.footer(st)) } }
	return tree, View.sheet(st)
end

local function open(opts, extra)
	table.clear(requests); table.clear(kv)
	kv.kit_tour_seen_v1 = 1
	local callbacks = { render = function() end, focus = function() end, reveal = function() end, open = function() end, copy = function() end }
	for name, value in extra or {} do callbacks[name] = value end
	-- The timer finds a page by its `ui`, which the host holds.
	local ui = {}
	local st = Kit.init(ui, api, nil, callbacks)
	st.held_ui = ui
	Kit.enter(st)
	Kit.open(st)
	while #requests > 0 do
		local request = table.remove(requests, 1)
		reply(request, scan(opts))
	end
	body(st)
	return st
end

local function rescan(st, opts)
	Kit.act(st, "kit-refresh")
	reply(assert(take("scan"), "no scan"), scan(opts))
	body(st)
end

-- A key, a second after the one before unless `after` says otherwise; then the render a host does.
local function press(st, name, mods, after)
	clock += after or 1000
	local key = { name = name, text = if #name == 1 then name elseif name == "space" then " " else nil }
	for mod, on in mods or {} do key[mod] = on end
	local handled = Kit.key(st, key, Keys.command(key))
	body(st)
	return handled
end

local function walk(node, fn)
	if not node then return end
	fn(node)
	for _, child in node.c or {} do walk(child, fn) end
end

local function ringed(st)
	local tree, sheet = body(st)
	local found = {}
	for _, root in { tree, sheet, foot } do
		walk(root, function(node)
			if node.p and node.p.class and string.find(" " .. node.p.class .. " ", " is-kbd ", 1, true) then table.insert(found, node) end
		end)
	end
	assert(#found <= 1, "two rings")
	local node = found[1]
	if not node then return nil end
	local words = {}
	walk(node, function(each) if each.p and type(each.p.text) == "string" then table.insert(words, each.p.text) end end)
	return (node.p.attrs and node.p.attrs["aria-label"]) or node.p.title or table.concat(words, " ")
end

-- Tabs until the ringed control's name holds `words`.
local function tab_to(st, words)
	for _ = 1, 60 do
		press(st, "tab")
		local name = ringed(st)
		if name and name:find(words, 1, true) then return name end
	end
	error("Tab does not reach " .. words)
end

local function labels(tree)
	local out = {}
	walk(tree, function(node) local label = node.p and node.p.attrs and node.p.attrs["aria-label"]; if label then out[label] = node end end)
	return out
end

local function item_of(st, name)
	for _, item in st.model.items do if item.name == name then return item end end
	error("no item " .. name)
end

local function cursor_to(st, name)
	st.cursor_key = nil
	for _ = 1, 12 do
		press(st, "j")
		if st.cursor_key == item_of(st, name).key then return end
	end
	error("j does not reach " .. name)
end

-- Names for a screen reader.
do
	local st = open()
	local tree = body(st)
	local names = labels(tree)
	check("a cell names the item, the sphere, the state and what a press does", names["code-review in alpha: loads. Press to deny"] ~= nil
		and names["code-review in beta: denied by list Publishing. Press to allow"] ~= nil)
	check("a row has a role and a name", names["code-review"] ~= nil and names["code-review"].p.attrs.role == "button")
	cursor_to(st, "code-review")
	press(st, "enter")
	local pane = labels(body(st))
	local chip = pane["code-review in alpha: loads. Press to deny"]
	check("an item's chip is a pressed toggle with the same words", chip ~= nil and chip.p.attrs["aria-pressed"] ~= nil)
	Kit.leave(st)
end

-- x and o on the marked cell.
do
	local st = open()
	cursor_to(st, "code-review")
	press(st, "x")
	check("x with no sphere chosen only marks the current one", st.only == true and st.column == 1 and wrote() == nil)
	press(st, "x")
	local request = take("plan")
	check("x denies the cell of the cursor's row in the chosen sphere",
		request ~= nil and request.input.op == "deny" and request.input.name == "code-review" and request.input.spheres[1] == "alpha")
	refuse(st, request, body)
	press(st, "l")
	press(st, "x")
	request = take("plan")
	check("x allows a denied cell", request ~= nil and request.input.op == "allow" and request.input.spheres[1] == "beta"
		and request.input.list == "Publishing")
	refuse(st, request, body)
	press(st, "h")
	press(st, "o")
	check("o opens the cell's choices and writes nothing", st.write.form ~= nil and st.write.form.kind == "cell" and wrote() == nil)
	press(st, "1")
	request = take("plan")
	check("a digit takes that row of the choices", request ~= nil and request.input.op == "deny" and request.input.spheres[1] == "alpha")
	refuse(st, request, body)
	press(st, "x")
	refuse(st, assert(take("plan")), body)
	press(st, "x", nil, 50)
	check("a held x does not press the cell again", wrote() == nil)
	press(st, "/")
	press(st, "x")
	press(st, "r")
	check("no key fires while Find has the caret", st.query.text == "xr" and st.review == nil and wrote() == nil)
	Kit.leave(st)
end

-- A key pressed while Kit writes waits its turn, as the click does.
do
	local st = open()
	cursor_to(st, "code-review")
	press(st, "x")
	press(st, "x")
	check("x starts a change", take("plan") ~= nil and st.write_busy == true)
	cursor_to(st, "deploy")
	press(st, "x")
	local names = labels(body(st))
	check("x during a write waits with the cells", st.cell_queue ~= nil and st.cell_queue[1].name == "deploy"
		and take("plan") == nil and names["deploy in alpha: denied after this change"] ~= nil)
	press(st, "backspace")
	check("⌫ during a write waits its turn too", #st.cell_queue == 2 and st.cell_queue[2].op == "delete")
	Kit.leave(st)
end

-- The tour takes the keys.
do
	local st = open()
	kv.kit_tour_seen_v1 = nil
	st.tour_pending = true
	cursor_to(st, "code-review")
	st.cursor_key, st.only = item_of(st, "code-review").key, true
	st.tour = 1
	press(st, "x")
	press(st, "r")
	press(st, "tab")
	check("no key fires during the tour", wrote() == nil and st.review == nil and ringed(st) == nil)
	Kit.leave(st)
end

-- Tab keeps its control by what it does.
do
	local st = open()
	cursor_to(st, "code-review")
	press(st, "enter")
	local name = tab_to(st, " in beta:")
	check("Tab walks the chips of the open item", name:find("code-review in beta", 1, true) ~= nil)
	rescan(st, { swap = true })
	check("the ring stays on its sphere when a scan reorders the columns", (ringed(st) or ""):find(" in beta:", 1, true) ~= nil)
	press(st, "enter")
	local request = take("plan")
	check("enter presses the ringed chip, not the one now in its place", request ~= nil and request.input.spheres[1] == "beta")
	refuse(st, request, body)
	press(st, "tab")
	check("tab again rings a control", ringed(st) ~= nil)
	press(st, "escape")
	check("esc leaves the ring first and the item open", ringed(st) == nil and st.selected ~= nil)
	press(st, "tab", { shift = true })
	check("shift tab walks back from the end", (ringed(st) or ""):find("Delete", 1, true) ~= nil)
	press(st, "j")
	check("j drops the ring", ringed(st) == nil and st.focus == nil)
	Kit.leave(st)
end

-- A control that goes takes the focus with it: the next enter presses nothing.
do
	local st = open()
	press(st, "r")
	cursor_to(st, "old-jest")
	tab_to(st, "Turn on")
	check("Tab walks the verbs under the cursor's row", st.selected == nil)
	-- The bundle turns out to be a source's: Kit cannot edit it, so Turn on goes. Dismiss takes its place.
	local raw = scan()
	raw.bundles[1].managedSource = true
	Kit.act(st, "kit-refresh")
	reply(assert(take("scan")), raw)
	body(st)
	check("the ring does not fall to a neighbour", ringed(st) == nil and st.cursor_key == item_of(st, "old-jest").key)
	press(st, "enter")
	check("enter after the control went presses nothing", wrote() == nil and st.selected == nil and st.local_undo == nil)
	press(st, "enter")
	check("the enter after that opens the cursor's row", st.selected ~= nil)
	Kit.leave(st)
end

-- A click on Faults closes the project field, even if a check is still running.
do
	local st = open()
	cursor_to(st, "deploy")
	press(st, "enter")
	Kit.act(st, "kit-projects")
	local field = "main.app.body.kit.kit-item.body.ib.cols.rest.projects-box.project-field.project"
	Kit.event(st, { ev = "focus", id = field })
	press(st, "a")
	local typed = st.project.text
	press(st, "enter")
	local pending = assert(take("discover"), "no project check")
	Kit.event(st, { ev = "focus", id = field })
	Kit.event(st, { ev = "action", act = "kit-review=fault" })
	body(st)
	reply(pending, { version = 1, status = "checked", cells = {} })
	press(st, "j")
	check("Faults takes the navigation key and ignores the closed item's check",
		st.review == "fault" and st.selected == nil and st.cursor_key == item_of(st, "old-jest").key
			and st.project.text == typed and not st.project_focus and not st.project_pending and not st.project_result)
	Kit.leave(st)
end

-- Dismiss by keyboard, and r goes through the reviews.
do
	local st = open()
	press(st, "r")
	check("r shows the faults first", st.review == "fault")
	press(st, "r")
	check("then the new skills", st.review == "new")
	press(st, "r")
	check("then all items", st.review == nil)
	press(st, "r")
	cursor_to(st, "old-jest")
	tab_to(st, "Dismiss")
	press(st, "space")
	check("space presses the ringed verb", st.local_undo ~= nil and st.faults == 0)
	press(st, "r")
	check("an empty review is skipped", st.review == "new")
	press(st, "r")
	press(st, "r")
	check("with no fault r starts at the new skills", st.review == "new")
	Kit.leave(st)
end

-- Find and esc.
do
	local st = open()
	press(st, "/")
	for char in string.gmatch("deploy", ".") do press(st, char) end
	press(st, "enter")
	check("enter in Find opens the only match", st.find == nil and st.selected == item_of(st, "deploy").key
		and st.cursor_key == st.selected)
	press(st, "escape")
	press(st, "escape")
	press(st, "/")
	press(st, "d")
	press(st, "enter")
	check("enter in Find puts the cursor on the first of several matches", st.selected == nil and st.cursor_key == st.visible[1].key)
	press(st, "escape")
	press(st, "l")
	press(st, "l")
	local cursor = st.cursor_key
	press(st, "escape")
	check("esc clears the sphere before the cursor's row", st.only == false and st.cursor_key == cursor)
	press(st, "escape")
	check("esc at Kit's base state stays in Kit", press(st, "escape") == true and press(st, "escape") == true)
	Kit.leave(st)
end

-- A sheet: a digit moves, enter applies a surprise, after the sheet showed.
do
	local st = open()
	cursor_to(st, "deploy")
	press(st, "m")
	local _, sheet = body(st)
	local rows = {}
	walk(sheet, function(node) if node.p and node.p.class and node.p.class:find("sph-choice-row", 1, true) then table.insert(rows, node) end end)
	check("the sphere's own bundle and the Shelf lead the choices, with their digits",
		rows[1].p.title == "alpha" and rows[2].p.title == "Shelf" and rows[1].c[#rows[1].c].p.keys[1] == "1")
	press(st, "1")
	local request = take("plan")
	check("a digit moves the item", request ~= nil and request.input.op == "move" and request.input.destination == "/home/alpha/.agents")
	reply(request, { version = 1, id = "move", effect = "e1", phase = "planned", op = "move", surprises = { "Shadows another skill" },
		warnings = {}, steps = {}, before = { projects = {} }, after = { projects = {} } })
	body(st)
	local _, draft = body(st)
	local capped = nil
	walk(draft, function(node)
		if node.p and node.p.class and node.p.class:find("is-primary", 1, true) then capped = node.c[#node.c].p.keys end
	end)
	check("the sheet's main button carries the ⏎ cap", capped ~= nil and capped[1] == "⏎")
	press(st, "enter", nil, 100)
	check("an enter as the sheet shows does nothing", take("apply") == nil)
	press(st, "enter", nil, 400)
	check("a held enter does nothing", take("apply") == nil)
	press(st, "enter", nil, 1000)
	check("enter applies the draft", take("apply") ~= nil)
	Kit.leave(st)
end

-- A bundle heading keeps its fold. The project picker takes a known folder, or one that no sphere lists.
do
	local opts = { bundles = true }
	local st = open(opts, { projects = function() return { "/home/alpha", "/tmp/app", "/home/other", "/home/alpha/tool" } end })
	local heads = labels(body(st))
	local title = "Use in project… · /kit/docs"
	check("a standalone bundle has a project action separate from its fold", heads[title] and heads.docs
		and heads.docs.p.actions.click:find("kit-fold-group=", 1, true) and heads.docs.p.actions.hold[1].label == "Use in project…")
	check("linked and managed bundles offer no project action", not heads["Use in project… · /kit/linked"]
		and not heads["Use in project… · /kit/source"])
	-- A check already in flight can land while the sheet is open.
	Kit.act(st, "kit-refresh")
	local refresh = assert(take("scan"))
	tab_to(st, title)
	press(st, "enter")
	local _, sheet = body(st)
	local roster = labels(sheet)
	check("the picker includes Other and excludes a sphere root", roster["Use · ~/other"] and roster["Use · ~/alpha/tool"]
		and not roster["Use · ~/alpha"])
	local stale = roster["Use · ~/other"].p.actions.click
	reply(refresh, scan(opts))
	body(st)
	Kit.event(st, { ev = "action", act = stale })
	check("a click from a previous scan cannot attach", wrote() == nil)
	tab_to(st, "Use · ~/other")
	press(st, "enter")
	local plan = assert(take("plan"))
	check("a roster selection only attaches to its own project", plan.input.op == "attach-bundle"
		and plan.input.destination == "/kit/docs" and plan.input.inProjects[1] == "/home/other" and #plan.input.inProjects == 1
		and not plan.input.spheres and not plan.input.projects)
	reply(plan, { version = 1, refused = "This folder is unavailable" })
	check("a refusal stays in the project picker", st.write.form and st.write.form.kind == "bundle-projects"
		and st.write.error and st.write.error:find("unavailable", 1, true))
	Kit.event(st, { ev = "focus", id = "layer.scrim.kit-write.body.kit-write.field-project.editor" })
	for letter in ("~/alpha"):gmatch(".") do press(st, letter) end
	press(st, "enter")
	check("a typed sphere root cannot take a project assignment", wrote() == nil)
	for letter in ("/../other/new"):gmatch(".") do press(st, letter) end
	press(st, "enter")
	local typed = assert(take("plan"))
	check("a typed folder outside all spheres is absolute and normalised", typed.input.destination == "/kit/docs"
		and typed.input.inProjects[1] == "/home/other/new")
	Kit.leave(st)
end

do
	local roster = {
		ui = {}, settings = { primary = { app = "/home/work/app/src" } },
		list = {
			agents = { { project = "app", cwd = "/home/work/app", lane = "idle" } },
			places = { { name = "app", cwd = "/home/work/app/src", session = 1 } },
		},
		raw_repo_projects = { { n = "app", c = "/home/other/app", t = 1 } },
	}
	require("../lib/search").refresh(roster, {}, nil, 1)
	local arena = require("../lib/kit_arena").init(roster)
	local st = open({ bundles = true }, { projects = arena.callbacks.projects })
	Kit.act(st, "kit-w-bundle-projects", "/kit/docs")
	local _, sheet = body(st)
	local choices = labels(sheet)
	check("a same-name discovery keeps its own folder beside the live project's primary folder",
		choices["Use · ~/work/app/src"] and choices["Use · ~/other/app"])
	tab_to(st, "Use · ~/other/app")
	press(st, "enter")
	local plan = assert(take("plan"))
	check("the picker attaches to the discovered app, not the named session",
		plan.input.inProjects[1] == "/home/other/app" and #plan.input.inProjects == 1)
	Kit.leave(st)
end

-- A project can open Kit before its first scan. Without a roster or a sphere the reverse picker still works.
do
	local opts = { bundles = true, bare = true }
	local changed = 0
	table.clear(requests)
	local ui = {}
	local st = Kit.init(ui, api, nil, { render = function() end, focus = function() end, reveal = function() end,
		policy_changed = function() changed += 1 end })
	Kit.enter(st)
	Kit.open(st)
	Kit.queue(st, "kit-w-project-attach", "/tmp/app")
	while #requests > 0 do reply(table.remove(requests, 1), scan(opts)) end
	local tree, sheet = body(st)
	check("a Kit with no spheres keeps its standalone heading and exposes the model", labels(tree)["Use in project… · /kit/docs"]
		and Kit.snapshot(ui, api) == st.model)
	local choices = labels(sheet)
	check("the project sees the item count and no missing, linked, managed or already attached bundle",
		choices["/kit/docs · 1 item"] and #Write.choices(st, st.write.form) == 1)
	press(st, "down")
	press(st, "enter")
	local plan = assert(take("plan"))
	check("the selected bundle goes to the queued project", plan.input.op == "attach-bundle" and plan.input.destination == "/kit/docs"
		and plan.input.inProjects[1] == "/tmp/app" and not plan.input.spheres)
	reply(plan, { version = 1, id = "attach", effect = "e", op = "attach-bundle", phase = "planned", destination = "/kit/docs",
		surprises = {}, warnings = {}, steps = {}, before = { projects = {} }, after = { projects = {} } })
	body(st)
	check("an attachment awaits Apply even without surprises", take("apply") == nil
		and Write.summary(st, st.write.plan) == "Use /kit/docs in /tmp/app")
	press(st, "enter")
	reply(assert(take("apply")), { version = 1, id = "attach", phase = "done", op = "attach-bundle" })
	check("Apply identifies the project beside Undo and invalidates the host policy", changed == 1 and st.undo
		and st.undo.what == "Use /kit/docs in /tmp/app")
	check("the bundle menu cannot show the old Use action while the scan runs",
		not labels(body(st))["Use in project… · /kit/docs"])
	Kit.leave(st)
	Kit.open(st)
	Kit.queue(st, "kit-w-project-attach", "/tmp/app")
	check("the project picker waits for the new assignment after Apply", not st.write.form)
	local refreshed = scan(opts)
	for _, bundle in refreshed.bundles do
		if bundle.path == "/kit/docs" then bundle.projects = { "/private/tmp/app" } end
	end
	reply(assert(take("scan")), refreshed)
	local _, picker = body(st)
	check("the picker no longer offers the bundle that Apply just added",
		st.write.form and not labels(picker)["/kit/docs · 1 item"])
	Kit.act(st, "kit-w-close")
	Kit.queue(st, "kit-w-project-detach", "/tmp/app", "/kit/docs-alias")
	local removal = assert(take("plan")).input
	check("Stop using passes the project's spelling to the planner even when the inventory uses another path",
		removal.op == "detach-bundle" and removal.destination == "/kit/docs-alias" and removal.inProjects[1] == "/tmp/app")
	Kit.leave(st)
end

do
	local opts = { bundles = true, bare = true }
	local st = open(opts)
	Kit.act(st, "kit-w-bundle-projects", "/kit/shared")
	local _, sheet = body(st)
	check("standalone Kit shows the direct assignment even without a roster", labels(sheet)["Stop using · /tmp/app"] ~= nil)
	press(st, "1")
	local detach = assert(take("plan")).input
	check("a digit detaches only the direct assignment", detach.op == "detach-bundle" and detach.destination == "/kit/shared"
		and detach.inProjects[1] == "/private/tmp/app" and not detach.spheres)
	Kit.leave(st)
	st = open(opts)
	Kit.queue(st, "kit-w-project-detach", "/tmp/app", "/kit/shared")
	detach = assert(take("plan")).input
	check("the project page detaches the scan's canonical folder", detach.op == "detach-bundle" and detach.destination == "/kit/shared"
		and detach.inProjects[1] == "/private/tmp/app")
	Kit.leave(st)
	st = open(opts)
	Kit.event(st, { ev = "action", act = labels(body(st))["Stop using… · /kit/gone"].p.actions.click })
	body(st)
	press(st, "1")
	detach = assert(take("plan")).input
	check("a missing bundle can still be detached", detach.op == "detach-bundle" and detach.inProjects[1] == "/home/old")
	Kit.leave(st)
	st = open(opts, { read_only = function() return true end })
	Kit.queue(st, "kit-w-project-detach", "/tmp/app", "/kit/shared")
	Kit.act(st, "kit-w-bundle-projects", "/kit/docs")
	check("a read-only host offers no project action and plans neither direction", not labels(body(st))["Use in project… · /kit/docs"]
		and not st.write.form and not wrote())
	Kit.leave(st)
end

-- A danger button takes cmd enter, not enter.
do
	local st = open()
	cursor_to(st, "deploy")
	press(st, "backspace")
	local request = take("plan")
	reply(request, { version = 1, id = "delete", effect = "e2", phase = "planned", op = "delete", surprises = { "Takes it from two spheres" },
		warnings = {}, steps = {}, before = { projects = {} }, after = { projects = {} },
		selection = { { name = "deploy", kind = "skill", path = "/g/skills/deploy/SKILL.md" } } })
	body(st)
	press(st, "enter")
	check("enter does not press a danger button", take("apply") == nil and st.write.plan ~= nil)
	press(st, "tab")
	check("Tab stays inside the sheet", ringed(st) ~= nil and st.selected == nil)
	press(st, "escape")
	check("esc leaves the ring and keeps the sheet", st.write.plan ~= nil and ringed(st) == nil)
	press(st, "enter", { meta = true })
	check("cmd enter presses it", take("apply") ~= nil)
	Kit.leave(st)
end

-- Find with an item open: the pane follows the cursor, so a key writes to the item in view.
do
	local st = open()
	cursor_to(st, "deploy")
	press(st, "enter")
	press(st, "/")
	for char in string.gmatch("zzz", ".") do press(st, char) end
	press(st, "enter")
	check("with no match the open item stays", st.selected == item_of(st, "deploy").key)
	press(st, "/")
	for _ = 1, 3 do press(st, "backspace") end
	press(st, "e")
	press(st, "enter")
	check("Return in Find moves the open item with the cursor",
		#st.visible > 1 and st.cursor_key == item_of(st, "code-review").key and st.selected == st.cursor_key)
	Kit.leave(st)
end

-- Manage here: Return alone does not press it, Tab and then Return do.
do
	local st = open({ managed = "studio" })
	Kit.act(st, "kit-owner-claim")
	body(st)
	press(st, "enter")
	check("Return alone does not press Manage here", wrote() == nil)
	press(st, "tab")
	check("Tab rings Manage here", (ringed(st) or ""):find("Manage here", 1, true) ~= nil)
	press(st, "enter")
	check("Return then presses it", take("owner") ~= nil)
	Kit.leave(st)
end

-- A key that a sheet took does not repeat into the page or the host.
do
	local st = open()
	cursor_to(st, "code-review")
	press(st, "enter")
	press(st, "m")
	press(st, "escape")
	check("a quick second esc after a sheet stays", press(st, "escape", nil, 100) == true and st.selected ~= nil)
	press(st, "escape")
	check("a later esc closes the item", st.selected == nil)
	press(st, "m")
	press(st, "2")
	check("a digit takes the Shelf", take("plan") ~= nil)
	check("its quick repeat does not reach the host", press(st, "2", nil, 100) == true)
	Kit.leave(st)
end

-- Shift-Return waits for a sheet as Return does.
do
	local st = open()
	cursor_to(st, "deploy")
	press(st, "m")
	press(st, "down", nil, 100)
	press(st, "enter", { shift = true }, 100)
	check("Shift-Return takes no choice as the sheet shows", wrote() == nil and st.write.form ~= nil)
	Kit.leave(st)
end

-- A scan that takes the ring's item holds one Return back.
do
	local st = open()
	cursor_to(st, "code-review")
	press(st, "enter")
	tab_to(st, "Delete")
	rescan(st, { without = "code-review" })
	press(st, "enter")
	check("Return after a scan took the item presses nothing", st.selected == nil and wrote() == nil)
	press(st, "enter")
	check("the next Return opens the cursor's row", st.selected ~= nil)
	Kit.leave(st)
end

-- Find can empty a review: r skips it.
do
	local st = open()
	press(st, "/")
	for char in string.gmatch("deploy", ".") do press(st, char) end
	press(st, "enter")
	press(st, "r")
	check("r skips a review that Find leaves empty", st.review == nil)
	Kit.leave(st)
end

-- Two controls with one name that do different things are both reached.
do
	local st = open({ rule = true })
	cursor_to(st, "lint")
	press(st, "enter")
	inputs.fields = { version = 1, fields = { { key = "condition", value = { "x", "x" }, present = true },
		{ key = "name", value = "lint", present = true }, { key = "description", value = "Lint", present = true } } }
	assert(take("fields"), "no fields read").done({ status = 0, stdout = "fields" })
	body(st)
	tab_to(st, "Remove regular expression")
	local first = st.focus.id
	tab_to(st, "Remove regular expression")
	check("both equal rows have a reachable remove", st.focus.id ~= first)
	press(st, "enter")
	check("and the second removes the second", table.concat(st.fields.conditions, ",") == "regex-1")
	Kit.leave(st)
end

do
	local st = open()
	st.secrets = { status = { findings = {} } }
	local secrets = {}
	for _, key in { "TOKEN", "PASSWORD" } do
		table.insert(st.secrets.status.findings, { path = "/kit/mcp.json", line = 1, server = "s", ["in"] = "env", key = key })
		table.insert(secrets, { path = "mcp.json", line = 1, server = "s", ["in"] = "env", key = key })
	end
	st.git.status = { repo = true }
	st.git.form = { screen = "outside", files = {}, secrets = secrets }
	body(st)
	local function moves()
		for _ = 1, 20 do
			press(st, "tab")
			if ringed(st) == "Move to secrets" then return st.focus.id end
		end
		error("Tab does not reach Move to secrets")
	end
	local first = moves()
	check("two secrets on one line both have a reachable Move", moves() ~= first)
	press(st, "enter")
	local request = take("secret")
	check("and it moves its own field", request ~= nil and request.input.item.key == "PASSWORD")
	Kit.leave(st)
end

-- The Git sheet's remote.
do
	local function sheet(st)
		st.git.status = { repo = true, branch = "main", head = "abc1234", remote = { url = "/old.git" }, ahead = 1 }
		Kit.act(st, "kit-g-open")
		body(st)
		table.clear(requests)
	end
	local st = open()
	sheet(st)
	press(st, "x")
	press(st, "tab")
	local saved = take("remote")
	check("Tab saves the remote typed in the Git sheet",
		saved ~= nil and table.concat(saved.argv, " "):find("remote set /old.gitx", 1, true) ~= nil)
	Kit.leave(st)

	st = open()
	sheet(st)
	Kit.event(st, { ev = "focus", id = "layer.scrim.kit-git.body.ib.remote.editor" })
	Kit.act(st, "kit-g-push")
	reply(assert(take("push")), { version = 1, refused = "rejected", push = { reason = "rejected" } })
	table.clear(requests)
	body(st)
	press(st, "enter")
	check("Return on the push result pushes again", take("push") ~= nil)
	Kit.leave(st)
end

-- `a` opens the box menu with the ring on it.
do
	local st = open()
	press(st, "a")
	check("a opens the menu with its first row ringed", st.add_menu == true and (ringed(st) or ""):find("Add source", 1, true) ~= nil)
	press(st, "down")
	check("the arrows walk the menu", (ringed(st) or ""):find("skills CLI", 1, true) ~= nil and st.cursor_key == nil)
	press(st, "escape")
	check("one esc closes it", st.add_menu == nil and ringed(st) == nil)
	press(st, "a")
	press(st, "enter")
	check("Return takes the row", st.add_menu == nil and st.sources.form ~= nil)
	Kit.leave(st)
	local managed = open({ managed = "studio" })
	press(managed, "a")
	check("a does nothing where another host manages the Kit", managed.add_menu == nil and managed.sources.form == nil)
	Kit.leave(managed)
end

-- x and o do nothing where the table draws no marked cell.
do
	local st = open()
	cursor_to(st, "deploy")
	press(st, "l")
	press(st, "enter")
	press(st, "/")
	for char in string.gmatch("zzz", ".") do press(st, char) end
	press(st, "enter")
	press(st, "x")
	press(st, "o")
	check("x and o do nothing when Find matches no row", wrote() == nil and st.write.form == nil and st.selected ~= nil)
	Kit.leave(st)

	st = open()
	cursor_to(st, "deploy")
	press(st, "l")
	press(st, "enter")
	Kit.act(st, "kit-fold-group", "1")
	body(st)
	press(st, "x")
	check("x does nothing when the open item's bundle is folded", wrote() == nil and st.selected ~= nil)
	Kit.leave(st)
end

-- A typed project folder stays with its item.
do
	local st = open()
	cursor_to(st, "deploy")
	press(st, "enter")
	local default = st.project.text
	Kit.event(st, { ev = "focus", id = "main.app.body.kit.inspector.body.ib.project-field.project" })
	press(st, "a")
	local typed = st.project.text
	check("the folder takes typed text", typed ~= default)
	Kit.act(st, "kit-find")
	press(st, "e")
	press(st, "enter")
	check("Find's move shows the next item's own folder", st.selected == item_of(st, "code-review").key and st.project.text == default)
	press(st, "j")
	check("the typed folder shows again with its item", st.selected == item_of(st, "deploy").key and st.project.text == typed)
	press(st, "k")
	press(st, "escape")
	cursor_to(st, "deploy")
	press(st, "enter")
	check("also after the item closed", st.project.text == typed)
	check("and after a reload", Kit.save(st).project_drafts[item_of(st, "deploy").key] == typed)
	Kit.leave(st)
end

-- Tab leaves each kind of field as a click elsewhere does: the source ref saves.
do
	local st = open()
	local source = { id = "s1", bundle = "/home/kit/bundles/docs", name = "Docs skills", remote = "https://example.org/docs.git",
		ref = { kind = "branch", name = "main" }, commit = "abcdef1234", skills = {}, spheres = {}, setting = "text" }
	st.sources.by_id.s1 = source
	st.sources.form = { screen = "detail", id = "s1" }
	Kit.act(st, "kit-s-pin")
	body(st)
	table.clear(requests)
	Kit.event(st, { ev = "focus", id = "layer.scrim.kit-source.body.tracking-ref.editor" })
	press(st, "x")
	press(st, "tab")
	local pin = take("pin")
	check("Tab saves a ref typed in the source sheet", pin ~= nil and pin.input.ref == "mainx")
	check("and the sheet stays", st.sources.form ~= nil and st.sources.form.screen == "pin")
	Kit.leave(st)
end

do
	-- Find closes with its words, and Tab goes on to the walk.
	local st = open()
	press(st, "/")
	press(st, "e")
	press(st, "tab")
	check("Tab keeps Find's words", st.find == nil and st.query.text == "e")
	Kit.leave(st)
	-- The project folder keeps its text and checks nothing.
	st = open()
	cursor_to(st, "deploy")
	press(st, "enter")
	Kit.event(st, { ev = "focus", id = "main.app.body.kit.inspector.body.ib.project-field.project" })
	press(st, "a")
	local folder = st.project.text
	press(st, "tab")
	check("Tab keeps the project folder's text", st.project_focus == nil and st.project.text == folder and take("discover") == nil)
	Kit.leave(st)
	-- A sheet's field and a secret sheet's field keep their text and write nothing.
	for _, case in { { act = "kit-w-new-bundle", layer = "kit-write", read = function(state) return state.write.form end },
		{ act = "kit-w-secret-host", layer = "kit-secret", read = function(state) return state.secrets.form end } } do
		st = open()
		st.secrets = { status = { findings = {} } }
		Kit.act(st, case.act)
		body(st)
		table.clear(requests)
		local form = case.read(st)
		local name = next(form.buffers)
		Kit.event(st, { ev = "focus", id = "layer.scrim." .. case.layer .. ".field-" .. name .. ".editor" })
		press(st, "x")
		local typed = form.buffers[name].text
		press(st, "tab")
		check("Tab keeps the text of a field in " .. case.layer,
			typed:sub(-1) == "x" and case.read(st) == form and form.buffers[name].text == typed and wrote() == nil and take("secret") == nil)
		Kit.leave(st)
	end

	st = open()
	st.git.status = { repo = false }
	Kit.act(st, "kit-g-setup")
	body(st)
	table.clear(requests)
	Kit.event(st, { ev = "focus", id = "layer.scrim.kit-git.body.ib.remote.editor" })
	press(st, "x")
	press(st, "tab")
	check("Tab keeps the setup remote and runs nothing", st.git.form.remote.text == "x" and take("remote") == nil and take("init") == nil)
	Kit.leave(st)

	st = open()
	press(st, "a")
	press(st, "enter")
	table.clear(requests)
	body(st)
	press(st, "a")
	press(st, "tab")
	check("Tab keeps a typed source address and resolves nothing", st.sources.form.input.text == "a" and take("resolve") == nil)
	Kit.leave(st)
end

-- With no item open, Tab reaches the controls over the table and in its heads.
do
	local function tab_until(st, word)
		for _ = 1, 80 do
			press(st, "tab")
			if (ringed(st) or ""):find(word, 1, true) then return true end
		end
		return false
	end
	local st = open()
	st.git.status = { repo = true, branch = "main", head = "abc1234", remote = { url = "/old.git" }, ahead = 1 }
	body(st)
	cursor_to(st, "deploy")
	check("Tab reaches Push over the table", tab_until(st, "Push"))
	press(st, "enter")
	check("and Return pushes", take("push") ~= nil)
	Kit.leave(st)

	st = open()
	st.git.status = { repo = true, branch = "main", head = "abc1234" }
	st.cursor_key = nil
	body(st)
	check("with no cursor row Tab reaches Git", tab_until(st, "Git"))
	press(st, "enter")
	check("and Return opens its sheet", st.git.form ~= nil and st.git.form.screen == "repo")
	Kit.leave(st)

	st = open()
	check("Tab reaches a bundle's head", tab_until(st, "Global"))
	local head = st.focus.id
	press(st, "enter")
	check("Return folds it and the ring stays", st.folds["/g"] == 0 and st.focus.id == head and ringed(st) ~= nil)
	Kit.leave(st)

	st = open()
	check("Tab reaches the last bundle's head", tab_until(st, "Learned"))
	press(st, "/")
	for char in string.gmatch("annot", ".") do press(st, char) end
	press(st, "escape")
	check("the ring stays with its bundle as Find hides the ones before it", (ringed(st) or ""):find("Learned", 1, true) ~= nil)
	Kit.leave(st)

	st = open()
	st.undo = { id = "u1", what = "Deny deploy" }
	body(st)
	check("Tab reaches Undo in the bar", tab_until(st, "Undo"))
	press(st, "enter")
	check("and Return undoes", take("undo") ~= nil)
	Kit.leave(st)
end

-- `v` opens Kit display with the ring, and the keys reach Recent changes.
do
	local st = open()
	press(st, "v")
	check("v opens Kit display with a ring", st.display == true and ringed(st) ~= nil)
	for _ = 1, 20 do
		if (ringed(st) or ""):find("Recent changes", 1, true) then break end
		press(st, "down")
	end
	press(st, "enter")
	check("Return opens Recent changes", st.history ~= nil and st.display == nil)
	press(st, "escape")
	press(st, "v")
	press(st, "escape")
	check("one esc closes Kit display", st.display == nil and ringed(st) == nil)
	Kit.leave(st)
end

-- Answers the write in flight as done, as `--direct` does.
local function written(request, raw)
	local id = assert(table.concat(request.argv, " "):match("%-%-direct=(%S+)"), "not a direct write")
	local done = { version = 1, id = id, phase = "done", op = "edit", effect = "hash", surprises = {}, warnings = {},
		steps = {}, before = { projects = {} }, after = { projects = {} } }
	for key, value in raw or {} do done[key] = value end
	reply(request, done)
end

local function open_rule(extra)
	local st = open({ rule = true }, extra)
	cursor_to(st, "lint")
	press(st, "enter")
	inputs.fields = { version = 1, fields = { { key = "alwaysApply", value = false, present = false },
		{ key = "condition", value = { "x" }, present = true }, { key = "name", value = "lint", present = true },
		{ key = "description", value = "Lint", present = true }, { key = "globs", present = false } } }
	assert(take("fields"), "no fields read").done({ status = 0, stdout = "fields" })
	body(st)
	return st
end

local function field(st, name)
	Kit.event(st, { ev = "focus", id = "main.app.body.kit.inspector.body.ib.kit-fields.field-" .. name .. ".editor" })
end

-- The click acts of the drawn pane, and its texts.
local function drawn(st)
	local acts, texts = {}, {}
	walk(body(st), function(node)
		if node.p and node.p.actions and node.p.actions.click then acts[node.p.actions.click] = true end
		if node.p and node.p.text then texts[node.p.text] = true end
	end)
	return acts, texts
end

-- A scan that answers during a rename shows the new name before the page knows it.
for _, refused in { false, true } do
	local st = open()
	cursor_to(st, "code-review")
	press(st, "enter")
	inputs.fields = { version = 1, fields = { { key = "name", value = "code-review", present = true },
		{ key = "description", value = "Old words", present = true } } }
	assert(take("fields"), "no fields read").done({ status = 0, stdout = "fields" })
	body(st)
	local key = st.selected
	Kit.act(st, "kit-refresh")
	local early = assert(take("scan"), "no scan")
	field(st, "name")
	press(st, "x")
	press(st, "tab")
	local rename = assert(take("plan"), "no rename")
	local after = scan()
	after.items[1].name, after.items[1].path = "code-reviewx", "/g/skills/code-reviewx/SKILL.md"
	reply(early, if refused then scan() else after)
	check("a scan during a write keeps the open item", st.selected == key and take("scan") == nil)
	if refused then
		reply(rename, { version = 1, refused = "not now" })
		reply(assert(take("scan"), "no scan after the refusal"), scan())
		check("a refusal runs the dropped scan again, once", st.selected == key and take("scan") == nil)
	else
		written(rename, { selection = { { kind = "skill", path = "/g/skills/code-review/SKILL.md", name = "code-review" } },
			renamed = { path = "/g/skills/code-reviewx/SKILL.md", name = "code-reviewx" } })
		reply(assert(take("scan"), "no scan after the write"), after)
		check("the renamed item stays open", st.selected == item_of(st, "code-reviewx").key and take("scan") == nil)
	end
	Kit.leave(st)
end

-- A click from one field to the next, as Tern sends it: the focus of the field, then the click that the innermost
-- node with one takes.
do
	local focus
	local st = open(nil, { focus = function(id) focus = id end })
	cursor_to(st, "code-review")
	press(st, "enter")
	inputs.fields = { version = 1, fields = { { key = "name", value = "code-review", present = true },
		{ key = "description", value = "Old words", present = true } } }
	assert(take("fields"), "no fields read").done({ status = 0, stdout = "fields" })
	-- The click act at the editor of field `name`, from its own node or the nearest around it.
	local function act_at(name)
		local act
		local function down(node, near)
			if type(node) ~= "table" then return end
			local own = node.p and node.p.actions and node.p.actions.click or near
			if node.p and node.p.key == "field-" .. name then
				walk(node, function(each) if each.t == "editor" or each.k == "editor" then
					act = each.p.actions and each.p.actions.click or own end end)
			end
			for _, child in node.c or {} do down(child, own) end
		end
		down((body(st)), nil)
		return act
	end
	local function click(name)
		local act = act_at(name)
		field(st, name)
		if act then Kit.event(st, { ev = "action", act = act }) end
		body(st)
	end
	click("name")
	press(st, "x")
	click("description")
	check("the next field has the caret", st.fields.focus == "description" and focus:match("field%-description%.editor$") ~= nil)
	check("the field before it saves", assert(take("plan"), "no save").input.fields.name == "code-reviewx")
	press(st, "z")
	check("typing goes to the field, not to a shortcut", st.fields.buffers.description.text:find("z", 1, true) ~= nil)
	click("description")
	check("a click in the field in use stays in it", st.fields.focus == "description")
	-- From Find, the project folder and the menus: the click gives the keys to the field alone.
	for _, from in { "find", "project_focus", "display", "add_menu" } do
		st.fields.focus = nil
		st[from] = true
		local before, query, project = st.fields.buffers.description.text, st.query.text, st.project.text
		click("description")
		press(st, "q")
		check("a click from " .. from .. " gives the keys to the field", st[from] == nil and st.fields.buffers.description.text ~= before
			and st.query.text == query and st.project.text == project)
	end
	Kit.leave(st)
end

-- From Find to the project folder: Find closes, and the folder field has the keys.
do
	local st = open_rule()
	Kit.act(st, "kit-projects")
	st.find = true
	Kit.event(st, { ev = "focus", id = "main.app.body.kit.kit-item.body.ib.projects-box.project-field.project" })
	local before, query = st.project.text, st.query.text
	press(st, "z")
	check("a click from Find closes it and gives the keys to the project folder", st.find == nil and st.project.text ~= before
		and st.query.text == query)
	Kit.leave(st)
end

-- Rows as a scan gives them after changes: `at` maps an item's index to its new path in alpha's own bundle.
local function moved_scan(at, renamed)
	local raw = scan()
	for i, name in renamed or {} do raw.items[i].name = name end
	for i, path in at do raw.items[i].path, raw.items[i].bundle = path, "/home/alpha/.agents" end
	return raw
end
local function show(st, raw)
	Kit.act(st, "kit-refresh")
	reply(assert(take("scan"), "no scan"), raw)
	body(st)
end

-- A refused name goes along with a move, without the refusal: it spoke of the old place.
do
	local st = open()
	cursor_to(st, "code-review")
	press(st, "enter")
	inputs.fields = { version = 1, fields = { { key = "name", value = "code-review", present = true },
		{ key = "description", value = "Old words", present = true } } }
	assert(take("fields"), "no fields read").done({ status = 0, stdout = "fields" })
	field(st, "name")
	press(st, "x")
	press(st, "tab")
	reply(assert(take("plan"), "no save"), { version = 1, refused = "Already in /g", field = "name" })
	check("a refused name says why", st.fields.errors.name == "Already in /g")
	show(st, moved_scan({ "/home/alpha/.agents/skills/code-review/SKILL.md" }))
	check("the name goes along with a move, without the old refusal", st.fields.buffers.name.text == "code-reviewx" and st.fields.errors.name == nil)
	Kit.leave(st)
end

-- A light scan sees the move first, with or without the old row still in it: the text goes along all the same.
for _, old_row in { false, true } do
	-- The page's timer asks for the light scan.
	local tick
	local timer = api.timer
	api.timer = function(ms, fn) if ms > 1000 then tick = fn end end
	clock += 60 * 1000
	local st = open()
	local key = item_of(st, "code-review").key
	if not old_row then
		cursor_to(st, "code-review")
		press(st, "enter")
		inputs.fields = { version = 1, fields = { { key = "name", value = "code-review", present = true } } }
		assert(take("fields"), "no fields read").done({ status = 0, stdout = "fields" })
	end
	st.field_drafts = { [key] = { name = { text = "Taken", value = "code-review", present = true, error = "Already there" } } }
	local place = "/home/alpha/.agents/skills/code-review/SKILL.md"
	local light = moved_scan({ place })
	if old_row then
		table.insert(light.items, { name = "code-review", kind = "skill", path = "/g/skills/code-review/SKILL.md", bundle = "/g" })
	end
	light.fingerprint, light.reach = "moved", "moved"
	assert(tick, "no timer")()
	reply(assert(take("scan"), "no light scan"), light)
	body(st)
	if not old_row then check("the open item stays open at a light scan", st.selected == item_of(st, "code-review").key and st.selected ~= key) end
	while true do
		local full = take("scan")
		if not full then break end
		reply(full, moved_scan({ place }))
	end
	local now = item_of(st, "code-review").key
	check("text follows a move that a light scan saw first" .. (if old_row then ", beside its old row" else ""),
		now ~= key and st.field_drafts[key] == nil and st.field_drafts[now] ~= nil and st.field_drafts[now].name.text == "Taken")
	Kit.leave(st)
	api.timer = timer
end

-- A second move before the full scan: back to the old place, or on to a third.
for _, back in { true, false } do
	local tick
	local timer = api.timer
	api.timer = function(ms, fn) if ms > 1000 then tick = fn end end
	clock += 60 * 1000
	local st = open()
	local key = item_of(st, "code-review").key
	st.field_drafts = { [key] = { name = { text = "Taken", value = "code-review", present = true } } }
	local light = moved_scan({ "/home/alpha/.agents/skills/code-review/SKILL.md" })
	light.fingerprint, light.reach = "moved", "moved"
	assert(tick, "no timer")()
	reply(assert(take("scan"), "no light scan"), light)
	local last = if back then scan() else moved_scan({ "/shelf/skills/code-review/SKILL.md" })
	if not back then last.items[1].bundle = "/shelf" end
	while true do
		local full = take("scan")
		if not full then break end
		reply(full, last)
	end
	local now = item_of(st, "code-review").key
	check(if back then "text follows an item back to its old place" else "text follows a second move",
		(now == key) == back and st.field_drafts[now] ~= nil and st.field_drafts[now].name.text == "Taken")
	Kit.leave(st)
	api.timer = timer
end

-- What waits to save in an item the reader left follows the item to another bundle.
do
	local st = open()
	local key = item_of(st, "code-review").key
	st.left_fields = { { item = key, saving = "description", order = {}, conditions = {}, errors = {}, lists = {}, shown = {},
		buffers = {}, original = {}, values = {}, presence = {}, writes = 0 } }
	local left = st.left_fields[1]
	show(st, moved_scan({ "/home/alpha/.agents/skills/code-review/SKILL.md" }))
	check("fields left before follow the move", left.item == item_of(st, "code-review").key and left.item ~= key)
	Kit.leave(st)
end

-- Which item is which is a guess when two of one name go, or two come: the text goes to neither.
for _, case in { "two go, one comes", "one goes, two come" } do
	local st = open()
	local two_go = case == "two go, one comes"
	local other = "/g/other/code-review/SKILL.md"
	if two_go then
		local raw = scan()
		raw.items[2].name, raw.items[2].path = "code-review", other
		show(st, raw)
	end
	st.field_drafts = { [st.model.items[1].key] = { description = { text = "First", value = "Old words", present = true } } }
	show(st, if two_go then moved_scan({ "/home/alpha/.agents/skills/code-review/SKILL.md" })
		else moved_scan({ "/home/alpha/.agents/skills/code-review/SKILL.md", "/home/alpha/.agents/other/code-review/SKILL.md" }, { [2] = "code-review" }))
	-- The text waits under the key it had.
	check(case .. ": the text goes to neither", next(st.field_drafts, next(st.field_drafts)) == nil
		and st.model.by_key[next(st.field_drafts)] == nil)
	Kit.leave(st)
end

-- Add field and Add a regex, as Tern sends the click: the focus of the tap field, then the nearest click act.
for _, act in { "kit-w-add-field=globs", "kit-w-add-regex" } do
	local st = open_rule()
	field(st, "description")
	st.find = true
	if act ~= "kit-w-add-regex" then Kit.act(st, "kit-w-add-field") end
	local click
	local function down(node, near)
		if type(node) ~= "table" then return end
		local own = node.p and node.p.actions and node.p.actions.click or near
		if node.p and node.p.key == "keep-" .. act then click = own end
		for _, child in node.c or {} do down(child, own) end
	end
	down((body(st)), nil)
	Kit.event(st, { ev = "focus", id = "main.app.body.kit.kit-item.body.ib.kit-fields.x.keep-" .. act .. ".editor" })
	if click then Kit.event(st, { ev = "action", act = click }) end
	body(st)
	local name = st.fields.focus
	check(act .. " opens its field with the caret", name ~= nil and name ~= "description" and st.find == nil)
	press(st, "z")
	check("and takes the typing", st.fields.buffers[name].text:find("z", 1, true) ~= nil)
	Kit.leave(st)
end

-- Add a regex saves the field it leaves.
do
	local st = open_rule()
	field(st, "description")
	press(st, "z")
	Kit.act(st, "kit-w-add-regex")
	local save = take("plan")
	check("Add a regex saves the field before it", save ~= nil and save.input.fields.description == "Lintz" and st.fields.focus ~= "description")
	Kit.leave(st)
end

-- The same two with Tab and Return.
for _, label in { "Globs", "Add a regex" } do
	local st = open_rule()
	if label == "Globs" then Kit.act(st, "kit-w-add-field"); body(st) end
	tab_to(st, label)
	press(st, "enter")
	local name = st.fields.focus
	check("Return on " .. label .. " opens its field with the caret", name ~= nil)
	press(st, "z")
	check("and it takes the typing", st.fields.buffers[name].text == "z")
	Kit.leave(st)
end

-- An item that moves to another bundle keeps what the reader typed, and its details stay open.
do
	local st = open()
	local key = item_of(st, "code-review").key
	cursor_to(st, "code-review")
	press(st, "enter")
	inputs.fields = { version = 1, fields = { { key = "name", value = "code-review", present = true },
		{ key = "description", value = "Old words", present = true } } }
	assert(take("fields"), "no fields read").done({ status = 0, stdout = "fields" })
	st.field_drafts[key] = { description = { text = "Mine", value = "Old words", present = true } }
	local moved = scan()
	moved.items[1].path, moved.items[1].bundle = "/home/alpha/.agents/skills/code-review/SKILL.md", "/home/alpha/.agents"
	Kit.act(st, "kit-refresh")
	reply(assert(take("scan"), "no scan"), moved)
	local now = item_of(st, "code-review").key
	check("unsaved text goes along with a move", now ~= key and st.field_drafts[key] == nil and st.field_drafts[now].description.text == "Mine")
	check("and the item stays open", st.selected == now)
	-- Opened before the scan after a move: the fields that Kit could not read there are read at the new place.
	Kit.act(st, "kit-close")
	table.clear(requests)
	Kit.act(st, "kit-row", st.stamp .. ":1")
	assert(take("fields"), "no fields read").done({ status = 1, stdout = "" })
	Kit.act(st, "kit-refresh")
	reply(assert(take("scan"), "no scan"), scan())
	check("an item opened while it moved reads its fields again", st.selected == item_of(st, "code-review").key and take("fields") ~= nil)
	-- Two items of one name that move at once: neither text goes to the other.
	local two = scan()
	two.items[2].name, two.items[2].path = "code-review", "/g/other/code-review/SKILL.md"
	Kit.act(st, "kit-refresh")
	reply(assert(take("scan"), "no scan"), two)
	local first = st.model.items[1].key
	st.field_drafts = { [first] = { description = { text = "First", value = "Old words", present = true } } }
	local both = scan()
	both.items[1].path, both.items[1].bundle = "/shelf/skills/code-review/SKILL.md", "/shelf"
	both.items[2].name, both.items[2].path = "code-review", "/shelf/other/code-review/SKILL.md"
	Kit.act(st, "kit-refresh")
	reply(assert(take("scan"), "no scan"), both)
	check("text of two items that moved at once goes to neither", st.field_drafts[first] ~= nil
		and next(st.field_drafts, next(st.field_drafts)) == nil and st.model.by_key[first] == nil)
	Kit.leave(st)
end

-- What waits in an item's fields saves after the item closes, or after its rename while the scan runs; a press that
-- waited leaves the caret in Find.
do
	local focused = 0
	local st = open(nil, { focus = function(id) if id == "main.app" then focused += 1 end end })
	local function details(name)
		inputs.fields = { version = 1, fields = { { key = "name", value = name, present = true },
			{ key = "description", value = "Old words", present = true } } }
		assert(take("fields"), "no fields read").done({ status = 0, stdout = "fields" })
		body(st)
	end
	cursor_to(st, "code-review")
	press(st, "enter")
	details("code-review")
	field(st, "description")
	press(st, "z")
	press(st, "tab")
	written((assert(take("plan"), "no save")))
	reply(assert(take("scan"), "no scan"), scan())
	-- Kit reads the fields again now; the answer comes only after the item closes.
	local late = assert(take("fields"), "no read after the save")
	field(st, "name")
	press(st, "x")
	press(st, "tab")
	check("a field left during the read waits", take("plan") == nil and st.fields.unsaved[1] == "name")
	Kit.act(st, "kit-close")
	body(st)
	local rename = assert(take("plan"), "closing the item loses the save")
	check("closing the item saves the field that waited", rename.input.fields.name == "code-reviewx")
	late.done({ status = 0, stdout = "fields" })
	-- Typed during the rename, left before its scan.
	press(st, "enter")
	check("the item opens again with the fields that save", take("fields") == nil and st.fields.saving == "name")
	field(st, "description")
	press(st, "y")
	press(st, "tab")
	written(rename, { selection = { { kind = "skill", path = "/g/skills/code-review/SKILL.md", name = "code-review" } },
		renamed = { path = "/g/skills/code-reviewx/SKILL.md", name = "code-reviewx" } })
	assert(take("scan"), "no scan after the rename")
	check("the details stay open under the new name before the scan", st.selected == item_of(st, "code-reviewx").key and st.fields ~= nil
		and Write.fields(st, item_of(st, "code-reviewx")) == st.fields)
	focused = 0
	cursor_to(st, "deploy")
	local save = take("plan")
	check("the description saves under the new name", save ~= nil and save.input.name == "code-reviewx" and save.input.fields.description == "Old wordszy")
	check("a save that waited leaves the focus where it is", focused == 0)
	Kit.leave(st)
end

local function rule_fields(description, always)
	inputs.fields = { version = 1, fields = { { key = "alwaysApply", value = always, present = always },
		{ key = "condition", value = { "x" }, present = true }, { key = "name", value = "lint", present = true },
		{ key = "description", value = description, present = true } } }
	assert(take("fields"), "no fields read").done({ status = 0, stdout = "fields" })
end

-- Always pressed while Kit reads the fields again saves after the read, or says that it did not.
for _, fails in { false, true } do
	local st = open_rule()
	field(st, "description")
	press(st, "z")
	press(st, "tab")
	written((assert(take("plan"), "no save")))
	reply(assert(take("scan"), "no scan"), scan({ rule = true }))
	Write.act(st, "kit-w-always")
	if fails then
		assert(take("fields"), "no fields read").done({ status = 1, stdout = "" })
		check("a failed read keeps the press as not saved", take("plan") == nil and st.field_drafts[st.selected].alwaysApply.on == true)
	else
		rule_fields("Lintz", false)
		check("Always pressed during a read saves", assert(take("plan"), "the press is lost").input.fields.alwaysApply == true)
	end
	Kit.leave(st)
end

-- The old name typed back while the rename runs is a rename of its own.
do
	local st = open()
	cursor_to(st, "code-review")
	press(st, "enter")
	inputs.fields = { version = 1, fields = { { key = "name", value = "code-review", present = true } } }
	assert(take("fields"), "no fields read").done({ status = 0, stdout = "fields" })
	body(st)
	field(st, "name")
	press(st, "x")
	press(st, "tab")
	local rename = assert(take("plan"), "no rename")
	field(st, "name")
	press(st, "backspace")
	press(st, "tab")
	written(rename, { selection = { { kind = "skill", path = "/g/skills/code-review/SKILL.md", name = "code-review" } },
		renamed = { path = "/g/skills/code-reviewx/SKILL.md", name = "code-reviewx" } })
	local after = scan()
	after.items[1].name, after.items[1].path = "code-reviewx", "/g/skills/code-reviewx/SKILL.md"
	reply(assert(take("scan"), "no scan"), after)
	local back = take("plan")
	check("a name typed back during its rename saves", back ~= nil and back.input.fields.name == "code-review" and back.input.name == "code-reviewx")
	Kit.leave(st)
end

-- Undo of a rename puts the old name back in the open field.
do
	local st = open()
	cursor_to(st, "code-review")
	press(st, "enter")
	local function named(name)
		inputs.fields = { version = 1, fields = { { key = "name", value = name, present = true },
			{ key = "description", value = "Old words", present = true } } }
		assert(take("fields"), "no fields read").done({ status = 0, stdout = "fields" })
		body(st)
	end
	named("code-review")
	field(st, "name")
	press(st, "x")
	press(st, "tab")
	local change = { selection = { { kind = "skill", path = "/g/skills/code-review/SKILL.md", name = "code-review" } },
		renamed = { path = "/g/skills/code-reviewx/SKILL.md", name = "code-reviewx" } }
	written((assert(take("plan"), "no rename")), change)
	local after = scan()
	after.items[1].name, after.items[1].path = "code-reviewx", "/g/skills/code-reviewx/SKILL.md"
	reply(assert(take("scan"), "no scan"), after)
	named("code-reviewx")
	Write.act(st, "kit-w-undo", st.undo.id)
	reply(assert(take("undo"), "no Undo"), { version = 1, id = "u1", parent = st.undo.id, op = "undo-edit", phase = "done",
		selection = change.selection, renamed = change.renamed })
	reply(assert(take("scan"), "no scan"), scan())
	named("code-review")
	local _, texts = drawn(st)
	check("the field shows the old name after the Undo", st.fields.buffers.name.text == "code-review" and not texts["Not saved yet"])
	Kit.leave(st)
end

-- The file changed first: the switch shows the file, and says that the press did not save.
do
	local st = open_rule()
	Write.act(st, "kit-w-always")
	reply(assert(take("plan"), "no save"), { version = 1, refused = "Changed on disk", field = "alwaysApply", fieldChanged = true })
	rule_fields("Lint", false)
	local _, texts = drawn(st)
	check("a refused switch says that it is not saved", Write.always(st.fields) == false and texts["Not saved yet"] == true)
	Kit.leave(st)
end

-- A press that takes back the last change runs its Undo: the switch shows it at once, and a third press waits.
do
	api.json.null = {}
	local st = open_rule()
	Write.act(st, "kit-w-always")
	written((assert(take("plan"), "no save")))
	reply(assert(take("scan"), "no scan"), scan({ rule = true }))
	rule_fields("Lint", true)
	Write.act(st, "kit-w-always")
	local undo = assert(take("undo"), "no Undo")
	check("the switch shows the press while its Undo runs", Write.always(st.fields) == false and st.fields.saving == "alwaysApply")
	Write.act(st, "kit-w-always")
	check("a press during it waits", st.fields.always_queued == true and Write.always(st.fields) == true)
	reply(undo, { version = 1, id = "u1", parent = st.undo.id, op = "undo-edit", phase = "done" })
	reply(assert(take("scan"), "no scan"), scan({ rule = true }))
	local save = take("plan")
	check("and saves after it", save ~= nil and save.input.fields.alwaysApply == true and save.input.expectedPresent.alwaysApply == false)
	Kit.leave(st)
	api.json.null = nil
end

-- The gesture that takes back a change plans when its Undo is refused, also on a host that checks before each write.
do
	local checks, focused = {}, 0
	api.json.null = {}
	local st = open_rule({ check_write = function(done) table.insert(checks, done) end,
		focus = function(id) if id == "main.app" then focused += 1 end end })
	local function ready()
		assert(table.remove(checks, 1), "no check")("ready")
		local version = take("--version")
		if version then reply(version, { version = 1 }) end
	end
	Write.act(st, "kit-w-always")
	ready()
	written((assert(take("plan"), "no save")))
	reply(assert(take("scan"), "no scan"), scan({ rule = true }))
	rule_fields("Lint", true)
	Write.act(st, "kit-w-always")
	ready()
	focused = 0
	reply(assert(take("undo"), "no Undo"), { version = 1, refused = "Changed on disk", code = "undo-refused", id = st.undo.id, phase = "done" })
	ready()
	local plan = take("plan")
	check("that plan leaves the focus where it is", focused == 0)
	check("a refused Undo's gesture plans after the host's check", plan ~= nil and st.fields.saving == "alwaysApply")
	written(plan)
	check("a scan follows it", st.fields.saving == nil and take("scan") ~= nil)
	Kit.leave(st)
	api.json.null = nil
end

-- A save can answer while the item, opened again, still reads its fields.
do
	local st = open_rule()
	field(st, "description")
	press(st, "z")
	press(st, "tab")
	local save = assert(take("plan"), "no save")
	Kit.leave(st)
	Kit.open(st)
	local again = take("scan")
	if again then reply(again, scan({ rule = true })) end
	Kit.act(st, "kit-row", st.stamp .. ":" .. item_of(st, "lint").index)
	check("the fields load again", st.fields.loading == true)
	written(save)
	check("a save that answers during the read ends well", take("scan") ~= nil)
	rule_fields("Lintz", false)
	check("and leaves no draft", st.field_drafts[item_of(st, "lint").key] == nil)
	Kit.leave(st)
end

-- Text typed after a rename started is the renamed item's, and expects the new name.
do
	local st = open(nil, { own_keys = { { keys = { "2" }, label = "Projects" } } })
	cursor_to(st, "code-review")
	press(st, "enter")
	inputs.fields = { version = 1, fields = { { key = "name", value = "code-review", present = true },
		{ key = "description", value = "Old words", present = true } } }
	assert(take("fields"), "no fields read").done({ status = 0, stdout = "fields" })
	body(st)
	field(st, "name")
	press(st, "x")
	press(st, "tab")
	local rename = assert(take("plan"), "no rename")
	field(st, "name")
	press(st, "y")
	press(st, "tab")
	press(st, "?")
	press(st, "escape")
	written(rename, { selection = { { kind = "skill", path = "/g/skills/code-review/SKILL.md", name = "code-review" } },
		renamed = { path = "/g/skills/code-reviewx/SKILL.md", name = "code-reviewx" } })
	local kept
	for key, drafts in st.field_drafts do if key:find("code-reviewx", 1, true) then kept = drafts.name end end
	check("the name typed since stays with the renamed item", kept ~= nil and kept.text == "code-reviewxy")
	Kit.leave(st)
end

-- A verb that opens an item opens it with its own project folder.
do
	local st = open({ rule = true })
	cursor_to(st, "deploy")
	press(st, "enter")
	st.project_drafts[item_of(st, "lint").key] = "/saved/lint"
	Write.act(st, "kit-w-conditional", nil, item_of(st, "lint"))
	check("Make conditional opens its rule by the normal path", st.selected == item_of(st, "lint").key and st.project.text == "/saved/lint")
	Kit.leave(st)
end

-- A dropped save says so at every kind of field, with the way to save it.
do
	local st = open_rule({ own_keys = { { keys = { "2" }, label = "Projects" } } })
	st.write_busy = true
	field(st, "regex-1")
	press(st, "y")
	press(st, "tab")
	Kit.act(st, "kit-w-always", "on")
	press(st, "?")
	press(st, "escape")
	st.write_busy = nil
	Write.sync_fields(st)
	table.clear(requests)
	local acts, texts = drawn(st)
	check("a dropped condition shows Not saved yet with Save", texts["Not saved yet"] and acts["kit-w-field-save=condition"])
	check("a dropped switch press shows it with the verb", acts["kit-w-always=on"] == true and texts["Turn on"] == true)
	Kit.act(st, "kit-w-field-save", "condition")
	local saved = take("plan")
	check("Save writes the condition", saved ~= nil and saved.input.fields.condition ~= nil)
	Kit.leave(st)
end

-- The switch holds no text: a save that ends while its dropped press waits ends like any other.
do
	local st = open_rule({ own_keys = { { keys = { "2" }, label = "Projects" } } })
	table.clear(requests)
	Kit.act(st, "kit-w-always", "on")
	local first = assert(take("plan"), "no plan")
	Kit.act(st, "kit-w-always", "off")
	press(st, "?")
	press(st, "escape")
	written(first)
	check("the first write ends and Kit reads the files again", take("scan") ~= nil)
	Kit.leave(st)
end

-- A scan can show an item's new name before the reply moves its typed text: nothing is dropped meanwhile,
-- and where recovery kept the disk, the scan says which name the text goes to.
do
	local ghost = { kind = "skill", path = "/g/skills/ghost/SKILL.md", name = "ghost" }
	local function setup()
		local st = open()
		st.field_drafts[Model.key(ghost)] = { description = { text = "Typed" } }
		st.recover_id, st.recover_op = "x", "apply"
		return st
	end
	local st = setup()
	rescan(st)
	check("a scan during a recovery keeps the typed text", st.field_drafts[Model.key(ghost)] ~= nil)
	Kit.leave(st)

	st = setup()
	table.clear(requests)
	Write.restore(st)
	reply(assert(take("recover"), "no recover"), { version = 1, id = "x", phase = "kept", op = "edit", selection = { ghost },
		renamed = { path = "/g/skills/code-review/SKILL.md", name = "code-review" } })
	reply(assert(take("scan"), "no scan"), scan())
	local drafts = st.field_drafts[item_of(st, "code-review").key]
	check("after a kept recovery the text goes to the name on disk",
		drafts ~= nil and drafts.description.text == "Typed" and st.field_drafts[Model.key(ghost)] == nil)
	Kit.leave(st)
end

-- A heading of a source with no row is in the walk.
do
	local st = open()
	st.sources.by_id.s1 = { id = "s1", bundle = "/nowhere", name = "Docs skills", remote = "https://example.org/docs.git",
		ref = { kind = "branch", name = "main" }, commit = "abcdef1234", skills = {}, spheres = {}, setting = "text" }
	st.sources.order = { "s1" }
	body(st)
	local reached = false
	for _ = 1, 60 do
		press(st, "tab")
		if (ringed(st) or ""):find("Docs skills", 1, true) then reached = true; break end
	end
	check("Tab reaches a source heading with no row", reached)
	Kit.leave(st)
end

-- A ref typed while its save runs still waits.
do
	local st = open()
	st.sources.by_id.s1 = { id = "s1", bundle = "/home/kit/bundles/docs", name = "Docs skills", remote = "https://example.org/docs.git",
		ref = { kind = "branch", name = "main" }, commit = "abcdef1234", skills = {}, spheres = {}, setting = "text" }
	st.sources.form = { screen = "detail", id = "s1" }
	Kit.act(st, "kit-s-pin")
	body(st)
	table.clear(requests)
	local ref = "layer.scrim.kit-source.body.tracking-ref.editor"
	Kit.event(st, { ev = "focus", id = ref })
	press(st, "x")
	press(st, "tab")
	local first = assert(take("pin"), "no pin")
	-- A phone's keyboard edits the field itself, also while the save runs.
	Kit.event(st, { ev = "edit", id = ref, from = 0, to = 5, text = "mainxy", cursor = 6, len = 5 })
	reply(first, { version = 1, source = {} })
	check("the ref typed since the save started still waits", st.sources.form.ref_dirty == true)
	Kit.act(st, "kit-s-close")
	local closing = assert(take("pin"), "no pin on close")
	Kit.event(st, { ev = "edit", id = ref, from = 0, to = 6, text = "next", cursor = 4, len = 6 })
	reply(closing, { version = 1, source = {} })
	check("an edit during Close keeps its field open", st.sources.form and st.sources.form.screen == "pin"
		and st.sources.form.ref_dirty and st.sources.form.input.text == "next")
	Kit.act(st, "kit-s-back")
	local back = assert(take("pin"), "Back lost the next ref")
	Kit.event(st, { ev = "edit", id = ref, from = 0, to = 4, text = "latest", cursor = 6, len = 4 })
	reply(back, { version = 1, refused = "Not a ref" })
	check("a refusal belongs to the ref it tried", st.sources.form.ref_dirty and st.sources.form.error == nil)
	Kit.act(st, "kit-s-close")
	local latest = assert(take("pin"), "the newest ref did not save")
	check("Close saves the newest ref", latest.input.ref == "latest")
	reply(latest, { version = 1, source = {} })
	check("Close with no further edit closes", st.sources.form == nil)
	Kit.leave(st)
end

-- A queued chip says that a press takes it back.
do
	local st = open()
	cursor_to(st, "code-review")
	press(st, "x")
	press(st, "x")
	assert(take("plan"), "no plan")
	cursor_to(st, "deploy")
	press(st, "enter")
	press(st, "x")
	check("a queued chip and cell name the press that takes them back",
		labels(body(st))["deploy in alpha: denied after this change. Press to take it back"] ~= nil)
	Kit.leave(st)
end

-- Another host manages this Kit: no key writes.
do
	local st = open({ managed = "studio" })
	cursor_to(st, "code-review")
	press(st, "x"); press(st, "x"); press(st, "o"); press(st, "m"); press(st, "backspace"); press(st, "space"); press(st, "u")
	check("no key writes to a Kit that another host manages", wrote() == nil and st.write.form == nil and st.write.picked == nil)
	press(st, "enter")
	for _ = 1, 12 do
		press(st, "tab")
		press(st, "space")
		check("no ringed control writes there", wrote() == nil)
	end
	press(st, "escape"); press(st, "escape")
	Kit.act(st, "kit-owner-claim")
	body(st)
	press(st, "enter")
	check("enter does not take the Kit over", wrote() == nil and st.owner_claim == true)
	Kit.leave(st)
end

-- A field in use: Tab saves it and moves on.
do
	local st = open()
	cursor_to(st, "code-review")
	press(st, "enter")
	inputs.fields = { version = 1, fields = { { key = "description", value = "Old words", present = true },
		{ key = "name", value = "code-review", present = true } } }
	local read = assert(take("fields"), "no fields read")
	read.done({ status = 0, stdout = "fields" })
	body(st)
	tab_to(st, "Description")
	press(st, "enter")
	check("enter gives the ringed field the caret", st.fields.focus == "description")
	press(st, "x")
	press(st, "tab")
	check("Tab saves the field and leaves it", st.fields.focus == nil and take("plan") ~= nil and ringed(st) ~= nil)
	Kit.leave(st)
end

-- The hints follow the focus, and `?` lists all on a host with no keys sheet.
do
	local st = open(nil, { own_keys = { { keys = { "2" }, label = "Projects" } } })
	local function hints()
		local box = View.hints(st)
		View.sheet(st)
		local out = {}
		walk(box, function(node) if node.p and node.p.class == "ar-hint-t" then table.insert(out, node.p.text) end end)
		return table.concat(out, ",")
	end
	check("the table's hints", hints() == "Items,Spheres,Deny/allow,Pick,Move")
	cursor_to(st, "code-review")
	press(st, "enter")
	check("an open item's hints", hints() == "Items,Controls,Deny/allow,Close")
	press(st, "m")
	check("a sheet of choices' hints", hints() == "Take,Choose,Close")
	press(st, "escape")
	press(st, "?")
	local _, sheet = body(st)
	local found = {}
	walk(sheet, function(node) if node.p and node.p.text then found[node.p.text] = true end end)
	check("? lists every key", found["Deny or allow in the sphere"] and found["Projects"])
	press(st, "escape")
	check("esc closes the keys", st.keys == nil and st.selected ~= nil)
	Kit.leave(st)
end
