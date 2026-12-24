--!nonstrict
local Kv = require("../lib/kv")
local Spheres = require("../lib/spheres")
local Suggest = require("../lib/sphere_suggest")

local reg = Spheres.read([[
{"version":2,"spheres":[
	{"name":"acme","auto_adds":[{"kind":"remote","value":"gh.example/existing/*"}]},
	{"name":"oss"}
],"placements":{"~/kept-out":null}}
]], "/home/user")
local acme, split, oss, existing = "gh.example/acme/*", "gh.example/split/*", "gh.example/oss/*", "gh.example/existing/*"
local roots = {}
local function put(key, orgs, markers)
	roots[key] = { root = key, orgs = orgs or {}, markers = markers or {}, remotes = {} }
end
local function of(key) return roots[key] end
put("/acme/member", { acme, split, existing })
put("/oss/member", { oss, split })
put("/other/ci", { acme, split }, { "kata:docs" })
put("/other/wiki", { acme }, { "kata:docs" })
put("/other/book", {}, { ".obsidian" })
put("/other/notes", {}, { ".obsidian" })
put("/other/split", { split })
put("/other/existing", { existing })
put("/home/user/kept-out", { oss }, { "kata:solo" })
put("/other/solo", {}, { "kata:solo" })
local function card(id, root, display, primary)
	local which = Spheres.which({ anchors = { root }, project_keys = { root } }, reg, reg.home)
	which.display = display
	return { id = id, root = root, primary = primary, key = primary or root, which = which }
end
local acme_member = card("member-acme", "/acme/member", "acme")
acme_member.which.spheres = { "acme", "oss" } -- a tie does not place this card in both spheres
local projects = {
	acme_member, card("member-oss", "/oss/member", "oss"),
	card("wiki", "/other/wiki", nil, "/primary/docs"), card("ci", "/other/ci", nil, "/primary/docs"),
	card("notes", "/other/notes"), card("book", "/other/book"), card("split", "/other/split"),
	card("existing", "/other/existing"), card("solo", "/other/solo"), card("solo-alias", "/other/solo"),
	card("kept-out", "/home/user/kept-out"), card("unread-other", "/other/unknown"),
}
local suggestions = Suggest.list(projects, reg, of, {})
assert(#suggestions == 3, "ignore split orgs, existing auto-adds, duplicate keys, and Other by hand")
local notes, docs, remote = table.unpack(suggestions)
assert(notes.name == "obsidian" and notes.sphere == nil and notes.add.kind == "marker" and notes.add.value == ".obsidian")
assert(table.concat(notes.keys, ",") == "book,notes")
assert(docs.name == nil and docs.sphere == "acme" and docs.add.value == "kata:docs")
assert(remote.sphere == "acme" and remote.add.kind == "remote" and remote.add.value == acme)
assert(table.concat(remote.keys, ",") == "ci,wiki" and table.concat(docs.keys, ",") == "ci,wiki")
print("ok proposals use display membership, distinct checkout roots, and card IDs")

put("/other/ci", { acme, oss }, { "kata:docs" })
put("/other/wiki", { acme, oss }, { "kata:docs" })
local ambiguous = Suggest.list(projects, reg, of, {})
assert(#ambiguous == 4 and ambiguous[1].add.value == "kata:docs" and ambiguous[1].name == "docs")
assert(ambiguous[1].sphere == nil, "two shared orgs with different homes do not choose either home")
print("ok a marker with competing org homes suggests a new sphere")

table.insert(projects, card("member-unread", "/acme/unknown", "acme"))
local incomplete = Suggest.list(projects, reg, of, {})
assert(#incomplete == 1 and incomplete[1].id == notes.id, "unknown member remotes cannot establish an org home")
table.remove(projects)
table.insert(projects, { id = "unresolved", root = "/unresolved", key = "/unresolved" })
incomplete = Suggest.list(projects, reg, of, {})
assert(#incomplete == 1 and incomplete[1].id == notes.id, "unknown membership could hide another org home")
table.remove(projects)
print("ok incomplete members cannot seed org suggestions or make marker targets certain")

local data = {}
local api = { kv = { get = function(key) return data[key] end, set = function(key, value) data[key] = value end } }
Suggest.use(api)
local key = "sphere_dismissed_v1"
data[key] = table.freeze({ ["elsewhere"] = true })
local previous, err = Suggest.dismiss(notes.id, true)
assert(previous == false and err == nil)
assert(data[key][notes.id] and data[key].elsewhere and data[Kv.stamp_key(key)])
local shown = Suggest.list(projects, reg, of, Suggest.dismissed())
assert(#shown == 3)
for _, suggestion in shown do assert(suggestion.id ~= notes.id) end
-- A later write from another VM must survive Undo of this one dismissal.
data[key] = table.freeze({ [notes.id] = true, elsewhere = true, later = true })
data[Kv.stamp_key(key)] = { w = "other", n = 1 }
local changed, why = Suggest.dismiss(notes.id, true, false)
assert(changed == nil and why ~= nil and data[key].later, "reject a stale undo guard")
assert(Suggest.dismiss(notes.id, previous, true) == true)
assert(not Suggest.dismissed()[notes.id] and data[key].elsewhere and data[key].later)
assert(#Suggest.list(projects, reg, of, Suggest.dismissed()) == 4)
Suggest.use(nil)
print("ok dismissal persists through Kv and undo preserves other dismissals")
