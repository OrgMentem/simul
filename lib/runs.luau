--!strict
-- Runs: the commands Simul started for you (0.244.0; user, 2026-11-19: "i
-- want to be able to run zensical docs on simul, from simul, so i can view in
-- browser. i also don't want to lose track of processes it runs though";
-- design B of prototype/run-commands, 2026-11-25). Window half.
--
-- A run is a shell pane in Tern's deck: Simul opens a tab in the project's
-- folder without moving your view, types the command with `Code.paste`, and
-- parks the pane. Its program keeps running in no tab; Simul is its handle,
-- and Tern's deck shows its card. Each tick reads the pane (`running`, `last`, gone) and,
-- while it runs with no address known, its last 80 lines for a local URL.
--
-- The roster asks through its outbox (act `run`, lib/actions.luau): run,
-- stop (⌃C), log (unpark beside Simul), hide (park), open (its URL beside
-- Simul), close (the pane), stop-all, add (Tern's prompt), forget, pin
-- (or unpin) and up. This window publishes its runs in kv
-- `runs_v1:<window>` (Contracts.runs_key; one writer) for the rosters
-- (lib/run_layer.luau), and offers `simul/runs` to the widget bar: the
-- count, and a hover card row for each run.
--
-- Your own commands live in kv `run_cmds_v1` (by folder: { label, cmd });
-- every window may write it (add, forget), so through `Kv.shared`. Your
-- pins live in kv `run_pins_v1` (by folder: command keys, in your order);
-- only windows write them too, as a folder move rekeys them
-- (lib/move_keys.luau).
local C = require("./contracts")
local Code = require("./code")
local Daemon = require("./daemon_panes")
local Kv = require("./kv")
local Model = require("./model")
local Move = require("./folder_move")
local Keys = require("./move_keys")
local require = require("./once")(function(path: string): any return (require(path)) end)

local Runs = {}

Runs.WIDGET = "runs"
Runs.SCAN_MS = 1000 -- how often a running run's output is read for its URL
Runs.SCAN_LINES = 80
Runs.DONE_S = 2 -- a run that never showed `running` counts as ended after this
Runs.CURL_MS = 3000 -- the longest one curl check of a run's address may take
-- A server that answers its address only with an error status (an API with
-- no page at `/`) gets its address after this many seconds of answers.
Runs.ERROR_GRACE_S = 30
-- How long a kept run waits for its pane while the window has not joined its
-- daemon (`lists_panes`) after a load: Tern waits up to 180 s for a silent session daemon (tern
-- session/attach.rs AWAIT). Once it lists panes, the others follow within
-- GRACE_S and a second poll.
Runs.ATTACH_S = 200
Runs.GRACE_S = 10

export type Run = C.Run

local state = {
	runs = {} :: { Run },
	rev = 0,
	dirty = false,
	loaded = false,
	loaded_at = 0,
	-- When the window first listed a pane, and the polls that did since.
	listed_at = nil :: number?,
	listed = 0,
	-- When the window last showed none of its daemon's panes (`out_of_reach`).
	away_at = 0,
	-- The runs whose pane this window has listed.
	here = {} :: { [string]: boolean },
	name = "main",
	scanned = {} :: { [string]: number },
	-- Per run id, kept out of kv: the address its output named (`found`), a
	-- curl check under way (`probing`), when its address first answered with
	-- an error status (`erring`). Per folder and command key: a check before
	-- a start (`checking`).
	found = {} :: { [string]: string },
	probing = {} :: { [string]: boolean },
	erring = {} :: { [string]: number },
	checking = {} :: { [string]: boolean },
	api = nil :: any,
}

local function now_s(): number
	return os.time()
end

local function find(cwd: string, key: string): (Run?, number?)
	for i, r in state.runs do
		if r.cwd == cwd and r.key == key then return r, i end
	end
	return nil, nil
end

local function by_id(id: string?): (Run?, number?)
	for i, r in state.runs do
		if r.id == id then return r, i end
	end
	return nil, nil
end

-- The pane's last finished command, as one string: a new one ends a run.
local function last_key(info: any): string
	local l = if info ~= nil then info.last else nil
	if l == nil then return "" end
	return tostring(l.line) .. "\0" .. tostring(l.status) .. "\0" .. tostring(l.took_ms)
end

local function pane_info(cx: any, pane: number): any?
	local ok, info = pcall(function() return cx.session:pane(pane) end)
	return if ok then info else nil
end

-- False before the window has joined its daemon: a pane it cannot see then
-- is not a closed one. Until then Tern already lists the temporary tab it
-- opened at launch, so one pane proves nothing. A window that really holds one
-- pane waits Runs.ATTACH_S.
local function lists_panes(cx: any): boolean
	local ok, panes = pcall(function() return cx.session:panes() end)
	return ok and type(panes) == "table" and #panes > 1
end

-- Whether the run's pane lives in the session daemon but out of this window's
-- reach: the daemon does not answer (the window shows none of its panes), or
-- it is back since less than GRACE_S and Tern still lists its panes. The run
-- goes on, so it is neither dropped nor started again. In a window that shows
-- the daemon's other panes this one closed or moved to another window. A
-- failed read of the daemon's list holds the run.
local function out_of_reach(cx: any, r: Run): boolean
	if pane_info(cx, r.pane) ~= nil then return false end
	local ok, raw = pcall(tern.kv.get, Daemon.KEY)
	if not ok then return true end
	if not Daemon.holds(raw, r.pane) then return false end
	local t = now_s()
	local listed, panes = pcall(function() return cx.session:panes() end)
	for _, info in (if listed and type(panes) == "table" then panes else {}) :: { any } do
		if type(info) == "table" and Daemon.holds(raw, info.pane) then
			return t - math.max(state.away_at, state.loaded_at) < Runs.GRACE_S
		end
	end
	state.away_at = t
	return true
end
local OUT_OF_REACH = "Its terminal is not in this window now. Try again in a moment."

local function live(r: Run): boolean
	return r.status == "running" or r.status == "starting"
end

-- Types the command into the run's shell, from the folder (`Code.paste`).
local function type_into(cx: any, r: Run): (boolean, string?)
	local info = pane_info(cx, r.pane)
	local kind = Code.shell(if info ~= nil then info.program else nil)
	if kind == nil then
		return false, "a run needs zsh, bash or fish (this shell: " .. tostring(if info ~= nil then info.program else "unknown") .. ")"
	end
	r.prev = last_key(info)
	local ok, err = pcall(function() cx:run(r.pane, Code.paste(kind, r.cwd, r.cmd)) end)
	if not ok then return false, tostring(err) end
	r.status, r.started, r.code, r.ended, r.url, r.seen, r.stopping = "starting", now_s(), nil, nil, nil, false, nil
	return true, nil
end

local function show(cx: any, r: Run)
	local info = pane_info(cx, r.pane)
	if info == nil then return end
	-- A terminal you have seen may hold your own work from now on: a rerun
	-- never closes it (`start`).
	r.shown = true
	pcall(function()
		if info.parked then cx.layout:unpark(r.pane) else cx.layout:focus(r.pane) end
	end)
end

-- Whether the pane's running command is this run's: the group Simul typed
-- (`Code.paste`: the shell's own `cd` into the folder, then the command on
-- its own line), not a command you typed there, which never starts that
-- way. A starting run has only Simul's line: its shell is new.
local function ours(info: any, r: Run): boolean
	local line = if info ~= nil and info.running ~= nil then info.running.line else nil
	if type(line) ~= "string" or string.sub(line, 1, 10) ~= "builtin cd" then return false end
	local quoted = "'" .. string.gsub(r.cwd, "'", "'\\''") .. "'"
	if string.find(line, quoted, 1, true) == nil then return false end
	-- The command is a whole line of the group: what follows it is the
	-- line's end (`\n`, or Tern's `$` before it) or the group's `}`.
	local at = 1
	while true do
		local s, e = string.find(line, r.cmd, at, true)
		if s == nil then return false end
		local after = string.sub(line, e + 1, e + 1)
		if after == "" or after == "\n" or after == "$" or after == "}" or after == "\r" then return true end
		at = s + 1
	end
