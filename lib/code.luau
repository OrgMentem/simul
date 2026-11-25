--!strict
-- Shell commands for project runs and Markdown reference definitions for prompt sizing.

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
