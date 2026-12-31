#!/bin/bash
# Runs every test suite of the plugin: each tests/*.test.luau with the plain
# `luau` CLI, each tests/*.test.sh with bash. Exits 1 when any check fails.
# Each line gives the seconds that the test took.
#
#   --skip tests/NAME.test.sh   leave out this test
#   --quick                     leave out the tests in `slow` below: about 280
#                               of 307 are left, in 3 to 4 minutes. The release
#                               gate runs these before a release goes live
#   --flaky FILE                run the tests that failed once more at the end,
#                               one at a time, and write to FILE those that then
#                               pass. A second failure exits 1 at once, and so
#                               does a sixth failed test: that is no matter of
#                               load.
set -u
skip=
quick=
flaky=
# The tests that took 4 s or more (2026-12-31: about 460 of 650 s), but for those that
# read the feed writer, the history and the folder moves.
slow=' bar bar-render deadline flaky_tests hindsight_layer history-reader host_remote kata_layer keep_awake kv_sweep layers
	probe_clone_work probe_ovnfs project_inventory_worker publish_release push reader release_gate remote_install restart
	run_layer_reader spheres spheres_lock_interop spheres_write tones update '
while [ $# -gt 0 ]; do
	case $1 in
	--quick)
		quick=1
		shift
		continue
		;;
	--skip) skip=$2 ;;
	--flaky) flaky=$2 ;;
	*) echo "usage: tests/run.sh [--quick] [--skip TEST] [--flaky FILE]" >&2; exit 2 ;;
	esac
	shift 2
done
if [ -n "$flaky" ]; then
	[[ $flaky = /* ]] || flaky=$PWD/$flaky
	: >"$flaky" || exit 1
fi
cd "$(dirname "$0")/.." || exit 1
# Run each test with bash by its path: omp's agent shell runs a bare `bash`
# itself, and that shell skips a script's EXIT trap when the script ends, so
# every test that cleans up with a trap would leave its temporary files.
bash_path=$(type -P bash)

# check TEST: run it and print its result; fails when a check in it fails. No
# test gets this script's stdin: a second run would find it empty.
check() {
	local out began=$SECONDS
	case $1 in
	*.luau)
		if ! out=$(luau "$1" 2>&1 </dev/null) || grep -q '^FAIL' <<< "$out"; then
			echo "FAIL $1"
			printf '%s\n' "$out" | grep -E '^FAIL|error|Error' | head -n 20
			return 1
		fi
		echo "ok $1 ($(printf '%s\n' "$out" | grep -c '^ok') checks, $((SECONDS - began)) s)"
		;;
	*)
		if ! out=$("$bash_path" "$1" 2>&1 </dev/null); then
			echo "FAIL $1"
			printf '%s\n' "$out" | tail -n 20
			return 1
		fi
		echo "ok $1 ($((SECONDS - began)) s)"
		printf '%s\n' "$out" | sed -n 's/^skipped:/  skipped:/p'
		;;
	esac
}

failed=()
# A pattern with no file stays as it is and fails: a whole suite is missing.
for t in tests/*.test.luau tests/*.test.sh; do
	[ "$t" != "$skip" ] || { echo "skipped $t"; continue; }
	name=${t#tests/}
	[[ -z $quick || $t != *.test.sh || ! $slow =~ [[:space:]]${name%.test.sh}[[:space:]] ]] || continue
	check "$t" && continue
	failed+=("$t")
	if [ -n "$flaky" ] && [ ${#failed[@]} -gt 5 ]; then
		echo "6 tests failed; more than 5 do not run again"
		exit 1
	fi
done
[ ${#failed[@]} -gt 0 ] || exit 0
[ -n "$flaky" ] || exit 1
for t in "${failed[@]}"; do
	echo "Running $t again."
	check "$t" && printf '%s\n' "$t" >>"$flaky" || exit 1
done
