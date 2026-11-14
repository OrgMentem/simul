--!nonstrict
local radar = require("../radar")
local Sheets = require("../lib/v_sheets")
assert(radar.settings(nil).domain_focus == false)
assert(radar.settings({domain_focus="true"}).domain_focus == false)
assert(radar.settings({domain_focus=true}).domain_focus == true)
assert(radar.toggle(radar.settings(nil), "domain_focus").domain_focus == true)
assert(radar.toggle(radar.settings({domain_focus=true}), "domain_focus").domain_focus == false)
for _, row in Sheets.SETTINGS do
	for _, value in row do assert(value ~= "domain_focus", "the switch has no settings row") end
end
print("ok   hidden domain_focus setting: default, validation, toggle, no UI row")
