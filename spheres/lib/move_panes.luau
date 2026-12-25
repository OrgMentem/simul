--!nonstrict
-- Pane facts and exact-session restart shared by Simul and Spheres.
local Kv = require("./kv")
local Paths = require("./move_paths")
local Pane = {}

-- How an omp agent runs, from `tern process` on its pane: what the host half
-- stores per pane (`versions` in `tern.kv`) and what a restart needs.
export type Launch = {
	-- The omp process, the pane's foreground process.
	pid: number,
	-- The omp version it runs, when known, and how that is known: "process"
	-- (its executable's name: Tern's managed omp names each build by its
	-- version) or "transcript" (the newest build stamp in its session file).
	version: string?,
	via: string?,
	-- The command line it was started with, and its working directory.
	argv: { string },
	cwd: string,
	-- The shell omp runs in and the shell's directory; nil when omp is the
	-- pane's own program, which leaves no prompt to start a new omp from.
	shell: number?,
	shell_cwd: string?,
	-- The session file Tern links to the pane; nil when it names none.
	file: string?,
}

-- The programs of the agents Tern itself knows: omp, and the CLIs it opens as
-- chats. One of them as a pane's program makes the pane an agent even before
-- Tern reports its model.
local AGENT_PROGRAMS: { [string]: boolean } = { omp = true, claude = true, codex = true, copilot = true, agy = true, vibe = true }

-- Tern can report a pane as an agent when it runs a full-screen dashboard.
-- Older Tern versions also listed panes that reported progress with OSC 9;4.
-- Tern 0.9.10 keeps panes that only report progress out of the list.
-- Simul accepts a pane with a model, a reply or a known agent program
-- (`Pane.program`). This excludes dashboards from the roster, queue, bar,
-- keys, counts and sound. If Tern loses an omp surface, the window can still
-- identify the agent by the program its pane runs (`pane_program`).
function Pane.is_agent(model: string?, last_message: string?, program: string?): boolean
	return (model ~= nil and model ~= "")
		or (last_message ~= nil and last_message ~= "")
		or (program ~= nil and AGENT_PROGRAMS[program] == true)
end

-- Whether `program` is a known agent other than omp. Any other word of a
-- command line (`fg`, a wrapper, an alias) can still have started omp.
function Pane.other_agent(program: string?): boolean
	return program ~= nil and program ~= "omp" and AGENT_PROGRAMS[program] == true
end

-- Both separators count, so Windows paths (`C:\work\repo`) split too.
function Pane.basename(path: string): string
	return string.match(path, "([^/\\]+)[/\\]*$") or path
end

-- The words of one command, without their quotes; a quote can start inside a
-- word (`--prompt="two words"`).
local function words(command: string): { string }
	local out: { string } = {}
	local word: string?, quote: string? = nil, nil
	for i = 1, #command do
		local c = string.sub(command, i, i)
		if quote ~= nil then
			if c == quote then quote = nil else word = (word or "") .. c end
		elseif c == '"' or c == "'" then
			word, quote = word or "", c
		elseif string.find(c, "%s") then
			if word ~= nil then table.insert(out, word) end
			word = nil
		else
			word = (word or "") .. c
		end
	end
	if word ~= nil then table.insert(out, word) end
	return out
end

-- The options of `env` that take a value in the next word.
local ENV_VALUES: { [string]: boolean } = {
	["-u"] = true, ["--unset"] = true, ["-C"] = true, ["--chdir"] = true, ["-P"] = true,
}

-- Where in `list` (`words`) the program is: past `NAME=value` settings and an
-- `env` before it (`env NAME=value omp`, how simul_spawn starts an agent),
-- whose `-S` splits its text into the words that follow. An `env` that starts
-- nothing is the program itself.
local function program_at(list: { string }): number
	local at, env = 1, nil :: number?
	while true do
		local word = list[at]
		if word == nil then return env or at end
		if string.match(word, "^[%a_][%w_]*=") ~= nil then
			at += 1
		elseif Pane.basename(word) ~= "env" then
			return at
		else
			env = at
			at += 1
			while list[at] ~= nil and string.sub(list[at], 1, 1) == "-" do
				local option = list[at]
				local split = string.match(option, "^%-S(.+)$") or string.match(option, "^%-%-split%-string=(.*)$")
				if option == "-S" or option == "--split-string" then
					table.remove(list, at)
					split = list[at] or ""
				end
				if split ~= nil then
					table.remove(list, at)
					for i, part in words(split) do
						table.insert(list, at + i - 1, part)
					end
					break
				end
				at += if ENV_VALUES[option] then 2 else 1
				if option == "--" then break end
			end
		end
	end
