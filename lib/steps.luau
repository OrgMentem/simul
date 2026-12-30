--!strict
-- What a working card says the agent does, in plain words (0.87.0; user,
-- 2026-11-11, on raw shell commands in the working lane: "Is there something
-- more helpful that we could display here instead? … Especially for less
-- technical users?"; design B of the steps prototype, branch
-- prototype/steps).
--
-- Host half: `Steps.facts` reads the turn's stream items into `facts.step`
-- (lib/transcript.luau, lib/feed.luau). View: `Steps.words` names a call
-- (the step line, the stream's call lines), `Steps.count_words` counts a
-- fold's calls, `Steps.signal` and `Steps.outcome` give the lines under the
-- step.

local C = require("./contracts")
local Subagents = require("./subagents")

local Steps = {}

-- A heading or message counts while at most this many calls followed it: it
-- still describes the work in hand.
local FRESH_CALLS = 2
-- A call that runs this long is a long step (user, 2026-11-11: "raise the
-- long threshold to 5 min").
Steps.LONG_S = 300
-- This many failed runs of the same input make a stuck step.
Steps.STUCK_N = 3
-- Calls that a long run is normal for: a subagent's own rows show its progress.
local LONG_OK: { [string]: boolean } = { task = true, wait = true }
-- A lead line's length.
local LEAD = 110
-- The things a wait line's tooltip names.
local TIP_LINES = 8

local function one_line(text: string, limit: number): string
	local flat = string.gsub(text, "%s+", " ")
	flat = string.match(flat, "^ ?(.-) ?$") or flat
	if utf8.len(flat) ~= nil and (utf8.len(flat) :: number) > limit then
		return string.sub(flat, 1, (utf8.offset(flat, limit) or (#flat + 1)) - 1) .. "…"
	end
	return flat
end

-- The last part of a path; a URL gives its host.
local function short_path(target: string): string
	local host = string.match(target, "^%a+://([^/]+)")
	if host ~= nil then
		return host
	end
	-- An edit's input names its file in its header: [path#TAG].
	local named = string.match(target, "^%[([^%]#]+)#")
	if named ~= nil then
		target = named
	end
	return string.match(target, "([^/]+)/*$") or target
end

-- The command without what only sets the scene: `set -e;`, `cd DIR &&`,
-- `export X=…;`, `X=1 `, `sudo `, `time `, `env `. Each pattern is linear: a
-- lazy run before `%s*` is not (the first `;&|` ends the scene anyway).
local function bare(command: string): string
	local out = command
	local patterns = {
		"^%s*set%s+[%+%-]%a+%f[%A]%s*[;&]+%s*(.*)$",
		"^%s*set%s+%-%a*o%s+pipefail%f[%A][ \t]*[;&\n]+%s*(.*)$",
		"^%s*set%s+%-%a+%s+%-%a*o%s+pipefail%f[%A][ \t]*[;&\n]+%s*(.*)$",
		"^%s*cd%s[^;&|]*&&%s*(.*)$",
		"^%s*cd%s[^;&|]*;%s*(.*)$",
		"^%s*export%s[^;&|]*[;&]+%s*(.*)$",
		"^%s*[%a_][%w_]*=[^%s]*%s+(.*)$",
		"^%s*sudo%s+(.*)$",
		"^%s*time%s+(.*)$",
		"^%s*env%s+(.*)$",
	}
	while true do
		local found = false
		for _, pattern in patterns do
			local rest = string.match(out, pattern)
			if rest ~= nil and rest ~= "" then
				out, found = rest, true
				break
			end
		end
		if not found then
			return out
		end
	end
end

Steps.bare = bare

local SEARCH: { [string]: boolean } = { rg = true, grep = true, ag = true, fd = true, find = true, ack = true }
local READ: { [string]: boolean } = { cat = true, head = true, tail = true, less = true, bat = true, wc = true, sed = true, awk = true, jq = true, nl = true }
local LOOK: { [string]: boolean } = { ls = true, tree = true, du = true, stat = true, file = true }
local FILES: { [string]: boolean } = { mkdir = true, cp = true, mv = true, rm = true, touch = true, ln = true, chmod = true }
local PACKAGES: { [string]: boolean } = { npm = true, pnpm = true, yarn = true, bun = true, pip = true, pip3 = true, uv = true, brew = true, cargo = true, go = true, gem = true }
local RUNNERS: { [string]: boolean } = {
	bash = true, sh = true, zsh = true, npm = true, pnpm = true, yarn = true, bun = true, npx = true, cargo = true, go = true,
	python = true, python3 = true, luau = true, node = true, make = true, just = true, deno = true, uv = true,
	pytest = true, vitest = true, jest = true, swift = true, xcodebuild = true,
}
local CHECKERS: { [string]: boolean } = {
	["luau-analyze"] = true, eslint = true, ruff = true, mypy = true, prettier = true, shellcheck = true, biome = true, clippy = true,
}
local GIT: { [string]: string } = {
	commit = "Saving changes", push = "Publishing changes", pull = "Fetching changes", fetch = "Fetching changes",
	status = "Looking over the changes", diff = "Looking over the changes", log = "Looking over the history", show = "Looking over the changes", blame = "Looking over the history",
	merge = "Merging changes", rebase = "Merging changes", ["cherry-pick"] = "Merging changes",
	worktree = "Switching branches", checkout = "Switching branches", switch = "Switching branches", branch = "Switching branches",
	add = "Staging changes", stash = "Setting changes aside", reset = "Undoing changes", restore = "Undoing changes",
}

local function words_of(command: string): { string }
	local out: { string } = {}
	for word in string.gmatch(command, "[^%s]+") do
		table.insert(out, word)
		if #out >= 12 then
			break
		end
	end
	return out
end

-- The program a word names: `tools/tern-release` is `tern-release`.
local function program(word: string): string
	return string.lower(string.match(word, "([^/]+)$") or word)
end

-- The words that make a runner's command a test run, whole: `inspect.py` and
-- `latest.sh` are none.
local TESTS: { [string]: boolean } = { test = true, tests = true, spec = true, specs = true, pytest = true, vitest = true, jest = true, unittest = true, nextest = true, xctest = true, runtests = true }

local function runs_tests(lower: string): boolean
	for word in string.gmatch(lower, "[%a%d]+") do
		-- `test1`, `test2`: a number names which.
		if TESTS[string.match(word, "^(.-)%d*$") :: string] then
			return true
		end
	end
	return false
end

-- Stages that fail only when their input's writer did: they pass it on.
local PASSES: { [string]: boolean } = { tail = true, cat = true, tee = true }

-- A `set -o pipefail` of its own among what `bare` took from before the test.
local function sets_pipefail(command: string): boolean
	local before = "\n" .. string.sub(command, 1, #command - #bare(command))
	return string.find(before, "[;&\n]%s*set%s+%-%a*o%s+pipefail%f[%A]") ~= nil
		or string.find(before, "[;&\n]%s*set%s+%-%a+%s+%-%a*o%s+pipefail%f[%A]") ~= nil
end

local function passes_on(pipeline: string): boolean
	for stage in string.gmatch(pipeline, "|%s*([^%s|]*)") do
		if not PASSES[program(stage)] then
			return false
		end
	end
	return true
end

-- Whether a test command's exit status is that of its tests, so that the card
-- may say how they went: not behind a pipe without pipefail, not before
-- another command (`;`, `||`), not in the background, and not when the input
-- was cut. A failed `a && b` may be b's failure.
local function tests_status(command: string, failed: boolean?): boolean
	if string.sub(command, -3) == "…" then
		return false
	end
	local rest = string.gsub(bare(command), "\\\n", " ")
	rest = string.gsub(rest, "[%s;]+$", "")
	rest = string.gsub(rest, "%d*>&[%d%-]+", " ")
	rest = string.gsub(rest, "&>", ">")
	if string.find(rest, "||", 1, true) or string.find(rest, "[;\n]")
		or (string.find(rest, "|", 1, true) and not sets_pipefail(command))
		or (failed and (string.find(rest, "&&", 1, true) or not passes_on(rest))) then
		return false
	end
	return string.find((string.gsub(rest, "&&", " ")), "&", 1, true) == nil
end

-- A shell command in plain words. Only its first part counts: `a | b` and
-- `a; b` are read as `a` (the later parts mostly trim its output).
function Steps.command_words(command: string): string
	local cmd = bare(command)
	local first = string.match(cmd, "^[^|;&]*") or cmd
	local words = words_of(first)
	if #words == 0 then
		return "Running a command"
	end
	local name = program(words[1])
	local lower = string.lower(first)
	local second = if words[2] ~= nil then string.lower(words[2]) else ""

	if string.find(lower, "%-%-help") or second == "-h" or second == "help" then
		return "Checking how " .. name .. " works"
	end
	if name == "git" then
		return GIT[second] or "Using git"
	end
	if name == "ssh" then
		for i = 2, #words do
			local w = words[i]
			if string.sub(w, 1, 1) ~= "-" and not string.find(w, "^['\"]") then
				return "Working on " .. (string.match(w, "@(.+)$") or w)
			end
		end
		return "Working on another machine"
	end
	if name == "scp" or name == "rsync" then
		return "Copying files"
	end
	if SEARCH[name] then
		return "Searching the code"
	end
	if READ[name] then
		return "Reading files"
	end
	if LOOK[name] then
		return "Looking through folders"
	end
	if FILES[name] then
		return "Arranging files"
	end
	if name == "curl" or name == "wget" or name == "http" then
		local host = string.match(first, "https?://([^/%s'\"]+)")
		return if host ~= nil then "Calling " .. host else "Calling a web service"
	end
	if name == "gh" then
		if second == "pr" then
			return "Working on a pull request"
		elseif second == "run" then
			return "Checking the CI run"
		end
		return "Checking GitHub"
	end
	if name == "tern-release" then
		return "Releasing"
	end
	if name == "tern-sandbox" or name == "shots.sh" then
		return "Trying it in a test window"
	end
	if name == "tern" and (second == "send" or second == "capture") then
		return "Messaging another agent"
	end
	if name == "sleep" then
		return "Waiting"
	end
	if name == "kill" or name == "pkill" or name == "killall" then
		return "Stopping a program"
	end
	if PACKAGES[name] and (second == "install" or second == "add" or second == "i" or second == "ci") then
		return "Installing packages"
	end
	if CHECKERS[name] or string.find(lower, "%-%-noemit") or string.find(lower, "cargo clippy") or string.find(lower, "cargo check") then
		return "Checking the code"
	end
	if RUNNERS[name] or string.find(lower, "^%./") then
		if runs_tests(lower) then
			return "Running tests"
		end
		if string.find(lower, "build") or string.find(lower, "archive") or name == "make" or name == "tsc" then
			return "Building the project"
		end
		if string.find(lower, "release") or string.find(lower, "publish") or string.find(lower, "deploy") then
			return "Releasing"
		end
		if name == "bash" or name == "sh" or name == "zsh" or name == "python" or name == "python3" or name == "node" or name == "luau" then
			local script = words[2]
			if script ~= nil and string.sub(script, 1, 1) ~= "-" then
				return "Running " .. program(script)
			end
			return "Running a script"
		end
	end
	if name == "tsc" or name == "make" then
		return "Building the project"
	end
	if name == "docker" or name == "kubectl" or name == "podman" then
		return "Managing containers"
	end
	return "Running " .. name
end

-- An omp `agent://` call (omp's internal URLs, its agent-protocol.ts): what
-- it does and the agent it names. A write to `agent://<id>` (or `all`, a
-- `?progress` update, another omp's `agent://<pid>/<id>`) is a "message"; a
-- write to `agent://<id>/model` or `/effort` changes its "settings"; a read
-- returns its "result" (`agent://<id>/<json path>`, `agent://<pid>/<id>`).
-- Nil for any other call.
function Steps.agent_call(tool: { name: string, target: string? }): (string?, string?)
	local name = string.lower(tool.name)
	local target = tool.target
	if (name ~= "write" and name ~= "read") or target == nil then
		return nil, nil
	end
	local host, path = string.match(target, "^agent://([^/?#%s]+)([^?#]*)")
	if host == nil then
		return nil, nil
	end
	local parts: { string } = {}
	for part in string.gmatch(path :: string, "[^/]+") do
		table.insert(parts, part)
	end
	-- Another omp's agent: its pid, then the agent's id (none: its main
	-- agent), named `<pid>/<id>` so two omps' `Access` differ.
	local id = if string.match(host, "^%d+$") and parts[1] ~= nil then host .. "/" .. table.remove(parts, 1) :: string else host
	if name == "read" then
		return "result", id
	end
	if #parts == 1 and (parts[1] == "model" or parts[1] == "effort") then
		return "settings", id
	end
	return "message", id
end

-- omp's tools that edit files.
Steps.EDITS = { edit = true, write = true, ast_edit = true } :: { [string]: boolean }

-- Whether a call of one of them is about a file: a write to agent:// is a
-- message, one to proc:// stops or feeds a job.
function Steps.edit_call(tool: { name: string, target: string? }): boolean
	local target = tool.target
	return Steps.EDITS[string.lower(tool.name)] == true and Steps.agent_call(tool) == nil
		and (target == nil or string.sub(target, 1, 7) ~= "proc://")
end

-- What a rewind says of the file edits it leaves on disk: their number, or
-- none when `unsure` says that not every call of those steps is known.
function Steps.edits_stay(edits: number, unsure: boolean): string?
	if unsure then
		return if edits > 0 then "File edits stay on disk" else "Any file edits stay on disk"
	end
	if edits == 0 then return nil end
	return if edits == 1 then "1 file edit stays on disk" else edits .. " file edits stay on disk"
end

-- omp's receipt for a message that reached one live agent, which says no
-- more than the message's line does. Any other result (queued, a broadcast's
-- count, a failure) says something new.
function Steps.routine_receipt(out: string?): boolean
	return out ~= nil and string.match(out, "^Delivered to [^\n]+%.$") ~= nil
end

-- The agents a message goes to, as a line names them.
function Steps.recipient(id: string): string
	return if id == "all" then "all subagents" else id
end

-- The kind a stream fold counts a call as: its tool's name, or
-- `agent_message` for a message to a subagent (a `write`, not an edit).
function Steps.count_kind(tool: { name: string, target: string? }): string
	return if Steps.agent_call(tool) == "message" then "agent_message" else tool.name
end

-- A tool call in plain words (the step line and the stream's call lines).
function Steps.words(tool: { name: string, target: string?, full: string?, more: { string }? }): string
	local name = string.lower(tool.name)
	local input = tool.full or tool.target
	if name == "bash" then
		return if input ~= nil and input ~= "" then Steps.command_words(input) else "Running a command"
	end
	local target = tool.target
	local act, agent = Steps.agent_call(tool)
	if act == "message" then
		return "Messaging " .. Steps.recipient(agent :: string)
	elseif act == "settings" then
		return "Changing " .. (agent :: string) .. "'s settings"
	elseif act == "result" then
		return if agent == "peers" then "Checking other agents" else "Reading " .. (agent :: string) .. "'s result"
	end
	if name == "read" then
		return if target ~= nil then "Reading " .. short_path(target) else "Reading files"
	elseif name == "edit" or name == "ast_edit" then
		if target == nil then
			return "Editing files"
		end
		local more = if tool.more ~= nil then " and " .. #tool.more .. " more" else ""
		return "Editing " .. short_path(target) .. more
	elseif name == "write" then
		return if target ~= nil then "Writing " .. short_path(target) else "Writing a file"
	elseif name == "grep" or name == "find" or name == "glob" or name == "search" or name == "ast_grep" then
		return "Searching the code"
	elseif name == "lsp" then
		return "Checking the code"
	elseif name == "web_search" then
		return "Searching the web"
	elseif name == "fetch" or name == "browser" or string.find(name, "^browse") then
		local host = if target ~= nil then string.match(target, "^%a+://([^/]+)") else nil
		return if host ~= nil then "Reading " .. host else "Using the browser"
	elseif name == "task" then
		return "Handing work to subagents"
	elseif name == "eval" then
		return "Running a script"
	elseif name == "computer" then
		return "Using the desktop"
	elseif name == "wait" then
		return "Waiting"
	elseif name == "simul_message" then
		return "Messaging another agent"
	elseif name == "simul_spawn" then
		return "Spawning an agent"
	elseif name == "todo" then
		return "Updating the plan"
	elseif name == "recall" or name == "reflect" then
		return "Checking its memory"
	elseif name == "ask" then
		return "Asking you"
	end
	return "Using " .. tool.name
end

local function counted(n: number, one: string, many: string): string
	return tostring(n) .. "\u{a0}" .. (if n == 1 then one else many)
end

-- A stream fold's count of one kind of call in plain words ("3 commands",
-- "2 reads"), or nil to keep the tool's name.
function Steps.count_words(name: string, n: number): string?
	local tool = string.lower((string.gsub(name, " ", "_")))
	if tool == "read" then
		return counted(n, "read", "reads")
	elseif tool == "edit" or tool == "write" or tool == "ast_edit" then
		return counted(n, "edit", "edits")
	elseif tool == "bash" or tool == "eval" then
		return counted(n, "command", "commands")
	elseif tool == "grep" or tool == "find" or tool == "glob" or tool == "search" or tool == "ast_grep" then
		return counted(n, "search", "searches")
	elseif tool == "web_search" or tool == "fetch" or tool == "browser" then
		return counted(n, "web lookup", "web lookups")
	elseif tool == "task" then
		return counted(n, "subagent", "subagents")
	elseif tool == "agent_message" then
		return counted(n, "message", "messages")
	end
	return nil
end

-- Facts from the stream ----------------------------------------------------------

local function heading(item: C.StreamItem): string?
	local text = item.text
	if text == nil then
		return nil
	end
	-- Only a real heading: Claude's thoughts have none, and their first line is raw.
	return string.match(text, "^%s*%*%*(.-)%*%*")
end

-- The first sentence of a message.
local function first_sentence(text: string): string
	local flat = string.gsub(text, "%s+", " ")
	-- "e.g. " and "i.e. " end no sentence.
	flat = string.gsub(flat, "%f[%a]([ei]%.[ge]%.) ", "%1\1")
	local sentence = string.match(flat, "^%s*(.-[%.!?])%s") or flat
	return one_line((string.gsub(sentence, "\1", " ")), LEAD)
end

-- `facts.step` from the turn's stream items, oldest first, or nil when they
-- say nothing a card shows:
--   lead   the newest thought heading or message that at most FRESH_CALLS
--          calls followed (one line)
--   since  when the last call started, while it runs
--   fails  failed runs of the last call's input this turn, when 2 or more
--   files  distinct files edited or written
--   tests  "pass" or "fail": the last test run; nil while that run is in the
--          background and its end is unknown (`item.bg`), when it was cut
--          while it ran, when its exit status is not the tests', and for a
--          pass that a later edit followed
-- A call omp never ran (`item.halt` "skipped") changed and tested nothing.
function Steps.facts(items: { C.StreamItem }?): C.Step?
	if items == nil or #items == 0 then
		return nil
	end
	local out: C.Step = {}
	local calls_after = 0
	for i = #items, 1, -1 do
		local item = items[i]
		if item.k == "call" then
			calls_after += 1
			if calls_after > FRESH_CALLS then
				break
			end
		elseif item.k == "think" then
			local h = heading(item)
			if h ~= nil and h ~= "" then
				out.lead = one_line(h, LEAD)
				break
			end
		elseif item.k == "text" and item.text ~= nil and string.find(item.text :: string, "%S") then
			out.lead = first_sentence(item.text :: string)
			break
		end
	end
	local last: C.StreamItem? = nil
	for i = #items, 1, -1 do
		if items[i].k == "call" then
			last = items[i]
			break
		end
	end
	if last ~= nil and last.ended == nil and not last.failed and last.started ~= nil then
		out.since = last.started
	end
	local edited: { [string]: boolean } = {}
	local files, fails = 0, 0
	for _, item in items do
		if item.k ~= "call" or item.name == nil or item.halt == "skipped" then
			continue
		end
		local name = string.lower(item.name :: string)
		local running = item == last and item.ended == nil and not item.failed
		local edits = item.target ~= nil and Steps.edit_call({ name = name, target = item.target })
		if edits and not running and not item.failed and item.halt == nil then
			local function changed(path: string)
				local file = short_path(path)
				if not edited[file] then
					edited[file] = true
					files += 1
				end
			end
			changed(item.target :: string)
			for _, path in item.more or {} do
				changed(path)
			end
		end
		if edits and out.tests == "pass" then
			out.tests = nil
		end
		if name == "bash" and not running and Steps.words({ name = name, target = item.target, full = item.full }) == "Running tests" then
			local known = item.bg == nil and item.halt == nil and tests_status(item.full or item.target or "", item.failed)
			out.tests = if not known then nil elseif item.failed then "fail" else "pass"
		end
		-- The target too: a message's input is its text, the same text can go to several agents.
		if last ~= nil and item.failed and item.full ~= nil and item.full == last.full and item.name == last.name and item.target == last.target then
			fails += 1
		end
	end
	if files > 0 then
		out.files = files
	end
	if fails >= 2 then
		out.fails = fails
	end
	if next(out) == nil then
		return nil
	end
	return out
end

-- A subagent's row says only that it stopped; its task job, while omp lists
-- it, says whether it failed or was cancelled. A row that stopped after the
-- job did ran another turn since.
function Steps.sub_state(sub: C.Subagent, jobs: { C.Job }?): string
	if sub.state ~= "running" then
		for _, job in jobs or {} do
			if (job.status == "failed" or job.status == "cancelled") and Subagents.runs(job, sub)
				and (sub.ended == nil or job.ended == nil or sub.ended <= job.ended + 1) then
				return job.status
			end
		end
	end
	return sub.state
end

-- A job in a few words (WaitJob.name): its name, else the first clause of
-- omp's caption ("Builds the release, then polls it" gives "Builds the
-- release"), else its command while that is short and plain ("npm test"). A
-- job with no name has its command as its label, a long one cut to "...", and
-- an older feed does not say which it is. One with no label has its id there.
local function job_name(job: C.Job, caption: string?): string?
	local label = job.label
	local labelled = label ~= job.id
	if labelled and job.command ~= nil then
		local command = one_line(job.command, math.huge)
		local head = string.match(label, "^(.*)%.%.%.$") or string.match(label, "^(.*)…$")
		local unnamed = label == command or (head ~= nil and string.sub(command, 1, #head) == head)
		if not unnamed then return one_line(label, LEAD) end
	end
	if caption ~= nil then
		local said = one_line(caption, LEAD)
		return string.match(said, "^(.-)[,;] ") or said
	end
	-- The label shows a command of more than one line as one.
	local lines = job.command ~= nil and string.find(job.command, "%S%s*\n%s*%S") ~= nil
	return if labelled and not lines and #label <= 32 and string.find(label, "[;&|<>$`\"\\\n]") == nil then label else nil
end

-- A subagent's call in plain words for its parent's card: without the lines a
-- read asked for ("steps.luau:10-40,90:raw") and other agents' names. Nil for
-- its own wait, which says nothing of the work.
local AGENT_STEP: { [string]: string } = { message = "Messaging an agent", settings = "Changing an agent's settings", result = "Reading an agent's result" }
local function plain_step(tool: C.Tool): string?
	local act, target = Steps.agent_call(tool), tool.target
	if act ~= nil then return AGENT_STEP[act] end
	if target ~= nil and string.lower(tool.name) == "read" then
		local raw, lines
		repeat
			target, raw = string.gsub(target :: string, ":raw$", "")
			target, lines = string.gsub(target :: string, ":[%d,+%-]+$", "")
		until raw + lines == 0
	end
	local words = Steps.words({ name = tool.name, target = target })
	return if words ~= "Waiting" then words else nil
end

-- What a running `wait` call waits for (C.Waits), from the feed's subagents
-- and background jobs and the turn's messages. `since`: when the call began;
-- what ended after it counts as done, and so does a subagent that ended after
-- the oldest one that runs began: `wait` returns at each end, and the next
-- call still waits for the same group. omp lists a subagent's async task as a
-- job too (Subagents.runs): the subagent row stays, and a task with no row
-- stands for one. The job says when a run began: a subagent's own `started` is
-- that of its first run.
function Steps.waits(subs: { C.Subagent }?, jobs: { C.Job }?, hands: { C.Hand }?, since: number?, cut: C.SubCut?): C.Waits
	local out: C.Waits = { subagents = {}, jobs = {} }
	local group = since or math.huge
	local early: { string } = {}
	for _, job in jobs or {} do
		if job.kind ~= "task" or job.status ~= "running" then continue end
		if job.started ~= nil then group = math.min(group, job.started) end
		local row = Subagents.of(subs, job)
		-- A row that ended before this run began is of an earlier run.
		if row == nil or (row.state ~= "running" and row.ended ~= nil and job.started ~= nil and row.ended < job.started) then
			table.insert(early, job.label)
		end
	end
	for _, sub in subs or {} do
		local live = sub.state == "running"
		if live or (sub.ended ~= nil and sub.ended >= group) then
			local tool = sub.tool
			table.insert(out.subagents, { name = sub.name, state = Steps.sub_state(sub, jobs), doing = if live and tool ~= nil then plain_step(tool) else nil })
		end
	end
	local unlisted = Subagents.unlisted(subs, jobs, cut)
	if unlisted.agents > 0 then out.more_agents = unlisted.agents end
	if unlisted.jobs > 0 then out.more_jobs = unlisted.jobs end
	if unlisted.agents_plus then out.agents_plus = true end
	if unlisted.jobs_plus then out.jobs_plus = true end
	if not unlisted.hide then
		for _, name in early do table.insert(out.subagents, { name = name, state = "running" }) end
	end
	for _, job in jobs or {} do
		-- A task's row tells its end (Steps.sub_state); a failed one with no row is told here.
		if job.kind == "task" and (job.status ~= "failed" or Subagents.of(subs, job) ~= nil) then continue end
		if job.status == "running" or (since ~= nil and job.ended ~= nil and job.ended >= since) then
			local caption = if job.caption ~= nil and string.find(job.caption, "%S") ~= nil then job.caption else nil
			table.insert(out.jobs, { name = job_name(job, caption), status = job.status, caption = caption })
		end
	end
	for _, hand in hands or {} do
		if hand.expects_reply then
			out.reply = true
		end
	end
	return out
end

-- The card's step and tool from a feed. The writer keeps the last call
-- after it ends. Drop a finished wait from both lines, not from the trail:
-- the tool name alone would still say "Waiting". An older writer without
-- times gives no evidence that the wait ended.
function Steps.feed(value: { [string]: any }): (C.Step?, C.Tool?)
	local step = Steps.facts(value.turn.items)
	local tool = value.tool
	if tool == nil or string.lower(tool.name) ~= "wait" then return step, tool end
	if tool.ended_at ~= nil then return step, nil end
	local current: C.Step = step or {}
	current.since = tool.started_at or current.since
	local subs = if value.subagents ~= nil then Subagents.feed_rows(value) else nil
	current.waits = Steps.waits(subs, value.jobs, value.turn.hands, current.since, Subagents.cut(value))
	return current, tool
end

local function lower_first(text: string): string
	return string.lower(string.sub(text, 1, 1)) .. string.sub(text, 2)
end

-- An agent whose subagents run works through them: it does not only wait
-- (U.waits), and its card says what they do (helper_text).
function Steps.helped(waits: C.Waits): boolean
	if (waits.more_agents or 0) > 0 then return true end
	for _, sub in waits.subagents do
		if sub.state == "running" then return true end
	end
	return false
end

-- The newest step of the subagents that work, after how many are done of how
-- many when there is more than one: "Reading steps.luau", "1/4 · Reading
-- steps.luau". Their names say little, so only the tooltip has them.
local function helper_text(waits: C.Waits): string
	local total, done, doing = waits.more_agents or 0, 0, nil :: string?
	for _, sub in waits.subagents do
		if sub.state ~= "cancelled" then total += 1 end
		if sub.state == "done" then done += 1 end
		doing = doing or sub.doing
	end
	local count = (if done > 0 then done .. "/" else "") .. total .. (if waits.agents_plus then "+" else "")
	if doing == nil then return count .. "\u{a0}" .. (if count == "1" then "subagent" else "subagents") end
	return if count == "1" then doing else count .. " · " .. doing
end

-- What a card says while its `wait` call runs: what its subagents do while one
-- works (helper_text), else what it waits for: "Builds the release", "1/3 jobs"
-- (one is done), "1 job · Reply from KEYS", or a failure (true: "Failed: Runs
-- the tests"). `reply`: the caller's words for the reply it waits for. With no
-- such words the reply is told only when nothing runs: `waits.reply` stays true
-- after the answer came.
function Steps.wait_text(waits: C.Waits, reply: string?): (string, boolean)
	if Steps.helped(waits) then return helper_text(waits), false end
	local broken, failed = 0, nil :: string?
	for _, sub in waits.subagents do
		if sub.state == "failed" then broken += 1 end
	end
	if broken > 0 then failed = broken .. "\u{a0}" .. (if broken == 1 then "subagent" else "subagents") .. " failed" end
	local total, done, live, name = waits.more_jobs or 0, 0, waits.more_jobs or 0, nil :: string?
	for _, job in waits.jobs do
		total += 1
		if job.status == "running" then
			live, name = live + 1, job.name
		elseif job.status == "failed" then
			failed = failed or (if job.name ~= nil then "Failed: " .. job.name else "Job failed")
		elseif job.status ~= "cancelled" then
			done += 1
		end
	end
	local parts: { string } = {}
	if live > 0 then
		local one = total == 1 and not waits.jobs_plus
		table.insert(parts, if one and name ~= nil then name
			else (if done > 0 then done .. "/" else "") .. total .. (if waits.jobs_plus then "+" else "") .. "\u{a0}" .. (if one then "job" else "jobs"))
	end
	if reply ~= nil then table.insert(parts, reply) end
	if failed ~= nil then return failed, true end
	if #parts == 0 then return if waits.reply then "Reply" else "Waiting", false end
	return table.concat(parts, " · "), false
end

-- Whether that text names work or a failure, not only a reply or nothing.
function Steps.tells(waits: C.Waits): boolean
	if Steps.helped(waits) or (waits.more_jobs or 0) > 0 then return true end
	for _, list in { waits.subagents, waits.jobs } :: { any } do
		for _, row in list do
			if row.status == "running" or row.status == "failed" or row.state == "failed" then return true end
		end
	end
	return false
end

-- That line's tooltip: each thing it waits for, a line apiece, at most
-- TIP_LINES. The reply always has its line; what failed comes first, and the
-- jobs come before the subagents that work: the card's line names no job then.
function Steps.wait_tip(waits: C.Waits, reply: string?): string
	local helped = Steps.helped(waits)
	local lines: { string }, live: { string }, subs: { string } = {}, {}, {}
	for _, sub in waits.subagents do
		if sub.state == "running" then
			table.insert(subs, sub.name .. (if sub.doing ~= nil then ": " .. lower_first(sub.doing) else ""))
		elseif sub.state == "failed" then
			table.insert(lines, sub.name .. " failed")
		end
	end
	for _, job in waits.jobs do
		if job.status == "running" or job.status == "failed" then
			local text = job.caption or job.name or "A job"
			if job.name ~= nil and string.sub(text, 1, #job.name) ~= job.name then text = job.name .. ": " .. text end
			if job.status == "failed" then table.insert(lines, "Failed: " .. text) else table.insert(live, text) end
		end
	end
	table.move(live, 1, #live, #lines + 1, lines)
	table.move(subs, 1, #subs, #lines + 1, lines)
	local shown = math.min(#lines, if reply ~= nil then TIP_LINES - 1 else TIP_LINES)
	local more = #lines - shown + (waits.more_agents or 0) + (waits.more_jobs or 0)
	local out = table.move(lines, 1, shown, 1, {} :: { string })
	if reply ~= nil then table.insert(out, reply) end
	if more > 0 then table.insert(out, "+" .. more .. " more") end
	if #out == 0 then return if waits.reply then "Waiting for a reply" else "Waiting" end
	return (if helped then "At work\n" else "Waiting for\n") .. table.concat(out, "\n")
end

-- The waits of a card whose running call is `wait`, else nil.
function Steps.waiting(step: C.Step?, tool: C.Tool?): C.Waits?
	if step == nil or tool == nil or string.lower(tool.name) ~= "wait" then
		return nil
	end
	return step.waits
end

-- The card's lines ----------------------------------------------------------------

-- The step line after the open to-do: a fresh heading or message, else the
-- last call in plain words. A `wait` call has a line of its own
-- (Steps.wait_text).
function Steps.step(step: C.Step?, tool: C.Tool?): string?
	if Steps.waiting(step, tool) ~= nil then
		return nil
	end
	if step ~= nil and step.lead ~= nil then
		return step.lead
	end
	if tool ~= nil then
		return Steps.words(tool)
	end
	return nil
end

local function span(secs: number): string
	return string.format("%d min", math.floor(secs / 60))
end

-- A line that asks for a look: a stuck step, else a long one. `kind` is
-- "stuck" or "slow".
function Steps.signal(step: C.Step?, tool: C.Tool?, now: number): (string?, string?)
	if step == nil then
		return nil, nil
	end
	local fails = step.fails
	if fails ~= nil and fails >= Steps.STUCK_N then
		return string.format("The same step failed %d times · trying again", fails), "stuck"
	end
	local since = step.since
	if since ~= nil and tool ~= nil and now - since >= Steps.LONG_S and not LONG_OK[string.lower(tool.name)] then
		local words = Steps.words(tool)
		return "One step has run for " .. span(now - since) .. " · " .. string.lower(string.sub(words, 1, 1)) .. string.sub(words, 2), "slow"
	end
	return nil, nil
end

-- What the turn has done, for the line after the last to-do: "2 files
-- changed · tests pass", or nil when there is nothing to say.
function Steps.outcome(step: C.Step?): string?
	if step == nil then
		return nil
	end
	local parts: { string } = {}
	local files = step.files
	if files ~= nil and files > 0 then
		table.insert(parts, string.format("%d file%s changed", files, if files == 1 then "" else "s"))
	end
	if step.tests == "pass" then
		table.insert(parts, "tests pass")
	elseif step.tests == "fail" then
		table.insert(parts, "tests fail")
	end
	if #parts == 0 then
		return nil
	end
	return table.concat(parts, " · ")
end

return Steps
