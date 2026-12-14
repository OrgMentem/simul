--!strict
-- Run with: luau tests/tern_prefs.test.luau
-- Tern settings that conflict with Simul (lib/tern_prefs.luau): the window
-- stores what it reads, the route only opens Tern's Settings, and Settings ›
-- Alerts shows a row only while a conflicting setting is on.
local P = require("../lib/tern_prefs")
local Fake = require("./helpers/fake_ui")
local U = require("../lib/ui")
U.use(Fake.ui)

local T = require("./helpers/check")
local check = T.check

local store: { [string]: any } = {}
local api: any = {
	kv = {
		get = function(key: string): any return store[key] end,
		set = function(key: string, value: any) store[key] = value end,
	},
	json = { encode = function(v: any): string
		local keys = {}
		for k, x in v do table.insert(keys, k .. "=" .. tostring(x)) end
		table.sort(keys)
		return table.concat(keys, ",")
	end },
	log = { warn = function() end },
	now = function(): number return 0 end,
}
local writes = 0
local commands: { string } = {}
local cx: any = {
	settings = {
		get = function(_self: any, _key: string): any return nil end,
		describe = function(_self: any, _key: string): any return { default = true } end,
		set = function() writes += 1 end,
		set_many = function() writes += 1 end,
	},
	command = function(_self: any, id: string) table.insert(commands, id) end,
}

P.publish(cx, api, 100)
local stored = P.read(store[P.KEY])
check("publish stores Tern's value, an unset one at its default",
	stored ~= nil and stored["agents.summon_needs_attention"] == true)
check("the notification setting is not Simul's business", P.read({ ["agents.notify_needs_attention"] = true }) ~= nil
	and next(P.read({ ["agents.notify_needs_attention"] = true }) :: any) == nil)

local answer = P.route({ url = P.OPEN }, cx)
check("Open Tern Settings runs Tern's preferences command and writes nothing",
	answer ~= nil and answer.handled and #commands == 1 and commands[1] == "preferences" and writes == 0)
P.route({ url = P.ROUTE .. "set?key=agents.summon_needs_attention&on=0" }, cx)
check("the old write link changes nothing", writes == 0 and #commands == 1)
check("another scheme is not this route", P.route({ url = "tern-simul-move://x" }, cx) == nil)

local rows = P.rows({ ["agents.summon_needs_attention"] = true })
check("a conflicting setting that is on gets one row with Open Tern Settings",
	#rows == 1 and string.find(Fake.text(rows[1]), "Bring to the middle", 1, true) ~= nil
		and string.find(Fake.text(rows[1]), "recommended", 1, true) == nil
		and Fake.by_class(rows[1], "ar-choice")[1].p.actions.click == "tern-settings")
check("no row while it is off or unread",
	#P.rows({ ["agents.summon_needs_attention"] = false }) == 0 and #P.rows(nil) == 0 and #P.rows({}) == 0)

T.done()
