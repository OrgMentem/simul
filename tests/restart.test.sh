#!/bin/bash
# The shell scripts that restart or bring an agent, run
# against a stub Tern CLI and stub omp processes: a restart takes the layout
# lock (a flock in this user's own folder) before it stops omp, so a lock it
# cannot take leaves omp running; a killed holder frees it, though not while
# a `tern` call it started still runs; two restarts at once run one after the
# other; a failure after omp stopped says so and where to resume.
# The test extracts the scripts from their Luau modules and shortens their waits. Exits
# non-zero when a check fails.
set -u
cd "$(dirname "$0")/.." || exit 1
T=$(mktemp -d "${TMPDIR:-/tmp}/restart-test.XXXXXX") || exit 1
pids=()
cleanup() {
	for p in "${pids[@]:-}"; do [ -n "$p" ] && kill -9 "$p" 2>/dev/null; done
	rm -rf "$T"
}
trap cleanup EXIT

failures=0
check() {
	if [ "$2" = ok ]; then
		echo "ok   $1"
	else
		echo "FAIL $1${3:+: $3}"
		failures=$((failures + 1))
	fi
}

# The text of a Luau long string assigned to a local or module field.
script_of() {
	awk -v assignment="$2" '
		$0 == assignment " = [==[" { on = 1; next }
		on && $0 == "]==]" { exit }
		on { print }
	' "$1"
}
own=$(script_of lib/restart.luau Restart.DIRECT)
shell_restart=$(script_of lib/restart.luau Restart.SHELL)
close_check=$(script_of window.luau Cross.CLOSE_CHECK)
bring=$(script_of window.luau "local BRING_SCRIPT")
close_pane=$(script_of window.luau "local CLOSE_SCRIPT")
for s in "$own" "$shell_restart" "$close_check" "$bring" "$close_pane"; do
	[ -n "$s" ] || { echo "FAIL a script is missing from lib/restart.luau or window.luau"; exit 1; }
done
# Waits of 15 s and 30 s shortened to 0.3 s and 6 s.
own=${own//-ge 150/-ge 3}
own=${own//1 .. 300/1 .. 60}
bring=${bring//-ge 150/-ge 3}
bring=$close_check$'\n'$bring
close_pane=$close_check$'\n'$close_pane
shell_restart=${shell_restart//-ge 150/-ge 3}
case $own$bring in *"-ge 150"* | *"1 .. 300"*) echo "FAIL the waits were not shortened"; exit 1 ;; esac

mkdir -m 700 "$T/tmp"
export TMPDIR="$T/tmp" XDG_STATE_HOME="$T/state"
lockroot="$T/state/simul/restart"
lockfile="$lockroot/layout.flock"
file="$T/session.jsonl"
: > "$file"

# A stub Tern CLI: `process` names $STUB_PID as the foreground program; `split`
# fails with STUB_SPLIT_FAIL, else prints pane 77, and with STUB_SPLIT_SLOW
# creates that file and waits for that file's `.go`; STUB_FAIL names a command that fails;
# `close` ends omp with STUB_KILL (as closing a pane does); with STUB_INSIDE,
# `keep-open` to `close` is a critical section that logs OVERLAP when another
# one is in it. STUB_CLOSE_GATE holds that section open until the test probes it.
# `inspect` lists pane 5 working with STUB_WORKING, else idle.
cat > "$T/tern" <<'STUB'
#!/bin/sh
echo "$*" >> "$STUB_LOG"
case $1 in
  process) n=$(cat "$STUB_LOG.n" 2>/dev/null || echo 0); echo $((n + 1)) > "$STUB_LOG.n"
    if [ -n "${STUB_FLIP:-}" ] && [ "$n" -ge 1 ]; then p=1; else p=$STUB_PID; fi
    printf '{"foreground": {"pid": %s, "name": "omp"}}\n' "$p" ;;
  keep-open) [ "${STUB_FAIL:-}" != keep-open ] || exit 1
    [ -z "${STUB_INSIDE:-}" ] || [ "$3" != on ] || mkdir "$STUB_INSIDE" 2>/dev/null || echo OVERLAP >> "$STUB_LOG" ;;
  split) [ -z "${STUB_SPLIT_FAIL:-}" ] || exit 1
    [ -z "${STUB_SPLIT_SLOW:-}" ] || { : > "$STUB_SPLIT_SLOW"; until [ -e "$STUB_SPLIT_SLOW.go" ] || [ ! -e "$STUB_SPLIT_SLOW" ]; do sleep 0.05; done; }
    echo 77 ;;
  close) [ "${STUB_FAIL:-}" != close ] || exit 1; [ -z "${STUB_KILL:-}" ] || kill -TERM "$STUB_PID"
    if [ -n "${STUB_CLOSE_GATE:-}" ]; then
      : > "$STUB_CLOSE_GATE"
      until [ -e "$STUB_CLOSE_GATE.go" ] || [ ! -e "$STUB_CLOSE_GATE" ]; do sleep 0.05; done
    fi
    [ -z "${STUB_INSIDE:-}" ] || rmdir "$STUB_INSIDE" ;;
  inspect) [ "${STUB_FAIL:-}" != inspect ] || exit 1
    if [ -n "${STUB_WORKING:-}" ]; then w=true; else w=false; fi
    if [ -n "${STUB_INSPECT:-}" ]; then printf '%s\n' "$STUB_INSPECT"; exit 0; fi
    printf '{"sessions":[],"panes":[{"pane":4,"working":true},{"pane":5,"working":%s,"quiet_ms":10,"omp_session_file":"%s"}]}\n' "$w" "${STUB_FILE-$session}" ;;
  *) [ "${STUB_FAIL:-}" != "$1" ] || exit 1 ;;
