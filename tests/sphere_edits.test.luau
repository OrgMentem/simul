--!strict
local Edits = require("../lib/sphere_edits")
local J = require("../lib/ojson")
local Spheres = require("../lib/spheres")

local HOME = "/home/test"
local FILE = [[{
	"version": 2, "owner": "tools", "spheres": [
		{"name":"dev","from":"pattern","projects_folder":"~/dev","settings":{"precision":1.00},"also_use":["papers"],"auto_adds":[
			{"kind":"folder","value":"/home/test/cases/./","ticket":null},
			{"kind":"marker","value":".obsidian"},
			{"kind":"remote","value":"github.com/Acme/*"}
		],"deny":["locked","open"]},
		{"name":"papers","also_use":["notes","dev"],"projects_folder":null},
		{"name":"notes","also_use":["dev"],"future":false}
	], "placements": {"~/main":"dev","/somewhere":"papers","~/manual":null,"~/other":"dev"},
	"lists": {"locked":{"restricted":true,"items":["tool:a"]}, "open":{"items":["tool:b"]}},
	"editors": {"simul":{"future":42.50,"last":"dev","pattern-kept:dev":true,"end":null}, "another":{"last":"dev"}}
}]]

local count = 0
local function check(condition: boolean, label: string)
	assert(condition, label)
	count += 1
end

local function tree(text: string?): any
	return assert((J.decode(text or FILE)))
end

local function run(t: any, op: Edits.Op): Edits.Op
	local inverse, err = Edits.apply(t, op, HOME)
	assert(inverse, err or "The edit did not change the file.")
	return inverse
end

local function refused(t: any, op: Edits.Op, label: string)
	local before = J.encode(t)
	local inverse, err = Edits.apply(t, op, HOME)
	check(inverse == nil and err ~= nil and J.encode(t) == before, label)
end

local function unchanged(t: any, op: Edits.Op, label: string)
	local before = J.encode(t)
	local inverse, err = Edits.apply(t, op, HOME)
	check(inverse == nil and err == nil and J.encode(t) == before, label)
end

local function roundtrip(op: Edits.Op, verify: (any) -> (), label: string, input: string?)
	local t = tree(input)
	local before = J.encode(t)
	local inverse = run(t, op)
	verify(t)
	local after = J.encode(t)
	local redo = run(tree(after), inverse)
	local edited = tree(after)
	local redo_again = run(edited, inverse)
	check(J.encode(edited) == before, label .. " restores the exact tree after a fresh read")
	run(edited, redo_again)
	check(J.encode(edited) == after, label .. " can redo the edit")
	local cloned = tree(before)
	run(cloned, redo)
	check(J.encode(cloned) == after, label .. " can reuse the inverse on a fresh tree")
end

local function sphere(t: any, name: string): any
	return (Spheres.find(t, name))
end

local function member(t: any, name: string, key: string): any
	return J.get(sphere(t, name), key)
end

local function placement(t: any, key: string): any
	return J.get(J.get(t, "placements"), key)
end

local function order(t: any): string
	local names = {}
	for _, node in J.get(t, "spheres").items do table.insert(names, J.get(node, "name")) end
	return table.concat(names, ",")
end

roundtrip({ kind = "place", root = "~/active", primary = "/home/test/main/.", to = "papers" }, function(t)
	check(placement(t, "~/main") == "papers" and placement(t, "~/active") == nil, "Move keeps an existing key spelling")
end, "Move to sphere")
roundtrip({ kind = "place", root = "~/manual", to = "notes" }, function(t)
	check(placement(t, "~/manual") == "notes", "Move replaces a null placement")
end, "Move from Other")
roundtrip({ kind = "place", root = "~/main" }, function(t)
	check(placement(t, "~/main") == J.null and string.find(J.encode(t), '"~/main": null', 1, true) ~= nil, "Other writes JSON null")
end, "Move to Other")
roundtrip({ kind = "place", root = "~/", to = "dev" }, function(t)
	check(placement(t, "~/") == "dev" and placement(t, "~") == nil, "A new placement for home uses ~/")
end, "First placement", [[{"version":2,"spheres":[{"name":"dev"}],"future":null}]])
roundtrip({ kind = "auto", root = "~/active", primary = "~/main" }, function(t)
	check(placement(t, "~/main") == nil and placement(t, "~/other") == "dev", "Auto removes only this project's placement")
end, "Auto")
roundtrip({ kind = "auto", root = "~/manual" }, function(t)
	check(placement(t, "~/manual") == nil, "Auto removes an explicit null")
end, "Auto from Other")

roundtrip({ kind = "create", name = "labs", at = 2 }, function(t)
	check(order(t) == "dev,labs,papers,notes" and J.get(sphere(t, "labs"), "projects_folder") == nil, "Create inserts a folder-less sphere")
end, "Create")
roundtrip({ kind = "delete", name = "dev" }, function(t)
	check(order(t) == "papers,notes" and placement(t, "~/other") == nil and member(t, "papers", "also_use").items[1] == "notes"
		and #member(t, "notes", "also_use").items == 0 and Spheres.editor_value(t, "last") == nil
		and Spheres.editor_value(t, "pattern-kept:dev") == nil, "Delete clears inbound references and editor keys")
end, "Delete")

local shared_folder = [[{"version":2,"owner":"tools","spheres":[
	{"name":"dev","projects_folder":"~/dev"},{"name":"papers","projects_folder":"/home/test/dev/."},{"name":"notes"}
]}]]
roundtrip({ kind = "delete", name = "dev" }, function(t)
	check(order(t) == "papers,notes" and member(t, "papers", "projects_folder") == "/home/test/dev/.",
		"Delete leaves the other holder of the shared projects folder")
end, "Delete with a shared projects folder", shared_folder)

