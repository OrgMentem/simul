--!nonstrict
-- Run with: luau tests/spheres_editor.test.luau
-- Settings › Projects and the sphere picker, with a fixture filesystem:
-- the pending seed, the projects folder used last, and Regex.
local Fake = require("./helpers/fake_ui")
local U = require("../lib/ui")
local J = require("../lib/ojson")
local Spheres = require("../lib/spheres")
local Store = require("../lib/spheres_file")
local B = require("../lib/spheres_editor")
local Sheets = require("../lib/v_sheets")
local Route = require("../lib/route")
local TextEdit = require("../lib/textedit")

U.use(Fake.ui)

local T = require("./helpers/check")
local check = T.check

local HOME = "/Users/u"
local SESSIONS = "/xdg/omp/profiles/work/sessions"
local REG = "/tmp/xdg/simul/spheres.json"

-- The disk: folders (and files) by full path.
local dirs: { [string]: boolean } = {}
local files: { [string]: string } = {}
local function mkdir(path: string)
	local p = ""
	for seg in string.gmatch(path, "[^/]+") do
		p ..= "/" .. seg
		dirs[p] = true
	end
end
for _, d in {
	"/Users/u/@dev/alpha/.git", "/Users/u/@dev/alpha/src/deep", "/Users/u/@dev/beta/.git", "/Users/u/@dev/node_modules/x",
	"/Users/u/@pim/notes/.git", "/Users/u/@research", "/Users/u/.ssh", "/Users/u/Library/Caches",
	SESSIONS .. "/-@dev-alpha", SESSIONS .. "/-@pim-notes",
} do
	mkdir(d)
end
files[SESSIONS .. "/-@dev-alpha/2026-11-01T10-00-00-000Z_a.jsonl"] = ""
files[SESSIONS .. "/-@dev-alpha/2026-11-10T09-00-00-000Z_b.jsonl"] = ""
files[SESSIONS .. "/-@dev-alpha/.2026-11-11T09-00-00-000Z_c.jsonl.lock"] = ""
files[SESSIONS .. "/-@pim-notes/2026-11-02T09-00-00-000Z_d.jsonl"] = ""
files["/Users/u/.zsh_history"] = "secret"

local clock = 0
local runs = 0
local io = {
	getenv = function(name: string): string?
		return ({ HOME = HOME, XDG_CONFIG_HOME = "/tmp/xdg", XDG_DATA_HOME = "/xdg", OMP_PROFILE = "work", PI_CODING_AGENT_DIR = "/elsewhere" })[name]
	end,
	fs = {
		exists = function(path: string): boolean
			local dir = string.match(path, "^(.*)/%.$")
			if dir ~= nil then
				return dirs[dir] == true
			end
			return dirs[path] == true or files[path] ~= nil
		end,
		read = function(path: string): string
			return assert(files[path], "no file " .. path)
		end,
		write = function(path: string, text: string)
			files[path] = text
		end,
		mkdir = function(path: string)
			mkdir(path)
		end,
		remove = function(path: string)
			files[path] = nil
		end,
		list = function(path: string): { string }
			if not dirs[path] then
				error("not a folder: " .. path)
			end
			local names: { [string]: boolean } = {}
			for p in dirs do
				local name = string.match(p, "^" .. string.gsub(path, "%p", "%%%0") .. "/([^/]+)$")
				if name ~= nil then
					names[name] = true
				end
			end
			for p in files do
				local name = string.match(p, "^" .. string.gsub(path, "%p", "%%%0") .. "/([^/]+)$")
				if name ~= nil then
					names[name] = true
				end
			end
			local out = {}
			for n in names do
				table.insert(out, n)
			end
			table.sort(out)
			return out
		end,
	},
	run = function(argv: { string }, opts: any, cb: (any) -> ())
		-- On macOS /tmp is a link to /private/tmp; the leaf is a plain path.
		if argv[3] == "--resolve" then cb({ status = 0, stdout = (string.gsub(argv[4], "^/tmp/", "/private/tmp/")) .. "\nfile\n" }); return end
		runs += 1
		local reg, tmp, mode = argv[3], argv[5], argv[6]
		local same = if mode == "absent" then files[reg] == nil else files[reg] == opts.stdin
		if not same then
			files[tmp] = nil
			cb({ status = 4, stdout = "", stderr = "" })
			return
		end
		files[reg] = files[tmp]
		files[tmp] = nil
		cb({ status = 0, stdout = "", stderr = "" })
	end,
	now = function(): number
		clock += 10000
		return clock
	end,
	plugin_dir = "/plugin",
}
B.use(io)
Store.reset()

