#!/bin/bash
# Exercise the wrapper without Tern. A sandbox keeps its first environment.
set -euo pipefail
cd "$(dirname "$0")/.."
T=$(mktemp -d /tmp/simul-run.XXXXXX)
export T HOME="$T/home" TERN_SANDBOX="$T/sandbox" SIMUL_SANDBOX_NAME=play
unset SIMUL_FIXTURE_SCENARIO SIMUL_FIXTURE_DIR
runner=
feeder=
cleanup() {
	if [ -n "$runner" ]; then kill "$runner" 2>/dev/null || true; fi
	if [ -n "$feeder" ]; then kill "$feeder" 2>/dev/null || true; fi
	rm -rf "$T"
}
trap cleanup EXIT
fail() { echo "FAIL $*" >&2; exit 1; }

mkdir "$T/prototype"
run=$T/prototype/run
cp prototype/run "$run"
ln -s "$PWD/prototype/fixture.luau" "$PWD/prototype/transcripts" "$T/prototype/"
cat >"$TERN_SANDBOX" <<'SH'
#!/bin/bash
set -eu
host=$T/$4.host
case $5 in
	start)
		if [ ! -e "$host" ]; then
			printf '%s\n' "${SIMUL_FIXTURE_SCENARIO:-baseline}" "${SIMUL_FIXTURE_DIR:-}" >"$host"
		fi
		echo "$4" >"$T/last"
		if [ "${FAIL_START:-}" = 1 ]; then exit 19; fi ;;
	stop) rm -f "$host" ;;
	ctl) echo "$4 $6 $7 $8" >>"$T/commands" ;;
	*) exit 2 ;;
esac
SH
# Signal readiness before blocking. The test drives Enter or TERM only after
# it knows which child must have exited when the wrapper returns.
cat >"$T/prototype/feed" <<'SH'
#!/bin/bash
printf '%s\t%s\t%s\n' "$$" "$1" "$2" >"$T/ready"
exec sleep 30
SH
chmod +x "$TERN_SANDBOX" "$T/prototype/feed"
mkfifo "$T/input" "$T/ready"
exec 3<>"$T/input" 4<>"$T/ready"

"$TERN_SANDBOX" --front --plugin "$T" play start
for name in actions idle-lapse tiers midturn; do
	"$run" scenario "$name"
	echo "play plugins run plugin.simul.fixture-$name" >>"$T/expected"
done
for name in missing 'baseline policy'; do
	if "$run" scenario "$name" 2>/dev/null; then fail "accepted $name"; fi
done
diff -u "$T/expected" "$T/commands" || fail 'wrong scenario dispatch'

export SIMUL_FIXTURE_DIR="$T/existing folder"
mkdir "$T/original"
echo original >"$T/original/agent-9007.jsonl"
echo unrelated >"$T/original/agent-other.jsonl"
cp -R "$T/original" "$SIMUL_FIXTURE_DIR"
check_cleanup() {
	[ "$(cat "$T/play.host")" = baseline ] || fail 'perf disturbed the baseline'
	[ ! -e "$T/$(cat "$T/last").host" ] || fail 'perf sandbox still open'
	diff -r "$T/original" "$SIMUL_FIXTURE_DIR" || fail 'changed the parent or left transcripts behind'
}

for end in enter interrupt new-parent; do
	if [ "$end" = new-parent ]; then SIMUL_FIXTURE_DIR="$T/new folder/nested"; fi
	"$run" perf <&3 >"$T/log" &
	runner=$!
	IFS=$'\t' read -r -t 5 feeder dir pane <&4 || fail 'feeder did not start'
	host=$T/$(cat "$T/last").host
	[ "$(head -n 1 "$host")" = perf ] || fail 'reused the baseline host'
	[ "$(tail -n 1 "$host")" = "$dir" ] || fail 'host and feeder use different transcripts'
	[ "$(dirname "$dir")" = "$SIMUL_FIXTURE_DIR" ] || fail 'not a private subfolder'
	[ -s "$dir/agent-$pane.jsonl" ] || fail 'no transcript for the feeder'
	if [ "$end" != new-parent ]; then
		[ "$(cat "$SIMUL_FIXTURE_DIR/agent-9007.jsonl")" = original ] || fail 'overwrote an existing transcript'
	fi
	if [ "$end" != interrupt ]; then
		echo >&3
		wait "$runner" || fail 'normal exit failed'
	else
		kill -TERM "$runner"
		rc=0
		wait "$runner" || rc=$?
		[ "$rc" = 130 ] || fail "interrupt returned $rc instead of 130"
	fi
	runner=
	if kill -0 "$feeder" 2>/dev/null; then fail "feeder survived $end"; fi
	feeder=
	if [ "$end" = new-parent ]; then
		rmdir "$SIMUL_FIXTURE_DIR" || fail 'did not leave an empty parent'
		SIMUL_FIXTURE_DIR="$T/existing folder"
	fi
	check_cleanup
done

rm "$T/last"
rc=0
FAIL_START=1 "$run" perf </dev/null || rc=$?
[ "$rc" = 19 ] || fail 'did not report sandbox startup failure'
check_cleanup
