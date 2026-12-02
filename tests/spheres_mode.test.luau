--!nonstrict
local Mode = require("../lib/spheres_mode")
local Spheres = require("../lib/spheres")
local Text = require("../lib/textedit")
local T = require("./helpers/check")
local check = T.check
local home = "/test"
local reg = Spheres.read([[{"version":2,"owner":"tools","spheres":[
	{"name":"source","projects_folder":"~/work","auto_adds":[{"kind":"folder","value":"~/work/one"}]},
	{"name":"other-kit","auto_adds":[{"kind":"remote","value":"example.com/acme/*"}]},
	{"name":"notes"}
]}]], home)

local function card(id, folder)
	local facts = { anchors = { folder }, project_keys = { folder }, remotes = { "https://example.com/acme/one.git" } }
	local which = Spheres.which(facts, reg, home)
	return { id = id, path = folder, key = Spheres.short(folder, home), facts = facts, which = which, group = which.display or Mode.OTHER,
		signals = { orgs = { "example.com/acme/*" }, markers = {} }, project = { name = id } }
end

local one, two = card("one", "/test/work/one"), card("two", "/test/work/two")
local st = {
	home = home, picked = { one = true }, picks = { "one" }, query = { text = "unmatched" }, folds = { source = true },
	snap = { reg = reg, cards = { one, two }, by_id = { one = one, two = two }, members = { source = { one, two } },
		names = { source = reg.spheres[1], ["other-kit"] = reg.spheres[2], notes = reg.spheres[3] } },
}

check("Find keeps the picked project even when its name does not match", Mode.shown(st, one, "one"))
check("Find excludes an unpicked project that does not match", not Mode.shown(st, two, "two"))
local hits = Mode.card_signals(st, one)
local types = {}
for _, h in hits do types[h.add.kind] = h end
check("The projects folder and the auto-add remain distinct", types.projects_folder ~= nil and types.folder ~= nil)
check("An auto-add in the other sphere remains removable by its real text", types.remote.sphere == "other-kit" and types.remote.add.value == "example.com/acme/*")

st.draft = { target = "notes", add = { kind = "folder", value = "/test/work/two" } }
local preview = Mode.preview(st)
check("Draft counts a project before Find applies", preview.count == 1 and preview.moves.two == "notes")
check("Draft reveals a folded source with a departing project", not Mode.folded(st, "source"))
check("A nonmatching project stays in its original group", preview.moves.one == nil)
check("A draft never changes the file in view", one.group == "source" and #reg.spheres[3].auto_adds == 0)

local latest = { text = "note", cursor = 4 }
st.sheet = { kind = "targets", field = latest }
local found = Mode.choices(st)
check("Move to list filters target names", #found == 1 and found[1].key == "notes")
Text.set(latest, "unmatched")
check("Move to list reports no match", #Mode.choices(st) == 0)

local ordered = Spheres.read([[{"version":2,"spheres":[
	{"name":"remote","auto_adds":[{"kind":"remote","value":"example.com/acme/*"}]},
	{"name":"folder","projects_folder":"~/work","auto_adds":[{"kind":"folder","value":"~/work/one"}]}
]}]], home)
one.group, one.hits = "folder", nil
one.signals.markers = { ".obsidian" }
st.snap.reg = ordered
hits = Mode.card_signals(st, one)
check("The display sphere's rule comes before other matches and unused signals",
	hits[1].sphere == "folder" and hits[1].wins and hits[2].sphere == "folder"
		and hits[3].sphere == "remote" and hits[4].sphere == nil and hits[4].add.value == ".obsidian")
T.done()