local function ctx_of(roots: string?): any
	return { list = nil, ui = { sheet = nil, view = "projects", lane = "needs", cursor = {}, drafts = {} }, settings = { actions = {}, project_root = nil }, now = 0, roots_env = roots }
end

local function tree(): any
	return if files[REG] ~= nil then J.decode(files[REG]) else nil
end

local function page(ctx: any): any
	return U.div("", B.settings_page(ctx), "body")
end

-- No spheres file, SIMUL_ROOTS=~/@dev: the step shows it as a pending projects folder.
local ctx = ctx_of("~/@dev")
local sheet: any = { kind = "new", step = 1, naming = true, filter = { text = "", cursor = 0 }, form = { cwd = "", prompt = { text = "", cursor = 0 } } }
B.begin(ctx.ui)
TextEdit.set(sheet.filter, "My App")
local r = B.resolve(ctx, sheet)
check("no spheres file: the older folder is a projects folder, pending", B.on(ctx) and B.view(ctx).pending.dev == true and r.sphere ~= nil and r.sphere.name == "dev")
check("a plain name goes under the chosen projects folder", r.cwd == "~/@dev/my-app", tostring(r.cwd))
local making = B.making(ctx, sheet)
check("the project name keeps the sphere choices and Other folder", making ~= nil and Fake.has_class(Fake.by_key(making, "b1") :: any, "is-on") and Fake.by_key(making, "add") ~= nil and string.find(Fake.text(making), "~/@dev/my-app", 1, true) ~= nil)
check("viewing writes nothing", files[REG] == nil and runs == 0)
do
	local s = ctx_of("~/@dev")
	local draft = { kind = "new", step = 1, naming = true, filter = { text = "~/Clients/Alpha", cursor = 8 } }
	s.ui.sheet = draft
	B.begin(s.ui)
	B.state(s.ui).rerender = function() end
	B.open_setup(s, draft, {})
	local setup = B.setup(s.ui)
	assert(setup)
	require("../lib/project_setup").cancel(setup)
	check("Cancel restores the exact path and the insertion point", draft.filter.text == "~/Clients/Alpha" and draft.filter.cursor == 8)
end

-- Install a second sphere through the shared writer before choosing it.
B.write(ctx, nil, function(doc)
	local _, why = Spheres.add(doc, "~/@research", HOME)
	return why
end)
B.state(ctx.ui).sel = "research"
TextEdit.set(sheet.filter, "Site")
local how2, root = B.finish(ctx, sheet)
check("⏎ on a name: the message step in the chosen projects folder", how2 == "message" and root == "~/@research" and sheet.bx_base == "research")
sheet.form.fresh = { kind = "project", name = "Site", cwd = "~/@research/site", git = true }
B.started(ctx, sheet)
check("a start makes that projects folder the one used last", Spheres.editor_value(tree(), "last") == "research")
B.begin(ctx.ui)
TextEdit.set(sheet.filter, "x")
check("the next new project starts in the projects folder used last", B.resolve(ctx, sheet).sphere.name == "research")
check("⇥ goes to the next projects folder", B.next_sphere(ctx, 1) and B.resolve(ctx, sheet).sphere.name == "dev")
check("a typed path is used as typed", (function()
	TextEdit.set(sheet.filter, "/srv/x")
	return B.resolve(ctx, sheet).cwd == "/srv/x"
end)())
check("the home folder and / are never a projects folder", Store.valid_folder("~", B.home()) == nil and Store.valid_folder("/", B.home()) == nil and Store.valid_folder("~/@x/../y", B.home()) == nil and Store.valid_folder("~/code/", B.home()) == "~/code")

