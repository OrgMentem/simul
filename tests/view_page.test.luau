--!nonstrict
-- Run with: luau tests/view_page.test.luau
-- A project's page (lib/v_page.luau) through the fake `tern.ui`: what it shows
-- from a probe (checks and fixes, the start, the settings, the folders and
-- omp's screens), what each act does (settings maps, probe requests and
-- actions, the new-agent form with a brief, the appearance editor) and the keys.
local C = require("../lib/contracts")
local Fake = require("./helpers/fake_ui")
local Keys = require("../lib/keys")
local Model = require("../lib/model")
local Page = require("../lib/v_page")
local Route = require("../lib/route")
local U = require("../lib/ui")
local sample = require("./samples/model")

U.use(Fake.ui)

local T = require("./helpers/check")
local check = T.check

local NOW: number = sample.now

-- A kv in memory under a fake `tern`: the page reads and writes the probe keys.
local store: { [string]: any } = {}
local warned: { string } = {}
Page.api = {
	kv = {
		get = function(key: string): any
			return store[key]
		end,
		set = function(key: string, value: any)
			store[key] = value
		end,
	},
	log = { warn = function(...: any) table.insert(warned, table.concat({ ... }, " ")) end },
}
-- An empty kv for the next case, under a new api: lib/kv.luau keeps its
-- guards per api, and would put a write of the last case back.
local function reset()
	store = {}
	Page.api = table.clone(Page.api)
end

local SETTINGS: C.Settings = {
	sound = true,
	all_windows = false, actions = C.default_actions(),
}

local function ctx_of(name: string?, settings: { [string]: any }?, probes: any?): C.ViewCtx
	local ui: C.Ui = { view = "projects", lane = "needs", cursor = {}, drafts = {}, gen = "g", counter = 0 }
	if name ~= nil then
		ui.page = { name = name }
	end
	local s = table.clone(SETTINGS)
	for k, v in settings or {} do
		(s :: any)[k] = v
	end
	Model.colors = s.colors or {}
	return { list = sample.list, ui = ui, settings = s, now = NOW, detail = nil, probes = probes }
end

local function tree(ctx: C.ViewCtx): Fake.Node
	local body = U.div("ar-body", { Page.render(ctx) }, "body")
	return U.div("ar-app", { U.div("ar-app", { body }, "app") }, "main")
end

-- A probe like the fixture's (prototype/fixture.luau `probe`).
local function probe(cwd: string, extra: { [string]: any }?): any
	local mine = cwd .. "/.omp/AGENTS.md"
	local out: any = {
		at = NOW - 240, ok = true, omp = "18.18.3", model = "claude-opus-5-5", window = 1000000, total = 24310,
		parts = {
			{ id = "main", label = "main prompt", tokens = 5100 }, { id = "skills", label = "skill list", tokens = 1846 },
			{ id = "tools", label = "tool definitions", tokens = 14200 }, { id = "files", label = "context files", tokens = 2292 },
			{ id = "other", label = "other prompt blocks", tokens = 872 },
		},
		largest = { { name = "eval", kind = "tool", tokens = 9050 }, { name = "task", kind = "tool", tokens = 1880 } },
		files = { loaded = { mine }, shadowed = { { path = cwd .. "/CLAUDE.md", by = mine } }, tokens = { [mine] = 1190 } },
		changes = { { at = NOW - 2 * 86400, text = "tool eval grew", tokens = 420 }, { at = NOW - 20 * 86400, text = "tool catalog_lookup removed", tokens = -540 } },
		orphans = { { path = "/Users/me/.omp/wt/t012345678", reason = "task-isolation leftover (no live task owns it)" } },
	}
	for k, v in extra or {} do
		out[k] = v
	end
	return out
end

local CWD = "/work/raven-kit"

-- Without a probe ---------------------------------------------------------------------------------

do
	local ctx = ctx_of("raven-kit")
	local root = tree(ctx)
	check("page: it takes the body's place under a node keyed pg", Fake.path(root, "main.app.body.pg") ~= nil)
	check("page: with no probe it says so", string.find(Fake.text(root), "Not checked yet", 1, true) ~= nil)
	check("page: the header has back, the mark, the name and the plus in the primary folder",
		Fake.act(Fake.path(root, "main.app.body.pg.head.back") :: Fake.Node) == "page-close"
		and Fake.by_key(Fake.path(root, "main.app.body.pg.head") :: Fake.Node, "tile") ~= nil
		and Fake.act(Fake.path(root, "main.app.body.pg.head.new") :: Fake.Node) == "new-here=" .. CWD)
	check("page: no page when none is open", Page.render(ctx_of(nil)) == nil)
	check("page: the pencil is a native title editor, with no palette or logo field at rest",
		Fake.path(root, Page.TITLE).k == "editor" and not Fake.path(root, Page.PATH) and not Fake.by_key(root, "appearance"))
end

-- With a probe --------------------------------------------------------------------------------------

