#!/bin/bash
# The shell scripts that restart or bring an agent, run
# against a stub Tern CLI and stub omp processes: a restart takes the layout
# lock (in this user's own folder) before it stops omp, so a lock it cannot take
# leaves omp running; a failure after omp stopped says so and where to resume.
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
bring=$(script_of window.luau "local BRING_SCRIPT")
for s in "$own" "$shell_restart" "$bring"; do
	[ -n "$s" ] || { echo "FAIL a script is missing from lib/restart.luau or window.luau"; exit 1; }
done
# Waits of 15 s and 30 s shortened to 0.3 s and 0.6 s.
own=${own//-ge 150/-ge 3}
own=${own//-ge 300/-ge 6}
bring=${bring//-ge 150/-ge 3}
shell_restart=${shell_restart//-ge 150/-ge 3}
case $own$bring in *"-ge 150"* | *"-ge 300"*) echo "FAIL the waits were not shortened"; exit 1 ;; esac

mkdir -m 700 "$T/tmp"
export TMPDIR="$T/tmp"
lockroot="$T/tmp/simul-restart-$(id -u)"
lockdir="$lockroot/layout.lock"
file="$T/session.jsonl"
: > "$file"

# A stub Tern CLI: `process` names $STUB_PID as the foreground program; `split`
# fails with STUB_SPLIT_FAIL, else prints pane 77; STUB_FAIL names a command
# that fails; `close` ends omp with STUB_KILL (as closing a pane does); every
# call is logged.
cat > "$T/tern" <<'STUB'
#!/bin/sh
echo "$*" >> "$STUB_LOG"
case $1 in
  process) n=$(cat "$STUB_LOG.n" 2>/dev/null || echo 0); echo $((n + 1)) > "$STUB_LOG.n"
    if [ -n "${STUB_FLIP:-}" ] && [ "$n" -ge 1 ]; then p=1; else p=$STUB_PID; fi
    printf '{"foreground": {"pid": %s, "name": "omp"}}\n' "$p" ;;
  split) [ -z "${STUB_SPLIT_FAIL:-}" ] || exit 1; echo 77 ;;
  close) [ "${STUB_FAIL:-}" != close ] || exit 1; [ -z "${STUB_KILL:-}" ] || kill -TERM "$STUB_PID" ;;
  *) [ "${STUB_FAIL:-}" != "$1" ] || exit 1 ;;
esac
exit 0
STUB
chmod +x "$T/tern"
export STUB_LOG="$T/log"

# omp as a stub: stops on SIGTERM, or (`stubborn`) ignores it.
start_omp() {
	if [ "$1" = stubborn ]; then
		/bin/sh -c 'trap "" TERM; while :; do sleep 0.1; done' &
	else
		/bin/sh -c 'trap "exit 0" TERM; while :; do sleep 0.1; done' &
	fi
	STUB_PID=$!
	pids+=("$STUB_PID")
	export STUB_PID
	sleep 0.2
}
alive() { kill -0 "$1" 2>/dev/null; }

# Own-program restart, a lock that is held: nothing is stopped, nothing split.
start_omp normal
: > "$STUB_LOG"
mkdir -m 700 "$lockroot"
mkdir "$lockdir"
out=$(/bin/sh -c "$own" sh "$T/tern" 5 "$STUB_PID" "$file" "$T" omp --resume "$file" 2>&1 >/dev/null); rc=$?
check "own restart: a lock held for the wait exits 11 and says omp still runs" "$([ "$rc" = 11 ] && [[ $out == *"omp still runs"* ]] && echo ok || echo bad)" "$rc $out"
check "own restart: omp keeps running when the lock cannot be taken" "$(alive "$STUB_PID" && echo ok || echo bad)"
check "own restart: no keep-open, no split before the lock" "$(! grep -q 'keep-open\|split' "$STUB_LOG" && echo ok || echo bad)" "$(cat "$STUB_LOG")"
check "own restart: the other restart's lock is left alone" "$([ -d "$lockdir" ] && echo ok || echo bad)"
rmdir "$lockdir"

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
check "own restart: a foreground program that changed during the lock wait exits 3 with omp running" "$([ "$rc" = 3 ] && alive "$STUB_PID" && ! grep -q 'keep-open' "$STUB_LOG" && [ ! -d "$lockdir" ] && echo ok || echo bad)" "$rc $out"
rm -f "$STUB_LOG.n"