-- Settings opens Edit spheres, with a separate prompt and no per-sphere
-- controls. The existing last-used choice is still the new-project default.
local body = page(ctx)
check("the Spheres row opens Edit spheres and keeps the setup prompt",
	Fake.act(Fake.by_key(body, "edit")) == "sph:open" and Fake.act(Fake.by_key(body, "agent")) == "bx-start")
check("List mode shows one source control and the project's default, not sphere fields",
	Fake.text(Fake.by_key(body, "default")) == "research" and Fake.by_key(body, "bxf-name-1") == nil
	and Fake.act(Fake.by_key(body, "pattern")) == "bx-mode=pattern")
local function has_pattern_path(tree: any): boolean
	local rest = string.match(B.field_path(), "%.inner%.(.*)$")
	return Fake.path(tree, "body." .. rest) ~= nil
end
do
	ctx.ui.sheet = Route.sheet("settings")
	Route.extra(ctx.ui.sheet).page = Sheets.PROJECTS
	local discovery = function()
		local rendered = Sheets.render(ctx)
		return Fake.all(rendered, function(n) return string.find(Fake.act(n) or "", "^choice=discovery:") ~= nil end)
	end
	local kept = discovery()
	check("Discovery offers 7 d, 30 d and Off in that order, with Off selected by default",
		#kept == 3 and Fake.text(kept[1]) == "7 d" and Fake.text(kept[2]) == "30 d"
		and Fake.text(kept[3]) == "Off" and Fake.has_class(kept[3], "is-on"))
	ctx.settings.discovery = "7"
	check("an explicit 7 d setting selects 7 d", Fake.has_class(discovery()[1], "is-on"))
	ctx.ui.sheet = nil
end

-- Pattern mode over Simul's walk.
local walk = B.walk(true)
local names: { string } = {}
for _, f in walk.folders do
	table.insert(names, Spheres.short(f.path, HOME))
end
local listed = table.concat(names, " ")
check("the walk leaves out hidden folders, ~/Library and node_modules", string.find(listed, ".ssh", 1, true) == nil and string.find(listed, "Library", 1, true) == nil and string.find(listed, "node_modules", 1, true) == nil and string.find(listed, ".omp", 1, true) == nil, listed)
check("the walk does not go into a git repository", string.find(listed, "~/@dev/alpha", 1, true) ~= nil and string.find(listed, "alpha/src", 1, true) == nil, listed)
check("the walk counts omp sessions by folder and below each sphere", walk.by_path["/Users/u/@dev/alpha"].sessions == 2 and walk.by_path["/Users/u/@dev"].all_sessions == 2)
do
	local Walk = require("../lib/walk")
	mkdir("/tmp/u/work/.git")
	mkdir(SESSIONS .. "/--tmp-u-work--")
	files[SESSIONS .. "/--tmp-u-work--/one.jsonl"] = ""
	local paths = Walk.run(io.fs, "/tmp/u")
	Walk.sessions(io.fs, paths, SESSIONS, "linux")
	check("the Linux walk counts the absolute /tmp folder", paths.by_path["/tmp/u/work"].sessions == 1)
	Walk.sessions(io.fs, paths, SESSIONS, "macos")
	check("the macOS walk does not count a different absolute slug", paths.by_path["/tmp/u/work"].sessions == 0)
