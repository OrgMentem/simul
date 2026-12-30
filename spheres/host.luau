--!nonstrict
local Editor = require("./lib/v_spheres_edit")
local Info = require("./lib/info")
local Inventory = require("./lib/inventory_host")
local Kind = require("./lib/spheres_view_kind")
local Kit = require("./lib/kit_state")
local KitKeys = require("./lib/kit_keys")
local KitView = require("./lib/kit_view")
local Kv = require("./lib/kv")
local MoveView = require("./lib/v_move")
local Nav = require("./lib/navrow")
local Presence = require("./lib/spheres_presence")
local Projects = require("./lib/standalone_projects")
local Store = require("./lib/spheres_file")
local Setup = require("./lib/project_setup")
local Text = require("./lib/textedit")
local LogoImage = require("./lib/logo_image")
local Edits = require("./lib/sphere_edits")
local canon = require("./lib/spheres").place_key
local U = require("./lib/view_ui")
local FolderMove = require("./lib/folder_move")
local StartBudget = require("./lib/start_budget")
local require = require("./lib/once")(function(path: string): any return (require(path)) end)
local Mode = Editor.mode
local Source = { standalone = true }
local EMPTY = {}
local START_BUDGET_KEY = "start_budget_v1"
local pages = setmetatable({}, { __mode = "k" })
local move_guard = require("./lib/standalone_move_host").install(tern, function()
	for ctx in pages do
		local st = Mode.get(ctx.ui)
		if (st and st.busy) or (ctx.setup and ctx.setup.applying) then return true end
	end
	return false
end)

local function tick()
	tern.timer(1500, tick)
	Kv.check(tern)
	for ctx in pages do
		if not ctx.closed then
			ctx.rerender()
		-- A closed page stays while its write runs, so that a folder move waits for it.
		elseif not ((Mode.get(ctx.ui) or EMPTY).busy or (ctx.setup and ctx.setup.applying)) then
			pages[ctx] = nil
		end
	end
end
tern.timer(1500, tick)

-- The CLI keeps each source's schedule and leases the usage scanner separately.
local function check_sources()
	tern.timer(300000, check_sources)
	local config = tern.getenv("TERN_CONFIG_DIR")
	if config and config:find("/tmp/tern-sandbox/", 1, true) then return end
	local usage = { "/usr/bin/nice", "-n", "15" }
	for _, arg in FolderMove.bun_args(tern.plugin.dir .. "/src/kit/read-cli.ts", { "usage-refresh", "--json" }) do table.insert(usage, arg) end
	pcall(tern.process.run, usage, { timeout_ms = 60_000 }, function() end)
	local home = Store.home(tern.getenv)
	local state = tern.getenv("XDG_STATE_HOME")
	if not state or state == "" then state = home .. "/.local/state" end
	if not tern.fs.exists(state .. "/simul/kit-sources") then return end
	local argv = FolderMove.bun_args(tern.plugin.dir .. "/src/kit/read-cli.ts", { "source", "check", "-", "--json" })
	pcall(tern.process.run, argv, { stdin = "{}", timeout_ms = 240000 }, function() end)
end
tern.timer(15000, check_sources)

function Source.projects(ctx, reg, home, text)
	ctx.inventory_fenced = MoveView.run.active_fence() ~= nil
	return Inventory.read(tern, ctx, reg, home, text)
end
Source.write_guard = move_guard
function Source.rescan(ui) Inventory.invalidate(ui, true) end
function Source.home() return Store.home(tern.getenv) end
function Source.view(ctx, io, home) return Store.view(io, EMPTY, home, ctx.rerender) end
function Source.tile(_, name)
	return U.el("span", { class = "ar-ptile", key = "tile" }, { U.text("ar-ptile-letter", U.initial(name)) })
end
function Source.color() return 1 end

