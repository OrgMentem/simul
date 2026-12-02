--!nonstrict
-- Run with: luau tests/spheres_editor.test.luau
-- Settings › Spheres and the new-project step's spheres (lib/spheres_editor.luau) on an
-- in-memory spheres file and home folder: the pending seed, "+ folder", the projects folder
-- used last, renames, the read-only state, pattern mode over Simul's walk
-- (no hidden folder, no ~/Library, no repository's inside), the repos
-- discovery roots and repository switches.
local Fake = require("./helpers/fake_ui")
local U = require("../lib/ui")
local J = require("../lib/ojson")
local Spheres = require("../lib/spheres")
local Store = require("../lib/spheres_file")
local B = require("../lib/spheres_editor")
local TextEdit = require("../lib/textedit")

U.use(Fake.ui)

local T = require("./helpers/check")
local check = T.check

local HOME = "/Users/u"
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
	"/Users/u/.omp/agent/sessions/-@dev-alpha", "/Users/u/.omp/agent/sessions/-@pim-notes",
} do
	mkdir(d)
end
files["/Users/u/.omp/agent/sessions/-@dev-alpha/2026-11-01T10-00-00-000Z_a.jsonl"] = ""
files["/Users/u/.omp/agent/sessions/-@dev-alpha/2026-11-10T09-00-00-000Z_b.jsonl"] = ""
files["/Users/u/.omp/agent/sessions/-@dev-alpha/.2026-11-11T09-00-00-000Z_c.jsonl.lock"] = ""
files["/Users/u/.omp/agent/sessions/-@pim-notes/2026-10-02T09-00-00-000Z_d.jsonl"] = ""
files["/Users/u/.zsh_history"] = "secret"

