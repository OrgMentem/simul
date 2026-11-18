--!nonstrict
local simul = require("../simul")
local Sheets = require("../lib/v_sheets")
assert(simul.settings(nil).domain_focus == false)
assert(simul.settings({domain_focus="true"}).domain_focus == false)
assert(simul.settings({domain_focus=true}).domain_focus == true)
assert(simul.toggle(simul.settings(nil), "domain_focus").domain_focus == true)
assert(simul.toggle(simul.settings({domain_focus=true}), "domain_focus").domain_focus == false)
local found = false
for _, row in Sheets.SETTINGS do
	if row.name == "domain_focus" then
		assert(row.label == "Show areas (experimental)" and row.default == false)
		found = true
	end
end
assert(found, "the experimental switch has a settings row")
print("ok   domain_focus setting: default, validation, toggle, experimental UI row")
