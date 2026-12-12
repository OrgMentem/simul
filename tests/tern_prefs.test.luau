--!strict
-- Run with: luau tests/tern_prefs.test.luau
-- Tern's alert settings in Settings › Alerts (lib/tern_prefs.luau): the
-- window stores them, a tap sets only a known key, and the rows mark the
-- recommended value.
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
local tern_settings: { [string]: any } = { ["agents.summon_needs_attention"] = true }
local toasts = 0
local cx: any = {
	settings = {
		get = function(_self: any, key: string): any return tern_settings[key] end,
		describe = function(_self: any, key: string): any
			return { default = if key == "agents.notify_needs_attention" then true else false }
		end,
		set = function(_self: any, key: string, value: any) tern_settings[key] = value end,
	},
	toast = function() toasts += 1 end,
}

P.publish(cx, api, 100)
local stored = P.read(store[P.KEY])
check("publish stores Tern's values, an unset one at its default",
	stored ~= nil and stored["agents.summon_needs_attention"] == true and stored["agents.notify_needs_attention"] == true)

local answer = P.route({ url = P.url("agents.summon_needs_attention", false) }, cx, api)
stored = P.read(store[P.KEY])
check("a tap sets the known key and publishes again at once",
	answer ~= nil and answer.handled and tern_settings["agents.summon_needs_attention"] == false
		and stored ~= nil and stored["agents.summon_needs_attention"] == false)

P.route({ url = P.ROUTE .. "set?key=terminal.font_size&on=1" }, cx, api)
check("an unknown key changes nothing", tern_settings["terminal.font_size"] == nil and toasts == 0)
check("another scheme is not this route", P.route({ url = "tern-simul-move://x" }, cx, api) == nil)
check("read keeps booleans of known keys only",
	P.read({ ["agents.summon_needs_attention"] = "yes", other = true }) ~= nil
		and next(P.read({ ["agents.summon_needs_attention"] = "yes", other = true }) :: any) == nil
		and P.read("x") == nil)

local rows = P.rows({ ["agents.summon_needs_attention"] = true })
local first = Fake.by_class(rows[1], "ar-choice")
check("a row draws On and Off, the value lit and the recommended one marked",
	#rows == 2 and #first == 2 and Fake.has_class(first[1], "is-on") and not Fake.has_class(first[2], "is-on")
		and string.find(Fake.text(rows[1]), "(recommended)", 1, true) ~= nil
		and first[2].p.actions.click == "tern-pref=agents.summon_needs_attention:off")
check("a value Simul has not read says so", string.find(Fake.text(rows[2]), "no value from Tern", 1, true) ~= nil)

T.done()
