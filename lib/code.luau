--!strict
-- Shell commands for project runs, Markdown reference definitions for prompt
-- sizing and link and image paths for the agent's folder.

local C = require("./contracts")
local Fence = require("./md_fence")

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

local ESCAPES = { ["%"] = "%25", ["#"] = "%23", ["?"] = "%3F", ["<"] = "%3C", [">"] = "%3E", ['"'] = "%22", ["'"] = "%27" }

-- A `Code.folder` as the start of a destination, with its `/`. What Tern
-- reads there as more than a name is escaped: `%XX`, a `#` position and, in
-- an image, a `?` query; so is what would end a `<…>` or a quoted `src`.
local function folder_base(cwd: string): string
	local dir = string.gsub(cwd, "[%%#%?<>\"']", ESCAPES)
	return if string.sub(dir, -1) == "/" then dir else dir .. "/"
end

-- A link or image destination made a full path under `cwd` when it is
-- relative. The node's `cwd` resolves images, path spans and most links, but
-- Tern 1.0.2 draws `[b](docs/b.md)` (one name under `docs/` or `diagrams/`)
-- as `span.ilink`, which it resolves beside Simul's pane. A full path, `~`, a
-- `#` anchor or any scheme (`https:`, `data:`, `mailto:`) stays.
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

-- A destination made full, as Markdown takes it: one with a space or a
-- parenthesis in the `<…>` form.
local function written(src: string, base: string): string
	local full = full_path(src, base)
	if full == src or string.find(full, "[%s()]") == nil then
		return full
	end
	return "<" .. string.gsub(full, "[<>]", ESCAPES) .. ">"
end

-- Every `](dest)` with a bare destination, which ends at a space or at the
-- parenthesis that closes it: `](docs/a(1).md)`. One pass over the text.
local function bare_paths(text: string, base: string): string
	local out: { string } = {}
	local copied, at = 1, 1
	while true do
		local open = string.find(text, "](", at, true)
		if open == nil then
			break
		end
		local from, depth = open + 2, 0
		local stop, look = #text + 1, from
		while true do
			local pos = string.find(text, "[%s()]", look)
			if pos == nil then
				break
			end
			local char = string.sub(text, pos, pos)
			if char == "(" then
				depth += 1
			elseif char == ")" and depth > 0 then
				depth -= 1
			else
				stop = pos
				break
			end
			look = pos + 1
		end
		-- With a parenthesis left open it is no destination.
		if depth == 0 and stop > from and string.sub(text, from, from) ~= "<" then
			table.insert(out, string.sub(text, copied, from - 1))
			table.insert(out, written(string.sub(text, from, stop - 1), base))
			copied = stop
		end
		at = stop
	end
	if copied == 1 then
		return text
	end
	table.insert(out, string.sub(text, copied))
	return table.concat(out)
end

-- `text` up to its last `>`, and the rest: a pattern that needs a `>` would
-- look for one from every start in the rest.
local function closed(text: string): (string, string)
	local last = string.find(text, ">[^>]*$") or 0
	return string.sub(text, 1, last), string.sub(text, last + 1)
end

-- The destinations in prose (no code span): every `](dest)` and `](<dest>)`
-- of a link or an image, and `<img src=…>`.
local function prose_paths(text: string, base: string): string
	-- The bare ones first: what they become is full, and stays.
	local head, rest = closed(bare_paths(text, base))
	head = string.gsub(head, "%]%(<[^>\n]*>", function(dest: string): string
		return "](<" .. full_path(string.sub(dest, 4, -2), base) .. ">"
	end)
	head = string.gsub(head, "<[Ii][Mm][Gg]%s[^>]*>", function(tag: string): string
		return image_tag(tag, base)
	end)
	return head .. rest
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

-- Tern offers its native Run action for shell fences. For a plain fence,
-- infer shell only from one literal invocation by path: the path, then
-- plain arguments. Each character stands for itself in `sh`: no quotes,
-- substitutions, globs, pipes, redirects or comments. The path itself takes
-- no `:`, `,` or `=`, so `/usr/bin/ld: cannot find -lx` stays text. No file
-- access at render time.
local function path_command(line: string, at: number): boolean
	local path, args = string.match(line, "^ *([~%w_./@+%-]+)([ %w_./@+,:=~%-]*)\r?$", at)
	return path ~= nil and args ~= nil and (args == "" or string.sub(args, 1, 1) == " ")
		and (string.find(path, "^/") or string.find(path, "^~/") or string.find(path, "^%.%.?/")) ~= nil
		and string.find(path, "[^/.]$") ~= nil