# The split fails after omp stopped: the message says so and where to resume.
: > "$STUB_LOG"
out=$(STUB_SPLIT_FAIL=1 /bin/sh -c "$own" sh "$T/tern" 5 "$STUB_PID" "$file" "$T" omp 2>&1 >/dev/null); rc=$?
check "own restart: a failed split exits 9 and says omp stopped and where to resume it" "$([ "$rc" = 9 ] && [[ $out == *"omp stopped"* ]] && [[ $out == *"resume it"* ]] && echo ok || echo bad)" "$rc $out"
check "own restart: omp was stopped, the lock is released" "$(! alive "$STUB_PID" && [ ! -d "$lockdir" ] && echo ok || echo bad)"

# A whole restart: the new pane's id on stdout, the old pane closed, lock gone.
start_omp normal
: > "$STUB_LOG"
out=$(/bin/sh -c "$own" sh "$T/tern" 5 "$STUB_PID" "$file" "$T" omp --resume "$file" 2>/dev/null); rc=$?
check "own restart: success prints the new pane and takes then frees the lock" "$([ "$rc" = 0 ] && [ "$out" = 77 ] && [ ! -d "$lockdir" ] && grep -q '^close 5' "$STUB_LOG" && ! alive "$STUB_PID" && echo ok || echo bad)" "$rc $out"
check "own restart: keep-open comes before the split" "$([ "$(grep -n 'keep-open' "$STUB_LOG" | head -1 | cut -d: -f1)" -lt "$(grep -n '^split' "$STUB_LOG" | head -1 | cut -d: -f1)" ] && echo ok || echo bad)"

# Restart under a shell: a failed typing after omp stopped says so.
start_omp normal
out=$(STUB_FAIL=send /bin/sh -c "$shell_restart" sh "$T/tern" 5 "$STUB_PID" "$file" "omp --resume x" 2>&1 >/dev/null); rc=$?
check "shell restart: a ctrl+c that fails after omp stopped says omp stopped" "$([ "$rc" = 8 ] && [[ $out == *"omp stopped"* ]] && [[ $out == *"resume it"* ]] && echo ok || echo bad)" "$rc $out"

# Bring here: `closed` is printed once the pane closed, so a failure after it
# (omp outlives its pane) is told from one before it.
start_omp stubborn
out=$(/bin/sh -c "$bring" sh "$T/tern" key 5 2>/dev/null); rc=$?
check "bring: omp outliving its closed pane exits 4 and prints closed" "$([ "$rc" = 4 ] && [ "$out" = closed ] && echo ok || echo bad)" "$rc $out"
start_omp normal
out=$(STUB_KILL=1 /bin/sh -c "$bring" sh "$T/tern" key 5 2>/dev/null); rc=$?
check "bring: a clean run prints closed and exits 0" "$([ "$rc" = 0 ] && [ "$out" = closed ] && echo ok || echo bad)" "$rc $out"
start_omp normal
out=$(STUB_FAIL=close /bin/sh -c "$bring" sh "$T/tern" key 5 2>/dev/null); rc=$?
check "bring: a pane that cannot close prints no closed and exits 3" "$([ "$rc" = 3 ] && [ -z "$out" ] && echo ok || echo bad)" "$rc $out"

cleanup
if [ "$failures" -gt 0 ]; then
	echo "$failures failed"
	exit 1
fi
echo "all passed"
