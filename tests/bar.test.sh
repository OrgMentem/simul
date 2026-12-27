#!/bin/bash
# The bar script (connectors/sketchybar/plugins/simul.sh) with a stub `sketchybar`:
# the pill-shape flag and the problem note are private files (mode 600) in a
# private folder, whatever the umask; a file the bar cannot use (not JSON, not
# schema 3, not readable) or a missing jq hides the pill and says why once on
# stderr, with the file's path and how to align export_dir with
# SIMUL_STATE; a missing file, which Simul not running also leaves, is quiet; a
# healthy file clears the note; the markers it drew are written beside the file
# for the marker commands. Exits non-zero when a check fails.
set -u
cd "$(dirname "$0")/.." || exit 1
SCRIPT=connectors/sketchybar/plugins/simul.sh
command -v jq >/dev/null || { echo "FAIL jq is missing"; exit 1; }

tmp=$(mktemp -d "${TMPDIR:-/tmp}/bar-test.XXXXXX") || exit 1
trap 'chmod -R u+rwx "$tmp"; rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin"
# The stub logs each call; STUB_EXIT rejects it (logged, not applied). It keeps
# the bar's drawing state for `simul` from applied `--set simul … drawing=X`
# calls, plus the first marker's state and hidden icon for draw confirmation.
cat >"$tmp/bin/sketchybar" <<'STUB'
#!/bin/bash
if [ "${1:-}" = --query ]; then
	if [ "$2" = simul.m0 ]; then
		printf '{"geometry":{"drawing":"%s"},"icon":{"value":"%s"}}\n' \
			"$(cat "$STUB_LOG.m0" 2>/dev/null || echo off)" "$(cat "$STUB_LOG.icon" 2>/dev/null)"
	else
		printf '{"geometry":{"drawing":"%s"}}\n' "$(cat "$STUB_LOG.drawing" 2>/dev/null || echo off)"
	fi
	exit 0
fi
{ printf '%s\n' "$@"; echo "--end--"; } >>"$STUB_LOG"
[ "${STUB_EXIT:-0}" = 0 ] || exit "$STUB_EXIT"
item=""
for arg in "$@"; do
	case "$arg" in
	--set) item=next ;;
	--*) item="" ;;
	*)
		if [ "$item" = next ]; then
			item=$arg
		elif [ "$item" = simul ] && [ "${arg#drawing=}" != "$arg" ]; then
			printf '%s' "${arg#drawing=}" >"$STUB_LOG.drawing"
		elif [ "$item" = simul.m0 ]; then
			case "$arg" in
			drawing=*) printf '%s' "${arg#drawing=}" >"$STUB_LOG.m0" ;;
			icon=*) printf '%s' "${arg#icon=}" >"$STUB_LOG.icon" ;;
			esac
		fi
		;;
	esac
done
exit 0
STUB
chmod +x "$tmp/bin/sketchybar"

for line in 'JQ=/opt/homebrew/bin/jq' '[[ -x "$JQ" ]] || JQ=/usr/bin/jq'; do
	grep -qxF "$line" "$SCRIPT" || { echo "FAIL a line of $SCRIPT changed; update this test: $line"; exit 1; }
done
# The same script with TEST_JQ and TEST_JQ2 picking the jq; SKETCHYBAR names
# the stub.
sed -e "s|^JQ=/opt/homebrew/bin/jq\$|JQ=\${TEST_JQ:-/opt/homebrew/bin/jq}|" \
	-e 's|^\[\[ -x "\$JQ" \]\] \|\| JQ=/usr/bin/jq$|[[ -x "$JQ" ]] \|\| JQ=${TEST_JQ2:-/usr/bin/jq}|' \
	"$SCRIPT" >"$tmp/simul.sh"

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
yes_no() { if eval "$1"; then echo ok; else echo no; fi; }

