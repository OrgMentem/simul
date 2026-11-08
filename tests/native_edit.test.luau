--!strict
-- Run with: luau tests/native_edit.test.luau
-- Native editing (lib/native_edit.luau): Tern sends UTF-16 offsets; Luau text
-- is UTF-8. A caret placed after an emoji, a selection replaced across one, a
-- stale event (keys in flight) and malformed events must all come out right.
local NE = require("../lib/native_edit")

local failures = 0
local function check(name: string, ok: boolean, detail: string?)
	if ok then
		print("ok   " .. name)
	else
		failures += 1
		print("FAIL " .. name .. (if detail then ": " .. detail else ""))
	end
end

local function edit(from: number, to: number, text: string, cursor: number?, len: number?): any
	return { ev = "edit", id = "main.f", from = from, to = to, text = text, cursor = cursor, len = len }
end

-- "a😀é b": a(1) 😀(4 bytes, 2 units) é(2 bytes, 1 unit) space b
local S = "a😀é b"

check("u16_len counts an astral character as two units", NE.u16_len(S) == 6, tostring(NE.u16_len(S)))
check("u16_len of empty text", NE.u16_len("") == 0)
check("u16_to_byte after the emoji", NE.u16_to_byte(S, 3) == 5, tostring(NE.u16_to_byte(S, 3)))
check("u16_to_byte inside the surrogate pair rounds down", NE.u16_to_byte(S, 2) == 1, tostring(NE.u16_to_byte(S, 2)))
check("u16_to_byte after the two-byte é", NE.u16_to_byte(S, 4) == 7, tostring(NE.u16_to_byte(S, 4)))
check("u16_to_byte past the end clamps", NE.u16_to_byte(S, 99) == #S)
check("byte_to_u16 inverts u16_to_byte", NE.byte_to_u16(S, 5) == 3 and NE.byte_to_u16(S, 7) == 4 and NE.byte_to_u16(S, #S) == 6)
check("byte_to_u16 inside a character rounds down", NE.byte_to_u16(S, 3) == 1, tostring(NE.byte_to_u16(S, 3)))
check("chars_to_u16 counts the emoji twice", NE.chars_to_u16(S, 2) == 3 and NE.chars_to_u16(S, 5) == 6)
check("u16_to_chars inverts chars_to_u16", NE.u16_to_chars(S, 3) == 2 and NE.u16_to_chars(S, 6) == 5)
check("u16_to_chars inside the pair rounds down", NE.u16_to_chars(S, 2) == 1)

do
	local t, c = NE.apply(S, edit(3, 3, "", 3, 6))
	check("a click moves only the caret", t == S and c == 3, tostring(t) .. " " .. tostring(c))
end
do
	local t, c = NE.apply(S, edit(1, 4, "X", 2, 6))
	check("typing over a selection across the emoji replaces it", t == "aX b" and c == 2, tostring(t) .. " " .. tostring(c))
end
do
	local t, c = NE.apply(S, edit(0, 6, "", 0, 6))
	check("cut of everything empties the field", t == "" and c == 0)
end
do
	local t = NE.apply(S, edit(0, 1, "Z", 1, 5))
	check("a stale event (len differs) is ignored", t == nil)
end
do
	local t, c = NE.apply("abc", edit(1, 1, "x"))
	check("no len and no cursor: caret after the insert", t == "axbc" and c == 2, tostring(t) .. " " .. tostring(c))
end
do
	local t, c = NE.apply("abc", edit(5, 2, "", 9, 3))
	check("out-of-range offsets clamp", t == "abc" and c == 3, tostring(t) .. " " .. tostring(c))
end
do
	local t, c = NE.apply("ab", edit(1, 1, "x\r\ny", 5, 2), true)
	check("single_line swaps each line break for a space", t == "ax  yb" and c == 5, tostring(t) .. " " .. tostring(c))
end
do
	local t, c = NE.apply("ab", edit(1, 1, "x\ny", 4, 2))
	check("an editor keeps line breaks", t == "ax\nyb" and c == 4, tostring(t) .. " " .. tostring(c))
end
check("a key-shaped event is not an edit", NE.apply("ab", { ev = "focus", id = "main.f" }) == nil)
check("missing offsets are rejected", NE.apply("ab", { ev = "edit", text = "x" }) == nil)
check("NaN offsets are rejected", NE.apply("ab", edit(0 / 0, 1, "x")) == nil)
do
	local bad = "a\255b"
	check("an invalid byte counts as one unit", NE.u16_len(bad) == 3 and NE.u16_to_byte(bad, 2) == 2)
	local t = NE.apply(bad, edit(1, 2, "", 1, 3))
	check("an invalid byte can be deleted", t == "ab", tostring(t))
end

if failures > 0 then
	error(failures .. " native_edit check(s) failed")
end
