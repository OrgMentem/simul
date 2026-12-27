-- Window adapter for folder moves. The coordinator never borrows a window's
-- context: each owner reads, checks and acts on its own panes.
local Move = require("./folder_move")
local Keys = require("./move_paths")
local Inspect = require("./inspect")
local Pane = require("./move_panes")
local Kv = require("./kv")
local Spheres = require("./spheres")
local SphereStore = require("./spheres_file")
local Requests = require("./move_requests")
local require = require("./once")(function(path: string): any return (require(path)) end)

local Window = { FENCE = "folder_move_host_fence_v1" }
-- Hands `fn` to an awaitable; Simul's window puts lib/step.luau's here.
function Window.next(awaitable, fn) awaitable:next(fn) end
local INVENTORY, COMMAND, LEADER = "folder_move_inventory_v1", "folder_move_command_v1", "folder_move_leader_v1"
local second, owner_busy, coordinator, window_name = -math.huge, nil, nil, nil
local pane_store
local standalone = false
local simul
local function controller() return if standalone then "Spheres" else "Simul" end
-- An async dispatch can fail after the initial call has returned.
function Window.protect_job(done, callback)
	return function(...)
		local ok, why = pcall(callback, ...)
		if not ok then done(nil, tostring(why)) end
	end
end

local PLACEHOLDER = "This window cannot verify the pane"
local function owner_key(name) return "folder_move_owner_v1:" .. name end
function Window.stop_key(execution, entry)
	return "folder_move_stop_v1:" .. execution .. ":" .. entry.owner .. ":" .. tostring(entry.pane)
end

function Window.stop_receipt(api, execution, entry, receipt)
	local key = Window.stop_key(execution, entry)
	local before = api.kv.get(key)
	if receipt and not (before and before.phase == "done" and before.value == "stopped") then
		Kv.shared(api, key, receipt)
		return receipt
	end
	return before
end

function Window.elect(inventory, now, incumbent)
	local held = incumbent and inventory[incumbent]
	if held and now >= held.at and now - held.at < 12000 then return incumbent end
	local lead
	for name, row in inventory do
		if now >= row.at and now - row.at < 12000 and (not lead or name < lead) then lead = name end
	end
	return lead
end

function Window.online(api)
	-- The host and the app start their monotonic clocks at different times.
	local now = os.time()
	for _, row in api.kv.get(INVENTORY) or {} do
		if row.seen_s and now >= row.seen_s and now - row.seen_s < 12 then return true end
	end
	return false
end

local function owns()
	return window_name ~= nil and Window.elect(tern.kv.get(INVENTORY) or {}, tern.now(), tern.kv.get(LEADER)) == window_name
end
local function clock() return tern.now() end
local function token()
	local hex = tern.sha256(tostring(clock()) .. tostring({}) .. tostring(math.random()))
	return hex:sub(1, 8) .. "-" .. hex:sub(9, 12) .. "-4" .. hex:sub(14, 16)
		.. "-a" .. hex:sub(18, 20) .. "-" .. hex:sub(21, 32)
end

local function process(argv, timeout, stdin, done)
	local ok, err = pcall(tern.process.run, argv, { timeout_ms = timeout, stdin = stdin }, done)
	if not ok then done({ status = -1, stderr = tostring(err), stdout = "" }, nil) end
end

local function json(result, done, cx)
	local decoded, data = pcall(tern.json.decode, result.stdout)
	if decoded and type(data) == "table" then done(data, nil, cx)
	else done(nil, if result.timed_out then "The move check took too long" else Pane.clip(result.stderr or "", 300), cx) end
end

local function move_job(op, args, stdin, ms, done)
	local argv = if standalone then Move.bun_args(tern.plugin.dir .. "/tools/folder-move.ts", { op })
		else Move.bun_args(tern.plugin.dir .. "/bin/simul", { "move", op })
	for _, arg in args do table.insert(argv, arg) end
	table.insert(argv, "--json")
	process(argv, ms, stdin, function(result, cx)
		json(result, function(value, why) done(value, why, cx, result.stdout) end, cx)
	end)
end

local function kit_job(args, done)
	local argv = if standalone then Move.bun_args(tern.plugin.dir .. "/src/kit/read-cli.ts", args)
		else Move.bun_args(tern.plugin.dir .. "/bin/simul", { "kit", table.unpack(args) })
	process(argv, 30000, nil, function(result)
		json(result, function(value, why)
			if result.timed_out then return done(nil, "The Kit check took too long") end
			if not value or value.refused then return done(nil, value and value.refused or why) end
			if result.status ~= 0 then return done(nil, "Kit could not finish the operation") end
			done(value)
		end)
	end)
end

local function provider_job_ms(r, base)
	-- The CLI can prepare, apply and release each enrolled provider.
	return base + 50000 * #(r.plan.providers or {})
end

local canon, under = Keys.canon, Keys.under

local DIRECTORY_IDS = [==[
set -eu
PATH=/usr/bin:/bin
case $(uname -s) in
  Darwin) identity() { stat -f '%d:%i' .; } ;;
  *) identity() { stat -c '%d:%i' .; } ;;
esac
for dir do
  [ -d "$dir/." ] || exit 2
  (cd -- "$dir"; printf '%s\t%s\t%s\n' "$dir" "$(pwd -P)" "$(identity)")
done
]==]

function Window.directory_proof(path, expected, actual)
	return expected ~= nil and actual ~= nil and canon(actual.path) == canon(path) and actual.id == expected
end

local function directories(paths, done)
	if #paths == 0 then return done({}) end
	local argv = { "/bin/sh", "-c", DIRECTORY_IDS, "sh" }
	for _, path in paths do table.insert(argv, path) end
	process(argv, 3000, nil, function(result, fresh)
		if result.status ~= 0 then return done(nil, fresh) end
		local out = {}
		for path, real, id in result.stdout:gmatch("([^\t\n]+)\t([^\t\n]+)\t(%d+:%d+)\n") do
			out[path] = { path = real, id = id }
		end
		done(out, fresh)
	end)
end

