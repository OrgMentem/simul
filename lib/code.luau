--!strict
-- Fenced code blocks in agent text (user, 2026-11-19: "code blocks in simul
-- cards need first class support - ie, exec and copy by click/tap icons (not
-- text labels)"). Tern's Markdown node gives a plugin's code block only a
-- "Copy" text button, shown on hover (none on the iPhone), and no Run (probed
-- on Tern 0.9.28: no `.code-run` in a plugin's Markdown, also for `sh`). So
-- lib/ui.luau `U.md` cuts each closed fence out of the text and draws it as its
-- own block under a head of icon buttons: copy (every block) and run (a shell
-- block of an agent whose folder is known), which opens a shell tab in that
-- folder and pastes the code there (lib/actions.luau `act_terminal`).
--
-- The click carries a short id, not the code. Each render of a roster gets a
-- fresh table (`Code.view`, ctx.code_reg) that `Code.note` fills with what its
-- ids stand for; the roster keeps that render's table and the one before, and
-- `Code.find` looks the click's id up in them. So a block on screen always
-- resolves, whatever another roster in the same VM draws.

local C = require("./contracts")

local Code = {}

-- The info-string words of a block that run in a shell. A `console` block
-- holds prompts and output, so it is copied only.
Code.SHELL = { bash = true, sh = true, shell = true, zsh = true, fish = true, ksh = true }
-- The most a run may cost in the outbox (bytes as JSON, folder included):
-- the whole outbox holds LIMIT.out_bytes, and the record's other fields
-- take the rest.
Code.RUN_MAX = C.LIMIT.out_bytes - 1024

export type Part = {
	md: string?, -- Markdown between code blocks
	code: string?, -- a closed fence's code, its indent removed, no final newline
	lang: string?, -- the info string's first word, lower case
	fence: string?, -- the fence as Markdown again, for Tern to draw
	hash: string?, -- the code's own hash (the id adds language and folder)
}

-- A hash of `text` as two 31-bit sums in hex: the same text gives the same id
-- in every render, so a button keeps its node and its feedback.
local function hash(text: string): string
	local a, b = #text, 7
	for i = 1, #text do
		local c = string.byte(text, i)
		a = (a * 33 + c) % 2147483647
		b = (b * 131 + c) % 2147483629
	end
	return string.format("%x%x", a, b)
end

-- A fence opener: its indent, the fence and the info string. `marker` is
-- set when the fence opens on a list item's own line (`- ```sh`).
local function fence_open(line: string): (string?, string?, string?, string?)
	local indent, marker, run, info = string.match(line, "^( *)([-*+] +)(```+)([^`]*)$")
	if run == nil then
		indent, marker, run, info = string.match(line, "^( *)(%d+[.)] +)(```+)([^`]*)$")
	end
	if run == nil then
		indent, marker, run, info = string.match(line, "^( *)([-*+] +)(~~~+)(.*)$")
	end
	if run == nil then
		indent, marker, run, info = string.match(line, "^( *)(%d+[.)] +)(~~~+)(.*)$")
	end
	if run == nil then
		marker = nil
		indent, run, info = string.match(line, "^( *)(```+)([^`]*)$")
	end
	if run == nil then
		indent, run, info = string.match(line, "^( *)(~~~+)(.*)$")
	end
	return indent, run, info, marker
end

-- Removes up to `n` leading spaces, as CommonMark does for a fence's lines.
local function dedent(line: string, n: number): string
	local spaces = #(string.match(line, "^ *") or "")
	return string.sub(line, math.min(spaces, n) + 1)
end

-- Whether `line` closes a fence `run` whose container (the top level, or a
-- list item's text) starts at column `container`: the same character, at
-- least as long, nothing else on the line, and at most three spaces into
-- the container (CommonMark: a line indented further is code, such as a
-- fence inside a here-document).
local function closes(line: string, run: string, container: number): boolean
	local spaces, closing = string.match(line, "^( *)([`~]+)%s*$")
	if spaces == nil or closing == nil or #spaces > container + 3 then
		return false
	end
	local mark = string.sub(run, 1, 1)
	return #closing >= #run and string.find(closing, if mark == "`" then "^`+$" else "^~+$") ~= nil
end

-- A reference definition (`[guide]: https://…`), which Markdown resolves
-- across the whole text; not a footnote's (`[^1]: …`), which would repeat.
local function definition(line: string): boolean
	return string.find(line, "^ ? ? ?%[[^%]%^][^%]]*%]:%s*%S") ~= nil
end

-- The text's parts: Markdown, and each closed fence that opens on a line of
-- its own up to three spaces deep (top level, or the text of a list item).
-- Any other fence (on a list marker's line, or deeper, where Simul cannot
-- tell a list's text from an indented code block) stays Markdown up to its
-- close, so an example inside it never gets icons. A fence that never closes
-- runs to the end of the text, as in CommonMark, and keeps everything after
-- it Markdown: a text still being written, or an outer fence that holds
-- examples, never copies or runs a block from inside it.
local function split(text: string): { Part }
	local lines = string.split(text, "\n")
	local parts: { Part } = {}
	local md: { string } = {}
	local defs: { string } = {}
	local i = 1
	while i <= #lines do
		local line = lines[i]
		local indent, run, info, marker = fence_open(line)
		if run == nil then
			if definition(line) then
				table.insert(defs, line)
			end
			table.insert(md, line)
			i += 1
			continue
		end
		local depth = #(indent :: string)
		-- The container's column: a list item's text after its marker; a
		-- fence up to three deep is the top level's or a list item's own.
		local container = if marker ~= nil then depth + #marker else (if depth <= 3 then 0 else depth)
		local close: number? = nil
		for j = i + 1, #lines do
			if closes((string.gsub(lines[j], "\r$", "")), run, container) then
				close = j
				break
			end
		end
		if close == nil then
			table.move(lines, i, #lines, #md + 1, md)
			break
		end
		if marker ~= nil or depth > 3 then
			table.move(lines, i, close, #md + 1, md)
			i = close + 1
			continue
		end
		if #md > 0 then
			table.insert(parts, { md = table.concat(md, "\n") })
			md = {}
		end
		local body: { string } = {}
		for j = i + 1, close - 1 do
			table.insert(body, dedent((string.gsub(lines[j], "\r$", "")), depth))
		end
		local code = table.concat(body, "\n")
		local word = string.lower(string.match(info :: string, "^%s*(%S+)") or "")
		table.insert(parts, {
			code = code,
			lang = if word ~= "" then word else nil,
			fence = run .. (info :: string) .. "\n" .. code .. (if code ~= "" then "\n" else "") .. run,
			hash = hash(code),
		})
		i = close + 1
	end
	if #md > 0 then
		table.insert(parts, { md = table.concat(md, "\n") })
	end
	-- Each Markdown part is its own node: it gets the text's reference
	-- definitions, so a link before a code block still finds one after it.
	if #defs > 0 then
		local tail = "\n\n" .. table.concat(defs, "\n")
		for _, part in parts do
			if part.md ~= nil then
				part.md ..= tail
			end
		end
	end
	return parts
end

-- The parts of the texts drawn lately (a card's text renders four times a
-- second while it is open).
local cache: { [string]: { Part } } = {}
local cached = 0

-- The text's parts, or nil when it has no closed fence (it draws as one
-- Markdown node, as before).
function Code.parts(text: string): { Part }?
	if not string.find(text, "```", 1, true) and not string.find(text, "~~~", 1, true) then
		return nil
	end
	local parts = cache[text]
	if parts == nil then
		parts = split(text)
		if cached >= 64 then
			cache, cached = {}, 0
		end
		cache[text] = parts
		cached += 1
	end
	for _, part in parts :: { Part } do
		if part.code ~= nil then
			return parts
		end
	end
	return nil
end

-- A block the roster drew: its code, language and the folder a run uses.
export type Block = { code: string, lang: string?, cwd: string? }

-- The id of `part` drawn for `cwd` in this render (`reg`, ctx.code_reg),
-- noted for the click that names it. The language and folder are part of
-- it: the same code as `text`, or in another folder, is another block.
function Code.note(reg: { [string]: Block }, part: Part, cwd: string?): string
	local id = (part.hash :: string) .. hash((part.lang or "") .. "\0" .. (cwd or ""))
	reg[id] = { code = part.code :: string, lang = part.lang, cwd = cwd }
	return id
end

-- What the roster's last two renders drew under `id`.
function Code.find(roster: any, id: string): Block?
	return (roster.code_reg or {})[id] or (roster.code_prev or {})[id]
end

-- `text`'s bytes as JSON at most: a quote, a backslash, a control character
-- or a non-ASCII byte may take two.
function Code.size(text: string): number
	local _, wide = string.gsub(text, "[\"\\%c\128-\255]", "")
	return #text + wide
end

-- Whether `text` may be pasted at a shell's prompt and run: not blank, within
-- RUN_MAX, and no control character but tabs and line ends (an escape would
-- end the paste early: lib/actions.luau `act_terminal`).
function Code.command(text: string): boolean
	return string.find(text, "%S") ~= nil and #text <= Code.RUN_MAX and string.find(text, "[%z\1-\8\11-\31\127]") == nil
end

-- Whether a run may use a folder: a full path on one line, with no
-- backslash (fish reads one in single quotes as an escape; `Code.paste`).
-- `act_terminal` takes it too (its own check is looser).
function Code.folder(cwd: string?): boolean
	return cwd ~= nil and string.sub(cwd, 1, 1) == "/" and string.find(cwd, "[%c\\]") == nil
end

-- Whether the block runs: a shell block of a usable folder whose code is a
-- `Code.command` and fits in the outbox with it.
function Code.runs(lang: string?, code: string, cwd: string?): boolean
	return lang ~= nil and Code.SHELL[lang] == true and Code.folder(cwd) and Code.command(code)
		and Code.size(code) + Code.size(cwd :: string) <= Code.RUN_MAX
end

-- The shells that take a bracketed paste as one block of text (zsh since
-- 5.1, fish since 3.0). macOS's /bin/bash 3.2 does not, and Simul cannot tell
-- a newer bash from it, so bash gets no paste. `program` is the pane's
-- (Tern's PaneInfo.program: `zsh`, maybe a path or a login `-zsh`).
local PASTES = { zsh = true, fish = true }
function Code.pastes(program: string?): boolean
	local name = if program ~= nil then string.match(program, "([^/]+)$") else nil
	return name ~= nil and PASTES[(string.gsub(name, "^%-", ""))] == true
end

-- What a run sends a new shell: one bracketed paste, then Enter. The shell
-- parses every line before any runs, so a `read` in the code reads the
-- terminal, not the next line, and a tab is text, not completion (zsh, probed
-- 2026-11-19). It first enters `cwd` again: a shell's startup files may have
-- left it (the tab opens there). `Code.command` refused any escape, so
-- nothing in the code ends the paste.
-- The folder is a full path (`Code.folder`), so `cd` needs no `--`.
function Code.paste(cwd: string, command: string): string
	local quoted = "'" .. string.gsub(cwd, "'", "'\\''") .. "'"
	return "\27[200~cd " .. quoted .. "\n" .. command .. "\27[201~\r"
end

-- Renders ----------------------------------------------------------------------------------

-- A run waits for the window's ack: at most as long as the window would
-- still act on its record (TIME.action_expiry_s), so a second click never
-- queues the same code twice.
Code.RUN_WAIT_MS = (C.TIME.action_expiry_s + 5) * 1000

-- Each render of the roster: a fresh table of the ids it draws (the one
-- before stays for a click on it), and ctx.code_runs, the runs that still
-- wait (the old ones go).
function Code.view(roster: any, ctx: any)
	roster.code_prev = roster.code_reg
	roster.code_reg = {}
	ctx.code_reg = roster.code_reg
	local out: { [string]: boolean }? = nil
	for id, run in roster.code_runs or {} do
		local now = tern.now() :: number
		if now - run.at > Code.RUN_WAIT_MS then
			roster.code_runs[id] = nil
		else
			local found = out or {}
			found[id] = true
			out = found
		end
	end
	ctx.code_runs = out
end

-- A run of block `id` went out as action `action`: its glyph breathes and
-- takes no click until the ack.
function Code.ran(roster: any, id: string, action: string)
	local runs = roster.code_runs or {}
	roster.code_runs = runs
	runs[id] = { action = action, at = tern.now() }
	require("./fx").render_later(roster, Code.RUN_WAIT_MS + 100)
end

-- The window acked `action` (opened its tab, failed, or expired it).
function Code.acked(roster: any, action: string)
	for id, run in roster.code_runs or {} do
		if run.action == action then
			roster.code_runs[id] = nil
		end
	end
end

return Code
