--!nonstrict
local Editor = require("./lib/v_spheres_edit")
local Info = require("./lib/info")
local Inventory = require("./lib/inventory_host")
local Kind = require("./lib/spheres_view_kind")
local Kv = require("./lib/kv")
local Projects = require("./lib/standalone_projects")
local Store = require("./lib/spheres_file")
local U = require("./lib/view_ui")
local Mode = Editor.mode
local Source = { standalone = true }
local EMPTY = {}
local pages = setmetatable({}, { __mode = "k" })

local function tick()
	tern.timer(1500, tick)
	Kv.check(tern)
	for ctx in pages do ctx.rerender() end
end
tern.timer(1500, tick)

function Source.projects(ctx, reg, home, text) return Inventory.read(tern, ctx, reg, home, text) end
function Source.rescan(ui) Inventory.invalidate(ui, true) end
function Source.home() return Store.home(tern.getenv) end
function Source.view(_, io, home) return Store.view(io, EMPTY, home) end
function Source.tile(_, name)
	return U.el("span", { class = "ar-ptile", key = "tile" }, { U.text("ar-ptile-letter", U.initial(name)) })
end
function Source.color() return 1 end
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
	ctx.page, ctx.pane_error, st.tour_drawn = page, nil, false
	ctx.focus = "main.app"
end

local block = {
	title = function() return "Spheres" end,
	features = { "edit", "undo" },
	font = "sans",
	init = function(cx, args, saved)
		saved = if type(saved) == "table" then saved else EMPTY
		local page = saved.page or (args and args[1])
		local ctx = { ui = {}, settings = {}, cx = cx, page = if PAGES[page] then page else "projects",
			active = saved.active, scope = saved.scope }
		ctx.rerender = function() pcall(function() ctx.cx:render() end) end
		ctx.inventory_wake = ctx.rerender
		pages[ctx] = true
		local st = Mode.open(refresh(ctx), Source, ctx.rerender, function(path) ctx.focus = path end, nil, nil, function()
			return refresh(ctx)
		end)
		if type(saved.checkouts) == "table" then
			st.checkouts, st.entry_changed = saved.checkouts, true
		end
		return ctx
	end,
	save = function(ctx)
		return { page = ctx.page, active = ctx.active, scope = ctx.scope, checkouts = Mode.get(ctx.ui).checkouts }
	end,
	view = function(ctx, cx)
		ctx.cx = cx
		refresh(ctx)
		ctx.ui.settings_cols, ctx.ui.settings_rows = cx.cols, cx.rows
		local st = Mode.get(ctx.ui)
		Mode.sync(st, ctx)
		local content, bar
		local nav = Projects.nav(ctx)
		if ctx.page == "edit" then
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
			content = if ctx.page == "kit" then Projects.kit(st, ctx) elseif ctx.page == "history" then Projects.history(st) else Projects.board(st, ctx)
			bar = U.div("ar-row sph-nav", nav, "row")
		end
		local app = U.div("ar-app sph-app sph-view sph-standalone", { U.div("ar-body", { content }, "body"), bar }, "app")
		local reveal = if ctx.page == "edit" then Editor.tour(st, app) else nil
		if reveal or ctx.focus then
			local ops = {}
			if reveal then table.insert(ops, { "reveal", reveal, "start" }) end
			if ctx.focus then table.insert(ops, { "focus", ctx.focus }); ctx.focus = nil end
			cx:frame(ops)
		end
		return { main = U.node("col", nil, { app }), layer = if ctx.page == "edit" then Editor.layer(st, ctx) else nil }
	end,
	event = function(ctx, ev, cx)
		ctx.cx = cx
		local st = Mode.get(ctx.ui)
		if ctx.page == "edit" and Mode.event(st, ev) then cx:render(); return end
		if ev.ev ~= "action" or type(ev.act) ~= "string" then return end
		local act, value = ev.act, ev.value
		if act == "sph:page" then switch(ctx, st, value)
		elseif act == "sph:period" then Inventory.set_discovery(tern, value)
		elseif act == "sph:scope" then ctx.scope_open = not ctx.scope_open
		elseif act == "sph:scope-all" then ctx.scope = nil
		elseif act == "sph:scope-choice" and st.snap.names[value] then
			ctx.scope = ctx.scope or {}
			ctx.scope[value] = not ctx.scope[value] or nil
		elseif act == "sph:project" and st.snap.by_id[value] then
			ctx.active, ctx.pane_error = if ctx.active == value then nil else value, nil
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
		if Mode.key_act(key) == "sph:escape" and ctx.page ~= "projects" and not (st.sheet or st.find or st.draft or #st.picks > 0 or st.tour_drawn) then
			switch(ctx, st, "projects"); return true
		end
		return ctx.page == "edit" and Mode.key(st, key)
	end,
}

tern.block.define("page", block)
-- The second kind advertises exactly the editor this host can serve.
tern.block.define(string.sub(Kind, #"spheres." + 1), block)