end

local function stop(cx: any, r: Run)
	if not live(r) then return end
	-- ⌃C goes only to this run's own command.
	if r.status == "running" and not ours(pane_info(cx, r.pane), r) then return end
	r.stopping = true
	pcall(function() cx:run(r.pane, "\3") end)
end

-- curl on this machine: `url` with its redirects followed (at most 5, on
-- http and https only), its body dropped; prints the last status and the
-- last address, as `200 http://localhost:8000/simul/`.
local function curl_argv(url: string): { string }
	return {
		"/usr/bin/curl", "-sS", "-o", "/dev/null", "-L", "--max-redirs", "5", "--proto", "=http,https",
		"--max-time", tostring(Runs.CURL_MS / 1000 - 0.5), "-w", "%{http_code} %{url_effective}", url,
	}
end

-- What a curl check (`curl_argv`) of `found` says (`result`; nil when curl
-- did not start): "ready" and the address the redirects lead to (`found`
-- itself when they leave this machine), "error" when the server answers
-- with status 400 or more, or "none" when nothing answered.
function Runs.answer(found: string, result: any?): (string, string?)
	if result == nil or result.status ~= 0 or type(result.stdout) ~= "string" then return "none", nil end
	local code = tonumber(string.match(result.stdout, "^(%d+)")) or 0
	if code == 0 then return "none", nil end
	if code >= 400 then return "error", nil end
	return "ready", Runs.url_in({ result.stdout }) or found
