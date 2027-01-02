-- Pane restart mechanics shared by ordinary restarts and folder moves.
local Simul = require("./simul")
local Kv = require("./kv")
local Moves = require("./moves")
local Feed = require("./feed")
local Restart = {}

local TIMEOUT_MS = 70000

function Restart.plan(cli, launch, pane, bin)
	if not cli or not launch then return nil end
	if launch.shell then
		local line = Simul.restart_line(launch, bin)
		if line then return { "/bin/sh", "-c", Restart.SHELL, "sh", cli, tostring(pane), tostring(launch.pid), launch.file, line } end
	else
		local command = Simul.restart_command(launch, bin)
		if command then
			local argv = { "/bin/sh", "-c", Restart.DIRECT, "sh", cli, tostring(pane), tostring(launch.pid), launch.file, launch.cwd }
			table.move(command, 1, #command, #argv + 1, argv)
			return argv
		end
	end
	return nil
end

-- Changes a shared key; raises when it cannot be read or written, so the
-- callers below fail as a whole and write nothing built on an empty value.
local function change(api, key, put)
	local stored, why = Kv.change(api, key, put)
	if not stored then error(why, 0) end
end

function Restart.record_move(old, new, session, api)
	if new == old then return end
	api = api or tern
	change(api, Moves.KEY, function(stored) return Moves.record(stored, old, new, os.time(), session) end)
end

local function forget(api, pane, key)
	change(api, key, function(raw)
		local marks = Simul.restarts(raw)
		if not marks[tostring(pane)] then return Kv.KEEP end
		marks[tostring(pane)] = nil
		return marks
	end)
end

-- The host's last poll can predate a turn, even when the window has just
-- polled. Read this session's file directly. On /resume the old file goes
-- away before Tern necessarily knows the new name.
local function current_feed(api, pane, launch, now)
	local session = Feed.session_id(launch.file)
	local value = if session then Feed.read_file(api, session) else nil
	-- An earlier process can leave a fresh file even for this session.
	if not Feed.fresh(value, now) or (type(value.pid) == "number" and value.pid > 0 and value.pid ~= launch.pid) then
		value = require("./send_guard").by_pane(api, pane, now, true, launch.pid)
	end
	if not value then return nil, false end
	if value.schema ~= 1 or value.writer ~= "tern-radar-feed" or value.session_id ~= session
		or value.pid ~= launch.pid or (value.pane ~= nil and value.pane ~= pane)
		or (value.session_file ~= nil and value.session_file ~= launch.file) then
		return nil, true
	end
	return value, false
end

local function pending(value)
	if value.compacting or value.retrying then return true end
	local run = value.run
	if run and (run.will_continue or (run.started_at and (not run.ended_at or run.ended_at < run.started_at))) then return true end
	-- A blank session starts with turn.working too, but has no prompt.
	local turn = value.turn
	if turn and turn.working and (turn.started_at or turn.last) then return true end
	for _, send in value.sends or {} do
		if send.state == "held" then return true end
	end
	for _, command in value.compactions or value.handoffs or {} do
		if command.state == "waiting" or command.state == "running" then return true end
	end
	return false
end

-- The launch and the state belong to the reviewed target, not a newer poll.
-- The CLI has checked the foreground pid. Older Tern rows omit pid and file.
function Restart.check(api, agent, fresh, named, listed)
	local launch, pane = agent.launch, agent.pane
	if not fresh or not launch or not launch.file then return "unknown" end
	if fresh.cwd ~= agent.cwd or fresh.session ~= agent.session
		-- Tern's row has the pane's own program: the shell, for an omp started in one.
		or (fresh.pid ~= nil and fresh.pid ~= (launch.shell or launch.pid))
		or (agent.omp_session_file ~= nil and agent.omp_session_file ~= launch.file)
		or ((agent.omp_session_file or fresh.omp_session_file or fresh.pid) and fresh.omp_session_file ~= launch.file) then return "changed" end
	local now = os.time()
	local feed, changed = current_feed(api, pane, launch, now)
	if changed then return "changed" end
	local state = fresh.state
	if agent.state == "idle" then
		if fresh.progressing or require("./handoffs").running(pane) then return "busy" end
		if feed and (feed.state ~= "idle" or pending(feed)) then return "busy" end
		-- Only an already established refusal can correct Tern here. A
		-- previously idle row alone says nothing about a new working spell.
		if state == "working" and feed and Feed.unstarted(pane) then
			state = Feed.settle(pane, feed, state, now)
		end
		if state ~= "idle" then return "busy" end
	elseif not agent.undrawn or state ~= agent.state or (feed and Feed.state(feed, nil, now) ~= state) then
		return "changed"
	end
	if feed and feed.turn and agent.turn_started and feed.turn.started_at and feed.turn.started_at ~= agent.turn_started then
		return "changed"
	end
	local stops = if feed then Feed.stops(feed, now, pane) else listed and listed.stops
	return if stops and stops ~= named then "work" else "idle"
end

-- Leave the lock in the shell while the window makes the final check.
local function run_feed(api, argv, target, read_agent, done)
	table.insert(argv, 5, "--check-idle")
	local child, timer
	local timed_out, stdout = false, ""
	child = api.process.spawn(argv, {
		stdout = function(line, cx)
			if line ~= "check-idle" then
				stdout = line
				return
			end
			local ok, state = false, nil
			if cx then ok, state = pcall(read_agent, cx, target.pane, target) end
			child:write(if ok and state then state .. "\n" else "unknown\n")
			child:close_stdin()
		end,
		exit = function(result, cx)
			timer:cancel()
			done({ status = result.status, timed_out = timed_out, stdout = stdout, stderr = result.stderr }, cx)
		end,
	})
	timer = api.timer(TIMEOUT_MS, function()
		timed_out = true
		child:kill("kill")
	end)
end

function Restart.normal(cx, targets, opts)
	local api = opts.api or tern
	-- This loop counts as one pending restart: `finish` ends once, after all.
	local done, failed, panes, pending, latest = {}, {}, {}, 1, nil
	local function finish(next_cx)
		if pending > 0 then return end
		pcall(Kv.shared, api, opts.versions_key, os.time())
		local text, detail = Simul.restart_notice(done, failed, latest, opts.toast)
		if #failed > 0 then api.log.warn("simul restart", text, detail or "") end
		-- `quiet`: the caller says how it ended.
		if text and next_cx and not opts.quiet then next_cx:toast(if #failed == 0 then "success" else "error", text, detail) end
		if opts.done then opts.done(#done > 0, if detail then Simul.clip(detail, 200) else nil, next_cx, panes) end
	end
	for _, agent in targets do
		latest = latest or agent.latest
		local pane, launch, name = agent.pane, agent.launch, agent.name
		local checked, moving = pcall(opts.fence, agent.cwd, pane)
		local blocker = if not checked then "Simul cannot check whether its folder is moving"
			elseif moving then "its folder is moving" else Simul.restart_blocker(agent)
		local argv = if opts.locals == nil or opts.locals[pane] then Restart.plan(opts.cli, launch, pane, opts.bin) else nil
		local reason = blocker or (if opts.restarting[pane] then "already restarting" elseif not argv then "the host half has not found the Tern CLI for this pane" else nil)
		if reason then table.insert(failed, { name = name, reason = reason }); continue end
		pcall(change, api, opts.key, function(raw)
			local marks = Simul.restarts(raw)
			local mark = Simul.restart_mark(agent, os.time())
			mark.split = if not launch.shell then true else nil
			marks[tostring(pane)] = mark
			return marks
		end)
		opts.restarting[pane] = true
		pending += 1
		local function result_of(result, next_cx)
			pending -= 1
			opts.restarting[pane] = nil
			if result.status == 0 then
				table.insert(done, name)
				local new = if not launch.shell then tonumber(string.match(result.stdout, "%d+")) else nil
				table.insert(panes, new or pane)
				local marked, why = pcall(function()
					if new and new ~= pane then Restart.record_move(pane, new, Feed.session_id(launch.file), api) end
					local read, raw = Kv.fresh(api, opts.key)
					if not read then error(raw, 0) end
					local mark, carried = Simul.restarts(raw)[tostring(pane)], false
					if new and new ~= pane then
						local stored, unread = Kv.change(api, opts.since_key, function(since)
							local spells = Simul.move_spell(Simul.since(since), pane, new, mark, os.time())
							if not spells then return Kv.KEEP end
							carried = true
							return spells
						end)
						-- The new pane's mark below then carries the restart.
						if not stored then carried = false; api.log.warn("simul restart bookkeeping", tostring(unread)) end
					end
					if mark then
						change(api, opts.key, function(now_raw)
							local held = Simul.restarts(now_raw)
							local current = held[tostring(pane)]
							if not current then return Kv.KEEP end
							current.done = os.time()
							if new and not carried then
								local moved = Kv.shallow(current)
								moved.done, moved.from = nil, if new ~= pane then pane else nil
								held[tostring(new)] = moved
							end
							return held
						end)
					end
				end)
				if not marked then api.log.warn("simul restart bookkeeping", tostring(why)) end
			else
				table.insert(failed, { name = name, reason = Simul.restart_reason(result.status, result.timed_out, result.stderr or "", TIMEOUT_MS // 1000) })
				pcall(forget, api, pane, opts.key)
			end
			finish(next_cx)
		end
		local started, err = pcall(function()
			if opts.read_agent then
				run_feed(api, argv, agent, opts.read_agent, result_of)
			else
				api.process.run(argv, { timeout_ms = TIMEOUT_MS }, result_of)
			end
		end)
		if not started then
			pending -= 1
			opts.restarting[pane] = nil
			table.insert(failed, { name = name, reason = "cannot run /bin/sh: " .. tostring(err) })
			pcall(forget, api, pane, opts.key)
		end
	end
	pending -= 1
	finish(cx)
end

-- Enter or a successful split only acknowledges launch. A shell can keep
-- showing its old agent. A split can finish out of order, so pair the new
-- pane with its reviewed session, not the position in the receipt.
function Restart.returned(roster, now, targets, panes)
	local waiting = roster.restart_returns
	if targets and #panes > 0 then
		waiting = waiting or {}
		local own, sessions = {}, {}
		for _, target in targets do
			local id = target.identity
			own[target.pane] = id
			if id.restart_session and id.restart_pid then sessions[id.restart_session] = id.restart_pid end
		end
		for _, pane in panes do
			waiting[pane] = { at = now, own = own[pane], sessions = sessions }
		end
	end
	if not waiting then return false end
	for pane, mark in waiting do
		if now - mark.at > 120000 then waiting[pane] = nil end
	end
	local lit = false
	if roster.list then
		for _, row in roster.list.agents do
			local mark, omp = waiting[row.pane], row.omp
			if not mark or not omp or not omp.pid or not omp.session or row.undrawn
				or (row.state ~= "idle" and row.state ~= "working" and row.state ~= "waiting_input") then continue end
			local old = if mark.own then mark.own.restart_pid else mark.sessions[omp.session]
			if old == omp.pid then continue end
			-- A different agent took the pane. A later /resume there is
			-- not the launch this receipt named.
			waiting[row.pane] = nil
			if old and (not mark.own or mark.own.restart_session == omp.session)
				and (not row.exact_session or row.exact_session == omp.session) then
				roster.arrived_at[row.pane] = now
				lit = true
			end
		end
	end
	roster.restart_returns = if next(waiting) then waiting else nil
	return lit
end

Restart.stop = require("./move_panes").stop
Restart.resume = require("./move_panes").resume

-- One restart, in the pane's shell. Arguments: the Tern CLI, the id
-- of the pane, omp's pid, its session file and the line to type. It checks that
-- omp is still the pane's foreground program, stops it with SIGTERM (omp
-- restores the terminal and exits), lets the pane go quiet, clears the
-- shell's line with Ctrl-C, then types the line and Enter. The Ctrl-C is for an
-- omp Tern no longer draws: Tern's answers to its last frames ("unknown
-- surface") reach the shell as typed text once omp exits, and zsh reads
-- their ESC _ as insert-last-word, which left a broken line with an open quote
-- (sandbox, 2026-11-04). At an empty prompt it only draws a new one. A failure
-- prints its reason on stderr; one after omp stopped (exits 6 to 8) says so and
-- where to resume it.
Restart.SHELL = [==[
PATH=/usr/bin:/bin
check_idle=; if [ "$1" = --check-idle ]; then check_idle=1; shift; fi
cli=$1; pane=$2; pid=$3; file=$4; line=$5
[ -f "$file" ] || { echo "its session file is gone" >&2; exit 2; }
fg=$("$cli" process "$pane" --json 2>/dev/null | tr -d '\n ')
case $fg in
  *"\"foreground\":{\"pid\":$pid,"*) ;;
  *) echo "omp is no longer the pane's foreground program" >&2; exit 3 ;;
esac
if [ -n "$check_idle" ]; then
  printf '%s\n' check-idle
  read -r state || state=
  case $state in
    idle) ;;
    busy) echo "it started working" >&2; exit 13 ;;
    work) echo "its background work changed" >&2; exit 13 ;;
    changed) echo "its agent or session changed" >&2; exit 13 ;;
    *) echo "Simul cannot check whether it is still idle" >&2; exit 13 ;;
  esac
