--!nonstrict
local F = require("../lib/focus_ui")
local C = require("../lib/contracts")
local U = require("../lib/ui")
local Fake = require("./helpers/fake_ui")
U.use(Fake.ui)
local modes = {
	{"Work", "person.lanyardcard.fill", "systemTealColor", "ansi6"},
	{"Personal", "person.fill", "systemPurpleColor", "ansi5"},
	{"Study", "graduationcap.fill", "systemOrangeColor", "ansi3"},
	{"Sleep", "bed.double.fill", "systemIndigoColor", "ansi4"},
	{"Do Not Disturb", "moon.fill", "systemIndigoColor", "ansi4"},
}
-- The roster's blob ids by symbol; Sleep's bed has one, the others do not.
local symbols = {["bed.double.fill"] = "blob-bed"}
for _, row in modes do
	local mode = F.mode_of(row[1], {looks = {[row[1]] = {symbol = row[2], tint = row[3]}}})
	assert(mode.symbol == row[2] and mode.tone == row[4], row[1])
	local badge = F.badge(mode, nil, symbols)
	assert(Fake.has_class(badge, "ar-fbadge") and Fake.has_class(badge, "ar-ft-" .. row[4]))
	if symbols[row[2]] then
		assert(badge.c[1].k == "image" and badge.c[1].p.blob == "blob-bed", row[1] .. " draws Apple's symbol")
	else
		assert(badge.c[1].k == "icon" and badge.c[1].p.name == F.GLYPH, row[1] .. " without an image shows the compass")
	end
	print("ok badge " .. row[1])
end
local unknownTint = F.mode_of("x", {looks={x={symbol="moon.fill",tint="unknown"}}})
assert(unknownTint.symbol == "moon.fill" and unknownTint.tone == "neutral")
for _, focus in {{}, {looks={}}, {looks={x={tint="systemTealColor"}}}} do
	local m = F.mode_of("x", focus)
	assert(m.symbol == nil and F.badge(m, nil, symbols).c[1].p.name == F.GLYPH)
	assert(m.tone == (if focus.looks and focus.looks.x and focus.looks.x.tint then "ansi6" else "neutral"))
end
assert(F.mode_of("x", nil).symbol == nil and F.mode_of("x", nil).tone == "neutral")
print("ok independent unknown and partial look fallbacks")
local absent = C.read_focus({known={},known_present=false})
local present = C.read_focus({known={},known_present=true})
assert(absent.known_present == false and present.known_present == true)
assert(C.focus_key(absent,true) ~= C.focus_key(present,true))
assert(C.focus_key(absent) == C.focus_key(present))
print("ok known array presence crosses the roster without changing export keys")
