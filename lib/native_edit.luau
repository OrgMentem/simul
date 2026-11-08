--!strict
-- Native editing for block text fields (Tern `features = { "edit" }`).
--
-- Tern keeps a caret and selection of its own in a field that holds Tern's
-- focus (the block's `cx:frame({ { "focus", id } })` op), and sends what the
-- user did there as `{ ev = "edit", id, from, to, text, cursor, len }`:
-- replace UTF-16 `[from, to)` with `text`, then put the caret at `cursor`;
-- `len` is the UTF-16 length of the text Tern saw. A click or tap places the
-- caret (`from == to`, empty `text`); a drag, ⇧-arrows, ⌘A select; typing,
-- deleting, pasting or cutting over a selection replaces it; ↑/↓ between
-- drawn lines and ⌘←/⌘→ move the caret. Every other key still reaches the
-- block's `key` hook, so the block keeps its own key editing.
--
-- Offsets in Tern's props and events are UTF-16 code units; Luau strings are
-- UTF-8 bytes. This module converts between them and applies an event.
-- Pure: no `tern` global, testable with the plain `luau` CLI.
--
-- Canonical copy: ~/@dev/tern-plugins/agent-radar/lib/native_edit.luau (with
-- tests/native_edit.test.luau). Plugins cannot share code: copy both files.
local NE = {}

-- Length in bytes of the UTF-8 sequence that starts with byte `b`, and its
-- UTF-16 width. Invalid bytes count as one byte, one unit, so a stray byte
-- never stops the walk.
local function step(s: string, i: number): (number, number)
	local b = string.byte(s, i)
	local n = if b < 0x80 then 1 elseif b >= 0xF0 and b < 0xF8 then 4 elseif b >= 0xE0 then 3 elseif b >= 0xC0 then 2 else 1
	if n > 1 then
		-- every continuation byte must be 10xxxxxx and present
		for k = 1, n - 1 do
			local c = string.byte(s, i + k)
			if c == nil or c < 0x80 or c >= 0xC0 then
				return 1, 1
			end
		end
	end
	return n, if n == 4 then 2 else 1
end

-- UTF-16 length of `s`.
function NE.u16_len(s: string): number
	local i, u, n = 1, 0, #s
	while i <= n do
		local len, w = step(s, i)
		i += len
		u += w
	end
	return u
end

-- 0-based byte offset of UTF-16 offset `u` in `s`. Clamped to `[0, #s]`; an
-- offset inside a surrogate pair rounds down to the character it splits.
function NE.u16_to_byte(s: string, u: number): number
	if u <= 0 then
		return 0
	end
	local i, at, n = 1, 0, #s
	while i <= n do
		local len, w = step(s, i)
		if at + w > u then
			return i - 1
		end
		at += w
		i += len
		if at == u then
			return i - 1
		end
	end
	return n
end

-- UTF-16 offset of 0-based byte offset `b` in `s`. A byte inside a character
-- rounds down to that character's start.
function NE.byte_to_u16(s: string, b: number): number
	local i, u, n = 1, 0, #s
	while i <= n and i - 1 < b do
		local len, w = step(s, i)
		if i - 1 + len > b then
			break
		end
		i += len
		u += w
	end
	return u
end

-- UTF-16 offset of character (code point) offset `c`, for buffers that keep
-- their cursor in characters.
function NE.chars_to_u16(s: string, c: number): number
	local i, k, u, n = 1, 0, 0, #s
	while i <= n and k < c do
		local len, w = step(s, i)
		i += len
		u += w
		k += 1
	end
	return u
end

-- Character (code point) offset of UTF-16 offset `u`; inside a surrogate pair
-- rounds down.
function NE.u16_to_chars(s: string, u: number): number
	local i, k, at, n = 1, 0, 0, #s
	while i <= n do
		local len, w = step(s, i)
		if at + w > u then
			break
		end
		at += w
		i += len
		k += 1
	end
	return k
end

local function int(v: any): number?
	if type(v) ~= "number" or v ~= v then
		return nil
	end
	return math.floor(v)
end

-- Applies an `edit` event to `text`. Returns the new text and the caret as a
-- UTF-16 offset into it, or nil when the event is not an edit, is malformed,
-- or is stale (`len` differs from `text`'s UTF-16 length: keys that changed
-- the text were still in flight; Tern's docs say to ignore it).
-- `single_line` turns each CR or LF in inserted text into a space (an
-- `input`), one for one, so Tern's `cursor` still lands where it meant.
function NE.apply(text: string, ev: any, single_line: boolean?): (string?, number?)
	if type(ev) ~= "table" or ev.ev ~= "edit" then
		return nil, nil
	end
	local from, to = int(ev.from), int(ev.to)
	if from == nil or to == nil then
		return nil, nil
	end
	local n = NE.u16_len(text)
	local len = int(ev.len)
	if len ~= nil and len ~= n then
		return nil, nil
	end
	local insert = if type(ev.text) == "string" then ev.text else ""
	if single_line then
		insert = (string.gsub(insert, "[\r\n]", " "))
	end
	from = math.clamp(from, 0, n)
	to = math.clamp(to, from, n)
	local bf, bt = NE.u16_to_byte(text, from), NE.u16_to_byte(text, to)
	local out = string.sub(text, 1, bf) .. insert .. string.sub(text, bt + 1)
	local total = NE.u16_len(out)
	local cursor = int(ev.cursor) or (from + NE.u16_len(insert))
	return out, math.clamp(cursor, 0, total)
end

return NE
