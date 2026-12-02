--!nonstrict
local B = require("../lib/spheres_editor")
local Store = require("../lib/spheres_file")
local RP = require("../lib/repo_projects")
local U = require("../lib/ui")
local Fake = require("./helpers/fake_ui")
local simul = require("../simul")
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
	local reg = B.view(ctx).reg
	local choices = RP.read(reg.tree)
	choices.spheres.oss, choices.spheres.gone = true, true
	assert(not RP.any(choices, reg.spheres), "stale switches for missing or disabled spheres do not poll")
	choices.spheres.dev = true
	assert(RP.any(choices, reg.spheres), "an existing sphere with a projects folder can request discovery")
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
	assert(B.layer_roots(nil, nil) == "/Users/u/dev", "both non-projects folder paths leave repos roots")
	print("ok   no projects folder: no pill, folder target, or repository roots")
end
raw = '{"version":2,"spheres":[{"name":"oss","auto_adds":[{"kind":"folder","value":"~/repos/one"}]}],"editors":{"simul":{"seeded":1}}}'
Store.forget()
assert(B.layer_roots("~/repos/one", nil) == nil, "all non-projects folder spheres use the same older-root fallback as the new-project step")
raw = '{"version":2,"spheres":[],"editors":{"simul":{"seeded":1}}}'
Store.forget()
assert(B.layer_roots("~/repos/one", nil) == nil, "zero-sphere fallback stays unchanged")
print("ok   all-no-projects folder and zero-sphere spheres files both use the older roots")
