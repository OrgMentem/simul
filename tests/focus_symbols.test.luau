--!nolint
-- Where a Focus symbol's image comes from (lib/focus_symbols.luau): the data
-- folder, then the package, then none, so the badge draws its compass.
local failed = 0
local function check(name: string, ok: boolean, got: any?)
	if ok then print("ok " .. name) return end
	failed += 1
	print("FAIL " .. name .. (if got ~= nil then ": " .. tostring(got) else ""))
end

local files: { [string]: string } = {}
local stub = {
	plugin = { data = "/data", dir = "/package" },
	fs = { read = function(path: string) return files[path] or error("no such file") end },
}
local Sym = require("../lib/focus_symbols")
getfenv(Sym.ids).tern = stub
local cx: any = { blob = function(_, bytes: string) return "blob:" .. bytes end }
local function id(symbol: string): string?
	return Sym.ids({}, cx, { looks = { { symbol = symbol } } } :: any)[symbol]
end

files["/package/assets/focus-symbols/moon.fill.svg"] = "<svg package"
check("the package serves a symbol that the data folder lacks", id("moon.fill") == "blob:<svg package", id("moon.fill"))
files["/data/focus-symbols/moon.fill.svg"] = "<svg data"
check("the data folder wins", id("moon.fill") == "blob:<svg data", id("moon.fill"))
files["/data/focus-symbols/moon.fill.svg"] = "not an image"
check("a broken file in the data folder does not hide the package's", id("moon.fill") == "blob:<svg package", id("moon.fill"))
check("a symbol in neither folder has no image", id("car.fill") == nil, id("car.fill"))
check("a name that leaves the folder is not read", id("../moon") == nil)

if failed > 0 then error(failed .. " failed") end
