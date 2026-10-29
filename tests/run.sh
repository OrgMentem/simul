#!/bin/bash
# Runs every test suite of the plugin: each tests/*.test.luau with the plain
# `luau` CLI, each tests/*.test.sh with bash. Exits 1 when any check fails.
set -u
cd "$(dirname "$0")/.."
fail=0
for t in tests/*.test.luau; do
	out=$(luau "$t" 2>&1)
	rc=$?
	if [ $rc -ne 0 ] || printf '%s\n' "$out" | grep -q '^FAIL'; then
		echo "FAIL $t"
		printf '%s\n' "$out" | grep -E '^FAIL|error|Error' | head -n 20
		fail=1
	else
		echo "ok $t ($(printf '%s\n' "$out" | grep -c '^ok') checks)"
	fi
done
for t in tests/*.test.sh; do
	[ -e "$t" ] || continue
	if out=$(bash "$t" 2>&1); then
		echo "ok $t"
	else
		echo "FAIL $t"
		printf '%s\n' "$out" | tail -n 20
		fail=1
	fi
done
exit $fail