do
	local t = tree(shared_folder)
	local undo = run(t, { kind = "delete", name = "dev" })
	J.set(sphere(t, "notes"), "projects_folder", "~/dev")
	refused(t, undo, "Undo delete refuses a new holder of the shared projects folder")
	J.del(sphere(t, "notes"), "projects_folder")
	run(t, { kind = "folder", sphere = "papers", path = "~/papers" })
	refused(t, undo, "Undo delete refuses the loss of a holder of the shared projects folder")
end

roundtrip({ kind = "rename", from = "dev", to = "source" }, function(t)
	check(order(t) == "source,papers,notes" and placement(t, "~/main") == "source" and member(t, "source", "from") == nil
		and member(t, "papers", "also_use").items[2] == "source" and Spheres.editor_value(t, "last") == "source"
		and Spheres.editor_value(t, "pattern-kept:source") == true,
		"Rename follows sphere references, moves the editor keys and clears its provenance")
end, "Rename")
roundtrip({ kind = "order", name = "dev", target = "notes", seen = { "dev", "papers", "notes" } }, function(t)
	check(order(t) == "papers,notes,dev", "Order puts a sphere at the target's place")
end, "Order")
roundtrip({ kind = "folder", sphere = "dev", path = "~/src" }, function(t)
	check(member(t, "dev", "projects_folder") == "~/src" and Spheres.editor_value(t, "pattern-kept:dev") == nil, "Folder sets the projects folder and clears the old pattern note")
end, "Set projects folder")
roundtrip({ kind = "folder", sphere = "dev" }, function(t)
	check(member(t, "dev", "projects_folder") == nil and Spheres.editor_value(t, "pattern-kept:dev") == nil, "Folder clears the projects folder")
end, "Clear projects folder")
roundtrip({ kind = "folder", sphere = "papers", path = "~/papers" }, function(t)
	check(member(t, "papers", "projects_folder") == "~/papers", "Folder can replace a null")
end, "Replace null folder")

for _, add in {
	{ kind = "folder", value = "~/sibling" }, { kind = "remote", value = "code.example/Team/*" },
	{ kind = "marker", value = "docs/ENV" }, { kind = "marker", value = "kata:tools" },
} do
	roundtrip({ kind = "auto_add", sphere = "papers", add = add }, function(t)
		local actual = member(t, "papers", "auto_adds").items[1]
		check(J.get(actual, "kind") == add.kind and J.get(actual, "value") == add.value, "Auto-add writes the " .. add.value .. " rule")
	end, "Add " .. add.value)
end
roundtrip({ kind = "auto_remove", sphere = "dev", add = { kind = "folder", value = "~/cases" } }, function(t)
	local autos = member(t, "dev", "auto_adds").items
	check(#autos == 2 and J.get(autos[1], "value") == ".obsidian" and J.get(autos[2], "value") == "github.com/Acme/*",
		"Remove matches a normalized folder and keeps the other rules in order")
end, "Remove auto-add")
roundtrip({ kind = "auto_remove", sphere = "dev", add = { kind = "remote", value = "github.com/Acme/repo" } }, function(t)
	local autos = member(t, "dev", "auto_adds").items
	check(#autos == 1 and J.get(autos[1], "value") == "github.com/Acme/*",
		"Remove uses the parsed identity of an exact remote and leaves the org rule")
end, "Remove exact remote", [[{"version":2,"spheres":[{"name":"dev","auto_adds":[
	{"kind":"remote","value":"GITHUB.com/Acme/repo","extra":null},{"kind":"remote","value":"github.com/Acme/*"}
]}]}]])
roundtrip({ kind = "also_use", sphere = "dev", other = "notes", on = true }, function(t)
	check(table.concat(member(t, "dev", "also_use").items, ",") == "papers,notes", "Also use appends a bundle reference")
end, "Also use")
roundtrip({ kind = "also_use", sphere = "papers", other = "notes", on = false }, function(t)
	check(table.concat(member(t, "papers", "also_use").items, ",") == "dev", "Also use removes only the chosen bundle reference")
end, "Do not also use")

for _, mode in { "off" :: "off", "deny" :: "deny", "allow" :: "allow" } do
	local name = if mode == "deny" then "papers" else "dev"
	roundtrip({ kind = "list", sphere = name, list = "locked", mode = mode }, function(t)
		local deny = member(t, name, "deny")
		local allow = member(t, name, "allow")
		check((J.is_arr(deny) and table.find(deny.items, "locked") ~= nil) == (mode == "deny")
			and (J.is_arr(allow) and table.find(allow.items, "locked") ~= nil) == (mode == "allow"), "List sets " .. mode)
	end, "List " .. mode)
end

roundtrip({ kind = "batch", ops = {
	{ kind = "create", name = "labs" },
	{ kind = "auto", root = "~/unused" },
	{ kind = "also_use", sphere = "labs", other = "dev", on = true },
	{ kind = "rename", from = "dev", to = "source" },
	{ kind = "place", root = "~/main", to = "labs" },
} }, function(t)
	check(placement(t, "~/main") == "labs" and member(t, "labs", "also_use").items[1] == "source",
		"Batch applies related steps in sequence and skips no changes")
end, "Batch")

