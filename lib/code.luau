--!strict
-- Fenced code blocks in agent text (user, 2026-11-19: "code blocks in simul
-- cards need first class support - ie, exec and copy by click/tap icons (not
-- text labels)"). Tern's Markdown node does give a plugin's shell block a head
-- with Run (it runs the block in place, output under it) and Copy, but Run
-- always uses the plugin pane's own folder (a `cwd` prop is ignored), both
-- are text buttons, and the head shows only on hover (probed on Tern 0.9.28,
-- 2026-11-19; base.css hides that Run for agent text). Until Tern lets a
-- plugin set those (dev/tern-bug-notes.md, item 38), lib/ui.luau `U.md`
-- cuts each closed fence out of the text and draws it as its own block under
-- a head of icon buttons: copy (every block) and run (a shell block of an
-- agent whose folder is known), which opens a shell tab in that folder and
-- types the code there (lib/actions.luau `act_terminal`).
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

-- Where `line` stands for a fence `run` opened `depth` spaces deep: "close"
-- (the same character, at least as long, nothing else on the line, from
-- `depth` to three spaces deep), "code" (any other line, also such a line
-- four or more deep: a fence inside a here-document) or "unsure" (such a
-- line shallower than the opener, which would end a list item the fence
-- may sit in; Simul does not track lists).
local function fence_line(line: string, run: string, depth: number): string
	local spaces, closing = string.match(line, "^( *)([`~]+)%s*$")
	local mark = string.sub(run, 1, 1)
	if spaces == nil or closing == nil or #closing < #run or string.find(closing, if mark == "`" then "^`+$" else "^~+$") == nil or #spaces > 3 then
		return "code"
	end
	return if #spaces < depth then "unsure" else "close"
end

-- A line shaped as a reference definition (`[guide]: https://…`), which
-- Markdown resolves across the whole text; not a footnote's (`[^1]: …`),
-- which would repeat. It is one only where a definition may stand: at the
-- top, after a blank line, a fence or another definition, never inside a
-- paragraph; `Code.definitions` tracks that.
local function definition_shape(line: string): boolean
	return string.find(line, "^ ? ? ?%[[^%]%^][^%]]*%]:%s*%S") ~= nil
end

-- Walks Markdown lines in order: call the result with each line (and
-- `fence = true` for a fence's opening or closing line, whose inside the
-- caller skips); it answers whether that line is a reference definition.
-- lib/v_prompt.luau counts no line for one: it draws nothing.
function Code.definitions(): (line: string, fence: boolean?) -> boolean
	local open = true
	return function(line: string, fence: boolean?): boolean
		if fence then
			open = true
			return false
		end
		if open and definition_shape(line) then
			return true
		end
		open = string.find(line, "%S") == nil
		return false
	end
end

-- The fence that shows `code` whole: `run`'s character, longer than any run
-- of it in the code, so no line of the code closes it early.
local function display_fence(run: string, code: string): string
	local mark = string.sub(run, 1, 1)
	local longest = 0
	for found in string.gmatch(code, if mark == "`" then "`+" else "~+") do
		longest = math.max(longest, #found)
	end
	return string.rep(mark, math.max(#run, longest + 1))
end

-- The text's parts: Markdown, and each closed fence that opens on a line of
-- its own up to three spaces deep (top level, or the text of a list item).
-- Simul does not parse Markdown as Tern does, so wherever it cannot be sure
-- what Tern draws as code it gives up and keeps the rest of the text
-- Markdown, with no icons: a fence that never closes (a text still being
-- written, or an outer fence that holds examples), one on a list marker's
-- line or deeper than three spaces (a list's text or an indented code
-- block), or one whose close is shallower than its opener.
local function split(text: string): { Part }
	local lines = string.split(text, "\n")
	local parts: { Part } = {}
	local md: { string } = {}
	local defs: { string } = {}
	local definition = Code.definitions()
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
		local close: number? = nil
		if marker == nil and depth <= 3 then
			for j = i + 1, #lines do
				local kind = fence_line((string.gsub(lines[j], "\r$", "")), run, depth)
				if kind == "close" then
					close = j
				end
				if kind ~= "code" then
					break
				end
			end
		end
		if close == nil then
			table.move(lines, i, #lines, #md + 1, md)
			break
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
		local fence = display_fence(run, code)
		table.insert(parts, {
			code = code,
			lang = if word ~= "" then word else nil,
			fence = fence .. (info :: string) .. "\n" .. code .. (if code ~= "" then "\n" else "") .. fence,
			hash = hash(code),
		})
		definition("", true)
		i = close + 1
	end
	if #md > 0 then
		table.insert(parts, { md = table.concat(md, "\n") })
	end
	-- Each Markdown part is its own node: it starts with the text's reference
	-- definitions, so a link before a code block still finds one after it,
	-- and the text's first definition of a label still wins.
	if #defs > 0 then
		local head = table.concat(defs, "\n") .. "\n\n"
		for _, part in parts do
			if part.md ~= nil then
				part.md = head .. part.md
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

-- Whether `text` may be typed at a shell's prompt and run: not blank, within
-- RUN_MAX, no control character but line ends (a tab would reach the shell
-- as completion: probed in zsh; an escape as a key), and no backslash at its
-- end, which would join the closing line `Code.paste` adds.
function Code.command(text: string): boolean
	return string.find(text, "%S") ~= nil and #text <= Code.RUN_MAX and string.find(text, "[%z\1-\9\11-\31\127]") == nil
		and string.find(text, "\\%s*$") == nil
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

-- The shells a run types into, by the pane's program (Tern's
-- PaneInfo.program: `zsh`, maybe a path or a login `-zsh`); nil for another.
local SHELLS = { zsh = "zsh", bash = "bash", fish = "fish" }
function Code.shell(program: string?): string?
	local name = if program ~= nil then string.match(program, "([^/]+)$") else nil
	return if name ~= nil then SHELLS[(string.gsub(name, "^%-", ""))] else nil
end

-- What a run types into a new shell (`kind` from `Code.shell`), then Enter:
-- the folder entered with the shell's own `cd` (a startup file may have left
-- it, or made `cd` a function; zsh's `-q` also skips its `chpwd` hooks), and
-- the code as one group that runs only when that `cd` worked. The shell
-- reads the whole group before it runs a line of it, so a `read` in the code
-- reads the terminal, not the next line (probed in zsh, 2026-11-19). The
-- folder is a full path (`Code.folder`).
function Code.paste(kind: string, cwd: string, command: string): string
	local quoted = "'" .. string.gsub(cwd, "'", "'\\''") .. "'"
	if kind == "fish" then
		return "builtin cd " .. quoted .. "; and begin\n" .. command .. "\nend\r"
	end
	return "builtin cd " .. (if kind == "zsh" then "-q " else "") .. "-- " .. quoted .. " && {\n" .. command .. "\n}\r"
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