-- The spheres' logos as image blob ids by sphere name, read again when the
-- spheres file changes.
local function sphere_logos(ctx, st, cx)
	local reg = st.snap.reg
	if ctx.logos_reg ~= reg then
		if ctx.logos_next ~= reg then ctx.logos_next, ctx.logos_read = reg, {} end
		local ids, all = {}, true
		for _, sphere in reg.spheres do
			if not sphere.logo then continue end
			local id = ctx.logos_read[sphere.name]
			-- In an ovnfs checkout that does not answer now: the answer draws again.
			-- Until then the image it had stays.
			if id == nil and not LogoImage.ready(cx, sphere.logo, st.home) then
				all, ids[sphere.name] = false, ctx.logo_images and ctx.logo_images[sphere.logo]
				continue
			end
			if id == nil then
				id = LogoImage.load(cx, sphere.logo, st.home) or false
				ctx.logos_read[sphere.name] = id
				ctx.logo_images = ctx.logo_images or {}
				ctx.logo_images[sphere.logo] = id or nil
			end
			ids[sphere.name] = id or nil
		end
		ctx.sphere_logos = ids
		if all then ctx.logos_reg, ctx.logos_next, ctx.logos_read = reg, nil, nil end
	end
	ctx.logo_image = function(path)
		if not LogoImage.ready(cx, path, st.home) then return nil, true end
		return LogoImage.load(cx, path, st.home)
	end
end
function Source.label(_, name) return name end

local function sort(cards)
	table.sort(cards, function(a, b)
		if a.project.name ~= b.project.name then return a.project.name < b.project.name end
		return a.path < b.path
	end)
end

local PAGES = { projects = true, edit = true, kit = true, history = true }

local function refresh(ctx)
	ctx.now_ms = tern.now()
	ctx.settings.discovery = Inventory.discovery(tern)
	return ctx
end

local function switch(ctx, st, page)
	if not PAGES[page] or st.sheet or st.busy then return end
	if page ~= "kit" then Kit.leave(Kit.get(ctx.ui)) end
	ctx.page, ctx.pane_error, st.tour_drawn = page, nil, false
	ctx.focus = "main.app"
	if page == "kit" then
		local kit = Kit.get(ctx.ui)
		Kit.enter(kit)
		Kit.open(kit)
	end
end


local function open_setup(ctx, st)
	local s
	local buf = { text = "", cursor = 0 }
	s = Setup.open({
		ui = ctx.ui, standalone = true, home = st.home, discovery = st.discovery, can_create = true,
		write_guard = move_guard,
		guard = function(view)
			return if Setup.can_plan(view) then nil else Mode.reason(view)
		end,
		view = function() return Source.view(ctx, st.io, st.home) end,
		name_for = function(path, reg) return Edits.proposal(path:match("([^/]+)$") or "", reg) or "" end,
		active = function() return ctx.setup == s end,
		render = ctx.rerender, focus = function(path) ctx.focus = path end, set_name = function(name) Text.set(buf, name) end,
		outstanding = function()
			local kit = Kit.get(ctx.ui)
			return kit.recover_id or kit.write_busy or kit.consent_pending
		end,
		record = function(id, undo)
			return Setup.remember(Kit.get(ctx.ui), id, undo, function() return ctx.cx:save() end)
		end,
		close = function() ctx.setup, ctx.focus = nil, "main.app" end,
		finish = function(folder, name, receipt)
			ctx.setup, ctx.focus = nil, "main.app"
			ctx.setup_result = { folder = folder, name = name }
			Store.forget()
			Source.rescan(ctx.ui)
			ctx.cx:save()
		end,
	})
	ctx.setup, s.buffer = s, buf
	ctx.focus = "layer.scrim.sheet.body.field"
end

local function setup_layer(ctx)
	local s = ctx.setup
	if not s then return nil end
	local adjusted = Setup.layer(s, ctx)
	if adjusted then return adjusted end
	return U.node("col", nil, { U.div("ar-sheet-layer sph-view sph-standalone", {
		U.node("overlay", { key = "sheet", role = "ar.project-setup", head = "Set up project", modal = true,
			actions = { outside = "bx-back" }, anchor = "center", size = "sm", foot = "layer.scrim.sheet.foot" }, {
			U.div("ar-sheet-b sph-sheet", { Setup.body(s, false),
				U.node("input", { key = "field", text = s.buffer.text, cursor = Text.cursor16(s.buffer),
					placeholder = if s.phase == "folder" then "Folder, like ~/clients" else "Sphere name" }) }, "body"),
			U.div("ar-sheet-f", {
				U.button("back", if s.phase == "folder" then "Cancel" else "Back", if not s.applying and not s.recovery then "bx-back" else nil),
				U.button("continue", if s.recovery then "Recover" elseif s.phase == "folder" then "Next" elseif s.plan then "Create" else "Review",
					if not s.pending then "bx-next" else nil, { class = if s.pending then "is-off" else "is-primary" }),
			}, "foot"),
		}),
	}, "scrim") })
end

