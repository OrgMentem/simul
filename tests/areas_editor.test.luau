--!nonstrict
-- Run with: luau tests/areas_editor.test.luau
-- Settings › Areas and the new-project step's areas (lib/areas_editor.luau) on an
-- in-memory areas file and home folder: the pending seed, "+ folder", the projects folder
-- used last, renames, the read-only state, pattern mode over Radar's walk
-- (no hidden folder, no ~/Library, no repository's inside), the repos
-- layer's folders, and the agent button's prompt and command (no tools, the
-- walk in the prompt, ages by day).
local Fake = require("./helpers/fake_ui")
local U = require("../lib/ui")
local J = require("../lib/ojson")
local Areas = require("../lib/areas")
local Store = require("../lib/areas_file")
local B = require("../lib/areas_editor")
local Agent = require("../lib/areas_agent")
local Walk = require("../lib/walk")
local TextEdit = require("../lib/textedit")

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

local HOME = "/Users/u"
local REG = "/tmp/xdg/agent-areas/areas.json"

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

-- No areas file, AGENT_RADAR_ROOTS=~/@dev: the step shows it as a pending projects folder.
local ctx = ctx_of("~/@dev")
local sheet: any = { kind = "new", step = 1, naming = true, filter = { text = "", cursor = 0 }, form = { cwd = "", prompt = { text = "", cursor = 0 } } }
B.begin(ctx.ui)
TextEdit.set(sheet.filter, "My App")
local r = B.resolve(ctx, sheet)
check("no areas file: the older folder is a projects folder, pending", B.on(ctx) and B.view(ctx).pending.dev == true and r.area ~= nil and r.area.name == "dev")
check("a plain name goes under the chosen projects folder", r.cwd == "~/@dev/my-app", tostring(r.cwd))
local making = B.making(ctx, sheet)
check("the step shows the areas as pills, the chosen one on, and + folder", making ~= nil and Fake.has_class(Fake.by_key(making, "b1") :: any, "is-on") and Fake.by_key(making, "add") ~= nil and string.find(Fake.text(making), "~/@dev/my-app", 1, true) ~= nil)
check("viewing writes nothing", files[REG] == nil and runs == 0)

-- "+ folder": the name field takes a path; ⏎ adds it (with the seed) and chooses it.
B.S.adding = true
TextEdit.set(sheet.filter, "~/@research")
local how = B.finish(ctx, sheet)
local t1 = tree()
check("+ folder: ⏎ writes the areas file with the seed, the marker and the new projects folder", how == "stay" and t1 ~= nil and Areas.find(t1, "dev") ~= nil and Areas.find(t1, "research") ~= nil and Areas.editor_value(t1, "seeded") == 1)
check("+ folder: the new projects folder is chosen", B.S.sel == "research" and not B.S.adding)
TextEdit.set(sheet.filter, "Site")
local how2, root = B.finish(ctx, sheet)
check("⏎ on a name: the message step in the chosen projects folder", how2 == "message" and root == "~/@research" and sheet.bx_base == "research")
sheet.form.fresh = { kind = "project", name = "Site", cwd = "~/@research/site", git = true }
B.started(ctx, sheet)
check("a start makes that projects folder the one used last", Areas.editor_value(tree(), "last") == "research")
B.begin(ctx.ui)
TextEdit.set(sheet.filter, "x")
check("the next new project starts in the projects folder used last", B.resolve(ctx, sheet).area.name == "research")
check("⇥ goes to the next projects folder", B.next_area(ctx, 1) and B.resolve(ctx, sheet).area.name == "dev")
check("a typed path is used as typed", (function()
	TextEdit.set(sheet.filter, "/srv/x")
	return B.resolve(ctx, sheet).cwd == "/srv/x"
end)())
check("the home folder and / are never a projects folder", B.valid_path("~") == nil and B.valid_path("/") == nil and B.valid_path("~/@x/../y") == nil and B.valid_path("~/code/") == "~/code")

-- Settings › Areas, list mode.
local body = page(ctx)
check("list mode: a line per area with its name and projects folder fields", Fake.by_key(body, "bxf-name-1") ~= nil and Fake.by_key(body, "bxf-path-2") ~= nil and string.find(Fake.text(body), "~/@research", 1, true) ~= nil)
check("list mode: the projects folder used last is marked", string.find(Fake.text(body), "last used", 1, true) ~= nil)
check("list mode: move, remove and the add line", Fake.find(body, function(n) return Fake.act(n) == "bx-del=1" end) ~= nil and Fake.by_key(body, "bxf-add") ~= nil)
local function has_path(tree: any, id: string): boolean
	local full = B.field_path(id)
	local rest = string.match(full, "%.inner%.(row%-.*)$")
	return Fake.path(tree, "body." .. rest) ~= nil
end
check("each field's path names its editor in the page", has_path(body, "name-1") and has_path(body, "path-2") and has_path(body, "add") and has_path(body, "describe"))
check("the field paths are the rows' editors", B.field_path("name-2") == "layer.scrim.sheet.content.body.inner.row-1012.r.pair.bxf-name-2.editor" and B.field_path("describe") == "layer.scrim.sheet.content.body.inner.row-1003.r.a.bxf-describe.editor")
-- Rename: the from mark goes, and `last` follows.
B.field_begin(ctx, "name-2")
TextEdit.set(B.S.field.buf, "papers")
check("a rename commits", B.field_commit(ctx))
local t2 = tree()
check("a rename is written; its from mark goes; last follows", Areas.find(t2, "papers") ~= nil and J.get(Areas.find(t2, "papers"), "from") == nil and Areas.editor_value(t2, "last") == "papers")
B.field_begin(ctx, "name-1")
TextEdit.set(B.S.field.buf, "Not Valid")
check("a name that is not valid stays in the field with why", not B.field_commit(ctx) and B.S.field.bad ~= nil)
B.S.field = nil
-- Remove and undo.
B.act(ctx, nil, "bx-del", "1", function() return true end)
check("remove", Areas.find(tree(), "dev") == nil and B.S.removed ~= nil)
B.act(ctx, nil, "bx-undo", nil, function() return true end)
check("undo puts it back where it was", J.get(J.get(tree(), "areas").items[1], "name") == "dev")
check("a removed seed area stays removed after later writes", (function()
	B.act(ctx, nil, "bx-del", "1", function() return true end)
	B.act(ctx, nil, "bx-mode", "list", function() return true end)
	B.field_begin(ctx, "add")
	TextEdit.set(B.S.field.buf, "~/@pim")
	B.field_commit(ctx)
	return Areas.find(tree(), "dev") == nil and Areas.find(tree(), "pim") ~= nil
end)())

-- Pattern mode over Radar's walk.
local walk = B.walk(true)
local names: { string } = {}
for _, f in walk.folders do
	table.insert(names, Areas.short(f.path, HOME))
end
local listed = table.concat(names, " ")
check("the walk leaves out hidden folders, ~/Library and node_modules", string.find(listed, ".ssh", 1, true) == nil and string.find(listed, "Library", 1, true) == nil and string.find(listed, "node_modules", 1, true) == nil and string.find(listed, ".omp", 1, true) == nil, listed)
check("the walk does not go into a git repository", string.find(listed, "~/@dev/alpha", 1, true) ~= nil and string.find(listed, "alpha/src", 1, true) == nil, listed)
check("the walk counts omp sessions by folder, the newest by day", walk.by_path["/Users/u/@dev/alpha"].sessions == 2 and walk.by_path["/Users/u/@dev/alpha"].newest == "2026-11-10")
local c = B.check(ctx, "~/@[^/]+", walk)
check("a pattern matches folders, never a repository", c.ok and table.concat(c.matches, ",") == "~/@dev,~/@pim,~/@research", table.concat(c.matches, ","))
check("a pattern that matches only repositories is refused", not B.check(ctx, "~/@dev/[^/]+", walk).ok)
check("glob syntax is refused with why", string.find(B.check(ctx, "~/@{dev,pim}", walk).error or "", "{ }", 1, true) ~= nil)
check("a pattern that matches ~ itself skips it", (function()
	local cc = B.check(ctx, "~(/@dev)?", walk)
	return cc.ok and table.concat(cc.matches, ",") == "~/@dev"
end)())
B.act(ctx, nil, "bx-mode", "pattern", function() return true end)
check("the mode is written to editors.agent-radar", Areas.editor_value(tree(), "mode") == "pattern" and B.view(ctx).mode == "pattern")
B.field_begin(ctx, "pattern")
TextEdit.set(B.S.field.buf, "~/@[^/]+")
check("⏎ on a pattern that passes writes it", B.field_commit(ctx))
local t3 = tree()
check("the pattern's folders become areas marked from pattern; the pattern is stored", J.get(Areas.find(t3, "dev"), "from") == "pattern" and J.get(Areas.find(t3, "pim"), "from") == nil and Areas.editor_value(t3, "pattern") == "~/@[^/]+", files[REG])
local pbody = page(ctx)
check("pattern mode: the pattern field's path names its editor", has_path(pbody, "pattern"))
check("pattern mode: the preview names each match", string.find(Fake.text(pbody), "valid: 3 folders", 1, true) ~= nil and #Fake.by_class(Fake.by_key(pbody, "m"), "ar-chip") == 3)

-- The repos layer reads every projects folder.
check("the repos layer reads every area's folders", B.layer_roots(nil, nil) == "/Users/u/@research:/Users/u/@pim:/Users/u/@dev", tostring(B.layer_roots(nil, nil)))

-- The agent's prompt and command.
local prompt = B.prompt(ctx, "list", nil)
check("the prompt carries the walk, repositories marked, sessions by day", string.find(prompt, "~/@dev: alpha* [2, 2026-11-10], beta*", 1, true) ~= nil, prompt)
local lines = table.concat((Agent.walk_lines(walk)), "\n")
check("the prompt names no hidden file or folder and nothing in ~/Library", string.find(prompt, ".ssh", 1, true) == nil and string.find(prompt, "zsh_history", 1, true) == nil and string.find(prompt, "Caches", 1, true) == nil and string.find(lines, "Library", 1, true) == nil and string.find(prompt, ".omp", 1, true) == nil, lines)
check("the prompt has no relative age (it stays the same all day)", string.find(prompt, " ago", 1, true) == nil and string.find(prompt, "just now", 1, true) == nil)
check("the prompt says the agent has no tools", string.find(prompt, "You have no tools", 1, true) ~= nil)
check("the prompt totals the folders that hold projects", string.find(prompt, "- ~/@dev: 2 projects, 2 omp sessions, newest started 2026-11-10", 1, true) ~= nil, prompt)
local argv = table.concat(Agent.argv("/p/tools/areas-agent.sh", "/d/bases-agent", "/d/1.pid", "/d/p.md", "hi"), " ")
check("the run has no tools, no extensions, skills, rules or context files", string.find(argv, "--no-tools --no-extensions --no-skills --no-rules --no-context-files", 1, true) ~= nil and string.find(argv, "--tools", 1, true) == nil)
check("the run asks for every approval and starts in an empty folder of Radar's", string.find(argv, "--approval-mode always-ask", 1, true) ~= nil and string.find(argv, "--cwd /d/bases-agent/cwd", 1, true) ~= nil and string.find(argv, "--allow-home", 1, true) == nil)
check("the overlay makes every folder restricted, memory and autolearn off", string.find(Agent.OVERLAY, "restrictedFolders:\n    - /", 1, true) ~= nil and string.find(Agent.OVERLAY, 'backend: "off"', 1, true) ~= nil)
check("the run is capped", string.find(argv, "--max-time 120 --max-cost 0.25", 1, true) ~= nil)
local pane = Agent.pane_command("/opt/homebrew/bin/omp", "/d/bases-agent", "01a1-x", "/d/p.md")
check("the pane resumes the session with write only, asking first", string.find(pane, "--resume '01a1-x'", 1, true) ~= nil and string.find(pane, "--tools write", 1, true) ~= nil and string.find(pane, "--approval-mode always-ask", 1, true) ~= nil)
check("a session id is checked before it goes in a command", Agent.safe_id("01a1ce8e-c688") and not Agent.safe_id("x; rm -rf ~") and not Agent.safe_id(nil))
local stream = table.concat({
	'{"type":"session","version":3,"id":"01a1-s","cwd":"/d"}',
	'{"type":"message_end","message":{"role":"assistant","model":"m","stopReason":"stop","usage":{"cost":{"total":0.11}},"requestControls":{"tools":{"active":[]}},"content":[{"type":"text","text":"{\\"mode\\":\\"list\\",\\"list\\":[\\"~/@dev\\"],\\"why\\":\\"w\\"}"}]}}',
}, "\n")
local function decode(text: string): any
	return require("./helpers/json").decode(text)
end
local st = Agent.read_stream(stream, decode)
check("the json stream gives the session, cost, tools offered and the reply", st.session == "01a1-s" and math.abs(st.cost - 0.11) < 1e-9 and type(st.offered) == "table" and #st.offered == 0 and Agent.parse(st.text, decode).list[1] == "~/@dev")

-- "put the old list back" undoes only the reply's own changes: a area or a
-- key another tool wrote after the reply stays (review of 29c966b).
do
	local function names(): string
		local out = {}
		for _, node in J.get(tree(), "areas").items do
			table.insert(out, J.get(node, "name"))
		end
		return table.concat(out, ",")
	end
	local before = names()
	local mode_before = Areas.editor_value(tree(), "mode")
	check("a list reply applies", B.apply(ctx, { mode = "list", list = { "~/@newone", "~/@pim" }, why = "w" }) == nil)
	check("the reply's folders come first, the new one added, mode list", string.sub(names(), 1, 11) == "newone,pim," and Areas.editor_value(tree(), "mode") == "list", names())
	-- Another tool writes after the reply.
	local t = tree()
	Areas.add(t, "~/@other", HOME)
	J.set(Areas.find(t, "other"), "allow", J.arr({ "g" }))
	J.set(Areas.find(t, "pim"), "deny", J.arr({ "l" }))
	files[REG] = J.encode(t)
	Store.forget()
	B.act(ctx, nil, "bx-restore", nil, function() return true end)
	local after = tree()
	check("restore: the area the reply added goes", Areas.find(after, "newone") == nil)
	check("restore: another tool's area and keys stay", Areas.find(after, "other") ~= nil and J.get(Areas.find(after, "other"), "allow") ~= nil and J.get(Areas.find(after, "pim"), "deny") ~= nil, files[REG])
	check("restore: the old areas are back in their order, the mode too", names() == before .. ",other" and Areas.editor_value(after, "mode") == mode_before, names())
end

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

-- The user's text cannot become an option or a file mention (review of 29c966b).
do
	local args = Agent.argv("/p/s.sh", "/d", "/d/1.pid", "/d/p.md", "@~/.ssh/id_ed25519")
	check("the argv has -- right before the user's text", args[#args - 1] == "--")
	check("a leading @ gets a word joiner, so omp reads no file", args[#args] == Agent.WORD_JOINER .. "@~/.ssh/id_ed25519")
	local dash = Agent.argv("/p/s.sh", "/d", "/d/1.pid", "/d/p.md", "--help me")
	check("a text that starts with - comes after --", dash[#dash - 1] == "--" and dash[#dash] == "--help me")
	check("an @ inside a word stays as typed; one after a space or a bracket gets the joiner", Agent.user_text("~/@dev and (@x) a@b") == "~/@dev and (" .. Agent.WORD_JOINER .. "@x) a@b")
end

-- owner hand: read only, says why, offers no change.
files[REG] = '{\n  "version": 1,\n  "owner": "hand",\n  "areas": [\n    { "name": "pim", "paths": ["~/@pim"] }\n  ]\n}\n'
Store.forget()
local before = files[REG]
local hbody = page(ctx)
check("owner hand: the page says read only and why", string.find(Fake.text(hbody), "read only", 1, true) ~= nil and string.find(Fake.text(hbody), "hand", 1, true) ~= nil)
check("owner hand: no mode switch, no remove, no add line, no agent", Fake.find(hbody, function(n) return Fake.act(n) == "bx-del=1" end) == nil and Fake.by_key(hbody, "bxf-add") == nil and Fake.by_key(hbody, "go") == nil and Fake.find(hbody, function(n) return Fake.act(n) == "bx-mode=pattern" end) == nil)
B.act(ctx, nil, "bx-del", "1", function() return true end)
check("owner hand: an act changes nothing", files[REG] == before)
check("owner hand: its areas are still areas for the step", B.on(ctx) and B.making(ctx, sheet) ~= nil and Fake.by_key(B.making(ctx, sheet), "add") == nil)

if failures > 0 then
	print(failures .. " failed")
end