esac
exit 0
STUB
chmod +x "$T/tern"
export STUB_LOG="$T/log"
# Whether nobody holds the restart lock.
lock_free() { /usr/bin/perl -MFcntl=:flock -e 'open(my $f, ">>", $ARGV[0]) or exit 2; exit(flock($f, LOCK_EX | LOCK_NB) ? 0 : 1)' "$lockfile"; }
# omp as a stub: stops on SIGTERM, or (`stubborn`) ignores it.
start_omp() {
	local ready="$T/omp-ready"
	rm -f "$ready"
	if [ "$1" = stubborn ]; then
		/bin/sh -c 'trap "" TERM; : >"$1"; exec /bin/sleep 300' sh "$ready" &
	else
		/bin/sh -c 'trap "exit 0" TERM; : >"$1"; exec /bin/sleep 300' sh "$ready" &
	fi
	STUB_PID=$!
	pids+=("$STUB_PID")
	export STUB_PID
	appears "$ready" || { echo "FAIL omp did not install its signal handler"; exit 1; }
}
alive() { kill -0 "$1" 2>/dev/null; }
# appears FILE: waits up to 10 s for FILE.
appears() { local n=0; until [ -e "$1" ]; do [ "$n" -lt 200 ] || return 1; sleep 0.05; n=$((n + 1)); done; }
# hold MARKER: another restart holding the lock (in $holder) until killed.
hold() {
	/bin/sh -c 'exec 9>>"$1"; /usr/bin/perl -MFcntl=:flock -e "open(my \$f, \">&=\", 9) or exit 2; flock(\$f, LOCK_EX) or exit 2" && : > "$2" && exec sleep 60' sh "$lockfile" "$1" &
	holder=$!
	pids+=("$holder")
	appears "$1" || { echo "FAIL a lock holder did not start"; exit 1; }
}

# Own-program restart, a lock that another live restart holds: nothing is
# stopped, nothing split, and the lock stays the holder's.
start_omp normal
: > "$STUB_LOG"
mkdir -p -m 700 "$lockroot"
hold "$T/held"
out=$(/bin/sh -c "$own" sh "$T/tern" 5 "$STUB_PID" "$file" "$T" omp --resume "$file" 2>&1 >/dev/null); rc=$?
check "own restart: a lock held for the wait exits 11 and says omp still runs" "$([ "$rc" = 11 ] && [[ $out == *"omp still runs"* ]] && echo ok || echo bad)" "$rc $out"
check "own restart: omp keeps running when the lock cannot be taken" "$(alive "$STUB_PID" && echo ok || echo bad)"
check "own restart: no keep-open, no split before the lock" "$(! grep -q 'keep-open\|split' "$STUB_LOG" && echo ok || echo bad)" "$(cat "$STUB_LOG")"
check "own restart: the other restart's lock is left alone" "$(alive "$holder" && ! lock_free && echo ok || echo bad)"
# The holder is killed (no exit trap runs): its lock is free at once.
kill -9 "$holder"
wait "$holder" 2>/dev/null
check "own restart: the lock of a killed restart is free" "$(lock_free && echo ok || echo bad)"

