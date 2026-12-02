--!nonstrict
-- The Mac's own Focus (lib/mac_focus.luau): parsing Apple's two files,
-- the focus file text it hands lib/focus.luau, and reads through a fake fs.
-- Hand-written synthetic documents; no private DB data.
local Mac = require("../lib/mac_focus")
local J = require("../lib/ojson")
local Spheres = require("../lib/spheres")

local function eq(actual, expected, label)
	assert(actual == expected, "FAIL " .. label .. ": got " .. tostring(actual) .. ", expected " .. tostring(expected))
	print("ok " .. label)
end

-- Lua tables to JSON text: string-keyed tables are objects, sequences arrays.
local function enc(v): string
	if type(v) == "string" then return J.quote(v) end
	if type(v) == "number" then return tostring(v) end
	if type(v) == "boolean" then return tostring(v) end
	if #v > 0 or next(v) == nil then
		local parts = {}
		for _, x in v do table.insert(parts, enc(x)) end
		return "[" .. table.concat(parts, ",") .. "]"
	end
	local keys = {}
	for k in v do table.insert(keys, k) end
	table.sort(keys)
	local parts = {}
	for _, k in keys do table.insert(parts, J.quote(k) .. ":" .. enc(v[k])) end
	return "{" .. table.concat(parts, ",") .. "}"
end

