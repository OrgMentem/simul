--!nonstrict
-- The shared file, membership and seed cases.
local J = require("../lib/ojson")
local Spheres = require("../lib/spheres")
local F = require("./fixtures/spheres/fixtures")

local T = require("./helpers/check")
local check = T.check

do
	local policy = Spheres.read('{"version":2,"spheres":[],"lists":{"one":{"items":["rule:exact","rule:glob*"]}}}')
	check("the spheres file reads exact rule stems", policy.lists.one.items[1] == "rule:exact")
	check("the spheres file reports a wildcard rule stem", #policy.problems == 1 and policy.problems[1].code == "exact_item_wildcard")
end

do
	local reg = Spheres.read([[{"version":2,"spheres":[],"lists":{"L":{"items":["tool:edit"]}},"projects":{
		"~/app":{"bundles":["~/tools/./","/u/tools","relative","~","/shared//a/../b"]},
		"/link":{"deny":["L"],"bundles":["~/extra"]},
		"/private":{"deny":["L"],"bundles":[]}
	}}]], "/u")
	local app = reg.projects[1]
	check("a project with no deny keeps its ordered bundle paths once", app.folder == "/u/app"
		and #app.deny == 0 and table.concat(app.bundles, ",") == "/u/tools,/shared/b")
	local canon = Spheres.canonical(reg, function(path) return if path == "/link" then "/real" else path end)
	local linked = canon.projects[2]
	check("a canonical project keeps both its bundles and its deny", linked.folder == "/real"
		and linked.deny[1] == "L" and linked.bundles[1] == "/u/extra" and reg.projects[2].folder == "/link")
	check("a deny alone has no bundle field", canon.projects[3].bundles == nil and canon.projects[3].deny[1] == "L")
end

local function plain(v: any): any
	if type(v) ~= "table" or v == J.null then
		return if v == J.null then "null" else v
	elseif v.t == "n" then
		return tonumber(v.raw)
	elseif v.t == "a" then
		local out = {}
		for _, item in v.items do
			table.insert(out, plain(item))
		end
		return out
	end
	local out = {}
	for _, k in v.keys do
		out[k] = plain(v.map[k])
	end
	return out
end

local function list_text(list: { string }): string
	return "[" .. table.concat(list, ",") .. "]"
end

local function same_list(a: { string }, b: any): boolean
	return list_text(a) == list_text(plain(b))
end

-- ojson: order, null, empty containers and number text round-trip.
do
	local text = '{\n  "b": 1.50,\n  "a": null,\n  "o": {},\n  "l": [],\n  "s": "x\\"y\\u00e9\\n",\n  "n": [true, false, -0.5e3]\n}\n'
	local v = J.decode(text)
	check("ojson keeps the key order", v ~= nil and table.concat(v.keys, ",") == "b,a,o,l,s,n")
	local out = J.encode(v)
	local again = J.decode(out)
	check("ojson round-trips the value", again ~= nil and J.equal(v, again))
	check("ojson keeps null members, empty {} and [] and the number's text", string.find(out, '"a": null', 1, true) ~= nil and string.find(out, '"o": {}', 1, true) ~= nil and string.find(out, '"l": []', 1, true) ~= nil and string.find(out, '"b": 1.50', 1, true) ~= nil, out)
	check("ojson writes two-space indents and a final newline", string.sub(out, 1, 6) == '{\n  "b' and string.sub(out, -2) == "}\n")
	check("ojson refuses trailing text", J.decode('{"a":1} x') == nil)
	check("ojson refuses a trailing comma", J.decode('[1,]') == nil)
	check("ojson refuses a leading zero", J.decode('[01]') == nil)
	-- \u escapes as other programs write them (Python's json.dump writes a
	-- character above U+FFFF as a surrogate pair), and refusals with a reason.
	check("ojson joins a surrogate pair", J.decode('"\\ud83d\\ude00"') == "😀")
	local pair = J.decode('{"n":"\\ud83d\\ude00x"}')
	local pair_back = if pair ~= nil then J.decode(J.encode(pair)) else nil
	check("ojson writes a joined pair back as the character", pair_back ~= nil and J.get(pair_back, "n") == "😀x")
	check("ojson takes a high surrogate with no low one as U+FFFD", J.decode('"\\ud83dx"') == "\u{FFFD}x" and J.decode('"\\ud83d\\u0041"') == "\u{FFFD}A")
	check("ojson takes a lone low surrogate as U+FFFD, valid UTF-8", J.decode('"\\ude00"') == "\u{FFFD}" and utf8.len(J.decode('"\\ud83d"') :: string) == 1)
	-- In a key a lone surrogate is refused: as U+FFFD it would merge with a key that is U+FFFD.
	local key_v, key_why = J.decode('{"\\ud800":1,"\\ufffd":2}')
	check("ojson refuses a lone surrogate in a key, so no member is lost", key_v == nil and key_why ~= nil and string.find(key_why, "lone surrogate in a key", 1, true) ~= nil, tostring(key_why))
	local pair_key = J.decode('{"\\ud83d\\ude00":1,"\\ufffd":2}')
	check("ojson keeps a key that is a surrogate pair and a key that is U+FFFD apart", pair_key ~= nil and #pair_key.keys == 2)
	for _, case in { { '"\\u12"', "bad \\u escape" }, { '"\\q"', "bad escape" }, { '"abc', "no end" }, { '"a\tb"', "control character" } } do
		local v, why = J.decode(case[1])
		check("ojson refuses " .. string.format("%q", case[1]) .. " with its reason", v == nil and why ~= nil and string.find(why, case[2], 1, true) ~= nil, tostring(why))
	end
end

local function text(raw)
	return if raw == J.null then nil elseif type(raw) == "string" then raw else J.encode(raw)
end

local function cases(file)
	return J.get(J.decode(F[file]), "cases").items
end

local function object(fields)
	local out = J.obj()
	local names = {}
	for key in fields do table.insert(names, key) end
	table.sort(names)
	for _, key in names do
		local value = fields[key]
		J.set(out, key, if type(value) == "number" then J.num(value) else value)
	end
	return out
end

local function records(list, build)
	local out = {}
	for _, value in list do table.insert(out, build(value)) end
	return J.arr(out)
end

local function unordered(got, want)
	if #got.items ~= #want.items then return false end
	local used = {}
	for _, value in got.items do
		local i = nil
		for k, expected in want.items do
			if not used[k] and J.equal(value, expected) then i = k; break end
		end
		if i == nil then return false end
		used[i] = true
	end
	return true
end

local function parsed(reg, home)
	if not reg.present then return J.null end
	local lists = {}
	for name, list in reg.lists do
		lists[name] = object({ restricted = list.restricted, items = J.arr(list.items) })
	end
	local spheres = records(reg.spheres, function(sphere)
		return object({ name = sphere.name, projects_folder = Spheres.projects_folder(sphere, home) or J.null,
			auto_adds = records(sphere.auto_adds, object), modes = J.arr(sphere.modes),
			also_use = J.arr(sphere.also_use), bundles = J.arr(sphere.bundles),
			allow = J.arr(sphere.allow), deny = J.arr(sphere.deny), settings = sphere.settings, from = sphere.from or J.null })
	end)
	return object({ owner = reg.owner, spheres = spheres, lists = object(lists), placements = object(reg.placements) })
end

for _, case in cases("spheres-file") do
	local home, input = J.get(case, "home"), text(J.get(case, "file"))
	local reg = Spheres.read(input, home, J.get(case, "read_error"))
	local want = J.get(case, "expect")
	local name = J.get(case, "name")
	local got = parsed(reg, home)
	local problems = records(reg.problems, object)
	check("file: " .. name, reg.state == J.get(want, "state") and J.equal(got, J.get(want, "parsed"))
		and unordered(problems, J.get(want, "problems")), J.encode(object({ parsed = got, problems = problems })))
	local patch = J.get(case, "editor_patch")
	if J.is_obj(patch) then
		assert(J.get(patch, "id") == Spheres.EDITOR)
		local expected = J.get(want, "write")
		local tree = reg.tree
		local writable = Spheres.writable(input, reg)
		if writable then
			tree = tree or Spheres.fresh()
			local values = J.get(patch, "values")
			for _, key in values.keys do Spheres.set_editor(tree, key, J.get(values, key)) end
		end
		check("editor: " .. name, (if writable then "written" else "owner_hand") == J.get(expected, "result")
			and J.equal(tree, J.get(expected, "file")), J.encode(tree))
	end
end

for _, case in cases("membership") do
	local home = J.get(case, "home")
	local reg = Spheres.read(text(J.get(case, "file")), home)
	for _, query in J.get(case, "queries").items do
		local facts = plain(J.get(query, "project"))
		if facts.kata_project == "null" then facts.kata_project = nil end
		local got = Spheres.which(facts, reg, home)
		local matches = records(got.holding, function(hit)
			return object({ sphere = hit.sphere, rank = hit.rank })
		end)
		local want = J.get(query, "expect")
		check("membership: " .. J.get(query, "name"), J.equal(matches, J.get(want, "holding"))
			and (got.display or J.null) == J.get(want, "display"), J.encode(matches))
	end
end

do
	local reg = Spheres.read([[{"version":2,"spheres":[
		{"name":"primary","projects_folder":"/primary"},
		{"name":"remote","auto_adds":[{"kind":"remote","value":"github.com/Acme/*"}]},
		{"name":"marked","auto_adds":[{"kind":"marker","value":"docs/mkdocs.yml"}]},
		{"name":"kata","auto_adds":[{"kind":"marker","value":"kata:tools"}]}],
		"placements":{"/primary":"remote"}}]], "/u")
	local files = {
		["/linked/.git"] = "gitdir: ../primary/.git/worktrees/linked\n",
		["/primary/.git/worktrees/linked/commondir"] = "../..\n",
		["/primary/.git/config"] = '  [REMOTE "one"]\n URL = "https://github.com/Acme/Tools.git" # a comment\n url = git@github.com:Acme/Other\n [core]\n url = ignore\n',
		["/linked/docs/mkdocs.yml"] = "",
		["/linked/.kata.toml"] = "[other]\nname = 'wrong'\n[ project ]\nname = 'tools' # right\n",
	}
	local read = {}
	local fs = {
		exists = function(path) return files[path] ~= nil end,
		read = function(path) read[path] = (read[path] or 0) + 1; return assert(files[path], path) end,
	}
	local roots = {}
	local a = Spheres.project_facts("/linked/src", nil, fs, reg, roots)
	local b = Spheres.project_facts("/linked/test", nil, fs, reg, roots)
	check("linked checkout: active markers, common config and primary anchor", a.anchors[2] == "/primary/src"
		and a.project_keys[2] == "/primary" and a.kata_project == "tools" and a.root_entries[1] == "docs/mkdocs.yml"
		and #a.remotes == 2 and a.remotes[2] == "git@github.com:Acme/Other")
	check("linked checkout: project facts are shared across subfolders", b.anchors[2] == "/primary/test"
		and read["/primary/.git/config"] == 1 and read["/linked/.kata.toml"] == 1)
	local which = Spheres.which(a, reg, "/u")
	check("linked checkout: display comes from root placement, with all holding spheres", which.display == "remote"
		and table.concat(which.spheres, ",") == "remote,primary,marked,kata")
	local outside = Spheres.project_facts("/linked/src", nil, fs, reg, {}, function() return "/outside/mkdocs.yml" end)
	check("a marker link outside the checkout does not match", #outside.root_entries == 0)
end

for _, case in cases("ovnfs") do
	local sources = Spheres.ovnfs_sources(text(J.get(case, "state")))
	for _, query in J.get(case, "queries").items do
		local got = Spheres.ovnfs_source(J.get(query, "path"), J.get(case, "mount"), sources)
		check("ovnfs: " .. J.get(query, "name"), (got or J.null) == J.get(query, "source"), tostring(got))
		-- Tern's decoder gives plain tables.
		local bare = Spheres.ovnfs_sources(text(J.get(case, "state")), function(body) return plain(J.decode(body)) end)
		got = Spheres.ovnfs_source(J.get(query, "path"), J.get(case, "mount"), bare)
		check("ovnfs, plain tables: " .. J.get(query, "name"), (got or J.null) == J.get(query, "source"), tostring(got))
	end
end

do
	local files = {
		["/u/checkouts/fix/.git"] = "gitdir: /u/.local/state/ovnfs/git/fix\n",
		["/u/linked"] = "", ["/u/linked/.git"] = "gitdir: /u/work/app/.git/worktrees/linked\n",
		["/u/work/app/.git/worktrees/linked/commondir"] = "../..\n",
		["/u/work/app/.git"] = "", ["/u/work/notes"] = "", ["/u/checkouts/notes"] = "",
	}
	local function state(source)
		files["/u/.local/state/ovnfs/state.json"] = '{"bases":[{"id":"b","dir":"' .. source .. '"},{"id":"n","dir":"/u/work/notes"}],'
			.. '"checkouts":[{"name":"fix","base":"b"},{"name":"notes","base":"n"}]}'
	end
	local reads = 0
	local fs = {
		exists = function(path) return files[path] ~= nil end,
		read = function(path)
			if string.find(path, "state.json", 1, true) then reads += 1 end
			return assert(files[path], path)
		end,
	}
	local reg = Spheres.read('{"version":2,"spheres":[{"name":"work","projects_folder":"~/work"}]}', "/u")
	local function at(path, roots) return Spheres.project_facts(path, nil, fs, reg, roots) end
	local function shape(facts) return table.concat(facts.anchors, " ") .. " | " .. table.concat(facts.project_keys, " ") end
	check("an ovnfs checkout without a state is an ordinary folder", shape(at("/u/checkouts/fix/src")) == "/u/checkouts/fix/src | /u/checkouts/fix")
	state("/u/linked")
	local roots = {}
	reads = 0
	local fix = at("/u/checkouts/fix/src", roots)
	check("an ovnfs checkout takes its source folder and that folder's primary checkout",
		shape(fix) == "/u/checkouts/fix/src /u/linked/src /u/work/app/src | /u/checkouts/fix /u/linked /u/work/app", shape(fix))
	check("an ovnfs checkout is in its source folder's sphere", Spheres.which(fix, reg, "/u").display == "work")
	local notes = at("/u/checkouts/notes/a", roots)
	check("an ovnfs checkout without Git takes its source folder", shape(notes) == "/u/checkouts/notes/a /u/work/notes/a | /u/checkouts/notes/a /u/work/notes/a", shape(notes))
	check("one poll reads the ovnfs state once", reads == 1, tostring(reads))
	files["/u/.git"] = ""
	local above = at("/u/checkouts/notes")
	check("an ovnfs checkout without Git keeps its source when a repository holds the mount",
		shape(above) == "/u/checkouts/notes /u/work/notes | /u" and Spheres.which(above, reg, "/u").display == "work", shape(above))
	files["/u/.git"], files["/u/checkouts/.git"] = nil, ""
	above = at("/u/checkouts/notes")
	check("the source is its own project when a repository holds only the mount",
		shape(above) == "/u/checkouts/notes /u/work/notes | /u/checkouts /u/work/notes", shape(above))
	files["/u/checkouts/.git"] = nil
	files["/u/checkouts/fix/wt/.git"] = files["/u/linked/.git"]
	files["/u/work/app"] = ""
	files["/u/work/app/wt"], files["/u/work/app/wt/.git"] = "", files["/u/linked/.git"]
	state("/u/work/app")
	local inner = at("/u/checkouts/fix/wt")
	check("a worktree copied inside a checkout names its own source before the primary checkout",
		table.concat(inner.project_keys, " ") == "/u/checkouts/fix/wt /u/work/app/wt /u/work/app", shape(inner))
	do
		-- Facts from files that lib/mount_fs.luau has not read yet are not kept for the next folder.
		local unread = { misses = 0, exists = fs.exists }
		unread.read = function(path)
			if path == "/u/checkouts/fix/.git" then unread.misses += 1; error("not read yet") end
			return fs.read(path)
		end
		local kept = {}
		Spheres.project_facts("/u/checkouts/fix", nil, unread, reg, kept)
		check("root facts of an unread checkout are not kept", next(kept) == nil)
		unread.read = fs.read
		Spheres.project_facts("/u/checkouts/fix", nil, unread, reg, kept)
		check("and are kept once it is read", kept["/u/checkouts/fix"] ~= nil)
		local forgot = {}
		unread.forget = function(path) forgot[path] = true end
		state("/u/work/app")
		Spheres.project_facts("/u/checkouts/fix", nil, unread, reg, {})
		table.clear(forgot)
		state("/u/linked")
		Spheres.project_facts("/u/checkouts/fix", nil, unread, reg, {})
		check("a checkout name with another source is read again, the others are not", forgot["/u/checkouts/fix"] and not forgot["/u/checkouts/notes"])
	end
	state("/u/gone")
	check("a checkout whose source folder is gone is an ordinary folder", shape(at("/u/checkouts/fix")) == "/u/checkouts/fix | /u/checkouts/fix")
end

for _, source in { '[ project ]\n"name" = "example"', "[project]\n'name' = 'example'",
	[[[project]
"\u006e\U00000061me" = "example"]] } do
	check("a quoted TOML project name key matches: " .. string.match(source, "[^\n]+$"),
		Spheres.kata_project(source) == "example")
end

for _, case in cases("seed") do
	local start = J.get(case, "start")
	local tree = if start == J.null then nil else start
	local home = J.get(case, "home")
	local outcome = "unchanged"
	for _, step in J.get(case, "steps").items do
		local next_tree = Spheres.merge(tree, J.get(step, "entries").items, J.get(step, "source"), home)
		if next_tree == nil then outcome = "owner_hand"
		elseif not J.equal(next_tree, tree) then outcome = "written"; tree = next_tree end
	end
	local expected = J.get(case, "expect")
	local function ordered(t)
		local copy = J.copy(t)
		table.sort(J.get(copy, "spheres").items, function(a, b) return J.get(a, "name") < J.get(b, "name") end)
		return copy
	end
	check("seed: " .. J.get(case, "name"), outcome == J.get(expected, "result")
		and J.equal(ordered(tree), ordered(J.get(expected, "file"))), J.encode(tree))
end

do
	local tree = J.decode('{"version":2,"owner":"tools","spheres":[{"name":"dev","projects_folder":"~/dev","auto_adds":"~/kept"}]}')
	local merged = Spheres.merge(tree, { J.decode('{"name":"dev","projects_folder":"~/dev","auto_adds":[{"kind":"folder","value":"~/x"}]}') }, "seed", "/Users/u")
	check("seed keeps auto_adds that are not a list", J.get(Spheres.find(merged, "dev"), "auto_adds") == "~/kept")
end

do
	local shared = J.decode(F["scanners"])
	for _, case in J.get(shared, "kata").items do
		local source, want = J.get(case, "text"), J.get(case, "luau")
		if want == nil then want = J.get(case, "name") end
		if want == J.null then want = nil end
		check("kata name: " .. J.quote(source), Spheres.kata_project(source) == want, tostring(Spheres.kata_project(source)))
	end
	for _, case in J.get(shared, "git").items do
		local source = J.get(case, "text")
		check("git remotes: " .. J.quote(source), table.concat(Spheres.git_remotes(source), "|") == table.concat(J.get(case, "urls").items, "|"))
	end
	-- As `git config` reads it: a `#` inside quotes is no comment, so the line goes on.
	check("git remotes: a quoted # does not end a continued line", table.concat(Spheres.git_remotes('[remote "o"]\n url = "https://h/a#b\\\nc"'), "|") == "https://h/a#bc")
end

-- The editor's changes keep what it does not own.
do
	local home = "/Users/u"
	local text = '{\n  "version": 2,\n  "owner": "tools",\n  "x-top": { "keep": [1, null] },\n  "spheres": [\n    { "name": "dev", "projects_folder": "~/@dev", "auto_adds": [{ "kind": "folder", "value": "~/code" }], "allow": ["g"], "x-note": null },\n    { "name": "pim", "projects_folder": "~/@pim", "from": "seed" }\n  ],\n  "editors": { "other": { "k": 1 } }\n}\n'
	local tree = J.decode(text)
	check("rename removes the from mark", Spheres.rename(tree, "pim", "notes") == nil and J.get(Spheres.find(tree, "notes"), "from") == nil)
	check("rename refuses a taken name", Spheres.rename(tree, "notes", "dev") ~= nil)
	check("rename refuses a name that is not valid", Spheres.rename(tree, "notes", "Not Valid") ~= nil)
	check("set_projects_folder leaves the folder auto-add in place", Spheres.set_projects_folder(tree, "dev", "~/@devel", home) == nil
		and J.get(Spheres.find(tree, "dev"), "projects_folder") == "~/@devel"
		and J.get(J.get(Spheres.find(tree, "dev"), "auto_adds").items[1], "value") == "~/code")
	local added = Spheres.add(tree, "~/@research", home)
	check("add names a sphere after its folder", added == "research")
	check("add refuses a second sphere with the same projects folder", (Spheres.add(tree, "/Users/u/@research/", home)) == nil)
	local function order(): string
		local names = {}
		for _, n in J.get(tree, "spheres").items do table.insert(names, J.get(n, "name")) end
		return table.concat(names, ",")
	end
	local function names(): { string }
		return string.split(order(), ",")
	end
	check("place moves a sphere up to before its target", Spheres.place(tree, "research", "notes", names()) and order() == "dev,research,notes")
	check("place moves a sphere down to after its target", Spheres.place(tree, "dev", "notes", names()) and order() == "research,notes,dev")
	check("place moves a sphere up to before its target", Spheres.place(tree, "dev", "research", names()) and order() == "dev,research,notes")
	check("place refuses an unknown sphere or the same place", not Spheres.place(tree, "dev", "dev", names()) and not Spheres.place(tree, "nope", "dev", names()))
	check("place refuses an order the file no longer has", not Spheres.place(tree, "dev", "notes", { "research", "dev", "notes" }) and order() == "dev,research,notes")
	check("place refuses when the file shows a sphere the drag did not", not Spheres.place(tree, "dev", "research", { "dev", "notes" }) and order() == "dev,research,notes")
	-- The list shows the first sphere of each name; a second one stays behind it.
	local twin = J.decode('{"version":2,"spheres":[{"name":"a","projects_folder": "~/one"},{"name":"b","projects_folder": "~/b"},{"name":"a","projects_folder": "~/two"},{"name":"c","projects_folder": "~/c"}]}')
	local function twins(): string
		local out = {}
		for _, n in J.get(twin, "spheres").items do table.insert(out, J.get(n, "name") .. ":" .. J.get(n, "projects_folder")) end
		return table.concat(out, ",")
	end
	check("place moves the shown sphere over a hidden twin of another name", Spheres.place(twin, "b", "a", { "a", "b", "c" }) and twins() == "b:~/b,a:~/one,a:~/two,c:~/c")
	check("place refuses to carry the shown sphere past its hidden twin", not Spheres.place(twin, "a", "c", { "b", "a", "c" }) and twins() == "b:~/b,a:~/one,a:~/two,c:~/c")
	local node, at = Spheres.remove(tree, "research")
	check("remove gives the node back for an undo", node ~= nil and at == 2 and Spheres.find(tree, "research") == nil)
	check("insert puts it back", Spheres.insert(tree, node, at) == nil and J.get(J.get(tree, "spheres").items[2], "name") == "research")
	Spheres.set_editor(tree, "mode", "pattern")
	Spheres.set_editor(tree, "seeded", 1)
	local out = J.encode(tree)
	local back = J.decode(out)
	check("other tools' keys survive: top level, sphere and editors", J.equal(J.get(back, "x-top"), J.get(J.decode(text), "x-top"))
		and J.get(Spheres.find(back, "dev"), "x-note") == J.null and J.get(J.get(J.get(back, "editors"), "other"), "k").raw == "1"
		and same_list({ "g" }, J.get(Spheres.find(back, "dev"), "allow")), out)
	check("editors.simul holds the editor's keys", Spheres.editor_value(back, "mode") == "pattern" and Spheres.editor_value(back, "seeded") == 1)
	check("the top-level key order is kept", table.concat(back.keys, ",") == "version,owner,x-top,spheres,editors")
end

do
	local duplicates = [[{"version":2,"spheres":[{"name":"target"},
		{"name":"source","also_use":["independent"]},
		{"name":"source","also_use":["target"]},
		{"name":"source","also_use":["survivor"]}]}]]
	for _, change in { "unchanged", "reordered", "inserted", "removed", "ambiguous" } do
		local original = J.decode(duplicates)
		local node, at, refs = Spheres.remove(original, "target")
		local next_tree = J.decode(J.encode(original))
		local nodes = J.get(next_tree, "spheres").items
		local first, second = nodes[1], nodes[2]
		if change == "reordered" then nodes[1], nodes[2] = second, first end
		if change == "removed" then table.remove(nodes, 2) end
		if change == "inserted" then table.insert(nodes, 1, (J.decode('{"name":"new"}'))) end
		if change == "ambiguous" then table.insert(nodes, J.copy(second)) end
		local why, skipped = Spheres.insert(next_tree, node, at, refs)
		local missed = change == "removed" or change == "ambiguous"
		check("undo restores only to the exact duplicate entry: " .. change, why == nil and skipped == (if missed then 1 else 0)
			and table.concat(J.get(first, "also_use").items, ",") == "independent"
			and table.concat(J.get(second, "also_use").items, ",") == (if missed then "" else "target")
			and (change ~= "removed" or table.concat(J.get(nodes[3], "also_use").items, ",") == "survivor"))
	end
end

-- The pattern sync: adds the folders it matches, removes what it made and no
-- longer matches, keeps a pattern sphere that another tool gave keys.
do
	local home = "/Users/u"
	local tree = Spheres.fresh()
	Spheres.add(tree, "~/@dev", home)
	local added = Spheres.sync_pattern(tree, { "~/@dev", "~/@pim", "~/@clients" }, home)
	check("sync adds the folders no sphere has as its projects folder", list_text(added) == "[pim,clients]" and J.get(Spheres.find(tree, "pim"), "from") == "pattern" and J.get(Spheres.find(tree, "dev"), "from") == nil)
	J.set(Spheres.find(tree, "clients"), "deny", J.arr({ "client-data" }))
	local a2, removed, kept = Spheres.sync_pattern(tree, { "~/@research" }, home)
	check("sync removes a pattern sphere it no longer matches", list_text(removed) == "[pim]" and Spheres.find(tree, "pim") == nil)
	check("sync keeps one another tool gave keys, without the mark", list_text(kept) == "[clients]" and J.get(Spheres.find(tree, "clients"), "from") == nil and J.get(Spheres.find(tree, "clients"), "deny") ~= nil)
	check("sync never touches a sphere it did not make", Spheres.find(tree, "dev") ~= nil and list_text(a2) == "[research]")
end

do
	local tree = J.decode([[{"version":2,"spheres":[
		{"name":"placed","projects_folder":"/placed","from":"pattern"},
		{"name":"used","projects_folder":"/used","from":"pattern"},
		{"name":"source","also_use":["used"]}],"placements":{"/repo":"placed"}}]])
	local _, _, kept = Spheres.sync_pattern(tree, {}, "/u")
	check("sync keeps spheres with placements or inbound bundle references", list_text(kept) == "[placed,used]"
		and J.get(Spheres.find(tree, "placed"), "from") == nil and J.get(Spheres.find(tree, "used"), "from") == nil
		and J.get(J.get(tree, "placements"), "/repo") == "placed"
		and J.get(Spheres.find(tree, "source"), "also_use").items[1] == "used")
end

-- Names from folders.
for _, case in { { "~/@dev", "dev" }, { "~/@pim/Notes.vault", "notes-vault" }, { "~/@dev/+forks", "forks" }, { "/Users/u", "home" }, { "~/___", "sphere" } } do
	check("name_for " .. case[1] .. " is " .. case[2], Spheres.name_for(case[1], "/Users/u") == case[2], Spheres.name_for(case[1], "/Users/u"))
end
check("free_name counts up", Spheres.free_name("dev", { dev = true, ["dev-2"] = true }) == "dev-3")

-- Writable: no file yes; hand, another version, not JSON no.
check("no file may be created", (Spheres.writable(nil)))
check("owner tools may be written", (Spheres.writable('{"version":2,"owner":"tools","spheres":[]}')))
check("owner hand is read only", not Spheres.writable('{"version":2,"owner":"hand","spheres":[]}'))
check("no owner is hand", not Spheres.writable('{"version":2,"spheres":[]}'))
check("another version is never written", not Spheres.writable('{"version":1,"owner":"tools","spheres":[]}'))
check("text that is not JSON is never written", not Spheres.writable("{ nope"))

T.done()
