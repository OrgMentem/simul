--!nonstrict
local Editor = require("./lib/v_spheres_edit")
local Info = require("./lib/info")
local Kind = require("./lib/spheres_view_kind")
local Kv = require("./lib/kv")
local Projects = require("./lib/standalone_projects")
local Store = require("./lib/spheres_file")
local U = require("./lib/view_ui")
local Mode = Editor.mode
local Source = { standalone = true, projects = Projects.read }
local EMPTY = {}
local pages = setmetatable({}, { __mode = "k" })

local function tick()
	tern.timer(1500, tick)
	Kv.check(tern)
	for ctx in pages do ctx.rerender() end
end
tern.timer(1500, tick)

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

local block = {
	title = function() return "Spheres" end,
	features = { "edit", "undo" },
	font = "sans",
	init = function(cx)
		local ctx = { ui = {}, settings = {}, scan = {}, cx = cx, now_ms = tern.now() }
		ctx.rerender = function() pcall(function() ctx.cx:render() end) end
		pages[ctx] = true
		Mode.open(ctx, Source, ctx.rerender, function(path) ctx.focus = path end, nil, nil, function()
			ctx.now_ms = tern.now()
			return ctx
		end)
		return ctx
	end,
	view = function(ctx, cx)
		ctx.cx, ctx.now_ms = cx, tern.now()
		ctx.ui.settings_cols, ctx.ui.settings_rows = cx.cols, cx.rows
		local st = Mode.get(ctx.ui)
		Mode.sync(st, ctx)
		local head = U.div("ar-grid-sort sph-standalone-head", { U.text("sph-no-agents", "Projects only. Spheres does not show agents.", "scope") }, "grid-sort")
		local app = U.div("ar-app sph-app sph-view sph-standalone", {
			U.div("ar-body", { Editor.board(st, ctx, head, sort) }, "body"), Editor.bar(st),
		}, "app")
		local reveal = Editor.tour(st, app)
		if reveal or ctx.focus then
			local ops = {}
			if reveal then table.insert(ops, { "reveal", reveal, "start" }) end
			if ctx.focus then table.insert(ops, { "focus", ctx.focus }); ctx.focus = nil end
			cx:frame(ops)
		end
		return { main = U.node("col", nil, { app }), layer = Editor.layer(st, ctx) }
	end,
	event = function(ctx, ev, cx)
		ctx.cx = cx
		local st = Mode.get(ctx.ui)
		if Mode.event(st, ev) then cx:render(); return end
		if ev.ev == "action" and type(ev.act) == "string" then
			if not Info.act(ctx.ui, ev.act, ev.value) then Mode.act(st, ev.act, ev.value, ev) end
			cx:render()
		end
	end,
	key = function(ctx, key, cx)
		ctx.cx = cx
		return Mode.key(Mode.get(ctx.ui), key)
	end,
}

tern.block.define("page", block)
-- The second kind advertises exactly the editor this host can serve.
tern.block.define(string.sub(Kind, #"spheres." + 1), block)