do
	-- A removed sphere lets go of its adopted bundle; Undo gives it back, at once, after a reload and after a Redo.
	local adopted = [[{"version":2,"spheres":[{"name":"dev"},{"name":"notes"}],"editors":{"simul":{"adopted_bundles":{
		"a":{"source":"~/a","sphere":"dev","at":1},"b":{"sphere":"notes"}}}}}]]
	roundtrip({ kind = "delete", name = "dev" }, function(t)
		local records = J.get(J.get(J.get(t, "editors"), "simul"), "adopted_bundles")
		check(J.get(J.get(records, "a"), "sphere") == nil and J.get(J.get(records, "b"), "sphere") == "notes", "Delete lets go of its bundle")
	end, "Delete with an adopted bundle", adopted)
	local t = tree(adopted)
	local before = J.encode(t)
	run(t, { kind = "delete", name = "dev" })
	local deleted = J.encode(t)
	run(t, Edits.revert(Edits.diff(assert((J.decode(before))), t)))
	check(J.encode(t) == before, "Saved Undo of a delete gives the adopted bundle back")
	check(J.encode(t) ~= deleted, "The delete had changed the file")
end

do
	-- A skill refused for one source in a sphere follows the sphere; a removed sphere takes it along.
	local denies = [[{"version":2,"spheres":[{"name":"dev"},{"name":"notes"}],"editors":{"simul":{"source_skill_denies":{
		"one":{"old":["stale"],"dev":["review"],"notes":["x"]},"two":{"job":["left"]},"three":{"dev":["a"]}}}}}]]
	local function rows(t: any, id: string): string
		return J.encode(J.get(J.get(J.get(J.get(t, "editors"), "simul"), "source_skill_denies"), id))
	end
	local function json(text: string): string return J.encode(assert((J.decode(text)))) end
	roundtrip({ kind = "rename", from = "dev", to = "old" }, function(t)
		check(rows(t, "one") == json('{"old":["review"],"notes":["x"]}') and rows(t, "three") == json('{"old":["a"]}'),
			"Rename moves the refused skills and drops a row that the new name had")
	end, "Rename with refused skills", denies)
	roundtrip({ kind = "rename", from = "dev", to = "job" }, function(t)
		check(rows(t, "two") == json("{}"), "A sphere renamed to a name with a leftover row does not get it")
	end, "Rename onto a leftover row", denies)
	roundtrip({ kind = "delete", name = "dev" }, function(t)
		check(rows(t, "one") == json('{"old":["stale"],"notes":["x"]}') and rows(t, "three") == json("{}"), "Delete takes the refused skills")
	end, "Delete with refused skills", denies)
	local t = tree(denies)
	local before = J.encode(t)
	run(t, { kind = "rename", from = "dev", to = "job" })
	run(t, Edits.revert(Edits.diff(assert((J.decode(before))), t)))
	check(J.encode(t) == before, "Saved Undo of a rename restores the refused skills")
end

do
	local t = tree()
	local undo = run(t, { kind = "delete", name = "dev" })
	check(undo.kind == "restore", "Delete returns a restore operation")
	run(t, { kind = "folder", sphere = "papers", path = "~/papers" })
	run(t, { kind = "place", root = "~/third", to = "papers" })
	run(t, undo)
	check(order(t) == "dev,papers,notes" and member(t, "papers", "projects_folder") == "~/papers"
		and placement(t, "~/third") == "papers" and member(t, "papers", "also_use").items[2] == "dev", "Undo keeps unrelated changes, even in a referring sphere")
end

