#!/bin/bash
# The bar script (sketchybar/plugins/simul.sh) with a stub `sketchybar`:
# the pill-shape flag is a private file (mode 600) in a private folder,
# whatever the umask. Exits non-zero when a check fails.
set -u
cd "$(dirname "$0")/.." || exit 1
SCRIPT=sketchybar/plugins/simul.sh
command -v jq >/dev/null || { echo "FAIL jq is missing"; exit 1; }

tmp=$(mktemp -d "${TMPDIR:-/tmp}/bar-test.XXXXXX") || exit 1
trap 'chmod -R u+rwx "$tmp"; rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin"
cat >"$tmp/bin/sketchybar" <<'STUB'
#!/bin/bash
{ printf '%s\n' "$@"; echo "--end--"; } >>"$STUB_LOG"
STUB
chmod +x "$tmp/bin/sketchybar"

for line in 'SB=/opt/homebrew/bin/sketchybar' 'JQ=/opt/homebrew/bin/jq' '[[ -x "$JQ" ]] || JQ=/usr/bin/jq'; do
	grep -qxF "$line" "$SCRIPT" || { echo "FAIL a line of $SCRIPT changed; update this test: $line"; exit 1; }
done
# The same script with the stub for SketchyBar; JQ_PATH picks the jq.
sed -e "s|^SB=/opt/homebrew/bin/sketchybar\$|SB=$tmp/bin/sketchybar|" \
	-e "s|^JQ=/opt/homebrew/bin/jq\$|JQ=\${TEST_JQ:-/opt/homebrew/bin/jq}|" \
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
mode() { stat -f %Lp "$1" 2>/dev/null || stat -c %a "$1"; }
yes_no() { if eval "$1"; then echo ok; else echo no; fi; }

state="$tmp/state" # SIMUL_STATE
xdg="$tmp/xdg"     # XDG_STATE_HOME: the flags live in $xdg/sketchybar
mkdir -p "$state"
# bar: runs the script as a daemon would (umask 022); stderr to $tmp/err, the
# stub's calls to $tmp/log.
bar() {
	: >"$tmp/log"
	(umask 022; SIMUL_STATE="$state" XDG_STATE_HOME="$xdg" STUB_LOG="$tmp/log" \
		PATH="$tmp/bin:$PATH" SENDER=front_app_switched INFO=Finder \
		bash "$tmp/simul.sh" >/dev/null 2>"$tmp/err")
}
good() {
	local now
	now=$(date +%s)
	jq -n --argjson now "$now" '{schema: 2, live: true, at: $now, active: null,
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

[ "$failures" -eq 0 ]
