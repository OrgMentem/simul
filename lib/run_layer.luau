--!strict
-- The Run layer (0.244.0; user, 2026-11-25, design B of
-- prototype/run-commands: "B", then "yes add 1-4 to B, use the deck", "do
-- 6/7"). Host half: the commands of each folder, the runs the windows
-- report, the layer's facts and buttons, and the Commands card of a
-- project's page. The windows run them (lib/runs.luau).
--
-- A folder's commands, one per name (the first source wins):
--   yours        kv `run_cmds_v1`, added with + (Tern's prompt)
--   mkdocs.yml   or zensical.toml: `zensical serve` when zensical is named
--                in the requirements or pyproject, else `mkdocs serve`
--   package.json its scripts, through pnpm, bun, yarn or npm by lock file
--   justfile     its recipes
-- The Run row shows at most ROW buttons: your pins (kv `run_pins_v1`, in your
-- order), then your own commands; with no pin, Simul picks servers, then
-- test, then build (RANK). `⋯ N more` opens a line for every command, with
-- Run (once) and Pin or Unpin. Every run has its line (its state, Open, Log
-- or Hide, Stop or ↻ and ✕) until you close it; the row's facts are the
-- runs (`● docs:8000`, `test ✗1`). Weight 3 for a failed run, 1 for a
-- running one; quiet when neither.
local C = require("./contracts")
local LayerViews = require("./layer_views")
local Model = require("./model")
local require = require("./once")(function(path: string): any return (require(path)) end)

local RunLayer = {}

RunLayer.ID = "run"
RunLayer.ROW = 3
-- The rows a small pane's Run submenu holds at most, its separator included:
-- Tern scrolls neither a menu that has submenus nor the submenu, and a phone
-- on its side (402 px high) shows about 8.
RunLayer.MENU_ROWS = 8
RunLayer.DETECT_S = 60 -- a folder's files are read again after this
RunLayer.READ_MS = 5000 -- the limit for one read of the folders
RunLayer.LABEL_MAX = 40

export type Cmd = { key: string, label: string, cmd: string, yours: boolean, also: { string }? }
export type Run = C.Run & { window: string }

-- What detection reads: the files `RunLayer.refresh` got, or a test's fake.
export type Io = {
	read: (path: string) -> string?,
	exists: (path: string) -> boolean,
	decode: (text: string) -> any,
}

local RANK: { [string]: number } = { dev = 1, start = 2, serve = 3, docs = 4, preview = 5, test = 6, build = 7 }

-- Where a command came from, by its key.
function RunLayer.source(key: string): string
	if string.sub(key, 1, 6) == "yours:" then return "yours" end
	if string.sub(key, 1, 4) == "npm:" then return "package.json" end
	if string.sub(key, 1, 5) == "just:" then return "justfile" end
	return "mkdocs.yml"
end

-- Detection -------------------------------------------------------------------

-- The recipes of a justfile: lines that start a recipe at column 0 (not a
-- setting, an import or an assignment).
function RunLayer.recipes(text: string): { string }
	local out: { string } = {}
	local seen: { [string]: boolean } = {}
	for line in string.gmatch(text, "[^\n]+") do
		if string.find(line, ":=", 1, true) then continue end
		-- `%f`: the name is not given back a character at a time to the rest.
		local name = string.match(line, "^@?([%a_][%w_%-]*)%f[^%w_%-][^:#]*:%s*$") or string.match(line, "^@?([%a_][%w_%-]*)%f[^%w_%-][^:#]*:[^=]")
		if name ~= nil and name ~= "set" and name ~= "import" and name ~= "export" and name ~= "alias" and name ~= "mod" and not seen[name] then
			seen[name] = true
			table.insert(out, name)
		end
	end
	return out
end

function RunLayer.detect(cwd: string, io: Io): { Cmd }
	local out: { Cmd } = {}
	if io.exists(cwd .. "/mkdocs.yml") or io.exists(cwd .. "/zensical.toml") then
		local zensical = io.exists(cwd .. "/zensical.toml")
		for _, f in { "/docs/requirements.txt", "/requirements.txt", "/requirements-docs.txt", "/pyproject.toml" } do
			local t = io.read(cwd .. f)
			if t ~= nil and string.find(t, "zensical", 1, true) then zensical = true end
		end
		table.insert(out, { key = "docs", label = "docs", cmd = (if zensical then "zensical" else "mkdocs") .. " serve", yours = false })
	end
	local pkg = io.read(cwd .. "/package.json")
	if pkg ~= nil then
		local ok, raw = pcall(io.decode, pkg)
		if ok and type(raw) == "table" and type(raw.scripts) == "table" then
			-- Always the `run` subcommand: a script named `install` must
			-- not become `pnpm install`.
			local runner = if io.exists(cwd .. "/pnpm-lock.yaml") then "pnpm run"
				elseif io.exists(cwd .. "/bun.lock") or io.exists(cwd .. "/bun.lockb") then "bun run"
				elseif io.exists(cwd .. "/yarn.lock") then "yarn run" else "npm run"
			local names: { string } = {}
			for name, body in raw.scripts do
				-- A name the runner could read as an option is left out; so
				-- is a lifecycle hook (`predev` beside `dev`), not `preview`.
				if type(name) == "string" and type(body) == "string" and #name <= RunLayer.LABEL_MAX
					and string.match(name, "^[%w_][%w:_%.%-]*$") ~= nil then
					local base = string.match(name, "^pre(.+)$") or string.match(name, "^post(.+)$")
					if base == nil or raw.scripts[base] == nil then table.insert(names, name) end
				end
			end
			table.sort(names)
			for _, name in names do
				table.insert(out, { key = "npm:" .. name, label = name, cmd = runner .. " " .. name, yours = false })
			end
		end
	end
	local just = io.read(cwd .. "/justfile") or io.read(cwd .. "/Justfile") or io.read(cwd .. "/.justfile")
	if just ~= nil then
		for _, name in RunLayer.recipes(just) do
			table.insert(out, { key = "just:" .. name, label = name, cmd = "just " .. name, yours = false })
		end
	end
	return out
end

-- Yours first, then the folder's; one command per name, the first source
-- winning, the others kept in `also` for the page to name.
function RunLayer.merge(own: { any }?, found: { Cmd }): { Cmd }
	local out: { Cmd } = {}
	local at: { [string]: number } = {}
	local function put(c: Cmd)
		local i = at[c.label]
		if i == nil then
			table.insert(out, c)
			at[c.label] = #out
			return
		end
		local kept = table.clone(out[i])
		local also = table.clone(kept.also or {})
		table.insert(also, c.cmd)
		kept.also = also
		out[i] = kept
	end
	for _, c in if type(own) == "table" then own else {} do
		if type(c) == "table" and type(c.label) == "string" and type(c.cmd) == "string" then
			put({ key = "yours:" .. c.label, label = c.label, cmd = c.cmd, yours = true })
		end
	end
	for _, c in found do put(c) end
	return out
end

-- The row's commands: your pins in order, then your own commands; with no
-- pin, then the rest by RANK (servers, test, build), then as found.
function RunLayer.shown(cmds: { Cmd }, pins: { string }?): { Cmd }
	local by: { [string]: Cmd } = {}
	for _, c in cmds do by[c.key] = c end
	local out: { Cmd } = {}
	local taken: { [string]: boolean } = {}
	local function take(c: Cmd?)
		if c ~= nil and not taken[c.key] and #out < RunLayer.ROW then
			taken[c.key] = true
			table.insert(out, c)
		end
	end
	for _, k in pins or {} do take(by[k]) end
	-- A forgotten command can leave a pin behind. Only a pin that
	-- still names a command can replace the row's automatic picks.
	local pinned = #out > 0
	for _, c in cmds do if c.yours then take(c) end end
	if pinned then return out end
	local order: { [Cmd]: number } = {}
	for i, c in cmds do order[c] = i end
	local sorted = table.clone(cmds)
	table.sort(sorted, function(x: Cmd, y: Cmd): boolean
		local rx, ry = RANK[x.label] or 99, RANK[y.label] or 99
		if rx ~= ry then return rx < ry end
		return order[x] < order[y]
	end)
	for _, c in sorted do take(c) end
	return out
end

-- State ------------------------------------------------------------------------

local state = {
	runs = {} :: { Run },
	reports = {} :: { [string]: any }, -- the last successful read of each window
	own_text = "" :: string, -- your commands, as JSON, as read last
	own = {} :: { [string]: any },
	pins = nil :: { [string]: { string } }?,
	pins_text = "" :: string, -- your pins, as JSON, as read last
	detected = {} :: { [string]: Found },
	reading = false, -- `refresh` waits for its child process
	found = false, -- it changed a folder's commands since the last `look`
}

-- A folder's commands as read last (`cmds`; nil before the first answer),
-- when a read began last, how many reads in a row failed for this folder,
-- and whether a view asked for it since.
type Found = { cmds: { Cmd }?, at: number?, failed: number, asked: boolean }

-- The fixture replaces this.
RunLayer.fixture = nil :: ((cwd: string) -> { Cmd }?)?

-- Prints, for each folder argument, `f BYTES NAME` and the content of each
-- file that detection reads or looks for (a lock file's content stays out),
-- then `e` on success or `x` on a read error. No marker means the reader
-- stopped before it reached the end of this folder.
RunLayer.READER = [==[
LC_ALL=C; export LC_ALL
for d in "$@"; do
	for f in mkdocs.yml zensical.toml docs/requirements.txt requirements.txt requirements-docs.txt pyproject.toml \
		package.json pnpm-lock.yaml bun.lock bun.lockb yarn.lock justfile Justfile .justfile; do
		[ -f "$d/$f" ] || continue
		case $f in
			pnpm-lock.yaml|bun.lock|bun.lockb|yarn.lock) t= ;;
			*)
				t=$(head -c 262144 "$d/$f" 2>/dev/null && printf x) || { printf 'x\n'; continue 2; }
				t=${t%x} ;;
		esac
		printf 'f %s %s\n%s' "${#t}" "$f" "$t"
	done
	printf 'e\n'
done
]==]

-- Keep a failed folder's place so the next folder gets its own files.
type FolderRead = { [string]: string } | false
function RunLayer.files(out: string): { FolderRead }
	local folders: { FolderRead } = {}
	local files: { [string]: string } = {}
	local at = 1
	while true do
		local marker = string.sub(out, at, at + 1)
		if marker == "e\n" or marker == "x\n" then
			table.insert(folders, if marker == "e\n" then files else false)
			files, at = {}, at + 2
			continue
		end
		local _, stop, bytes, name = string.find(out, "^f (%d+) ([^\n]+)\n", at)
		if stop == nil then return folders end
		local last = stop + (tonumber(bytes) :: number)
		if last > #out then return folders end
		files[name :: string] = string.sub(out, stop + 1, last)
		at = last + 1
	end
end

-- Reads the files of the folders that a view asked for, each at most once in
-- DETECT_S. Never in a render: a file call on a network or ovnfs mount can
-- wait without limit, and the whole Tern window waits with it. One child
-- process reads them all under a limit. A folder that stops it keeps its last
-- commands, goes to the end of the next read and is tried less often.
function RunLayer.refresh(api: any, now: number)
	if state.reading then return end
	local due: { string } = {}
	for cwd, hit in state.detected do
		local wait = RunLayer.DETECT_S * 2 ^ math.min(hit.failed, 3)
		if hit.asked and (hit.at == nil or now - hit.at >= wait or now < hit.at) then table.insert(due, cwd) end
	end
	if #due == 0 then return end
	table.sort(due, function(x: string, y: string): boolean
		local fx, fy = state.detected[x].failed, state.detected[y].failed
		return if fx ~= fy then fx < fy else x < y
	end)
	local hits: { Found } = {}
	for i, cwd in due do
		hits[i] = state.detected[cwd]
		hits[i].at, hits[i].asked = now, false
	end
	local argv = { "/bin/sh", "-c", RunLayer.READER, "sh" }
	table.move(due, 1, #due, #argv + 1, argv)
	state.reading = true
	local started = pcall(require("./deadline").run, api, argv, { timeout_ms = RunLayer.READ_MS, cwd = "/" }, function(result: any)
		state.reading = false
		local read = RunLayer.files(if type(result.stdout) == "string" then result.stdout else "")
		for i, files in read do
			local cwd, hit = due[i], hits[i]
			if hit == nil then break end
			if not files then
				hit.failed += 1
				hit.asked = true
				continue
			end
			local cmds = RunLayer.detect(cwd, {
				read = function(path: string): string? return files[string.sub(path, #cwd + 2)] end,
				exists = function(path: string): boolean return files[string.sub(path, #cwd + 2)] ~= nil end,
				decode = function(text: string): any return api.json.decode(text) end,
			})
			hit.failed = 0
			if hit.cmds == nil or not require("./kv").equal(hit.cmds, cmds) then
				hit.cmds, state.found = cmds, true
			end
		end
		-- The folder it stopped at; those behind it are due again at once.
		for i = #read + 1, #due do
			if i == #read + 1 then hits[i].failed += 1 else hits[i].at = nil end
			hits[i].asked = true
		end
	end)
	if not started then
		-- No callback will re-arm these requests. Keep the original due
		-- times: the next regular read does not need another render.
		state.reading = false
		for _, hit in hits do hit.asked = true end
	end
end

-- Your pins (kv `run_pins_v1`) as read last. Only the windows write them:
-- a pin, unpin or move up goes to the home window (lib/runs.luau), and a
-- folder move rekeys them there (lib/move_keys.luau). The tick reads them
-- again by value. True when the pins changed.
local function read_pins(): boolean
	local ok, raw = pcall(function() return tern.kv.get(C.RUN_PINS_KEY) end)
	if not ok then return false end
	local all = if type(raw) == "table" then raw else {}
	local ok_e, text = pcall(function() return tern.json.encode(all) end)
	if not ok_e or type(text) ~= "string" or text == state.pins_text then return false end
	state.pins_text, state.pins = text, all
	return true
end

local function pins(cwd: string): { string }?
	if state.pins == nil then read_pins() end
	local list = if state.pins ~= nil then state.pins[cwd] else nil
	return if type(list) == "table" then list else nil
end

-- The roster's tick: the windows' runs, your commands and your pins. True
-- when any of them changed.
function RunLayer.look(): boolean
	local changed = false
	for _, name in C.WINDOW_NAMES do
		local ok, raw = pcall(tern.kv.get, C.runs_key(name))
		-- Only a successful read can retire a window's runs. Other windows
		-- can still report starts and exits while this one is unreadable.
		if not ok or (raw ~= nil and (type(raw) ~= "table" or type(raw.runs) ~= "table")) then continue end
		local old = state.reports[name]
		if raw ~= nil and old ~= nil and raw.rev == old.rev and raw.at == old.at then continue end
		if raw ~= nil or old ~= nil then
			state.reports[name], changed = raw, true
		end
	end
	if changed then
		local Kv = require("./kv")
		local runs: { Run } = {}
		for name, report in state.reports do
			for _, r in report.runs do
				if type(r) ~= "table" or type(r.cwd) ~= "string" or type(r.key) ~= "string" or type(r.id) ~= "string"
					or type(r.label) ~= "string" or type(r.cmd) ~= "string" or type(r.started) ~= "number"
					or (r.ended ~= nil and type(r.ended) ~= "number") or (r.url ~= nil and type(r.url) ~= "string")
					or (r.status ~= "running" and r.status ~= "starting" and r.status ~= "failed" and r.status ~= "done" and r.status ~= "stopped") then continue end
				local copy = Kv.shallow(r)
				copy.window = name
				table.insert(runs, copy)
			end
		end
		state.runs = runs
	end
	-- Your commands by value, not by their stamp: a `Kv.check` repair puts
	-- an older value back under the same stamp.
	-- One read for both the comparison and the cache.
	local ok_c, raw = pcall(function() return tern.kv.get(C.RUN_CMDS_KEY) end)
	if ok_c then
		local own = if type(raw) == "table" then raw else {}
		local ok_e, text = pcall(function() return tern.json.encode(own) end)
		if ok_e and type(text) == "string" and text ~= state.own_text then
			state.own_text, state.own, changed = text, own, true
		end
	end
	if read_pins() then changed = true end
	if state.found then state.found, changed = false, true end
	RunLayer.refresh(tern, os.time())
	return changed
end

-- Test seam: the runs and your commands as the windows would report them.
function RunLayer.set(runs: { Run }, own: { [string]: any }?, pin: { [string]: { string } }?)
	table.clear(state.reports)
	state.runs, state.own, state.pins = runs, own or {}, pin or {}
	state.own_text, state.pins_text = "", ""
	state.detected = {}
end

-- Your commands and the folder's as read last, and whether it was read yet.
-- Runs in renders: it only asks (`RunLayer.refresh`).
function RunLayer.commands(cwd: string): ({ Cmd }, boolean)
	local found: { Cmd }? = if RunLayer.fixture ~= nil then RunLayer.fixture(cwd) else nil
	if found == nil then
		local hit = state.detected[cwd]
		if hit == nil then
			hit = { failed = 0, asked = true }
			state.detected[cwd] = hit
		end
		hit.asked = true
		found = hit.cmds
	end
	return RunLayer.merge(state.own[cwd], found or {}), found ~= nil
end

-- Whether `cwd`'s first read is still to come, so its Run row can still show.
function RunLayer.unread(cwd: string): boolean
	local hit = state.detected[cwd]
	return hit ~= nil and hit.cmds == nil and hit.failed == 0
end

-- The run of `cwd`'s command `key` that `window` started (each window
-- serializes its own starts, so there is at most one).
local function run_of(cwd: string, key: string, window: string?): Run?
	for _, r in state.runs do
		if r.cwd == cwd and r.key == key and r.window == window then return r end
	end
	return nil
end

local function live(r: Run?): boolean
	return r ~= nil and (r.status == "running" or r.status == "starting")
end

-- Facts --------------------------------------------------------------------------

-- Ages as the roster writes them (Model.age): "now", "4m ago", "2w ago".
local function ago(s: number): string
	return Model.age(s, true)
end

function RunLayer.state_line(r: Run, now: number): (string?, string?, string?)
	if r.status == "running" then
		local head = if now - r.started < 60 then "running" else "running " .. Model.age(now - r.started)
		return head .. (if r.url ~= nil then " · " .. (string.gsub(r.url, "^https?://", "")) else ""), "live"
	elseif r.status == "starting" then
		return nil, "live", "play"
	elseif r.status == "failed" then
		return "failed" .. (if r.code ~= nil then " · exit " .. tostring(r.code) else "") .. " · " .. ago(now - (r.ended or now)), "bad"
	end
	return ago(now - (r.ended or now)), nil, if r.status == "stopped" then "stop" else "check"
end

local function a(kind: string, label: string, icon: string, key: string, title: string): C.LayerAction
	return { kind = kind, label = label, icon = icon, key = key, title = title }
end

local function run_actions(r: Run): { C.LayerAction }
	local out: { C.LayerAction } = {}
	if live(r) then
		if r.url ~= nil then table.insert(out, a("open", "Open", "globe", "open", "Open " .. r.url)) end
		table.insert(out, if r.parked == false then a("hide", "Hide", "eye-off", "log", "Put its terminal back in the deck")
			else a("log", "Log", "terminal", "log", "Show its terminal beside Simul"))
		table.insert(out, a("stop", "", "stop", "stop", "Stop it (⌃C)"))
	else
		table.insert(out, a("run", "", "refresh", "retry", "Run `" .. r.cmd .. "` again in a new terminal (this one closes if you never opened it from Simul)"))
		table.insert(out, if r.parked == false then a("hide", "Hide", "eye-off", "log", "Put its terminal back in the deck")
			else a("log", "Log", "terminal", "log", "Show its terminal and what it printed"))
		table.insert(out, a("close", "", "x", "close", "Close its terminal"))
	end
	return out
end

local function port(url: string?): string
	return if url ~= nil then string.match(url, "^https?://[^/]-(:%d+)") or "" else ""
end

-- One folder's fact; nil with no command and no run. `open`: its other
-- commands are open (`⋯ N more`). `window`: the roster's home window,
-- whose runs alone it shows (the window that runs them answers its outbox).
-- Its facts (user, 2026-11-27): `running`, a chip for each run that goes
-- (its row form: a line for each run that did not fail, with Open, Log and
-- Stop or ↻ and ✕); `failed`, a chip for each failed run (its row form:
-- their lines); `commands`, the row only (kind `buttons`): the command
-- buttons, `⋯ N more` and its list, and +. `commands`: whether the row
-- holds `commands`, so the buttons show (nil: they do).
function RunLayer.fact(cwd: string, now: number, open: boolean, window: string?, commands: boolean?): any?
	local LayerAct = require("./layer_act")
	local cmds = RunLayer.commands(cwd)
	local runs: { Run } = {}
	for _, r in state.runs do
		if r.cwd == cwd and r.window == window then table.insert(runs, r) end
	end
	if #cmds == 0 and #runs == 0 then return nil end
	table.sort(runs, function(x: Run, y: Run): boolean return x.started > y.started end)
	local bits: { C.LayerBit } = {}
	local going_bits: { C.LayerBit } = {}
	local failed_bits: { C.LayerBit } = {}
	local going, failed = 0, 0
	for _, r in runs do
		if live(r) then
			going += 1
			local bit = { text = "● " .. r.label .. port(r.url), tone = "live",
				act = LayerAct.id(RunLayer.ID, cwd, r.id, 0, if r.url ~= nil then "open" else "log") }
			table.insert(bits, bit)
			table.insert(going_bits, bit)
		elseif r.status == "failed" then
			failed += 1
			local bit = { text = r.label .. " ✗" .. (if r.code ~= nil then tostring(r.code) else ""), tone = "bad",
				act = LayerAct.id(RunLayer.ID, cwd, r.id, 0, "log") }
			table.insert(bits, bit)
			table.insert(failed_bits, bit)
		end
	end
	local p = pins(cwd)
	local shown = RunLayer.shown(cmds, p)
	local actions: { C.LayerAction } = {}
	local on_row: { [string]: boolean } = {}
	for _, c in shown do
		on_row[c.key] = true
		if not live(run_of(cwd, c.key, window)) then
			local act = a("run", c.label, "play", "run:" .. c.key, "Run `" .. c.cmd .. "`; its terminal waits in Tern's deck")
			table.insert(actions, act)
		end
	end
	local rest = #cmds - #shown
	if rest > 0 or (p ~= nil and #p > 0) then
		table.insert(actions, if open then a("more", "Less", "arrow-up", "more", "Hide the other commands")
			else a("more", if rest > 0 then "⋯ " .. tostring(rest) .. " more" else "⋯", "chev", "more", "Show every command, to run or pin"))
	end
	local name = string.match(cwd, "([^/]+)/*$") or cwd
	table.insert(actions, a("add", "", "plus", "add", "Add a command for " .. name))
	local going_lines: { C.LayerItem } = {}
	local failed_lines: { C.LayerItem } = {}
	for _, r in runs do
		local sub, tone, mark = RunLayer.state_line(r, now)
		table.insert(if r.status == "failed" and not live(r) then failed_lines else going_lines, {
			key = r.id, text = r.label, sub = if sub ~= nil then sub .. "  ·  " .. r.cmd else r.cmd, tone = tone, mark = mark,
			actions = run_actions(r),
			tap = a("log", "", "terminal", "tap", "Show its terminal"),
		})
	end
	local command_lines: { C.LayerItem } = {}
	if open then
		local pinned: { [string]: boolean } = {}
		for _, k in p or {} do pinned[k] = true end
		for _, c in cmds do
			if live(run_of(cwd, c.key, window)) then continue end
			local acts = { a("run", "Run", "play", "run", "Run `" .. c.cmd .. "` once, without a pin") }
			table.insert(acts, if pinned[c.key] then a("unpin", "Unpin", "x", "pin", "Take its button off the row")
				else a("pin", "Pin", "star", "pin", "Give it a button on the row"))
			table.insert(command_lines, { key = "more:" .. c.key, text = c.label,
				sub = c.cmd .. (if on_row[c.key] then "  ·  on the row" else "") .. (if c.yours then "  ·  yours" else ""), actions = acts })
		end
	end
	local titles: { string } = {}
	if going > 0 then table.insert(titles, tostring(going) .. " running") end
	if failed > 0 then table.insert(titles, tostring(failed) .. " failed") end
	table.insert(titles, tostring(#cmds) .. (if #cmds == 1 then " command" else " commands"))
	return {
		bits = bits,
		title = table.concat(titles, " · "),
		weight = if failed > 0 then 3 elseif going > 0 then 1 else 0,
		-- A run keeps its line, with ↻ and ✕, until you close it.
		quiet = #runs == 0,
		vals = { running = going, failed = failed },
		parts = {},
		many = { running = going_bits, failed = failed_bits },
		lines = { running = going_lines, failed = failed_lines, commands = command_lines },
		actions = if commands ~= false then actions else nil,
	}
end

-- The Run entries of a project card's menu and of an agent's (lib/menus.luau;
-- user, 2026-12-04: "make a projects run commands accessible via the header
-- hold menu (under a Run submenu?)", then on agent cards too). Each command
-- that does not run, the row's first, runs once; then each run that goes,
-- newest first, opens its page or stops; then Add. `narrow` (a small pane,
-- the phone's): Tern cannot scroll to the rows past the screen's foot, so the
-- submenu holds the row's commands alone (⋯ more on the Run row lists the
-- rest), no Add (Tern's prompt opens in the Mac's window, out of sight of the
-- phone) and at most MENU_ROWS rows: past that, the newest runs that fit,
-- then a row that opens `project`'s page, whose Commands card lists every run.
-- A single entry stands in the menu itself (lib/menus.luau add_run), so it
-- names its verb ("Run docs"). `window`: the roster's home window, whose runs
-- alone it names. Nil when the folder has no command and no run. A label is
-- clipped: a script's name comes from the folder.
function RunLayer.menu(cwd: string, now: number, window: string?, narrow: boolean, project: string): { any }?
	local LayerAct = require("./layer_act")
	local function clip(s: string): string
		return if #s > RunLayer.LABEL_MAX then string.sub(s, 1, RunLayer.LABEL_MAX - 1) .. "…" else s
	end
	local cmds = RunLayer.commands(cwd)
	local going: { Run } = {}
	for _, r in state.runs do
		if r.cwd == cwd and r.window == window and live(r) then table.insert(going, r) end
	end
	if #cmds == 0 and #going == 0 then return nil end
	local order = table.clone(RunLayer.shown(cmds, pins(cwd)))
	if not narrow then
		for _, c in cmds do
			if table.find(order, c) == nil then table.insert(order, c) end
		end
	end
	local out: { any } = {}
	for _, c in order do
		if not live(run_of(cwd, c.key, window)) then
			table.insert(out, { id = LayerAct.menu_id(RunLayer.ID, cwd, c.key, "run"), label = clip(c.label), icon = "play", detail = c.cmd })
		end
	end
	table.sort(going, function(x: Run, y: Run): boolean return x.started > y.started end)
	local alone = narrow and #going == 0 and #out == 1
	if alone then out[1].label = "Run " .. out[1].label end
	if #going > 0 and #out > 0 then table.insert(out, "-") end
	local whole = #out
	for _, r in going do whole += if r.url ~= nil then 2 else 1 end
	local cut = narrow and whole > RunLayer.MENU_ROWS
	for _, r in going do
		-- A run's Open never shows without its Stop; the page row takes one.
		if cut and #out + (if r.url ~= nil then 2 else 1) >= RunLayer.MENU_ROWS then break end
		if r.url ~= nil then
			table.insert(out, { id = LayerAct.menu_id(RunLayer.ID, cwd, r.id, "open"), label = "Open " .. clip(r.label), icon = "globe", detail = r.url })
		end
		table.insert(out, { id = LayerAct.menu_id(RunLayer.ID, cwd, r.id, "stop"), label = "Stop " .. clip(r.label), icon = "stop", detail = r.cmd })
	end
	if cut then
		table.insert(out, { id = "page-runs=" .. project, label = "All runs…", icon = "chev" })
	end
	if not narrow then
		table.insert(out, "-")
		table.insert(out, { id = LayerAct.menu_id(RunLayer.ID, cwd, nil, "add"), label = "Add command…", icon = "plus" })
	end
	return out
end

-- RunLayer.menu for a view: this roster's runs, the phone's entries in a
-- small pane (C.narrow, as Menus.place reads it).
function RunLayer.menu_in(ctx: C.ViewCtx, cwd: string, project: string): { any }?
	return RunLayer.menu(cwd, ctx.now, if ctx.list ~= nil then ctx.list.window else nil, C.narrow(ctx.ui.settings_cols, ctx.ui.settings_rows), project)
end

-- An agent's Run entries: its project's folder, the main checkout for one
-- in a linked worktree, as the project card's. Nil for an agent with no
-- project or a folder that is not a full path.
function RunLayer.agent_menu(ctx: C.ViewCtx, agent: C.Agent): { any }?
	local folder = agent.home or agent.cwd
	if agent.project == "" or string.sub(folder, 1, 1) ~= "/" then return nil end
	return RunLayer.menu_in(ctx, folder, agent.project)
end

-- Its facts and their place by default: every run's chip and line, and
-- the command buttons, in the row (as before they were facts).
local VIEW = { shape = "list", bar = "running", facts = { "running", "failed" }, row = { "running", "failed", "commands" } }

-- The source (lib/layer_sources.luau): on by default; every carded folder
-- with a command or a run, and every folder with a run.
function RunLayer.answer(ctx: any): any
	local now = ctx.now or os.time()
	local open: { [string]: boolean } = if ctx.ui ~= nil and type(ctx.ui.run_open) == "table" then ctx.ui.run_open else {}
	local dirs: { [string]: any } = {}
	local folders: { string } = table.clone(ctx.folders or {})
	local window = ctx.window
	local any_live = false
	for _, r in state.runs do
		if r.window == window then
			table.insert(folders, r.cwd)
			if live(r) then any_live = true end
		end
	end
	-- The command buttons show while the row holds the commands (or the
	-- layer's own facts, a choice saved before it named them).
	local slots = LayerViews.slots(ctx.ui or {}, { id = RunLayer.ID, own_rows = false, view = VIEW })
	local commands = table.find(slots.row, "commands") ~= nil or table.find(slots.row, LayerViews.OWN) ~= nil
	for _, cwd in folders do
		if dirs[cwd] == nil then dirs[cwd] = RunLayer.fact(cwd, now, open[cwd] == true, window, commands) end
	end
	-- No command and no run anywhere: no column, as for a provider with no
	-- answer yet.
	if next(dirs) == nil then return nil end
	return {
		cols = { { id = "running", label = "Running" }, { id = "failed", label = "Failed" } },
		fact_cols = {
			{ id = "running", label = "Runs", lines = true },
			{ id = "failed", label = "Failed runs", lines = true },
			{ id = "commands", label = "Commands", kind = "buttons", lines = true },
		},
		view = VIEW,
		dirs = dirs,
		actions = if any_live then { a("stop-all", "Stop all", "stop", "stop-all", "Stop every run Simul started") } else nil,
	}
end

-- Acts ----------------------------------------------------------------------------

-- What a roster hands in: `send(payload)` puts a `run` record in its outbox
-- for its home window, `window` (Contracts.window_name), whose runs alone
-- it shows and acts on; `open(url)` opens an address where the tap was; `ui` holds `run_open`.
export type Hooks = { send: (payload: { [string]: any }) -> (), open: (url: string) -> (), ui: any, window: string? }

-- A pin, unpin or move up: the window writes it (lib/runs.luau), in the
-- same place as a folder move's rekey, so a pin never builds on a value
-- that another process's write lost. Move up names the pin above (`before`)
-- as this roster shows it, so a second delivery changes nothing.
local function pin_op(op: string, cwd: string, key: string, on: boolean?, hooks: Hooks)
	if require("./folder_move").fenced(cwd) then return end
	local before: string? = nil
	if op == "up" then
		local list = pins(cwd) or {}
		local i = table.find(list, key)
		if i == nil or i == 1 then return end
		before = list[i - 1]
	end
	hooks.send({ op = op, cwd = cwd, key = key, on = on, before = before })
end

local function command(cwd: string, key: string): Cmd?
	local cmds = RunLayer.commands(cwd)
	for _, c in cmds do
		if c.key == key then return c end
	end
	return nil
end

-- A Run action names either a command (the row, menu or expanded list)
-- or one run by id. A stale Stop or Close must never hit its replacement.
function RunLayer.act(a: C.LayerAction, cwd: string?, item: string?, hooks: Hooks)
	local kind = a.kind
	if kind == "stop-all" then
		hooks.send({ op = "stop-all" })
		return
	end
	if cwd == nil then return end
	if kind == "more" then
		local open = hooks.ui.run_open or {}
		open[cwd] = if open[cwd] then nil else true
		hooks.ui.run_open = open
		return
	elseif kind == "add" then
		hooks.send({ op = "add", cwd = cwd })
		return
	end
	local key = if a.key ~= nil and string.sub(a.key, 1, 4) == "run:" then string.sub(a.key, 5)
		elseif item ~= nil and string.sub(item, 1, 5) == "more:" then string.sub(item, 6) else item
	if key == nil then return end
	if kind == "pin" or kind == "unpin" then
		pin_op("pin", cwd, key, kind == "pin", hooks)
		return
	end
	local r: Run? = nil
	if kind ~= "run" or a.key == "retry" then
		for _, run in state.runs do
			if run.id == key and run.cwd == cwd and run.window == hooks.window then r = run; break end
		end
		if r == nil then return end
	end
	if kind == "run" then
		local c = r or command(cwd, key)
		if c ~= nil then hooks.send({ op = "run", cwd = cwd, key = c.key, label = c.label, cmd = c.cmd }) end
	elseif r ~= nil and kind == "open" then
		if live(r) and r.url ~= nil then hooks.open(r.url) end
	elseif r ~= nil and (kind == "stop" or kind == "log" or kind == "hide" or kind == "close") then
		if kind ~= "stop" or live(r) then hooks.send({ op = kind, run = r.id }) end
	end
end

-- A Commands card's act value: `op|key|cwd`, the key escaped (a label
-- may hold `|`), the folder last.
local function escape(s: string): string
	return (string.gsub(s, "[%%|]", function(ch: string): string return string.format("%%%02X", string.byte(ch)) end))
end
local function unescape(s: string): string
	return (string.gsub(s, "%%(%x%x)", function(hex: string): string return string.char(tonumber(hex, 16) :: number) end))
end

-- The project page's Commands card (lib/v_page.luau hands in its own
-- `block`, `setting` and `button`, the page's `folders`, the roster's home
-- `window` and `now`): each run that goes, newest first, with Open and Stop;
-- then the row's commands, in the row's order, then the rest; each line names
-- its command, its source, the other sources of the same name and `on the
-- row`; Pin or Unpin, ↑ for a pin, Forget for yours, and Add. The runs are
-- those of every folder of the project: an agent's menu, whose "All runs…"
-- opens this page, names its own folder's, which need not be the card's.
function RunLayer.page_card(cwd: string, h: any): any
	local U = require("./ui")
	local LayerAct = require("./layer_act")
	local canon = require("./probe").canon
	local cmds, known = RunLayer.commands(cwd)
	local mine = pins(cwd) or {}
	local shown = RunLayer.shown(cmds, mine)
	local order: { Cmd } = table.clone(shown)
	for _, c in cmds do
		if table.find(order, c) == nil then table.insert(order, c) end
	end
	local rows: { any } = {}
	local here: { [string]: boolean } = { [canon(cwd)] = true }
	for _, folder in h.folders do here[canon(folder)] = true end
	local going: { Run } = {}
	for _, r in state.runs do
		if r.window == h.window and live(r) and here[canon(r.cwd)] then table.insert(going, r) end
	end
	table.sort(going, function(x: Run, y: Run): boolean return x.started > y.started end)
	for _, r in going do
		local said = RunLayer.state_line(r, h.now)
		local hint = if said ~= nil then said .. "  ·  " .. r.cmd else r.cmd
		if canon(r.cwd) ~= canon(cwd) then hint ..= "  ·  in " .. r.cwd end
		local right: { any } = {}
		-- The menu's own acts, so a tap here and a pick there do the same.
		if r.url ~= nil then table.insert(right, h.button("open", "Open", LayerAct.menu_id(RunLayer.ID, r.cwd, r.id, "open"), nil, "globe")) end
		table.insert(right, h.button("stop", "Stop", LayerAct.menu_id(RunLayer.ID, r.cwd, r.id, "stop"), nil, "stop"))
		-- Keyed by the run: a press on Stop never lands on the run that takes
		-- the row of one that just ended.
		table.insert(rows, h.setting("run-" .. string.gsub(r.id, "%W", "_"), r.label, hint, right))
	end
	table.insert(rows, U.text("ar-pg-m", if #mine > 0 then "The Run row shows your pins, in this order."
		else "With no pin, the Run row shows servers first, then test, then build.", "intro"))
	for i, c in order do
		local arg = "|" .. escape(c.key) .. "|" .. cwd
		local hint = c.cmd .. " · " .. RunLayer.source(c.key)
		if c.also ~= nil then hint ..= " · also " .. table.concat(c.also, ", ") end
		if i <= #shown then hint ..= " · on the row" end
		local right: { any } = {}
		local at = table.find(mine, c.key)
		if at ~= nil and at > 1 then table.insert(right, h.button("up", "", "run-page=up" .. arg, "is-icon", "arrow-up")) end
		table.insert(right, if at ~= nil then h.button("pin", "Unpin", "run-page=unpin" .. arg, nil, "x")
			else h.button("pin", "Pin", "run-page=pin" .. arg, nil, "star"))
		if c.yours then table.insert(right, h.button("forget", "Forget", "run-page=forget" .. arg, nil, "x")) end
		table.insert(rows, h.setting("c" .. tostring(i), c.label, hint, right))
	end
	if not known then
		table.insert(rows, U.text("ar-pg-m", "Simul has not read this folder's files yet.", "none"))
	elseif #cmds == 0 then
		table.insert(rows, U.text("ar-pg-m", "No command yet. Add one, or add a package.json, justfile or mkdocs.yml.", "none"))
	end
	return h.block("run", "Commands", rows, { h.button("add", "Add", "run-page=add||" .. cwd, nil, "plus") })
end

-- A tap on the Commands card: `op|key|cwd` (the folder last: it may hold `|`).
function RunLayer.page_act(value: string, hooks: Hooks)
	local op, raw_key, cwd = string.match(value, "^(%a+)|([^|]*)|(/.*)$")
	if op == nil or raw_key == nil or cwd == nil then return end
	local key = unescape(raw_key)
	if op == "pin" or op == "unpin" then
		pin_op("pin", cwd, key, op == "pin", hooks)
	elseif op == "up" then
		pin_op("up", cwd, key, nil, hooks)
	elseif op == "add" then
		hooks.send({ op = "add", cwd = cwd })
	elseif op == "forget" then
		local c = command(cwd, key)
		if c ~= nil and c.yours then hooks.send({ op = "forget", cwd = cwd, label = c.label }) end
	end
end

return RunLayer
