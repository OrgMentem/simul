--!strict
-- The agent button of settings › Areas: the user's own omp, run in the
-- background with Radar's hidden prompt and the user's description, answers
-- with one JSON object that fills the list or writes the pattern; "continue
-- in a pane" opens the same session in a Tern tab, and the page follows the
-- reply file it writes (areas prototype, rounds 4 and 5).
--
-- Round 5's run sent a listing of the home folder, hidden file names
-- included, to the model provider: the agent's own `read .` of $HOME. The run
-- here has no way to look at the disk at all:
--   * the hidden prompt carries Radar's own folder walk (lib/walk.luau: no
--     hidden folders, no ~/Library, 3 levels, at most 2000 folders), with the
--     omp session counts, so the agent needs no tool;
--   * `--no-tools` (no read, glob, bash or any built-in), `--no-extensions`,
--     no skills, rules or context files, a working folder that is an empty
--     folder in Radar's data folder, and an overlay that makes every folder a
--     restricted folder (`tools.restrictedFolders: [/]`), so any tool that is
--     left (the user's MCP tools) needs an approval that nobody can give in
--     print mode, under `--approval-mode always-ask` too;
--   * ages are by day (the start day of the newest session), so the prompt is
--     the same all day and hits the prompt cache.
-- The pane gets only `write` (for the reply file), under the same overlay:
-- each write asks the user.
--
-- Pure parts (prompt, parse, read_stream, argv) are tested; the run itself
-- needs `tern`.

local Walk = require("./walk")

local A = {}

A.MAX_TIME_S = 120
A.MAX_COST = 0.25
A.WATCH_MS = 1500
A.WALK_TEXT_MAX = 48000

export type Known = { path: string, sessions: number, newest: string? }

-- Paths ------------------------------------------------------------------------------------

function A.root(data: string): string
	return data .. "/bases-agent"
end

A.OVERLAY = [[# Agent Radar's agent button (settings › Areas): no memory recall, no
# autolearn, and every folder is a restricted folder, so a tool call
# anywhere needs an approval that print mode cannot give.
memory:
  backend: "off"
autolearn:
  enabled: false
tools:
  restrictedFolders:
    - /
]]

-- The dialect, as the prompt states it (lib/rx.luau implements it).
A.DIALECT = [[- The pattern must match the WHOLE folder path. Write paths from the home folder as ~/..., so start with ~.
- Literal characters match themselves; \ escapes the next one (\. is a dot).
- . is any one character; [abc] [a-z] is a set; [^/] is any character but /; [^/]+ is one folder name.
- \w is a letter, digit or _; \d is a digit.
- * + ? repeat the item before them: zero or more, one or more, zero or one.
- ( | ) group alternatives: ~/(code|work/[^/]+) matches ~/code and every folder in ~/work.
- Not supported: {n,m}, { , } lists (glob syntax), backreferences, lookarounds, flags. Matching is case-sensitive.]]

local function short(path: string, home: string): string
	if path == home then
		return "~"
	elseif string.sub(path, 1, #home + 1) == home .. "/" then
		return "~" .. string.sub(path, #home + 1)
	end
	return path
end

local function sessions_text(n: number, newest: string?): string
	if n == 0 then
		return "no omp sessions"
	end
	return n .. (if n == 1 then " omp session" else " omp sessions") .. (if newest ~= nil then ", newest started " .. newest else "")
end

-- The walk as prompt lines: the home folder's line, then one line per folder
-- that holds folders and has a git repository or an omp session in it or
-- below it (the rest of the home folder is no place for a projects folder: its names
-- would only cost tokens); `*` marks a git repository, `[N, day]` a folder's
-- sessions. Past A.WALK_TEXT_MAX, the deepest lines go first and the text
-- says so.
function A.walk_lines(walk: Walk.Result): ({ string }, boolean)
	local by_depth: { { string } } = { {}, {}, {}, {} }
	for _, folder in walk.folders do
		local n, _, projects = Walk.below(walk, folder.path)
		if #folder.kids > 0 and (folder.depth == 0 or n > 0 or projects > 0) then
			local names: { string } = {}
			for _, name in folder.kids do
				local child = walk.by_path[folder.path .. "/" .. name]
				local label = name
				if child ~= nil then
					if child.repo then
						label ..= "*"
					end
					if child.sessions > 0 then
						label ..= " [" .. child.sessions .. ", " .. (child.newest or "?") .. "]"
					end
				end
				table.insert(names, label)
			end
			local line = short(folder.path, walk.home) .. ": " .. table.concat(names, ", ")
			table.insert(by_depth[math.min(folder.depth + 1, 4)], line)
		end
	end
	local out: { string } = {}
	local size = 0
	local cut = false
	for _, lines in by_depth do
		for _, line in lines do
			if size + #line + 1 > A.WALK_TEXT_MAX then
				cut = true
				break
			end
			size += #line + 1
			table.insert(out, line)
		end
		if cut then
			break
		end
	end
	return out, cut
end

-- The folders that hold projects (git repositories), with the sessions in
-- them and below them.
function A.parent_lines(walk: Walk.Result): { string }
	local out: { string } = {}
	for _, folder in walk.folders do
		if not folder.repo then
			local n, newest, projects = Walk.below(walk, folder.path)
			if projects > 0 then
				local line = "- " .. short(folder.path, walk.home) .. ": " .. projects .. (if projects == 1 then " project, " else " projects, ") .. sessions_text(n, newest)
				if folder.sessions > 0 then
					line ..= " (" .. folder.sessions .. " of them started in " .. short(folder.path, walk.home) .. " itself)"
				end
				table.insert(out, line)
			end
		end
	end
	return out
end

-- The hidden prompt, appended to omp's system prompt (never in the session
-- file). `mode` "list" or "pattern"; `known`: projects Radar knows that the
-- walk does not reach; `reply`: the file a pane writes (nil: the background
-- run, which cannot).
function A.prompt(mode: string, walk: Walk.Result, known: { Known }, reply: string?): string
	local want = if mode == "list"
		then "The user wants a LIST of projects folders for areas, the most used first, at most 8."
		else "The user wants ONE PATTERN that matches their projects folders for areas, in this dialect:\n" .. A.DIALECT .. "\nMatch at most 8 folders. Do not match ~ itself. Prefer a pattern that also matches the next folder of the same kind (a new client, a new area) over a list of today's names."
	local shape = if mode == "list"
		then '{"mode": "list", "list": ["~/...", "~/..."], "why": "<one short sentence>"}'
		else '{"mode": "pattern", "pattern": "<the pattern>", "why": "<one short sentence>"}'
	local walk_lines, cut = A.walk_lines(walk)
	local lines = {
		"You are helping Agent Radar, a Tern plugin, set up the user's areas and their projects folders: the folders that hold their project folders, where Radar puts a new project. A project folder (a git repository, or one the user names as a project) is never an area's projects folder; its parent is. The home folder itself is never an area's projects folder.",
		"",
		"You have no tools and need none: Radar has looked at the disk for you, below. Do not ask to read files. Write every path from the home folder as ~/... .",
		"",
		want,
		"",
		"Your final message must be this one JSON object and nothing else (no code fence):",
		shape,
		"",
		"The folders in the user's home folder, from Radar's own walk (breadth first, " .. Walk.DEPTH .. " levels deep, at most " .. Walk.MAX .. " folders; hidden folders, ~/Library, node_modules and the inside of git repositories are left out" .. (if walk.cut then "; the walk stopped at " .. Walk.MAX .. " folders" else "") .. (if cut then "; the deepest lines are left out for length" else "") .. "). Each line is a folder and the folders in it; a name with * is a git repository (a project); [N, YYYY-MM-DD] is the number of omp sessions started in that folder and the day (UTC) the newest one started.",
		table.concat(walk_lines, "\n"),
		"",
		"The folders that hold projects, with the omp sessions started in them or below them:",
		table.concat(A.parent_lines(walk), "\n"),
	}
	if #known > 0 then
		table.insert(lines, "")
		table.insert(lines, "Project folders Radar knows that the walk does not reach:")
		for _, k in known do
			table.insert(lines, "- " .. short(k.path, walk.home) .. ": " .. sessions_text(k.sessions, k.newest))
		end
	end
	table.insert(lines, "")
	table.insert(lines, "Answer a request about sessions or how much a folder is used from these counts.")
	table.insert(lines, "")
	if reply == nil then
		table.insert(lines, "The user's message says where their projects live.")
	else
		table.insert(lines, "This is now an interactive session with the user, who may ask for changes. Each time you and the user settle on an answer, write the same JSON object to " .. reply .. " with your write tool, replacing the file; Agent Radar watches it. Write no other file. Your write asks the user first.")
	end
	return table.concat(lines, "\n")
end

-- Replies ----------------------------------------------------------------------------------

-- The JSON object in a reply text (the whole text, or its first { … last }).
function A.parse(text: string, decode: (string) -> any): any?
	local ok, value = pcall(decode, text)
	if ok and type(value) == "table" then
		return value
	end
	local inner = string.match(text, "(%b{})")
	if inner ~= nil then
		local ok2, v2 = pcall(decode, inner)
		if ok2 and type(v2) == "table" then
			return v2
		end
	end
	return nil
end

-- What omp's json stream says: the session id, the model, the cost, the
-- tools each request offered, the tool calls, the last assistant text, an
-- error notice and why it stopped.
function A.read_stream(stdout: string, decode: (string) -> any): any
	local out: any = { cost = 0, text = nil, model = nil, session = nil, notice = nil, stop = nil, error = nil, tools = 0, offered = nil }
	for line in string.gmatch(stdout, "[^\n]+") do
		local ok, ev = pcall(decode, line)
		if ok and type(ev) == "table" then
			if ev.type == "session" then
				out.session = ev.id
			elseif ev.type == "notice" and ev.level == "error" then
				out.notice = ev.message
			elseif ev.type == "tool_execution_end" then
				out.tools += 1
			elseif ev.type == "message_end" and type(ev.message) == "table" and ev.message.role == "assistant" then
				local m = ev.message
				out.model = m.model or out.model
				if type(m.usage) == "table" and type(m.usage.cost) == "table" and type(m.usage.cost.total) == "number" then
					out.cost += m.usage.cost.total
				end
				local rc = m.requestControls
				if type(rc) == "table" and type(rc.tools) == "table" and type(rc.tools.active) == "table" then
					out.offered = rc.tools.active
				end
				out.stop = m.stopReason
				out.error = m.errorMessage
				local parts: { string } = {}
				for _, c in m.content or {} do
					if type(c) == "table" and c.type == "text" and type(c.text) == "string" then
						table.insert(parts, c.text)
					end
				end
				if #parts > 0 then
					out.text = table.concat(parts, "")
				end
			end
		end
	end
	return out
end

-- The user's text as omp's message. omp reads every `@path` it finds in a
-- message into the prompt (its file mentions: a `@` at the start or after a
-- space or an opening bracket or quote; a folder gives its listing, hidden
-- names included), whatever `--no-tools` says: probed on omp 18.19.0, `--`
-- before the text stops option parsing but not that. A word joiner (U+2060)
-- before each such `@` keeps the text as the user typed it for the model and
-- makes it no mention (probed: no `fileMention` entry, the file unread).
A.WORD_JOINER = utf8.char(0x2060)

function A.user_text(text: string): string
	if utf8.len(text) == nil then
		-- Not UTF-8: every `@` gets the joiner.
		return (string.gsub(text, "@", A.WORD_JOINER .. "@"))
	end
	local out: { string } = {}
	local prev = ""
	for _, code in utf8.codes(text) do
		local ch = utf8.char(code)
		if ch == "@" and (prev == "" or string.match(prev, "^[%s%(%[{<\"'`]$") ~= nil) then
			table.insert(out, A.WORD_JOINER)
		end
		table.insert(out, ch)
		prev = ch
	end
	return table.concat(out)
end

-- The background run's argv (`root`: A.root; `script`: tools/areas-agent.sh).
-- `--` ends omp's options, so a text that starts with `-` is the message.
function A.argv(script: string, root: string, pidfile: string, prompt_file: string, describe: string): { string }
	return {
		"/bin/sh", script, "run", pidfile,
		"-p", "--mode", "json",
		"--session-dir", root .. "/sessions",
		"--cwd", root .. "/cwd",
		"--no-tools", "--no-extensions", "--no-skills", "--no-rules", "--no-context-files",
		"--approval-mode", "always-ask",
		"--config", root .. "/overlay.yml",
		"--append-system-prompt", prompt_file,
		"--max-time", tostring(A.MAX_TIME_S), "--max-cost", string.format("%.2f", A.MAX_COST),
		"--", A.user_text(describe),
	}
end

local function quote(s: string): string
	return "'" .. string.gsub(s, "'", "'\\''") .. "'"
end

-- The pane's command line: the same session, the same overlay, only `write`.
function A.pane_command(omp: string, root: string, session: string, prompt_file: string): string
	return table.concat({
		quote(omp), "--resume", quote(session), "--session-dir", quote(root .. "/sessions"),
		"--cwd", quote(root .. "/cwd"),
		"--tools", "write", "--no-extensions", "--no-skills", "--no-rules", "--no-context-files",
		"--approval-mode", "always-ask", "--config", quote(root .. "/overlay.yml"),
		"--append-system-prompt", quote(prompt_file),
	}, " ")
end

-- Whether a session id from the json stream is safe to put in a command.
function A.safe_id(id: any): boolean
	return type(id) == "string" and #id <= 80 and string.match(id, "^[%w%-]+$") ~= nil
end

-- Running -------------------------------------------------------------------------------

-- What tools/areas-agent.sh check found: nil until asked.
A.avail = nil :: any

local function t(): any
	return tern
end

function A.script(): string
	return t().plugin.dir .. "/tools/areas-agent.sh"
end

function A.check(rerender: () -> ())
	if A.avail ~= nil then
		return
	end
	A.avail = { state = "checking" }
	local ok = pcall(function()
		t().process.run({ "/bin/sh", A.script(), "check" }, { timeout_ms = 10000 }, function(result: any)
			local first, model = string.match(result.stdout or "", "^([^\n]*)\n?([^\n]*)")
			local word, version, path, missing = string.match(first or "", "^(%S+)%s*(%S*)%s*(%S*)%s*(.*)$")
			if word == "ok" then
				A.avail = { state = "ok", version = version, path = path, model = if model ~= "" then model else nil }
			elseif word == "old" then
				A.avail = { state = "old", version = version, path = path, missing = missing }
			else
				A.avail = { state = "missing" }
			end
			rerender()
		end)
	end)
	if not ok then
		A.avail = { state = "missing" }
	end
end

-- Why the button is off, or nil.
function A.blocked(): string?
	local av = A.avail
	if av == nil or av.state == "checking" then
		return "looking for omp…"
	elseif av.state == "missing" then
		return "omp is not installed: install it to let your agent do this, or type the folders"
	elseif av.state == "old" then
		return "omp " .. (av.version or "?") .. " is too old for this (it lacks " .. (av.missing or "?") .. "); update omp, or type the folders"
	end
	return nil
end

local seq = 0

-- Makes the run folders (sessions, prompts, an empty working folder) and the overlay.
local function prepare(root: string)
	local fs = t().fs
	for _, d in { "", "/sessions", "/prompts", "/run", "/replies", "/cwd" } do
		pcall(fs.mkdir, root .. d)
	end
	pcall(fs.write, root .. "/overlay.yml", A.OVERLAY)
end

-- Starts a run. `state` keeps it (`state.run`, `state.session`); `apply(reply)`
-- puts a reply into the editor and returns nil or why it was refused.
function A.start(state: any, mode: string, describe: string, prompt: string, apply: (any) -> string?, rerender: () -> ())
	if state.run ~= nil and state.run.state == "working" then
		return
	end
	local api = t()
	local root = A.root(api.plugin.data)
	prepare(root)
	seq += 1
	local run: any = { state = "working", mode = mode, started = os.time(), model = if A.avail ~= nil then A.avail.model else nil }
	state.run = run
	local function tick()
		if state.run == run and run.state == "working" then
			rerender()
			api.timer(1000, tick)
		end
	end
	api.timer(1000, tick)
	local function finish(fields: any)
		if state.run ~= run or run.state ~= "working" then
			return
		end
		for k, v in fields do
			run[k] = v
		end
		run.took = os.time() - run.started
		if run.state == "done" and run.reply ~= nil then
			local refused = apply(run.reply)
			if refused ~= nil then
				run.state, run.failed, run.why = "failed", "refused", "your agent's reply was refused: " .. refused
			end
		end
		if A.safe_id(run.session) then
			state.session = { id = run.session, mode = mode }
		end
		rerender()
	end
	local prompt_file = root .. "/prompts/" .. mode .. ".md"
	pcall(api.fs.write, prompt_file, prompt)
	local pidfile = root .. "/run/" .. seq .. ".pid"
	run.pidfile = pidfile
	local argv = A.argv(A.script(), root, pidfile, prompt_file, describe)
	run.argv = argv
	local decode = api.json.decode
	local ok, err = pcall(function()
		api.process.run(argv, { timeout_ms = (A.MAX_TIME_S + 30) * 1000 }, function(result: any)
			local st = A.read_stream(result.stdout or "", decode)
			local base: any = { cost = st.cost, model = st.model or run.model, session = st.session, tools = st.tools, offered = st.offered, status = result.status }
			if result.status == 127 or string.find(result.stderr or "", "omp not found", 1, true) then
				base.state, base.failed, base.why = "failed", "missing", "omp is not installed"
			elseif string.find(result.stderr or "", "No default model", 1, true) or string.find(result.stderr or "", "/login", 1, true) then
				base.state, base.failed, base.why = "failed", "login", "omp is not logged in: “" .. (string.match(result.stderr, "^[^\n]*") or "") .. "”"
			elseif st.notice ~= nil and string.find(st.notice, "Cost cap", 1, true) then
				base.state, base.failed, base.why = "failed", "cost", "the cost limit stopped it: “" .. st.notice .. "”"
			elseif st.error ~= nil and string.find(st.error, "Deadline", 1, true) then
				base.state, base.failed, base.why = "failed", "time", "the time limit (" .. A.MAX_TIME_S .. " s) stopped it"
			elseif result.status == -1 then
				base.state, base.failed, base.why = "failed", "time", "omp did not end in time and was stopped"
			else
				local reply = if st.text ~= nil then A.parse(st.text, decode) else nil
				if reply == nil then
					base.state, base.failed, base.why = "failed", "noreply", "no JSON reply in your agent's last message" .. (if st.text ~= nil then ": “" .. string.sub(st.text, 1, 160) .. "”" else "")
				else
					base.state, base.reply = "done", reply
				end
			end
			finish(base)
		end)
	end)
	if not ok then
		finish({ state = "failed", failed = "missing", why = "cannot start omp: " .. tostring(err) })
	end
end

-- Cancel: the run is let go at once; its omp is killed by the pid it wrote.
function A.cancel(state: any)
	local run = state.run
	if run == nil or run.state ~= "working" then
		return
	end
	run.state, run.failed, run.why, run.took = "failed", "cancelled", "cancelled", os.time() - run.started
	local api = t()
	local ok, pid = pcall(api.fs.read, run.pidfile, 64)
	if ok and type(pid) == "string" and string.match(pid, "^%d+") then
		pcall(function()
			api.process.run({ "/bin/kill", string.match(pid, "^%d+") :: string }, { timeout_ms = 3000 }, function() end)
		end)
	end
end

-- The pane: writes its prompt file and names the reply file it writes; the
-- payload of the window's `areas-pane` action (the window opens the tab).
-- Nil and why when it cannot.
function A.pane(state: any, prompt_for_reply: (reply: string) -> string): (any?, string?)
	local sess = state.session
	if sess == nil then
		return nil, "no session yet: ask your agent first"
	end
	if state.run ~= nil and state.run.state == "working" then
		return nil, "the background run still works on this session"
	end
	local api = t()
	local root = A.root(api.plugin.data)
	prepare(root)
	local reply = root .. "/replies/" .. sess.mode .. ".json"
	local prompt_file = root .. "/prompts/" .. sess.mode .. "-pane.md"
	pcall(api.fs.write, prompt_file, prompt_for_reply(reply))
	pcall(api.fs.remove, reply)
	local omp = if A.avail ~= nil and A.avail.path ~= nil and A.avail.path ~= "" then A.avail.path else "omp"
	state.watch = { path = reply, last = nil }
	-- The window builds the command (A.pane_command) from these.
	return { session = sess.id, mode = sess.mode, omp = omp }, nil
end

-- Follows the reply file while a pane may write it: a new text goes through
-- `apply`, then a draw. One loop per roster's state.
function A.watch(state: any, apply: (any) -> string?, rerender: () -> ())
	if state.watching then
		return
	end
	state.watching = true
	local api = t()
	local function step()
		local w = state.watch
		if w == nil then
			state.watching = false
			return
		end
		local ok, text = pcall(api.fs.read, w.path, 65536)
		if ok and type(text) == "string" and text ~= w.last then
			w.last = text
			local reply = A.parse(text, api.json.decode)
			if reply ~= nil then
				local refused = apply(reply)
				state.from_pane = { at = os.time(), why = reply.why, refused = refused }
				rerender()
			end
		end
		api.timer(A.WATCH_MS, step)
	end
	step()
end

return A