end

function Code.path_runs(text: string): string
	if (not string.find(text, "```", 1, true) and not string.find(text, "~~~", 1, true))
		or not string.find(text, "/", 1, true) then return text end
	local fence: string?, containers: { number }?, label: string?
	local body_is_path, indented = false, false
	local info, body_count, copied = 0, 0, 1
	local out: { string }? = nil
	for pos, raw in string.gmatch(text, "()([^\n]*)\n?") do
		local line = raw :: string
		if fence then
			local at = Fence.body(line, containers)
			if at then
				if Fence.closes(line, at, fence, indented) then
					if label and body_count == 1 and body_is_path then
						out = out or {}
						table.insert(out, string.sub(text, copied, info - 1))
						table.insert(out, "sh")
						copied = info + #label
					end
					fence = nil
				else
					body_count += 1
					body_is_path = label ~= nil and body_count == 1 and path_command(line, at)
				end
				continue
			end
		end
		local run, parents, after = Fence.open(line)
		fence, containers, label, indented = run, parents, nil, after == nil
		if after then
			local start, word = string.match(line, "^ *()([%a]*) *\r?$", after)
			local lang = if word then string.lower(word) else nil
			if start and (lang == "" or lang == "text" or lang == "plaintext") then
				info, label, body_count = (pos :: number) + (start :: number) - 1, word, 0
			end
		end
	end
	if not out then return text end
	table.insert(out, string.sub(text, copied))
	return table.concat(out)
end

-- `text` with its relative link and image destinations made full paths under
-- `cwd` (a `Code.folder`), so the card draws the pictures and opens the
-- files the agent's own pane does. Reference definitions (`[a]: docs/a.md`)
-- count; fences (`lib/md_fence.luau`) and code spans stay as written. An
-- indented code block is rewritten: telling one from a list's text takes a
-- whole Markdown parser. A path shown as text
-- (`` `lib/a.luau:3` ``) keeps Tern's pane folder: rewriting it would change
-- what the card shows. Text with no destination is returned as is.
function Code.paths(text: string, cwd: string?): string
	if not Code.folder(cwd) or (string.find(text, "](", 1, true) == nil and string.find(text, "]:", 1, true) == nil
		and string.find(text, "<[Ii][Mm][Gg]%s") == nil) then
		return text
	end
	local base = folder_base(cwd :: string)
	local fence: string?, containers: { number }?
	-- An indented fence is a list item's, or text of an indented block: it
	-- also ends at a line indented less than it (`deep`).
	local deep = 0
	return (string.gsub(text, "()([^\n]+)", function(pos: number, line: string): string
		-- `gsub` passes over empty lines: two line ends before this one.
		if containers and pos > 2 and string.byte(text, pos - 2) == 10 and table.find(containers, 0) then
			fence = nil -- a blank line ends a quote
		end
		if fence then
			-- A fence at the margin closes as Markdown says. For any other,
			-- its own column is unsure: any indent and quote markers close it,
			-- and the text after it counts as prose.
			local closed = if containers == nil and deep == 0 then Fence.closes(line, 1, fence)
				else string.find(line, "^[ \t>]*" .. fence .. string.sub(fence, 1, 1) .. "*[ \t\r]*$") ~= nil
			if closed then
				fence = nil
				return line
			end
			local at = Fence.body(line, containers)
			local word = if at then string.find(line, "%S", at) else nil
			if at and (word == nil or word - at >= deep) then
				return line
			end
			fence = nil
		end
		local run, parents = Fence.open(line)
		if run then
			local at = Fence.body(line, parents) or 1
			fence, containers, deep = run, parents, (string.find(line, "%S", at) or at) - at
			return line
		end
		-- A definition only when nothing but a quoted title follows: `[Note]: see
		-- docs` is prose, which the card shows as written.
		local head, dest, tail = string.match(line, "^( ? ? ?%[[^%]%^][^%]]*%]:%s*)([^%s<]+)(.*)$")
		if head ~= nil and dest ~= nil and tail ~= nil and (string.find(tail, "^%s*$") ~= nil or string.find(tail, "^%s+[\"'(]") ~= nil) then
			return head .. written(dest, base) .. tail
		end
		return line_paths(line, base)
	end))
end