end

-- Whether a curl check's `result` shows a server at the address: anything
-- but no curl, an unknown host (exit 6) or a refused connection (exit 7).
-- A slow or failed redirect still means the port is taken.
function Runs.taken(result: any?): boolean
	return result ~= nil and result.status ~= 6 and result.status ~= 7
end

-- Opens a run's address in a new tab.
local function open(cx: any, url: string)
	local ok, err = pcall(require("./own_tab").url, cx, url)
	if ok then return end
	pcall(tern.log.warn, "simul runs: cannot open " .. url, tostring(err))
	pcall(function() cx:toast("error", "Simul cannot open " .. url, tostring(err)) end)
end

-- Whether `addr`, a `host` or `host:port`, names this machine or a private
-- network: a name without a dot (localhost, this machine's own name), a
-- `.localhost` or `.local` name, a loopback, unspecified, private,
-- carrier-grade NAT or link-local IPv4 address, or a bracketed loopback,
-- unspecified, unique local or link-local IPv6 address. Anything else is no:
-- a user part, another spelling of a number (octal, hex, one integer).
local function private_addr(addr: string): boolean
	local v6 = string.match(addr, "^%[([%x:]+)%]$") or string.match(addr, "^%[([%x:]+)%]:%d+$")
	if v6 ~= nil then
		local first = string.lower(string.match(v6, "^(%x*)") :: string)
		return v6 == "::1" or v6 == "::" or string.find(v6, "^0+:0+:0+:0+:0+:0+:0+:0*1$") ~= nil or (#first == 4 and (string.find(first, "^f[cd]") ~= nil or string.find(first, "^fe[89ab]") ~= nil))
	end
	local host = string.match(addr, "^([%w%.%-_]+)$") or string.match(addr, "^([%w%.%-_]+):%d+$")
	if host == nil then return false end
	host = string.lower(host)
	if string.find(host, "^%a[%w%-_]*$") ~= nil or string.find(host, "%.localhost$") ~= nil or string.find(host, "%.local$") ~= nil then return true end
	local parts = { string.match(host, "^(%d+)%.(%d+)%.(%d+)%.(%d+)$") }
	if #parts ~= 4 then return false end
	for _, part in parts do
		-- A leading 0 makes curl read the part as octal.
		if tonumber(part) :: number > 255 or string.find(part, "^0%d") ~= nil then return false end
	end
	local a, b = tonumber(parts[1]) :: number, tonumber(parts[2]) :: number
	return host == "0.0.0.0" or a == 127 or a == 10 or (a == 172 and b >= 16 and b <= 31) or (a == 192 and b == 168)
		or (a == 100 and b >= 64 and b <= 127) or (a == 169 and b == 254)
end

-- The address Simul checks before it starts a site server (`zensical serve`,
-- `mkdocs serve`): its `-a` or `--dev-addr`, else `dev_addr` in the site's
-- configuration (`config`), else localhost:8000. nil for any other command,
-- and for a configured address off this machine and private networks
-- (`private_addr`): a repository's file does not choose what Simul requests.
function Runs.serve_addr(cmd: string, config: string?): string?
	local s = " " .. cmd .. " "
	if string.find(s, "%szensical%s+serve%s") == nil and string.find(s, "%smkdocs%s+serve%s") == nil then return nil end
	local addr = string.match(s, "%s%-a%s+['\"]?([^%s'\"]+)") or string.match(s, "%s%-%-dev%-addr[=%s]+['\"]?([^%s'\"]+)")
	if addr == nil and config ~= nil then
		addr = string.match("\n" .. config, "\n%s*dev_addr%s*[:=]%s*['\"]?([^'\"%s#]+)")
		if addr ~= nil and not private_addr(addr) then return nil end
	end
	local host: string = if addr ~= nil then addr else "localhost:8000"
	return "http://" .. host .. "/"
end

-- The site configuration in `cwd`, for `Runs.serve_addr`.
local function site_config(cwd: string): string?
	for _, name in { "/zensical.toml", "/mkdocs.yml" } do
		local ok, text = pcall(tern.fs.read, cwd .. name, 64 * 1024)
		if ok and type(text) == "string" then return text end
	end
	return nil
end

-- A run of `cwd`'s command `key`: one at a time. A second run of a running
-- command shows it. A run that ended runs again in a new shell: Simul never
-- types into a shell you may have used. Once the new one runs, the old one
-- closes if nobody ever looked at it (never shown, still parked, idle).
local function launch(cx: any, p: any): (boolean, string?)
	local cwd, key, label, cmd = p.cwd, p.key, p.label, p.cmd
	local old = find(cwd, key)
	local found, is_dir = pcall(tern.fs.exists, cwd .. "/.")
	if not found or is_dir ~= true then
		return false, "no such folder: " .. cwd
	end
	local away = require("./jump").away(cx)
	if away ~= nil then return false, away end
	local ok, pane = pcall(function() return cx.layout:new_tab({ cwd = cwd }, { focus = false }) end)
	if not ok or type(pane) ~= "number" then
		return false, "Tern did not open a shell: " .. tostring(pane)
	end
	local run: Run = {
		id = tostring(pane) .. "-" .. key, cwd = cwd, key = key, label = label, cmd = cmd,
		pane = pane, started = now_s(), status = "starting", parked = true, seen = false,
	}
	local typed, err = type_into(cx, run)
	pcall(function() cx.layout:park(pane) end)
	if old ~= nil then
		local _, i = find(cwd, key)
		if i ~= nil then table.remove(state.runs, i) end
		local info = pane_info(cx, old.pane)
		if typed and old.shown ~= true and info ~= nil and info.parked == true and info.running == nil then
			pcall(function() cx.layout:close(old.pane) end)
		end
	end
	table.insert(state.runs, run)
	state.here[run.id] = true
	state.dirty = true
	if not typed then
		run.status, run.ended, run.code = "failed", now_s(), nil
		return false, err
	end
	return true, nil
end

-- A site server (`Runs.serve_addr`) empties its site folder before it takes
-- its port, so a second one breaks the first: it stops at the port in use
-- and the first serves an empty folder, every page a 404 (user, 2026-12-04:
-- "its the "run docs" feature in simul itself that seems to break the docs
-- server"). So when the address already answers, Simul opens it and starts
-- nothing.
local function start(cx: any, p: any): (boolean, string?)
	local cwd, key, label, cmd = p.cwd, p.key, p.label, p.cmd
	if type(cwd) ~= "string" or type(key) ~= "string" or type(label) ~= "string" or type(cmd) ~= "string" then
		return false, "needs a folder and a command"
	end
	if not Code.folder(cwd) or not Code.command(cmd) then
		return false, "not a folder or a command Simul can type"
	end
	local old = find(cwd, key)
	if old ~= nil and live(old) and out_of_reach(cx, old) then return false, OUT_OF_REACH end
	-- A run whose pane is gone, and which the next polls drop, starts again.
	if old ~= nil and live(old) and (pane_info(cx, old.pane) ~= nil or not lists_panes(cx)) then
		show(cx, old)
		return true, nil
	end
	local addr = Runs.serve_addr(cmd, site_config(cwd))
	if addr == nil then return launch(cx, p) end
	local k = cwd .. "\0" .. key
	if state.checking[k] then return true, nil end
	state.checking[k] = true
	local started = pcall(tern.process.run, curl_argv(addr), { timeout_ms = Runs.CURL_MS }, function(result: any, later: any)
		state.checking[k] = nil
		if Move.fenced(cwd) then return end
		local c = later or cx
		if Runs.taken(result) then
			local kind, url = Runs.answer(addr, result)
			pcall(function()
				c:toast("info", "A server already answers at " .. addr, "Simul opened it and did not start " .. label .. ": a second server would empty the site.")
			end)
			open(c, if kind == "ready" and url ~= nil then url else addr)
			return
		end
		local now = find(cwd, key)
		local ok, err = false, OUT_OF_REACH :: string?
		if now == nil or not live(now) or not out_of_reach(c, now) then ok, err = launch(c, p) end
		if not ok then pcall(function() c:toast("error", "Simul could not run " .. label, tostring(err)) end) end
	end)
	if started then return true, nil end
	state.checking[k] = nil
	return launch(cx, p)
end

-- Changes your own commands of `cwd` (kv `run_cmds_v1`, by folder). Nothing
-- is written while a folder move rekeys them, as for a pin (`pin`).
local function change_own(cwd: string, put: ({ any }) -> { any }): (boolean, string?)
	if Move.rekey_pending() then return false, "A folder move is updating your commands. Try again when it ends." end
	return Kv.change(tern, C.RUN_CMDS_KEY, function(raw: any): any
		local all = if type(raw) == "table" then raw else {}
		local kept = put(if type(all[cwd]) == "table" then all[cwd] else {})
		all[cwd] = if #kept > 0 then kept else nil
		return all
	end)
end

-- `name: command`, or a bare command named by its first two words.
function Runs.parse(text: string): (string?, string?)
	local label, cmd = string.match(text, "^%s*([%w%._:%-]+)%s*:%s+(.-)%s*$")
	if label == nil or string.find(label :: string, ":$") then
		cmd = string.match(text, "^%s*(.-)%s*$")
		if cmd == nil or cmd == "" then return nil, nil end
		label = string.match(cmd, "^(%S+%s*%S*)") or cmd
	end
	if cmd == "" or not Code.command(cmd :: string) then return nil, nil end
	return string.sub(label :: string, 1, 40), cmd
end

local function add(cx: any, p: any): (boolean, string?)
	local cwd = p.cwd
	if type(cwd) ~= "string" or not Code.folder(cwd) then return false, "needs a folder" end
	local name = string.match(cwd, "([^/]+)/*$") or cwd
	local ok, wait = pcall(function()
		return cx:prompt({ placeholder = "A command for " .. name .. ", e.g. docs: zensical serve", icon = "plus", action = "add" })
	end)
	if not ok or wait == nil then return false, "Tern's prompt did not open" end
	require("./step").next(wait, function(text: string?, _err: string?, later: any)
		if type(text) ~= "string" or string.find(text, "%S") == nil then return end
		if Move.fenced(cwd) then return end
		local label, cmd = Runs.parse(text)
		if label == nil then
			if later ~= nil then pcall(function() later:toast("error", "Simul cannot run that command", "One line, with no tab or escape") end) end
			return
		end
		local stored, why = change_own(cwd, function(list: { any }): { any }
			local kept = {}
			for _, c in list do
				if type(c) == "table" and c.label ~= label then table.insert(kept, c) end
			end
			table.insert(kept, { label = label, cmd = cmd })
			return kept
		end)
		if not stored and later ~= nil then pcall(function() later:toast("error", "Simul did not save that command", why) end) end
	end)
	return true, nil
end

local function forget(p: any): (boolean, string?)
	local cwd = p.cwd
	if type(cwd) ~= "string" then return true, nil end
	return change_own(cwd, function(list: { any }): { any }
		local kept = {}
		for _, c in list do
			if type(c) == "table" and c.label ~= p.label then table.insert(kept, c) end
		end
		return kept
	end)
end

-- Your pins as kv holds them now, ready to change; nil when kv cannot
-- be read. `Kv.fresh`: when another process's write lost a folder
-- move's rekey that this window made (lib/move_keys.luau), it puts the
-- rekey back before a pin builds on the older value. A move that another
-- Tern window ran keeps its guard there, where this window cannot see it;
-- `pin` waits for the move to end instead.
local function pins_now(): { [string]: { string } }?
	local ok, raw = Kv.fresh(tern, C.RUN_PINS_KEY)
	if not ok then return nil end
	return if type(raw) == "table" then raw else {}
end

-- Pin (`on` true) or unpin (`on` false) the command `key` in the folder
-- `cwd`, or move it up (`up`) to just above `before`, the pin above it on
-- the roster's screen. Each changes nothing when the outbox delivers it
-- again: a pin already there keeps its place. A pin for a folder that is
-- gone (a move retired it since the tap) writes nothing. Until a folder
-- move ends, a pin in any folder writes nothing, unless the move's folder
-- did not move: the move's window may have to put back a rekey that
-- another process's write lost, and a write here, with its new stamp,
-- would end that repair with the old map. The move record ends after its
-- rekey (simul-b84740ea38f74372).
local function pin(p: any, up: boolean): (boolean, string?)
	local cwd, key = p.cwd, p.key
	if type(cwd) ~= "string" or type(key) ~= "string" then return false, "needs a folder and a command" end
	if up and type(p.before) ~= "string" then return false, "needs the pin above" end
	if not up and type(p.on) ~= "boolean" then return false, "needs pin or unpin" end
	if p.on == true then
		local ok, exists = pcall(tern.fs.exists, cwd)
		if not ok or not exists then return false, "that folder is gone" end
	end
	if Move.rekey_pending() then return false, "A folder move is updating your pins. Pin again when it ends." end
	local all = pins_now()
	if all == nil then return false, "Simul could not read your pins" end
	local list: { string } = {}
	for _, k in (if type(all[cwd]) == "table" then all[cwd] else {}) :: { string } do
		if up or p.on or k ~= key then table.insert(list, k) end
	end
	if up then
		local i, j = table.find(list, key), table.find(list, p.before)
		if i == nil or j == nil or i < j then return true, nil end
		table.remove(list, i)
		table.insert(list, j, key)
	elseif p.on then
		if table.find(list, key) ~= nil then return true, nil end
		table.insert(list, key)
	end
	all[cwd] = if #list > 0 then list else nil
	local ok, err = pcall(Kv.shared, tern, C.RUN_PINS_KEY, all)
	if not ok then return false, tostring(err) end
	return true, nil
end

-- Checks a running run's address (`found`, from its output) with curl. The
-- address shows, with Open, once its page loads: a server prints it before
-- it can serve the page (zensical: while it builds, every page is a 404),
-- and a page loaded then stays broken. Simul keeps the address the
-- redirects lead to, as the iPhone stops at a redirect with a blank page
-- (0.331.3; zensical answers `/` with `302 → /simul/`). With no curl, the
-- address shows at once.
local function probe(r: Run, found: string)
	local id = r.id
	state.probing[id] = true
	local function settle(kind: string, url: string?)
		state.probing[id] = nil
		local run = by_id(id)
		if run == nil or run.status ~= "running" or run.url ~= nil then return end
		if kind == "ready" then
			run.url = url
		elseif kind == "error" then
			local since = state.erring[id] or now_s()
			state.erring[id] = since
			if now_s() - since >= Runs.ERROR_GRACE_S then run.url = found end
		end
		if run.url ~= nil then
			state.found[id], state.erring[id] = nil, nil
			state.dirty = true
		end
	end
	local started = pcall(tern.process.run, curl_argv(found), { timeout_ms = Runs.CURL_MS }, function(result: any)
		settle(Runs.answer(found, result))
	end)
	if not started then settle("ready", found) end
end

-- One `run` record's payload (lib/actions.luau): `op` and its fields.
function Runs.act(cx: any, p: any): (boolean, string?)
	if type(p) ~= "table" then return false, "needs an op" end
	-- The runs a reload kept come first: an act before the first poll must
	-- see them.
	Runs.load(cx)
	if not state.loaded then return false, "Simul could not read its runs yet" end
	local op = p.op
	if Move.fenced(p.cwd) then return false, "This folder is moving" end
	if op == "run" then
		return start(cx, p)
	elseif op == "add" then
		return add(cx, p)
	elseif op == "forget" then
		return forget(p)
	elseif op == "pin" then
		return pin(p, false)
	elseif op == "up" then
		return pin(p, true)
	elseif op == "stop-all" then
		local missed = false
		for _, r in state.runs do
			if live(r) and out_of_reach(cx, r) then
				missed = true
			elseif not Move.fenced(r.cwd) then
				stop(cx, r)
			end
		end
		state.dirty = true
		if missed then return false, "Some runs go on: their terminals are not in this window now. Try again in a moment." end
		return true, nil
	end
	local r, i = by_id(p.run)
	if r == nil then return false, "that run is gone" end
	if Move.fenced(r.cwd) then return false, "This folder is moving" end
	if op ~= "open" and out_of_reach(cx, r) then return false, OUT_OF_REACH end
	if op == "stop" then
		if pane_info(cx, r.pane) == nil and lists_panes(cx) then
			table.remove(state.runs, i :: number)
		else
			stop(cx, r)
		end
	elseif op == "log" then
		show(cx, r)
	elseif op == "hide" then
		pcall(function() cx.layout:park(r.pane) end)
	elseif op == "open" then
		if r.url == nil then return false, "no address yet" end
		open(cx, r.url :: string)
	elseif op == "close" then
		pcall(function() cx.layout:close(r.pane) end)
		table.remove(state.runs, i :: number)
	else
		return false, "unknown op " .. tostring(op)
	end
	state.dirty = true
	return true, nil
end

-- The hosts a run's address may name: this machine only.
local function local_host(host: string): boolean
	if host == "localhost" or host == "0.0.0.0" or host == "[::1]" or host == "[::]" then return true end
	local a, b, c = string.match(host, "^127%.(%d+)%.(%d+)%.(%d+)$")
	return a ~= nil and tonumber(a) :: number <= 255 and tonumber(b) :: number <= 255 and tonumber(c) :: number <= 255
end

-- A local address in a run's output: the newest http(s) URL whose whole
-- host is this machine (no user part); 0.0.0.0 and [::] read as localhost.
function Runs.url_in(lines: { string }): string?
	for i = #lines, 1, -1 do
		local line = string.gsub(lines[i], "\27%[[%d;]*m", "")
		for found in string.gmatch(line, "https?://[%w%.%-%[%]:@]+[^%s\"'<>]*") do
			-- A sentence's closing mark is no part of the address.
			local url = string.match(found, "^.*[^%.,;)]") :: string
			local scheme, authority, rest = string.match(url, "^(https?://)([^/?#]+)(.*)$")
			if authority == nil or string.find(authority, "@", 1, true) then continue end
			-- The host, then no port or a colon and its digits.
			local host, port = string.match(authority, "^(%[[^%]]*%])(:%d+)$")
			if host == nil then host, port = string.match(authority, "^(%[[^%]]*%])$"), "" end
			if host == nil then host, port = string.match(authority, "^([^:%[%]]+)(:%d+)$") end
			if host == nil then host, port = string.match(authority, "^([^:%[%]]+)$"), "" end
			if host == nil or not local_host(host :: string) then continue end
			if host == "0.0.0.0" or host == "[::]" or host == "[::1]" then host = "localhost" end
			return scheme .. host .. (port or "") .. rest
		end
	end
	return nil
end

-- A run's state from its pane (`info`, nil: closed). `now` in seconds.
-- Returns false when the run is gone.
function Runs.step(r: Run, info: any?, now: number): boolean
	if info == nil then return false end
	r.parked = info.parked == true
	local key = last_key(info)
	if info.running ~= nil and ours(info, r) then
		-- Only a starting run turns running: an ended run stays ended, even
		-- when you type its command again in its shell (from Log).
		if r.status == "starting" then r.status, r.seen = "running", true end
	elseif live(r) and (r.seen or now - r.started >= Runs.DONE_S) and key ~= "" and key ~= r.prev then
		-- This run's command finished (another program may run there now).
		local code = info.last.status
		r.code, r.ended = code, now
		r.status = if r.stopping then "stopped" elseif code == 0 then "done" else "failed"
	end
	return true
end

local function view_key(r: Run): string
	return table.concat({ r.status, tostring(r.parked), r.url or "", tostring(r.code), r.label }, "\0")
end

local function look(cx: any)
	local t = now_s()
	local listing: boolean? = nil
	-- Whether a kept run's pane this window never listed may still come.
	local function awaited(r: Run): boolean
		if state.here[r.id] then return false end
		if listing == nil then
			listing = lists_panes(cx)
			if listing then
				state.listed_at = state.listed_at or t
				state.listed += 1
			end
		end
		local since = state.listed_at
		if since == nil then return t - state.loaded_at < Runs.ATTACH_S end
		return state.listed < 2 or t - since < Runs.GRACE_S
	end
	for i = #state.runs, 1, -1 do
		local r = state.runs[i]
		local before = view_key(r)
		local info = pane_info(cx, r.pane)
		if info ~= nil then
			state.here[r.id] = true
		elseif out_of_reach(cx, r) or awaited(r) then
			continue
		end
		if not Runs.step(r, info, t) then
			-- You closed its pane: the run went with it.
			state.here[r.id] = nil
			table.remove(state.runs, i)
			state.found[r.id], state.erring[r.id], state.scanned[r.id] = nil, nil, nil
			state.dirty = true
			continue
		end
		if r.status == "running" and r.url == nil and not state.probing[r.id] then
			local at = state.scanned[r.id] or 0
			if tern.now() - at >= Runs.SCAN_MS then
				state.scanned[r.id] = tern.now()
				local found = state.found[r.id]
				if found == nil then
					local ok, read = pcall(function() return cx.session:read(r.pane, { lines = Runs.SCAN_LINES }) end)
					if ok and type(read) == "table" and type(read.lines) == "table" then
						found = Runs.url_in(read.lines)
						state.found[r.id] = found
					end
				end
				if found ~= nil then probe(r, found) end
			end
		end
		if view_key(r) ~= before then state.dirty = true end
	end
end

-- Drops this VM's runs as a reload does; kv keeps them.
function Runs.forget()
	state.runs, state.rev, state.dirty, state.loaded = {}, 0, false, false
	state.listed_at, state.listed, state.away_at = nil, 0, 0
	table.clear(state.here)
end

-- The runs this window kept in kv: a reload keeps them, as their panes
-- outlive the window half. Read again until a read works.
function Runs.load(cx: any)
	if state.loaded then return end
	state.name = C.window_name(cx:window_key())
	local ok, kept = pcall(tern.kv.get, C.runs_key(state.name))
	if not ok then return end
	state.loaded, state.loaded_at = true, now_s()
	if type(kept) == "table" and type(kept.runs) == "table" then
		state.runs = kept.runs
		state.rev = tonumber(kept.rev) or 0
		-- An address kept from before a reload (or from a version that kept
		-- the printed address) is checked again: Open uses it as it is.
		for _, r in state.runs do
			if r.status == "running" and r.url ~= nil then
				r.url = nil
				state.dirty = true
			end
		end
	end
end

-- Each poll of the window (window.luau `safe_poll`), and after each act.
function Runs.tick(cx: any)
	if cx == nil then return end
	Runs.load(cx)
	if not state.loaded then return end
	if #state.runs > 0 then look(cx) end
	if not state.dirty then return end
	state.rev += 1
	local ok, err = pcall(Kv.set, tern, C.runs_key(state.name), { rev = state.rev, at = now_s(), runs = state.runs })
	if not ok then
		pcall(tern.log.warn, "simul runs: cannot store the runs", tostring(err))
		return
	end
	state.dirty = false
	pcall(tern.chrome.refresh)
end

-- The move sheet lists live runs. Only the ordinary Stop action can stop them.
function Runs.move_snapshot(cx: any, root: string): { Run }
	Runs.load(cx)
	local out = {}
	for _, r in state.runs do
		if live(r) and Keys.under(r.cwd, root) then table.insert(out, Kv.shallow(r)) end
	end
	return out
end

-- The widget: nothing while no run goes or failed; else the counts, and a
-- hover card row for each run with its buttons (`widget_action`).
function Runs.widget_view(runs: { Run }): any?
	local going, failed = 0, 0
	for _, r in runs do
		if live(r) then going += 1 elseif r.status == "failed" then failed += 1 end
	end
	if going == 0 and failed == 0 then return nil end

	local now = now_s()
	local rows: { any } = {}
	-- Never trade a run's buttons for a heading. If the grouped card would
	-- overflow, keep the first 32 runs in their original order.
	local finished = #runs - going - failed
	local headings = (if going > 0 then 1 else 0) + (if failed > 0 then 1 else 0) + (if finished > 0 then 1 else 0)
	local grouped = #runs + headings <= 32
	local running, failures, ended = 0, 0, 0
	if grouped then
		if going > 0 then
			running = 1
			rows[running] = { heading = true, text = "Running", label = tostring(going) }
		end
		if failed > 0 then
			failures = running + going + 1
			rows[failures] = { heading = true, text = "Failed", label = tostring(failed) }
		end
		if finished > 0 then
			ended = #runs + headings - finished
			rows[ended] = { heading = true, text = "Ended", label = tostring(finished) }
		end
	end
	for i, r in runs do
		if i > 32 then break end
		local index = i
		if grouped then
			if live(r) then
				running += 1
				index = running
			elseif r.status == "failed" then
				failures += 1
				index = failures
			else
				ended += 1
				index = ended
			end
		end
		local name = string.match(r.cwd, "([^/]+)/*$") or r.cwd
		local text = if r.status == "running" then (r.url or "running")
			elseif r.status == "failed" then ("failed" .. (if r.code ~= nil then " · exit " .. tostring(r.code) else ""))
			elseif r.status == "starting" then ""
			else Model.age(now - (r.ended or now), true)
		local actions = {}
		if r.url ~= nil and r.status == "running" then table.insert(actions, { id = "open", label = "Open" }) end
		table.insert(actions, { id = "log", label = "Log" })
		table.insert(actions, if live(r) then { id = "stop", label = "Stop" } else { id = "close", label = "Close" })
		rows[index] = {
			id = string.sub(r.id, 1, 64), label = name .. " · " .. r.label, text = text,
			-- The hover row API takes no icon; widget.css draws these three marks.
			tone = if r.status == "failed" then "error" elseif r.status == "starting" then "accent"
				elseif r.status == "running" then "ok" elseif r.status == "stopped" then "warn" else "muted",
			actions = actions,
		}
	end
	local text = if going > 0 then tostring(going) .. " running" else ""
	if failed > 0 then text ..= (if text ~= "" then " · " else "") .. tostring(failed) .. " failed" end
	return { text = text, icon = "play", tone = if failed > 0 then "error" else "accent", card = rows }
end

-- window.luau's widget_action handler asks here first: true when it was ours.
function Runs.widget_action(ev: any, cx: any): boolean
	if ev.widget ~= Runs.WIDGET then return false end
	for _, r in state.runs do
		if string.sub(r.id, 1, 64) == ev.row then
			local ok, why = Runs.act(cx, { op = ev.act, run = r.id })
			if not ok then pcall(function() cx:toast("info", "Simul left " .. r.label .. " as it is", why) end) end
			Runs.tick(cx)
			break
		end
	end
	return true
end

-- Offers the widget, once at the window half's load. Never raises.
function Runs.init(api: any)
	state.api = api
	local ok, err = pcall(api.chrome.widget, Runs.WIDGET, {
		name = "Simul: runs",
		description = "The commands Simul started, and whether they still run",
		icon = "play",
		styles = { "text" },
		render = function(_pane: any): any return Runs.widget_view(state.runs) end,
	})
	if not ok then pcall(api.log.warn, "simul runs widget: " .. tostring(err)) end
end

return Runs
