--!strict
-- Focus structure decisions (brief 2b2a, 2026-11-14).
-- 1. Roster badges and the matrix read list.focus.known/looks, never files.
--    Before the first enabled poll they show registry modes with the neutral
--    compass fallback. The next list supplies the looks. known_present records
--    whether the usable focus file has a modes array (including an empty one).
-- 2. Columns: known modes in writer order; current mode if absent; registry
--    modes in first-appearance order. A registry name missing from a present
--    modes array has a dim fallback badge and a quiet alert mark. Only info
--    explains it. An absent array never implies that a name became stale.
-- 3. Without a focus file, show registry modes. With no mode names, retain
--    domain rows, no columns, one quiet state line and info. With no registry,
--    match Bases' pending-file state, not its pending seed domains as real data.
-- 4. Named C13 exception: Apple's moon identity stays INSIDE its filled tinted
--    mode badge. Radar snooze remains a bare outline moon, never a filled badge.
--    Compare both in one sandbox shot before accepting the distinction.
-- 5. Every project card appears once, under the first matching registry domain
--    in list.focus.view (all domains when nil). A past-only card uses its folder.
--    Each group has its own repos card AFTER its project cards, containing only
--    its repos. Unmatched cards use no domain; no card means no header.
--    Keep the engaged-target rule: a retained out-of-view card needs a group
--    until its editor/sheet releases the keys; do not drop it during grouping.
-- Off: no page 4 (key 4 does nothing), badges, headers, new nodes or classes.
-- No session override here; groups use list.focus.view only.
-- CSS measured before edits: 228471 loaded bytes. Reserve 12171 loaded bytes
-- for 2b2b: prototype b.css 11-65,93-120 (6204); c.css 2-45,101-125 (5340);
-- d.css 1-24 (627), stripped with tern-plugin-kit's css-strip. This conservative
-- envelope includes C's unused menu rules and B's shared settings selectors.
-- Under the 253952-byte gate, 2b2a may add at most 13310 bytes. No style removed.

local U = require("./ui")
local C = require("./contracts")
local D = require("./domains")
local Bases = require("./bases")

local F = {}

-- Apple names map to the nearest Tern glyph and a theme colour, not a palette.
F.TINTS = {
	systemTealColor = "ansi6", systemCyanColor = "ansi14", systemMintColor = "ansi14",
	systemIndigoColor = "ansi4", systemBlueColor = "ansi12", systemPurpleColor = "ansi5",
	systemPinkColor = "ansi13", systemRedColor = "ansi1", systemOrangeColor = "ansi3",
	systemYellowColor = "ansi11", systemGreenColor = "ansi2", systemBrownColor = "ansi3",
	systemGrayColor = "neutral",
} :: { [string]: string }
F.SYMBOLS = {
	["person.lanyardcard.fill"] = "laptop", ["person.fill"] = "user",
	["graduationcap.fill"] = "brain", ["book.fill"] = "brain",
	["bed.double.fill"] = "power", ["moon.fill"] = "moon",
	["car.fill"] = "compass", ["figure.run"] = "footprints",
	["gamecontroller.fill"] = "sparkle", ["lightbulb.fill"] = "lightbulb",
	["waveform"] = "wave",
} :: { [string]: string }
F.GLYPH = "compass"

export type Mode = { name: string, icon: string, tone: string }

function F.mode_of(name: string, focus: C.Focus?): Mode
	local look = if focus ~= nil and focus.looks ~= nil then focus.looks[name] else nil
	return {
		name = name,
		icon = (if look ~= nil and look.symbol ~= nil then F.SYMBOLS[look.symbol] else nil) or F.GLYPH,
		tone = (if look ~= nil and look.tint ~= nil then F.TINTS[look.tint] else nil) or "neutral",
	}
end

-- Every mode badge uses this one node. Callers gate the entire surface.
function F.badge(mode: Mode, class: string?): any
	return U.el("span", {
		key = "badge", class = "ar-fbadge ar-ft-" .. mode.tone .. (if class ~= nil then " " .. class else ""),
		title = mode.name,
	}, { U.icon(mode.icon) })
end

return F