local function assertions(...): any
	local records = {}
	for _, r in { ... } do
		table.insert(records, { assertionStartDateTimestamp = r[2], assertionDetails = { assertionDetailsModeIdentifier = r[1] } })
	end
	return { data = { if #records > 0 then { storeAssertionRecords = records } else { storeInvalidationRecords = {} } } }
end

local function config(): any
	return { data = { { modeConfigurations = {
		["com.apple.focus.work"] = { mode = { name = "Work", symbolImageName = "person.lanyardcard.fill", tintColorName = "systemTealColor" } },
		["com.apple.donotdisturb.mode.default"] = { mode = { name = "Do Not Disturb", symbolImageName = "moon.fill", tintColorName = "systemIndigoColor" } },
		["com.apple.focus.reduce-interruptions"] = { mode = { name = "Reduce Interruptions", symbolImageName = "moon.fill", symbolDescriptorImageName = "_gm", tintColorName = "systemIndigoColor" } },
		-- A person's own Focus: an identifier made from its symbol, any name.
		["com.apple.donotdisturb.mode.leaffill"] = { mode = { name = "Deep Work ✦", symbolImageName = "leaf.fill", tintColorName = "systemGreenColor", semanticType = -1 } },
		["com.apple.donotdisturb.mode.8F3C2A"] = { mode = { name = "Café", symbolImageName = "cup.and.saucer.fill", tintColorName = "systemBrownColor", semanticType = -1 } },
	} } } }
end

local function parse(a, c) return Mac.parse(J.decode(enc(a)), J.decode(enc(c))) end

-- Parsing ---------------------------------------------------------------------------------
local p = parse(assertions(), config())
eq(p.error, nil, "parse: no active record means no Focus")
eq(p.mode, nil, "parse: no Focus on")
eq(table.concat(p.modes, ","), "Café,Deep Work ✦,Do Not Disturb,Reduce Interruptions,Work", "parse: every Focus, a person's own included, sorted")
eq(p.looks["Deep Work ✦"].symbol, "leaf.fill", "parse: own Focus keeps its symbol")
eq(p.looks["Deep Work ✦"].tint, "systemGreenColor", "parse: own Focus keeps its tint")
eq(p.looks["Reduce Interruptions"].symbol, "_gm", "parse: Apple's own glyph beats the stand-in moon")
eq(parse(assertions({ "com.apple.donotdisturb.mode.leaffill", 5 }), config()).mode, "Deep Work ✦", "parse: an own Focus is the active one")
eq(parse(assertions({ "com.apple.donotdisturb.mode.8F3C2A", 5 }), config()).mode, "Café", "parse: any identifier maps through its name")
eq(parse(assertions({ "com.apple.focus.work", 10 }, { "com.apple.donotdisturb.mode.leaffill", 20 }), config()).mode, "Deep Work ✦", "parse: the latest start wins")
eq(parse(assertions({ "com.apple.focus.work", 10 }, { "com.apple.donotdisturb.mode.leaffill", 10 }), config()).mode, "Work", "parse: a tie keeps array order")
eq(parse(assertions({ "com.apple.focus.work" }, { "com.apple.donotdisturb.mode.leaffill", 1 }), config()).mode, "Deep Work ✦", "parse: a missing date sorts last")
eq(parse(assertions({ "gone" }), config()).error, "unknown", "parse: an unknown identifier names nothing")
local dup = config()
dup.data[1].modeConfigurations["zzz"] = { mode = { name = "Work", symbolImageName = "wrong" } }
p = parse(assertions(), dup)
eq(#p.modes, 5, "parse: a repeated name once")
eq(p.looks.Work.symbol, "person.lanyardcard.fill", "parse: a repeated name keeps the lowest identifier's look")
eq(parse({}, config()).error, "assertions", "parse: no assertions store")
eq(parse(assertions(), {}).error, "configurations", "parse: no configurations store")
eq(Mac.parse(nil, nil).error, "configurations", "parse: undecodable files")

-- The text lib/focus.luau reads ----------------------------------------------------------
local text = Mac.text(parse(assertions({ "com.apple.donotdisturb.mode.leaffill", 5 }), config()))
local spheres_file = Spheres.read('{"version":2,"spheres":[{"name":"garden","projects_folder":"~/garden","modes":["Deep Work ✦"]}]}')
local focus = Spheres.focus(text, spheres_file)
eq(focus.mode, "Deep Work ✦", "text: Simul reads the own Focus's name")
eq(focus.view and focus.view[1], "garden", "text: a sphere mapped to an own Focus is in view")
eq(Spheres.looks(text)["Deep Work ✦"].tint, "systemGreenColor", "text: looks carry over")
eq(#Spheres.known(text), 5, "text: every Focus is known")
eq(J.get(J.decode(text), "by"), Mac.BY, "text: by names the Mac")
eq(Spheres.focus(Mac.text(parse(assertions(), config())), spheres_file).how, "none", "text: no Focus on")

-- Reading ---------------------------------------------------------------------------------
local files: { [string]: any } = {}
local fs = { read = function(path)
	local v = files[path]
	if v == nil then error(path .. ": No such file or directory (os error 2)") end
	if v == false then error(path .. ": Operation not permitted (os error 1)") end
	return v
end }
local env = { HOME = "/Users/u" }
local function getenv(k) return env[k] end
local db = "/Users/u/Library/DoNotDisturb/DB/"
Mac.reset()
local t, why = Mac.read(fs, getenv)
eq(t == nil and why, "absent", "read: no files (not a Mac) is absent")
files[db .. "ModeConfigurations.json"], files[db .. "Assertions.json"] = false, false
t, why = Mac.read(fs, getenv)
eq(t == nil and why, "denied", "read: TCC refusal is denied (no Full Disk Access)")
files[db .. "ModeConfigurations.json"], files[db .. "Assertions.json"] = enc(config()), enc(assertions({ "com.apple.focus.work", 1 }))
t = Mac.read(fs, getenv)
eq(Spheres.focus(t, spheres_file).mode, "Work", "read: the active Focus")
files[db .. "Assertions.json"] = '{"data":[{"storeAssertionRecords":[{"assertionDetails"'
eq(Mac.read(fs, getenv), t, "read: a half-written file keeps the last good Focus")
files[db .. "Assertions.json"] = enc(assertions())
eq(Spheres.focus(Mac.read(fs, getenv), spheres_file).how, "none", "read: the Focus ends")
files[db .. "Assertions.json"] = false
t, why = Mac.read(fs, getenv)
eq(t == nil and why, "denied", "read: losing access is news, not the last good Focus")
env.SIMUL_FIXTURE = "1"
Mac.reset()
t, why = Mac.read(fs, getenv)
eq(t == nil and why, "absent", "read: a sandbox never reads the real Focus")
env.SIMUL_MAC_FOCUS_DB = "/Users/u/elsewhere"
eq(Mac.folder(getenv), nil, "read: a sandbox folder must be temporary")
env.SIMUL_MAC_FOCUS_DB = "/tmp/fake-db"
eq(Mac.folder(getenv), "/tmp/fake-db", "read: a sandbox reads its temp folder")

-- The poll: a written focus file wins; without one the Mac's Focus ----------------------
local F = require("../lib/focus")
local db2 = "/tmp/mac-focus-test/db/"
local disk: { [string]: any } = {
	["/tmp/mac-focus-test/config/simul/spheres.json"] = '{"version":2,"spheres":[{"name":"garden","projects_folder":"~/garden","modes":["Deep Work ✦"]},{"name":"dev","projects_folder":"~/dev","modes":["Work"]}]}',
	[db2 .. "ModeConfigurations.json"] = enc(config()),
	[db2 .. "Assertions.json"] = enc(assertions({ "com.apple.donotdisturb.mode.leaffill", 3 })),
}
local pio = {
	getenv = function(k) return ({ HOME = "/Users/u", XDG_CONFIG_HOME = "/tmp/mac-focus-test/config", XDG_STATE_HOME = "/tmp/mac-focus-test/state",
		SIMUL_FIXTURE = "1", SIMUL_MAC_FOCUS_DB = "/tmp/mac-focus-test/db" })[k] end,
	fs = { exists = function(path) return disk[path] ~= nil end, read = function(path)
		local v = disk[path]
		if v == nil then error(path .. ": No such file or directory (os error 2)") end
		if v == false then error(path .. ": Operation not permitted (os error 1)") end
		return v
	end },
	now = function() return 0 end,
}
Mac.reset()
local agents = { { pane = 1, cwd = "/Users/u/garden/app" }, { pane = 2, cwd = "/Users/u/dev/x" } }
F.poll(agents, pio, { [1] = true, [2] = true })
eq(F.current.focus.source, "mac", "poll: with no focus file Simul follows the Mac")
eq(F.current.focus.mode, "Deep Work ✦", "poll: a person's own Focus is the mode")
eq(F.matches(1) and not F.matches(2), true, "poll: an own Focus shows only its spheres")
disk["/tmp/mac-focus-test/state/simul/focus.json"] = '{"version":1,"mode":"Work","by":"my-hook"}'
F.poll(agents, pio, { [1] = true, [2] = true })
eq(F.current.focus.source == "file" and F.current.focus.mode == "Work", true, "poll: a written focus file wins over the Mac")
disk["/tmp/mac-focus-test/state/simul/focus.json"] = '{"version":3,"mode":"Work"}'
F.poll(agents, pio, { [1] = true, [2] = true })
eq(F.current.focus.source, "mac", "poll: a file of another version is no writer; the Mac again")
disk["/tmp/mac-focus-test/state/simul/focus.json"] = nil
disk[db2 .. "Assertions.json"], disk[db2 .. "ModeConfigurations.json"] = false, false
F.poll(agents, pio, { [1] = true, [2] = true })
eq(F.current.focus.source == nil and F.current.focus.blocked == "denied", true, "poll: no Full Disk Access is blocked, denied")
eq(F.matches(2), true, "poll: blocked shows every agent")