local function rows(cx, source)
	local panes, all, parked, shells, agents, runs = {}, {}, {}, {}, {}, {}
	-- A move touches only this machine: a pane of another host can name the same path. Pane numbers can repeat
	-- across hosts, so one that the local host lists always stays. Spheres keeps those alone; Simul also keeps a
	-- pane that no host lists. A host list that cannot be read drops nothing.
	local read, hosts = pcall(function() return cx.hosts:list() end)
	local here, elsewhere = {}, {}
	for _, host in if read then hosts else {} do
		local listed = if host.kind == "local" then here else elsewhere
		for _, id in host.panes do listed[id] = true end
	end
	for _, pane in cx.session:panes() do
		local id = pane.pane
		if not read or here[id] or (not standalone and not elsewhere[id]) then panes[id] = pane end
	end
	local owner = Pane.window_name(cx:window_key())
	for _, a in cx.agents:list() do
		local p = panes[a.pane]
		if p then
			if not standalone then all[a.pane] = true end
			local raw = a.command or (p.running and p.running.line) or p.program
			local program = if type(raw) == "string" then Pane.program(raw) else nil
			if a.state == "exited" or p.exited ~= nil then continue end
			local cwd = if a.cwd and a.cwd ~= "" then a.cwd else p.cwd
			if p.parked then
				if source and under(cwd, source) then table.insert(parked, a.pane) end
				continue
			end
			if source and not under(cwd, source) and not under(p.cwd, source) then continue end
			if not Pane.is_agent(a.model, a.last_message, program) and program ~= "omp" then continue end
			all[a.pane] = true
			table.insert(agents, { pane = a.pane, owner = owner, cwd = cwd, state = a.state,
				title = Pane.name(p.title, raw, "", a.pane) })
		end
	end
	for pane, p in panes do
		if (not source or under(p.cwd, source)) and p.exited == nil and not all[pane]
			and (p.kind == "terminal" or (standalone and p.kind == "agent")) then
			if standalone and source and not p.parked and not p.at_prompt
				and (p.running or p.busy or not Pane.shell(p.program)) then
				local running = p.running and p.running.line or p.program
				table.insert(runs, { pane = pane, owner = owner, cwd = p.cwd, id = tostring(pane),
					label = (p.title or p.program or "Run") .. " (pane " .. tostring(pane) .. ")", cmd = running })
				continue
			end
			if not Pane.shell(p.program) and not (standalone and p.at_prompt) then continue end
			table.insert(shells, { pane = pane, owner = owner, cwd = p.cwd, program = p.program })
		end
	end
	return agents, shells, parked, runs
end

-- The inspect file is Tern's exact omp link; never use a newest-file match.
-- Collect process details and a start stamp for each foreground process.
local CAPTURE = [==[
PATH=/usr/bin:/bin
cli=$1; window=$2; shift 2
printf 'I\t'
"$cli" inspect --window "$window" --json | tr -d '\n'
printf '\n'
for pane do
  printf 'P\t%s\t' "$pane"
  "$cli" process "$pane" --window "$window" --json 2>/dev/null | tr -d '\n'
  printf '\n'
done
]==]
local function capture(cx, panes, done, owner)
	local cli = Inspect.cli(tern)
	if not cli then return done(nil, nil, "The Tern CLI is missing", cx) end
	local key = if owner then (if owner == "main" then "" else owner) else cx:window_key()
	local args = { "/bin/sh", "-c", CAPTURE, "sh", cli, key }
	for _, pane in panes do table.insert(args, tostring(pane)) end
	process(args, 5000, nil, function(result, fresh)
		local inspect, procs = nil, {}
		for line in result.stdout:gmatch("[^\n]+") do
			local body = line:match("^I\t(.*)$")
			local pane, proc = line:match("^P\t(%d+)\t(.*)$")
			if body or proc then
				local ok, decoded = pcall(tern.json.decode, body or proc)
				if ok and type(decoded) == "table" then
					if body then inspect = decoded else procs[tonumber(pane)] = decoded end
				end
			end
		end
		if result.status ~= 0 or not inspect then
			local gone = not result.timed_out and (result.stderr or ""):find("tern inspect: no window has key ", 1, true) == 1
			return done(nil, nil, "Tern could not read the current panes", fresh, gone)
		end
		done(inspect, procs, nil, fresh)
	end)
end

local function inspect_rows(info)
	local exact = {}
	for _, p in info and info.panes or {} do exact[p.pane] = p end
	return exact
end

local function procs(cx, root, done)
	if not cx then return done(nil, PLACEHOLDER, cx) end
	local ok, task = pcall(function() return cx.procs:list({ cwd = canon(root), limit = 5000 }) end)
	if not ok then return done(nil, tostring(task), cx) end
	Window.next(task, Window.protect_job(done, function(list, err, fresh)
		if not list or list.more ~= 0 or not list["local"] then return done(nil, err or controller() .. " cannot verify the local processes", fresh) end
		local found = {}
		for _, p in list.processes do if under(p.cwd, root) then found[p.pid] = p end end
		done(found, nil, fresh)
	end))
end

local function process_looks_omp(p)
	local exe = (p.executable or p.name or ""):match("[^/]+$") or ""
	return exe == "omp" or Pane.build_name(exe) ~= nil or Pane.build_name(p.name) ~= nil
end

-- Match the actual registered carrier in the local process sample. A shared
-- cwd, an omp flag, or a PID without this ancestry does not identify a job.
function Window.project_processes(found, known, before, after, script)
	local carriers, running = {}, false
	for pid, p in found do
		local argv = p.command
		if not argv or argv[2] ~= "-c" or argv[3] ~= Move.PROBE_CARRIER or argv[4] ~= "sh"
			or argv[6] ~= "/bin/bash" or argv[7] ~= script then continue end
		local id = type(argv[5]) == "string" and argv[5]:match("/folder%-job%-([0-9a-f]+)$")
		local job = id and (after[id] or before[id])
		if job and job.receipt == argv[5] and job.mode == argv[8] and canon(job.cwd) == canon(p.cwd)
			and type(p.started) == "number" and p.started > 0 then
			carriers[pid], running = true, true
		end
	end
	for pid, p in found do
		if known[pid] or not process_looks_omp(p) then continue end
		local current = p
		local verified = false
		-- Only follow parents present in the same sample, in start order.
		for _ = 1, 32 do
			local parent = current.parent and found[current.parent]
			if not parent or type(parent.started) ~= "number" or type(current.started) ~= "number"
				or parent.started <= 0 or parent.started > current.started then break end
			if carriers[parent.pid] then verified = true; break end
			current = parent
		end
		if not verified then return controller() .. " found an omp process it cannot map to a pane", running end
	end
	return nil, running
end

