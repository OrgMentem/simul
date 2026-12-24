--!strict
-- Long pasted texts in the reply and new-agent fields, as omp's composer
-- takes them (user, 2026-11-25: "simul won't let me paste a large prompt
-- ... parity with tern/omp"). omp folds a paste of more than ten lines or a
-- thousand characters into a marker that its submit expands, and from a
-- hundred lines it asks how to attach it (omp 19 input-controller.ts
-- `presentLargePasteMenu`): "Attach as a wrapped block" (the text in
-- `<attachment>` tags), "Attach as local file" (the text in a file the
-- message names, for the agent to read) or "Paste inline" (the text itself).
--
-- Simul does the same without a modal: such a paste goes to a file in this
-- user's own folder (tools/private-dir.sh: mode 700, of this user, no link;
-- macOS clears old files in the temporary folder by itself),
-- the field holds a token in its place (the file glyph omp's chip shows and
-- `#<n>`, numbered apart from the images) and `buf.pastes[n]` holds the
-- file, its size and how it goes. The tile under the field shows the first
-- line and the three ways; Inline until you pick another, as omp sends a
-- paste it did not ask about. The send reads the file and puts the text in
-- (lib/spill.luau carries it past the outbox's limit). A token that loses a
-- character is plain text again and sends no paste.

local C = require("./contracts")
local TextEdit = require("./textedit")
local U = require("./ui")
local Spill = require("./spill")
local simul = require("./simul")

local Pastes = {}

-- Where pasted texts go: this user's own folder, which tools/private-dir.sh
-- makes (or refuses) and names. One process learns its path (`Pastes.start`);
-- until it has, or when it refused the folder, a paste is not saved to a file.
-- Nothing else can put a file in that folder, so a new name is a new file.
local folder: string? = nil
local started = false
local refused: string? = nil

-- The folder's path, or nil while it is not known.
function Pastes.dir(): string?
	return folder
end

-- Sets the folder (tests, and `start` once the script has named it).
function Pastes.set_dir(path: string?)
	folder = path
end

-- Why the folder could not be used (the script's first stderr line), or nil.
function Pastes.why(): string?
	return refused
end

-- Starts the process that names the folder, once; `run` is `tern.process.run`
-- and `script` the path of tools/private-dir.sh. A failed try may be started
-- again by calling this again.
function Pastes.start(run: any, script: string)
	if folder ~= nil or started then
		return
	end
	started = true
	local ok = pcall(run, { "/bin/sh", script, "simul" }, { timeout_ms = 5000 }, function(result: any, _cx: any)
		started = false
		local path = string.match(result.stdout or "", "^(/[^\n]+)\n?$")
		if result.status == 0 and path ~= nil then
			folder, refused = path, nil
		else
			local why = string.match(result.stderr or "", "^%s*(%S[^\n]*)")
			refused = string.sub(why or "the private folder could not be made", 1, 200)
		end
	end)
	if not ok then
		started = false
		refused = "cannot run /bin/sh"
	end
end

-- omp's marker size (tui editor.ts `isMarkerSized`).
Pastes.LINES = 10
Pastes.CHARS = 1000

-- The nerd font's file-text glyph, as omp's `chip.paste`.
Pastes.ICON = "\u{f15c}"

-- How a paste goes, in omp's menu order, with its words for each.
Pastes.MODES = { "wrapped", "file", "inline" }
local MODE_SET: { [string]: boolean } = { wrapped = true, file = true, inline = true }
local LABEL: { [string]: string } = { wrapped = "Wrapped", file = "File", inline = "Inline" }
local TITLE: { [string]: string } = {
	wrapped = "Attach as a wrapped block: the text in <attachment> tags",
	file = "Attach as a file: the message names the file for the agent to read",
	inline = "Paste inline: the text itself",
}

-- Files are read and written through `tern.fs`; tests pass their own.
local fs_override: any = nil
function Pastes.use_fs(fs: any)
	fs_override = fs
end
local function fs(): any
	return fs_override or (tern :: any).fs
end

local function line_count(text: string): number
	local _, breaks = string.gsub(text, "\n", "")
	return breaks + 1
end

-- `text` as the field takes a paste (lib/textedit.luau `clean` for a
-- multi-line field): line ends as `\n`, no control characters but tabs.
function Pastes.clean(text: string): string
	local out = TextEdit.line_breaks(text)
	out = string.gsub(out, "[%c]", function(char: string): string
		return if char == "\n" or char == "\t" then char else ""
	end)
	return out
end

-- Whether a paste folds into a token: more than LINES lines or CHARS
-- characters.
function Pastes.big(text: string): boolean
	local clean = Pastes.clean(text)
	return line_count(clean) > Pastes.LINES or (utf8.len(clean) or #clean) > Pastes.CHARS
end

local function token(n: number): string
	return Pastes.ICON .. "#" .. tostring(n)
end

-- The files Simul writes for pastes: a saved draft names no other file. A
-- path counts only once the private folder is verified (`start` has its
-- path) and only inside it: before that no path is read, written or sent.
-- A saved draft's paste (`read`) keeps its place in the draft either way, so
-- its token never goes out as text; the send refuses what is not own.
local NAME = "paste%-%d%d%d%d%-%d%d%d%d%d%d%-%w+%-%d+%.md$"
local function is_own(path: string): boolean
	local at = folder
	return at ~= nil and string.sub(path, 1, #at + 1) == at .. "/" and string.match(string.sub(path, #at + 2), "^" .. NAME) ~= nil
end

-- Saves a paste to its own file and adds it to `buf`. Returns its token and
-- the one space that is part of it (so a digit typed after it stays a
-- digit; the send drops that space and puts the text exactly where the token
-- is), or nil when the file could not be written. The name holds `tag`
-- (the roster's generation, apart from the app's copy of the same roster)
-- and starts its count at `n` (the roster's paste count), the first count
-- no file has.
function Pastes.attach(buf: any, text: string, now: number, n: number, tag: string): string?
	local dir = folder
	if dir == nil then
		return nil
	end
	local clean = Pastes.clean(text)
	local stamp = os.date("%m%d-%H%M%S", now)
	local path: string? = nil
	local ok = pcall(function()
		for k = n, n + 99 do
			local candidate = string.format("%s/paste-%s-%s%s-%d.md", dir, stamp, tag, Spill.NONCE, k)
			if is_own(candidate) and not fs().exists(candidate) then
				path = candidate
				break
			end
		end
		if path ~= nil then
			fs().write(path, clean)
		end
	end)
	if not ok or path == nil then
		return nil
	end
	local head = string.match(clean, "^%s*([^\n]*)") or ""
	local entry: C.Paste = {
		path = path :: string,
		lines = line_count(clean),
		chars = utf8.len(clean) or #clean,
		head = simul.clip(head, 80),
		mode = "inline",
	}
	local pastes = buf.pastes or {}
	buf.pastes = pastes
	table.insert(pastes, entry)
	return token(#pastes) .. " "
end

-- The paste numbers a text's tokens name, in order, each once.
function Pastes.tokens(text: string): { number }
	local out: { number } = {}
	for digits in string.gmatch(text, Pastes.ICON .. "#(%d+)") do
		local n = tonumber(digits) :: number
		if not table.find(out, n) then
			table.insert(out, n)
		end
	end
	return out
end

-- `text` without the tokens of paste `n` (and the space of each).
function Pastes.without_token(text: string, n: number): string
	local out = string.gsub(text, Pastes.ICON .. "#" .. tostring(n) .. "%f[%D] ?", "")
	return out
end

-- A short fingerprint of a sent text (its length and a djb2 hash): a
-- resend of the same pasted text asks again, as a typed one does.
function Pastes.digest(text: string): string
	local h = 5381
	for i = 1, #text do
		h = (h * 33 + string.byte(text, i)) % 4294967296
	end
	return string.format("%d:%08x", #text, h)
end

-- Sets how paste `n` goes; false for an unknown paste or way.
function Pastes.set_mode(buf: any, n: number, mode: string): boolean
	local entry = if buf.pastes ~= nil then buf.pastes[n] else nil
	if entry == nil or not MODE_SET[mode] then
		return false
	end
	entry.mode = mode
	return true
end

-- What a paste puts in the message; nil for a file it cannot read, or one
-- Simul did not write (a saved draft is data, not a list of files to send).
local function body(entry: C.Paste): string?
	if not is_own(entry.path) then
		return nil
	elseif entry.mode == "file" then
		return entry.path
	end
	local ok, text = pcall(function()
		return fs().read(entry.path, C.LIMIT.send_bytes)
	end)
	if not ok or type(text) ~= "string" then
		return nil
	end
	return if entry.mode == "wrapped" then "<attachment>\n" .. text .. "\n</attachment>" else text
end

-- `text` as it is sent: each token of a known paste becomes its text (or
-- its file's path). Nil and the paste's number when a file no longer reads
-- (macOS cleared it, or it grew past LIMIT.send_bytes).
function Pastes.expand(text: string, pastes: { C.Paste }?): (string?, number?)
	if pastes == nil or #pastes == 0 then
		return text, nil
	end
	local missing: number? = nil
	local out = (string.gsub :: any)(text, Pastes.ICON .. "#(%d+) ?", function(digits: string): string?
		local n = tonumber(digits) :: number
		local entry = pastes[n]
		if entry == nil then
			return nil
		end
		local put = body(entry)
		if put == nil then
			missing = missing or n
			return nil
		end
		return put
	end)
	if missing ~= nil then
		return nil, missing
	end
	return out, nil
end

-- `text` with each paste token that reads expanded; one whose file is gone
-- stays, alone.
function Pastes.expand_each(text: string, pastes: { C.Paste }?): string
	local out = (string.gsub :: any)(text, Pastes.ICON .. "#%d+ ?", function(found: string): string?
		local full = Pastes.expand(found, pastes)
		return full
	end)
	return out
end

-- `text` with each paste token's number raised by `offset` (`Reply.take`: a
-- queued send's pastes come back after the field's own).
function Pastes.shift(text: string, offset: number): string
	if offset == 0 then
		return text
	end
	local out = string.gsub(text, Pastes.ICON .. "#(%d+)", function(n: string): string
		return token((tonumber(n) :: number) + offset)
	end)
	return out
end

local function utf16(text: string): number
	local count = 0
	for _, code in utf8.codes(text) do
		count += if code > 0xFFFF then 2 else 1
	end
	return count
end

-- A paste's text for `plain` below, read once: its file does not change.
local copied: { [C.Paste]: { mode: string, text: string? } } = setmetatable({}, { __mode = "k" }) :: any

-- Tern gets a field's decorations whole with each change: past this many
-- bytes of pasted text in one field, a token's `plain` is its file's path.
local PLAIN_BYTES = 16 * 1024

-- Adds the editor decorations that draw each paste token in the accent
-- colour (UTF-16 offsets) to `out`. With the field's `pastes`, `plain` is
-- what Tern's cut or copy of the token puts on the clipboard.
function Pastes.decor(text: string, out: { any }?, pastes: { C.Paste }?): { any }?
	local at, room = 1, PLAIN_BYTES
	while true do
		local first, last = string.find(text, Pastes.ICON .. "#%d+", at)
		if first == nil then
			break
		end
		local from = utf16(string.sub(text, 1, first - 1))
		local list = out or {}
		local entry = if pastes ~= nil then pastes[tonumber(string.match(text, "^%d+", first + #Pastes.ICON + 1)) :: number] else nil
		local plain: string? = nil
		if entry ~= nil then
			if entry.chars <= room then
				local held = copied[entry]
				if held == nil or held.mode ~= entry.mode or held.text == nil then
					held = { mode = entry.mode, text = body(entry) }
					copied[entry] = held
				end
				plain = held.text
			end
			if plain ~= nil and #plain <= room then
				room -= #plain
			elseif is_own(entry.path) then
				plain = entry.path
			end
		end
		table.insert(list, { from = from, to = from + utf16(string.sub(text, first, last :: number)), s = "accent", plain = plain })
		out = list
		at = (last :: number) + 1
	end
	return out
end

-- The size a tile shows: omp's marker words.
local function size_of(entry: C.Paste): string
	return if entry.lines > Pastes.LINES then string.format("%d lines", entry.lines) else string.format("%d chars", entry.chars)
end

-- A tile for each paste the field's tokens name, in the image tiles' shape
-- and the request chips' look (cards.css `.ar-attach`, `.ar-mk-pick`): the
-- file glyph where an image has its thumbnail, its number, its size and
-- first line, the three ways (`paste-mode=<field>|p<n>:<mode>`) and an ×
-- (`unattach=<field>|p<n>`). In a reply (`r<pane>`) each control is a
-- keep-typing tap (U.keep_tap), as the image tiles' ×.
function Pastes.tiles(buf: any, field: string): { any }
	local out: { any } = {}
	local pastes = buf.pastes
	if pastes == nil then
		return out
	end
	local keep = string.match(field, "^r%d+$") ~= nil
	for _, n in Pastes.tokens(buf.text) do
		local entry: C.Paste? = pastes[n]
		if entry == nil then
			continue
		end
		local modes: { any } = {}
		for _, mode in Pastes.MODES do
			local act = "paste-mode=" .. field .. "|p" .. n .. ":" .. mode
			local on = entry.mode == mode
			local chip = U.el("button", {
				key = mode,
				class = "ar-mk-pick" .. (if on then " is-on" else ""),
				title = TITLE[mode],
				attrs = { ["aria-pressed"] = if on then "true" else "false" },
				actions = if keep then nil else { click = act },
			}, { U.text("ar-mk-pick-l", LABEL[mode], "l") })
			table.insert(modes, if keep then U.keep_tap(chip, act) else chip)
		end
		local remove = "unattach=" .. field .. "|p" .. n
		local about = size_of(entry) .. (if entry.head ~= "" then " · " .. simul.clip(entry.head, 10) else "")
		table.insert(out, U.div("ar-attach", {
			U.div("ar-attach-wait", { U.icon("file") }, "glyph"),
			U.div("ar-attach-meta", {
				-- Its number, size and first line on one line (spans in a
				-- span), so the tile is no taller than an image's.
				U.el("span", { key = "size", class = "ar-attach-size" }, {
					U.text("ar-attach-n", "#" .. n .. " ", "n"),
					U.el("span", { key = "about", text = about }),
				}),
				U.div("ar-mk-picks", modes, "modes"),
			}, "meta"),
			if keep
				then U.keep_tap(U.ibutton("x", "x", "Remove this paste", nil, "ar-attach-x"), remove)
				else U.ibutton("x", "x", "Remove this paste", remove, "ar-attach-x"),
		}, "txt" .. n))
	end
	return out
end

-- The pastes of a saved buffer or queued send, or nil (also when one is
-- malformed). A path is data until the send: `expand` reads or names a file
-- only when it is in the verified private folder (`is_own`), so a paste that
-- names another file, or any file before the folder is verified, fails the
-- send as a gone file does, and its token is never sent as text.
function Pastes.read(raw: any): { C.Paste }?
	if type(raw) ~= "table" then
		return nil
	end
	local out: { C.Paste } = {}
	for i, p in raw do
		if type(i) ~= "number" or type(p) ~= "table" or type(p.path) ~= "string" or #p.path > 1024
			or type(p.lines) ~= "number" or type(p.chars) ~= "number" or type(p.head) ~= "string" or not MODE_SET[p.mode] then
			return nil
		end
		out[i] = { path = p.path, lines = p.lines, chars = p.chars, head = p.head, mode = p.mode }
	end
	return if #out > 0 then out else nil
end

return Pastes
