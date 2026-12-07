--!strict
-- Shell commands for project runs, Markdown reference definitions for prompt
-- sizing and link and image paths for the agent's folder.

local C = require("./contracts")

local Code = {}

-- Reserve room for the rest of a project run record in the outbox.
Code.RUN_MAX = C.LIMIT.out_bytes - 1024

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
function Code.folder(cwd: string?): boolean
	return cwd ~= nil and string.sub(cwd, 1, 1) == "/" and string.find(cwd, "[%c\\]") == nil
end

-- A link or image destination made a full path under `cwd` when it is
-- relative: Tern resolves an `md` node's relative image sources and link
-- paths beside the pane that draws it (Simul's, not the agent's), so an
-- agent's `![a](docs/x.png)` showed only its chip and `[b](docs/b.md)`
-- opened beside Simul. A full path, `~`, a `#` anchor or any scheme
-- (`https:`, `data:`, `mailto:`) stays.
local function full_path(src: string, base: string): string
	if src == "" or string.find(src, "^[/~#]") ~= nil or string.find(src, "^%a[%w+.%-]*:") ~= nil then
		return src
	end
	if string.sub(src, 1, 2) == "./" then
		src = string.sub(src, 3)
	end
	return base .. src
end

-- One `<img …>` tag with its `src` made full (quoted or not, any case).
local function image_tag(tag: string, base: string): string
	for _, q in { '"', "'" } do
		local head, src, tail = string.match(tag, "^(.-%s[Ss][Rr][Cc]%s*=%s*" .. q .. ")([^" .. q .. "]*)(" .. q .. ".*)$")
		if head ~= nil and src ~= nil and tail ~= nil then
			return head .. full_path(src, base) .. tail
		end
	end
	local head, src, tail = string.match(tag, "^(.-%s[Ss][Rr][Cc]%s*=%s*)([^%s\"'>]+)(.*)$")
	if head == nil or src == nil or tail == nil then
		return tag
	end
	return head .. '"' .. full_path(src, base) .. '"' .. tail
end

-- The destinations in prose (no code span): every `](dest)` and `](<dest>)`
-- of a link or an image, and `<img src=…>`. A full path with a space takes
-- the `<…>` form.
local function prose_paths(text: string, base: string): string
	text = string.gsub(text, "%]%(<[^>\n]*>", function(dest: string): string
		return "](<" .. full_path(string.sub(dest, 4, -2), base) .. ">"
	end)
	text = string.gsub(text, "%]%([^%s%)<][^%s%)]*", function(dest: string): string
		local src = string.sub(dest, 3)
		local full = full_path(src, base)
		return if full ~= src and string.find(full, "%s") ~= nil then "](<" .. full .. ">" else "](" .. full
	end)
	return (string.gsub(text, "<[Ii][Mm][Gg]%s[^>]*>", function(tag: string): string
		return image_tag(tag, base)
	end))
end

-- One line outside a fence with its code spans (a backtick run up to the
-- next run of the same length) kept as written.
local function line_paths(line: string, base: string): string
	local out: { string } = {}
	local at = 1
	while true do
		local s, e = string.find(line, "`+", at)
		if s == nil or e == nil then
			break
		end
		local close: number? = nil
		local from = e + 1
		while true do
			local a, b = string.find(line, "`+", from)
			if a == nil or b == nil then
				break
			end
			if b - a == e - s then
				close = b
				break
			end
			from = b + 1
		end
		if close == nil then
			table.insert(out, prose_paths(string.sub(line, at, e), base))
			at = e + 1
		else
			table.insert(out, prose_paths(string.sub(line, at, s - 1), base))
			table.insert(out, string.sub(line, s, close))
			at = close + 1
		end
	end
	table.insert(out, prose_paths(string.sub(line, at), base))
	return table.concat(out)
end

-- `text` with its relative link and image destinations made full paths under
-- `cwd` (a `Code.folder`), so the card draws the pictures and opens the
-- files the agent's own pane does. Reference definitions (`[a]: docs/a.md`)
-- count; fences and code spans stay as written. A path shown as text
-- (`` `lib/a.luau:3` ``) keeps Tern's pane folder: rewriting it would change
-- what the card shows. Text with no destination is returned as is.
function Code.paths(text: string, cwd: string?): string
	if not Code.folder(cwd) or (string.find(text, "](", 1, true) == nil and string.find(text, "]:", 1, true) == nil
		and string.find(text, "<[Ii][Mm][Gg]%s") == nil) then
		return text
	end
	local dir = cwd :: string
	local base = if string.sub(dir, -1) == "/" then dir else dir .. "/"
	local fenced = false
	return (string.gsub(text, "[^\n]+", function(line: string): string
		if string.find(line, "^%s*```") ~= nil or string.find(line, "^%s*~~~") ~= nil then
			fenced = not fenced
			return line
		end
		if fenced then
			return line
		end
		-- A definition only when nothing but a quoted title follows: `[Note]: see
		-- docs` is prose, which the card shows as written.
		local head, dest, tail = string.match(line, "^( ? ? ?%[[^%]%^][^%]]*%]:%s*)([^%s<]+)(.*)$")
		if head ~= nil and dest ~= nil and tail ~= nil and (string.find(tail, "^%s*$") ~= nil or string.find(tail, "^%s+[\"'(]") ~= nil) then
			return head .. full_path(dest, base) .. tail
		end
		return line_paths(line, base)
	end))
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

return Code