# A folder for the lock that is not this user's own: nothing is stopped either.
chmod 755 "$lockroot"
out=$(/bin/sh -c "$own" sh "$T/tern" 5 "$STUB_PID" "$file" "$T" omp 2>&1 >/dev/null); rc=$?
check "own restart: no private folder for the lock exits 12 with omp running" "$([ "$rc" = 12 ] && alive "$STUB_PID" && echo ok || echo bad)" "$rc $out"
chmod 700 "$lockroot"

# omp starts a foreground child while the lock is awaited: the check is made
# again after the lock, and omp is not stopped.
rm -f "$STUB_LOG.n"
: > "$STUB_LOG"
out=$(STUB_FLIP=1 /bin/sh -c "$own" sh "$T/tern" 5 "$STUB_PID" "$file" "$T" omp 2>&1 >/dev/null); rc=$?
check "own restart: a foreground program that changed during the lock wait exits 3 with omp running" "$([ "$rc" = 3 ] && alive "$STUB_PID" && ! grep -q 'keep-open' "$STUB_LOG" && lock_free && echo ok || echo bad)" "$rc $out"
rm -f "$STUB_LOG.n"

# A feed target starts a turn during the lock wait. The shell asks the window
# for fresh state only once it has the lock. Reply as the window would.
: > "$STUB_LOG"
hold "$T/feed-held"
mkfifo "$T/feed-reply"
/bin/sh -c "$own" sh --check-idle "$T/tern" 5 "$STUB_PID" "$file" "$T" omp \
	< "$T/feed-reply" > "$T/feed-out" 2> "$T/feed-err" &
feed_restart=$!
pids+=("$feed_restart")
exec 8>"$T/feed-reply"
appears "$STUB_LOG.n" || { echo "FAIL the feed restart did not reach the foreground check"; exit 1; }
check "feed restart: no idle check while the lock is held" "$([ ! -s "$T/feed-out" ] && echo ok || echo bad)"
kill -9 "$holder"
wait "$holder" 2>/dev/null
printf 'busy\n' >&8
exec 8>&-
wait "$feed_restart"; rc=$?
check "feed restart: a target that started working stays alive" \
	"$([ "$rc" = 13 ] && alive "$STUB_PID" && grep -qx check-idle "$T/feed-out" \
		&& grep -qx 'it started working' "$T/feed-err" && grep -qx 'keep-open 5 off' "$STUB_LOG" \
		&& ! grep -q '^split' "$STUB_LOG" && lock_free && echo ok || echo bad)"

# Background work the review did not name: omp stays alive in both scripts.
: > "$STUB_LOG"
err=$(echo work | /bin/sh -c "$own" sh --check-idle "$T/tern" 5 "$STUB_PID" "$file" "$T" omp 2>&1 >/dev/null); rc=$?
check "own restart: new background work leaves omp running" "$([ "$rc" = 13 ] && alive "$STUB_PID" && [ "$err" = 'its background work changed' ] && grep -qx 'keep-open 5 off' "$STUB_LOG" && lock_free && echo ok || echo bad)" "$rc $err"
err=$(echo work | /bin/sh -c "$shell_restart" sh --check-idle "$T/tern" 5 "$STUB_PID" "$file" "omp" 2>&1 >/dev/null); rc=$?
check "shell restart: new background work leaves omp running" "$([ "$rc" = 13 ] && alive "$STUB_PID" && [ "$err" = 'its background work changed' ] && echo ok || echo bad)" "$rc $err"

