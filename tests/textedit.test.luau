--!nonstrict
-- Run with: luau tests/textedit.test.luau
local TextEdit = require("../lib/textedit")

local failures = 0
local function check(name: string, ok: boolean, detail: string?)
	if ok then
		print("ok   " .. name)
	else
		failures += 1
		print("FAIL " .. name .. (if detail then ": " .. detail else ""))
	end
end

local function buf(text: string, cursor: number?)
	return { text = text, cursor = cursor or utf8.len(text) }
end

local function press(b, key, multiline: boolean?)
	return TextEdit.key(b, key, multiline ~= false)
end

local function typed(b, text: string)
	for _, cp in utf8.codes(text) do
		local char = utf8.char(cp)
		press(b, { name = char, text = char })
	end
end

local function state(b): string
	return string.format("%q cursor=%s anchor=%s", b.text, tostring(b.cursor), tostring(b.anchor))
end

local function is(name: string, b, text: string, cursor: number, anchor: number?)
	check(name, b.text == text and b.cursor == cursor and b.anchor == anchor, state(b))
end

-- Typing, in multi-byte text: the cursor counts characters, not bytes.
do
	local b = buf("")
	typed(b, "héllo 😀")
	is("typing counts characters", b, "héllo 😀", 7)
	press(b, { name = "backspace" })
	is("backspace removes one emoji", b, "héllo ", 6)
	press(b, { name = "left" })
	press(b, { name = "left" })
	is("left steps over a multi-byte letter by character", b, "héllo ", 4)
	press(b, { name = "left" })
	press(b, { name = "left" })
	press(b, { name = "backspace" })
	is("backspace removes a multi-byte letter whole", b, "hllo ", 1)
end

-- Line and text moves, with and without shift.
do
	local b = buf("one two\nthree four", 12)
	press(b, { name = "left", meta = true })
	is("cmd+left goes to the line start", b, "one two\nthree four", 8)
	press(b, { name = "right", meta = true })
	is("cmd+right goes to the line end", b, "one two\nthree four", 18)
	press(b, { name = "up", meta = true })
	is("cmd+up goes to the text start", b, "one two\nthree four", 0)
	press(b, { name = "down", meta = true })
	is("cmd+down goes to the text end", b, "one two\nthree four", 18)
	press(b, { name = "left", meta = true, shift = true })
	is("shift+cmd+left selects to the line start", b, "one two\nthree four", 8, 18)
	press(b, { name = "right" })
	is("right collapses a selection to its end", b, "one two\nthree four", 18)
end

-- Words.
do
	local b = buf("alpha beta  gamma", 17)
	press(b, { name = "left", alt = true })
	is("alt+left goes to the word start", b, "alpha beta  gamma", 12)
	press(b, { name = "left", alt = true })
	is("alt+left again skips the spaces", b, "alpha beta  gamma", 6)
	press(b, { name = "right", alt = true })
	is("alt+right goes to the word end", b, "alpha beta  gamma", 10)
	press(b, { name = "right", alt = true, shift = true })
	is("shift+alt+right selects a word", b, "alpha beta  gamma", 17, 10)
	local c = buf("grüße aus köln", 14)
	press(c, { name = "left", alt = true })
	is("alt+left treats accented letters as word characters", c, "grüße aus köln", 10)
end

-- Vertical moves keep the goal column.
do
	local b = buf("abcdef\nab\nabcdef", 5)
	press(b, { name = "down" })
	is("down clamps to a short line", b, "abcdef\nab\nabcdef", 9)
	press(b, { name = "down" })
	is("down again returns to the goal column", b, "abcdef\nab\nabcdef", 15)
	press(b, { name = "up" })
	press(b, { name = "up" })
	is("up twice returns to the first line", b, "abcdef\nab\nabcdef", 5)
end

-- Deletion.
do
	local b = buf("one two three", 13)
	press(b, { name = "backspace", alt = true })
	is("alt+backspace deletes a word", b, "one two ", 8)
	press(b, { name = "backspace", meta = true })
	is("cmd+backspace deletes to the line start", b, "", 0)
	local c = buf("first\nsecond", 12)
	press(c, { name = "backspace", meta = true })
	is("cmd+backspace stops at the line start", c, "first\n", 6)
	press(c, { name = "backspace", meta = true })
	is("cmd+backspace at a line start joins the line above", c, "first", 5)
	local d = buf("héllo wörld", 3)
	press(d, { name = "left", shift = true })
	press(d, { name = "left", shift = true })
	press(d, { name = "backspace" })
	is("backspace deletes the selection", d, "hlo wörld", 1)
	press(d, { name = "delete" })
	is("delete removes the next character", d, "ho wörld", 1)
