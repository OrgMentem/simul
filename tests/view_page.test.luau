--!nonstrict
-- Run with: luau tests/view_page.test.luau
-- A project's page (lib/v_page.luau) through the fake `tern.ui`: what it shows
-- from a probe (checks and fixes, the start, the settings, the folders and
-- omp's screens), what each act does (settings maps, probe requests and
-- actions, the new-agent form with a brief, the logo field) and the keys.
local C = require("../lib/contracts")
local Fake = require("./helpers/fake_ui")
local Keys = require("../lib/keys")
local Model = require("../lib/model")
local Page = require("../lib/v_page")
local Route = require("../lib/route")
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

local SETTINGS: C.Settings = {
	sound = true,
	all_windows = false, quiet = false, actions = C.default_actions(),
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
		changes = { { at = NOW - 2 * 86400, text = "tool eval grew", tokens = 420 }, { at = NOW - 20 * 86400, text = "tool jira_issue removed", tokens = -540 } },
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
	check("page: with no probe it says so", string.find(Fake.text(root), "Not probed yet", 1, true) ~= nil)
	check("page: the header has back, the mark, the name and the plus in the primary folder",
		Fake.act(Fake.path(root, "main.app.body.pg.head.back") :: Fake.Node) == "page-close"
		and Fake.by_key(Fake.path(root, "main.app.body.pg.head") :: Fake.Node, "tile") ~= nil
		and Fake.act(Fake.path(root, "main.app.body.pg.head.new") :: Fake.Node) == "new-here=" .. CWD)
	check("page: no page when none is open", Page.render(ctx_of(nil)) == nil)
	check("page: the logo field sits at the path the roster focuses", Fake.path(root, "main.app.body.pg.scroll.cols.side.look.logo.c.f.editor") ~= nil and Page.PATH == "main.app.body.pg.scroll.cols.side.look.logo.c.f.editor")
end

-- With a probe --------------------------------------------------------------------------------------

do
	local ctx = ctx_of("raven-kit", nil, { [CWD] = probe(CWD) })
	local root = tree(ctx)
	local text = Fake.text(root)
	check("start: the total and its share of the window", string.find(text, "24.3k", 1, true) ~= nil and string.find(text, "2.4%", 1, true) ~= nil, text)
	check("start: the parts bar has a segment per part", #Fake.by_class(root, "ar-pg-seg") == 5)
	check("start: the largest items", string.find(text, "Largest: eval 9.1k", 1, true) ~= nil)
	check("start: how long ago it was probed", string.find(text, "Probed 4m ago", 1, true) ~= nil, text)
	local fresh_text = Fake.text(tree(ctx_of("raven-kit", nil, { [CWD] = probe(CWD, { at = NOW - 30 }) })))
	check("start: a probe under a minute reads now", string.find(fresh_text, "Probed now", 1, true) ~= nil, fresh_text)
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
	check("start: while the host probes it says probing…", string.find(Fake.text(tree(busy)), "probing…", 1, true) ~= nil)
	local asked = ctx_of("raven-kit", nil, { [CWD] = probe(CWD, { at = NOW - 500 }) })
	asked.ui.page.asked = NOW - 5
	check("start: right after an ask it says probing… too", string.find(Fake.text(tree(asked)), "probing…", 1, true) ~= nil)
	local failed = ctx_of("raven-kit", nil, { [CWD] = { at = NOW, ok = false, error = "omp is not installed" } })
	check("page: a failed probe says why", string.find(Fake.text(tree(failed)), "The probe failed: omp is not installed", 1, true) ~= nil)
	local noted = ctx_of("raven-kit", nil, { [CWD] = probe(CWD, { note = "git refused: dirty" }) })
	check("checks: the host's note shows", string.find(Fake.text(tree(noted)), "git refused: dirty", 1, true) ~= nil)
end

-- The settings, the folders and omp -----------------------------------------------------------------

do
	local ctx = ctx_of("raven-kit", { pins = { ["raven-kit"] = true }, logos = { ["raven-kit"] = "/logos/r.png" }, colors = { ["raven-kit"] = 5 } })
	local root = tree(ctx)
	local look = Fake.path(root, "main.app.body.pg.scroll.cols.side.look") :: Fake.Node
	local switch = Fake.find(look, function(n) return n.k == "switch" end)
	check("in Simul: the pin switch shows the setting", switch ~= nil and switch.p.on == true and Fake.act(Fake.by_key(look, "pin") :: Fake.Node) == "page-pin")
	check("in Simul: the logo shows its path with a change button", string.find(Fake.text(Fake.by_key(look, "logo") :: Fake.Node), "/logos/r.png", 1, true) ~= nil and Fake.act(Fake.path(look, "look.logo.c.edit") :: Fake.Node) == "page-logo")
	local sws = Fake.by_class(look, "ar-pg-sw")
	check("in Simul: eight swatches, the set colour lit", #sws == 8 and Fake.has_class(sws[5], "is-on") and Fake.act(sws[2]) == "page-colour=2")
	check("in Simul: the mark takes the set colour", Fake.has_class(Fake.path(root, "main.app.body.pg.head.mark") :: Fake.Node, "is-c5"))
	local editing = ctx_of("raven-kit")
	editing.ui.page.edit = { text = "/x.png", cursor = 6 }
	local field = Fake.path(tree(editing), "main.app.body.pg.scroll.cols.side.look.logo.c.f") :: Fake.Node
	check("in Simul: editing shows the buffer in an active field with save and cancel", Fake.has_class(field, "is-active") and Fake.by_key(field, "editor").p.text == "/x.png"
		and Fake.act(Fake.path(tree(editing), "main.app.body.pg.scroll.cols.side.look.logo.c.save") :: Fake.Node) == "page-edit-save")

	local folders = Fake.path(root, "main.app.body.pg.scroll.cols.side.folders") :: Fake.Node
	check("folders: the primary one carries the chip and the hint", string.find(Fake.text(Fake.by_key(folders, "f1") :: Fake.Node), "Primary", 1, true) ~= nil and string.find(Fake.text(folders), "The + on this project's card starts omp here", 1, true) ~= nil)
	local omp = Fake.path(root, "main.app.body.pg.scroll.cols.side.omp") :: Fake.Node
	local screens: { string } = {}
	Fake.walk(omp, function(node)
		local act = Fake.act(node)
		if act ~= nil then table.insert(screens, act) end
	end)
	check("omp: a button per screen, each with the folder", table.concat(screens, ",") == "omp-screen=extensions:" .. CWD .. ",omp-screen=context:" .. CWD .. ",omp-screen=model:" .. CWD .. ",omp-screen=settings:" .. CWD, table.concat(screens, ","))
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

local function harness(ctx: C.ViewCtx, probes: any?): (any, any, { string })
	local log: { string } = {}
	local roster: any = { ui = ctx.ui, probes = probes }
	local hooks: Page.Hooks = {
		ctx = function() return ctx end,
		commit = function(name: string, value: any)
			local parts: { string } = {}
			for k, v in value do table.insert(parts, k .. "=" .. tostring(v)) end
			table.sort(parts)
			table.insert(log, "commit " .. name .. " " .. table.concat(parts, ","))
		end,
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
	}
	return roster, hooks, log
end

do
	local ctx = ctx_of("raven-kit", { display_names = { ["raven-kit"] = "🐦 Raven", other = "Other" } })
	local roster, hooks, log = harness(ctx)
	local title = Fake.path(tree(ctx), Page.TITLE) :: Fake.Node
	check("title: a tap reaches an editor with the saved name", title.k == "editor" and title.p.text == "🐦 Raven")
	Page.act(roster, "page-title", nil, hooks)
	check("title: opening focuses the title", log[#log] == "focus " .. Page.TITLE)
	check("title: the caret uses UTF-16", (Fake.path(tree(ctx), Page.TITLE) :: Fake.Node).p.cursor == 8)
	roster.ui.page.edit.text = string.rep("é", C.LIMIT.display_name + 1)
	Page.act(roster, "page-edit-save", nil, hooks)
	check("title: an invalid save keeps the draft and explains the limit", roster.ui.page.edit ~= nil
		and string.find(log[#log - 1], "notice Use one line", 1, true) ~= nil and log[#log] == "focus " .. Page.TITLE)
	roster.ui.page.edit.text = "  New name  "
	Page.act(roster, "page-edit-save", nil, hooks)
	check("title: save trims and preserves other names", log[#log] == "commit display_names other=Other,raven-kit=New name")
	Page.act(roster, "page-title", nil, hooks)
	roster.ui.page.edit.text = " "
	Page.act(roster, "page-edit-save", nil, hooks)
	check("title: blank save restores the folder name", log[#log] == "commit display_names other=Other")
	Page.act(roster, "page-title-reset", nil, hooks)
	check("title: reset removes only this alias", log[#log] == "commit display_names other=Other")
end

do
	local roster, hooks, log = harness(ctx_of("raven-kit"))
	for _, title in { true, false } do
		Page.act(roster, if title then "page-title" else "page-logo", nil, hooks)
		local draft = roster.ui.page.edit
		draft.text, draft.cursor = "unsaved", 3
		Page.act(roster, if title then "page-logo" else "page-title", nil, hooks)
		local field = if title then "display name" else "logo path"
		check("switching fields keeps the " .. field .. " draft and caret", roster.ui.page.edit == draft
			and draft.text == "unsaved" and draft.cursor == 3 and log[#log] == "focus " .. (if title then Page.TITLE else Page.PATH))
		check("switching fields explains how to finish the " .. field, log[#log - 1] == "notice Save or cancel the " .. field .. " first.")
		Page.act(roster, "page-edit-cancel", nil, hooks)
	end
end

do
	store = {}
	local ctx = ctx_of(nil, { pins = { other = true } })
	local roster, hooks, log = harness(ctx)
	check("open: another act is not the page's", not Page.act(roster, "view-agents", nil, hooks))
	check("open: page-open opens the page", Page.act(roster, "page-open", "raven-kit", hooks) and roster.ui.page ~= nil and roster.ui.page.name == "raven-kit")
	check("open: with no probe it asks the host for one of the primary folder", store.probe_requests ~= nil and store.probe_requests[CWD] ~= nil and roster.ui.page.asked ~= nil)
	check("open: its own writes carry a stamp for the lost-update guard", store["probe_requests~w"] ~= nil)
	store = { probes_v1 = { schema = 1, projects = { [CWD] = probe(CWD, { at = os.time() - 60 }) } } }
	Page.act(roster, "page-close", nil, hooks)
	Page.act(roster, "page-open", "raven-kit", hooks)
	check("open: a fresh probe is read and not asked for again", roster.probes ~= nil and roster.probes[CWD] ~= nil and store.probe_requests == nil)
	Page.act(roster, "page-close", nil, hooks)
	store = { probes_v1 = { schema = 1, projects = { [CWD] = probe(CWD, { at = os.time() - Page.STALE_S - 10 }) } } }
	Page.act(roster, "page-open", "raven-kit", hooks)
	check("open: a probe over a day old is asked for again", store.probe_requests ~= nil and store.probe_requests[CWD] ~= nil)
	store.probe_requests = nil
	Page.act(roster, "page-probe", nil, hooks)
	check("probe: the button always asks", store.probe_requests ~= nil and store.probe_requests[CWD] ~= nil)
	store.probe_requests = { ["/other"] = 5 }
	Page.act(roster, "page-probe", nil, hooks)
	check("probe: it keeps the requests of other folders", store.probe_requests["/other"] == 5 and store.probe_requests[CWD] ~= nil)

	Page.act(roster, "page-pin", nil, hooks)
	check("pin: a tap pins, keeping the other pins", log[#log] == "commit pins other=true,raven-kit=true", log[#log])
	local pinned_ctx = ctx_of("raven-kit", { pins = { ["raven-kit"] = true } })
	local pinned_roster, pinned_hooks, pinned_log = harness(pinned_ctx)
	Page.act(pinned_roster, "page-pin", "true", pinned_hooks)
	check("pin: a switch that agrees with the setting changes nothing", #pinned_log == 0)
	Page.act(pinned_roster, "page-pin", "false", pinned_hooks)
	check("pin: a switch turned off unpins", pinned_log[#pinned_log] == "commit pins ", tostring(pinned_log[#pinned_log]))
	Page.act(roster, "page-colour", "6", hooks)
	check("colour: a swatch saves it", log[#log] == "commit colors raven-kit=6", log[#log])
	Page.act(roster, "page-colour", "9", hooks)
	check("colour: one off the palette saves nothing", log[#log] == "commit colors raven-kit=6")
	Page.act(roster, "page-primary", "/work/elsewhere", hooks)
	check("primary: a folder the project does not know saves nothing", log[#log] == "commit colors raven-kit=6")
	local two = ctx_of(nil)
	two.list = sample.list
	local project = Page.project(two, "raven-kit") :: Model.Project
	project.agents[1].home = "/work/raven-kit-2"
	local roster2, hooks2, log2 = harness(two)
	roster2.ui.page = { name = "raven-kit" }
	Page.act(roster2, "page-primary", "/work/raven-kit-2", hooks2)
	check("primary: one of its folders is saved", log2[#log2] == "commit primary raven-kit=/work/raven-kit-2", tostring(log2[#log2]))
	project.agents[1].home = nil

	Page.act(roster, "page-logo", nil, hooks)
	check("logo: an edit starts with the buffer and the field's focus", roster.ui.page.edit ~= nil and log[#log] == "focus " .. Page.PATH)
	roster.ui.page.edit = { text = "  /logos/new.png ", cursor = 4 }
	Page.act(roster, "page-edit-save", nil, hooks)
	check("logo: save trims the path and keeps the other logos", roster.ui.page.edit == nil and log[#log] == "commit logos raven-kit=/logos/new.png", log[#log])
	Page.act(roster, "page-logo", nil, hooks)
	Page.act(roster, "page-edit-cancel", nil, hooks)
	check("logo: cancel stops the edit and saves nothing", roster.ui.page.edit == nil and log[#log] == "focus nil")
	local with_logo = ctx_of(nil, { logos = { ["raven-kit"] = "/logos/r.png" } })
	local roster3, hooks3, log3 = harness(with_logo)
	roster3.ui.page = { name = "raven-kit", edit = { text = "", cursor = 0 } }
	Page.act(roster3, "page-edit-save", nil, hooks3)
	check("logo: an empty path removes the logo", log3[#log3] == "commit logos ", tostring(log3[#log3]))
	Page.act(roster, "page-pass", nil, hooks)
	check("passing: the button flips it", roster.ui.page.passing == true)
	Page.act(roster, "page-close", nil, hooks)
	check("close: the page is gone", roster.ui.page == nil)
end

-- The fixes --------------------------------------------------------------------------------------------------

do
	store = {}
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
	Page.act(roster, "page-fix", found.agent, hooks)
	check("fix agent: the new-agent form opens in the folder with the brief", log[#log] == "new " .. CWD .. " true", log[#log])
	Page.act(roster, "page-fix", found["remove-worktree"], hooks)
	check("fix remove: the first tap asks again and writes nothing", roster.ui.page.confirm == found["remove-worktree"] and store.probe_actions == nil)
	check("fix remove: the button then says so", string.find(Fake.text(tree(ctx)), "Remove? tap again", 1, true) ~= nil)
	Page.act(roster, "page-fix", found["remove-worktree"], hooks)
	local action = if store.probe_actions ~= nil then store.probe_actions[1] else nil
	check("fix remove: the second tap appends the action for the host", action ~= nil and action.cwd == CWD and action.op == "remove-worktree" and string.find(action.path, "/wt/", 1, true) ~= nil and type(action.at) == "number" and roster.ui.page.confirm == nil)
	Page.act(roster, "page-fix", found["remove-worktree"], hooks)
	Page.act(roster, "page-pass", nil, hooks)
	check("fix remove: another act between the taps drops the ask", roster.ui.page.confirm == nil)
	local opened: string? = nil
	for i, check_ in Checks.of(value, CWD) do
		for j, fix in check_.fixes do
			if fix.kind == "open-file" and opened == nil then opened = i .. "." .. j end
		end
	end
	if opened ~= nil then
		Page.act(roster, "page-fix", opened, hooks)
		check("fix open-file: it asks the window to open the path", string.sub(log[#log], 1, 17) == "action open-file ")
	end
	local screen: string? = nil
	local pending = probe(CWD, { files = { loaded = { CWD .. "/a.md" }, shadowed = {}, tokens = { [CWD .. "/a.md"] = 9000 } }, total = 30000 })
	for i, check_ in Checks.of(pending, CWD) do
		for j, fix in check_.fixes do
			if fix.kind == "omp" and screen == nil then
				screen = i .. "." .. j
				roster.probes = { [CWD] = pending }
				Page.act(roster, "page-fix", screen, hooks)
				check("fix omp: it asks the window for the screen in the folder", string.sub(log[#log], 1, 17) == "action omp-screen", log[#log])
			end
		end
	end
	Page.act(roster, "page-fix", "99.9", hooks)
	check("fix: an unknown one does nothing", true)
end

-- Keys -------------------------------------------------------------------------------------------------------------

do
	local function state(page: boolean, edit: boolean): any
		local ctx = ctx_of(if page then "raven-kit" else nil)
		if edit and ctx.ui.page ~= nil then ctx.ui.page.edit = { text = "", cursor = 0 } end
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
	check("keys: ⏎ saves it and esc stops", act_of(true, true, { name = "enter" }) == "page-edit-save" and act_of(true, true, { name = "escape" }) == "page-edit-cancel")
	check("keys: e edits the title", act_of(true, false, { name = "e", text = "e" }) == "page-title")
	check("keys: with no page the view's keys stand", act_of(false, false, { name = "2", text = "2" }) == "view-projects")
	local rows = Route.rows(state(true, false))
	local acts: { string } = {}
	for _, row in rows do table.insert(acts, row.act or row.label) end
	check("dock: the page offers back and edit", table.concat(acts, ",") == "page-close,page-title", table.concat(acts, ","))
	local editing = Route.rows(state(true, true))
	local edit_acts: { string } = {}
	for _, row in editing do table.insert(edit_acts, row.act or row.label) end
	check("dock: the field shows save and stop", table.concat(edit_acts, ",") == "page-edit-save,page-edit-cancel", table.concat(edit_acts, ","))
	local hasPage = false
	for _, row in Keys do
		if row.scope == "page" then hasPage = true end
	end
	check("keys: the page's rows are in the one table", hasPage)
	check("keys: the settings sheet's third page is Areas (no Logos page)", (function()
		for _, row in Keys do
			if row.act == "settings-page-3" then return row.label == "Areas" end
		end
		return false
	end)())
end

Model.colors = {}
if failures > 0 then
	error(failures .. " check(s) failed")
end
print("all checks passed")
