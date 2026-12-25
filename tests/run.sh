#!/bin/bash
# Runs every test suite of the plugin: each tests/*.test.luau with the plain
# `luau` CLI, each tests/*.test.sh with bash. Exits 1 when any check fails.
# Each line gives the seconds that the test took. --skip tests/NAME.test.sh
# leaves out one of them.
set -u
skip=
[ "${1:-}" != --skip ] || skip=$2
cd "$(dirname "$0")/.."
fail=0
for t in tests/*.test.luau; do
	began=$SECONDS
	out=$(luau "$t" 2>&1)
	rc=$?
	if [ $rc -ne 0 ] || printf '%s\n' "$out" | grep -q '^FAIL'; then
		echo "FAIL $t"
		printf '%s\n' "$out" | grep -E '^FAIL|error|Error' | head -n 20
		fail=1
	else
		echo "ok $t ($(printf '%s\n' "$out" | grep -c '^ok') checks, $((SECONDS - began)) s)"
	fi
done
# Run each test with bash by its path: omp's agent shell runs a bare `bash`
# itself, and that shell skips a script's EXIT trap when the script ends, so
# every test that cleans up with a trap would leave its temporary files.
bash_path=$(type -P bash)
for t in tests/*.test.sh; do
	[ -e "$t" ] || continue
	[ "$t" != "$skip" ] || { echo "skipped $t"; continue; }
	began=$SECONDS
	if out=$("$bash_path" "$t" 2>&1); then
		echo "ok $t ($((SECONDS - began)) s)"
		printf '%s\n' "$out" | sed -n 's/^skipped:/  skipped:/p'
	else
		echo "FAIL $t"
		printf '%s\n' "$out" | tail -n 20
		fail=1
	fi
done
exit $fail