fi
kill -TERM "$pid" 2>/dev/null || { echo "cannot stop omp" >&2; exit 4; }
i=0
while kill -0 "$pid" 2>/dev/null; do
  i=$((i + 1))
  if [ "$i" -ge 150 ]; then echo "omp did not exit within 15 s" >&2; exit 5; fi
  sleep 0.1
done
"$cli" wait "$pane" --until idle=300 --timeout 5 >/dev/null 2>&1 || true
"$cli" send "$pane" keys ctrl+c >/dev/null 2>&1 || { echo "omp stopped but the shell's line was not cleared; resume it from its project's past sessions" >&2; exit 8; }
"$cli" wait "$pane" --until idle=200 --timeout 3 >/dev/null 2>&1 || true
"$cli" send "$pane" text "$line" >/dev/null 2>&1 || { echo "omp stopped but nothing was typed in its pane; resume it from its project's past sessions" >&2; exit 6; }
"$cli" send "$pane" keys enter >/dev/null 2>&1 || { echo "omp stopped but Enter was not pressed in its pane; press it there" >&2; exit 7; }
]==]
-- One restart of an omp that is its pane's own program: no shell is left to
-- type into, so a new pane takes its place. Arguments: the Tern CLI, the
-- id of the pane, omp's pid, its session file, its directory, then the
-- command (`simul.restart_command`). It checks omp as above, takes the layout
-- lock, keeps the pane open (so its tab stays), stops omp, splits a pane
-- beside it that runs the command, then closes the old pane, which leaves the
-- new one in its place. Two such moves at once put a new pane in the wrong tab
-- or in none, so the whole move runs one restart at a time, with a pause for
-- the window to apply it. The lock is a flock(2) on a file in this user's own
-- state folder (`$XDG_STATE_HOME/simul/restart`, mode 700, never cleaned the
-- way temporary files are), taken on the script's descriptor 9: every program
-- the script starts shares it, so the kernel frees it only when the script and
-- its last `tern` call are gone, killed or not. No lock is left over, and none
-- is taken from a restart that still runs, however long. perl takes the lock
-- (lockf(1) needs macOS 15). The lock comes before the SIGTERM: a lock that
-- cannot be taken (exit 11, 12)
-- leaves omp running. A failure after omp stopped (exit 9) says so and where
-- to resume it. It prints the id of the new pane (what `tern split` prints),
-- so the restart's mark can follow the agent there.
Restart.DIRECT = [==[
PATH=/usr/bin:/bin
umask 077
check_idle=; if [ "$1" = --check-idle ]; then check_idle=1; shift; fi
cli=$1; pane=$2; pid=$3; file=$4; cwd=$5; shift 5
[ -f "$file" ] || { echo "its session file is gone" >&2; exit 2; }
fg=$("$cli" process "$pane" --json 2>/dev/null | tr -d '\n ')
case $fg in
  *"\"foreground\":{\"pid\":$pid,"*) ;;
  *) echo "omp is no longer the pane's foreground program" >&2; exit 3 ;;