# The split fails after omp stopped: the message says so and where to resume.
: > "$STUB_LOG"
out=$(STUB_SPLIT_FAIL=1 /bin/sh -c "$own" sh "$T/tern" 5 "$STUB_PID" "$file" "$T" omp 2>&1 >/dev/null); rc=$?
check "own restart: a failed split exits 9 and says omp stopped and where to resume it" "$([ "$rc" = 9 ] && [[ $out == *"omp stopped"* ]] && [[ $out == *"resume it"* ]] && echo ok || echo bad)" "$rc $out"
check "own restart: omp was stopped, the lock is released" "$(! alive "$STUB_PID" && lock_free && echo ok || echo bad)"

# A whole restart: the new pane's id on stdout, the old pane closed, lock gone.
start_omp normal
: > "$STUB_LOG"
out=$(/bin/sh -c "$own" sh "$T/tern" 5 "$STUB_PID" "$file" "$T" omp --resume "$file" 2>/dev/null); rc=$?
check "own restart: success prints the new pane and takes then frees the lock" "$([ "$rc" = 0 ] && [ "$out" = 77 ] && lock_free && grep -q '^close 5' "$STUB_LOG" && ! alive "$STUB_PID" && echo ok || echo bad)" "$rc $out"
check "own restart: keep-open comes before the split" "$([ "$(grep -n 'keep-open' "$STUB_LOG" | head -1 | cut -d: -f1)" -lt "$(grep -n '^split' "$STUB_LOG" | head -1 | cut -d: -f1)" ] && echo ok || echo bad)"

# The restart is killed (SIGKILL: no trap runs) while its `tern split` runs:
# that call still holds the lock, so no other restart moves panes until it ends.
start_omp normal
: > "$STUB_LOG"
STUB_SPLIT_SLOW="$T/splitting" /bin/sh -c "$own" sh "$T/tern" 5 "$STUB_PID" "$file" "$T" omp >/dev/null 2>&1 &
victim=$!
appears "$T/splitting" || { echo "FAIL the restart never reached its split"; exit 1; }
# Another restart meanwhile cannot take the lock from the one in its split.
start_omp normal
out=$(/bin/sh -c "$own" sh "$T/tern" 6 "$STUB_PID" "$file" "$T" omp 2>&1 >/dev/null); rc=$?
check "own restart: a second restart while one is in its split exits 11, its omp running" "$([ "$rc" = 11 ] && alive "$STUB_PID" && echo ok || echo bad)" "$rc $out"
kill -9 "$victim"
wait "$victim" 2>/dev/null
check "own restart: a killed restart's running tern call keeps the lock" "$(! lock_free && echo ok || echo bad)"
: > "$T/splitting.go"
n=0
until lock_free || [ "$n" -ge 100 ]; do sleep 0.1; n=$((n + 1)); done
check "own restart: the lock is free once that call ends" "$(lock_free && echo ok || echo bad)"

# Two restarts of two panes at once: one waits for the other, so their
# keep-open to close sections never overlap.
start_omp normal
first=$STUB_PID
start_omp normal
second=$STUB_PID
: > "$STUB_LOG"
STUB_PID=$first STUB_INSIDE="$T/inside" STUB_CLOSE_GATE="$T/closing" \
	/bin/sh -c "$own" sh "$T/tern" 5 "$first" "$file" "$T" omp >/dev/null 2>&1 &
one=$!
appears "$T/closing" || { echo "FAIL the first restart never reached close"; exit 1; }
check "own restart: closing the first pane still holds the lock" "$(! lock_free && echo ok || echo bad)"
STUB_PID=$second STUB_INSIDE="$T/inside" /bin/sh -c "$own" sh "$T/tern" 6 "$second" "$file" "$T" omp >/dev/null 2>&1 &
two=$!
: > "$T/closing.go"
wait "$one"; rc1=$?
wait "$two"; rc2=$?
check "own restart: two at once both finish, one after the other" "$([ "$rc1" = 0 ] && [ "$rc2" = 0 ] && [ "$(grep -c '^close' "$STUB_LOG")" = 2 ] && ! grep -q OVERLAP "$STUB_LOG" && lock_free && echo ok || echo bad)" "$rc1 $rc2 $(cat "$STUB_LOG")"