local clock = 0
local runs = 0
local io = {
	getenv = function(name: string): string?
		return ({ HOME = HOME, XDG_CONFIG_HOME = "/tmp/xdg" }) [name]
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
	return { list = nil, ui = { sheet = nil }, settings = { actions = {}, project_root = nil }, now = 0, roots_env = roots }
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
check("the step shows the spheres as pills, the chosen one on, and + folder", making ~= nil and Fake.has_class(Fake.by_key(making, "b1") :: any, "is-on") and Fake.by_key(making, "add") ~= nil and string.find(Fake.text(making), "~/@dev/my-app", 1, true) ~= nil)
check("viewing writes nothing", files[REG] == nil and runs == 0)

-- "+ folder": the name field takes a path; ⏎ adds it (with the seed) and chooses it.
B.S.adding = true
TextEdit.set(sheet.filter, "~/@research")
local how = B.finish(ctx, sheet)
local t1 = tree()
check("+ folder: ⏎ writes the spheres file with the seed, the marker and the new projects folder", how == "stay" and t1 ~= nil and Spheres.find(t1, "dev") ~= nil and Spheres.find(t1, "research") ~= nil and Spheres.editor_value(t1, "seeded") == 1)
check("+ folder: the new projects folder is chosen", B.S.sel == "research" and not B.S.adding)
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
check("the home folder and / are never a projects folder", B.valid_path("~") == nil and B.valid_path("/") == nil and B.valid_path("~/@x/../y") == nil and B.valid_path("~/code/") == "~/code")

-- Settings › Spheres, list mode.
local body = page(ctx)
check("list mode: a line per sphere with its name and projects folder fields", Fake.by_key(body, "bxf-name-1") ~= nil and Fake.by_key(body, "bxf-path-2") ~= nil and string.find(Fake.text(body), "~/@research", 1, true) ~= nil)
check("list mode: the projects folder used last is marked", string.find(Fake.text(body), "Last used", 1, true) ~= nil)
check("list mode: remove and the add line", Fake.find(body, function(n) return Fake.act(n) == "bx-del=1" end) ~= nil and Fake.by_key(body, "bxf-add") ~= nil)
local function has_path(tree: any, id: string): boolean
	local full = B.field_path(id)
	local rest = string.match(full, "%.inner%.(.*)$")
	return Fake.path(tree, "body." .. rest) ~= nil
end
check("each field's path names its editor in the page", has_path(body, "name-1") and has_path(body, "path-2") and has_path(body, "add"))
check("the field paths are the rows' editors, in the spheres' drag list", B.field_path("name-2") == "layer.scrim.sheet.content.body.inner.bx.row-1012.r.pair.bxf-name-2.editor")
-- The sphere switch includes active repositories. Both the row and switch write the same choice.
ctx.layers = { repos = {
	{ n = "current", c = HOME .. "/@research/current", t = 1 },
	{ n = "older", c = HOME .. "/@research/older", t = 0 },
} }
body = page(ctx)
check("the sphere counts active repositories", string.find(Fake.text(body), "1 of 2 active in the last 30 days", 1, true) ~= nil)
local sphere_key = "bxsw-sphere-research"
check("the sphere switch handles a native change", B.change(ctx, { id = "row." .. sphere_key .. ".sw", value = true }))
body = page(ctx)
check("the repository list starts folded", string.find(Fake.text(body), "1 of 2 repositories included", 1, true) ~= nil and Fake.find(body, function(n) return n.k == "switch" and n.p.aria == "older" end) == nil)
B.act(ctx, nil, "bx-fold", "research", function() end)
body = page(ctx)
local repo_switch = Fake.find(body, function(n) return n.k == "switch" and n.p.aria == "older" end)
check("an older repository starts off", repo_switch ~= nil and repo_switch.p.on == false)
local old_row = Fake.find(body, function(n) return n.p.key == "text" and Fake.text(n):find("older", 1, true) ~= nil end)
B.act(ctx, nil, "bx-switch", Fake.act(old_row):match("^bx%-switch=(.+)$"), function() end)
check("the row includes an older repository", Spheres.editor_value(tree(), "repo-in:" .. HOME .. "/@research/older") == true and Fake.text(page(ctx)):find("2 of 2 repositories included", 1, true) ~= nil)
-- The same tap can arrive after another roster already included the repository.
B.act(ctx, nil, "bx-switch", Fake.act(old_row):match("^bx%-switch=(.+)$"), function() end)
check("a stale row applies its drawn target instead of reversing a newer choice", Spheres.editor_value(tree(), "repo-in:" .. HOME .. "/@research/older") == true)
-- A poll can also replace the repository snapshot before the tap arrives.
ctx.layers.repos[2] = { n = "older", c = HOME .. "/@research/older", t = 1 }
B.act(ctx, nil, "bx-switch", Fake.act(old_row):match("^bx%-switch=(.+)$"), function() end)
check("a newly active repository needs no inclusion override", Spheres.editor_value(tree(), "repo-in:" .. HOME .. "/@research/older") == nil and Spheres.editor_value(tree(), "repo-out:" .. HOME .. "/@research/older") == nil)
-- Rename: the from mark goes, and `last` follows.
B.field_begin(ctx, "name-2")
TextEdit.set(B.S.field.buf, "papers")
check("a rename commits", B.field_commit(ctx))
local t2 = tree()
check("the sphere switch follows its new name", Spheres.editor_value(t2, "repos:papers") == true and Spheres.editor_value(t2, "repos:research") == nil)
check("a rename is written; its from mark goes; last follows", Spheres.find(t2, "papers") ~= nil and J.get(Spheres.find(t2, "papers"), "from") == nil and Spheres.editor_value(t2, "last") == "papers")
B.field_begin(ctx, "name-1")
TextEdit.set(B.S.field.buf, "Not Valid")
check("a name that is not valid stays in the field with why", not B.field_commit(ctx) and B.S.field.bad ~= nil)
B.S.field = nil
-- Remove and undo.
do
	local configured = tree()
	J.set(configured, "placements", J.obj())
	local placements = J.get(configured, "placements")
	J.set(placements, "/held", "dev")
	J.set(placements, "/reassigned", "dev")
	J.set(Spheres.find(configured, "papers"), "also_use", J.arr({ "dev" }))
	files[REG] = J.encode(configured)
	Store.forget()
end
B.act(ctx, nil, "bx-del", "1", function() return true end)
check("remove", Spheres.find(tree(), "dev") == nil and B.S.removed ~= nil)
check("remove clears inbound references", J.get(J.get(tree(), "placements"), "/held") == nil
	and #J.get(Spheres.find(tree(), "papers"), "also_use").items == 0)
do
	local newer = tree()
	J.set(J.get(newer, "placements"), "/reassigned", J.null)
	table.insert(J.get(Spheres.find(newer, "papers"), "also_use").items, "later")
	files[REG] = J.encode(newer)
end
B.act(ctx, nil, "bx-undo", nil, function() return true end)
check("undo puts it back where it was", J.get(J.get(tree(), "spheres").items[1], "name") == "dev")
check("undo restores references without replacing newer values",
	J.get(J.get(tree(), "placements"), "/held") == "dev" and J.get(J.get(tree(), "placements"), "/reassigned") == J.null
	and table.concat(J.get(Spheres.find(tree(), "papers"), "also_use").items, ",") == "dev,later")
check("a removed seed sphere stays removed after later writes", (function()
	B.act(ctx, nil, "bx-del", "1", function() return true end)
	B.act(ctx, nil, "bx-mode", "list", function() return true end)
	B.field_begin(ctx, "add")
	TextEdit.set(B.S.field.buf, "~/@pim")
	B.field_commit(ctx)
	return Spheres.find(tree(), "dev") == nil and Spheres.find(tree(), "pim") ~= nil
end)())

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
B.field_begin(ctx, "pattern")
TextEdit.set(B.S.field.buf, "~/@[^/]+")
check("⏎ on a pattern that passes writes it", B.field_commit(ctx))
local t3 = tree()
check("the pattern's folders become spheres marked from pattern; the pattern is stored", J.get(Spheres.find(t3, "dev"), "from") == "pattern" and J.get(Spheres.find(t3, "pim"), "from") == nil and Spheres.editor_value(t3, "pattern") == "~/@[^/]+", files[REG])
local pbody = page(ctx)
check("pattern mode: the pattern field's path names its editor", has_path(pbody, "pattern"))
check("pattern mode: the preview names each match", string.find(Fake.text(pbody), "Matches 3 folders", 1, true) ~= nil and #Fake.by_class(Fake.by_key(pbody, "m"), "ar-chip") == 3)

-- Repository discovery reads the sphere folders.
check("repository discovery reads every sphere's folders", B.layer_roots(nil, nil) == "/Users/u/@research:/Users/u/@pim:/Users/u/@dev", tostring(B.layer_roots(nil, nil)))

local opened
B.act(ctx, nil, "bx-start", nil, function(cwd, brief) opened = { cwd, brief } end)
check("Start opens the home composer with the shared file in its brief", opened[1] == HOME and string.find(opened[2], REG, 1, true) ~= nil)

-- Each roster has its own drafts, choice and undo (review of 29c966b).
do
	local other = ctx_of("~/@dev")
	B.field_begin(ctx, "add")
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
check("owner hand: no mode switch, no remove, no add line, Start still opens the composer", Fake.find(hbody, function(n) return Fake.act(n) == "bx-del=1" end) == nil and Fake.by_key(hbody, "bxf-add") == nil and Fake.act(Fake.by_key(hbody, "go")) == "bx-start" and Fake.find(hbody, function(n) return Fake.act(n) == "bx-mode=pattern" end) == nil)
B.act(ctx, nil, "bx-del", "1", function() return true end)
check("owner hand: an act changes nothing", files[REG] == before)
check("owner hand: its spheres are still spheres for the step", B.on(ctx) and B.making(ctx, sheet) ~= nil and Fake.by_key(B.making(ctx, sheet), "add") == nil)

-- A removal waits on the write, not on the registry edit inside the write.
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
	B.act(left, nil, "bx-del", "1", function() end)
	local writing = page(left)
	local mark = Fake.find(writing, function(n) return Fake.has_class(n, "ar-wait") end)
	check("only the pressed removal breathes until the writer answers", mark ~= nil and mark.p.title == "Removing sphere"
		and Fake.act(Fake.by_key(writing, "del")) == nil and Fake.by_key(writing, "undo") == nil
		and Fake.act(Fake.by_key(page(right), "del")) == "bx-del=1")
	local settle = finish :: any
	settle()
	local strip = Fake.by_class(page(left), "is-undo")[1]
	check("a successful write leaves the name and Undo", strip ~= nil and Fake.by_key(strip, "t").p.text == "pim"
		and Fake.find(strip, function(n) return Fake.act(n) == "bx-undo" end) ~= nil)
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
	local list = page()
	local row = Fake.by_key(list, "row-1011")
	local info = Fake.by_key(row, "info-retained-mapped")
	check("retained: Spheres row has one info icon after reading the file", info ~= nil and #Fake.all(row, function(n) return n.k == "icon" and n.p.name == "info" end) == 1)
	check("retained: reason is only behind info, not visible prose", info ~= nil
		and string.find(Fake.text(row), "no longer matches", 1, true) == nil)
	require("../lib/info").act(ctx.ui, "info", "retained:mapped")
	check("retained: info opens the reason beside its icon", string.find(Fake.text(Fake.by_key(Fake.by_key(page(), "row-1011"), "info-retained-mapped")), "other settings or folders", 1, true) ~= nil)
	require("../lib/info").act(ctx.ui, "info", "retained:mapped")
	check("retained: a manual row has no info reason", Fake.by_key(Fake.by_key(list, "row-1013"), "info-retained-mapped") == nil)
	B.act(ctx, nil, "bx-del", "1", function() return false end)
	check("retained: removing a sphere removes its reason", Spheres.editor_value(J.decode(files[REG]), "pattern-kept:mapped") == nil)
	B.act(ctx, nil, "bx-undo", nil, function() return false end)
	check("retained: undo restores the sphere and its reason", Spheres.find(J.decode(files[REG]), "mapped") ~= nil
		and Spheres.editor_value(J.decode(files[REG]), "pattern-kept:mapped") == true)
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
	check("retained: false metadata is not a reason", Fake.by_key(Fake.by_key(page(), "row-1013"), "retained") == nil)
	apply(function(t) Spheres.set_editor(t, "mode", "pattern"); return nil end)
	local false_pattern = page()
	check("retained: pattern mode ignores false metadata", Fake.by_key(false_pattern, "retained-manual") == nil
		and string.find(Fake.text(Fake.by_key(false_pattern, "others")), "manual", 1, true) ~= nil)
	apply(function(t) Spheres.set_editor(t, "mode", "list"); return nil end)
	B.act(ctx, nil, "bx-del", "3", function() return false end)
	B.act(ctx, nil, "bx-undo", nil, function() return false end)
	check("retained: undo preserves false metadata exactly", Spheres.editor_value(J.decode(files[REG]), "pattern-kept:manual") == false)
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
	B.act(ctx, nil, "bx-del", "1", function() return false end)
	B.act(ctx, nil, "bx-undo", nil, function() return false end)
	check("retained: undo of an ordinary sphere adds no reason", Spheres.find(J.decode(files[REG]), "renamed") ~= nil
		and Spheres.editor_value(J.decode(files[REG]), "pattern-kept:renamed") == nil)
	B.act(ctx, nil, "bx-del", "5", function() return false end)
	apply(function(t) return (select(2, Spheres.add(t, "~/replacement", HOME, "invalid-path"))) end)
	B.act(ctx, nil, "bx-undo", nil, function() return false end)
	tree = J.decode(files[REG])
	check("retained: refused undo does not give the replacement a reason", J.get(Spheres.find(tree, "invalid-path"), "projects_folder") == "~/replacement"
		and Spheres.editor_value(tree, "pattern-kept:invalid-path") == nil)
end

do
	files[REG] = [[{"version":2,"owner":"tools","spheres":[
		{"name":"dev","projects_folder":"~/@dev","auto_adds":[{"kind":"remote","value":"git.example/work/*"},{"kind":"folder","value":"~/shared","keep":7}]},
		{"name":"paper","also_use":["dev"]}
	],"placements":{"/work/chosen":"dev"},"editors":{"simul":{"seeded":1,"repos:dev":true}}}]]
	Store.forget()
	local ctx = ctx_of(nil)
	local body = page(ctx)
	local row = Fake.by_key(body, "row-1011")
	check("the projects folder and then the folder auto-add use separate fields",
		Fake.text(Fake.by_key(row, "bxf-path-1")):find("~/@dev", 1, true) ~= nil
		and Fake.text(Fake.by_key(row, "bxf-folder-1-2")):find("~/shared", 1, true) ~= nil
		and Fake.by_key(row, "bxf-folder-1-1") == nil)
	local function edit(id, value)
		B.field_begin(ctx, id)
		TextEdit.set(B.S.field.buf, value)
		assert(B.field_commit(ctx))
	end
	edit("path-1", "~/projects")
	edit("folder-1-2", "~/collaboration")
	edit("folder-1-0", "~/lab")
	local t = tree()
	local sphere = Spheres.find(t, "dev")
	local adds = J.get(sphere, "auto_adds").items
	check("folder edits preserve the remote and extra keys",
		J.get(sphere, "projects_folder") == "~/projects" and J.get(adds[1], "kind") == "remote"
		and J.get(adds[2], "value") == "~/collaboration" and J.number(J.get(adds[2], "keep")) == 7
		and J.get(adds[3], "kind") == "folder" and J.get(adds[3], "value") == "~/lab")
	edit("folder-1-2", "")
	adds = J.get(Spheres.find(tree(), "dev"), "auto_adds").items
	check("clearing a folder removes only that auto-add", #adds == 2 and J.get(adds[2], "value") == "~/lab")
	edit("name-1", "work")
	t = tree()
	check("renaming from Settings updates references in one write", J.get(J.get(t, "placements"), "/work/chosen") == "work"
		and J.get(Spheres.find(t, "paper"), "also_use").items[1] == "work" and Spheres.editor_value(t, "repos:work") == true)
	B.act(ctx, nil, "bx-del", "1", function() end)
	t = tree()
	check("deleting from Settings returns placements to Auto and drops references", J.get(J.get(t, "placements"), "/work/chosen") == nil
		and #J.get(Spheres.find(t, "paper"), "also_use").items == 0 and Spheres.editor_value(t, "repos:work") == nil)
end

for _, change in { "missing", "new duplicate", "new duplicate with changed fields" } do
	files[REG] = [[{"version":2,"owner":"tools","spheres":[{"name":"target"},{"name":"source","also_use":["target"]}]}]]
	Store.forget()
	local editor = ctx_of(nil)
	local notices = {}
	local test_io: any = io
	test_io.warn = function(message) table.insert(notices, message) end
	B.act(editor, nil, "bx-del", "1", function() end)
	local newer = tree()
	local rows = J.get(newer, "spheres").items
	if change == "missing" then
		assert(Spheres.rename(newer, "source", "replacement") == nil)
	else
		table.insert(rows, J.copy(rows[1]))
		table.insert(J.get(rows[1], "also_use").items, "later")
		if change == "new duplicate with changed fields" then J.set(rows[1], "projects_folder", "/later") end
	end
	files[REG] = J.encode(newer)
	B.act(editor, nil, "bx-undo", nil, function() end)
	local restored = tree()
	check("undo warns without modifying the wrong source: " .. change,
		Spheres.find(restored, "target") ~= nil and #notices == 1
		and string.find(notices[1], "no unique source", 1, true) ~= nil
		and J.equal(J.get(restored, "spheres").items[2], rows[1])
		and J.equal(J.get(restored, "spheres").items[3], rows[2]))
	test_io.warn = nil
end

T.done()
