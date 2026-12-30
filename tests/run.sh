#!/bin/bash
# Runs every test suite of the plugin: each tests/*.test.luau with the plain
# `luau` CLI, each tests/*.test.sh with bash. Exits 1 when any check fails.
# Each line gives the seconds that the test took.
#
#   --skip tests/NAME.test.sh   leave out this test
#   --flaky FILE                run the tests that failed once more at the end,
#                               one at a time, and write to FILE those that then
#                               pass. A second failure exits 1, and so do more
#                               than 5 failed tests: that is no matter of load.
set -u
skip=
flaky=
while [ $# -gt 0 ]; do
	case $1 in
	--skip) skip=$2 ;;
	--flaky) flaky=$2 ;;
	*) echo "usage: tests/run.sh [--skip TEST] [--flaky FILE]" >&2; exit 2 ;;
	esac
	shift 2
done
cd "$(dirname "$0")/.." || exit 1
# Run each test with bash by its path: omp's agent shell runs a bare `bash`
# itself, and that shell skips a script's EXIT trap when the script ends, so
# every test that cleans up with a trap would leave its temporary files.
bash_path=$(type -P bash)

# check TEST: run it and print its result; fails when a check in it fails.
check() {
	local out began=$SECONDS
	case $1 in
	*.luau)
		if ! out=$(luau "$1" 2>&1) || printf '%s\n' "$out" | grep -q '^FAIL'; then
			echo "FAIL $1"
			printf '%s\n' "$out" | grep -E '^FAIL|error|Error' | head -n 20
			return 1
		fi
		echo "ok $1 ($(printf '%s\n' "$out" | grep -c '^ok') checks, $((SECONDS - began)) s)"
		;;
	*)
		if ! out=$("$bash_path" "$1" 2>&1); then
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
for t in tests/*.test.luau tests/*.test.sh; do
	[ -e "$t" ] || continue
	[ "$t" != "$skip" ] || { echo "skipped $t"; continue; }
	check "$t" || failed+=("$t")
done
[ ${#failed[@]} -gt 0 ] || exit 0
[ -n "$flaky" ] || exit 1
if [ ${#failed[@]} -gt 5 ]; then
	echo "${#failed[@]} tests failed; more than 5 do not run again"
	exit 1
fi
for t in "${failed[@]}"; do
	echo "Running $t again."
	check "$t" || exit 1
done
printf '%s\n' "${failed[@]}" >"$flaky"