# Restart under a shell: a failed typing after omp stopped says so.
start_omp normal
out=$(STUB_FAIL=send /bin/sh -c "$shell_restart" sh "$T/tern" 5 "$STUB_PID" "$file" "omp --resume x" 2>&1 >/dev/null); rc=$?
check "shell restart: a ctrl+c that fails after omp stopped says omp stopped" "$([ "$rc" = 8 ] && [[ $out == *"omp stopped"* ]] && [[ $out == *"resume it"* ]] && echo ok || echo bad)" "$rc $out"

# omp ignores SIGTERM for the whole wait: the pane is no longer kept open, so
# it closes as usual once omp exits, and no pane is split.
start_omp stubborn
: > "$STUB_LOG"
out=$(/bin/sh -c "$own" sh "$T/tern" 5 "$STUB_PID" "$file" "$T" omp 2>&1 >/dev/null); rc=$?
check "own restart: omp outliving the SIGTERM wait exits 5 and turns keep-open off again" "$([ "$rc" = 5 ] && grep -q '^keep-open 5 off' "$STUB_LOG" && ! grep -q '^split' "$STUB_LOG" && lock_free && echo ok || echo bad)" "$rc $out $(cat "$STUB_LOG")"
kill -9 "$STUB_PID" 2>/dev/null

# The SIGTERM that cannot be sent (no such pid): the pane is not left kept open.
: > "$STUB_LOG"
out=$(STUB_PID=999999 /bin/sh -c "$own" sh "$T/tern" 5 999999 "$file" "$T" omp 2>&1 >/dev/null); rc=$?
check "own restart: a failed SIGTERM exits 4 and turns keep-open off again" "$([ "$rc" = 4 ] && grep -q '^keep-open 5 off' "$STUB_LOG" && ! grep -q '^split' "$STUB_LOG" && echo ok || echo bad)" "$rc $out $(cat "$STUB_LOG")"

# The script must treat a session file as data, even with spaces, non-ASCII
# text and shell metacharacters. The feed lives only in this test directory.
export session='/s/été $x (1);& [a]_s1.jsonl'
guarded() {
	local script=$1 place=$2 mode=$3 review=${4-'{}'} pane=${5-5} key=key
	[ "$place" = background ] || key=""
	/bin/sh -c "$script" sh "$T/tern" "$key" "$pane" "$session" "$place" "$T" s1 90 "$review" "$mode"
}
# Bring here: `closed` is printed once the pane closed, so a failure after it
# (omp outlives its pane) is told from one before it.
start_omp stubborn
out=$(guarded "$bring" background idle 2>/dev/null); rc=$?
check "bring: omp outliving its closed pane exits 4 and prints closed" "$([ "$rc" = 4 ] && [ "$out" = closed ] && echo ok || echo bad)" "$rc $out"
start_omp normal
out=$(STUB_KILL=1 guarded "$bring" background idle 2>/dev/null); rc=$?
check "bring: a clean run prints closed and exits 0" "$([ "$rc" = 0 ] && [ "$out" = closed ] && echo ok || echo bad)" "$rc $out"
start_omp normal
out=$(STUB_FAIL=close guarded "$bring" background idle 2>/dev/null); rc=$?
check "bring: a pane that cannot close prints no closed and exits 3" "$([ "$rc" = 3 ] && [ -z "$out" ] && echo ok || echo bad)" "$rc $out"

# One tap's bring (`idle`): a fresh look must show the pane idle just before
# the close; one that started working, or a look that fails, closes nothing.
start_omp normal
: > "$STUB_LOG"
err=$(STUB_WORKING=1 STUB_KILL=1 guarded "$bring" background idle 2>&1 >/dev/null); rc=$?
check "bring idle: a pane that started working exits 5, says so, and nothing closes" \
	"$([ "$rc" = 5 ] && [ "$err" = "it started working" ] && ! grep -q '^close' "$STUB_LOG" && alive "$STUB_PID" && echo ok || echo bad)" "$rc $err"
: > "$STUB_LOG"
err=$(STUB_FAIL=inspect STUB_KILL=1 guarded "$bring" background idle 2>&1 >/dev/null); rc=$?
check "bring idle: a look that fails exits 5 and nothing closes" \
	"$([ "$rc" = 5 ] && [[ $err == *"cannot check"* ]] && ! grep -q '^close' "$STUB_LOG" && alive "$STUB_PID" && echo ok || echo bad)" "$rc $err"
