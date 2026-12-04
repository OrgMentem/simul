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

function Restart.record_move(old, new, session, api)
	if new == old then return end
	api = api or tern
	local stored = api.kv.get(Moves.KEY)
	Kv.shared(api, Moves.KEY, Moves.record(stored, old, new, os.time(), session))
end

local function forget(api, pane, key)
	local marks = Simul.restarts(api.kv.get(key))
	if marks[tostring(pane)] then
		marks[tostring(pane)] = nil
		Kv.shared(api, key, marks)
	end
end

-- Keep the lock in the shell while the window reads the same live agent
-- state it checked when the user confirmed the feed restart.
local function run_feed(api, argv, pane, read_agent, done)
	table.insert(argv, 5, "--check-idle")
	local child, timer
	local timed_out, stdout = false, ""
	child = api.process.spawn(argv, {
		stdout = function(line, cx)
			if line ~= "check-idle" then
				stdout = line
				return
			end
			local ok, agent = false, nil
			if cx then ok, agent = pcall(read_agent, cx, pane) end
			child:write(if not ok or not agent then "unknown\n" elseif agent.state == "idle" then "idle\n" else "busy\n")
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
	local done, failed, pending, latest = {}, {}, 0, nil
	local function finish(next_cx)
		if pending > 0 then return end
		pcall(Kv.shared, api, opts.versions_key, os.time())
		local text, detail = Simul.restart_notice(done, failed, latest, opts.toast)
		if not text then return end
		if #failed > 0 then api.log.warn("simul restart", text, detail or "") end
		if next_cx then next_cx:toast(if #failed == 0 then "success" else "error", text, detail) end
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
		pcall(function()
			local marks = Simul.restarts(api.kv.get(opts.key))
			marks[tostring(pane)] = Simul.restart_mark(agent, os.time())
			Kv.shared(api, opts.key, marks)
		end)
		opts.restarting[pane] = true
		pending += 1
		local function result_of(result, next_cx)
			pending -= 1
			opts.restarting[pane] = nil
			if result.status == 0 then
				table.insert(done, name)
				local new = if not launch.shell then tonumber(string.match(result.stdout, "%d+")) else nil
				local marked, why = pcall(function()
					local held = Simul.restarts(api.kv.get(opts.key))
					local mark, carried = held[tostring(pane)], false
					if new and new ~= pane then
						Restart.record_move(pane, new, Feed.session_id(launch.file), api)
						local spells = Simul.move_spell(opts.load_since(), pane, new, mark, os.time())
						if spells then carried = true; Kv.shared(api, opts.since_key, spells) end
					end
					if mark then
						mark.done = os.time()
						if new and not carried then
							local moved = Kv.shallow(mark)
							moved.done, moved.from = nil, if new ~= pane then pane else nil
							held[tostring(new)] = moved
						end
						Kv.shared(api, opts.key, held)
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
				run_feed(api, argv, pane, opts.read_agent, result_of)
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
	finish(if pending == 0 then cx else nil)
end

-- Tern does not expose its exact session link in the synchronous API. The
-- owner's recent inspect snapshot supplies it. A /new between that snapshot
-- and the signal can resume the previous session; both session files remain.
function Restart.stop(cx, entry, current, now)
	local pane = cx.session:pane(entry.pane)
	if not current or not pane or not pane.at_prompt or pane.exited ~= nil
		or pane.cwd ~= current.snap_cwd or pane.title ~= current.snap_title
		or not current.snap_at or now - current.snap_at > 3000 then
		return false, "The pane changed since Simul checked its omp session"
	end
	if not current or current.state ~= "idle" or current.file ~= entry.file or current.session ~= entry.session
		or current.pid ~= entry.pid or current.started ~= entry.started or current.cwd ~= entry.cwd then
		return false, "The agent is no longer idle in the same session"
	end
	local ok, signal = pcall(function() return cx.procs:signal(entry.pid, "terminate") end)
	return ok and signal.signaled == true, if ok then nil else tostring(signal)
end

function Restart.resume(cx, entry, file, cwd, info, physical, profile_env)
	local launch = Kv.shallow(entry)
	launch.file, launch.cwd = file, cwd
	if entry.kind == "shell" then
		-- A prompt says nothing about unsubmitted input. Leave that shell
		-- alone and start the same session in its replacement pane.
		if not info or not info.at_prompt or info.running or info.busy or info.exited then return nil, "The agent's shell is not at its prompt" end
	elseif not info or info.exited == nil then
		return nil, "The original agent pane is no longer available"
	end
	local argv = Simul.restart_command(launch, entry.executable or entry.argv[1], true)
	if not argv then return nil, "The resume command cannot run" end
	local quote = Simul.shell_quote
	local words = {}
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
exec "$@"
]=]
		words = { "/bin/sh", "-c", quote(guard), "sh", quote(physical), quote(entry.cwd_id) }
	end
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
	for _, arg in argv do table.insert(words, quote(arg)) end
	return cx.layout:split(entry.pane, "right", { cwd = cwd, command = table.concat(words, " ") }, { focus = false })
end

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