do
	local ctx = ctx_of("raven-kit", nil, { [CWD] = probe(CWD) })
	local root = tree(ctx)
	local text = Fake.text(root)
	check("start: the total and its share of the window", string.find(text, "24.3k", 1, true) ~= nil and string.find(text, "2.4%", 1, true) ~= nil, text)
	check("start: the parts bar has a segment per part", #Fake.by_class(root, "ar-pg-seg") == 5)
	check("start: the largest items", string.find(text, "Largest: eval 9.1k", 1, true) ~= nil)
	check("start: how long ago it was checked", string.find(text, "Checked 4m ago", 1, true) ~= nil, text)
	check("start: no Probe button", Fake.by_key(root, "probe") == nil and string.find(text, "Probe", 1, true) == nil, text)
	local fresh_text = Fake.text(tree(ctx_of("raven-kit", nil, { [CWD] = probe(CWD, { at = NOW - 30 }) })))
	check("start: a check under a minute reads now", string.find(fresh_text, "Checked now", 1, true) ~= nil, fresh_text)
	check("start: what changed, with signed deltas", string.find(text, "+420", 1, true) ~= nil and string.find(text, "−540", 1, true) ~= nil)
	local fails = Fake.by_class(root, "ar-pg-fix")
	check("checks: a failing check shows with its fixes beside it", #fails >= 1 and #Fake.by_class(fails[1], "ar-btn") >= 1)
	local acts: { string } = {}
	Fake.walk(root, function(node)
		local act = Fake.act(node)
		if act ~= nil and string.sub(act, 1, 8) == "page-fix" then table.insert(acts, act) end
	end)
	check("checks: a fix's act names its check and its place", #acts >= 1 and string.match(acts[1], "^page%-fix=%d+%.%d+$") ~= nil, table.concat(acts, ","))
	local passing = Fake.by_key(root, "pass")
	check("checks: passing checks fold behind a button", passing ~= nil and string.find(Fake.text(passing), "Show %d+ passing") ~= nil)
	local open = ctx_of("raven-kit", nil, { [CWD] = probe(CWD) })
	open.ui.page.passing = true
	check("checks: the button opens them", #Fake.by_class(tree(open), "ar-pg-pass") > 0)
	local busy = ctx_of("raven-kit", nil, { [CWD] = probe(CWD, { busy = true }) })
	local busy_start = Fake.by_key(tree(busy), "start")
	check("start: while the host checks, a wait mark breathes in the head", busy_start ~= nil and Fake.by_key(busy_start, "g") ~= nil)
	local asked = ctx_of("raven-kit", nil, { [CWD] = probe(CWD, { at = NOW - 500 }) })
	asked.ui.page.asked, asked.ui.page.asked_cwd = NOW - 5, CWD
	check("start: right after a request the wait mark breathes too", Fake.by_key(Fake.by_key(tree(asked), "start"), "g") ~= nil)
	check("start: at rest no wait mark", Fake.by_key(Fake.by_key(root, "start"), "g") == nil)
	local failed = ctx_of("raven-kit", nil, { [CWD] = { at = NOW, ok = false, error = "omp is not installed" } })
	check("page: a failed probe says why", string.find(Fake.text(tree(failed)), "Check failed: omp is not installed", 1, true) ~= nil)
	local noted = ctx_of("raven-kit", nil, { [CWD] = probe(CWD, { note = "git refused: dirty" }) })
	check("checks: the host's note shows", string.find(Fake.text(tree(noted)), "git refused: dirty", 1, true) ~= nil)
end

-- The settings, the folders and omp -----------------------------------------------------------------

do
	local ctx = ctx_of("raven-kit", { pins = { ["raven-kit"] = true }, logos = { ["raven-kit"] = "/logos/r.png" }, colors = { ["raven-kit"] = 5 } })
	local root = tree(ctx)
	local look = Fake.path(root, "main.app.body.pg.scroll.cols.side.look") :: Fake.Node
	local switch = Fake.find(look, function(n) return n.k == "switch" end)
	check("in Simul: the pin switch shows the setting", switch ~= nil and switch.p.on == true and Fake.act(Fake.by_key(look, "pin") :: Fake.Node) == "page-pin=raven-kit")
	check("in Simul: the header owns the mark; the body has no duplicate controls",
		not Fake.by_key(look, "logo") and not Fake.by_key(look, "colour") and Fake.act(Fake.by_key(root, "mark")) == "page-appearance")
	check("in Simul: the mark takes the set colour", Fake.has_class(Fake.path(root, "main.app.body.pg.head.mark") :: Fake.Node, "is-c5"))

	local folders = Fake.path(root, "main.app.body.pg.scroll.cols.side.folders") :: Fake.Node
	check("folders: the primary one carries the chip and the hint", string.find(Fake.text(Fake.by_key(folders, "f1") :: Fake.Node), "Primary", 1, true) ~= nil and string.find(Fake.text(folders), "New agents from this card open here", 1, true) ~= nil)
	local omp = Fake.path(root, "main.app.body.pg.scroll.cols.side.omp") :: Fake.Node
	local screens: { string } = {}
	Fake.walk(omp, function(node)
		local act = Fake.act(node)
		if act ~= nil then table.insert(screens, act) end
	end)
	check("omp: a button per screen, each with the folder", table.concat(screens, ",") == "omp-screen=extensions:" .. CWD .. ",omp-screen=context:" .. CWD .. ",omp-screen=model:" .. CWD .. ",omp-screen=settings:" .. CWD, table.concat(screens, ","))
end

-- A parent bundle applies here too, but only its own folder can detach it.
do
	local editor = require("../lib/spheres_editor")
	local policy = [[{"version":2,"owner":"tools","spheres":[],"projects":{
		"/work":{"bundles":["~/kit/inherited"]},
		"/work/raven-kit":{"bundles":["~/kit/colour:tools","~/kit/uncached"]},
		"/work/sibling":{"bundles":["~/kit/unrelated"]}
	}}]]
	local io = {
		getenv = function(name) return if name == "HOME" then "/home/user" else nil end,
		fs = {
			exists = function(path) return path == "/home/user/.config/simul/spheres.json" end,
			read = function(path) return assert(if path:match("spheres%.json$") then policy else nil) end,
		},
		now = function() return 0 end,
	}
	editor.use(io)
	local ctx = ctx_of("raven-kit")
	local st = require("../lib/kit_state").init(ctx.ui, Page.api, nil, {})
	st.model = { items = {
		{ kind = "mcp", bundle = "/home/user/kit/colour:tools" },
		{ kind = "skill", bundle = "/home/user/kit/colour:tools" },
		{ kind = "skill", bundle = "/home/user/kit/colour:tools" },
	} }
	local kit = Fake.path(tree(ctx), "main.app.body.pg.scroll.cols.side.kit")
	local text = Fake.text(kit)
	check("Kit offers an attachment without a sphere", Fake.act(Fake.by_key(kit, "attach")) == "page-kit-attach=" .. CWD)
	check("only direct attachments have controls", not text:find("inherited") and not text:find("unrelated")
		and Fake.act(Fake.by_key(kit, "detach")) == "page-kit-detach=" .. CWD .. ":/home/user/kit/colour:tools")
	check("Kit shows counts from its last scan or a folder when unknown", text:find("2 skills · 1 MCP server") and text:find("~/kit/uncached") ~= nil)
	policy = policy:gsub('"tools"', '"hand"')
	editor.use(io)
	local locked = Fake.path(tree(ctx), "main.app.body.pg.scroll.cols.side.kit")
	check("a hand-edited policy still lists the bundle but offers no writes", Fake.text(locked):find("colour:tools")
		and not Fake.by_key(locked, "attach") and not Fake.by_key(locked, "detach"))
	editor.use(nil)
end

-- Folders --------------------------------------------------------------------------------------------

do
	local ctx = ctx_of(nil)
	local project = Page.project(ctx, "raven-kit") :: Model.Project
	check("folders: the card's folder is the primary one by default", Page.folders(ctx, project)[1] == CWD and Page.primary(ctx, project) == CWD)
	project.agents[1].home = "/work/raven-kit-2"
	local two = Page.folders(ctx, project)
	check("folders: another folder of an agent is a folder too", table.find(two, "/work/raven-kit-2") ~= nil and table.find(two, CWD) ~= nil)
	local set = ctx_of(nil, { primary = { ["raven-kit"] = "/work/raven-kit-2" } })
	check("folders: a primary the project still has comes first", Page.folders(set, project)[1] == "/work/raven-kit-2" and Page.primary(set, project) == "/work/raven-kit-2")
	local gone = ctx_of(nil, { primary = { ["raven-kit"] = "/work/elsewhere" } })
	check("folders: a primary it no longer has is ignored", Page.primary(gone, project) == CWD and Page.folders(gone, project)[1] == CWD)
	project.agents[1].home = nil
end

-- Acts ----------------------------------------------------------------------------------------------------

local looks: { any } = {} -- each search for logo images the page started: its folder and state
local finds: { string } = {} -- each new look for the logo that Auto shows
local function harness(ctx: C.ViewCtx, probes: any?): (any, any, { string }, { any })
	local log: { string } = {}
	local writes = {}
	local roster: any = { ui = ctx.ui, probes = probes }
	local hooks: Page.Hooks = {
		ctx = function() return ctx end,
		commit = function(name: string, value: any)
			table.insert(writes, { name = name, value = value })
			local parts: { string } = {}
			for k, v in value do table.insert(parts, k .. "=" .. tostring(v)) end
			table.sort(parts)
			table.insert(log, "commit " .. name .. " " .. table.concat(parts, ","))
			-- As the roster does: an appearance patch shows at once.
			local change = if name == "appearance" then C.appearance(ctx.settings, value) else nil
			if change then
				for _, map in { "display_names", "mark_kinds", "mark_icons", "logos", "colors" } do
					if not (ctx.settings :: any)[map] then (ctx.settings :: any)[map] = {} end
				end
				C.apply_appearance(ctx.settings, change)
			end
		end,
		logo_image = function(path: string): string? return if path == "/logos/new" then "new-blob" else nil end,
		look = function(folder: string): any
			local search = { folder = folder, finding = true, found = {}, blobs = {}, later = function() end }
			table.insert(looks, search)
			return search
		end,
		find_logo = function(name: string) table.insert(finds, name) end,
		action = function(kind: string, payload: any)
			local parts: { string } = {}
			for k, v in payload do table.insert(parts, k .. "=" .. tostring(v)) end
			table.sort(parts)
			table.insert(log, "action " .. kind .. " " .. table.concat(parts, ","))
		end,
		open_new = function(cwd: string, brief: string?)
			table.insert(log, "new " .. cwd .. " " .. tostring(brief ~= nil))
		end,
		focus = function(path: string?) table.insert(log, "focus " .. tostring(path)) end,
		notice = function(text: string) table.insert(log, "notice " .. text) end,
		settings = function(tab: string) table.insert(log, "settings " .. tab) end,
		reveal = function(path: string) table.insert(log, "reveal " .. path) end,
	}
	return roster, hooks, log, writes
end

-- The failing budget check's second fix opens Settings › Projects, where the
-- budget is (0.244.0).
do
	local probes = { [CWD] = probe(CWD) }
	local ctx = ctx_of("raven-kit", { start_budget = "16000" }, probes)
	local roster, hooks, log = harness(ctx, probes)
	local checks = Page.checks(probes[CWD], CWD, C.budget(ctx.settings))
	local at = nil
	for i, c in checks do
		if c.id == "budget" then at = i end
	end
	local fix = if at ~= nil then checks[at].fixes[2] else nil
	check("checks: the failing budget check offers Change the budget", fix ~= nil and fix.kind == "settings" and fix.label == "Change the budget")
	Page.act(roster, "page-fix", tostring(at) .. ".2", hooks)
	check("checks: Change the budget opens Settings › Projects", log[#log] == "settings projects", tostring(log[#log]))
end

do
	local ctx = ctx_of("raven-kit", { display_names = { ["raven-kit"] = "🐦 Raven" }, colors = { ["raven-kit"] = 5 } })
	local roster, hooks, log, writes = harness(ctx)
	local function act(action, value) Page.act(roster, action, value, hooks) end
	local closed = tree(ctx)
	check("title: the saved alias sits under the pencil", Fake.path(closed, Page.TITLE).p.text == "🐦 Raven")
	act("page-appearance")
	local edit = ctx.ui.page.edit
	local initial = tree(ctx)
	check("mark: opening it leaves the keyboard down", edit.field == nil and #log == 0)
	local outside = { page = { edit = {} } }
	check("mark: the menu has four sources, defaults to Auto; an outside tap closes it and still acts",
		#Fake.by_class(initial, "ar-pg-kind") == 4 and Fake.has_class(Fake.by_key(initial, "auto"), "is-on")
		and Fake.act(Fake.by_key(initial, "appearance")) == "pop-stay"
		and not require("../lib/pop").outside(outside, { ev = "action", act = "page-pin", id = "main.app.pg.scroll.cols" }) and outside.page.edit == nil)
	check("mark: no Save, Cancel or Undo before a change", not Fake.by_key(initial, "save") and not Fake.by_key(initial, "cancel")
		and not Fake.by_key(initial, "undo"))
	local swatches = Fake.by_class(initial, "ar-pg-sw")
	check("mark: twelve swatches show the project's saved colour", #swatches == 12
		and Fake.has_class(Fake.by_key(Fake.by_key(initial, "colours"), "c5"), "is-on"))
	act("page-colour", "6")
	local coloured = tree(ctx)
	check("colour: a tap saves the colour at once and keeps the menu open", #writes == 1 and writes[1].value.color == 6
		and writes[1].value.label == nil and ctx.settings.colors["raven-kit"] == 6 and ctx.ui.page.edit == edit
		and Fake.has_class(Fake.by_key(coloured, "mark"), "is-c6") and Fake.act(Fake.by_key(coloured, "undo")) == "page-undo")
	act("page-colour", "13")
	act("page-icon", "flask")
	check("colour: an invalid colour, or a glyph outside Icon, writes nothing", #writes == 1)
	act("page-title")
	local title = Fake.path(initial, Page.TITLE)
	local wrapper_id = string.gsub(Page.TITLE, "%.editor$", "")
	local title_act = Fake.act(Fake.path(initial, wrapper_id))
	check("title: the same native field gains a caret and its tap stays inside the menu", log[#log] == "focus " .. Page.TITLE
		and Fake.event_id(initial, title, "main") == Page.TITLE and Fake.path(tree(ctx), Page.TITLE).p.cursor == 8
		and title_act == "pop-stay"
		and not require("../lib/pop").outside(ctx.ui, { ev = "action", act = title_act, id = wrapper_id }) and ctx.ui.page.edit == edit)
	edit.title.text, edit.title.cursor = "  New name  ", 3
	act("page-kind", "icon")
	check("title: a tap on a choice saves the typed name first, then the choice", #writes == 3 and writes[2].value.label == "New name"
		and writes[3].value.kind == "icon" and ctx.settings.display_names["raven-kit"] == "New name" and edit.field == nil)
	act("page-icon", "flask")
	local icon = tree(ctx)
	local function last_key(t: any): string? local c = Fake.by_key(t, "appearance").c; return c[#c].p.key end
	check("icon: the colours lead the twenty-four glyphs; the kind tabs stay at the foot", Fake.by_key(icon, "appearance").c[1].p.key == "colours"
		and #Fake.by_class(icon, "ar-pg-symbol") == 24 and last_key(initial) == "kinds" and last_key(icon) == "kinds")
	check("icon: a glyph tap saves only the glyph", #writes == 4 and writes[4].value.icon == "flask" and writes[4].value.kind == nil
		and #Fake.by_class(Fake.by_key(icon, "mark"), "ar-mark-flask") == 1)
	act("page-undo")
	local undone = writes[5].value
	check("undo: one write puts back what the menu changed since it opened", #writes == 5 and undone.label == "🐦 Raven"
		and undone.color == 5 and undone.kind == "auto" and undone.icon == "folder"
		and ctx.settings.display_names["raven-kit"] == "🐦 Raven" and ctx.settings.colors["raven-kit"] == 5
		and edit.title.text == "🐦 Raven" and edit.tab == "auto" and not Fake.by_key(tree(ctx), "undo"))
	act("page-kind", "file")
	local empty = tree(ctx)
	check("file: with no saved PNG the tab shows a native path field and writes nothing",
		#writes == 5 and #Fake.by_class(empty, "ar-pg-sw") == 0 and Fake.path(empty, Page.PATH).k == "editor"
		and Fake.path(empty, Page.PATH).p.maxLines == 4 and Fake.event_id(empty, Fake.path(empty, Page.PATH), "main") == Page.PATH
		and #Fake.by_class(empty, "ar-pg-logo") == 1 and #Fake.by_class(empty, "ar-wait-spinner") == 1)
	act("page-logo")
	edit.path.text = "/not/a/png"
	act("page-field-done")
	check("file: a PNG that does not load shows its error at the field and writes nothing", #writes == 5 and edit.field == "path"
		and string.find(Fake.text(tree(ctx)), "Cannot load this file", 1, true) ~= nil
		and Fake.has_class(Fake.by_key(Fake.by_key(tree(ctx), "appearance"), "path"), "is-error"))
	edit.path.text = "  /logos/new  "
	act("page-field-done")
	check("file: ⏎ saves a PNG that loads and makes the mark a File", #writes == 6 and writes[6].value.path == "/logos/new"
		and writes[6].value.kind == "file" and edit.field == nil and not edit.issue
		and Fake.find(Fake.by_key(tree(ctx), "mark"), function(n) return n.k == "image" and n.p.blob == "new-blob" end) ~= nil)
	act("page-appearance")
	check("close: a tap on the mark only closes the menu", ctx.ui.page.edit == nil and #writes == 6)
	act("page-appearance")
	check("reopen: the menu shows the saved File mark", ctx.ui.page.edit.tab == "file" and ctx.ui.page.edit.path.text == "/logos/new")
end

do
	local ctx = ctx_of("raven-kit", { logos = { ["raven-kit"] = "/logos/old", other = "/logos/new", missing = "/bad" },
		display_names = { ["raven-kit"] = "Bird" }, mark_icons = { ["raven-kit"] = "server" } })
	ctx.logos = { other = "new-blob" }
	local roster, hooks, log, writes = harness(ctx)
	local function act(action, value) Page.act(roster, action, value, hooks) end
	act("page-title")
	local edit = ctx.ui.page.edit
	local options = Fake.by_class(tree(ctx), "ar-pg-logo")
	check("legacy: a saved logo opens in File even if it cannot load", edit.tab == "file" and edit.path.text == "/logos/old")
	check("file: only real loaded logos have quick picks", #options == 1 and Fake.act(options[1]) == "page-file-pick=/logos/new")
	act("page-file-pick", "/logos/new")
	check("file: a pick saves that PNG at once", #writes == 1 and writes[1].value.path == "/logos/new" and writes[1].value.kind == "file"
		and writes[1].value.label == nil)
	act("page-title-reset")
	check("reset: the folder name saves at once", #writes == 2 and writes[2].value.label == "" and ctx.settings.display_names["raven-kit"] == nil)
	edit.title.text = "Typed"
	act("page-pass")
	check("page acts: nothing is blocked; another act saves a typed name and keeps the menu", ctx.ui.page.passing == true
		and ctx.ui.page.edit == edit and #writes == 3 and writes[3].value.label == "Typed"
		and not string.find(table.concat(log, "\n"), "notice", 1, true))
	edit.title.text = "Again"
	act("page-open", "other")
	check("navigation: opening another page saves the typed name first", ctx.ui.page.name == "other" and not ctx.ui.page.edit
		and #writes == 4 and writes[4].value.project == "raven-kit" and writes[4].value.label == "Again")
	act("page-appearance")
	check("open: a different project has its own menu", ctx.ui.page.edit.title.text == "" and ctx.ui.page.edit.path.text == "/logos/new"
		and not ctx.ui.page.edit.field)
	act("page-title")
	act("page-close")
	check("navigation: back closes the menu and the page with no write", ctx.ui.page == nil and #writes == 4 and log[#log] == "focus nil")
end

-- File: images found in the project's own folder.
do
	local ctx = ctx_of("raven-kit", { logos = { other = "/logos/new" } })
	ctx.logos = { other = "used-blob" }
	local roster, hooks, _, writes = harness(ctx)
	local function act(action, value) Page.act(roster, action, value, hooks) end
	local function options() return Fake.by_class(tree(ctx), "ar-pg-logo") end
	table.clear(looks)
	tree(ctx) -- the page is on screen before its menu opens
	act("page-appearance")
	check("search: the other tabs start none", #looks == 0)
	act("page-kind", "file")
	act("page-kind", "auto")
	act("page-kind", "file")
	check("search: File looks once, in the page's folder", #looks == 1 and looks[1].folder == ctx.ui.page.cwd and looks[1].folder ~= nil)
	check("search: a spinner follows the logos in use", #options() == 2 and #Fake.by_class(tree(ctx), "ar-wait-spinner") == 1)
	local folder, blobs = looks[1].folder, { [looks[1].folder .. "/logo.png"] = "own-blob", ["/logos/new"] = "used-blob" }
	ctx.logo_image = function(path) return blobs[path] end
	looks[1].finding, looks[1].found = nil, { { folder .. "/cut.svg", folder .. "/logo.png" }, { folder .. "/cut-logo.png" } }
	local found = options()
	check("search: the found image follows, by its first file that loads", #found == 2 and Fake.act(found[2]) == "page-file-pick=" .. folder .. "/logo.png")
	ctx.ui.page.edit.path.text = "/typed.png"
	act("page-file-pick", folder .. "/logo.png")
	check("pick: an image that has gone says so, keeps the typed path and loses its tile", #writes == 0
		and ctx.ui.page.edit.issue == "Cannot load " .. folder .. "/logo.png." and ctx.ui.page.edit.path.text == "/typed.png" and #options() == 1)
	local commit = hooks.commit
	hooks.commit = function() return false end
	ctx.ui.page.edit.path.text = "/typed.png"
	act("page-file-pick", "/logos/new")
	check("pick: one that a full outbox refuses stays in the field", ctx.ui.page.edit.path.text == "/logos/new" and ctx.ui.page.edit.path_seen ~= "/logos/new")
	hooks.commit = commit
	act("page-file-pick", "/logos/new")
	check("pick: a tap saves the image, and it shows lit", #writes == 1 and writes[1].value.path == "/logos/new" and writes[1].value.kind == "file"
		and ctx.ui.page.edit.path.text == "/logos/new" and options()[1].p.attrs["aria-pressed"] == "true")
end

do
	local ctx = ctx_of("raven-kit")
	local roster, hooks = harness(ctx)
	table.clear(looks)
	tree(ctx)
	Page.act(roster, "page-logo", nil, hooks)
	looks[1].finding = nil
	check("search: nothing found says so", string.find(Fake.text(tree(ctx)), "No logo or icon images in this project", 1, true) ~= nil)
	looks[1].cut = true
	check("search: one that took too long says so", string.find(Fake.text(tree(ctx)), "The search for images took too long", 1, true) ~= nil)
end

do
	local ctx = ctx_of("raven-kit")
	local roster, hooks, _, writes = harness(ctx)
	Page.act(roster, "page-title", nil, hooks)
	local edit = ctx.ui.page.edit
	edit.title.text = string.rep("é", C.LIMIT.display_name + 1)
	Page.act(roster, "page-field-done", nil, hooks)
	local t = tree(ctx)
	check("title: an overlong name shows its error at the field, writes nothing and keeps the caret",
		Fake.by_key(t, "error") ~= nil and Fake.has_class(Fake.by_key(t, "field"), "is-error") and #writes == 0
		and ctx.ui.page.edit == edit and edit.field == "title")
	ctx.settings.display_names = {}
	for i = 1, C.LIMIT.marks do ctx.settings.display_names["other" .. i] = "Alias " .. i end
	edit.title.text = "One too many"
	Page.act(roster, "page-field-done", nil, hooks)
	check("title: the limit on names cannot evict a different project", #writes == 0 and ctx.ui.page.edit == edit)
	edit.title.text = ctx.ui.page.name
	hooks.commit = function() return false end
	Page.act(roster, "page-kind", "icon", hooks)
	check("write: a refused write marks nothing for Undo", next(edit.touched) == nil and not Fake.by_key(tree(ctx), "undo"))
end

-- Auto: the logo found in the project's folder shows, before its sphere's.
do
	local name = "raven-kit"
	local ctx = ctx_of(name)
	ctx.sphere_marks, ctx.sphere_logos, ctx.logos = { [name] = { sphere = "work", path = "/work.png" } }, { work = "work-blob" }, { [name] = "found-blob" }
	ctx.found_logos = { [name] = CWD .. "/docs/logo.svg" }
	local roster, hooks, _, writes = harness(ctx)
	local function act(action, value) Page.act(roster, action, value, hooks) end
	local function drawn(blob)
		return Fake.find(Fake.by_key(tree(ctx), "mark"), function(n) return n.k == "image" and n.p.blob == blob end) ~= nil
	end
	check("auto: the closed header shows the found logo", drawn("found-blob"))
	table.clear(finds)
	act("page-appearance")
	local menu = Fake.by_key(tree(ctx), "appearance")
	check("auto: the menu opens on Auto, says where the logo is and looks again once", ctx.ui.page.edit.tab == "auto" and drawn("found-blob")
		and string.find(Fake.text(menu), "docs/logo.svg", 1, true) ~= nil and #Fake.by_class(menu, "ar-pg-kind") == 5 and #Fake.by_class(menu, "ar-pg-colours") == 0
		and #finds == 1 and finds[1] == name)
	act("page-kind", "sphere")
	check("auto: Sphere takes the sphere's logo instead", #writes == 1 and writes[1].value.kind == "sphere" and drawn("work-blob") and #finds == 1)
	act("page-kind", "auto")
	ctx.found_logos, ctx.logos = {}, {}
	act("page-kind", "initial")
	check("auto: Sphere stays on offer while another mark is chosen", #Fake.by_class(Fake.by_key(tree(ctx), "appearance"), "ar-pg-kind") == 5)
	table.remove(writes)
	ctx.settings.mark_kinds[name] = "auto"
	ctx.found_logos, ctx.logos = { [name] = CWD .. "/docs/logo.svg" }, { [name] = "found-blob" }
	check("auto: Auto goes back to its own", #writes == 2 and writes[2].value.kind == "auto" and drawn("found-blob"))
	-- Nothing found and no sphere's logo: the initial and its colours.
	ctx.sphere_marks, ctx.sphere_logos, ctx.logos, ctx.found_logos = {}, {}, {}, {}
	local bare = Fake.by_key(tree(ctx), "appearance")
	act("page-colour", "3")
	check("auto: with no logo it shows the initial, whose colour can change", #Fake.by_class(bare, "ar-pg-tile") == 12
		and Fake.find(Fake.by_key(tree(ctx), "mark"), function(n) return n.k == "image" end) == nil
		and #writes == 3 and writes[3].value.color == 3 and writes[3].value.kind == nil)
end

-- A project without a mark of its own or a logo in its folder shows its sphere's logo.
do
	local name = "raven-kit"
	local ctx = ctx_of(name)
	ctx.sphere_marks, ctx.sphere_logos, ctx.logos = { [name] = { sphere = "work", path = "/work.png" } }, { work = "work-blob" }, { [name] = "work-blob" }
	local roster, hooks, _, writes = harness(ctx)
	local function act(action, value) Page.act(roster, action, value, hooks) end
	local function drawn(blob)
		return Fake.find(Fake.by_key(tree(ctx), "mark"), function(n) return n.k == "image" and n.p.blob == blob end) ~= nil
	end
	check("sphere logo: the closed header shows it", drawn("work-blob"))
	act("page-appearance")
	local menu = Fake.by_key(tree(ctx), "appearance")
	check("sphere logo: the menu opens on Auto, names the sphere and offers no second way to it", #Fake.by_class(menu, "ar-pg-kind") == 4
		and Fake.has_class(Fake.by_key(Fake.by_key(menu, "kinds"), "auto"), "is-on") and string.find(Fake.text(menu), "The logo of work", 1, true) ~= nil
		and drawn("work-blob"))
	act("page-kind", "auto")
	check("sphere logo: a tap on the kind it has writes nothing", #writes == 0)
	act("page-kind", "initial")
	check("sphere logo: Initial opts the project out", #writes == 1 and writes[1].value.kind == "initial" and not drawn("work-blob"))
	act("page-undo")
	check("sphere logo: Undo goes back to the sphere's logo", ctx.ui.page.edit.tab == "auto" and drawn("work-blob"))
	act("page-logo")
	ctx.ui.page.edit.path.text = "/logos/new"
	act("page-field-done")
	check("sphere logo: the project's own PNG wins", drawn("new-blob") and not drawn("work-blob"))
	act("page-kind", "sphere")
	check("sphere logo: Sphere brings it back and remembers the PNG", drawn("work-blob") and not drawn("new-blob")
		and ctx.settings.mark_kinds[name] == "sphere" and ctx.settings.logos[name] == "/logos/new")
	-- The sphere loses its logo: the initial stands in and the choice goes.
	ctx.sphere_marks, ctx.sphere_logos, ctx.logos = {}, {}, {}
	act("page-appearance")
	act("page-appearance")
	local bare = tree(ctx)
	local count = #writes
	act("page-kind", "sphere")
	act("page-kind", "initial")
	check("sphere logo: without one the menu shows Initial, and a tap on it writes nothing", ctx.ui.page.edit.tab == "initial"
		and #Fake.by_class(bare, "ar-pg-kind") == 4 and #writes == count
		and not Fake.find(Fake.by_key(bare, "mark"), function(n) return n.k == "image" end))
end

do
	local name = "raven-kit"
	local ctx = ctx_of(name, { display_names = { [name] = "Bird" }, mark_kinds = { [name] = "icon" }, mark_icons = { [name] = "book" },
		colors = { [name] = 1 }, logos = { [name] = "/logos/new" } })
	local roster, hooks, _, writes = harness(ctx)
	local function act(action, value) Page.act(roster, action, value, hooks) end
	act("page-appearance")
	-- A second roster changes four fields on this project while the first edits its colour.
	ctx.settings.display_names[name], ctx.settings.mark_icons[name], ctx.settings.logos[name] = "Sky", "globe", "/elsewhere"
	act("page-colour", "7")
	act("page-appearance")
	check("cross-window: a colour and a close write only the colour", #writes == 1 and writes[1].value.color == 7
		and not writes[1].value.label and not writes[1].value.kind and not writes[1].value.icon and not writes[1].value.path
		and ctx.settings.display_names[name] == "Sky" and ctx.settings.mark_icons[name] == "globe" and ctx.settings.logos[name] == "/elsewhere")
	act("page-appearance")
	act("page-colour", "3")
	act("page-undo")
	check("cross-window: Undo puts back only the fields this menu wrote", #writes == 3 and writes[3].value.color == 7
		and not writes[3].value.label and ctx.settings.display_names[name] == "Sky" and ctx.settings.mark_icons[name] == "globe")
end

-- A File mark switched to Icon here while another window chose another PNG:
-- Undo brings File back on that PNG, never on the path this menu opened on.
do
	local name = "raven-kit"
	local ctx = ctx_of(name, { mark_kinds = { [name] = "file" }, logos = { [name] = "/logos/old" } })
	local roster, hooks, _, writes = harness(ctx)
	local function act(action, value) Page.act(roster, action, value, hooks) end
	act("page-appearance")
	act("page-kind", "icon")
	check("cross-window: File to Icon writes the kind alone", #writes == 1 and writes[1].value.kind == "icon" and writes[1].value.path == nil)
	ctx.settings.logos[name] = "/logos/other"
	act("page-undo")
	local undone = writes[2] and writes[2].value
	check("cross-window: Undo of a kind brings File back and leaves the other window's PNG", undone ~= nil and undone.kind == "file"
		and undone.path == nil and undone.keep_path == true and ctx.settings.logos[name] == "/logos/other")
	-- The writer checks that a path is stored, and never replaces it.
	local maps = { logos = {} }
	check("keep_path: the writer refuses File when no path is stored", C.appearance(maps, { project = name, kind = "file", keep_path = true }) == nil)
	maps.logos[name] = "/logos/other"
	local change = C.appearance(maps, { project = name, kind = "file", keep_path = true })
	check("keep_path: the change carries no path", change ~= nil and change.path == nil and change.kind == "file")
end

-- The Mac picks a PNG over an Icon, the phone then picks another PNG, the Mac
-- taps Undo: the phone's PNG keeps its File mark, and the title row names both.
do
	local name = "raven-kit"
	local ctx = ctx_of(name, { mark_kinds = { [name] = "icon" }, mark_icons = { [name] = "book" }, logos = { other = "/logos/new" } })
	local roster, hooks, _, writes = harness(ctx)
	local function act(action, value) Page.act(roster, action, value, hooks) end
	act("page-appearance")
	act("page-kind", "file")
	act("page-file-pick", "/logos/new")
	check("cross-window: a PNG pick writes the path with kind File", #writes == 1 and writes[1].value.kind == "file")
	ctx.settings.logos[name] = "/logos/phone"
	act("page-undo")
	local held = Fake.by_key(tree(ctx), "held")
	check("cross-window: Undo of a PNG pick keeps the kind of another window's PNG and names the Mark as kept",
		#writes == 1 and ctx.settings.mark_kinds[name] == "file" and ctx.settings.logos[name] == "/logos/phone"
			and held ~= nil and string.find(Fake.text(held), "Image, Mark changed elsewhere; Undo kept them", 1, true) ~= nil)
end

-- The Mac taps a colour, the phone then sets another, the Mac taps Undo: the
-- phone's colour stays, the rest goes back, and the title row says why.
do
	local name = "raven-kit"
	local ctx = ctx_of(name, { colors = { [name] = 1 }, mark_kinds = { [name] = "icon" }, mark_icons = { [name] = "book" } })
	local roster, hooks, _, writes = harness(ctx)
	local function act(action, value) Page.act(roster, action, value, hooks) end
	act("page-appearance")
	act("page-colour", "4")
	act("page-icon", "flask")
	ctx.settings.colors[name] = 6
	act("page-undo")
	local undone = writes[3] and writes[3].value
	check("cross-window: Undo leaves a colour another window changed since and puts back the rest", undone ~= nil
		and undone.color == nil and undone.icon == "book" and ctx.settings.colors[name] == 6 and ctx.settings.mark_icons[name] == "book")
	local held = Fake.by_key(tree(ctx), "held")
	check("cross-window: where Undo was, the title row says the colour changed elsewhere", not Fake.by_key(tree(ctx), "undo")
		and held ~= nil and string.find(Fake.text(held), "Colour changed elsewhere", 1, true) ~= nil)
	act("page-colour", "2")
	ctx.settings.colors[name] = 3
	act("page-undo")
	check("cross-window: Undo writes nothing when every field changed elsewhere", #writes == 4 and ctx.settings.colors[name] == 3
		and Fake.by_key(tree(ctx), "held") ~= nil)
	act("page-colour", "5")
	check("cross-window: the next tap clears the note", not Fake.by_key(tree(ctx), "held"))
end

-- A typed name that does not save (a full outbox, or a refusal after the
-- menu closed) comes back when the menu opens again.
do
	local name = "raven-kit"
	local ctx = ctx_of(name, { display_names = { [name] = "Bird" } })
	local roster, hooks, _, writes = harness(ctx)
	local function act(action, value) Page.act(roster, action, value, hooks) end
	local commit = hooks.commit
	hooks.commit = function() return false end
	act("page-title")
	ctx.ui.page.edit.title.text = "Typed"
	act("page-appearance")
	check("full outbox: closing the menu writes nothing", ctx.ui.page.edit == nil and #writes == 0)
	act("page-appearance")
	check("full outbox: the menu opens again on the typed name, unsaved", ctx.ui.page.edit.title.text == "Typed"
		and Fake.by_key(tree(ctx), "undo") ~= nil)
	hooks.commit = commit
	act("page-appearance")
	check("full outbox: the next close sends it", #writes == 1 and writes[1].value.label == "Typed" and ctx.ui.page.edit == nil)
	require("../lib/page_appearance").refused(ctx.ui.page, { project = name, label = "Typed" }, hooks)
	ctx.settings.display_names[name] = "Bird"
	act("page-appearance")
	check("refused after the close: the menu opens again on the typed name", ctx.ui.page.edit.title.text == "Typed")
	act("page-appearance")
	check("refused after the close: the next close sends it again", #writes == 2 and writes[2].value.label == "Typed")
end

-- Reload after the page and a move request probes, before the host poll.
-- The old VM's timer and the window's message may both disappear.
do
	local Messages = require("../lib/move_messages")
	local MoveKeys = require("../lib/move_keys")
	local api = table.clone(Page.api)
	local receive, timer, seen, ack
	local owner = true
	local function install(busy)
		api.on = function(_, fn) receive = fn end
		api.timer = function(_, fn) timer = fn end
		local host = { loaded = true, pane_store_loaded = true, busy = busy, probes = {}, removals = {},
			take = function() seen = api.kv.get("probe_requests") end,
			pump = function() store.probe_requests = nil end }
		Messages.install(api, { owns = function() return owner end }, host, Page)
	end
	local cx = { hosts = { send = function(_, _, data) ack = receive({ data = data }) end } }
	reset()
	install(true)
	Page.ask({ CWD })
	MoveKeys.request_probes(api, { to = "/moved" })
	timer(cx)
	check("a busy host leaves both requests in kv until it can start a probe",
		ack.via_kv and store.probe_requests[CWD] ~= nil and store.probe_requests["/moved"] ~= nil)
	install(false)
	Messages.probes(cx)
	check("a fresh host finds both probes after losing the page timer", ack.ok and seen[CWD] ~= nil and seen["/moved"] ~= nil)
	owner = false
	MoveKeys.request_probes(api, { to = "/new-owner" })
	timer(cx)
	check("a secondary leaves the probe for the lease holder", ack.via_kv and store.probe_requests["/new-owner"] ~= nil)
	check("a secondary leaves unrelated messages for other hooks", receive({ data = { kind = "other" } }) == nil)
	Page.wake_probes = nil
end

-- A failed read of the probe requests adds none: the ones waiting stay.
do
	local waiting = { ["/waiting"] = 1 }
	reset()
	store = { probe_requests = waiting }
	local get = Page.api.kv.get
	Page.api.kv.get = function(key: string): any
		if key == "probe_requests" then error("Too many open files") end
		return get(key)
	end
	local before = #warned
	Page.ask({ CWD })
	Page.api.kv.get = get
	check("a failed read keeps the probes that wait, and is logged", store.probe_requests == waiting and waiting[CWD] == nil and #warned == before + 1)
end

-- A layer's row opens the page of its folder's project, at the section
-- that layer sums up (`page-at`, lib/health_layers.luau).
do
	reset()
	local ctx = ctx_of(nil)
	local roster, hooks, log = harness(ctx)
	Page.act(roster, "page-at", "start:" .. CWD, hooks)
	check("page-at: Context's row opens its project's page scrolled to the start",
		roster.ui.page ~= nil and roster.ui.page.name == "raven-kit" and log[#log] == "reveal main.app.body.pg.scroll.cols.main.start", tostring(log[#log]))
	Page.act(roster, "page-close", nil, hooks)
	local seen = #log
	Page.act(roster, "page-at", "top:" .. CWD, hooks)
	check("page-at: a table row's menu opens the page at its top", roster.ui.page ~= nil and #log == seen)
	Page.act(roster, "page-close", nil, hooks)
	Page.act(roster, "page-at", "checks:/no/such/folder", hooks)
	Page.act(roster, "page-at", "secrets:" .. CWD, hooks)
	check("page-at: a folder with no card or an unknown section opens nothing", roster.ui.page == nil and #log == seen)
end

do
	reset()
	local ctx = ctx_of(nil, { pins = { other = true } })
	local roster, hooks, log = harness(ctx)
	check("open: another act is not the page's", not Page.act(roster, "view-agents", nil, hooks))
	check("open: page-open opens the page", Page.act(roster, "page-open", "raven-kit", hooks) and roster.ui.page ~= nil and roster.ui.page.name == "raven-kit")
	check("open: with no probe it asks the host for one of the primary folder", store.probe_requests ~= nil and store.probe_requests[CWD] ~= nil and roster.ui.page.asked ~= nil)
	check("open: its own writes carry a stamp for the lost-update guard", store["probe_requests~w"] ~= nil)
	reset()
	store = { probes_v1 = { schema = 1, projects = { [CWD] = probe(CWD, { at = os.time() - 60 }) } } }
	Page.act(roster, "page-close", nil, hooks)
	Page.act(roster, "page-open", "raven-kit", hooks)
	check("open: a fresh probe is read and not asked for again", roster.probes ~= nil and roster.probes[CWD] ~= nil and store.probe_requests == nil)
	Page.act(roster, "page-close", nil, hooks)
	reset()
	store = { probes_v1 = { schema = 1, projects = { [CWD] = probe(CWD, { at = os.time() - Page.STALE_S - 10 }) } } }
	Page.act(roster, "page-open", "raven-kit", hooks)
	check("open: a probe over a day old is asked for again", store.probe_requests ~= nil and store.probe_requests[CWD] ~= nil)
	Page.act(roster, "page-close", nil, hooks)
	reset()
	store = { probes_v1 = { schema = 1, projects = { [CWD] = { at = os.time() - 60, ok = false, error = "x" } } } }
	Page.act(roster, "page-open", "raven-kit", hooks)
	check("open: a failed probe under RETRY_S old is not asked for again", store.probe_requests == nil)
	Page.act(roster, "page-close", nil, hooks)
	reset()
	store = { probes_v1 = { schema = 1, projects = { [CWD] = { at = os.time() - Page.RETRY_S - 10, ok = false, error = "x" } } }, probe_requests = { ["/other"] = 5 } }
	Page.act(roster, "page-open", "raven-kit", hooks)
	check("open: a failed probe over RETRY_S old is asked for again, keeping other folders' requests",
		store.probe_requests[CWD] ~= nil and store.probe_requests["/other"] == 5)
	-- While the page stays open: once its folder was drawn, the poll asks
	-- again when the read is due and the last ask is over WAIT_S old.
	roster.ui.page.cwd = CWD
	store.probe_requests = nil
	Page.poll(roster)
	check("poll: no second ask while the first one waits", store.probe_requests == nil)
	roster.ui.page.asked = os.time() - Page.WAIT_S - 1
	local redraw = Page.poll(roster)
	check("poll: a due folder is asked for again once the wait ran out, and the page draws again",
		store.probe_requests ~= nil and store.probe_requests[CWD] ~= nil and redraw)
	store.probe_requests = nil
	roster.ui.page.asked = os.time() - Page.WAIT_S - 1
	store.probes_v1 = { schema = 1, projects = { [CWD] = { at = os.time() - 5, ok = false, error = "x" } } }
	Page.poll(roster)
	check("poll: a fresh failure is not asked for again", store.probe_requests == nil)
	store.probes_v1 = { schema = 1, projects = { [CWD] = { at = os.time() - Page.RETRY_S - 10, ok = false, error = "x" } } }
	roster.ui.page.asked = os.time() - Page.WAIT_S - 1
	-- Make primary while a check of the old folder is on its way: the new
	-- folder is checked at the next poll, and only its own ask shows as a wait.
	store.probe_requests, store.probes_v1 = nil, nil
	Page.request(roster, CWD)
	store.probe_requests = nil
	roster.ui.page.cwd = "/work/raven-kit-wt"
	Page.poll(roster)
	check("poll: another folder of the page is asked for at once",
		store.probe_requests ~= nil and store.probe_requests["/work/raven-kit-wt"] ~= nil)
	roster.ui.page.cwd = CWD
	store.probes_v1 = { schema = 1, projects = { [CWD] = probe(CWD, {}) } }
	roster.ui.page.asked, store.probe_requests = os.time() - Page.WAIT_S - 1, nil
	local hidden: any = ctx_of("raven-kit")
	hidden.ui.page = roster.ui.page
	hidden.focus_view = { spheres = {} }
	hidden.list = { agents = {} }
	check("poll: Focus hides the page's project", Page.render(hidden) == nil)
	Page.poll(roster)
	check("poll: a page that no longer draws its project asks nothing", roster.ui.page.cwd == nil and store.probe_requests == nil)

	Page.act(roster, "page-pin", "raven-kit", hooks)
	check("pin: a tap pins, keeping the other pins", log[#log] == "commit pins other=true,raven-kit=true", log[#log])
	local pinned_ctx = ctx_of("raven-kit", { pins = { ["raven-kit"] = true } })
	local pinned_roster, pinned_hooks, pinned_log = harness(pinned_ctx)
	Page.act(pinned_roster, "page-pin", "other", pinned_hooks)
	check("pin: a late tap from another project's page changes nothing", #pinned_log == 0)
	Page.act(pinned_roster, "page-pin", "raven-kit", pinned_hooks)
	check("pin: a second tap unpins", pinned_log[#pinned_log] == "commit pins ", tostring(pinned_log[#pinned_log]))
	local before = #log
	Page.act(roster, "page-primary", "/work/elsewhere", hooks)
	check("primary: a folder the project does not know saves nothing", #log == before)
	local two = ctx_of(nil)
	two.list = sample.list
	local project = Page.project(two, "raven-kit") :: Model.Project
	project.agents[1].home = "/work/raven-kit-2"
	local roster2, hooks2, log2 = harness(two)
	roster2.ui.page = { name = "raven-kit" }
	Page.act(roster2, "page-primary", "/work/raven-kit-2", hooks2)
	check("primary: one of its folders is saved", log2[#log2] == "commit primary raven-kit=/work/raven-kit-2", tostring(log2[#log2]))
	project.agents[1].home = nil

	Page.act(roster, "page-pass", nil, hooks)
	check("passing: the button flips it", roster.ui.page.passing == true)
	Page.act(roster, "page-close", nil, hooks)
	check("close: the page is gone", roster.ui.page == nil)
end

-- The fixes --------------------------------------------------------------------------------------------------

do
	reset()
	local ctx = ctx_of("raven-kit")
	local value = probe(CWD)
	local roster, hooks, log = harness(ctx, { [CWD] = value })
	ctx.probes = { [CWD] = value }
	local Checks = require("../lib/checks")
	local found: { [string]: string } = {}
	for i, check_ in Checks.of(value, CWD) do
		for j, fix in check_.fixes do
			if found[fix.kind] == nil then found[fix.kind] = i .. "." .. j end
		end
	end
	check("fixes: the fixture's probe has an agent fix and a worktree removal", found.agent ~= nil and found["remove-worktree"] ~= nil, table.concat({ tostring(found.agent), tostring(found["remove-worktree"]) }, " "))
	-- A removal's act carries the path its button shows.
	local remove_act = (found["remove-worktree"] :: string) .. ":/Users/me/.omp/wt/t012345678"
	Page.act(roster, "page-fix", found.agent, hooks)
	check("fix agent: the new-agent form opens in the folder with the brief", log[#log] == "new " .. CWD .. " true", log[#log])
	Page.act(roster, "page-fix", remove_act, hooks)
	check("fix remove: the first tap asks again, bound to the folder and the leftover's path, and writes nothing", roster.ui.page.confirm ~= nil and roster.ui.page.confirm.cwd == CWD and roster.ui.page.confirm.path == "/Users/me/.omp/wt/t012345678" and store.probe_actions == nil)
	check("fix remove: the button then names the leftover", string.find(Fake.text(tree(ctx)), "Remove t012345678? tap again", 1, true) ~= nil)
	Page.act(roster, "page-fix", remove_act, hooks)
	local action = if store.probe_actions ~= nil then store.probe_actions[1] else nil
	check("fix remove: the second tap appends the action for the host", action ~= nil and action.cwd == CWD and action.op == "remove-worktree" and string.find(action.path, "/wt/", 1, true) ~= nil and type(action.at) == "number" and roster.ui.page.confirm == nil)
	Page.act(roster, "page-fix", remove_act, hooks)
	Page.act(roster, "page-pass", nil, hooks)
	check("fix remove: another act between the taps drops the ask", roster.ui.page.confirm == nil)
	-- Two leftovers, then a new probe that has only the second: it moves into
	-- the place the first held. A tap there must not remove it unasked.
	local WT = "/Users/me/.omp/wt/"
	local both = probe(CWD, { orphans = { { path = WT .. "t1111111111", reason = "leftover" }, { path = WT .. "t2222222222", reason = "leftover" } } })
	local only_second = probe(CWD, { orphans = { { path = WT .. "t2222222222", reason = "leftover" } } })
	local function remove_id(p: any, path: string): string?
		for i, check_ in Checks.of(p, CWD) do
			for j, fix in check_.fixes do
				if fix.kind == "remove-worktree" and fix.path == path then return i .. "." .. j end
			end
		end
		return nil
	end
	reset()
	roster.probes, ctx.probes = { [CWD] = both }, { [CWD] = both }
	local place = remove_id(both, WT .. "t1111111111") :: string
	check("two leftovers: the second tap's place is the one the second leftover takes after the first goes", remove_id(only_second, WT .. "t2222222222") == place)
	Page.act(roster, "page-fix", place .. ":" .. WT .. "t1111111111", hooks)
	local asked = Fake.text(tree(ctx))
	check("two leftovers: only the leftover asked about says tap again", string.find(asked, "Remove t1111111111? tap again", 1, true) ~= nil and string.find(asked, "t2222222222? tap again", 1, true) == nil, asked)
	roster.probes, ctx.probes = { [CWD] = only_second }, { [CWD] = only_second }
	check("a new probe without the first leftover: the second is not shown as asked about", string.find(Fake.text(tree(ctx)), "tap again", 1, true) == nil)
	Page.act(roster, "page-fix", place .. ":" .. WT .. "t2222222222", hooks)
	check("a tap at the same place asks about the leftover now there and removes nothing", store.probe_actions == nil and roster.ui.page.confirm ~= nil and roster.ui.page.confirm.path == WT .. "t2222222222")
	check("the button names the leftover now asked about", string.find(Fake.text(tree(ctx)), "Remove t2222222222? tap again", 1, true) ~= nil)
	Page.act(roster, "page-fix", place .. ":" .. WT .. "t2222222222", hooks)
	check("the second tap on that leftover removes it, by its own path", store.probe_actions ~= nil and #store.probe_actions == 1 and store.probe_actions[1].path == WT .. "t2222222222" and store.probe_actions[1].cwd == CWD and roster.ui.page.confirm == nil)
	-- The ask drops once a probe no longer offers the leftover, so a later
	-- probe that lists the same path again is asked about anew: one tap on it
	-- removes nothing.
	local function polled(p: any, at: number)
		local changed: any = table.clone(p)
		changed.at = at
		store = { probes_v1 = { schema = 1, projects = { [CWD] = changed } } }
		local drew = Page.poll(roster)
		ctx.probes = roster.probes
		return drew
	end
	roster.probes_sig = nil
	polled(both, NOW + 1)
	Page.act(roster, "page-fix", place .. ":" .. WT .. "t1111111111", hooks)
	check("poll: the first leftover is asked about", roster.ui.page.confirm ~= nil and roster.ui.page.confirm.path == WT .. "t1111111111")
	polled(both, NOW + 2)
	check("poll: a new probe that still offers it keeps the ask", roster.ui.page.confirm ~= nil and roster.ui.page.confirm.path == WT .. "t1111111111")
	check("poll: a probe without that leftover drops the ask, and the page draws again", polled(only_second, NOW + 3) == true and roster.ui.page.confirm == nil)
	polled(both, NOW + 4)
	check("poll: the same path listed again is not asked about", roster.ui.page.confirm == nil and string.find(Fake.text(tree(ctx)), "tap again", 1, true) == nil)
	Page.act(roster, "page-fix", place .. ":" .. WT .. "t1111111111", hooks)
	check("poll: one tap on it asks again and removes nothing", store.probe_actions == nil and roster.ui.page.confirm ~= nil and roster.ui.page.confirm.path == WT .. "t1111111111")
	-- An ovnfs checkout: the ask shows what the removal deletes, and the
	-- action carries the checkout the page showed.
	local MOUNT = "/Users/me/checkouts/kit-trash"
	local hand = probe(CWD, { orphans = { { path = MOUNT, kind = "ovnfs-checkout", parentRepo = CWD, reason = "No pane runs the omp session that opened it, and its folder lacks some of its work",
		checkout = { name = "kit-trash", id = "IDk", touched = "2026-12-18T15:06:35Z", files = { "lib/kit_state.luau" }, more = 2 } } } })
	reset()
	roster.ui.page.confirm = nil
	roster.probes, ctx.probes = { [CWD] = hand }, { [CWD] = hand }
	local spot = remove_id(hand, MOUNT) :: string
	local before = Fake.text(tree(ctx))
	check("ovnfs checkout: before the ask, the row says why it is a leftover", string.find(before, "No pane runs", 1, true) ~= nil and string.find(before, "Removing it deletes", 1, true) == nil)
	Page.act(roster, "page-fix", spot .. ":" .. MOUNT, hooks)
	local armed = Fake.text(tree(ctx))
	check("ovnfs checkout: the ask lists what the removal deletes and writes nothing",
		store.probe_actions == nil and string.find(armed, "Remove kit-trash? tap again", 1, true) ~= nil
			and string.find(armed, "Removing it deletes its changes to lib/kit_state.luau and 2 more files", 1, true) ~= nil, armed)
	-- A new look at the checkout (it changed) between the taps asks again.
	local changed = probe(CWD, { orphans = { { path = MOUNT, kind = "ovnfs-checkout", parentRepo = CWD, reason = "leftover",
		checkout = { name = "kit-trash", id = "IDk", touched = "2026-12-18T16:00:00Z", files = { "lib/kit_state.luau", "lib/new.luau" }, more = 2 } } } })
	roster.probes, ctx.probes = { [CWD] = changed }, { [CWD] = changed }
	check("ovnfs checkout: after a new look the ask is not shown as made", string.find(Fake.text(tree(ctx)), "tap again", 1, true) == nil)
	Page.act(roster, "page-fix", spot .. ":" .. MOUNT, hooks)
	check("ovnfs checkout: a tap on the changed checkout asks again and sends nothing", store.probe_actions == nil and roster.ui.page.confirm ~= nil and roster.ui.page.confirm.stamp == "IDk@2026-12-18T16:00:00Z"
		and string.find(Fake.text(tree(ctx)), "lib/new.luau", 1, true) ~= nil)
	Page.act(roster, "page-fix", spot .. ":" .. MOUNT, hooks)
	local sent = if store.probe_actions ~= nil then store.probe_actions[1] else nil
	check("ovnfs checkout: the second tap sends the path and the stamp of the look it confirmed", sent ~= nil and sent.path == MOUNT and sent.stamp == "IDk@2026-12-18T16:00:00Z")
	roster.ui.page.confirm = nil
	-- A worktree with files that Git ignores: the ask names them, and a new
	-- list between the taps asks again.
	local function with_ignored(names: { string }, digest: string): any
		return probe(CWD, { orphans = { { path = WT .. "t1111111111", reason = "leftover", ignored = { files = names, more = 0, digest = digest } } } })
	end
	local env = with_ignored({ ".env" }, "aa")
	reset()
	roster.probes, ctx.probes = { [CWD] = env }, { [CWD] = env }
	local tree_act = (remove_id(env, WT .. "t1111111111") :: string) .. ":" .. WT .. "t1111111111"
	check("ignored files: not named before the ask", string.find(Fake.text(tree(ctx)), ".env", 1, true) == nil)
	Page.act(roster, "page-fix", tree_act, hooks)
	check("ignored files: the first tap names them and removes nothing", store.probe_actions == nil and string.find(Fake.text(tree(ctx)), "Removing it also deletes files that Git ignores: .env", 1, true) ~= nil)
	roster.probes_sig = nil
	polled(env, NOW + 1)
	local more = with_ignored({ ".env", "key.pem" }, "bb")
	check("ignored files: a new list drops the ask and draws again", polled(more, NOW + 1) == true and roster.ui.page.confirm == nil)
	Page.act(roster, "page-fix", tree_act, hooks)
	Page.act(roster, "page-fix", tree_act, hooks)
	check("ignored files: the second tap sends the list it confirmed", store.probe_actions ~= nil and store.probe_actions[1].stamp == "ignored:bb")
	roster.ui.page.confirm = nil
	-- The second leftover is armed; a probe then removes the first within the
	-- same second, with the same time and note, so the page may not have drawn
	-- again. The first leftover's old button still sends its place in the list,
	-- which now holds the armed second leftover: that tap must queue nothing.
	reset()
	roster.probes, ctx.probes = { [CWD] = both }, { [CWD] = both }
	local place2 = remove_id(both, WT .. "t2222222222") :: string
	check("two leftovers: the buttons carry the path they show", place2 ~= place)
	Page.act(roster, "page-fix", place2 .. ":" .. WT .. "t2222222222", hooks)
	check("the second leftover is asked about", roster.ui.page.confirm ~= nil and roster.ui.page.confirm.path == WT .. "t2222222222")
	roster.probes, ctx.probes = { [CWD] = only_second }, { [CWD] = only_second }
	Page.act(roster, "page-fix", place .. ":" .. WT .. "t1111111111", hooks)
	check("the old first button's tap queues nothing, though its place now holds the armed leftover", store.probe_actions == nil)
	Page.act(roster, "page-fix", place, hooks)
	check("an act without a path queues nothing for a removal", store.probe_actions == nil)
	Page.act(roster, "page-fix", place .. ":" .. WT .. "t2222222222", hooks)
	check("the button now at that place removes the armed leftover by its own path", store.probe_actions ~= nil and #store.probe_actions == 1 and store.probe_actions[1].path == WT .. "t2222222222")
	-- A probe that changes only the leftovers (same time, note and result)
	-- draws the page again.
	reset()
	store = { probes_v1 = { schema = 1, projects = { [CWD] = both } } }
	roster.probes_sig = nil
	Page.poll(roster)
	local fewer: any = table.clone(both)
	fewer.orphans = only_second.orphans
	reset()
	store = { probes_v1 = { schema = 1, projects = { [CWD] = fewer } } }
	check("poll: a probe with other leftovers and the same time draws again", Page.poll(roster) == true)
	roster.ui.page.confirm = nil
	roster.probes, ctx.probes = { [CWD] = value }, { [CWD] = value }
	local opened: string? = nil
	for i, check_ in Checks.of(value, CWD) do
		for j, fix in check_.fixes do
			if fix.kind == "open-file" and opened == nil then opened = i .. "." .. j end
		end
	end
	check("fix open-file: the fixture's probe has an open-file fix", opened ~= nil)
	Page.act(roster, "page-fix", opened or "0.0", hooks)
	check("fix open-file: it asks the window to open the path", string.sub(log[#log], 1, 17) == "action open-file ", log[#log])
	local logged, actions, confirm = #log, store.probe_actions, roster.ui.page.confirm
	Page.act(roster, "page-fix", "99.9", hooks)
	check("fix: an unknown one does nothing", #log == logged and store.probe_actions == actions and roster.ui.page.confirm == confirm)
end

-- Keys -------------------------------------------------------------------------------------------------------------

do
	local function state(page: boolean, edit: boolean): any
		local ctx = ctx_of(if page then "raven-kit" else nil)
		if edit and ctx.ui.page ~= nil then ctx.ui.page.edit = { field = "path", path = { text = "", cursor = 0 }, kind = "file" } end
		return Route.state(ctx)
	end
	local function act_of(page: boolean, edit: boolean, key: any): string?
		local command = Route.key(state(page, edit), key)
		return if command ~= nil then command.act else nil
	end
	check("keys: esc closes the page", act_of(true, false, { name = "escape" }) == "page-close")
	check("keys: n starts an agent in its folder", act_of(true, false, { name = "n", text = "n" }) == "page-new")
	check("keys: ? and , still open their sheets", act_of(true, false, { name = "/", text = "?", shift = true }) == "sheet-keys" and act_of(true, false, { name = ",", text = "," }) == "sheet-settings")
	check("keys: the views' keys are not the page's", act_of(true, false, { name = "2", text = "2" }) == "none" and act_of(true, false, { name = "j", text = "j" }) == "none")
	check("keys: a chord goes back to Tern", act_of(true, false, { name = "p", ctrl = true }) == nil)
	check("keys: while the logo path is edited typing goes to the field", act_of(true, true, { name = "a", text = "a" }) == "page-key")
	check("keys: ⏎ saves the field and esc closes the menu", act_of(true, true, { name = "enter" }) == "page-field-done" and act_of(true, true, { name = "escape" }) == "page-edit-close")
	check("keys: e edits the title", act_of(true, false, { name = "e", text = "e" }) == "page-title")
	check("keys: with no page the view's keys stand", act_of(false, false, { name = "2", text = "2" }) == "view-projects")
	local rows = Route.rows(state(true, false))
	local acts: { string } = {}
	for _, row in rows do table.insert(acts, row.act or row.label) end
	check("dock: the page offers back and edit", table.concat(acts, ",") == "page-close,page-title", table.concat(acts, ","))
	local editing = Route.rows(state(true, true))
	local edit_acts: { string } = {}
	for _, row in editing do table.insert(edit_acts, row.act or row.label) end
	check("dock: the field shows save and close", table.concat(edit_acts, ",") == "page-field-done,page-edit-close", table.concat(edit_acts, ","))
	local hasPage = false
	for _, row in Keys do
		if row.scope == "page" then hasPage = true end
	end
	check("keys: the page's rows are in the one table", hasPage)
	check("keys: the settings sheet's pages are Alerts, Replies, Display and Projects (no Logos page)", (function()
		local labels = {}
		for _, row in Keys do
			local n = tonumber(string.match(row.act or "", "^settings%-page%-(%d)$"))
			if n ~= nil then labels[n] = row.label end
		end
		return table.concat(labels, ",") == "Alerts,Replies,Display,Projects"
	end)())
end

Model.colors = {}

T.done()