: > "$STUB_LOG"
out=$(STUB_KILL=1 guarded "$bring" background idle '{}' 6 2>/dev/null); rc=$?
check "bring idle: a pane the look does not list closes nothing" "$([ "$rc" = 5 ] && [ -z "$out" ] && ! grep -q '^close' "$STUB_LOG" && echo ok || echo bad)" "$rc $out"
out=$(STUB_KILL=1 guarded "$bring" background idle 2>/dev/null); rc=$?
check "bring idle: an idle pane closes as before" "$([ "$rc" = 0 ] && [ "$out" = closed ] && grep -q '^inspect --window key' "$STUB_LOG" && echo ok || echo bad)" "$rc $out"

# A closed window's close: without a sheet that named a turn (`idle`), the same
# look comes first.
: > "$STUB_LOG"
out=$(guarded "$close_pane" background idle 2>&1); rc=$?
check "close idle: an idle pane closes" "$([ "$rc" = 0 ] && grep -q '^close 5 --window key' "$STUB_LOG" && echo ok || echo bad)" "$rc $out"
: > "$STUB_LOG"
err=$(STUB_WORKING=1 guarded "$close_pane" background idle 2>&1); rc=$?
check "close idle: a pane that started working exits 5 and nothing closes" "$([ "$rc" = 5 ] && [ "$err" = 'it started working' ] && ! grep -q '^close' "$STUB_LOG" && echo ok || echo bad)" "$rc $err"
: > "$STUB_LOG"
err=$(STUB_FAIL=inspect guarded "$close_pane" background idle 2>&1); rc=$?
check "close idle: a look that fails exits 5 and nothing closes" "$([ "$rc" = 5 ] && [[ $err == *"cannot check"* ]] && ! grep -q '^close' "$STUB_LOG" && echo ok || echo bad)" "$rc $err"

# No refusal calls close, even in a fallback window. The cache (or the first
# inspect of a lost tab) reported idle. These are the script's final reads.
kept() {
	local name=$1 expected=$2
	shift 2
	: > "$STUB_LOG"
	local answer status
	answer=$(guarded "$@" 2>&1); status=$?
	check "$name" "$([ "$status" = "$expected" ] && grep -q '^inspect --window' "$STUB_LOG" && ! grep -q '^close ' "$STUB_LOG" && echo ok || echo bad)" "$status $answer"
}
tabbed=$(printf '{"sessions":[{"tabs":[{"blocks":[{"id":5}]}]}],"panes":[{"pane":5,"working":false,"omp_session_file":"%s"}]}' "$session")
for place in parked lost; do
	script=$close_pane
	[ "$place" != lost ] || script=$bring
	STUB_WORKING=1 kept "$place: a turn began after the idle look" 5 "$script" "$place" idle
	STUB_INSPECT="$tabbed" kept "$place: back in a tab" 6 "$script" "$place" idle
	STUB_FILE=/s/new.jsonl kept "$place: another session in the detached pane" 6 "$script" "$place" idle
	STUB_FAIL=inspect kept "$place: no final look" 5 "$script" "$place" idle
	: > "$STUB_LOG"
	out=$(guarded "$script" "$place" idle 2>&1); rc=$?
	check "$place: an idle pane still in no tab closes in the first window" \
		"$([ "$rc" = 0 ] && grep -qx 'inspect --window  --json' "$STUB_LOG" && grep -qx 'close 5 --window  --json' "$STUB_LOG" && echo ok || echo bad)" "$rc $out"
done

