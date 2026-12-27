#!/bin/bash
# The shell script of publish.channel (lib/publish.luau) on real folders: the
# payload from stdin lands in attention.json with mode 600, in a folder made
# mode 700 when it was not there (a folder that was there keeps its mode); the
# old file is replaced whole; a failed write leaves no tmp file and exits 1; a
# SketchyBar stub gets the separate trigger. A stuck rename cannot outlive
# the write deadline and replace a newer file.
set -u
cd "$(dirname "$0")/.." || exit 1
T=$(mktemp -d "${TMPDIR:-/tmp}/publish-test.XXXXXX") || exit 1
trap 'chmod -R u+rwx "$T"; rm -rf "$T"' EXIT

failures=0
check() {
	if [ "$2" = ok ]; then
		echo "ok   $1"
	else
		echo "FAIL $1${3:+: $3}"
		failures=$((failures + 1))
	fi
}
mode() { stat -c %a "$1" 2>/dev/null || stat -f %Lp "$1"; }
# publish BODY DIR [SKETCHYBAR [LIMIT_MS]]: what the channel spawns, with
# the shell's umask the way a daemon has it (022).
publish() {
	local script
	script=$(luau tests/helpers/publish_script.luau -a "${@:2}") || return 125
	[ -n "$script" ] || return 125
	(umask 022; printf '%s' "$1" | /bin/sh -c "$script" 2>"$T/err")
}

# A new folder under a new parent: the folder and the file are private.
d="$T/new/simul"
publish '{"a":1}' "$d"; rc=$?
check "a new folder: exit 0" "$([ $rc -eq 0 ] && echo ok || echo no)" "rc=$rc $(cat "$T/err")"
check "a new folder: the payload is the file" "$([ "$(cat "$d/attention.json")" = '{"a":1}' ] && echo ok || echo no)"
check "a new folder: mode 700" "$([ "$(mode "$d")" = 700 ] && echo ok || echo no)" "$(mode "$d")"
check "a new folder: the file is mode 600" "$([ "$(mode "$d/attention.json")" = 600 ] && echo ok || echo no)" "$(mode "$d/attention.json")"
check "a new folder: no tmp file is left" "$([ -z "$(ls -A "$d" | grep tmp)" ] && echo ok || echo no)"

# A folder that was there keeps its mode; an old 644 file is replaced by a 600 one.
e="$T/old"
mkdir -m 755 "$e"; printf 'old' > "$e/attention.json"; chmod 644 "$e/attention.json"
publish '{"b":2}' "$e"; rc=$?
check "an old folder: exit 0" "$([ $rc -eq 0 ] && echo ok || echo no)" "rc=$rc"
check "an old folder: keeps mode 755" "$([ "$(mode "$e")" = 755 ] && echo ok || echo no)" "$(mode "$e")"
check "an old folder: the file is replaced whole" "$([ "$(cat "$e/attention.json")" = '{"b":2}' ] && echo ok || echo no)"
check "an old folder: the new file is mode 600" "$([ "$(mode "$e/attention.json")" = 600 ] && echo ok || echo no)" "$(mode "$e/attention.json")"

# A write that fails: exit 1, nothing left behind, the old file stays.
f="$T/ro"
mkdir -m 755 "$f"; printf 'keep' > "$f/attention.json"; chmod 500 "$f"
if [ -w "$f" ]; then
	echo "skip a failed write (this user writes to a mode 500 folder)"
else
	publish 'x' "$f"; rc=$?
	check "a failed write: exit 1" "$([ $rc -eq 1 ] && echo ok || echo no)" "rc=$rc"
	check "a failed write: the old file stays" "$([ "$(cat "$f/attention.json")" = keep ] && echo ok || echo no)"
	check "a failed write: no tmp file" "$([ -z "$(ls -A "$f" | grep tmp)" ] && echo ok || echo no)"
fi
: > "$T/blocker"
publish 'x' "$T/blocker/sub"; rc=$?
check "a folder that cannot be made: exit 1" "$([ $rc -eq 1 ] && echo ok || echo no)" "rc=$rc"

# The old mv ignores TERM and waits for the new write. Descriptor 8 keeps
# the pipe open until even a surviving grandchild has finished its rename.
if [ -x /usr/bin/perl ]; then
	mkdir "$T/slow"
	cat > "$T/slow/mv" <<'S'
#!/bin/bash
trap '' TERM
: > "$READY"
read -r -t 15 _ <&9 || exit 1
exec /bin/mv "$@"
S
	chmod +x "$T/slow/mv"
	mkfifo "$T/release"
	(
		exec 9<>"$T/release"
		PATH="$T/slow:$PATH" READY="$T/ready" publish 'old' "$d" "" 1500
		echo "$?" > "$T/old-status"
		publish 'new' "$d"
		echo "$?" > "$T/new-status"
		echo go >&9
	) 8>&1 | cat >/dev/null
	check "the old rename reached its gate and timed out" "$([ -f "$T/ready" ] && [ "$(cat "$T/old-status")" = 211 ] && echo ok || echo no)"
	check "the old rename cannot replace the new payload" "$([ "$(cat "$T/new-status")" = 0 ] && [ "$(cat "$d/attention.json")" = new ] && echo ok || echo no)"
fi

# The trigger.
cat > "$T/sb" <<'S'
#!/bin/sh
printf '%s\n' "$*" > "$0.log"
exit "${SB_EXIT:-0}"
S
chmod +x "$T/sb"
g="$T/trig"
publish '{}' "$g" "$T/sb"; rc=$?
check "the trigger: exit 0" "$([ $rc -eq 0 ] && echo ok || echo no)" "rc=$rc"
check "the trigger: sketchybar gets the event" "$([ "$(cat "$T/sb.log")" = "--trigger simul_changed" ] && echo ok || echo no)" "$(cat "$T/sb.log" 2>&1)"
SB_EXIT=1 publish '{"next":1}' "$g" "$T/sb"; rc=$?
check "a refused trigger: the client exits 1" "$([ $rc -eq 1 ] && echo ok || echo no)" "rc=$rc"
check "a refused trigger: the file was still written" "$([ "$(cat "$g/attention.json")" = '{"next":1}' ] && echo ok || echo no)"
rm -f "$T/sb.log"
publish 'x' "$T/blocker/sub" "$T/sb"
check "a failed write does not trigger the bar" "$([ ! -e "$T/sb.log" ] && echo ok || echo no)"

[ "$failures" -eq 0 ]