local function setup_act(s, act, value)
	if act == "bx-next" then Setup.submit(s, s.buffer.text)
	elseif act == "bx-back" then Setup.cancel(s)
	elseif act == "bx-recover" then Setup.recover(s, value)
	elseif act == "bx-template" then Setup.pick(s, s.buffer.text, value or "")
	elseif act == "bx-adjust" then Setup.adjust(s) end
end
local function page_action(page) return "sph:page=" .. page end
local function start_move(ctx, st)
	local card = ctx.active and st.snap.by_id[ctx.active]
	if not card or st.busy or ctx.move_check or ctx.move_pending then return end
	local id, root = card.id, card.root
	local request = {}
	ctx.move_check, ctx.pane_error = request, nil
	Presence.controller(tern, function(controller, why)
		if ctx.move_check ~= request then return end
		ctx.move_check = nil
		if ctx.page ~= "projects" or ctx.active ~= id then return ctx.rerender() end
		local current = Mode.get(ctx.ui)
		local selected = current.snap.by_id[id]
		if not selected or selected.root ~= root then return ctx.rerender() end
		if controller == "Simul" then
			ctx.pane_error = "Simul controls this move. Open the checkout in Simul if the preview does not open."
			ctx.cx:open(MoveView.simul_link(root))
		elseif controller == "Spheres" then
			local opened, err = MoveView.open_at(ctx, current.snap.reg, root, MoveView.owner(ctx.cx), selected.project.name, current.snap.cards)
			if opened then ctx.move_pending = { id = id, until_ms = tern.now() + 8000 } end
			ctx.pane_error = err
		else
			ctx.pane_error = why
		end
		ctx.rerender()
	end)
end

local function move_status(ctx, st)
	local state = MoveView.run.state()
	local owner = MoveView.owner(ctx.cx)
	local pending = ctx.move_pending
	if pending then
		if state.sheet and state.sheet.owner == owner then ctx.move_pending = nil
		elseif tern.now() >= pending.until_ms then
			ctx.move_pending = nil
			if ctx.active == pending.id then ctx.pane_error = "Open a Tern desktop window to review the move. Spheres has not stopped any panes." end
		end
	end
	if state.sheet and state.sheet.owner == owner or state.active and state.active.owner == owner and state.active.phase == "waiting" then
		local projects, rows = {}, {}
		for _, card in st.snap.cards do
			table.insert(projects, card.root)
			table.insert(rows, { cwd = card.root, name = card.project.name, fixed = true })
		end
		MoveView.run.publish_projects(owner, projects, rows)
	end
	ctx.seen_moves = ctx.seen_moves or {}
	for _, r in state.records do
		if r.phase ~= "finished" or not r.disk or r.disk.outcome ~= "success" or ctx.seen_moves[r.id] then continue end
		ctx.seen_moves[r.id] = true
		local card = ctx.active and st.snap.by_id[ctx.active]
		if r.owner == owner or (card and canon(card.root) == canon(r.from)) then
			ctx.moved_to = canon(r.to)
			ctx.inventory_selected = ctx.moved_to
			pcall(function() ctx.cx:save() end)
		end
		Inventory.invalidate(ctx.ui, true)
		Mode.after_folder_move(ctx.ui)
	end
	if ctx.moved_to then
		for _, card in st.snap.cards do
			local index = table.find(card.inventory.folders, ctx.moved_to)
			if index then
				ctx.active = card.id
				Mode.choose_checkout(st, card.id .. "|" .. index)
				ctx.moved_to = nil
				pcall(function() ctx.cx:save() end)
				break
			end
		end
	end
	return state
end

local function save(ctx)
	if ctx.closed then return ctx.closed end
	return { page = ctx.page, active = ctx.active, scope = ctx.scope, checkouts = Mode.get(ctx.ui).checkouts,
		moved_to = ctx.moved_to, seen_moves = ctx.seen_moves, inventory_selected = ctx.inventory_selected, kit = Kit.save(Kit.get(ctx.ui)) }
end

