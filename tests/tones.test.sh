#!/bin/bash
# The cache vectors of tests/samples/tones.json through the real bar script
# (sketchybar/plugins/agent_radar.sh): each becomes the only entry of an
# attention.json, and the first marker's colour and height must match the tone
# the vector expects. One more check ties the Luau model to the same vectors:
# tests/tones.test.luau lists them too, and the lists must be equal.
#
# Only a stub `sketchybar` runs, never the real bar. The script prefers
# /opt/homebrew/bin/sketchybar, so the test runs a copy whose SB line names
# the stub; the rest of the script is untouched. Exits 1 on any mismatch.
set -u
cd "$(dirname "$0")/.."

SCRIPT=sketchybar/plugins/agent_radar.sh
VECTORS=tests/samples/tones.json
command -v jq >/dev/null || { echo "FAIL jq is missing"; exit 1; }

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin" "$tmp/state"

# The stub records every argument on its own line, a call ends with `--end--`.
cat >"$tmp/bin/sketchybar" <<'STUB'
#!/bin/bash
{ printf '%s\n' "$@"; echo "--end--"; } >>"$STUB_LOG"
STUB
chmod +x "$tmp/bin/sketchybar"

# The same script with its SB line pointing at the stub.
if ! grep -qx 'SB=/opt/homebrew/bin/sketchybar' "$SCRIPT"; then
	echo "FAIL the SB line of $SCRIPT changed; update this test"
	exit 1
fi
sed "s|^SB=/opt/homebrew/bin/sketchybar\$|SB=$tmp/bin/sketchybar|" "$SCRIPT" >"$tmp/agent_radar.sh"

# The script's own constants.
const() { sed -n "s/^$1=\([^ ]*\).*/\1/p" "$SCRIPT"; }
AMBER=$(const AMBER) RED=$(const RED) DOT=$(const DOT)
AMBER_SEEN=$(const AMBER_SEEN) RED_SEEN=$(const RED_SEEN) DOT_SEEN=$(const DOT_SEEN)
LINE_MIN=$(const LINE_MIN) LINE_MAX=$(const LINE_MAX)

fail=0
mismatch() {
	echo "FAIL $1: $2"
	fail=1
}

# The Luau model lists the same vectors, line for line (the fill as a
# percentage): the Luau side runs them through Model.clock.
dump_json() {
	jq -r '.[] | [.name, (.left | tostring), (.ttl | tostring), .state, (.seen | tostring), .expect.tone, (.expect.fill * 100 | round | tostring)] | join("|")' "$VECTORS"
}
if command -v luau >/dev/null; then
	if [ "$(luau tests/tones.test.luau -a dump 2>&1)" != "$(dump_json)" ]; then
		mismatch "vector lists" "tests/tones.test.luau and $VECTORS differ"
	else
		echo "ok   the Luau test lists the same vectors"
	fi
else
	mismatch "vector lists" "luau is missing"
fi

count=$(jq length "$VECTORS")
i=0
while [ "$i" -lt "$count" ]; do
	vec=$(jq -c ".[$i]" "$VECTORS")
	i=$((i + 1))
	name=$(jq -r .name <<<"$vec")
	tone=$(jq -r .expect.tone <<<"$vec")
	fill=$(jq -r .expect.fill <<<"$vec")
	seen=$(jq -r .seen <<<"$vec")

	# The script reads the clock itself, so the deadline is computed from the
	# second the script then runs in: when the second changes in between, the
	# vector runs again.
	got_color="" got_height="" tries=0
	while [ "$tries" -lt 5 ]; do
		tries=$((tries + 1))
		t0=$(date +%s)
		jq -n --argjson vec "$vec" --argjson now "$t0" '{
			schema: 2, live: true, at: $now, active: null,
			queue: [{
				pane: 1, project: "ledger-app", title: null, state: $vec.state,
				deadline: (if $vec.left == null then null else $now + $vec.left end),
				ttl: $vec.ttl, since: $now, seen: $vec.seen
			}]
		}' >"$tmp/state/attention.json"
		: >"$tmp/log"
		AGENT_RADAR_STATE="$tmp/state" XDG_STATE_HOME="$tmp/state" STUB_LOG="$tmp/log" \
			PATH="$tmp/bin:$PATH" SENDER=front_app_switched INFO=Finder \
			bash "$tmp/agent_radar.sh" >/dev/null 2>&1
		[ "$(date +%s)" = "$t0" ] || continue
		got_color=$(grep -m1 '^label.background.color=' "$tmp/log")
		got_height=$(grep -m1 '^label.background.height=' "$tmp/log")
		break
	done
	if [ -z "$got_color" ]; then
		mismatch "$name" "the bar script drew no marker"
		continue
	fi

	# The expected marker: a cold one is a dot of the stub height; any other
	# drains with the fill. Seen markers are faded.
	case "$tone$seen" in
	warmfalse | unknownfalse) want_color=$AMBER ;;
	warmtrue | unknowntrue) want_color=$AMBER_SEEN ;;
	expiringfalse) want_color=$RED ;;
	expiringtrue) want_color=$RED_SEEN ;;
	coldfalse) want_color=$DOT ;;
	coldtrue) want_color=$DOT_SEEN ;;
	*) want_color="" ;;
	esac
	if [ "$tone" = cold ]; then
		want_height=$LINE_MIN
	else
		want_height=$(jq -n --argjson min "$LINE_MIN" --argjson max "$LINE_MAX" --argjson f "$fill" '($min + ($max - $min) * $f) | round')
	fi

	if [ "$got_color" != "label.background.color=$want_color" ] || [ "$got_height" != "label.background.height=$want_height" ]; then
		mismatch "$name" "bar drew $got_color $got_height, want color $want_color height $want_height ($tone)"
	else
		echo "ok   $name"
	fi
done

if [ "$fail" -ne 0 ]; then
	exit 1
fi
echo "all checks passed"
