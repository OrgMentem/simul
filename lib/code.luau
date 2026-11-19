--!strict
-- Fenced code blocks in agent text (user, 2026-11-19: "code blocks in simul
-- cards need first class support - ie, exec and copy by click/tap icons (not
-- text labels)"). Tern's Markdown node gives a plugin's code block only a
-- "Copy" text button, shown on hover (none on the iPhone), and no Run (probed
-- on Tern 0.9.28: no `.code-run` in a plugin's Markdown, also for `sh`). So
-- lib/ui.luau `U.md` cuts each closed fence out of the text and draws it as its
-- own block under a head of icon buttons: copy (every block) and run (a shell
-- block of an agent whose folder is known), which opens a shell tab in that
-- folder and types the code there (lib/actions.luau `act_terminal`).
--
-- The click carries a short id, not the code: `Code.note` keeps what each id
-- stands for while a render draws it, and `Code.find` gives it back to the
-- click. Two generations keep the ids of the last renders; the block VM draws
-- and handles clicks, so both halves see one table.

local Code = {}

-- The info-string words of a block that run in a shell. A `console` block
-- holds prompts and output, so it is copied only.
Code.SHELL = { bash = true, sh = true, shell = true, zsh = true, fish = true, ksh = true }
-- The longest code that runs (bytes): the action goes through the outbox.
Code.RUN_MAX = 8192

export type Part = {
	md: string?, -- Markdown between code blocks
	code: string?, -- a closed fence's code, its indent removed, no final newline
	lang: string?, -- the info string's first word, lower case
	fence: string?, -- the fence as Markdown again, for Tern to draw
	hash: string?, -- the code's own hash (the id adds the folder)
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

local function fence_open(line: string): (string?, string?, string?)
	local indent, run, info = string.match(line, "^( *)(```+)([^`]*)$")
	if run == nil then
		indent, run, info = string.match(line, "^( *)(~~~+)(.*)$")
	end
	return indent, run, info
end

-- Removes up to `n` leading spaces, as CommonMark does for a fence's lines.
local function dedent(line: string, n: number): string
	local spaces = #(string.match(line, "^ *") or "")
	return string.sub(line, math.min(spaces, n) + 1)
end

-- The text's parts: Markdown, and each closed fence (any indent, so a block
-- under a list item counts too). A fence with no closing line stays in the
-- Markdown: a text cut at LIMIT or still being written must never copy or run
-- half a command.
local function split(text: string): { Part }
	local lines = string.split(text, "\n")
	local parts: { Part } = {}
	local md: { string } = {}
	local i = 1
	while i <= #lines do
		local line = lines[i]
		local indent, run, info = fence_open(line)
		local close: number? = nil
		if run ~= nil then
			local mark = string.sub(run, 1, 1)
			for j = i + 1, #lines do
				local closing = string.match(lines[j], "^ *([`~]+)%s*$")
				if closing ~= nil and string.sub(closing, 1, 1) == mark and #closing >= #run and not string.find(closing, if mark == "`" then "~" else "`", 1, true) then
					close = j
					break
				end
			end
		end
		if run ~= nil and close ~= nil then
			if #md > 0 then
				table.insert(parts, { md = table.concat(md, "\n") })
				md = {}
			end
			local body: { string } = {}
			for j = i + 1, close - 1 do
				table.insert(body, dedent(string.gsub(lines[j], "\r$", ""), #(indent :: string)))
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
		else
			table.insert(md, line)
			i += 1
		end
	end
	if #md > 0 then
		table.insert(parts, { md = table.concat(md, "\n") })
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

-- A block the roster drew: its code and the folder a run uses.
export type Block = { code: string, cwd: string?, lang: string? }

local current: { [string]: Block } = {}
local previous: { [string]: Block } = {}
local count = 0

-- The id of `part` drawn for `cwd` (the same code in two folders runs in
-- each), noted for the click that names it.
function Code.note(part: Part, cwd: string?): string
	local id = (part.hash :: string) .. (if cwd ~= nil then hash(cwd) else "")
	if current[id] == nil then
		if count >= 128 then
			previous, current, count = current, {}, 0
		end
		count += 1
	end
	current[id] = { code = part.code :: string, cwd = cwd, lang = part.lang }
	return id
end

function Code.find(id: string): Block?
	return current[id] or previous[id]
end

-- Whether `text` may be typed at a shell's prompt and run: not blank, within
-- RUN_MAX, and only text and line ends. A control character would reach the
-- shell as a key; so does a tab (probed on Tern 0.9.28: `cx:run` types it, and
-- zsh completed at it, cutting the line), so a block with tabs is copied only.
function Code.command(text: string): boolean
	return string.find(text, "%S") ~= nil and #text <= Code.RUN_MAX and string.find(text, "[%z\1-\9\11-\31\127]") == nil
end

-- Whether the block runs: a shell block of a known folder (a full path, as
-- lib/actions.luau `act_terminal` takes it) whose code is a `Code.command`.
function Code.runs(lang: string?, code: string, cwd: string?): boolean
	return lang ~= nil and Code.SHELL[lang] == true and cwd ~= nil and string.sub(cwd, 1, 1) == "/" and Code.command(code)
end

-- Runs ------------------------------------------------------------------------------------

-- How long a run's glyph breathes at most while the window has not opened its
-- tab (the outbox waits for the window's 1 s poll; an ack ends it sooner).
Code.RUN_WAIT_MS = 8000

-- A run of block `id` went out as action `action`: its glyph breathes and
-- takes no click until the ack.
function Code.ran(roster: any, id: string, action: string)
	local runs = roster.code_runs or {}
	roster.code_runs = runs
	runs[id] = { action = action, at = tern.now() }
	require("./fx").render_later(roster, Code.RUN_WAIT_MS + 100)
end

-- The window acked `action` (opened its tab, or failed: lib/actions.luau).
function Code.acked(roster: any, action: string)
	for id, run in roster.code_runs or {} do
		if run.action == action then
			roster.code_runs[id] = nil
		end
	end
end

-- ctx.code_runs: the runs that still wait; the old ones go.
function Code.view(roster: any, ctx: any)
	local now = tern.now() :: number
	local out: { [string]: boolean }? = nil
	for id, run in roster.code_runs or {} do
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

return Code