end

-- The first word of a command line that is the program: past `NAME=value`
-- settings and `env` (with `raw` an `env` counts), quotes honored. Nil for an
-- empty command.
local function first_word(command: string, raw: boolean?): string?
	local rest = command
	while true do
		rest = string.match(rest, "^%s*(.-)$") or rest
		local word: string?
		local quote = string.sub(rest, 1, 1)
		if quote == '"' or quote == "'" then
			word = string.match(rest, "^" .. quote .. "([^" .. quote .. "]*)" .. quote)
			if word == nil then
				word = string.sub(rest, 2)
			end
		else
			word = string.match(rest, "^(%S+)")
		end
		if word == nil or word == "" then
			return nil
		end
		if quote ~= '"' and quote ~= "'" and string.match(word, "^[%a_][%w_]*=") then
			rest = string.sub(rest, #word + 1)
		elseif raw ~= true and Pane.basename(word) == "env" then
			local list = words(rest)
			return list[program_at(list)]
		else
			return word
		end
	end
end

-- Shell builtins that only prepare the shell for the program after them, as
-- in `cd /work && omp`.
local SETUP: { [string]: boolean } = {
	cd = true, pushd = true, export = true, source = true, ["."] = true,
	set = true, unset = true, umask = true, ulimit = true,
}

-- The commands of a line joined by `&&`, `||` or `;` outside quotes; a
-- backslash keeps the character after it (`/tmp/a\;b/omp` is one word).
local function commands(line: string): { string }
	local out: { string } = {}
	local start, i, quote = 1, 1, nil :: string?
	while true do
		-- A line can hold a whole prompt: go from one special character to the
		-- next, not byte by byte.
		local at = string.find(line, if quote == nil then "[\\\"'&|;]" elseif quote == "'" then "'" else '[\\"]', i)
		if at == nil then break end
		i = at
		local c = string.sub(line, i, i)
		if c == "\\" and quote ~= "'" then
			i += 2
		elseif quote ~= nil then
			if c == quote then quote = nil end
			i += 1
		elseif c == '"' or c == "'" then
			quote = c
			i += 1
		else
			local two = string.sub(line, i, i + 1)
			local cut = if two == "&&" or two == "||" then 2 elseif c == ";" then 1 else 0
			if cut > 0 then
				table.insert(out, string.sub(line, start, i - 1))
				i += cut
				start = i
			else
				i += 1
			end
		end
	end
	table.insert(out, string.sub(line, start))
	return out
end

local function program_name(word: string): string
	local name = Pane.basename(word)
	return string.match(name, "^(.+)%.[eE][xX][eE]$") or name
end

-- The `tern acp` options that take a value in the next word.
local ACP_VALUES: { [string]: boolean } = {
	["--resume"] = true, ["--fork"] = true, ["--model"] = true, ["--effort"] = true,
	["--mode"] = true, ["--prompt"] = true, ["--add-dir"] = true, ["--handoff"] = true,
}

-- The agent a `tern acp` command chats with: `tern acp ID` (Tern's palette),
-- `tern acp --resume ID:SESSION` (its relaunch) or `tern acp --typed=CLI …` (a
-- shell wrapper). Nil for any other `tern` command.
local function acp_agent(command: string): string?
	local list = words(command)
	local at = program_at(list) + 1
	if list[at] ~= "acp" then
		return nil
	end
	local resumed: string? = nil
	local i = at + 1
	while i <= #list do
		local word = list[i]
		local typed = string.match(word, "^%-%-typed=(.+)$")
		if typed ~= nil then
			return typed
		end
		local flag, value = string.match(word, "^(%-%-[%w%-]+)=(.*)$")
		flag = flag or word
		if ACP_VALUES[flag] then
			if value == nil then
				i += 1
				value = list[i]
			end
			if (flag == "--resume" or flag == "--fork") and value ~= nil then
				resumed = string.match(value, "^([^:]+):.")
			end
		elseif string.sub(word, 1, 1) ~= "-" then
			return word
		end
		i += 1
	end
	return resumed
end

-- The program an agent block runs, from its command line: `claude` for
-- `/usr/local/bin/claude --resume`, `omp` for `omp` and for
-- `cd /work && omp` (a pane's running line; Tern's own `program` for it is
-- `cd`, and a sandbox omp of 2026-12-14 started that way never had a rewind
-- mirrored on its card), and the agent of a `tern acp` chat (`agy` for
-- `tern acp agy`). Nil without a command.
local function find_program(command: string): string?
	local first: string? = nil
	for _, part in commands(command) do
		local word = first_word(part)
		if word ~= nil then
			local name = program_name(word)
			first = first or name
			if not SETUP[name] then
				return if name == "tern" then acp_agent(part) or name else name
			end
		end
	end
	return first
end

-- The window asks three times a poll for each agent, and the lines stay the
-- same: the answers are kept (`false`: no program), KEEP lines at most.
local KEEP = 256
local known: { [string]: string | false } = {}
local held = 0

function Pane.program(command: string?): string?
	if command == nil then
		return nil
	end
	local name = known[command]
	if name == nil then
		if held >= KEEP then
			known, held = {}, 0
		end
		name = find_program(command) or false
		known[command] = name
		held += 1
	end
	return name or nil
end

-- What to call an agent: its pane title, else the program its command runs,
-- else its project, else its pane. A title that only repeats the command (the
-- program's own path, which Tern shows until the program sets a title) does
-- not name anything, so it counts as no title. Nor does a setting in front of the
-- command (`SIMUL_START_MODEL=…`, lib/start_options.luau).
function Pane.name(title: string?, command: string?, project: string, pane: number): string
	if title ~= nil and title ~= "" and string.match(title, "^[A-Z_][A-Z0-9_]*=%S*$") == nil then
		local first = if command ~= nil then first_word(command, true) else nil
		if first == nil or (title ~= first and title ~= Pane.basename(first)) then
			return title
		end
	end
	local program = Pane.program(command)
	if program ~= nil then
		return program
	end
	if project ~= "" then
		return project
	end
	return "Agent " .. tostring(pane)
end

-- `text` on one line, cut to `max` characters with a trailing ellipsis.
function Pane.clip(text: string, max: number): string
	local line = string.gsub(text, "%s+", " ")
	line = string.match(line, "^%s*(.-)%s*$") or line
	local length = utf8.len(line)
	if length == nil then
		return if #line <= max then line else string.sub(line, 1, max - 1) .. "…"
	end
	if length <= max then
		return line
	end
	local cut = utf8.offset(line, max) or (#line + 1)
	return string.sub(line, 1, cut - 1) .. "…"
end

-- The omp agents of a closed window, from its decoded `tern inspect --window
-- <key> --json`: every pane Tern links to an omp session file whose program
-- has not exited (`exited` holds its status then; a JSON null decodes to nil,
-- proven in a 0.9.10 window half), in a tab or parked there. `quiet_ms` is
-- how long its pane has been quiet (0 while it works).
export type BackgroundPane = { pane: number, title: string, cwd: string, file: string, working: boolean, quiet_ms: number }
function Pane.background_panes(info: any): { BackgroundPane }
	local out: { BackgroundPane } = {}
	if type(info) ~= "table" or type(info.panes) ~= "table" then
		return out
	end
	for _, pane in info.panes do
		local status = if type(pane) == "table" then pane.exited else nil
		if
			type(pane) == "table"
			and type(pane.pane) == "number"
			and type(pane.omp_session_file) == "string"
			and pane.omp_session_file ~= ""
			and type(status) ~= "number"
			and type(status) ~= "table"
			and status ~= true
		then
			local working = pane.working == true
			local quiet = if type(pane.quiet_ms) == "number" and pane.quiet_ms > 0 then pane.quiet_ms else 0
			table.insert(out, {
				pane = pane.pane,
				title = if type(pane.title) == "string" then pane.title else "",
				cwd = if type(pane.cwd) == "string" then pane.cwd else "",
				file = pane.omp_session_file,
				working = working,
				quiet_ms = if working then 0 else quiet,
			})
		end
	end
	return out
end

-- The keys of the open windows, from a decoded `tern inspect --json` (its
-- `clients`), as a set; nil when the answer lists no clients.
function Pane.open_windows(info: any): { [string]: boolean }?
	if type(info) ~= "table" or type(info.clients) ~= "table" then
		return nil
	end
	local out: { [string]: boolean } = {}
	for _, client in info.clients do
		if type(client) == "table" and client.kind == "window" and type(client.window) == "string" then
			out[client.window] = true
		end
	end
	return out
end

-- The version in an executable's name, when the whole name is one: Tern's
-- managed omp keeps each build as `omp/versions/18.12.6`, so its processes are
-- named `18.12.6`. Nil for any other name (`omp`, `bun`, `python3.12`).
function Pane.build_name(name: any): string?
	if type(name) ~= "string" then
		return nil
	end
	return string.match(name, "^v?(%d+%.%d+%.%d+[%w%.%-]*)$")
end

-- The launch of the omp in a pane, from a decoded `tern process --json`
-- (`foreground` and `child` hold `pid`, `name`, `argv` and `cwd`), the session
-- file Tern links to the pane and the newest build stamp in that file. Nil
-- when the pane's foreground process is not omp (omp exited, or the shell runs
-- something else).
function Pane.launch(info: any, file: string?, stamped: string?): Launch?
	if type(info) ~= "table" or type(info.foreground) ~= "table" then
		return nil
	end
	local fg = info.foreground
	if type(fg.pid) ~= "number" or type(fg.argv) ~= "table" or type(fg.argv[1]) ~= "string" then
		return nil
	end
	local argv: { string } = {}
	for _, arg in fg.argv do
		if type(arg) ~= "string" then
			return nil
		end
		table.insert(argv, arg)
	end
	local from_name = Pane.build_name(fg.name)
	local command = Pane.basename(argv[1])
	if from_name == nil and command ~= "omp" and Pane.build_name(command) == nil then
		return nil
	end
	local version, via = from_name, if from_name ~= nil then "process" else nil
	if version == nil and stamped ~= nil then
		version, via = stamped, "transcript"
	end
	local child = info.child
	local shell: number? = nil
	local shell_cwd: string? = nil
	if type(child) == "table" and type(child.pid) == "number" and child.pid ~= fg.pid then
		shell = child.pid
		shell_cwd = if type(child.cwd) == "string" then child.cwd else nil
	end
	return {
		pid = fg.pid,
		version = version,
		via = via,
		argv = argv,
		cwd = if type(fg.cwd) == "string" then fg.cwd else "",
		shell = shell,
		shell_cwd = shell_cwd,
		file = if file ~= nil and file ~= "" then file else nil,
	}
end

-- omp's launch flags, from `packages/coding-agent/src/cli/flag-tables.ts`
-- (omp 18.12.6, and `--skill` from 19.4.11): the flags that take a value
-- whatever follows, the optional-value ones, the one that yields to a
-- flag-looking successor, and the ones that never take a value. A long flag
-- in none of them may be an extension's, which takes a successor that does
-- not start with "-".
local STRING_VALUE_FLAGS: { [string]: boolean } = {}
for _, flag in {
	"--cwd", "--config", "--add-dir", "--mode", "--fork", "--provider", "--model", "--smol", "--slow",
	"--goal", "--plan", "--prewalk-into", "--plan-yolo-into", "--max-time", "--service-tier", "--api-key",
	"--system-prompt", "--system-prompt-template", "--append-system-prompt", "--provider-session-id",
	"--prompt-cache-key", "--session-dir", "--models", "--tools", "--thinking", "--export", "--hook",
	"--extension", "-e", "--trusted-extension", "--plugin-dir", "--skills", "--skill", "--approval-mode",
} do
	STRING_VALUE_FLAGS[flag] = true
end
local OPTIONAL_VALUE_FLAGS: { [string]: boolean } = { ["--resume"] = true, ["-r"] = true, ["--restore"] = true, ["--session"] = true }
local SHADOWABLE_FLAGS: { [string]: boolean } = { ["--plan"] = true }
local VALUELESS_FLAGS: { [string]: boolean } = {}
for _, flag in {
	"--help", "--version", "--allow-home", "--continue", "--from-claude", "--from-codex", "--no-session",
	"--no-tools", "--no-lsp", "--no-pty", "--hide-thinking", "--advisor", "--external-thinking", "--prewalk",
	"--no-prewalk", "--plan-yolo", "--print", "--print-thoughts", "--no-extensions", "--no-skills",
	"--no-rules", "--no-title", "--no-ui", "--auto-approve", "--yolo",
} do
	VALUELESS_FLAGS[flag] = true
end
-- The selectors a relaunch drops: it resumes its own session instead. So do
-- the start model and level (`--model`, legacy `--provider`, `--thinking`): a
-- resumed session runs its last model, role and level, and `--model` would
-- put it back on its first model and run its `default` role there (omp
-- 19.2.1, probed 2026-11-28; omp/FEED.md §9.1).
local ONE_SHOT_FLAGS: { [string]: boolean } = {}
for _, flag in { "--resume", "-r", "--restore", "--session", "--continue", "-c", "--fork", "--from-claude", "--from-codex", "--goal", "--model", "--provider", "--thinking" } do
	ONE_SHOT_FLAGS[flag] = true
end

-- Whether launch flag `flag` takes the next argument `next` as its value
-- (omp's `flagConsumesValue`).
local function consumes_value(flag: string, next: string?): boolean
	if string.sub(flag, 1, 2) == "--" and string.find(flag, "=", 1, true) then
		return false
	end
	if next == nil then
		return false
	end
	if STRING_VALUE_FLAGS[flag] then
		return true
	end
	local value_like = string.sub(next, 1, 1) ~= "-"
	if SHADOWABLE_FLAGS[flag] then
		return value_like
	end
	if OPTIONAL_VALUE_FLAGS[flag] then
		return value_like and next ~= ""
	end
	if string.sub(flag, 1, 2) == "--" and not VALUELESS_FLAGS[flag] then
		return value_like
	end
	return false
end

-- omp's launch arguments (after the program) as a relaunch of the same session
-- keeps them, like omp's own `/restart` (`restartArgv`): every flag stays with
-- its value; the session selectors go, and so do positionals (the first
-- prompt, `@file` arguments), which are already in the transcript. Everything
-- after `--` is prompt text.
function Pane.restart_argv(args: { string }, omit_cwd: boolean?): { string }
	local kept: { string } = {}
	local i = 1
	while i <= #args do
		local arg = args[i]
		if arg == "--" then
			break
		end
		if string.sub(arg, 1, 1) == "-" then
			local takes = consumes_value(arg, args[i + 1])
			local flag = if string.sub(arg, 1, 2) == "--" then (string.match(arg, "^([^=]*)") :: string) else arg
			if ONE_SHOT_FLAGS[flag] or (omit_cwd and flag == "--cwd") then
				if takes then
					i += 1
				end
			else
				table.insert(kept, arg)
				if takes then
					i += 1
					table.insert(kept, args[i])
				end
			end
		end
		i += 1
	end
	return kept
end

-- `word` as one shell word: as it is when it holds only safe characters, else
-- in single quotes, with each `'` and `\` written outside them as `\'` and
-- `\\`. Inside single quotes POSIX shells read every character as it is but
-- fish reads `\'` and `\\` as escapes; outside them both read a backslash the
-- same way, so no word can end a quote early or add a command in either.
function Pane.shell_quote(word: string): string
	if word ~= "" and string.match(word, "^[%w%-%._/=:@,+%%]+$") then
		return word
	end
	local quoted = string.gsub(word, "[\\']", function(char: string): string
		return "'\\" .. char .. "'"
	end)
	return "'" .. quoted .. "'"
end

-- The command that starts `launch` again on the newest omp and resumes its
-- session in a new pane, for an omp that is its pane's own program (no shell
-- to type into). Tern starts it without the user's shell setup, so the program
-- is `bin`, the newest omp, by its path; a bare name stays only when `bin` is
-- unknown. Nil without a session file.
function Pane.restart_command(launch: Launch, bin: string?, omit_cwd: boolean?): { string }?
	if launch.file == nil then
		return nil
	end
	local args = table.move(launch.argv, 2, #launch.argv, 1, {})
	local out: { string } = { bin or launch.argv[1] }
	for _, arg in Pane.restart_argv(args, omit_cwd) do
		table.insert(out, arg)
	end
	table.insert(out, "--resume")
	table.insert(out, launch.file :: string)
	return out
end

-- Tern does not expose its exact session link in the synchronous API. The
-- owner's recent inspect snapshot supplies it. A /new between that snapshot
-- and the signal can resume the previous session; both session files remain.
function Pane.stop(cx, entry, current, now)
	local pane = cx.session:pane(entry.pane)
	if not current or not pane or not pane.at_prompt or pane.exited ~= nil
		or pane.cwd ~= current.snap_cwd or pane.title ~= current.snap_title
		or not current.snap_at or now - current.snap_at > 3000 then
		return false, "The pane changed since the move checked its omp session"
	end
	if not current or current.state ~= "idle" or current.file ~= entry.file or current.session ~= entry.session
		or current.pid ~= entry.pid or current.started ~= entry.started or current.cwd ~= entry.cwd then
		return false, "The agent is no longer idle in the same session"
	end
	local ok, signal = pcall(function() return cx.procs:signal(entry.pid, "terminate") end)
	return ok and signal.signaled == true, if ok then nil else tostring(signal)
end

-- An absolute `path` with its `.` and `..` parts resolved, so that
-- `/p/app/../shared/x` reads as `/p/shared/x`, outside `/p/app`.
local function normal(path: string): string
	local parts: { string } = {}
	for part in string.gmatch(path, "[^/]+") do
		if part == ".." then
			table.remove(parts)
		elseif part ~= "." then
			table.insert(parts, part)
		end
	end
	return "/" .. table.concat(parts, "/")
end

-- `path` under `to` when it names a place in the moved folder `from`, else nil.
function Pane.moved_path(path: string, from: string, to: string): string?
	if string.sub(path, 1, 1) ~= "/" then return nil end
	return Paths.path(normal(path), from, to)
end

-- omp's launch flags whose value is a path (true), or text that names a
-- file when one is there ("text": `--system-prompt` and its kin take either).
local PATH_FLAGS: { [string]: true | "text" } = {}
for _, flag in {
	"--cwd", "--config", "--add-dir", "--session-dir", "--export", "--hook", "--extension", "-e",
	"--trusted-extension", "--plugin-dir", "--skill",
} do
	PATH_FLAGS[flag] = true
end
for _, flag in { "--system-prompt", "--system-prompt-template", "--append-system-prompt" } do
	PATH_FLAGS[flag] = "text"
end

-- A launch's argv after a move of folder `from` to `to`: the program and the
-- value of each path flag (`--add-dir /p/app/lib`, `--config=/p/app/c.json`)
-- that names a place in the folder name it under `to`, so the resumed agent
-- finds its executable, config and extensions. A prompt flag's value moves
-- only when `is_file` finds a file at its new place; else it is the prompt's
-- text. Every other argument stays as it is, even one that looks like a path
-- (`--prompt-cache-key=/p/app`).
function Pane.moved_argv(argv: { string }, from: string, to: string, is_file: ((string) -> boolean)?): { string }
	local function rebase(flag: string, value: string): string?
		local kind = PATH_FLAGS[flag]
		local moved = if kind ~= nil then Pane.moved_path(value, from, to) else nil
		if moved ~= nil and kind == "text" and not (is_file ~= nil and is_file(moved)) then return nil end
		return moved
	end
	local out: { string } = table.move(argv, 1, #argv, 1, {})
	if out[1] ~= nil then out[1] = Pane.moved_path(out[1], from, to) or out[1] end
	local i = 2
	while i <= #out do
		local arg = out[i]
		if arg == "--" then break end
		if string.sub(arg, 1, 1) == "-" then
			local flag, value = string.match(arg, "^(%-%-[^=]+)=(.*)$")
			if flag ~= nil then
				local moved = rebase(flag, value :: string)
				if moved ~= nil then out[i] = flag .. "=" .. moved end
			elseif consumes_value(arg, out[i + 1]) then
				i += 1
				out[i] = rebase(arg, out[i]) or out[i]
			end
		end
		i += 1
	end
	return out
end

-- Why a tab opened now would not be on this machine, or nil: Tern opens a new
-- tab on the host the window shows (Tern 1.0.3 `new_tab_with`), with a folder
-- and a command of this machine. Nil when Tern cannot say.
function Pane.away(cx: any): string?
	local ok, hosts = pcall(function() return cx.hosts:list() end)
	for _, host in if ok and type(hosts) == "table" then hosts else {} do
		if host.current and host.kind ~= "local" then
			return "Tern shows another host, and the tab would open there. Show a session of this computer, then try again"
		end
	end
	return nil
end

-- `move` ({from, to, is_file}): the folder move the agent's session moved
-- with; its launch paths in the folder then name the new place
-- (Pane.moved_argv).
function Pane.resume(cx, entry, file, cwd, info, physical, profile_env, gate, new_tab, move)
	local launch = Kv.shallow(entry)
	launch.file, launch.cwd = file, cwd
	local bin = entry.executable or entry.argv[1]
	if move then
		launch.argv = Pane.moved_argv(entry.argv, move.from, move.to, move.is_file)
		bin = Pane.moved_path(bin, move.from, move.to) or bin
	end
	if new_tab then
		-- The caller has verified the stopped pane through the daemon. Only
		-- a guarded move claim may start its replacement in another window.
		if not physical or not gate then return nil, "The resume has no move claim" end
		-- The window can have switched while the claim was saved.
		-- The claim is used, so no Retry follows: name the session to resume.
		if Pane.away(cx) then return nil, "Tern showed another host, so Simul did not start this agent. Resume its session yourself: " .. file end
	elseif entry.kind == "shell" then
		-- A prompt says nothing about unsubmitted input. Leave that shell
		-- alone and start the same session in its replacement pane.
		if not info or not info.at_prompt or info.running or info.busy or info.exited then return nil, "The agent's shell is not at its prompt" end
	elseif not info or info.exited == nil then
		return nil, "The original agent pane is no longer available"
	end
	local argv = Pane.restart_command(launch, bin, true)
	if not argv then return nil, "The resume command cannot run" end
	local quote = Pane.shell_quote
	local words = {}
	for _, arg in { "/usr/bin/env", "-u", "OMP_PROFILE", "-u", "PI_PROFILE" } do
		table.insert(words, quote(arg))
	end
	if profile_env then
		for _, key in { "HOME", "PI_CONFIG_DIR", "PI_CODING_AGENT_DIR", "XDG_DATA_HOME", "OMP_PROFILE" } do
			local value = profile_env[key]
			if key ~= "OMP_PROFILE" or value ~= "" then table.insert(words, quote(key .. "=" .. value)) end
		end
	else
		table.insert(words, quote("PI_CODING_AGENT_DIR=" .. entry.profile))
	end
	-- In the guarded shell the first launch supplies the session. On
	-- reopen Tern appends its own selector, possibly for a different file.
	local argc = if physical and gate then #argv - 2 else #argv
	for i = 1, argc do table.insert(words, quote(argv[i])) end
	local command = table.concat(words, " ")
	if physical then
		local guard = [=[
set -eu
where=$1; expected=$2; shift 2
[ "$(pwd -P)" = "$where" ] || exit 72
case $(uname -s) in
  Darwin) actual=$(/usr/bin/stat -f '%d:%i' .) ;;
  *) actual=$(stat -c '%d:%i' .) ;;
esac
[ "$actual" = "$expected" ] || exit 72
]=]
		if gate then
			local args = {}
			for _, arg in gate do table.insert(args, quote(arg)) end
			-- Tern reuses the pane command for restore and fork. Only its initial
			-- launch consumes the move claim; a later reopen has its own session flag.
			guard ..= string.format([=[
if [ "$#" -eq %d ]; then
  %s >/dev/null
  set -- "$@" --resume %s
else
  reopen() { shift %d; [ "$#" -eq 2 ] && [ -n "$2" ] || return 1; case "$1" in --resume|--restore|--fork) return 0;; *) return 1;; esac; }
  reopen "$@" || exit 72
fi
]=], #words, table.concat(args, " "), quote(file), #words)
		end
		command = "/bin/sh -c " .. quote(guard .. 'exec "$@"') .. " sh " .. quote(physical) .. " " .. quote(entry.cwd_id) .. " " .. command
	end
	local options, display = { cwd = cwd, command = command }, { focus = false }
	if new_tab then return cx.layout:new_tab(options, display) end
	return cx.layout:split(entry.pane, "right", options, display)
end

function Pane.session_id(path: string): string?
	local id = string.match(path, "_([^_/]+)%.jsonl$")
	return if id and string.match(id, "^[A-Za-z0-9._%-]+$") then id else nil
end

-- The window's name in keys and notes: "main" for the empty main-window key.
function Pane.window_name(key: string?): string
	if key == nil or key == "" then
		return "main"
	end
	return key
end

-- The shells a run types into, by the pane's program (Tern's
-- PaneInfo.program: `zsh`, maybe a path or a login `-zsh`); nil for another.
local SHELLS = { zsh = "zsh", bash = "bash", fish = "fish" }
function Pane.shell(program: string?): string?
	local name = if program ~= nil then string.match(program, "([^/]+)$") else nil
	return if name ~= nil then SHELLS[(string.gsub(name, "^%-", ""))] else nil
end

return Pane