end
local c = B.check(ctx, "~/@[^/]+", walk)
check("a pattern matches folders, never a repository", c.ok and table.concat(c.matches, ",") == "~/@dev,~/@pim,~/@research", table.concat(c.matches, ","))
check("a pattern that matches only repositories is refused", not B.check(ctx, "~/@dev/[^/]+", walk).ok)
check("glob syntax is refused with why", string.find(B.check(ctx, "~/@{dev,pim}", walk).error or "", "{ }", 1, true) ~= nil)
check("a pattern that matches ~ itself skips it", (function()
	local cc = B.check(ctx, "~(/@dev)?", walk)
	return cc.ok and table.concat(cc.matches, ",") == "~/@dev"
end)())
do
	-- A draw checks the same pattern over the same walk again: the scan is
	-- kept (the pattern compiles and runs once), and each check gets lists
	-- of its own.
	local Rx = require("../lib/rx")
	local compile, compiles = Rx.compile, 0
	Rx.compile = function(p: string)
		compiles += 1
		return compile(p)
	end
	local first = B.check(ctx, "~/@(dev|pim|research)", walk)
	table.insert(first.matches, "~/@mutated")
	local again = B.check(ctx, "~/@(dev|pim|research)", walk)
	check("a check again over the same walk compiles nothing", compiles == 1, tostring(compiles))
	check("a check again over the same walk gives the same matches, unmoved by a caller's edit", again.ok and table.concat(again.matches, ",") == "~/@dev,~/@pim,~/@research", table.concat(again.matches, ","))
	B.check(ctx, "~/@(dev|pim|research)", B.walk(true))
	check("a new walk is scanned again", compiles == 2, tostring(compiles))
	Rx.compile = compile
	local nested = B.check(ctx, "~/(\\w+)*/src", walk)
	check("a nested repeat over the walk is checked, not stalled", nested.ok == false and nested.error == "matches no folder", nested.error)
end
B.act(ctx, nil, "bx-mode", "pattern", function() return true end)
check("the mode is written to editors.simul", Spheres.editor_value(tree(), "mode") == "pattern" and B.view(ctx).mode == "pattern")
B.field_begin(ctx)
TextEdit.set(B.S.field.buf, "~/@[^/]+")
check("⏎ on a pattern that passes writes it", B.field_commit(ctx))
local t2 = tree()
check("⏎ saves the pattern alone: it adds no sphere", Spheres.editor_value(t2, "pattern") == "~/@[^/]+"
	and Spheres.find(t2, "pim") == nil, files[REG])
local sync = Fake.by_key(page(ctx), "sync")
check("the saved pattern offers Sync spheres with its new matches", sync ~= nil and Fake.act(sync) == "bx-sync"
	and string.find(Fake.text(sync), "new · Sync spheres", 1, true) ~= nil)
B.act(ctx, nil, "bx-sync", nil, function() return true end)
local t3 = tree()
check("Sync spheres adds a sphere for a new match and keeps existing sphere ownership",
	J.get(Spheres.find(t3, "pim"), "from") == "pattern"
	and J.get(Spheres.find(t3, "dev"), "from") == "seed"
	and Spheres.editor_value(t3, "pattern") == "~/@[^/]+", files[REG])
-- The field saves as its typing ends, without ⏎ (the sheet's close, a tap
-- elsewhere); a pattern that cannot be used stays in the row, red.
B.field_begin(ctx)
TextEdit.set(B.S.field.buf, "~/@(dev|pim)")
check("leaving the field saves the pattern", B.leave(ctx) == nil and B.S.field == nil
	and Spheres.editor_value(tree(), "pattern") == "~/@(dev|pim)")
B.field_begin(ctx)
TextEdit.set(B.S.field.buf, "~/@nowhere")
local why = B.leave(ctx)
check("leaving with a pattern that matches nothing saves nothing and says why", why == "matches no folder"
	and Spheres.editor_value(tree(), "pattern") == "~/@(dev|pim)")
check("the row keeps the pattern that was typed, under its error", B.S.draft == "~/@nowhere"
	and string.find(Fake.text(page(ctx)), "Matches no folder", 1, true) ~= nil)
