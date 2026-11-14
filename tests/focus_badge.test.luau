--!nonstrict
local F = require("../lib/focus_ui")
local C = require("../lib/contracts")
local U = require("../lib/ui")
local Fake = require("./helpers/fake_ui")
U.use(Fake.ui)
local modes = {
	{"Work", "person.lanyardcard.fill", "systemTealColor", "laptop", "ansi6"},
	{"Personal", "person.fill", "systemPurpleColor", "user", "ansi5"},
	{"Study", "graduationcap.fill", "systemOrangeColor", "brain", "ansi3"},
	{"Sleep", "bed.double.fill", "systemIndigoColor", "power", "ansi4"},
	{"Do Not Disturb", "moon.fill", "systemIndigoColor", "moon", "ansi4"},
	{"Reduce Interruptions", "moon.fill", "systemIndigoColor", "moon", "ansi4"},
}
for _, row in modes do
	local mode = F.mode_of(row[1], {looks = {[row[1]] = {symbol = row[2], tint = row[3]}}})
	assert(mode.icon == row[4] and mode.tone == row[5], row[1])
	local badge = F.badge(mode)
	assert(Fake.has_class(badge, "ar-fbadge") and Fake.has_class(badge, "ar-ft-" .. row[5]))
	assert(badge.c[1].k == "icon" and badge.c[1].p.name == row[4])
	print("ok badge " .. row[1])
end
local unknownSymbol = F.mode_of("x", {looks={x={symbol="unknown",tint="systemTealColor"}}})
assert(unknownSymbol.icon == F.GLYPH and unknownSymbol.tone == "ansi6")
local unknownTint = F.mode_of("x", {looks={x={symbol="moon.fill",tint="unknown"}}})
assert(unknownTint.icon == "moon" and unknownTint.tone == "neutral")
for _, focus in {{}, {looks={}}, {looks={x={symbol="moon.fill"}}}, {looks={x={tint="systemTealColor"}}}} do
	local m = F.mode_of("x", focus)
	assert(m.icon == (if focus.looks and focus.looks.x and focus.looks.x.symbol then "moon" else F.GLYPH))
	assert(m.tone == (if focus.looks and focus.looks.x and focus.looks.x.tint then "ansi6" else "neutral"))
end
assert(F.mode_of("x", nil).icon == F.GLYPH and F.mode_of("x", nil).tone == "neutral")
print("ok independent unknown and partial look fallbacks")
local absent = C.read_focus({known={},known_present=false})
local present = C.read_focus({known={},known_present=true})
assert(absent.known_present == false and present.known_present == true)
assert(C.focus_key(absent,true) ~= C.focus_key(present,true))
assert(C.focus_key(absent) == C.focus_key(present))
print("ok known array presence crosses the roster without changing export keys")
