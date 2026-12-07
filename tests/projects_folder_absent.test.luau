--!nonstrict
local B = require("../lib/spheres_editor")
local Store = require("../lib/spheres_file")
local U = require("../lib/ui")
local Fake = require("./helpers/fake_ui")
local simul = require("../lib/simul")
U.use(Fake.ui)
local raw = '{"version":2,"owner":"tools","spheres":[{"name":"oss","auto_adds":[{"kind":"folder","value":"~/repos/one"},{"kind":"folder","value":"~/repos/two"}]},{"name":"dev","projects_folder":"~/dev"}],"editors":{"simul":{"seeded":1,"last":"oss"}}}'
local writes = 0
B.use({
	getenv=function(k) return ({HOME="/Users/u", XDG_CONFIG_HOME="/tmp/projects-folder-false"})[k] end,
	fs={exists=function() return true end, read=function() return raw end, write=function() writes += 1 end},
	now=function() return 0 end,
})
do
	Store.forget()
	local ctx = {ui={}, settings=simul.settings(nil), now=100}
	local sheet = {filter={text="App", cursor=3}}
	B.begin(ctx.ui)
	B.state(ctx.ui).sel = "oss"
	local spheres = B.spheres(B.view(ctx))
	assert(#spheres == 1 and spheres[1].name == "dev", "no non-projects folder choice")
	local page = B.making(ctx, sheet)
	assert(Fake.by_key(page, "b2") == nil and Fake.by_key(page, "b1") ~= nil, "no oss pill")
	assert(not string.find(Fake.text(page), "oss", 1, true), "no non-projects folder in new-project step")
	assert(B.resolve(ctx, sheet).cwd == "~/dev/app", "stale selected/last non-projects folder is not a target")
	local how, root = B.finish(ctx, sheet)
	assert(how == "message" and root == "~/dev", "new folder target is a projects folder")
	B.state(ctx.ui).adding = true
	sheet.filter.text = "~/repos/one"
	assert(B.finish(ctx, sheet) == "nudge" and writes == 0, "+ folder cannot select the no-projects folder sphere")
	assert(table.concat(B.layer_roots(B.view(ctx), "/Users/u"), ":") == "/Users/u/dev:/Users/u/repos/one:/Users/u/repos/two",
		"Discovery scans folder auto-adds even when the sphere has no projects folder")
	print("ok   no projects folder: no picker target, but its folder auto-adds still feed Discovery")
end
raw = '{"version":2,"spheres":[{"name":"oss","auto_adds":[{"kind":"folder","value":"~/repos/one"}]}],"editors":{"simul":{"seeded":1}}}'
Store.forget()
assert(table.concat((B.layer_roots(B.view({ settings = {} }), "/Users/u"))) == "/Users/u/repos/one",
	"folder auto-adds provide roots on their own")
raw = '{"version":2,"spheres":[],"editors":{"simul":{"seeded":1}}}'
Store.forget()
assert(#B.layer_roots(B.view({ settings = {} }), "/Users/u") == 0, "no explicit roots means no home scan")
print("ok   a file with no explicit folders does not trigger a home walk")
raw = '{"version":2,"spheres":[{"name":"studio","projects_folder":"~/studio","discover":"folders","auto_adds":[{"kind":"folder","value":"~/cuts"}]},'
	.. '{"name":"ops","projects_folder":"~/ops","discover":"none","auto_adds":[{"kind":"folder","value":"~/infra"}]},{"name":"dev","projects_folder":"~/dev"}],"editors":{"simul":{"seeded":1}}}'
Store.forget()
do
	local git, folders = B.layer_roots(B.view({ settings = {} }), "/Users/u")
	assert(table.concat(git, ":") == "/Users/u/cuts:/Users/u/dev" and table.concat(folders, ":") == "/Users/u/studio",
		"Folders walks its projects folder apart, keeps folder auto-adds on Git; None gives no root")
end
print("ok   a sphere's discover splits the roots")
