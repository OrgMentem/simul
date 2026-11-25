--!nonstrict
-- Pure text-field editing for the Simul reply editor (lib/reply.luau).
-- `cursor` and `anchor` count Unicode characters, not UTF-8 bytes. Mac keys:
-- ⌘←/→ line start and end, ⌥←/→ words, ⌘↑/↓ text start and end, ⇧ selects.
-- buf = { text, cursor, anchor?, undo?, redo?, _column?, _typing? }; `anchor` ~= `cursor` means a selection.
-- Tern's own props and its native `edit` events count UTF-16 units: `cursor16`,
-- `anchor16` and `native` convert at that boundary (lib/native_edit.luau).
local NativeEdit = require("./native_edit")

local TextEdit = {}

local HISTORY = 200

local function chars_of(text)
	local out = {}
	for char in string.gmatch(text, utf8.charpattern) do out[#out + 1] = char end
	return out
end

local function length(text)
	local _, count = string.gsub(text, utf8.charpattern, "")
	return count
end

local function bound(value, total)
	return math.clamp(math.floor(value or 0), 0, total)
end

-- Clamp cursor and anchor; an anchor equal to the cursor is no selection.
local function normalize(buf, total)
	buf.cursor = bound(buf.cursor, total)
	if buf.anchor then
		buf.anchor = bound(buf.anchor, total)
		if buf.anchor == buf.cursor then buf.anchor = nil end
	end
end

function TextEdit.selection(buf)
	if not buf.anchor then return nil end
	local total = length(buf.text)
	local cursor, anchor = bound(buf.cursor, total), bound(buf.anchor, total)
	if cursor == anchor then return nil end
	return math.min(cursor, anchor), math.max(cursor, anchor)
end

-- The cursor and the anchor as Tern's props take them: UTF-16 units into the text.
function TextEdit.cursor16(buf)
	return NativeEdit.chars_to_u16(buf.text, bound(buf.cursor, length(buf.text)))
end

function TextEdit.anchor16(buf)
	if buf.anchor == nil then return nil end
	return NativeEdit.chars_to_u16(buf.text, bound(buf.anchor, length(buf.text)))
end

-- History -------------------------------------------------------------------------------------

local function snapshot(buf)
	return { text = buf.text, cursor = buf.cursor, anchor = buf.anchor }
end

-- Call before every edit that starts a new undo step; a new edit clears redo.
local function record(buf)
	buf.undo = buf.undo or {}
	table.insert(buf.undo, snapshot(buf))
	if #buf.undo > HISTORY then table.remove(buf.undo, 1) end
	buf.redo = nil
end

local function travel(buf, from, to)
	local stack = buf[from]
	if not stack or #stack == 0 then return "moved" end
	buf[to] = buf[to] or {}
	table.insert(buf[to], snapshot(buf))
	local snap = table.remove(stack)
	buf.text, buf.cursor, buf.anchor, buf._column = snap.text, snap.cursor, snap.anchor, nil
	normalize(buf, length(buf.text))
	return "changed"
end

-- Editing primitive: replace characters (first, last] with `text`; the cursor lands after it.
local function splice(buf, chars, first, last, text)
	buf.text = table.concat(chars, "", 1, first) .. text .. table.concat(chars, "", last + 1)
	buf.cursor = first + length(text)
	buf.anchor, buf._column = nil, nil
end

function TextEdit.insert(buf, text)
	local chars = chars_of(buf.text)
	normalize(buf, #chars)
	local first, last = TextEdit.selection(buf)
	if not first then first, last = buf.cursor, buf.cursor end
	if first == last and text == "" then return end
	record(buf)
	buf._typing = nil
	splice(buf, chars, first, last, text)
end

function TextEdit.set(buf, text)
	buf.text, buf.cursor, buf.anchor = text, length(text), nil
	buf.undo, buf.redo, buf._column, buf._typing = nil, nil, nil, nil
end

-- Applies a native `edit` event (Tern's click, drag, ⇧-arrow, ⌘A and
-- over-a-selection edits; `features = { "edit" }`): the replaced range goes
-- in, the cursor goes where Tern put it and no selection of ours stays (Tern
-- draws its own). A change is one undo step. Returns "changed" (the text
-- changed), "moved" (only the caret), or nil when the event is not an edit
-- or is stale (keys still in flight); `single_line` turns each line break
-- of inserted text into a space.
function TextEdit.native(buf, ev, single_line)
	local text, cursor = NativeEdit.apply(buf.text, ev, single_line)
	if text == nil or cursor == nil then return nil end
	local changed = text ~= buf.text
	if changed then record(buf) end
	buf.text = text
	buf.cursor = NativeEdit.u16_to_chars(text, cursor)
	buf.anchor, buf._column, buf._typing = nil, nil, nil
	return if changed then "changed" else "moved"
end

-- The text before the cursor (before the selection, when there is one).
function TextEdit.before(buf)
	local chars = chars_of(buf.text)
	normalize(buf, #chars)
	local first = TextEdit.selection(buf) or buf.cursor
	return table.concat(chars, "", 1, first)
end

-- Text structure -----------------------------------------------------------------------------

local function line_start(chars, cursor)
	while cursor > 0 and chars[cursor] ~= "\n" do cursor -= 1 end
	return cursor
end

local function line_end(chars, cursor)
	while cursor < #chars and chars[cursor + 1] ~= "\n" do cursor += 1 end
	return cursor
end

-- Word characters (macOS rules): ASCII letters, digits, underscore, and non-ASCII letters.
-- Whitespace and punctuation (ASCII, Latin-1 / general / CJK punctuation, nbsp) separate words.
local function is_word(char)
	if #char == 1 then return string.match(char, "[%w_]") ~= nil end
	local cp = utf8.len(char) and utf8.codepoint(char)
	if not cp then return true end
	if cp == 0xA0 or cp == 0xD7 or cp == 0xF7 then return false end
	if cp >= 0xA1 and cp <= 0xBF then return cp == 0xAA or cp == 0xB5 or cp == 0xBA end
	if cp >= 0x2000 and cp <= 0x206F then return false end
	if cp >= 0x3000 and cp <= 0x303F then return false end
	return true
end

-- Start of the word before the cursor: skip non-word characters back, then word characters.
local function word_left(chars, cursor)
	while cursor > 0 and not is_word(chars[cursor]) do cursor -= 1 end
	while cursor > 0 and is_word(chars[cursor]) do cursor -= 1 end
	return cursor
end

-- End of the word after the cursor: skip non-word characters forward, then word characters.
local function word_right(chars, cursor)
	while cursor < #chars and not is_word(chars[cursor + 1]) do cursor += 1 end
	while cursor < #chars and is_word(chars[cursor + 1]) do cursor += 1 end
	return cursor
end

local function lines_of(chars)
	local out, start = {}, 0
	for i = 1, #chars do
		if chars[i] == "\n" then
			out[#out + 1] = { start, i - 1 }
			start = i
		end
	end
	out[#out + 1] = { start, #chars }
	return out
end

local function blank(line)
	return line[1] == line[2]
end

-- Paragraphs are separated by blank lines.
local function paragraph_start(chars, cursor)
	local lines = lines_of(chars)
	local index = 1
	while index < #lines and cursor > lines[index][2] do index += 1 end
	if cursor == lines[index][1] then index -= 1 end
	while index >= 1 and blank(lines[index]) do index -= 1 end
	while index >= 1 and not blank(lines[index]) do index -= 1 end
	return if index + 1 > #lines then #chars else lines[index + 1][1]
end

local function paragraph_end(chars, cursor)
	local lines = lines_of(chars)
	local index = 1
	while index < #lines and cursor > lines[index][2] do index += 1 end
	if cursor == lines[index][2] then index += 1 end
	while index <= #lines and blank(lines[index]) do index += 1 end
	while index <= #lines and not blank(lines[index]) do index += 1 end
	return lines[math.min(index - 1, #lines)][2]
end

-- Movement -----------------------------------------------------------------------------------

-- Which movement a key asks for (ignoring shift), or nil.
local function movement(key)
	local name = key.name
	if key.ctrl then
		if key.alt or key.meta then return nil end
		if name == "b" then return "left" elseif name == "f" then return "right"
		elseif name == "a" then return "line_start" elseif name == "e" then return "line_end"
		elseif name == "p" then return "up" elseif name == "n" then return "down" end
		return nil
	end
	if key.alt and key.meta then return nil end
	if key.alt then
		if name == "left" or name == "b" then return "word_left"
		elseif name == "right" or name == "f" then return "word_right"
		elseif name == "up" then return "paragraph_start" elseif name == "down" then return "paragraph_end" end
		return nil
	end
	if key.meta then
		if name == "left" then return "line_start" elseif name == "right" then return "line_end"
		elseif name == "up" then return "text_start" elseif name == "down" then return "text_end" end
		return nil
	end
	if name == "left" or name == "right" or name == "up" or name == "down" then return name end
	if name == "home" then return "line_start" elseif name == "end" then return "line_end" end
	return nil
end

-- New cursor for a movement, and the goal column to keep (vertical moves only).
local function target(buf, chars, kind, multiline)
	local cursor, total = buf.cursor, #chars
	if kind == "left" then return math.max(0, cursor - 1)
	elseif kind == "right" then return math.min(total, cursor + 1)
	elseif kind == "word_left" then return word_left(chars, cursor)
	elseif kind == "word_right" then return word_right(chars, cursor)
	elseif kind == "line_start" then return line_start(chars, cursor)
	elseif kind == "line_end" then return line_end(chars, cursor)
	elseif kind == "text_start" then return 0
	elseif kind == "text_end" then return total
	elseif kind == "paragraph_start" then return if multiline then paragraph_start(chars, cursor) else 0
	elseif kind == "paragraph_end" then return if multiline then paragraph_end(chars, cursor) else total end
	if not multiline then return if kind == "up" then 0 else total end
	local start = line_start(chars, cursor)
	local column = buf._column or (cursor - start)
	if kind == "up" then
		if start == 0 then return 0 end
		local finish = start - 1
		return math.min(line_start(chars, finish) + column, finish), column
	end
	local finish = line_end(chars, cursor)
	if finish >= total then return total end
	return math.min(finish + 1 + column, line_end(chars, finish + 1)), column
end

local COLLAPSE_START = { left = true, up = true }
local COLLAPSE_END = { right = true, down = true }

local function move(buf, chars, kind, extend, multiline)
	local first, last = TextEdit.selection(buf)
	if first and not extend and (COLLAPSE_START[kind] or COLLAPSE_END[kind]) then
		buf.cursor = if COLLAPSE_START[kind] then first else last
		buf.anchor, buf._column = nil, nil
		return "moved"
	end
	local cursor, column = target(buf, chars, kind, multiline)
	if extend then
		buf.anchor = buf.anchor or buf.cursor
	else
		buf.anchor = nil
	end
	buf.cursor, buf._column = cursor, column
	if buf.anchor == buf.cursor then buf.anchor = nil end
	return "moved"
end

-- Deletion -----------------------------------------------------------------------------------

-- Which deletion a key asks for, or nil.
local function deletion(key)
	local name = key.name
	if key.ctrl then
		if key.alt or key.meta then return nil end
		if name == "h" then return "char_back" elseif name == "d" then return "char_forward"
		elseif name == "w" then return "word_back" elseif name == "u" then return "line_back"
		elseif name == "k" then return "line_forward" end
		return nil
	end
	if key.alt and key.meta then return nil end
	if name == "backspace" then
		return if key.alt then "word_back" elseif key.meta then "line_back" else "char_back"
	elseif name == "delete" then
		return if key.alt then "word_forward" elseif key.meta then "line_forward" else "char_forward"
	end
	return nil
end

-- The selection when there is one, else the range this deletion covers.
local function deletion_range(buf, chars, kind)
	local first, last = TextEdit.selection(buf)
	if first then return first, last end
	local cursor, total = buf.cursor, #chars
	if kind == "char_back" then return math.max(0, cursor - 1), cursor
	elseif kind == "char_forward" then return cursor, math.min(total, cursor + 1)
	elseif kind == "word_back" then return word_left(chars, cursor), cursor
	elseif kind == "word_forward" then return cursor, word_right(chars, cursor)
	elseif kind == "line_back" then
		local start = line_start(chars, cursor)
		return if start == cursor then math.max(0, cursor - 1) else start, cursor
	end
	local finish = line_end(chars, cursor)
	return cursor, if finish == cursor then math.min(total, cursor + 1) else finish
end

-- Tern's Sanitize and Paste (its "Allow paste?" dialog, Tern 0.9.34) gives
-- each line break as NEL, `ESC E`: it is a line break here too.
function TextEdit.line_breaks(text)
	return (string.gsub(string.gsub(string.gsub(string.gsub(text, "\r\n", "\n"), "\r", "\n"), "\27E", "\n"), "\u{85}", "\n"))
end

local function clean(text, multiline)
	text = TextEdit.line_breaks(text)
	text = string.gsub(text, "[%c]", function(char)
		if char == "\n" then return if multiline then "\n" else " " end
		if char == "\t" then return if multiline then "\t" else " " end
		return ""
	end)
	return text
end

-- Key handling -------------------------------------------------------------------------------

-- Returns "changed" | "moved" | "submit" | "cancel" | "cut" (payload: the cut text) or nil (not handled).
function TextEdit.key(buf, key, multiline)
	local chars = chars_of(buf.text)
	normalize(buf, #chars)
	local typing = buf._typing
	buf._typing = nil
	local name = key.name

	if name == "escape" then return "cancel" end
	if name == "enter" then
		if key.meta then return "submit" end
		if key.ctrl or key.alt then return nil end
		if not multiline then return "submit" end
		TextEdit.insert(buf, "\n")
		return "changed"
	end
	if name == "tab" then return nil end

	if name == "paste" then
		if type(key.text) ~= "string" then return nil end
		local text = clean(key.text, multiline)
		if text == "" and not TextEdit.selection(buf) then return "moved" end
		TextEdit.insert(buf, text)
		return "changed"
	end

	local kind = movement(key)
	if kind then return move(buf, chars, kind, key.shift, multiline) end

	if key.meta and not key.ctrl and not key.alt then
		if name == "a" then
			if #chars > 0 then buf.anchor, buf.cursor, buf._column = 0, #chars, nil end
			return "moved"
		elseif name == "x" then
			local first, last = TextEdit.selection(buf)
			if not first then return "moved" end
			local text = table.concat(chars, "", first + 1, last)
			record(buf)
			splice(buf, chars, first, last, "")
			return "cut", text
		elseif name == "z" then
			return if key.shift then travel(buf, "redo", "undo") else travel(buf, "undo", "redo")
		elseif name == "y" then
			return travel(buf, "redo", "undo")
		end
	end

	local erase = deletion(key)
	if erase then
		local first, last = deletion_range(buf, chars, erase)
		if first >= last then return "moved" end
		record(buf)
		splice(buf, chars, first, last, "")
		return "changed"
	end

	-- An unmapped Option chord whose text is just its key is a shortcut, not typing.
	if key.alt and key.text == name and name and #name == 1 then return nil end
	local text = key.text
	if type(text) == "string" and text ~= "" and not key.ctrl and not key.meta and not string.find(text, "%c") then
		local first, last = TextEdit.selection(buf)
		if first or typing ~= buf.cursor then record(buf) end
		if not first then first, last = buf.cursor, buf.cursor end
		splice(buf, chars, first, last, text)
		buf._typing = buf.cursor
		return "changed"
	end
	return nil
end

return TextEdit