-- The files the pictures of Markdown `text` name, in order, each once: the
-- destinations of `![…](…)` and `<img src=…>` that are paths, not addresses
-- or inline data (U.md's `picture_wake`). A destination in a code block counts too.
function Code.pictures(text: string): { string }
	local out: { string } = {}
	local function add(src: string?)
		if src ~= nil and src ~= "" and string.sub(src, 1, 1) ~= "#"
			and (string.find(src, "^%a[%w+.%-]*:") == nil or string.find(src, "^[Ff][Ii][Ll][Ee]:") ~= nil)
			and table.find(out, src) == nil then
			table.insert(out, src)
		end
	end
	local tags = closed(text)
	if string.find(text, "![", 1, true) ~= nil then
		-- Each look starts behind the destination before it.
		local at = 1
		while true do
			local _, open = string.find(text, "!%[[^%[%]\n]*%]%(", at)
			if open == nil then
				break
			end
			local _, stop, src = string.find(text, if open < #tags then "^<([^>\n]*)>" else "^([^%s)]+)", open + 1)
			if stop == nil and open < #tags then
				_, stop, src = string.find(text, "^([^%s)]+)", open + 1)
			end
			add(src)
			at = (stop or open) + 1
		end
	end
	for tag in string.gmatch(tags, "<[Ii][Mm][Gg]%s[^>]*>") do
		add(string.match(tag, "%s[Ss][Rr][Cc]%s*=%s*\"([^\"]*)\"") or string.match(tag, "%s[Ss][Rr][Cc]%s*=%s*'([^']*)'")
			or string.match(tag, "%s[Ss][Rr][Cc]%s*=%s*([^%s\"'>]+)"))
	end
	return out
end

-- The positions a path may end with, as Tern's Markdown reads them:
-- `a.rs:10`, `a.rs:10-20`, `a.rs:3:7`, `a.ts#L4`, `a.ts#L4C2`, `a.ts#L4-L9`.
local POSITIONS = { ":%d+:%d+$", ":%d+%-%d+$", ":%d+$", "#L%d+C%d+$", "#L%d+%-L%d+$", "#L%d+$" }

-- Whether `text` reads as a file, as Tern's Markdown links a path in prose
-- or a whole code span: a name with an extension, and a separator or a
-- position (`src/a.rs`, `keys.rs:12`, `~/x/b.md#L3`; not `ui.now`,
-- `and/or`, `styles/*.css`, `1.2/3.4`, a folder or a URL).
function Code.file_ref(text: string): boolean
	if string.find(text, "[%s%*%?%[%]{}<>|\"'`\\]") ~= nil or string.find(text, "^%a[%w+.%-]*://") ~= nil then
		return false
	end
	local body, position = text, false
	for _, pattern in POSITIONS do
		local at = string.find(body, pattern)
		if at ~= nil and at > 1 then
			body, position = string.sub(body, 1, at - 1), true
			break
		end
	end
	local ext = string.match(string.match(body, "[^/]*$") or "", "^[^.].-%.([%w_%-]+)$")
	return ext ~= nil and string.find(ext, "%a") ~= nil and (position or string.find(body, "/", 1, true) ~= nil)
end

-- Where a link to `dest` opens for the agent at `cwd`: a URL, a full path or
-- a `~` path as written; a relative path under `cwd` (`Code.folder`), since
-- Tern opens a relative one beside the pane that draws it (Simul's). A `%`
-- is escaped, as Tern reads `%XX` in a path, and so is the folder
-- (`folder_base`). nil for a `#` anchor, which has
-- no page of its own in a card, and for a relative path with no folder.
function Code.href(dest: string, cwd: string?): string?
	if dest == "" or string.sub(dest, 1, 1) == "#" then
		return nil
	end
	-- A scheme, but not a name and its position (`a.rs:12`).
	if string.find(dest, "^%a[%w+.%-]*:[^%d]") ~= nil then
		return dest
	end
	local base, path = "", dest
	if string.find(dest, "^[/~]") == nil then
		if not Code.folder(cwd) then
			return nil
		end
		-- Not `full_path`: it keeps `a.rs:12` as written, read as a scheme.
		base, path = folder_base(cwd :: string), if string.sub(dest, 1, 2) == "./" then string.sub(dest, 3) else dest
	end
	return base .. (string.gsub(path, "%%", "%%25"))
end

Code.shell = require("./move_panes").shell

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