do
	local t = tree()
	local undo = run(t, { kind = "batch", ops = {
		{ kind = "place", root = "~/main", to = "notes" },
		{ kind = "folder", sphere = "notes", path = "~/notes" },
	} })
	check(undo.kind == "batch" and #undo.ops == 2, "Batch returns one inverse step")
	run(t, { kind = "place", root = "~/main", to = "papers" })
	refused(t, undo, "The batch does not undo earlier inverse operations when a later guard fails")
end

do
	local t = tree()
	local undo = run(t, { kind = "rename", from = "dev", to = "source" })
	run(t, { kind = "place", root = "~/main", to = "papers" })
	refused(t, undo, "Undo rename refuses a changed inbound placement")
	t = tree()
	undo = run(t, { kind = "delete", name = "dev" })
	run(t, { kind = "also_use", sphere = "notes", other = "papers", on = true })
	refused(t, undo, "Undo delete refuses a changed inbound bundle list")
	t = tree()
	undo = run(t, { kind = "order", name = "dev", target = "notes", seen = { "dev", "papers", "notes" } })
	run(t, { kind = "create", name = "labs" })
	refused(t, undo, "Undo order refuses an order the person did not see")
	t = tree()
	undo = run(t, { kind = "create", name = "labs" })
	run(t, { kind = "folder", sphere = "labs", path = "~/labs" })
	refused(t, undo, "Undo create does not delete a sphere someone edited")
end

do
	local t = tree()
	J.set(J.get(t, "placements"), "~/active", "notes")
	refused(t, { kind = "auto", root = "~/active", primary = "~/main" }, "Auto refuses conflicting checkout placements")
	refused(t, { kind = "place", root = "~/active", primary = "~/main", to = "papers" }, "Move refuses conflicting checkout placements")
	J.set(J.get(t, "placements"), "~/active", "dev")
	local before = J.encode(t)
	local inverse = run(t, { kind = "auto", root = "~/active", primary = "~/main" })
	check(placement(t, "~/active") == nil and placement(t, "~/main") == nil, "Auto removes both identical placements")
	run(t, inverse)
	check(J.encode(t) == before, "Undo restores both placements at their original keys")
end

roundtrip({ kind = "place", root = "~/", to = "dev" }, function(t)
	check(placement(t, "~/") == "dev" and placement(t, "~") == nil, "Move corrects a bare home placement")
end, "Move from a bare home key", [[{"version":2,"spheres":[{"name":"dev"}],"placements":{"~":"dev"}}]])
roundtrip({ kind = "delete", name = "dev" }, function(t)
	check(order(t) == "notes" and #member(t, "notes", "also_use").items == 0, "Delete without editor settings still removes inbound references")
end, "Delete without editor settings", [[{"version":2,"spheres":[{"name":"dev","also_use":["dev"]},{"name":"notes","also_use":["dev"]}]}]])

do
	local t = tree([[{"version":2,"spheres":[{"name":"dev","projects_folder":"~/src"}],"placements":{"~/pin":"dev"}}]])
	local undo = run(t, { kind = "delete", name = "dev" })
	local deleted = J.encode(t)
	local answers: { [string]: string } = {}
	local waiting, why = Edits.apply(t, undo, HOME, function(path: string): string?
		answers[path] = path
		return nil
	end)
	check(waiting == nil and why ~= nil and J.encode(t) == deleted, "Undo waits without partially restoring the sphere")
	local restored = Edits.apply(t, undo, HOME, function(path: string): string? return answers[path] end)
	check(restored ~= nil and member(t, "dev", "projects_folder") == "~/src" and placement(t, "~/pin") == "dev",
		"One set of fresh answers restores both the deleted folder and pin")
end

for _, kind in { "folder", "saved", "delete" } do
	local t = tree()
	local before = J.copy(t)
	local undo = if kind == "delete" then run(t, { kind = "delete", name = "dev" })
		else run(t, { kind = "folder", sphere = "dev", path = "~/new" })
	if kind == "saved" then undo = Edits.revert(Edits.diff(before, t)) end
	J.set(sphere(t, "papers"), "projects_folder", "~/alias")
	local text = J.encode(t)
	local function resolve(path: string): string
		return if path == HOME .. "/alias" then HOME .. "/dev" else path
	end
	local waiting, reason = Edits.apply(t, undo, HOME, function(path: string): string?
		return if path == HOME .. "/alias" then nil else path
	end)
	check(waiting == nil and reason ~= nil and J.encode(t) == text, kind .. ": Undo waits for the other folder's target")
	local restored, why = Edits.apply(t, undo, HOME, resolve)
	check(not restored and why ~= nil and J.encode(t) == text, kind .. ": Undo refuses a folder another sphere holds through a link")
	local retry = Edits.apply(t, undo, HOME, function(path: string): string return path end)
	check(retry ~= nil and member(t, "dev", "projects_folder") == "~/dev" and member(t, "papers", "projects_folder") == "~/alias",
		kind .. ": Undo restores the folder after the other link moves away")
end

do
	local t = tree()
	local undo = run(t, { kind = "folder", sphere = "dev", path = "~/src" })
	run(t, { kind = "folder", sphere = "papers", path = "~/dev" })
	refused(t, undo, "Undo does not restore a projects folder that another sphere took")
	t = tree()
	undo = run(t, { kind = "delete", name = "dev" })
	run(t, { kind = "folder", sphere = "papers", path = HOME .. "/dev/." })
	refused(t, undo, "Undo delete does not restore a projects folder that another sphere took")
	t = tree()
	run(t, { kind = "list", sphere = "dev", list = "locked", mode = "allow" })
	undo = run(t, { kind = "list", sphere = "dev", list = "locked", mode = "off" })
	J.del(J.get(J.get(t, "lists"), "locked"), "restricted")
	refused(t, undo, "Undo cannot allow a list that became open")
	t = tree([[{"version":2,"spheres":[{"name":"dev"},{"name":"notes"}],"placements":{"/home/test/./x":"dev"}}]])
	undo = run(t, { kind = "delete", name = "dev" })
	run(t, { kind = "place", root = "~/x", to = "notes" })
	refused(t, undo, "Undo delete does not shadow a new placement for the same path under a new spelling")
end

do
	local t = tree()
	local undo = run(t, { kind = "list", sphere = "dev", list = "locked", mode = "off" })
	run(t, { kind = "list", sphere = "dev", list = "locked", mode = "allow" })
	refused(t, undo, "Undo Deny to Off preserves the newer Allow")
	undo = run(t, { kind = "list", sphere = "dev", list = "locked", mode = "off" })
	run(t, { kind = "list", sphere = "dev", list = "locked", mode = "deny" })
	refused(t, undo, "Undo Allow to Off preserves the newer Deny")

	t = tree()
	undo = run(t, { kind = "list", sphere = "dev", list = "locked", mode = "off" })
	J.set(J.get(t, "lists"), "other", J.decode([[{"restricted":true}]]))
	run(t, { kind = "list", sphere = "dev", list = "other", mode = "allow" })
	run(t, undo)
	check(table.find(member(t, "dev", "deny").items, "locked") ~= nil
		and table.find(member(t, "dev", "allow").items, "other") ~= nil, "Undo keeps another list's newer Allow")
end

-- All mode transitions, including later hand edits of the same list and of
-- a neighbouring list on either side. Compare both membership bits together.
for _, from in { "allow", "deny", "off" } do
	for _, to in { "allow", "deny", "off" } do
		if from == to then continue end
		for _, later in { "allow", "deny", "off", "both" } do
			local t = tree()
			local node = sphere(t, "dev")
			for _, side in { "allow", "deny" } do J.set(node, side, J.arr(if side == from then { "locked" } else {})) end
			local inverse = run(t, { kind = "list", list = "locked", sphere = "dev", mode = to :: any })
			for _, side in { "allow", "deny" } do
				J.set(node, side, J.arr(if side == later or later == "both" then { "other", "locked" } else { "other" }))
			end
			local snapshot = J.encode(t)
			local redo, err = Edits.apply(t, inverse, HOME)
			if to == later then
				check(redo ~= nil and err == nil, "Undo accepts a concurrent edit to a different entry")
				for _, side in { "allow", "deny" } do
					local values = J.get(node, side).items
					check(table.find(values, "other") ~= nil and (table.find(values, "locked") ~= nil) == (from == side),
						"Undo restores its entry and keeps the neighbour")
				end
			else
				check(redo == nil and err ~= nil and err:find("locked", 1, true) ~= nil and err:find("dev", 1, true) ~= nil
					and J.encode(t) == snapshot, "Undo refuses the named conflict without changing either side")
			end
		end
	end
end

local invalid: { Edits.Op } = {
	{ kind = "create", name = "dev" }, { kind = "create", name = "-a" }, { kind = "create", name = "OtHer" },
	{ kind = "rename", from = "dev", to = "papers" }, { kind = "rename", from = "dev", to = "other" },
	{ kind = "place", root = "~/x", to = "missing" }, { kind = "delete", name = "missing" },
	{ kind = "folder", sphere = "dev", path = "relative" }, { kind = "also_use", sphere = "dev", other = "missing", on = true },
	{ kind = "list", sphere = "dev", list = "open", mode = "allow" }, { kind = "list", sphere = "dev", list = "missing", mode = "deny" },
	{ kind = "order", name = "dev", target = "notes", seen = { "papers", "dev", "notes" } },
	{ kind = "batch", ops = { { kind = "create", name = "labs" }, { kind = "delete", name = "missing" } } },
}
for _, op in invalid do refused(tree(), op, "Refuse invalid " .. op.kind) end

for _, add in {
	{ kind = "folder", value = "relative/folder" }, { kind = "remote", value = "https://github.com/Acme/*" },
	{ kind = "remote", value = "github.com/Acme/repo" }, { kind = "remote", value = "github.com/*/*" },
	{ kind = "marker", value = "../.obsidian" }, { kind = "marker", value = "/etc/.obsidian" }, { kind = "marker", value = "kata:" },
} do refused(tree(), { kind = "auto_add", sphere = "dev", add = add }, "Refuse invalid auto-add " .. add.value) end

unchanged(tree(), { kind = "place", root = "~/main", to = "dev" }, "An identical placement has no inverse")
unchanged(tree(), { kind = "rename", from = "dev", to = "dev" }, "An identical name has no inverse")
unchanged(tree(), { kind = "folder", sphere = "papers" }, "An explicit null projects folder already means no folder")
unchanged(tree(), { kind = "batch", ops = { { kind = "auto", root = "~/unused" } } }, "A batch without change has no inverse")
unchanged(tree(), { kind = "batch", ops = {
	{ kind = "create", name = "temporary" }, { kind = "delete", name = "temporary" },
} }, "A batch with no net change has no inverse")

local reg = Spheres.read(FILE, HOME)
check(Edits.key("/other", HOME .. "/p", HOME) == "~/p" and Edits.key(HOME, nil, HOME) == "~/", "Placement keys use the primary path and shorten home")
check(Edits.name_error("valid-2", reg) == nil and Edits.name_error("dev", reg) ~= nil and Edits.name_error("OTHER", reg) ~= nil, "Name validation catches taken and reserved names")
check(Edits.proposal("Research Notes", reg) == "research-notes" and Edits.proposal("Dev", reg) == nil and Edits.proposal("Other", reg) == nil, "The name proposal does not add an automatic suffix")

do
	local data = [[{"version":2,"spheres":[{"name":"folder","projects_folder":"~/work","auto_adds":[
		{"kind":"marker","value":".obsidian"},{"kind":"remote","value":"github.com/Acme/*"},
		{"kind":"folder","value":"~/work"},{"kind":"folder","value":"~/work/cases"},
		{"kind":"marker","value":"kata:tools"}]},{"name":"remote","auto_adds":[{"kind":"remote","value":"github.com/Acme/*"}]}]}]]
	local facts: Spheres.ProjectFacts = { anchors = { "~/work/cases/one" }, project_keys = { "~/work/cases/one" },
		remotes = { "git@github.com:Acme/Repo.git" }, root_entries = { ".obsidian" }, kata_project = "tools" }
	local r = Spheres.read(data, HOME)
	local hit = Spheres.which(facts, r, HOME).holding[1]
	check(hit.sphere == "folder" and hit.rank == 3 and hit.at == 1 and hit.depth == 4 and hit.by.kind == "folder", "Which reports the deepest winning folder")
	local matches = Spheres.explain(facts, r, HOME)
	local n, names = 0, {}
	for _, match in matches do
		if match.winning then n += 1; check(match.kind == "folder" and match.value == HOME .. "/work/cases", "Explain marks the winning folder") end
		names[match.kind] = true
	end
	check(#matches == 7 and n == 1 and names.projects_folder and names.marker and names.remote, "Explain includes the rules that lost and distinguishes the projects folder")
	r.placements[HOME .. "/work/cases/one"] = J.null
	matches = Spheres.explain(facts, r, HOME)
	check(#matches == 8 and matches[1].kind == "placement" and matches[1].sphere == nil and matches[1].winning, "Explain distinguishes Other by hand and retains automatic matches")
	r.placements[HOME .. "/work/cases/one"] = "remote"
	matches = Spheres.explain(facts, r, HOME)
	check(#matches == 8 and matches[1].kind == "placement" and matches[1].sphere == "remote" and matches[1].winning, "Explain retains lower matches on a sphere that wins by a placement")
end

do
	local t = tree()
	local function aliases(path: string): string?
		return if path == HOME .. "/main" then "/real/checkout" else path
	end
	local initial = J.encode(t)
	local inverse = assert(Edits.apply(t, { kind = "auto", root = "/real/checkout" }, HOME, aliases))
	check(J.get(J.get(t, "placements"), "~/main") == nil, "Auto clears the aliased slot")
	local function retargeted(path: string): string?
		return if path == HOME .. "/main" then "/a/different/checkout" else path
	end
	local removed = J.encode(t)
	local undone, why = Edits.apply(t, inverse, HOME, retargeted)
	check(undone == nil and why ~= nil and J.encode(t) == removed, "Undo refuses to recreate a placement on a retargeted alias")
	assert(Edits.apply(t, inverse, HOME, aliases))
	check(J.encode(t) == initial, "Undo restores the alias at its original position")
end

do
	local t = tree()
	local function resolved(path: string): string?
		return if path == HOME .. "/main" then "/real/checkout" else path
	end
	local initial = J.encode(t)
	local inverse = assert(Edits.apply(t, { kind = "delete", name = "dev" }, HOME, resolved))
	local removed = J.encode(t)
	for _, resolve in {
		function(path: string): string? return if path == HOME .. "/main" then nil else path end,
		function(path: string): string? return if path == HOME .. "/main" then "/real/different" else path end,
	} do
		local undone, why = Edits.apply(t, inverse, HOME, resolve)
		check(undone == nil and why ~= nil and J.encode(t) == removed, "Undo Delete refuses a missing or retargeted placement alias")
	end
	assert(Edits.apply(t, inverse, HOME, resolved))
	check(J.encode(t) == initial, "Undo Delete restores the original resolved placement and spelling")
end

-- A sphere's `discover` and the board's Hide (`repo-out:` in editors.simul).
roundtrip({ kind = "discover", sphere = "dev", value = "folders" }, function(t)
	check(member(t, "dev", "discover") == "folders", "Discover writes the sphere's choice")
end, "Discover")
do
	local t = tree()
	run(t, { kind = "discover", sphere = "dev", value = "none" })
	local undo = run(t, { kind = "discover", sphere = "dev", value = nil })
	check(member(t, "dev", "discover") == nil, "Default removes the key")
	run(t, undo)
	check(member(t, "dev", "discover") == "none", "Undo of Default brings the choice back")
	refused(t, { kind = "discover", sphere = "dev", value = "all" }, "Discover refuses an unknown choice")
	unchanged(t, { kind = "discover", sphere = "dev", value = "none" }, "Discover leaves the same choice alone")
end
roundtrip({ kind = "logo", sphere = "dev", path = "/home/test/dev/mark.png" }, function(t)
	check(member(t, "dev", "logo") == "~/dev/mark.png", "Logo writes the path with ~")
end, "Logo")
do
	local t = tree()
	run(t, { kind = "logo", sphere = "dev", path = "/art/dev.png" })
	unchanged(t, { kind = "logo", sphere = "dev", path = "/art//dev.png" }, "Logo leaves the same path alone")
	refused(t, { kind = "logo", sphere = "dev", path = "dev.png" }, "Logo refuses a relative path")
	local undo = run(t, { kind = "rename", from = "dev", to = "code" })
	check(member(t, "code", "logo") == "/art/dev.png", "A renamed sphere keeps its logo")
	run(t, undo)
	run(t, { kind = "logo", sphere = "dev", path = nil })
	check(member(t, "dev", "logo") == nil, "An empty path removes the logo")
	local reg = Spheres.read([[{"version":2,"spheres":[{"name":"a","logo":"~/a.png"},{"name":"b","logo":"b.png"},{"name":"c","logo":7},{"name":"d"}]}]], HOME)
	check(reg.spheres[1].logo == "~/a.png" and reg.spheres[2].logo == nil and reg.spheres[3].logo == nil and reg.spheres[4].logo == nil
		and #reg.problems == 0, "A logo that is no absolute or ~/ path reads as none, without a problem")
end
roundtrip({ kind = "hide", path = "/home/test/dev/old", on = true }, function(t)
	check(J.get(J.get(J.get(t, "editors"), "simul"), "repo-out:~/dev/old") == true, "Hide writes repo-out with ~")
end, "Hide")
do
	local t = tree()
	J.set(J.get(J.get(t, "editors"), "simul"), "repo-out:/home/test/dev/old", true)
	unchanged(t, { kind = "hide", path = "~/dev/old", on = true }, "Hide leaves a folder hidden by its full path alone")
	run(t, { kind = "hide", path = "~/dev/old", on = false })
	check(J.get(J.get(J.get(t, "editors"), "simul"), "repo-out:/home/test/dev/old") == nil, "Show removes any spelling of the folder")
	local fresh = tree([[{"version":2,"spheres":[{"name":"dev"}]}]])
	run(fresh, { kind = "hide", path = "/home/test/x", on = true })
	check(J.get(J.get(J.get(fresh, "editors"), "simul"), "repo-out:~/x") == true, "Hide makes editors.simul when the file has none")
	local aliased = tree([[{"version":2,"spheres":[],"editors":{"simul":{"repo-out:/tmp/w/r":true,"repo-out:/private/tmp/w/r":true}}}]])
	local back = run(aliased, { kind = "hide", path = "/private/tmp/w/r", on = false })
	check(J.get(J.get(J.get(aliased, "editors"), "simul"), "repo-out:/tmp/w/r") == nil
		and J.get(J.get(J.get(aliased, "editors"), "simul"), "repo-out:/private/tmp/w/r") == nil, "Show removes the /tmp and /private/tmp spellings")
	run(aliased, back)
	check(J.get(J.get(J.get(aliased, "editors"), "simul"), "repo-out:/tmp/w/r") == true
		and J.get(J.get(J.get(aliased, "editors"), "simul"), "repo-out:/private/tmp/w/r") == true, "Undo of Show puts both spellings back")
end

-- A list edit's Undo changes only that membership: a parent that gains another
-- Allow, or a hand-added entry, must not block it.
do
	local t = tree()
	local before = J.encode(t)
	local inverse = run(t, { kind = "list", sphere = "dev", list = "locked", mode = "off" })
	local after = J.encode(t)
	local published = tree(after)
	-- Another writer adds an Allow for a second restricted list.
	local dev = sphere(published, "dev")
	J.set(dev, "allow", J.arr({ "other" }))
	local undo = run(published, inverse)
	check(member(published, "dev", "allow").items[1] == "other", "List Undo keeps an Allow another writer added")
	local redo = run(published, undo)
	check(J.encode(published) ~= before, "List Undo restores only its own membership")
	run(published, redo)
	check(member(published, "dev", "deny").items ~= nil, "List Undo can redo its own membership")
end

do
	-- Undo kept as data across a reload: delete, rename and a null placement,
	-- then the same steps from their JSON text.
	local before = tree()
	local t = tree()
	run(t, { kind = "batch", ops = { { kind = "delete", name = "notes" }, { kind = "rename", from = "dev", to = "work" } } })
	J.set(J.get(t, "placements"), "~/manual", "papers")
	local saved = J.encode(Edits.encode_changes(Edits.diff(before, t)))
	local changes = assert(Edits.decode_changes(J.decode(saved)))
	local edited = J.encode(t)
	local redo = run(t, Edits.revert(changes))
	check(J.encode(t) == J.encode(before), "Undo from saved data restores key order, nulls and the deleted sphere")
	run(t, redo)
	check(J.encode(t) == edited, "The saved Undo can redo its change")
	J.set(J.get(t, "placements"), "~/manual", "dev")
	local _, why = Edits.apply(t, Edits.revert(changes), HOME)
	check(why ~= nil and J.get(J.get(t, "placements"), "~/manual") == "dev", "Saved Undo refuses a value another writer changed")
end

do
	-- Saved Undo of a rename leaves no reference to the name it takes away.
	local before = tree()
	local t = tree()
	run(t, { kind = "rename", from = "notes", to = "journal" })
	local changes = Edits.diff(before, t)
	J.set(J.get(t, "placements"), "~/new", "journal")
	local text = J.encode(t)
	local _, why = Edits.apply(t, Edits.revert(changes), HOME)
	check(why ~= nil and J.encode(t) == text, "Saved Undo refuses a rename back while a newer placement names the new name")
	J.del(J.get(t, "placements"), "~/new")
	run(t, Edits.revert(changes))
	check(J.encode(t) == J.encode(before), "Saved Undo renames back once nothing else names the new name")
end

do
	-- Saved Undo of a move keeps what another writer added with its sphere.
	local function names(t: any): string
		local out = {}
		for _, node in J.get(t, "spheres").items do table.insert(out, J.get(node, "name")) end
		return table.concat(out, " ")
	end
	-- Each names a sphere whose place then holds another with no deny either.
	for _, move in { { "notes", "papers", "notes" }, { "notes", "dev", "papers" } } do
		local name = move[3]
		local before = tree()
		local t = tree()
		run(t, { kind = "order", name = move[1], target = move[2], seen = { "dev", "papers", "notes" } })
		local moved = names(t)
		local saved = J.encode(Edits.encode_changes(Edits.diff(before, t)))
		local changes = assert(Edits.decode_changes(J.decode(saved)))
		J.set((Spheres.find(t, name)), "deny", J.decode('["open"]'))
		local redo = run(t, Edits.revert(changes))
		check(names(t) == "dev papers notes" and J.get((Spheres.find(t, name)), "deny") ~= nil
			and J.get((Spheres.find(t, "dev")), "deny").items[1] == "locked",
			"Saved Undo of a move keeps a newer deny with its sphere: " .. name)
		run(t, redo)
		check(names(t) == moved and J.get((Spheres.find(t, name)), "deny") ~= nil, "The saved Undo of a move can redo it")
		J.set((Spheres.find(t, "papers")), "name", "essays")
		local text = J.encode(t)
		local _, why = Edits.apply(t, Edits.revert(changes), HOME)
		check(why ~= nil and J.encode(t) == text, "Saved Undo of a move refuses once the names changed")
	end
end

do
	local t = tree()
	refused(t, { kind = "list_item", list = "open", item = "bogus", on = true }, "A list item needs kind:pattern")
	refused(t, { kind = "list_item", list = "open", item = "mcp:*", on = true }, "An exact kind takes no wildcard")
	refused(t, { kind = "list_item", list = "open", item = "rule:style", on = true }, "Rule items go through Kit")
	local undo = run(t, { kind = "list_item", list = "open", item = "skill:publish-*", on = true })
	check(J.get(J.get(J.get(t, "lists"), "open"), "items").items[2] == "skill:publish-*", "A list item joins its list")
	run(t, undo)
	local last = run(t, { kind = "list_item", list = "open", item = "tool:b", on = false })
	check(J.get(J.get(J.get(t, "lists"), "open"), "items") == nil, "Removing the last item removes the items key")
	run(t, last)
	check(J.get(J.get(J.get(t, "lists"), "open"), "items").items[1] == "tool:b", "Undo puts the last item back")
end

do
	-- Saved Undo of a linked graph, as the writer publishes it: a sphere with a
	-- live link holds its template's values, which Undo must not put back.
	local function graph(parent: string, child: string, link: string?, names: string?): any
		return tree('{"version":2,"owner":"tools","spheres":[{"name":"a","template_id":"a",' .. parent
			.. '},{"name":"c","template_id":"c",' .. child .. '}' .. (names or "")
			.. '],"lists":{"closed":{"restricted":true,"items":[]},"quiet":{"items":[]}},"editors":{"simul":{"based_on":{"c":'
			.. (link or '{"sphere":"a","template_id":"a","child_id":"c"}') .. '}}}}')
	end
	local function saved(before: any, after: any): Edits.Op
		local text = J.encode(Edits.encode_changes(Edits.diff(before, after)))
		return Edits.revert(assert(Edits.decode_changes(J.decode(text))))
	end
	local function values(t: any, name: string, field: string): string
		local arr = J.get((Spheres.find(t, name)), field)
		return if arr then table.concat(arr.items, " ") else ""
	end
	local one, two = '"deny":["closed"]', '"deny":["closed","quiet"]'
	local op = saved(graph(one, one), graph(two, two))
	-- The child keeps what it shows now, so the writer derives it again and
	-- records no exception.
	local t = graph(two, two)
	run(t, op)
	check(values(t, "a", "deny") == "closed" and values(t, "c", "deny") == "closed quiet",
		"Saved Undo of a template edit leaves a linked sphere's values to its link")
	t = graph(two, two .. ',"allow":["quiet"]')
	run(t, op)
	check(values(t, "c", "allow") == "quiet", "A newer template value on the child does not stop the Undo")

	-- The child's own choice is in the link, and Undo takes it back.
	local kept = '{"sphere":"a","template_id":"a","child_id":"c","overrides":{"deny":{"remove":["closed"]}}}'
	op = saved(graph(one, one), graph(one, '"deny":[]', kept))
	t = graph(one, '"deny":[]', kept)
	run(t, op)
	check(J.encode(Spheres.based_on(t)) == J.encode(Spheres.based_on(graph(one, one))) and values(t, "c", "deny") == "",
		"Saved Undo of a child's choice removes the exception only")

	-- A step that holds every sphere, after the child's derived values changed.
	local extra = ',{"name":"x"}'
	op = saved(graph(one, one, nil, extra), graph(one, one))
	t = graph(one, two)
	run(t, op)
	check(Spheres.find(t, "x") ~= nil and values(t, "c", "deny") == "closed quiet",
		"Saved Undo of a deleted sphere keeps a linked sphere's current values")

	-- A detached sphere owns its values: a newer change to them stays.
	local loose = '{"sphere":"a","template_id":"a","child_id":"c","detached":true}'
	local function orphan(child: string): any
		local t = graph(one, child, loose)
		table.remove(J.get(t, "spheres").items, 1)
		return t
	end
	op = saved(graph(one, one), orphan(one))
	t = orphan(two)
	local text = J.encode(t)
	local _, why = Edits.apply(t, op, HOME)
	check(why ~= nil and J.encode(t) == text, "Saved Undo refuses to link again a sphere whose values changed")

	-- A sphere that had no live link at the edit owned its values, also when a
	-- link has it by the time of Undo.
	local own = '{"sphere":"a","template_id":"a","child_id":"c","detached":true}'
	local joined = '{"sphere":"a","template_id":"a","child_id":"c"}'
	for _, side in { "deny", "allow" } do
		local field = '"' .. side .. '":["closed"]'
		local before, after = graph('"y":0', field, own), graph('"y":0', '"x":1', own)
		J.del((Spheres.find(after, "c")), "x")
		local now = graph('"y":0', '"x":1', joined)
		J.del((Spheres.find(now, "c")), "x")
		local back = run(now, saved(before, after))
		check(values(now, "c", side) == "closed", "Saved Undo restores what a detached sphere lost: " .. side)
		run(now, back)
		check(values(now, "c", side) == "", "Its redo takes it away again: " .. side)
		-- A step saved without the IDs: a link hides it all, so it refuses.
		local old = Edits.diff(before, after)
		old[1].live = nil
		local t = graph('"y":0', '"x":1', joined)
		J.del((Spheres.find(t, "c")), "x")
		local _, why = Edits.apply(t, Edits.revert(old), HOME)
		check(why ~= nil, "An older saved step that would change nothing refuses: " .. side)
	end

	-- A sphere that its link fills again after a deleted sphere: the step holds
	-- its own values too, so a newer link refuses it.
	local x = ',{"name":"x"}'
	local before = graph(one, '"also_use":["x"]', own, x)
	local now = graph(one, one, joined)
	local text = J.encode(now)
	local _, why = Edits.apply(now, saved(before, graph(one, '"deny":[]', own)), HOME)
	check(why ~= nil and J.encode(now) == text, "Saved Undo refuses rather than restore part of a sphere's own values")

	-- An unrelated step keeps the order that a sphere's link gives its `also_use`.
	local ordered = '{"sphere":"a","template_id":"a","child_id":"c","overrides":{"also_use":{"add":["x","y"],"order":["y","x"]}}}'
	local others = ',{"name":"x"},{"name":"y"}'
	local t = graph(two, '"also_use":["y","x"]', ordered, others)
	run(t, saved(graph(one, '"also_use":["y","x"]', ordered, others), t))
	check(values(t, "c", "also_use") == "y x", "Saved Undo leaves the order of a linked sphere's also_use")
end

print("ok " .. count .. " sphere edit checks")