B.field_begin(ctx)
check("the field opens again on the kept pattern", B.S.field.buf.text == "~/@nowhere")
TextEdit.set(B.S.field.buf, "~/@[^/]+")
check("⏎ on the saved pattern closes the field", B.field_commit(ctx) and B.S.draft == nil)
-- Another roster saves a newer pattern while this field is open and
-- untouched: leaving it writes nothing back over the newer one.
do
	B.field_begin(ctx)
	local other = ctx_of("~/@dev")
	B.field_begin(other)
	TextEdit.set(B.S.field.buf, "~/@(dev|research)")
	check("another roster saves a newer pattern", B.field_commit(other) and Spheres.editor_value(tree(), "pattern") == "~/@(dev|research)")
	check("leaving an untouched field keeps the newer pattern", B.leave(ctx) == nil and B.state(ctx.ui).field == nil
		and Spheres.editor_value(tree(), "pattern") == "~/@(dev|research)")
	B.field_begin(other)
	TextEdit.set(B.S.field.buf, "~/@[^/]+")
	B.field_commit(other)
	B.state(ctx.ui)
end
local pbody = page(ctx)
check("pattern mode: the pattern field's path names its editor", has_pattern_path(pbody))
check("pattern mode: the preview names each match", string.find(Fake.text(pbody), "Matches 3 folders", 1, true) ~= nil and #Fake.by_class(Fake.by_key(pbody, "m"), "ar-chip") == 3)

-- Repository discovery reads the sphere folders.
check("repository discovery reads every sphere's folders", table.concat(B.layer_roots(B.view(ctx), HOME), ":") == "/Users/u/@dev:/Users/u/@pim:/Users/u/@research")

local opened
B.act(ctx, nil, "bx-start", nil, function(cwd, brief) opened = { cwd, brief } end)
check("Start opens the home composer with the shared file in its brief", opened[1] == HOME and string.find(opened[2], REG, 1, true) ~= nil)
check("Start directs the agent to the active omp profile's sessions", string.find(opened[2], SESSIONS, 1, true) ~= nil)

-- A roster keeps its own regex draft and sphere choice.
do
	local other = ctx_of("~/@dev")
	B.field_begin(ctx)
	B.state(other.ui)
	check("a field being typed in one roster is not the other's", B.state(other.ui).field == nil and B.state(ctx.ui).field ~= nil)
	B.state(ctx.ui).field = nil
	B.state(ctx.ui).sel = "pim"
	check("the step's choice is per roster", B.state(other.ui).sel == nil)
end

-- owner hand: read only, says why, offers no change.
files[REG] = '{\n  "version": 2,\n  "owner": "hand",\n  "spheres": [\n    { "name": "pim", "projects_folder": "~/@pim" }\n  ]\n}\n'
Store.forget()
local before = files[REG]
local hbody = page(ctx)
check("owner hand: the page says read only and why", string.find(Fake.text(hbody), "Read only", 1, true) ~= nil and string.find(Fake.text(hbody), "hand", 1, true) ~= nil)
check("owner hand: can open a read-only board or the setup composer, but cannot change source",
	Fake.act(Fake.by_key(hbody, "edit")) == "sph:open"
	and Fake.act(Fake.by_key(hbody, "agent")) == "bx-start"
	and Fake.find(hbody, function(n) return Fake.act(n) == "bx-mode=pattern" end) == nil)
B.act(ctx, nil, "bx-mode", "pattern", function() return true end)
check("owner hand: an act changes nothing", files[REG] == before)
check("a hand owner can review the CLI's setup without making the shell editor writable", B.on(ctx)
	and Fake.by_key(B.making(ctx, sheet), "add") ~= nil and not B.view(ctx).writable and files[REG] == before)

do
	local run = io.run
	local linked = [[{"version":2,"owner":"tools","spheres":[{"name":"pim","projects_folder":"~/@pim"},
		{"name":"dev","projects_folder":"~/@dev"}],"editors":{"simul":{"seeded":1,"based_on":{"pim":{"sphere":"dev"}}}}}]]
	for case = 1, 4 do
		local ready
		io.run = function(argv, opts, done)
			assert(argv[6] == "--resolve" and opts.stdin == files[REG])
			ready = done
		end
		local s = ctx_of("~/@dev")
		B.begin(s.ui)
		local chosen = if case % 2 == 0 then "dev" else "pim"
		B.state(s.ui).sel = chosen
		files[REG] = linked .. string.rep(" ", case)
		Store.forget()
		local draft = { filter = { text = "Kept name", cursor = 9 } }
		check("a linked read cannot lead to the default folder " .. case, B.on(s) and B.finish(s, draft) == "nudge"
			and B.resolve(s, draft).cwd == nil and B.state(s.ui).sel == chosen)
		if case == 3 then
			local now = io.now
			io.now = function() return clock end
			ready({ status = 1, timed_out = true, stdout = "", stderr = "" })
			local stale = B.view(s)
			check("the timeout has not started a retry yet", stale.link_retryable and not stale.link_pending)
			B.started(s, { bx_base = "dev", form = { fresh = { name = "atlas" } } })
			check("a transient resolver failure keeps the sphere and the folder guard", B.on(s) and B.finish(s, draft) == "nudge"
				and B.resolve(s, draft).cwd == nil and B.state(s.ui).sel == chosen)
			check("the retry is a new read, not the cached failure",
				string.find(Fake.text(B.making(s, draft)), "Reading sphere links", 1, true) ~= nil)
			io.now, io.run = now, run
			ready({ status = 0, stdout = linked })
			check("Send records last used when it starts the linked retry", Spheres.editor_value(tree(), "last") == "dev")
		elseif case == 4 then
			ready({ status = 1, stdout = linked, stderr = "The resolver crashed\n" })
			check("a failed linked read blocks creation and shows its error", B.on(s) and B.finish(s, draft) == "nudge"
				and string.find(Fake.text(B.making(s, draft)), "The resolver crashed", 1, true) ~= nil)
		elseif case == 2 then
			ready({ status = 1, stdout = linked, stderr = "based_on_cycle at /editors/simul/based_on/pim\n" })
			local text = Fake.text(B.making(s, draft))
			check("a cycle names its state and its pointer, not the resolver code",
				B.on(s) and B.finish(s, draft) == "nudge" and string.find(text, "Sphere links form a cycle at /editors/simul/based_on/pim", 1, true) ~= nil
					and string.find(text, "based_on_cycle", 1, true) == nil)
			local setup = require("../lib/project_setup").open({ home = HOME, active = function() return true end, render = function() end,
				command = function(_, _, _, done) done({ phase = "kept" }) end })
			setup.phase, setup.folder, setup.recovery, setup.choices = "sphere", HOME .. "/clients", "pending", { "finish", "keep" }
			B.state(s.ui).setup = setup
			check("an invalid policy cannot hide the safe recovery choices", Fake.by_key(B.making(s, draft), "keep") ~= nil)
			check("Return reaches an active recovery while ordinary creation stays blocked", B.finish(s, draft) == "stay" and not setup.recovery)
			B.state(s.ui).setup = nil
		else
			ready({ status = 0, stdout = linked })
			local how, path = B.finish(s, draft)
			check("the selected sphere still supplies the folder after resolution " .. case, how == "message" and path == "~/" .. "@" .. chosen
				and draft.bx_base == chosen and draft.filter.text == "Kept name")
			local updated = linked:gsub('"name":"pim"', '"name":"pim","bundles":["/new-target"]')
			clock += Store.PATH_MS + 1
			local waiting = B.view(s)
			check("the pending refresh keeps the registry and inventory key but cannot write", waiting.link_pending and not waiting.writable
				and waiting.effective_text == linked and waiting.reg.spheres[1].name == "pim")
			check("a stale resolved alias stops the previous policy from being used", B.finish(s, draft) == "nudge")
			local now = io.now
			io.now = function() return clock end
			ready({ status = -1, timed_out = true, stdout = "" })
			local timed_out = B.view(s)
			check("a background timeout keeps the same project inventory but locks writes", timed_out.effective_text == linked
				and #timed_out.reg.spheres == 2 and not timed_out.writable and not timed_out.link_pending and timed_out.link_issue ~= nil)
			io.now = now
			B.view(s)
			ready({ status = 0, stdout = updated })
			check("an unchanged file can acquire its newly resolved bundle", B.view(s).reg.spheres[1].bundles[1] == "/new-target")
			Store.forget()
			check("Refresh forgets a successful linked result", B.finish(s, draft) == "nudge")
			ready({ status = 0, stdout = linked })
			check("the old alias is no longer active after Refresh", #B.view(s).reg.spheres[1].bundles == 0)
			Store.forget()
			s.focus_view = { spheres = { "dev" } }
			B.begin(s.ui, s)
			s.focus_view.spheres[1] = "pim"
			check("the first pending read cannot fall back to the last used sphere", B.finish(s, draft) == "nudge")
			ready({ status = 0, stdout = linked })
			check("the initial Focus survives both resolution and an outside Focus change", select(2, B.finish(s, draft)) == "~/@dev")
			Store.forget()
			check("a fresh linked read starts before Send", B.view(s).link_pending)
			io.run = run
			B.started(s, { bx_base = "dev", form = { fresh = { name = "atlas" } } })
			ready({ status = 0, stdout = linked })
			check("Send records the chosen sphere through the existing writer after the read completes",
				Spheres.editor_value(tree(), "last") == "dev")
		end
	end
	io.run = run
	files[REG] = before
	Store.forget()
end

-- A pending regex save stays local to the roster that made it.
do
	files[REG] = string.gsub(before, '"hand"', '"tools"')
	local run = io.run
	local finish: (() -> ())? = nil
	io.run = function(argv, opts, cb)
		finish = function() run(argv, opts, cb) end
	end
	B.use(io)
	local left = ctx_of(nil)
	local right = ctx_of(nil)
	B.field_begin(left)
	TextEdit.set(B.state(left.ui).field.buf, "~/@[^/]+")
	check("a regex save is pending only on its own roster", B.field_commit(left)
		and next(B.state(left.ui).saving) ~= nil and next(B.state(right.ui).saving) == nil)
	local settle = finish :: any
	settle()
	check("the pending save settles with the edited pattern", next(B.state(left.ui).saving) == nil
		and Spheres.editor_value(tree(), "pattern") == "~/@[^/]+")
	io.run = run
end
-- Retained pattern sphere: the editor alone presents and restores the note.
do
	files[REG] = J.encode(J.decode([[{"version":2,"owner":"tools","spheres":[
		{"name":"mapped","projects_folder": "~/mapped","from":"pattern","modes":["Work"],"unknown":{"z":1,"a":2}},
		{"name":"folders","projects_folder":"~/folders","auto_adds":[{"kind":"folder","value":"~/extra"}],"from":"pattern"},
		{"name":"plain","projects_folder": "~/plain","from":"pattern"},
		{"name":"manual","projects_folder": "~/manual","modes":["Work"]},
		{"name":"matched","projects_folder": "~/matched","from":"pattern","allow":["g"]},
		{"name":"invalid-path","projects_folder":null,"from":"pattern","deny":["l"]},
		{"name":"Bad Name","projects_folder": "~/bad","from":"pattern","unknown":true}
	],"editors":{"other":{"z":1},"simul":{"seeded":1,"other":"keep"}}}]]))
	Store.forget()
	local function apply(change)
		Store.change(io, {}, HOME, change, function() end)
	end
	apply(function(t) Spheres.sync_pattern(t, { "~/matched" }, HOME); return nil end)
	local tree = J.decode(files[REG])
	local ctx = { ui = {}, settings = { actions = {} }, now = 0 }
	local function page()
		return U.div("", B.settings_page(ctx), "body")
	end
	apply(function(t) Spheres.set_editor(t, "mode", "pattern"); return nil end)
	local pattern = page()
	local retained = Fake.by_key(pattern, "retained-mapped")
	check("retained: pattern mode shows a plain sphere row with info", retained ~= nil and Fake.by_key(retained, "info-retained-mapped") ~= nil
		and Fake.text(retained) == "mapped" and #Fake.by_class(retained, "ar-chip") == 0)
	check("retained: pattern summary does not repeat retained spheres", string.find(Fake.text(Fake.by_key(pattern, "others")), "mapped", 1, true) == nil)
	files[REG] = string.gsub(files[REG], '"owner": "tools"', '"owner": "hand"')
	Store.forget()
	check("retained: read-only Spheres keeps the info reason", Fake.by_key(Fake.by_key(page(), "retained-mapped"), "info-retained-mapped") ~= nil)
	files[REG] = string.gsub(files[REG], '"owner": "hand"', '"owner": "tools"')
	apply(function(t)
		Spheres.set_editor(t, "mode", "list")
		Spheres.set_editor(t, "pattern-kept:manual", false)
		return Spheres.rename(t, "mapped", "renamed")
	end)
	tree = J.decode(files[REG])
	check("retained: rename moves the editor reason", Spheres.editor_value(tree, "pattern-kept:mapped") == nil and Spheres.editor_value(tree, "pattern-kept:renamed") == true)
	apply(function(t) Spheres.set_editor(t, "mode", "pattern"); return nil end)
	local false_pattern = page()
	check("retained: pattern mode ignores false metadata", Fake.by_key(false_pattern, "retained-manual") == nil
		and string.find(Fake.text(Fake.by_key(false_pattern, "others")), "manual", 1, true) ~= nil)
	apply(function(t)
		Spheres.sync_pattern(t, { "~/mapped", "~/matched" }, HOME)
		return nil
	end)
	tree = J.decode(files[REG])
	check("retained: matching again clears the reason without reclaiming ownership", Spheres.editor_value(tree, "pattern-kept:renamed") == nil
		and J.get(Spheres.find(tree, "renamed"), "from") == nil)
	check("retained: matching another sphere leaves unmatched reasons intact", Spheres.editor_value(tree, "pattern-kept:folders") == true and Spheres.editor_value(tree, "pattern-kept:invalid-path") == true)
	apply(function(t) return Spheres.set_projects_folder(t, "folders", "~/new-folder", HOME) end)
	check("retained: a manual projects folder change clears the old reason", Spheres.editor_value(J.decode(files[REG]), "pattern-kept:folders") == nil)
	check("retained: manually moving a folder keeps unrelated retained reasons",
		Spheres.editor_value(J.decode(files[REG]), "pattern-kept:invalid-path") == true)
end

-- A linked spheres file that is loading, or whose link dangles, has no
-- policy: the composer cannot fall back to the default folder, and the
-- standalone Projects page says why instead of putting cards under Other.
do
	local run, read, saved = io.run, io.fs.read, files[REG]
	files[REG] = nil
	io.fs.read = function(path, max)
		if path == REG then error("not a regular file") end
		return read(path, max)
	end
	local answer
	io.run = function(argv, opts, done)
		if argv[3] ~= "--resolve" then return run(argv, opts, done) end
		answer = function(target) done({ status = 0, stdout = target .. "\nlink\n" }) end
	end
	Store.reset()
	local s = ctx_of("~/@dev")
	B.begin(s.ui)
	local draft = { filter = { text = "Kept", cursor = 4 } }
	check("a loading linked file blocks the default folder", B.on(s) and B.finish(s, draft) == "nudge" and B.resolve(s, draft).cwd == nil)
	answer("/gone/spheres.json")
	Store.forget()
	local view = B.view(s)
	check("a dangling link blocks the default folder", view.link_issue ~= nil and not view.link_pending
		and B.on(s) and B.finish(s, draft) == "nudge" and B.resolve(s, draft).cwd == nil)
	local Mode = require("../spheres/lib/spheres_mode")
	local st = { snap = { cards = {}, reg = view.reg }, inventory = { gaps = {}, host = "local" }, home = HOME,
		view = view, reason = Mode.reason(view) }
	local text = Fake.text(require("../spheres/lib/standalone_projects").board(st, { settings = { discovery = "off" } }))
	check("standalone Projects shows the dangling link, not an empty or Other board",
		string.find(text, "/gone/spheres.json", 1, true) ~= nil and string.find(text, "No projects to show", 1, true) == nil)
	io.run, io.fs.read, files[REG] = run, read, saved
	Store.reset()
end

T.done()