esac
uid=$(id -u)
state=${XDG_STATE_HOME:-}
[ -n "$state" ] || state=${HOME:-}/.local/state
dir=$state/simul/restart
mkdir -p -m 700 "$dir" 2>/dev/null
[ -n "$(find "$dir" -prune -type d -user "$uid" -perm 700 2>/dev/null)" ] || { echo "no folder of its own for the restart lock; omp still runs" >&2; exit 12; }
lock=$dir/layout.flock
[ ! -e "$lock" ] || [ -f "$lock" ] || { echo "the restart lock is not a file; omp still runs" >&2; exit 12; }
exec 9>>"$lock" || { echo "cannot open the restart lock; omp still runs" >&2; exit 12; }
perl -MFcntl=:flock -MErrno=EWOULDBLOCK -e 'open(my $f, ">&=", 9) or exit 2; for (1 .. 300) { exit 0 if flock($f, LOCK_EX | LOCK_NB); exit 2 unless $!{EWOULDBLOCK}; select(undef, undef, undef, 0.1) } exit 3'
case $? in
  0) ;;
  3) echo "another restart held the pane layout for 30 s; omp still runs" >&2; exit 11 ;;
  *) echo "cannot take the restart lock; omp still runs" >&2; exit 12 ;;
esac
"$cli" process "$pane" --json 2>/dev/null | tr -d '\n ' | grep -q "\"foreground\":{\"pid\":$pid," || { echo "omp is no longer the pane's foreground program; omp still runs" >&2; exit 3; }
"$cli" keep-open "$pane" on >/dev/null 2>&1 || { echo "cannot keep its pane open" >&2; exit 8; }
if [ -n "$check_idle" ]; then
  printf '%s\n' check-idle
  read -r state || state=
  if [ "$state" != idle ]; then
    "$cli" keep-open "$pane" off >/dev/null 2>&1
    if [ "$state" = busy ]; then echo "it started working" >&2
    elif [ "$state" = work ]; then echo "its background work changed" >&2
    elif [ "$state" = changed ]; then echo "its agent or session changed" >&2
    else echo "Simul cannot check whether it is still idle" >&2; fi
    exit 13
  fi
fi
kill -TERM "$pid" 2>/dev/null || { "$cli" keep-open "$pane" off >/dev/null 2>&1; echo "cannot stop omp" >&2; exit 4; }
i=0
while kill -0 "$pid" 2>/dev/null; do
  i=$((i + 1))
  if [ "$i" -ge 150 ]; then "$cli" keep-open "$pane" off >/dev/null 2>&1; echo "omp did not exit within 15 s" >&2; exit 5; fi
  sleep 0.1
done
if [ -n "$cwd" ]; then
  new=$("$cli" split "$pane" right --cwd "$cwd" -- "$@") || { echo "omp stopped but did not start in a new pane; resume it from its project's past sessions" >&2; exit 9; }
else
  new=$("$cli" split "$pane" right -- "$@") || { echo "omp stopped but did not start in a new pane; resume it from its project's past sessions" >&2; exit 9; }
fi
"$cli" close "$pane" >/dev/null 2>&1 || { echo "omp runs again in a new pane, but the old one did not close" >&2; exit 10; }
sleep 0.5
printf '%s\n' "$new"
]==]

return Restart