state="$tmp/state" # SIMUL_STATE
xdg="$tmp/xdg"     # XDG_STATE_HOME: the flags live in $xdg/sketchybar
mkdir -p "$state"
# bar: runs the script as a daemon would (umask 022); stderr to $tmp/err, the
# stub's calls to $tmp/log.
bar() {
	: >"$tmp/log"
	(umask 022; SIMUL_STATE="$state" XDG_STATE_HOME="$xdg" STUB_LOG="$tmp/log" \
		PATH="$tmp/bin:$PATH" SKETCHYBAR="$tmp/bin/sketchybar" SENDER=front_app_switched INFO=Finder SIMUL_LSAPPINFO="$tmp/no-lsappinfo" \
		bash "$tmp/simul.sh" >/dev/null 2>"$tmp/err")
}
good() {
	local now
	now=$(date +%s)
	jq -n --argjson now "$now" '{schema: 3, live: true, at: $now, active: null,
		queue: [{pane: 1, project: "ledger-app", title: null, state: "warm", deadline: ($now + 600), ttl: 3600, since: $now, seen: false}]}' >"$state/attention.json"
}
DIAG="$xdg/sketchybar/simul-diagnosed"
SHOWN="$xdg/sketchybar/simul-shown"

# A healthy file draws the pill; the flag is private, in a private folder.
good
bar
check "a healthy file draws the pill" "$(yes_no 'grep -qx "drawing=on" "$tmp/log"')"
check "the shown flag is mode 600" "$(yes_no '[ "$(mode "$SHOWN")" = 600 ]')" "$(mode "$SHOWN" 2>&1)"
check "the folder made for the flag is mode 700" "$(yes_no '[ "$(mode "$xdg/sketchybar")" = 700 ]')" "$(mode "$xdg/sketchybar" 2>&1)"
check "a healthy file says nothing" "$(yes_no '[ ! -s "$tmp/err" ]')" "$(cat "$tmp/err")"
# A shape change rewrites an older, wider flag too.
chmod 644 "$SHOWN"; printf 'old|1|0|false' >"$SHOWN"
bar
check "a rewritten shown flag is mode 600 again" "$(yes_no '[ "$(mode "$SHOWN")" = 600 ]')" "$(mode "$SHOWN")"

# The markers the bar drew (bar-markers, beside attention.json): the file's
# time, the window and the panes in marker order, lines first and cold dots
# last; mode 600; gone once nothing is drawn.
MARKERS="$state/bar-markers"
now=$(date +%s)
printf '{"schema":3,"live":true,"at":%s,"window":"2","queue":[
 {"pane":31,"project":"a","state":"cold","deadline":%s,"ttl":3600,"since":1},
 {"pane":32,"project":"b","state":"warm","deadline":%s,"ttl":3600,"since":1},
 {"pane":33,"project":"c","state":"warm","deadline":%s,"ttl":3600,"since":1}]}' "$now" "$((now - 10))" "$((now + 900))" "$((now + 1800))" >"$state/attention.json"
bar
check "the drawn markers: the file's time, the window and the panes, lines before dots" "$(yes_no '[ "$(cat "$MARKERS")" = "$now 2 32 33 31" ]')" "$(cat "$MARKERS" 2>&1)"
check "the drawn markers file is mode 600" "$(yes_no '[ "$(mode "$MARKERS")" = 600 ]')" "$(mode "$MARKERS" 2>&1)"
check "no tmp file is left beside it" "$(yes_no '[ -z "$(ls -A "$state" | grep tmp)" ]')"
# The bar's draw is what the file keeps: a run that cannot draw removes it, and
# between runs nothing reorders it (the commands read this file, not a clock).
# SketchyBar rejects an update: the old markers stay on screen, so the old map stays.
printf '{"schema":3,"live":true,"at":%s,"window":"2","queue":[{"pane":99,"project":"z","state":"warm","deadline":%s,"ttl":3600,"since":1}]}' "$now" "$((now + 900))" >"$state/attention.json"
before=$(cat "$MARKERS")
STUB_EXIT=1 bar
check "a rejected draw keeps the previous markers file" "$(yes_no '[ "$(cat "$MARKERS")" = "$before" ]')" "$(cat "$MARKERS" 2>&1)"
check "a rejected draw leaves no tmp file" "$(yes_no '[ -z "$(ls -A "$state" | grep tmp)" ]')"
bar
check "the next accepted draw replaces it" "$(yes_no '[ "$(cat "$MARKERS")" = "$now 2 99" ]')" "$(cat "$MARKERS" 2>&1)"
printf '{"schema":3,"live":true,"at":%s,"queue":[{"pane":5,"project":"a","state":"warm","deadline":%s,"ttl":3600,"since":1}]}' "$now" "$((now + 900))" >"$state/attention.json"
bar
check "a file with no window names none" "$(yes_no '[ "$(cat "$MARKERS")" = "$now - 5" ]')" "$(cat "$MARKERS" 2>&1)"
printf '{"schema":3,"live":true,"at":%s,"window":"main","queue":[]}' "$now" >"$state/attention.json"
bar
check "an empty queue removes the drawn markers" "$(yes_no '[ ! -e "$MARKERS" ]')"
good
bar
check "a drawn pill writes them again" "$(yes_no '[ -s "$MARKERS" ]')"
# SketchyBar rejects the hide: the markers stay on screen, so the map stays and
# the flag stays, and the next accepted run hides and removes both.
printf '{"schema":3,"live":true,"at":%s,"window":"main","queue":[]}' "$now" >"$state/attention.json"
before=$(cat "$MARKERS")
STUB_EXIT=1 bar
check "a rejected hide keeps the drawn markers" "$(yes_no '[ "$(cat "$MARKERS")" = "$before" ]')" "$(cat "$MARKERS" 2>&1)"
check "a rejected hide keeps the shown flag, so the hide is tried again" "$(yes_no '[ -e "$SHOWN" ]')"
bar
check "the next accepted hide removes the markers and the flag" "$(yes_no '[ ! -e "$MARKERS" ] && [ ! -e "$SHOWN" ]')"
good
bar
printf 'not json' >"$state/attention.json"
bar
check "a file the bar cannot use removes them" "$(yes_no '[ ! -e "$MARKERS" ]')"
# A map left with nothing drawn (no flag) is removed too.
printf '%s 2 1\n' "$now" >"$MARKERS"
rm -f "$SHOWN"
bar
check "a map with nothing drawn is removed" "$(yes_no '[ ! -e "$MARKERS" ]')"
rm -f "$DIAG"
good
bar