review='{"pid":42,"turn":95.5}'
feed() {
	printf '{"schema":1,"writer":"tern-radar-feed","session_id":"s1","session_file":"%s","pid":42,"pane":5,"updated_at":%s,"state":"%s","turn":{"working":true,"started_at":%s},"jobs":[%s],"subagents":[%s]}\n' \
		"$session" "${4-$(date +%s)}" "$1" "$2" "${3-}" "${5-}" > "$T/s1.json"
}
for verb in close bring; do
	script=$close_pane
	[ "$verb" != bring ] || script=$bring
	rm -f "$T/s1.json"
	STUB_FILE=/s/other.jsonl kept "$verb: session changed while idle" 6 "$script" background idle
	STUB_WORKING=1 kept "$verb: cannot identify the working turn without a feed" 6 "$script" background working "$review"
	feed working 95.5 '' 10
	STUB_WORKING=1 kept "$verb: a stale feed cannot confirm a turn" 6 "$script" background working "$review"
	feed working 96
	STUB_WORKING=1 kept "$verb: a queued prompt took the same pane" 6 "$script" background working "$review"
	feed working 95.5
	STUB_WORKING=1 STUB_FILE=/s/other.jsonl kept "$verb: session changed after confirmation" 6 "$script" background working "$review"
	: > "$STUB_LOG"
	out=$(STUB_WORKING=1 guarded "$script" background working "$review" 2>&1); rc=$?
	check "$verb: the reviewed turn still runs" "$([ "$rc" = 0 ] && grep -qx 'close 5 --window key --json' "$STUB_LOG" && echo ok || echo bad)" "$rc $out"
	work='{"pid":42,"work":[["job","bg_1","tests",95],["sub","a","Review",96],["sub","b","Build",97]]}'
	sub='{"state":"working","id":"a","name":"Review","spawned_at":96}'
	feed idle 95.5 '' "$(date +%s)" '{"state":"working","id":"b","name":"Build","started_at":97},'"$sub"
	: > "$STUB_LOG"
	out=$(guarded "$script" background idle "$work" 2>&1); rc=$?
	check "$verb: the job finished and the reviewed subagents changed order" \
		"$([ "$rc" = 0 ] && grep -qx 'close 5 --window key --json' "$STUB_LOG" && echo ok || echo bad)" "$rc $out"
	feed idle 95.5 '' "$(date +%s)" "$sub,$sub"
	kept "$verb: one reviewed subagent cannot cover two live copies" 6 "$script" background idle "$work"
	feed idle 95.5 '{"status":"running","kind":"bash","id":"bg_1","label":"tests","started":96}'
	kept "$verb: the replacement job reused the reviewed ID and label" 6 "$script" background idle "$work"
	feed idle 95.5 '{"status":"running","kind":"bash","id":"bg_2","label":"tests","started":96}'
	kept "$verb: unreviewed job in an idle pane" 6 "$script" background idle
	kept "$verb: a job with the same name replaced the one reviewed" 6 "$script" background idle '{"pid":42,"work":[["job","bg_1","tests",95]]}'
done
kept "parked: a new job started before undo expired" 6 "$close_pane" parked idle
kept "lost tab: a new job started before recovery" 6 "$bring" lost idle
: > "$STUB_LOG"
out=$(guarded "$close_pane" background idle '{"pid":42,"work":[["job","bg_2","tests",96]]}' 2>&1); rc=$?
check "the job the review named may still be running" "$([ "$rc" = 0 ] && grep -qx 'close 5 --window key --json' "$STUB_LOG" && echo ok || echo bad)" "$rc $out"
printf '{"schema":1,"writer":"tern-radar-feed","session_id":"s1","session_file":"%s","pid":42,"pane":5,"updated_at":%s,"state":"waiting-for-input","turn":{"working":true,"started_at":95.5},"wait":{"since":97}}\n' \
	"$session" "$(date +%s)" > "$T/s1.json"
kept "lost tab: an open question is not idle" 6 "$bring" lost idle
kept "bring: a new question replaced the one reviewed" 6 "$bring" background idle '{"pid":42,"turn":95.5,"wait":96}'
: > "$STUB_LOG"
out=$(guarded "$bring" background idle '{"pid":42,"turn":95.5,"wait":97}' 2>&1); rc=$?
check "bring: the reviewed question still waits" "$([ "$rc" = 0 ] && [ "$out" = closed ] && grep -qx 'close 5 --window key --json' "$STUB_LOG" && echo ok || echo bad)" "$rc $out"

cleanup
if [ "$failures" -gt 0 ]; then
	echo "$failures failed"
	exit 1
fi
echo "all passed"