end

-- Select all, cut, undo and redo.
do
	local b = buf("keep this", 4)
	press(b, { name = "a", meta = true })
	is("cmd+a selects all", b, "keep this", 9, 0)
	local result, cut = press(b, { name = "x", meta = true })
	check("cmd+x reports the cut text", result == "cut" and cut == "keep this", tostring(result) .. " " .. tostring(cut))
	is("cmd+x removes the selection", b, "", 0)
	press(b, { name = "z", meta = true })
	is("undo after a cut restores the text", b, "keep this", 9, 0)
	press(b, { name = "z", meta = true, shift = true })
	is("shift+cmd+z redoes the cut", b, "", 0)
	local c = buf("", 0)
	press(c, { name = "x", meta = true })
	is("cmd+x without a selection does nothing", c, "", 0)
end

do
	local b = buf("")
	typed(b, "abc")
	press(b, { name = "left" })
	typed(b, "X")
	is("typing in the middle", b, "abXc", 3)
	press(b, { name = "z", meta = true })
	is("undo removes the typing after a move", b, "abc", 2)
	press(b, { name = "z", meta = true })
	is("undo removes the first run of typing", b, "", 0)
	press(b, { name = "z", meta = true })
	is("undo with nothing to undo changes nothing", b, "", 0)
	press(b, { name = "y", meta = true })
	is("redo brings the first run back", b, "abc", 2)
end

-- Enter and paste.
do
	local b = buf("ab", 1)
	local result = press(b, { name = "enter" }, true)
	check("enter in a multi-line field inserts a newline", result == "changed" and b.text == "a\nb" and b.cursor == 2, state(b))
	local c = buf("ab")
	check("enter in a one-line field submits", press(c, { name = "enter" }, false) == "submit" and c.text == "ab")
	check("cmd+enter submits", press(buf("ab"), { name = "enter", meta = true }, true) == "submit")
	check("escape cancels", press(buf("ab"), { name = "escape" }) == "cancel")
	check("tab is not handled", press(buf("ab"), { name = "tab" }) == nil)
end

do
	local b = buf("")
	press(b, { name = "paste", text = "a\r\nb\rc\0d\27e\tf" }, true)
	check("paste keeps newlines and tabs and drops other control characters", b.text == "a\nb\ncd" .. "e\tf", state(b))
	local c = buf("")
	press(c, { name = "paste", text = "a\nb\tc\27" }, false)
	check("paste in a one-line field turns newlines and tabs into spaces", c.text == "a b c", state(c))
	local d = buf("x")
	local result = press(d, { name = "paste", text = "\0\27" })
	check("a paste of only control characters changes nothing", result == "moved" and d.text == "x", state(d))
	local e = buf("")
	press(e, { name = "paste", text = "héllo 😀" })
	is("paste of multi-byte text", e, "héllo 😀", 7)
	local f = buf("hello", 5)
	f.anchor = 0
	press(f, { name = "paste", text = "bye" })
	is("paste replaces a selection", f, "bye", 3)
end

-- Typed text with control characters never enters; Option chords are not typing.
do
	local b = buf("a")
	check("a key whose text has a control character is not typed", press(b, { name = "x", text = "\27" }) == nil and b.text == "a")
	press(b, { name = "q", text = "q", ctrl = true })
	check("a ctrl chord is not typed", b.text == "a", b.text)
	check("an option chord whose text is its own key is not typing", press(buf("a"), { name = "1", text = "1", alt = true }) == nil)
end

-- set puts the cursor at the end and drops history.
do
	local b = buf("")
	typed(b, "abc")
	TextEdit.set(b, "héllo")
	is("set puts the cursor at the end", b, "héllo", 5)
	press(b, { name = "z", meta = true })
	is("set drops the undo history", b, "héllo", 5)
end

if failures > 0 then
	error(failures .. " checks failed")
end
print("all checks passed")