# Not JSON: hidden, said once, with the path and the alignment.
printf 'not json' >"$state/attention.json"
bar
check "not JSON: the pill is hidden" "$(yes_no 'grep -qx "drawing=off" "$tmp/log"')"
check "not JSON: the flag is gone" "$(yes_no '[ ! -e "$SHOWN" ]')"
check "not JSON: stderr names the file" "$(yes_no 'grep -qF "$state/attention.json" "$tmp/err"')" "$(cat "$tmp/err")"
check "not JSON: stderr names SIMUL_STATE and export_dir" "$(yes_no 'grep -q SIMUL_STATE "$tmp/err" && grep -q export_dir "$tmp/err"')"
check "not JSON: the note is mode 600" "$(yes_no '[ "$(mode "$DIAG")" = 600 ]')" "$(mode "$DIAG" 2>&1)"
bar
check "not JSON: the same problem is not said again" "$(yes_no '[ ! -s "$tmp/err" ]')" "$(cat "$tmp/err")"

# A healthy file clears the note, so the problem is said again when it returns.
good
bar
check "a healthy file clears the note" "$(yes_no '[ ! -e "$DIAG" ]')"
printf 'not json' >"$state/attention.json"
bar
check "the problem is said again after a healthy run" "$(yes_no '[ -s "$tmp/err" ]')"

# Another schema.
printf '{"schema":1,"live":true,"at":%s,"queue":[]}' "$(date +%s)" >"$state/attention.json"
bar
check "schema 1: said, with the file" "$(yes_no 'grep -q "schema 3" "$tmp/err" && grep -qF "$state/attention.json" "$tmp/err"')" "$(cat "$tmp/err")"
printf '[]' >"$state/attention.json"
rm -f "$DIAG"
bar
check "not an object: said" "$(yes_no 'grep -q "schema 3" "$tmp/err"')"
: >"$state/attention.json"
rm -f "$DIAG"
bar
check "an empty file: said" "$(yes_no 'grep -q "schema 3" "$tmp/err"')"

