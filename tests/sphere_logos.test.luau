--!nonstrict
-- Run with: luau tests/sphere_logos.test.luau
-- Which logo each project gets from its sphere (lib/sphere_logos.luau).
local Logos = require("../lib/sphere_logos")
local Spheres = require("../lib/spheres")
local sample = require("./samples/model")
local T = require("./helpers/check")
local check = T.check

local HOME = "/home/me"
local function reg_of(text) return Spheres.read(text, HOME) end
local reg = reg_of([[{"version":2,"spheres":[
	{"name":"work","projects_folder":"~/work","logo":"~/art/work.png"},
	{"name":"plain","projects_folder":"~/plain"}]}]])

local list = table.clone(sample.list)
list.agents = {}
list.places = { { name = "tide", cwd = "/home/me/work/tide" }, { name = "moss", cwd = "/home/me/plain/moss" }, { name = "loose", cwd = "/tmp/loose" } }
list.folder_spheres = {
	["/home/me/work/tide"] = { "work" }, ["/home/me/plain/moss"] = { "plain" }, ["/home/me/work/found"] = { "work" },
	["/home/me/work/gone"] = { "work" }, ["/home/me/work/loose"] = { "work" }, ["/home/me/plain/old"] = { "plain" },
}
local function ctx_of(file) return { list = list, raw_list = list, focus_spheres_file = file, now = sample.now, settings = {}, ui = {} } end
local repos = { { c = "/home/me/work/found", n = "found", t = 0 } }

local ctx = ctx_of(reg)
local state = Logos.read(nil, ctx, repos, HOME)
check("a project gets its sphere's logo by its absolute path",
	state.projects.tide.sphere == "work" and state.projects.tide.path == "/home/me/art/work.png" and state.paths.work == "/home/me/art/work.png")
check("a repository that Discovery found gets it too", state.projects.found ~= nil)
check("a sphere without a logo gives none, and neither does Other", state.projects.moss == nil and state.projects.loose == nil)
check("the sphere's own projects folder, which New agent lists, gets it", state.projects.work ~= nil and state.projects.plain == nil)

local name, mark = Logos.closed(state, "/home/me/work/gone")
check("a closed session's folder gets its sphere's logo", name == "gone" and mark ~= nil and mark.sphere == "work")
check("a closed session in a sphere without a logo gets none", select(2, Logos.closed(state, "/home/me/plain/old")) == nil)
check("a closed session never gives a logo to a project of the same name", select(2, Logos.closed(state, "/home/me/work/loose")) == nil)

check("the same inputs keep the state", Logos.read(state, ctx, repos, HOME) == state)
local moved = Logos.read(state, ctx_of(reg_of([[{"version":2,"spheres":[{"name":"plain","projects_folder":"~/plain","logo":"/p.png"},{"name":"work"}]}]])), repos, HOME)
check("a changed spheres file moves the logos", moved ~= state and moved.projects.tide == nil and moved.projects.moss.path == "/p.png")
check("no sphere with a logo gives no state", Logos.read(moved, ctx_of(reg_of([[{"version":2,"spheres":[{"name":"work"}]}]])), repos, HOME) == nil)

T.done()