local block = {
	title = function() return "Spheres" end,
	-- Keep ⌘Z as a key: the fields use Text's own history, as in Simul.
	features = { "edit" },
	font = "sans",
	init = function(cx, args, saved)
		saved = if type(saved) == "table" then saved else EMPTY
		local page = saved.page or (args and args[1])
		-- Older pages saved an empty choice, which hides every sphere.
		local scope = if saved.scope and next(saved.scope) == nil then nil else saved.scope
		local ctx = { ui = {}, settings = {}, cx = cx, page = if PAGES[page] then page else "projects",
			active = saved.active, scope = scope, moved_to = saved.moved_to, seen_moves = saved.seen_moves,
			inventory_selected = saved.inventory_selected }
		ctx.rerender = function() pcall(function() ctx.cx:render() end) end
		ctx.inventory_wake = ctx.rerender
		pages[ctx] = true
		-- One reveal and one focus go out with the next view; a later one of a kind replaces an earlier one.
		local function frame(op)
			ctx.kit_frame = ctx.kit_frame or {}
			ctx.kit_frame[op[1]] = op
		end
		local st: any
		local kit = Kit.init(ctx.ui, tern, saved.kit, {
			read_only = function() return st ~= nil and st.reason ~= nil end,
			new_sphere = function()
				switch(ctx, st, "edit")
				if ctx.page == "edit" then Mode.act(st, "sph:new") end
			end,
			render = ctx.rerender,
			focus = function(path) frame({ "focus", path }) end,
			reveal = function(path, edge) frame({ "reveal", path, edge or "nearest" }) end,
			open = function(path) ctx.cx:open(path) end,
			copy = function(text) ctx.cx:copy(text) end,
			check_write = function(done) Presence.check(tern, done) end,
			budget = function()
				local ok, value = pcall(tern.kv.get, START_BUDGET_KEY)
				return if ok and StartBudget.valid(value) then value else StartBudget.DEFAULT
			end,
			set_budget = function(value) Kv.shared(tern, START_BUDGET_KEY, value) end,
			save = function() return pcall(function() ctx.cx:save() end) end,
			-- This block has no keys sheet, so `?` opens Kit's, with the block's own keys.
			own_keys = { { keys = { "2" }, label = "Projects" }, { keys = { "?" }, label = "Keys" } },
		})
		if ctx.page == "kit" then Kit.enter(kit); Kit.open(kit) end
		st = Mode.open(refresh(ctx), Source, ctx.rerender, function(path) ctx.focus = path end, nil, nil, function()
			return refresh(ctx)
		end)
		-- A chosen sphere stays chosen under its new name, in every page of this plugin.
		st.renamed = function(from: string, to: string)
			for page in pages do
				if not page.closed and page.scope and page.scope[from] then
					page.scope[from], page.scope[to] = nil, true
					pcall(function() page.cx:save() end)
				end
			end
		end
		if type(saved.checkouts) == "table" then
			st.checkouts, st.entry_changed = saved.checkouts, true
		end
		return ctx
	end,
	save = save,
	-- Tern calls this on close, exit and reload, never for a hidden pane or a closed window.
	-- Without it Kit's scan timer and the redraws would go on for a page that is gone.
	unmount = function(ctx)
		-- Leaving Kit clears the open item. A save after this, on a reload, keeps it.
		ctx.closed = save(ctx)
		Kit.leave(Kit.get(ctx.ui))
	end,
	resize = function(ctx) Kit.resized(Kit.get(ctx.ui)) end,
	view = function(ctx, cx)
		ctx.cx = cx
		refresh(ctx)
		ctx.ui.settings_cols, ctx.ui.settings_rows = cx.cols, cx.rows
		local st = Mode.get(ctx.ui)
		Mode.sync(st, ctx)
		ctx.move = move_status(ctx, st)
		local content, bar
		local nav = Projects.nav(ctx)
		if ctx.page == "edit" then
			sphere_logos(ctx, st, cx)
			local scope
			if ctx.scope then
				scope = { spheres = {} }
				for _, sphere in st.snap.reg.spheres do if ctx.scope[sphere.name] then table.insert(scope.spheres, sphere.name) end end
			end
			ctx.focus_view = scope
			local head = U.div("ar-grid-sort sph-standalone-head", {}, "grid-sort")
			content, bar = Editor.board(st, ctx, head, sort), Editor.bar(st)
			if not st.find and #st.picks == 0 and not st.draft then
				table.insert(bar.c, 1, U.div("sph-nav", { nav[1], nav[2] }, "pages"))
			end
		else
			local kit = Kit.get(ctx.ui)
			local is_kit = ctx.page == "kit"
			content = if is_kit then KitView.body(kit, nil, cx) elseif ctx.page == "history" then Projects.history(st) else Projects.board(st, ctx)
			local open = is_kit and kit.find == true
			local current = if is_kit then "kit" else "projects"
			local controls = {}
			if open then table.insert(controls, Nav.back("kit-find-close")) end
			table.insert(controls, Nav.arena_button(current, true, true, page_action))
			if is_kit then table.insert(controls, KitView.find(kit, nil)) end
			table.insert(controls, U.div("ar-layers", { Nav.arena_button(current, true, false, page_action) }, "layers"))
			table.insert(controls, U.div("ar-fill ar-row-fill", if is_kit then { KitView.hints(kit) } else {}, "fill"))
			table.insert(controls, U.ibutton("edit", "globe", "Edit spheres", "sph:page=edit", "ar-row-btn sph-nav-edit"))
			if ctx.page == "projects" then
				local action = if Setup.can_plan(st.view) then "sph:setup" else nil
				table.insert(controls, U.ibutton("setup", "folder-plus", "Set up project", action, "ar-row-btn"))
				if ctx.setup_result then
					local cli, why = require("./setup_launch").command(tern, ctx.setup_result.folder, require("./lib/folder_move").fenced)
					table.insert(controls, U.button("open-omp", why or "Open omp", if cli then "sph:open-omp" else nil))
				end
			end
			bar = Nav.render(open, is_kit and kit.query.text ~= "", controls)
		end
		local move_layer = MoveView.sheet(ctx, Source.home, MoveView.owner(cx))
		if move_layer and (cx.cols <= 60 or cx.rows <= 22) then bar = nil end
		local body = U.div("ar-body", { content }, "body")
		local children = { body }
		if ctx.page == "kit" and not move_layer then
			for _, node in KitView.footer(Kit.get(ctx.ui)) do table.insert(children, node) end
		end
		if bar then table.insert(children, bar) end
		if ctx.page == "kit" and not move_layer then
			local display = KitView.floating(Kit.get(ctx.ui))
			if display then table.insert(children, display) end
		end
		local app = U.div("ar-app sph-app sph-view sph-standalone" .. (if ctx.page == "kit" then " is-kit is-barless" else ""), children, "app")
		local reveal = if ctx.page == "edit" then Editor.tour(st, app) else nil
		if reveal or ctx.focus or ctx.kit_frame then
			local ops = {}
			if reveal then table.insert(ops, { "reveal", reveal, "start" }) end
			if ctx.focus then table.insert(ops, { "focus", ctx.focus }); ctx.focus = nil end
			if ctx.kit_frame then
				for _, kind in { "reveal", "focus" } do
					if ctx.kit_frame[kind] then table.insert(ops, ctx.kit_frame[kind]) end
				end
				ctx.kit_frame = nil
			end
			cx:frame(ops)
		end
		local layer = move_layer or setup_layer(ctx)
			or (if ctx.page == "edit" then Editor.layer(st, ctx) elseif ctx.page == "kit" then KitView.sheet(Kit.get(ctx.ui)) else nil)
		return { main = U.node("col", nil, { app }), layer = layer }
	end,
	event = function(ctx, ev, cx)
		ctx.cx = cx
		local st = Mode.get(ctx.ui)
		if Setup.editor_event(ctx.setup, ev) then cx:render(); return end
		if ctx.setup then
			if ev.ev == "edit" and ev.id == "layer.scrim.sheet.body.field" then
				if Text.native(ctx.setup.buffer, ev, true) == "submit" then setup_act(ctx.setup, "bx-next") end
			elseif ev.ev == "action" and type(ev.act) == "string" then
				if not Info.act(ctx.ui, ev.act, ev.value) then setup_act(ctx.setup, ev.act, ev.value) end
			end
			cx:render(); return
		end
		if ctx.page == "edit" and Mode.event(st, ev) then cx:render(); return end
		if ctx.page == "kit" and not MoveView.owned_sheet(MoveView.owner(cx)) and Kit.event(Kit.get(ctx.ui), ev) then
			return
		end
		if ev.ev ~= "action" or type(ev.act) ~= "string" then return end
		if ctx.page == "edit" and ev.act == "sph:kit" and not MoveView.owned_sheet(MoveView.owner(cx)) then
			local sphere = Mode.kit_link(st)
			if sphere then
				Mode.act(st, "sph:cancel")
				switch(ctx, st, "kit")
				Kit.open(Kit.get(ctx.ui), sphere)
				cx:render(); cx:save()
			end
			return
		end
		local act, value = ev.act, ev.value
		local owner = MoveView.owner(cx)
		local sheet = MoveView.owned_sheet(owner)
		if sheet and Info.act(ctx.ui, act, value) then cx:render(); return end
		if act:sub(1, 5) == "move-" then
			local copied = MoveView.act(ctx, act, value, owner)
			if copied then cx:copy(copied) end
		elseif sheet then return
		elseif act == "sph:setup" and ctx.page == "projects" and Setup.can_plan(st.view) then open_setup(ctx, st)
		elseif act == "sph:open-omp" and ctx.setup_result then
			require("./setup_launch").open(tern, cx, ctx.setup_result.folder, require("./lib/folder_move").fenced)
		elseif act == "sph:move" then start_move(ctx, st)
		elseif act == "sph:move-fix" then
			local card = ctx.active and st.snap.by_id[ctx.active]
			if card then
				local copied = MoveView.page_act(ctx, st.snap.reg, card.root, card.project,
					"page-mv-fix", value, function(_, text) cx:copy(text) end, owner)
				if copied then cx:copy(copied) end
			end
		elseif act == "sph:move-shell" and ctx.active then
			local card = st.snap.by_id[ctx.active]
			for _, r in MoveView.run.state().records do
				if card and r.id == value and r.phase == "finished" and r.disk and r.disk.outcome == "success"
					and canon(r.to) == canon(card.root) and not MoveView.run.fenced(r.to) then
					cx:open(MoveView.shell_link(r.to))
					break
				end
			end
		elseif act == "sph:page" then switch(ctx, st, value)
		elseif act == "sph:period" then Inventory.set_discovery(tern, value)
		elseif act == "sph:scope" then ctx.scope_open = not ctx.scope_open
		elseif act == "sph:scope-all" then ctx.scope = nil
		elseif act == "sph:scope-choice" and st.snap.names[value] then
			ctx.scope = ctx.scope or {}
			ctx.scope[value] = not ctx.scope[value] or nil
			if next(ctx.scope) == nil then ctx.scope = nil end
		elseif act == "sph:project" and st.snap.by_id[value] then
			ctx.active, ctx.pane_error = if ctx.active == value then nil else value, nil
			if ctx.inventory_selected and (not ctx.active or not table.find(st.snap.by_id[value].inventory.folders, ctx.inventory_selected)) then
				ctx.inventory_selected, ctx.moved_to = nil, nil
			end
		elseif act == "sph:pane" and ctx.active then
			local card = st.snap.by_id[ctx.active]
			for _, pane in if card then card.inventory.panes else {} do
				if tostring(pane.pane) == value and pane.state ~= "exited" then
					if pane.window ~= nil then
						cx:open("tern-spheres-pane://" .. value, { window = pane.window })
					else
						ctx.pane_error = "Open this pane in Tern. Spheres cannot identify its window."
					end
					break
				end
			end
		elseif ctx.page == "edit" then
			if not Info.act(ctx.ui, act, value) then Mode.act(st, act, value, ev) end
		elseif act == "sph:checkout" then Mode.choose_checkout(st, value or "")
		elseif act == "sph:rescan" then Source.rescan(ctx.ui) end
		cx:render()
		cx:save()
	end,
	key = function(ctx, key, cx)
		ctx.cx = cx
		local st = Mode.get(ctx.ui)
		if Setup.editor_key(ctx.setup, key) then cx:render(); return true end
		if ctx.setup and type(key) == "table" then
			if key.name == "escape" then setup_act(ctx.setup, "bx-back")
			elseif key.name == "enter" then setup_act(ctx.setup, "bx-next")
			else Text.key(ctx.setup.buffer, key, false) end
			cx:render(); return true
		end
		local sheet = MoveView.owned_sheet(MoveView.owner(cx))
		if sheet then
			if type(key) == "table" and key.name == "escape" then MoveView.run.cancel(sheet.generation); cx:render() end
			return true
		end
		if ctx.page == "kit" and Kit.key(Kit.get(ctx.ui), key, KitKeys.command(key)) then
			return true
		end
		if type(key) == "table" and not (st.sheet or st.find or st.draft or #st.picks > 0 or st.tour_drawn) and not key.ctrl and not key.alt and not key.meta then
			if key.name == "2" then switch(ctx, st, "projects"); cx:render(); cx:save(); return true end
			if key.name == "3" then switch(ctx, st, "kit"); cx:render(); cx:save(); return true end
		end
		if Mode.key_act(key) == "sph:escape" and ctx.page ~= "projects" and not (st.sheet or st.find or st.draft or #st.picks > 0 or st.tour_drawn) then
			switch(ctx, st, "projects"); cx:render(); cx:save(); return true
		end
		return ctx.page == "edit" and Mode.key(st, key)
	end,
}

tern.block.define("page", block)
-- The second kind advertises exactly the editor this host can serve.
tern.block.define(string.sub(Kind, #"spheres." + 1), block)