# The two real shapes of a file that stops exporting: a window writes
# `queue: null` and `active: null`, the host half omits both. Both are quiet.
rm -f "$DIAG"
now=$(date +%s)
printf '{"schema":3,"live":false,"at":%s,"window":"main","queue":null,"active":null}' "$now" >"$state/attention.json"
bar
check "live false with queue null (a window's stop) is quiet" "$(yes_no '[ ! -s "$tmp/err" ] && [ ! -e "$DIAG" ]')" "$(cat "$tmp/err")"
printf '{"schema":3,"live":false,"at":%s}' "$now" >"$state/attention.json"
bar
check "live false with no queue (the host's mark) is quiet" "$(yes_no '[ ! -s "$tmp/err" ] && [ ! -e "$DIAG" ]')" "$(cat "$tmp/err")"
printf '{"schema":3,"live":true,"at":%s,"queue":null}' "$now" >"$state/attention.json"
bar
check "live true with no queue is still a bad file" "$(yes_no 'grep -q "schema 3" "$tmp/err"')"
# Only `live: false` hides quietly: a missing or non-boolean `live` is a bad file.
rm -f "$DIAG"
printf '{"schema":3,"at":%s,"queue":[{"pane":1,"project":"p"}]}' "$now" >"$state/attention.json"
bar
check "a file with no live field is a bad file, said" "$(yes_no 'grep -q "schema 3" "$tmp/err"')" "$(cat "$tmp/err")"
check "a file with no live field hides the pill" "$(yes_no 'grep -qx "drawing=off" "$tmp/log" || [ ! -s "$tmp/log" ]')"
rm -f "$DIAG"
printf '{"schema":3,"live":"false","at":%s,"queue":[]}' "$now" >"$state/attention.json"
bar
check "a live that is not a boolean is a bad file, said" "$(yes_no 'grep -q "schema 3" "$tmp/err"')" "$(cat "$tmp/err")"
rm -f "$DIAG"
printf '{"schema":3,"live":null,"at":%s,"queue":[]}' "$now" >"$state/attention.json"
bar
check "a null live is a bad file, said" "$(yes_no 'grep -q "schema 3" "$tmp/err"')" "$(cat "$tmp/err")"

# Healthy empty queue, a file that says live false and a stale file are quiet.
rm -f "$DIAG"
now=$(date +%s)
printf '{"schema":3,"live":true,"at":%s,"queue":[]}' "$now" >"$state/attention.json"
bar
check "an empty queue is quiet" "$(yes_no '[ ! -s "$tmp/err" ]')" "$(cat "$tmp/err")"
printf '{"schema":3,"live":false,"at":%s,"queue":[]}' "$now" >"$state/attention.json"
bar
check "live false is quiet" "$(yes_no '[ ! -s "$tmp/err" ]')" "$(cat "$tmp/err")"
printf '{"schema":3,"live":true,"at":%s,"queue":[{"pane":1,"project":"p"}]}' "$((now - 1000))" >"$state/attention.json"
bar
check "a stale file is quiet" "$(yes_no '[ ! -s "$tmp/err" ]')" "$(cat "$tmp/err")"

# No file at all is what export off looks like: quiet.
rm -f "$state/attention.json" "$DIAG"
bar
check "no file is quiet" "$(yes_no '[ ! -s "$tmp/err" ] && [ ! -e "$DIAG" ]')" "$(cat "$tmp/err")"

# A file this user cannot read.
if [ "$(id -u)" = 0 ]; then
	echo "skip an unreadable file (root reads everything)"
else
	good
	bar # draws the pill
	chmod 000 "$state/attention.json"
	bar
	check "unreadable: the pill is hidden" "$(yes_no 'grep -qx "drawing=off" "$tmp/log"')"
	check "unreadable: said with the file" "$(yes_no 'grep -q "cannot read" "$tmp/err" && grep -qF "$state/attention.json" "$tmp/err"')" "$(cat "$tmp/err")"
	chmod 600 "$state/attention.json"
fi

# jq in neither place: the pill is hidden, not left as it was, and it is said.
good
bar # draws the pill
TEST_JQ="$tmp/no-jq" TEST_JQ2="$tmp/no-jq-either" bar
check "no jq: the pill is hidden" "$(yes_no 'grep -qx "drawing=off" "$tmp/log"')"
check "no jq: the bar confirms the hide, so the flag and the markers go" "$(yes_no '[ ! -e "$SHOWN" ] && [ ! -e "$MARKERS" ]')"
check "no jq: said, with the file and the install step" "$(yes_no 'grep -q "jq is not" "$tmp/err" && grep -q "brew install jq" "$tmp/err" && grep -qF "$state/attention.json" "$tmp/err"')" "$(cat "$tmp/err")"
TEST_JQ="$tmp/no-jq" TEST_JQ2="$tmp/no-jq-either" bar
check "no jq: said once" "$(yes_no '[ ! -s "$tmp/err" ]')"

[ "$failures" -eq 0 ]
