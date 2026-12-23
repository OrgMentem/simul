--!nonstrict
-- Run with: luau tests/auto_logos.test.luau
-- The logo that a project shows on its own (lib/auto_logos.luau).
local Defaults = require("../lib/logo_defaults")
local Auto -- after the template file below is known

local function check(message, condition)
	assert(condition, message)
	print("ok " .. message)
end

local function svg(w, h, more) return string.format('<svg viewBox="0 0 %d %d">%s</svg>', w, h, more or "") end
local function png(w, h) return "\137PNG\r\n\26\n\0\0\0\13IHDR" .. string.pack(">I4I4", w, h) .. "\8\2\0\0\0crc4\0\0\0\0IDATcrc4\0\0\0\0IEND\174\66\96\130" end
local template = svg(8, 8, "vite")
Defaults[#template .. ":" .. 2049102716] = true
Auto = require("../lib/auto_logos")

local files = {}
local reads = 0
local fs = { read = function(path) reads += 1; return files[path] or error("none") end, write = function(path, text) files[path] = text end }
local function choose(pictures) return Auto.choose(fs, pictures) end

files = { ["/wide.svg"] = svg(300, 60), ["/near.svg"] = svg(150, 100), ["/tall.svg"] = svg(100, 150), ["/square.png"] = png(64, 64), ["/tiny.png"] = png(32, 32),
	["/cut.svg"] = "<svg", ["/template.svg"] = template }
check("the first square image is the logo", choose({ { "/square.png" }, { "/near.svg" } }) == "/square.png")
check("a wide one waits for a square one, and shows when there is none", choose({ { "/near.svg" }, { "/tall.svg" }, { "/square.png" } }) == "/square.png"
	and choose({ { "/near.svg" }, { "/tall.svg" } }) == "/near.svg" and choose({ { "/near.svg", "/square.png" } }) == "/square.png")
check("a wordmark and a tiny image are none", choose({ { "/wide.svg" }, { "/tiny.png" } }) == nil)
check("a damaged file gives way to the next file of its picture", choose({ { "/cut.svg", "/square.png" } }) == "/square.png")
check("a template's logo is none", choose({ { "/template.svg" } }) == nil and choose({ { "/template.svg", "/square.png" } }) == "/square.png")
check("a wide file gives way to a square one of the same picture", choose({ { "/wide.svg", "/square.png" } }) == "/square.png")
reads = 0
local many = {}
for i = 1, 20 do many[i] = { "/none" .. i } end
check("one project costs twelve reads at most", choose(many) == nil and reads == 12)
check("many sizes of a wordmark do not keep the icon away", choose({ { "/wide.svg", "/wide.svg", "/wide.svg", "/wide.svg", "/wide.svg", "/wide.svg" },
	{ "/wide.svg", "/wide.svg", "/wide.svg", "/wide.svg" }, { "/wide.svg", "/wide.svg", "/wide.svg", "/wide.svg" }, { "/square.png" } }) == "/square.png")

-- A Tern that runs what it is told to when the test says so.
local timers, runs, changes = {}, {}, {}
local now = os.time()
local api = {
	runtime = { os = "macos" }, getenv = function() return "/home/me" end, plugin = { data = "/data" }, fs = fs,
	json = { encode = function(value) return value end, decode = function(value) return value end },
	timer = function(_, run) table.insert(timers, run) end,
	process = { run = function(argv, _, done) table.insert(runs, { argv = argv, done = done }) end },
}
local function settle() while #timers > 0 do table.remove(timers, 1)() end end
local function start() return Auto.new(api, function(path) table.insert(changes, path) end) end
files = { ["/w/a/logo.svg"] = svg(8, 8), ["/w/b/logo.svg"] = svg(9, 9) }
local state = start()
check("nothing is known at first", Auto.want(state, "/w/a", "a") == nil and Auto.want(state, "/w/b", "b") == nil and Auto.want(state, "/w/c", "c") == nil)
Auto.want(state, "/w/a", "a")
settle()
check("one project is searched at a time", #runs == 1 and table.find(runs[1].argv, "/w/a") ~= nil)
runs[1].done({ status = 0, stdout = "/w/a/.git\0/w/a/logo.svg\0" })
check("a found logo is told at once", Auto.want(state, "/w/a", "a") == "/w/a/logo.svg" and changes[1] == "/w/a/logo.svg")
settle()
runs[2].done({ status = 0, stdout = "/w/b/logo.svg\0" })
settle()
runs[3].done({ status = 1, stdout = "" })
settle()
check("each project once; one without a logo changes nothing", #runs == 3 and #changes == 2 and Auto.want(state, "/w/c", "c") == nil and #timers == 0)
check("the home folder and those above it are never searched", Auto.want(state, "/home/me", "me") == nil and Auto.want(state, "/", "root") == nil and #timers == 0)

state = start()
check("the next start knows the logos without a search", Auto.want(state, "/w/a", "a") == "/w/a/logo.svg" and Auto.want(state, "/w/c", "c") == nil and #timers == 0)
state.entries["/w/a"].at = now - 90000
files["/data/" .. Auto.FILE]["/w/a"].at = now - 90000
check("after a day it shows and is searched again", Auto.want(state, "/w/a", "a") == "/w/a/logo.svg" and #timers == 1)
settle()
runs[4].done({ status = -1, stdout = "" })
settle()
check("a search that took too long keeps what it had", Auto.want(state, "/w/a", "a") == "/w/a/logo.svg" and #timers == 0)
state.entries["/w/a"].at = now - 1800
Auto.want(state, "/w/a", "a")
Auto.lost(state, "/w/a", "a")
check("for an hour it gets no other try, also when its logo does not load", #timers == 0 and #runs == 4)
state.entries["/w/a"].at = now - 3700
Auto.want(state, "/w/a", "a")
check("then it does", #timers == 1)
settle()
runs[5].done({ status = 0, stdout = "/w/a/logo.svg\0" })
settle()
Auto.lost(state, "/w/a", "a")
check("a file that does not load right after a search starts no other", #timers == 0)
state.entries["/w/a"].at = now - 120
Auto.lost(state, "/w/a", "a")
settle()
runs[6].done({ status = 0, stdout = "" })
settle()
check("later it does, and a logo that has gone goes", #runs == 6 and Auto.want(state, "/w/a", "a") == nil and changes[#changes] == "/w/a/logo.svg")
Auto.want(state, "/w/a", "a", true)
settle()
check("the open menu searches a fresh project again", #runs == 7)
runs[7].done({ status = 0, stdout = "/w/a/logo.svg\0" })
settle()
state.entries["/w/b"].at = now - 40 * 86400
Auto.want(state, "/w/c", "c", true)
settle()
runs[8].done({ status = 0, stdout = "" })
settle()
local kept = files["/data/" .. Auto.FILE]
check("a folder that nobody asks about leaves the file after a month", kept["/w/a"].path == "/w/a/logo.svg" and kept["/w/b"] == nil and kept["/w/c"] ~= nil)
-- A failed search is the latest one: the merge with the file keeps it.
files["/data/" .. Auto.FILE] = { ["/w/d"] = { at = now - 100 } }
files["/w/d/logo.svg"], files["/w/d/icon.svg"] = svg(8, 8), svg(8, 8)
state = start()
local at = #runs
local function search(result)
	Auto.want(state, "/w/d", "d", true)
	settle()
	at += 1
	runs[at].done(result)
	settle()
	return state.entries["/w/d"]
end
local cut = search({ status = -1, stdout = "/w/d/logo.svg\0" })
check("a search cut short after it found a logo shows it, and tries again soon", cut.path == "/w/d/logo.svg" and cut.failed and os.time() - cut.at <= 2)
check("a complete one ends that", search({ status = 0, stdout = "/w/d/logo.svg\0" }).failed == nil)
check("a folder that is away for now keeps its logo", search({ status = 1, stdout = "" }).path == "/w/d/logo.svg" and state.entries["/w/d"].failed == true)
local other = search({ status = 1, stdout = "/w/d/icon.svg\0" })
check("one unreadable folder of many spoils no search", other.path == "/w/d/icon.svg" and other.failed == nil)
files["/w/d/icon.svg"] = nil
check("a cut search takes a new logo when the old file has gone", search({ status = -1, stdout = "/w/d/logo.svg\0" }).path == "/w/d/logo.svg")
check("the file remembers the failure", start().entries["/w/d"].failed == true)

-- Two windows: each keeps what the other found.
files["/data/" .. Auto.FILE] = nil
local one, two = start(), start()
Auto.want(one, "/w/a", "a")
settle()
runs[14].done({ status = 0, stdout = "/w/a/logo.svg\0" })
settle()
Auto.want(two, "/w/b", "b")
settle()
runs[15].done({ status = 0, stdout = "/w/b/logo.svg\0" })
settle()
kept = files["/data/" .. Auto.FILE]
check("two windows keep each other's logos", kept["/w/a"].path == "/w/a/logo.svg" and kept["/w/b"].path == "/w/b/logo.svg" and Auto.want(two, "/w/a", "a") == "/w/a/logo.svg")
for i = 1, 700 do two.entries["/w/n" .. i] = { at = now - i } end
Auto.want(two, "/w/c", "c")
settle()
runs[16].done({ status = 0, stdout = "" })
settle()
local count = 0
for _ in files["/data/" .. Auto.FILE] do count += 1 end
check("the file keeps the 500 folders searched last", count == 500 and files["/data/" .. Auto.FILE]["/w/c"] ~= nil and files["/data/" .. Auto.FILE]["/w/n600"] == nil)
-- A failure while one project's result is read.
state = start()
state.changed = function() error("a view that fails") end
Auto.want(state, "/w/a2", "a2")
Auto.want(state, "/w/b2", "b2")
settle()
files["/w/a2/logo.svg"] = svg(8, 8)
pcall(runs[17].done, { status = 0, stdout = "/w/a2/logo.svg\0" })
settle()
check("a search that fails does not hold up the next project", #runs == 18 and table.find(runs[18].argv, "/w/b2") ~= nil)
runs[18].done({ status = 1, stdout = "" })
settle()
state.folders = { by_name = { b2 = "/w/b2" } }
Auto.again(state, "none")
Auto.again(state, "b2")
settle()
check("the menu searches the folder that the mark is from", #runs == 19 and table.find(runs[19].argv, "/w/b2") ~= nil)
files["/data/" .. Auto.FILE] = { ["/w/a"] = "x", ["/w/b"] = { at = "x" }, ["/w/c"] = { at = 5, path = 7 }, [3] = {} }
check("a damaged file gives nothing", next(start().entries) == "/w/c" and start().entries["/w/c"].path == nil)
api.process.run = function() error("no process") end
state = start()
Auto.want(state, "/w/z", "z")
settle()
check("a search that cannot start ends", not state.busy and Auto.want(state, "/w/z", "z") == nil and #timers == 0)
api.runtime.os = "ios"
check("a phone searches nothing", Auto.want(start(), "/w/y", "y") == nil and #timers == 0)
print("all checks passed")