local function enrich(a, pane, proc, sampled, r)
	local file = pane and pane.omp_session_file
	if type(file) ~= "string" or not tern.fs.exists(file) then return end
	local launch = Pane.launch(proc, file)
	if not launch then return end
	local p = sampled[launch.pid]
	if not p or not process_looks_omp(p) or not under(p.cwd, r.from) or canon(launch.cwd) ~= canon(p.cwd) then return end
	for key, value in launch do a[key] = value end
	a.cwd = Keys.path(canon(p.cwd), canon(r.from), r.from)
	a.subfolder = a.cwd:sub(#r.from + 1)
	a.session = Pane.session_id(file)
	a.profile = file:match("^(.*)/sessions/[^/]+/[^/]+%.jsonl$")
	a.started = p.started
	if standalone then a.user = p.user end
	a.executable = p.executable
	a.kind = if launch.shell then "shell" else "direct"
end

local function window_inventory(cx, r, done)
	local agents, _, parked = rows(cx, r.from)
	local targets = table.clone(parked)
	for _, a in agents do table.insert(targets, a.pane) end
	capture(cx, targets, Window.protect_job(done, function(info, by_pane, why, fresh)
		if not info or not fresh then return done(nil, why or PLACEHOLDER) end
		procs(fresh, r.from, Window.protect_job(done, function(sampled, err, latest)
			if not sampled or not latest then return done(nil, err or PLACEHOLDER) end
			local exact = inspect_rows(info)
			local fresh_agents, shells, fresh_parked, native_runs = rows(latest, r.from)
			for _, a in fresh_agents do enrich(a, exact[a.pane], by_pane[a.pane], sampled, r) end
			local parked_pids = {}
			for _, pane in fresh_parked do
				if standalone then continue end
				local proc = by_pane[pane]
				if proc and proc.foreground then table.insert(parked_pids, proc.foreground.pid) end
			end
			local owner = Pane.window_name(latest:window_key())
			local runs = if standalone then native_runs else simul.runs.move_snapshot(latest, r.from)
			local run_panes = {}
			for _, run in runs do run.owner = owner; run_panes[run.pane] = true end
			for i = #shells, 1, -1 do if run_panes[shells[i].pane] then table.remove(shells, i) end end
			local paths, seen = {}, {}
			for _, a in fresh_agents do
				if a.file and not seen[a.cwd] then
					seen[a.cwd] = true
					table.insert(paths, a.cwd)
				end
			end
			directories(paths, Window.protect_job(done, function(identity)
				for _, a in fresh_agents do
					local at = identity and identity[a.cwd]
					if at and canon(at.path) == canon(a.cwd) then a.cwd_id = at.id end
				end
				done({ agents = fresh_agents, runs = runs, shells = shells, parked = parked_pids })
			end))
		end))
	end))
end

local function verify_agent(cx, r, entry, done)
	local at = clock()
	capture(cx, { entry.pane }, function(info, by_pane, why, fresh)
		if not info or not fresh then return done(nil, why or PLACEHOLDER, fresh) end
		local snapshot = fresh.session:pane(entry.pane)
		procs(fresh, r.from, function(sampled, err, latest)
			if not sampled or not latest then return done(nil, err or PLACEHOLDER, latest) end
			local agents = rows(latest, r.from)
			for _, a in agents do
				if a.pane == entry.pane then
					enrich(a, inspect_rows(info)[entry.pane], by_pane[entry.pane], sampled, r)
					a.snap_at = at
					a.snap_cwd, a.snap_title = snapshot and snapshot.cwd, snapshot and snapshot.title
					return done(a, nil, latest)
				end
			end
			done(nil, "The original agent is not in this pane", latest)
		end)
	end)
end

local session_file

local function wait_exit(cx, entry, started, done)
	if not cx then return done("uncertain", PLACEHOLDER) end
	Window.next(cx.procs:find(entry.pid), function(p, err, fresh)
		if err then return done("uncertain", err) end
		if not p or p.started ~= entry.started then
			return session_file(entry, entry.cwd, false, function(file)
				if file == entry.file then done("stopped")
				else done("uncertain", "Resume its session yourself: " .. entry.file) end
			end)
		end
		if clock() - started > 15000 then return done("uncertain", "omp did not exit within 15 s") end
		tern.timer(200, function(next_cx) wait_exit(next_cx, entry, started, done) end)
	end)
end

local function live_cmd(cmd)
	local current = tern.kv.get(COMMAND)
	if not current or current.token ~= cmd.token or clock() > cmd.until_ms then return false end
	if cmd.op == "manual_run" then
		local view = tern.kv.get(Move.KEY)
		return view and view.sheet and not view.active and view.sheet.generation == cmd.move.generation
	end
	local check = cmd.move.resume_request
	if check then
		-- An archived check can claim only its pane. It does not hold a folder fence.
		local view = tern.kv.get(Move.KEY)
		local r = view and view.active
		return cmd.op == "resume_agent" and not Move.active_fence() and r and r.phase == "resuming" and not r.finishing
			and r.id == cmd.move.id and r.revision == cmd.move.revision and r.resume_request and r.resume_request.token == check.token
			and r.resume_request.pane == cmd.entry.pane
	end
	local phase = if cmd.op:sub(1, 5) == "stop_" then "stopping"
		elseif cmd.op:sub(1, 7) == "resume_" or cmd.op == "places" then "resuming" else nil
	if not phase then return true end
	local active = Move.active_fence()
	return active and active.id == cmd.move.id and active.phase == phase
		and (cmd.op ~= "resume_agent" or (active.disk and active.disk.resume and active.disk.resume.state == "allowed"))
end

local function stop_agent(cx, cmd, save, done)
	local r, entry = cmd.move, cmd.entry
	local function signal(now)
		if not now then return done("refused", PLACEHOLDER) end
		verify_agent(now, r, entry, function(current, why, fresh)
			if not live_cmd(cmd) then return done("refused", "The stop expired") end
			if not current then return done("refused", why) end
			if standalone and (not current.user or current.user ~= entry.user or current.executable ~= entry.executable
				or not Kv.equal(current.argv, entry.argv)) then return done("refused", "The process owner or launch changed") end
			if clock() - current.snap_at > 3000 then
				tern.timer(0, signal)
				return
			end
			local ok, reason = Pane.stop(fresh, entry, current, clock())
			if not ok then return done("refused", reason) end
			save("signaled")
			wait_exit(fresh, entry, clock(), done)
		end)
	end
	if entry.kind == "direct" then
		local cli = Inspect.cli(tern)
		if not cli then return done("refused", "The Tern CLI is missing") end
		process({ cli, "keep-open", tostring(entry.pane), "on" }, 3000, nil, function(result, next_cx)
			if result.status ~= 0 then return done("refused", "Tern cannot keep the pane open") end
			signal(next_cx)
		end)
	else signal(cx) end
end

local SESSION = [==[
PATH=/usr/bin:/bin
set -eu
profile=$1; id=$2
find "$profile/sessions" -maxdepth 2 -type f -name "*_$id.jsonl" -print | while IFS= read -r file; do
  printf '@@ %s\n' "$file"
  head -c 12288 "$file" | head -n 2
  printf '\n'
  tail -c 12288 "$file" | tail -n 8
  printf '\n'
done
]==]
session_file = function(entry, cwd, moved, done)
	process({ "/bin/sh", "-c", SESSION, "sh", entry.profile, entry.session }, 3000, nil, function(result, fresh)
		if result.status ~= 0 then return done(nil, fresh) end
		local match, file
		for line in result.stdout:gmatch("[^\n]+") do
			if line:sub(1, 3) == "@@ " then
				file = line:sub(4)
				if Pane.session_id(file) ~= entry.session or (not moved and file ~= entry.file) then file = nil end
			elseif file then
				local ok, data = pcall(tern.json.decode, line)
				if ok and type(data) == "table" and data.type == "session" then
					if data.id ~= entry.session then return done(nil, fresh) end
					if canon(data.cwd) == canon(cwd) then
						if match and match ~= file then return done(nil, fresh) end
						match = file
					end
				end
			end
		end
		done(match, fresh)
	end)
end

function Window.resumed_pane(info, attached, file, cwd)
	local candidate
	for _, row in Pane.background_panes(info) do
		if row.file ~= file then continue end
		local pane = attached(row.pane)
		if pane and pane.exited ~= nil then continue end
		local actual = if pane and pane.cwd and pane.cwd ~= "" then pane.cwd else row.cwd
		if canon(actual) ~= canon(cwd) then continue end
		if candidate then return nil, "More than one pane uses this session" end
		candidate = row.pane
	end
	return candidate
end

-- Tern stores the initial shell argv as soon as it allocates the pane.
-- Its command can therefore identify a split even before omp reports its file.
local function pending_launch(info, id, token)
	if not token then return nil end
	local marker = "start-resume " .. id .. " " .. token
	for _, p in info.panes or {} do
		if p.exited ~= nil then continue end
		for _, arg in p.args or {} do
			if arg:find(marker, 1, true) then return p.pane end
		end
	end
	return nil
end

local function pane_alive(views, pane)
	if not pane then return false end
	for _, image in views do
		for _, row in image.panes or {} do
			if row.pane == pane and row.exited == nil then return true end
		end
	end
	return false
end

local function no_pane() return nil end

function Window.resume_observation(views, entry, id, file, cwd, attached)
	local candidate, pending, wrong_folder
	for _, image in views do
		local seen, conflict = Window.resumed_pane(image, attached or no_pane, file, cwd)
		if conflict or (seen and candidate and candidate ~= seen) then return "uncertain", "More than one pane uses this session." end
		candidate = seen or candidate
		pending = pending or pending_launch(image, id, entry.resume_token)
		for _, row in image.panes or {} do
			if not seen and row.exited == nil and row.omp_session_file == file then wrong_folder = true; break end
		end
	end
	if wrong_folder then return "uncertain", "This session is open in another folder." end
	if candidate then return "resumed", candidate end
	if pending then return "waiting", pending end
	if entry.resume == "consumed" or entry.resume == "launched" then
		if pane_alive(views, entry.replacement) then return "waiting", entry.replacement end
		local owner = views[entry.resume_window or entry.owner]
		if owner and type(owner.panes) == "table" and entry.replacement then return "reclaim", entry.replacement end
		return "uncertain", "Tern cannot check the replacement pane."
	end
	if entry.resume == "intent" and not entry.resume_token then
		return "uncertain", "Simul cannot verify whether this agent already resumed."
	end
	return "ready"
end

-- An old receipt has no starter stamp. Look for its guard shell or omp
-- command before replacing a consumed claim whose pane has disappeared.
local function old_starter_alive(found, id, token, file)
	local marker = "start-resume " .. id .. " " .. token
	for _, proc in found do
		local previous
		for _, arg in proc.command or {} do
			if arg:find(marker, 1, true) or ((previous == "--resume" or previous == "--restore") and arg == file) then return true end
			previous = arg
		end
	end
	return false
end

-- Inspect the live windows and the daemon's retained windows that can own
-- either pane. A closed window's command hook no longer runs.
local absent_window = { panes = {} }

local function resume_inventory(cx, entry, done)
	capture(cx, {}, function(info, _, why, fresh)
		if not info or not fresh then return done(nil, why, fresh) end
		local current, open = Pane.window_name(fresh:window_key()), Pane.open_windows(info)
		if not open then return done(nil, "Tern cannot list its windows", fresh) end
		local views, remaining = { [current] = info }, {}
		for key in open do remaining[Pane.window_name(key)] = true end
		remaining[entry.owner] = true
		if entry.resume_window then remaining[entry.resume_window] = true end
		remaining[current] = nil
		local function next_window(context)
			local owner = next(remaining)
			if not owner then return done(views, nil, context) end
			remaining[owner] = nil
			capture(context, {}, function(image, _, problem, later, gone)
				if gone then image = absent_window end
				if not image or not later or type(image.panes) ~= "table" then return done(nil, problem, later) end
				views[owner] = image
				next_window(later)
			end, owner)
		end
		if type(info.panes) ~= "table" then return done(nil, "Tern cannot list its panes", fresh) end
		next_window(fresh)
	end)
end

local function pane_in(info, id)
	for _, row in info.panes or {} do
		if row.pane == id then return row end
	end
end

local function pane_window(views, id)
	for owner, info in views do
		if pane_in(info, id) then return owner end
	end
end

local resume_exit = "The replacement pane exited before Tern could confirm the session."

local function stopped_pane(row, processes, entry)
	if entry.kind ~= "shell" then return row.exited ~= nil end
	local proc = processes[entry.pane]
	return proc and proc.child and proc.child.pid == entry.shell and proc.foreground and proc.foreground.pid == entry.shell
end

local function pane_proof(cmd)
	local entry = cmd.entry
	return { id = cmd.move.id, revision = cmd.resume_revision or cmd.move.revision, pane = entry.pane, owner = entry.owner,
		pid = entry.pid, started = entry.started, session = entry.session, file = entry.file, resume_token = cmd.resume_token or entry.resume_token }
end

-- A file, not a folder, at `path`.
local function is_file(path)
	return tern.fs.exists(path) and not tern.fs.exists(path .. "/.")
end

local function resume_agent(cx, cmd, done)
	local r, entry = cmd.move, cmd.entry
	local moved = cmd.moved
	local cwd = if moved then Keys.path(entry.cwd, r.from, r.to) else entry.cwd
	if not cwd or not tern.fs.exists(cwd .. "/.") then return done(false, "The old place or new place cannot be verified") end
	if entry.stop ~= "stopped" then return done(false, "Simul cannot verify that it stopped this agent") end
	local function look(file, context, until_ms, launched, reclaiming)
		if not context then return done(nil, PLACEHOLDER) end
		resume_inventory(context, entry, function(views, why, fresh)
			if not live_cmd(cmd) then return done(nil, "The resume expired") end
			if not views or not fresh then return done("blocked", why or "Tern cannot check the original window.") end
			local state, detail = Window.resume_observation(views, entry, r.id, file, cwd, function(pane) return fresh.session:pane(pane) end)
			if state == "resumed" then
				local candidate = detail
				if not standalone then simul.restart.record_move(entry.pane, candidate, entry.session) end
				if moved then
					local stored, unsaved = Kv.change(tern, Move.NOTES, function(raw: any): any
						local notes = if type(raw) == "table" then raw else {}
						notes[entry.session] = { id = r.id, from = r.from, to = r.to }
						return notes
					end)
					if not stored then error(unsaved, 0) end
				end
				if candidate == (launched or entry.replacement) and candidate ~= entry.pane then
					local old = fresh.session:pane(entry.pane)
					if old and old.exited ~= nil then fresh.layout:close(entry.pane) end
				end
				return done(true)
			end
			if state == "uncertain" then return done("blocked", detail) end
			if state == "waiting" or launched then
				until_ms = until_ms or clock() + 6000
				if clock() < until_ms then
					tern.timer(250, function(later) look(file, later, until_ms, launched, reclaiming) end)
				elseif state == "waiting" or pane_alive(views, launched) then
					done("blocked", "The replacement pane is still running.")
				elseif reclaiming then
					done("deferred", resume_exit)
				else
					-- Report the observation, not a verdict on the claim this
					-- command does not have. The coordinator reads it afresh.
					done("exited", resume_exit)
				end
				return
			end
			if state == "reclaim" and entry.resume_reclaimed then return done("deferred", resume_exit) end
			local remote = fresh.session:pane(entry.pane) == nil
			local original = if remote then pane_window(views, entry.pane) else Pane.window_name(fresh:window_key())
			if not original then return done(false, "The original pane is gone") end
			local function launch()
				directories({ cwd }, function(identity, latest)
					if not latest or not live_cmd(cmd) then return done(nil, "The resume expired") end
					if not Window.directory_proof(cwd, entry.cwd_id, identity and identity[cwd]) then
						return done(false, "Simul cannot verify the original subfolder at " .. cwd)
					end
					-- Before the claim: it stays unused, and Retry asks again.
					local away = if remote then Pane.away(latest) else nil
					if away then return done("blocked", away) end
					local proof = pane_proof(cmd)
					proof.resume_token = cmd.token
					if state == "reclaim" then proof.reclaim = { pane = detail, token = entry.resume_token } end
					pane_store("claim-resume", proof, function(claimed, err, permit, _, revision, fresh)
						if not fresh or not live_cmd(cmd) or owner_busy ~= cmd then return done(nil, err) end
						if permit and permit.waiting then return done("blocked", "The replacement pane is still running.") end
						if not claimed then return done(nil, err) end
						cmd.resume_revision, cmd.resume_token = revision, cmd.token
						local move = if moved then { from = r.from, to = r.to, is_file = is_file } else nil
						local ok, pane, problem = pcall(Pane.resume, fresh, entry, file, cwd, fresh.session:pane(entry.pane),
							identity[cwd].path, cmd.omp_env, permit.gate, remote, move)
						if not ok or not pane then return done(false, tostring(problem or pane)) end
						tern.timer(250, function(later) look(file, later, clock() + 6000, pane, state == "reclaim" or entry.resume_reclaimed) end)
					end)
				end)
			end
			local function verify_original(context)
				if not remote and entry.kind ~= "shell" then return launch() end
				local panes = if entry.kind == "shell" then { entry.pane } else {}
				capture(context, panes, function(image, processes, _, latest, gone)
					if gone then return done(nil) end
					if not latest or not image or type(image.panes) ~= "table" then
						return done("blocked", "Open the agent's original Tern window.")
					end
					local row = pane_in(image, entry.pane)
					if not row then return done(nil) end -- The pane changed windows or closed. Read all windows again.
					if not stopped_pane(row, processes, entry) then
						return done("blocked", "Open the agent's original Tern window.")
					end
					launch()
				end, original)
			end
			if state == "reclaim" and not entry.resume_starter then
				return procs(fresh, cwd, function(found, why, latest)
					if not found or not latest then return done("blocked", why or "Simul cannot check the original launch.") end
					if old_starter_alive(found, r.id, entry.resume_token, file) then return done("blocked", "The replacement pane is still running.") end
					verify_original(latest)
				end)
			end
			verify_original(fresh)
		end)
	end
	session_file(entry, cwd, moved, function(file, fresh)
		if not file then return done(false, "Simul cannot locate this exact session at the expected folder") end
		look(file, fresh)
	end)
end

local function owner_tick(cx, cmd, name, places)
	if not cmd or not cmd.owners[name] or not live_cmd(cmd) then return end
	if owner_busy and clock() <= owner_busy.until_ms then return end
	local key = owner_key(name)
	local was = tern.kv.get(key)
	if was and was.token == cmd.token and was.phase == "done" then return end
	local stopping = cmd.op == "stop_agent" or cmd.op == "recover_agent"
	local receipt = if stopping then Window.stop_receipt(tern, cmd.move.id, cmd.entry) else nil
	local function save(phase, value, why, revision, keep_receipt)
		if stopping and not keep_receipt then Window.stop_receipt(tern, cmd.move.id, cmd.entry, { phase = phase, value = value, why = why }) end
		local current = tern.kv.get(COMMAND)
		if not current or current.token ~= cmd.token then return end
		Kv.set(tern, key, { token = cmd.token, phase = phase, value = value, why = why, op = cmd.op,
			execution = cmd.move.id, pane = cmd.entry and cmd.entry.pane, revision = revision })
	end
	local function finish(value, why)
		local function publish(result, reason, revision, keep_receipt)
			if owner_busy == cmd then owner_busy = nil end
			save("done", result, reason, revision, keep_receipt)
		end
		if cmd.op == "resume_agent" and (value == true or value == false or value == "deferred") then
			local proof = pane_proof(cmd)
			proof.resume, proof.why = if value == true then "done" elseif value == "deferred" then "deferred" else "failed", why
			return pane_store("verified-resume", proof, function(ok, err, record, _, revision)
				if ok then publish(value, why, revision)
				elseif record and record.waiting then publish("blocked", "The replacement pane is still running.")
				else publish(nil, err) end
			end)
		end
		if not stopping or value ~= "stopped" then return publish(value, why) end
		local function saved(ok, err, _, _, revision)
			if ok and type(revision) == "number" then return publish("stopped", nil, revision) end
			publish("uncertain", err or "Simul could not save the proof that this agent stopped", nil, true)
		end
		local started, err = pcall(pane_store, "verified-stop", pane_proof(cmd), saved)
		if not started then saved(false, tostring(err)) end
	end
	owner_busy = cmd
	Window.protect_job(finish, function()
		if cmd.op == "scan" then window_inventory(cx, cmd.move, finish)
		elseif cmd.op == "places" and not standalone then places(cx, simul.keys.places(tern, name, cmd.move.from, cmd.move.to)); finish(true)
		elseif stopping then
			if receipt and receipt.phase == "done" then finish(receipt.value, receipt.why)
			elseif receipt and receipt.phase == "signaled" then wait_exit(cx, cmd.entry, clock(), finish)
			elseif receipt or cmd.op == "recover_agent" then finish("uncertain", "Simul cannot verify whether it stopped this pane")
			else save("intent"); stop_agent(cx, cmd, save, finish) end
		elseif cmd.op == "resume_agent" then resume_agent(cx, cmd, finish)
		elseif cmd.op == "manual_run" and not standalone then
			-- The person's explicit Stop action uses the run's ordinary control.
			finish(simul.runs.act(cx, { op = "stop", run = cmd.entry.id }))
		end
	end)()
end

local function windows(done)
	local cli = Inspect.cli(tern)
	if not cli then return done(nil, "The Tern CLI is missing") end
	process({ cli, "inspect", "--json" }, 5000, nil, Window.protect_job(done, function(result, fresh)
		json(result, function(info, err)
			local open = info and Pane.open_windows(info)
			if not open or next(open) == nil then return done(nil, err or controller() .. " cannot list every window", fresh) end
			local owners = {}
			for owner in open do owners[Pane.window_name(owner)] = true end
			done(owners, nil, fresh)
		end, fresh)
	end))
end

local function command(op, r, owners, entry, moved, prior, timeout, done)
	if not owns() then return done(nil, "The Simul window that runs this move changed") end
	local cmd = { op = op, move = { id = r.id, from = r.from, to = r.to, generation = r.generation, revision = r.revision,
		resume_request = r.resume_request }, owners = owners, token = token(),
		entry = entry, moved = moved, prior = prior, until_ms = clock() + timeout }
	if op == "resume_agent" and r.plan then cmd.omp_env = r.plan.omp_env end
	Kv.shared(tern, COMMAND, cmd)
	local wait_for
	wait_for = Window.protect_job(done, function(cx)
		local answers = {}
		for name in owners do
			local ok, result = pcall(tern.kv.get, owner_key(name))
			if not ok then return done(nil, tostring(result), cx) end
			if not result or result.token ~= cmd.token or result.phase ~= "done" then
				local checked, live = pcall(live_cmd, cmd)
				if not checked or not live then return done(nil, "The owning window did not verify its panes", cx) end
				tern.timer(100, wait_for)
				return
			end
			answers[name] = result
		end
		done(answers, nil, cx)
	end)
	tern.timer(100, wait_for)
end

local function scan(r, done)
	local lease = coordinator
	windows(Window.protect_job(done, function(owners, why)
		if lease ~= coordinator or not owns() then return done(nil, "The window that runs this move changed") end
		if not owners then return done(nil, why) end
		command("scan", r, owners, nil, nil, nil, 9000, Window.protect_job(done, function(answers, err, cx)
			if not answers then return done(nil, err) end
			local inv, known = { agents = {}, runs = {}, shells = {} }, {}
			for _, result in answers do
				if not result.value then return done(nil, result.why) end
				for _, field in { "agents", "runs", "shells" } do
					for _, row in result.value[field] do table.insert(inv[field], row) end
				end
				for _, pid in result.value.parked do known[pid] = true end
			end
			local seen
			if standalone then
				seen = {}
				for _, field in { "agents", "runs", "shells" } do
					for _, pane in inv[field] do seen[pane.pane] = true end
				end
			end
			for _, a in inv.agents do if a.pid then known[a.pid] = true end end
			-- Also cover a just-opened window, a kept window, and unowned omp
			-- processes. A missing native inventory is not an empty inventory.
			local function sample(now, retry)
				local before = tern.kv.get(Move.PROBE_JOBS) or {}
				procs(now, r.from, Window.protect_job(done, function(found, problem, fresh)
					if not found then return done(nil, problem) end
					local after = tern.kv.get(Move.PROBE_JOBS) or {}
					inv.blocker, inv.probe = Window.project_processes(found, known, before, after, tern.plugin.dir .. "/tools/probe.sh")
					inv.blocker = inv.blocker or inv.pane_blocker
					-- A probe can vanish just as its job record is cleared.
					-- Check again before showing a blocker that would stay on the sheet.
					if inv.blocker and retry and fresh then return sample(fresh, false) end
					done(inv)
				end))
			end
			if not standalone then return sample(cx, true) end
			pane_store("inventory", nil, function(ok, reason, observed, _, _, fresh)
				if not ok or not fresh then return done(nil, reason or "Spheres cannot verify the host's panes") end
				inv.pane_blocker = Window.unverified_panes(observed, seen, r.from, r.to, r.aliases)
				sample(fresh, true)
			end)
		end))
	end))
end

function Window.resume_route(open, current, entry)
	return if open[entry.owner] then entry.owner else current
end

local function pane_job(op, r, entry, moved, prior, done)
	local stopping = op == "stop_agent" or op == "recover_agent"
	local function run(owner)
		command(op, r, { [owner] = true }, entry, moved, prior, if stopping then 45000 else 24000, function(answers, err)
			if not answers then return done(if stopping then "uncertain" else nil, err) end
			local result = answers[owner]
			done(result.value, result.why, result.revision, result.token)
		end)
	end
	if op == "resume_agent" then
		return windows(function(open, why)
			if not open then return done("blocked", why or "Tern cannot list its windows.") end
			run(Window.resume_route(open, window_name, entry))
		end)
	end
	run(entry.owner)
end

local ROOT_ID = [==[
set -eu
[ -d "$1/." ] && [ ! -L "$1" ] || exit 2
if [ "$(uname -s)" = Darwin ]; then
  /usr/bin/stat -f '%d:%i' "$1"
else
  stat -c '%d:%i' "$1"
fi
]==]

local function shells_done(r)
	local inv = tern.kv.get(INVENTORY) or {}
	local by_window = {}
	for _, shell in r.shells do
		local current = inv[shell.owner]
		if not current or clock() - current.at > 10000 then return false end
		local left = by_window[shell.owner]
		if not left then
			left = {}
			for _, seen in current.shells or {} do if under(seen.cwd, r.from) then left[seen.pane] = true end end
			by_window[shell.owner] = left
		end
		if left[shell.pane] then return false end
	end
	return true
end

function Window.resolve_destination(io, reg, from, done)
	local paths, cache = {}, SphereStore.path_cache()
	for path in reg.placements do table.insert(paths, path) end
	SphereStore.refresh_paths(io, cache, paths, false, nil, nil, Window.protect_job(done, function()
		local canonical = Spheres.canonical(reg, function(path)
			local real = cache.values[path]
			return if type(real) == "string" then canon(real) else nil
		end)
		local placement = canonical.placements[canon(from)]
		for _, sphere in reg.spheres do
			if sphere.name ~= placement then continue end
			-- The configured home and the physical checkout basename form the
			-- destination, exactly as they do on the page.
			local home = Spheres.projects_folder(sphere, reg.home)
			if not home or under(from, home) or under(home, from) then break end
			return done({ from = from, to = home .. "/" .. from:match("[^/]+$"), sphere = sphere.name, home = home })
		end
		done(nil, "The project no longer offers a folder move")
	end))
end

local function current_destination(r, done)
	local conf = SphereStore.paths(tern.getenv, tern.fs)
	if not conf then return done(nil, "Simul cannot find the spheres file") end
	local io = SphereStore.io()
	SphereStore.read_latest(io, conf.spheres_file, Window.protect_job(done, function(text, why)
		if why then return done(nil, "Simul cannot read the sphere placement") end
		local reg = Spheres.read(text, tern.getenv("HOME"))
		if not reg.present then return done(nil, "Simul cannot read the sphere placement") end
		Window.resolve_destination(io, reg, r.from, done)
	end))
end

pane_store = function(op, record, done)
	local stop = op == "verified-stop" or op == "claim-resume" or op == "verified-resume"
	if not stop and not owns() then return done(false, "The Simul window that runs this move changed") end
	local request_key = if stop then Move.STOP_REQUEST else Move.PANES_REQUEST
	local reply_key = if stop then Move.STOP_REPLY else Move.PANES_REPLY
	local request = { token = token(), op = op }
	if record then
		request.id, request.revision = record.id, record.revision
		if op == "checkpoint" or op == "retry-resume" or stop then request.record = record end
	end
	Kv.shared(tern, request_key, request)
	local deadline = clock() + 12000
	-- "discover" runs at each window load and leaves the host to its own poll:
	-- Tern 1.0.2 crashes the window when a plugin reloads while another one has
	-- a message to the host open, and a release reloads them in quick succession.
	local wake = not standalone and op ~= "discover"
	local poll
	poll = Window.protect_job(done, function(cx)
		if not stop and not owns() then return done(false, "The window that runs this move changed") end
		local reply = tern.kv.get(reply_key)
		if reply and reply.token == request.token then return done(reply.ok, reply.why, reply.record, reply.stale, reply.revision, cx) end
		if clock() > deadline then return done(false, "Simul did not get the move record from the host") end
		tern.timer(200, poll)
		if wake then
			wake = false
			simul.messages.panes(cx, request.token)
		end
	end)
	tern.timer(0, poll)
end

local io = {
	load = function() return tern.kv.get(Move.KEY) end,
	save = function(view) if owns() then Kv.shared(tern, Move.KEY, view) end end,
	discover = function(done) pane_store("discover", nil, done) end,
	checkpoint = function(record, done) pane_store("checkpoint", record, done) end,
	retire = function(record, done) pane_store("retire", record, done) end,
	owns = owns,
	retry_resume = function(record, done) pane_store("retry-resume", record, done) end,
	request_api = tern,
	cancelled = function(generation)
		return tern.kv.get(Move.CANCEL .. generation) == true
	end,
	ack_cancel = function(generation) Kv.shared(tern, Move.CANCEL .. generation, nil) end,
	offer = function(r, done)
		current_destination(r, Window.protect_job(done, function(context, why)
			if not context then return done(nil, why) end
			local live_projects = r.owner and tern.kv.get(Move.PROJECTS .. r.owner)
			if r.owner and (not live_projects or os.time() - (live_projects.at or 0) > 20) then
				return done(nil, "Simul cannot verify the current project list")
			end
			local project
			for _, row in live_projects and live_projects.rows or {} do
				if canon(row.cwd) ~= canon(r.from) then continue end
				if row.name == r.project then project = row.name; break end
				if not project or row.name < project then project = row.name end
			end
			context.project = project or r.project
			context.projects = (live_projects and live_projects.projects) or r.projects
			context.project_rows = (live_projects and live_projects.rows) or r.project_rows
			context.costs = if live_projects then live_projects.costs or {} else r.costs
			if not standalone then context.key_image = simul.keys.capture(tern, context) end
			return done(context)
		end))
	end,
	destination = current_destination,
	runs_changed = function(r)
		if standalone then return false end
		local owners = {}
		for _, run in r.runs do
			local owner = owners[run.owner]
			if not owner then
				local value = tern.kv.get(simul.contracts.runs_key(run.owner))
				owner = {}
				for _, row in value and value.runs or {} do
					if row.status == "running" or row.status == "starting" then owner[row.id] = true end
				end
				owners[run.owner] = owner
			end
			if not owner[run.id] then return true end
		end
		return false
	end,
	now = clock, id = token, hash = function(text) return tern.sha256(text) end,
	scan = scan,
	rescan = function(r, done)
		scan(r, function(inv, why)
			if not inv then return done(false, why) end
			if inv.blocker or #inv.agents > 0 or #inv.runs > 0 then return done(false, inv.blocker or "An agent or run started before omp mv") end
			if inv.probe then return done(false, "A project check still runs in the folder") end
			done(true)
		end)
	end,
	fenced = function(r)
		local fence = tern.kv.get(Window.FENCE)
		if not fence or fence.id ~= r.id then return false end
		return fence.ready == true, fence.error
	end,
	-- `progress(steps)` gets each check the CLI reports (bin/simul --progress),
	-- read from a file in the plugin's data every 250 ms while the plan runs.
	plan = function(r, progress, done)
		local args = { "--from", r.from, "--to", r.to, "--sphere", r.sphere, "--projects-folder", r.home, "--projects", "-" }
		if r.search_ms then table.insert(args, "--search-ms"); table.insert(args, tostring(r.search_ms)) end
		local data = tern.plugin.data
		local listed, names = pcall(tern.fs.list, data)
		if listed then
			-- A plan that ran when a window reloaded leaves its file behind.
			for _, name in names do
				if string.match(name, "^move%-progress%-") then pcall(tern.fs.remove, data .. "/" .. name) end
			end
		end
		local file = if progress then data .. "/move-progress-" .. token() .. ".json" else nil
		local running, last = file ~= nil, nil
		local function look()
			if not running then return end
			local read, text = pcall(tern.fs.read, file, 4096)
			if read and text ~= last then
				last = text
				local decoded, steps = pcall(tern.json.decode, text)
				if decoded and type(steps) == "table" then pcall(progress, steps) end
			end
			tern.timer(250, look)
		end
		if file then
			table.insert(args, "--progress"); table.insert(args, file)
			tern.timer(250, look)
		end
		move_job("plan", args, tern.json.encode(tern.json.array(Kv.shallow(r.projects or {}))), 30000, function(...)
			running = false
			if file then pcall(tern.fs.remove, file) end
			done(...)
		end)
	end,
	adoption_status = function(id, done)
		kit_job({ "recover", id, "--status", "--json" }, done)
	end,
	kit_adoption = function(entry, choice, project, done)
		local args
		if entry.phase == "undoing" then args = { "recover", entry.id, "finish" }
		elseif entry.phase == "pending" then args = { "recover", entry.id, if choice == "undo" then "put-back" else "finish" }
		elseif choice == "undo" then args = { "undo", entry.id }
		else args = { "done", entry.id, "--project", project } end
		for _, arg in { "--request", entry.request_token, "--yes", "--json", "--view" } do table.insert(args, arg) end
		kit_job(args, done)
	end,
	status = function(r, done) move_job("status", { "--exec-id", r.id }, nil, 3000, done) end,
	seal = function(r, done) move_job("seal", { "--exec-id", r.id }, nil, 3000, done) end,
	recover = function(r, confirmation, done)
		local args = { "--exec-id", r.id }
		if confirmation then table.insert(args, "--confirm"); table.insert(args, confirmation) end
		if r.request_token then table.insert(args, "--request"); table.insert(args, r.request_token) end
		move_job("recover", args, nil, provider_job_ms(r, 120000), done)
	end,
	preflight = function(r, done)
		move_job("status", { "--exec-id", r.id }, nil, 3000, function(status, err)
			if not status then return done(false, err or "Simul cannot check the moves lock") end
			if status.live then return done(false, "Another move already holds the moves lock") end
			done(status.journal == nil, "The execution id already has a journal")
		end)
	end,
	apply = function(r, done)
		move_job("apply", { "--exec-id", r.id, "--sphere", r.sphere, "--projects-folder", r.home, "--plan", "-" },
			r.plan_json, provider_job_ms(r, 240000), done)
	end,
	retry = function(r, change, done)
		move_job("apply", { "--exec-id", r.id, "--only", change, "--request", r.request_token }, nil, 50000, done)
	end,
	check = function(r, done)
		move_job("check", { "--exec-id", r.id }, nil, 10000, Window.protect_job(done, function(result, why)
			done(result, why, result and r.shells ~= nil and shells_done(r))
		end))
	end,
	prove = function(r, moved, done)
		local identity = r.plan.source
		if not identity then return done(false, "The folder's original identity is missing") end
		local source = if moved then r.plan.to else r.plan.from
		process({ "/bin/sh", "-c", ROOT_ID, "sh", source }, 3000, nil, function(result)
			local value = result.stdout:match("^%s*(%d+:%d+)%s*$")
			done(result.status == 0 and value == identity.dev .. ":" .. identity.ino,
				"Simul cannot verify the original folder at " .. source)
		end)
	end,
	stop_agent = function(r, entry, done) pane_job("stop_agent", r, entry, nil, nil, done) end,
	manual_stop = function(r, entry, done) pane_job("manual_run", r, entry, nil, nil, done) end,
	resume_agent = function(r, entry, moved, prior, done) pane_job("resume_agent", r, entry, moved, prior, done) end,
	recover_stop = function(r, entry, done)
		pane_store("discover", nil, function(ok, why, record)
			if not ok then return done("uncertain", why) end
			if not record or record.id ~= r.id then return done("uncertain", "Simul cannot read the stop record for this move") end
			for _, saved in record.agents do
				if saved.pane == entry.pane and saved.owner == entry.owner and saved.pid == entry.pid
					and saved.started == entry.started and saved.session == entry.session and saved.file == entry.file
					and saved.stop == "stopped" then return done("stopped", nil, record.revision) end
			end
			local was = Window.stop_receipt(tern, r.id, entry)
			if was and was.phase == "signaled" then return pane_job("recover_agent", r, entry, nil, nil, done) end
			if was and was.phase == "done" and was.value == "refused" then return done("refused", was.why) end
			done("uncertain", "Simul cannot verify that it stopped this pane")
		end)
	end,
	keys = function(r, done)
		if standalone then return done(require("./move_keys").kit(tern, r)) end
		local issues = simul.keys.apply(tern, r)
		local lease = coordinator
		windows(Window.protect_job(done, function(owners, why)
			if lease ~= coordinator or not owns() then return done(issues) end
			if not owners then table.insert(issues, { id = "places", why = why, file = r.to }); return done(issues) end
			command("places", r, owners, nil, nil, nil, 8000, function(answers, err)
				if not answers then
					table.insert(issues, { id = "places", why = err, file = r.to })
				else
					for name, answer in answers do
						if answer.value == true then continue end
						table.insert(issues, { id = "places:" .. name, why = answer.why or "Simul could not update the places in a window", file = r.to })
					end
				end
				done(issues)
			end)
		end))
	end,
	finished = function(r) if not standalone then simul.keys.request_probes(tern, r) end end,
	release = function(r)
		for _, entry in r.agents do Kv.shared(tern, Window.stop_key(r.id, entry), nil) end
	end,
}

function Window.tick(cx, places)
	if tern.runtime.os == "windows" or tern.getenv("SIMUL_FIXTURE") == "1" then return end
	if not window_name then
		Kv.fence(tern, Move.KEY, owns)
		Kv.fence(tern, COMMAND, owns)
		Kv.fence(tern, Move.PANES_REQUEST, owns)
	end
	if not standalone and not simul then
		simul = { keys = require("./move_keys"), messages = require("./move_messages"), runs = require("./runs"),
			restart = require("./restart"), contracts = require("./contracts") }
	end
	local name = Pane.window_name(cx:window_key())
	window_name = name
	if clock() - second >= 5000 then
		second = clock()
		local inventory = tern.kv.get(INVENTORY) or {}
		local agents, shells = rows(cx)
		inventory[name] = { at = clock(), seen_s = os.time(), agents = agents, shells = shells }
		Kv.shared(tern, INVENTORY, inventory)
	end
	if owns() then
		if tern.kv.get(LEADER) ~= name then Kv.shared(tern, LEADER, name) end
		if not coordinator then
			if tern.kv.get(COMMAND) then Kv.shared(tern, COMMAND, nil) end
			local owned = table.clone(io)
			if standalone then owned.controller = "Spheres" end
			local instance
			owned.owns = function() return coordinator == instance and owns() end
			instance = Move.new(owned)
			coordinator = instance
		end
		coordinator.tick()
	else
		coordinator = nil
	end
	owner_tick(cx, tern.kv.get(COMMAND), name, places)
end

-- Daemon inventory catches kept, parked and just-opened panes that no
-- participating window could identify. Report them instead of guessing.
function Window.unverified_panes(observed, seen, from, to, aliases)
	if type(observed) ~= "table" then return "Spheres cannot verify the host's panes" end
	local missing = {}
	for _, pane in observed do
		if pane.state == "exited" or seen[pane.pane] then continue end
		if pane.kind and pane.kind ~= "terminal" and pane.kind ~= "agent" then continue end
		local relevant = not pane.cwd or pane.cwd == "" or under(pane.cwd, from) or under(pane.cwd, to)
		if not relevant then
			for alias in aliases or {} do if under(pane.cwd, alias) then relevant = true; break end end
		end
		if relevant then
			table.insert(missing, tostring(pane.pane))
		end
	end
	if #missing == 0 then return nil end
	table.sort(missing)
	return "Spheres cannot stop unverified Tern panes: " .. table.concat(missing, ", ")
end

function Window.install()
	if tern.runtime.os == "ios" or tern.runtime.os == "windows" then return end
	standalone = true
	local generation = 0
	local function start()
		generation += 1
		local entered = generation
		local function tick(cx)
			if generation ~= entered then return end
			tern.timer(200, tick)
			if not cx then return end
			Kv.check(tern)
			local view, fence = tern.kv.get(Move.KEY) or {}, tern.kv.get(Window.FENCE)
			if view.sheet or view.active or (fence and fence.controller == "Spheres") or Requests.waiting(tern) then
				Window.tick(cx)
			end
		end
		tern.timer(200, tick)
	end
	tern.on("budget", function(event) if event.state == "resumed" and event.hook == "timer" then start() end end)
	start()
end

function Window.fenced_pane(cx, pane)
	local active = Move.active_fence()
	if not active then return false end
	local seen = cx.session:pane(pane)
	if seen and (under(seen.cwd, active.from) or under(seen.cwd, active.to)) then return true end
	for _, agent in active.agents do if agent.pane == pane then return true end end
	return false
end

return Window
