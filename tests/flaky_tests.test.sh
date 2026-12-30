#!/bin/bash
# tests/run.sh on a small folder of tests, with a stand-in for luau, and the
# list that tools/flaky-tests keeps.
set -euo pipefail
cd "$(dirname "$0")/.."
src=$PWD
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
fail() { printf 'FAIL %s\n' "$*" >&2; exit 1; }
ok() { printf 'ok   %s\n' "$*"; }
run() { if out=$("$@" 2>&1); then rc=0; else rc=$?; fi; }

mkdir -p "$tmp"/{bin,plugin/tests,caller/records,fails}
printf '#!/bin/sh\nexec sh "$1"\n' >"$tmp/bin/luau"
chmod +x "$tmp/bin/luau"
export PATH=$tmp/bin:$PATH
runner=$tmp/plugin/tests/run.sh
cp tests/run.sh "$runner"
cd "$tmp/plugin/tests"
# Each test notes its run, and fails as often as its file in $tmp/fails has lines.
for n in 1 2 3 4 5 6 7; do
	printf 'echo "${0##*/}" >>"%s/ran"\nf="%s/fails/${0##*/}"\n[ -s "$f" ] || exit 0\nsed 1d "$f" >"$f.next"\nmv "$f.next" "$f"\nexit 1\n' "$tmp" "$tmp" >"f$n.test.sh"
done
echo 'echo "ok   one"' >a.test.luau
# plan NAME=TIMES...: these tests fail so many times.
plan() {
	local each
	rm -f "$tmp"/fails/* "$tmp/ran"
	for each; do seq "${each#*=}" >"$tmp/fails/${each%=*}.test.sh"; done
}
cd "$tmp/caller"

# macOS's Bash 3.2 and the one on PATH.
for bash in /bin/bash "$(type -P bash)"; do
	plan f2=1 f3=2
	run "$bash" "$runner" --flaky records/flaky
	[ "$rc" = 1 ] && [ "$(<records/flaky)" = tests/f2.test.sh ] || fail "one of two passes: $rc: $(<records/flaky): $out"
	plan
	run "$bash" "$runner" --flaky records/flaky
	[ "$rc" = 0 ] && [ ! -s records/flaky ] || fail "old names stay: $rc: $(<records/flaky)"
	plan f1=1 f2=1 f3=1 f4=1 f5=1 f6=1
	run "$bash" "$runner" --flaky records/flaky
	[ "$rc" = 1 ] && [ "$(tail -n 1 "$tmp/ran")" = f6.test.sh ] || fail "a sixth failure: $rc: $(<"$tmp/ran")"
	plan f1=1 f2=1 f3=1 f4=1 f5=1 f6=1
	run "$bash" "$runner"
	[ "$rc" = 1 ] && [ "$(tail -n 1 "$tmp/ran")" = f7.test.sh ] || fail "by hand every test runs: $rc: $(<"$tmp/ran")"
done
ok 'the file names the tests that passed on their second run, and a sixth failure stops the run'

plan
echo 'while read -r line; do echo "FAIL $line"; done' >"$tmp/plugin/tests/b.test.luau"
run bash "$runner" --flaky records/flaky <<< record
[ "$rc" = 0 ] && [ ! -s records/flaky ] || fail "a test read stdin: $rc: $out"
ok 'no test reads the stdin of the runner'

# Output that is larger than a pipe holds, with the caller's pipefail.
echo 'echo "FAIL big"; head -c 1000000 /dev/zero | tr "\0" a; echo' >"$tmp/plugin/tests/b.test.luau"
run env SHELLOPTS=pipefail bash "$runner" --flaky records/flaky
[ "$rc" = 1 ] && [ ! -s records/flaky ] || fail "a failure before much output: $rc"
ok 'a failure counts whatever comes after it'

rm "$tmp"/plugin/tests/*.test.luau
run bash "$runner"
[ "$rc" = 1 ] || fail "no Luau tests: $rc: $out"
ok 'a suite with no tests fails'

list=$tmp/new/a=b.tsv
note() { run "$src/tools/flaky-tests" "$@"; }
note "$list" 1.1 </dev/null
[ "$rc" = 0 ] && [ -z "$out" ] && [ ! -e "$list" ] || fail "nothing to say: $rc: $out"
note "$list" 1.1 <<< $'a\tb\na\tc\n%s \\n "q" \xe2\x9c\x93 \xff\n1e1'
[ "$rc" = 0 ] && [ "$out" = $'FLAKY: failed, then passed alone: a\tb
FLAKY: failed, then passed alone: a\tc
FLAKY: failed, then passed alone: %s \\n "q" \xe2\x9c\x93 \xff
FLAKY: failed, then passed alone: 1e1' ] || fail "names: $rc: $out"
cd "$tmp/new"
note a=b.tsv 1.10 <<< 10
[ "$out" = 'FLAKY: failed, then passed alone: 10' ] || fail "a version or a name as a number: $out"
note a=b.tsv 1.10 <<< 10
[ "${out#*$'\n'}" = 'FLAKY AGAIN: 2 times (1.10, 1.10): 10. Repair it, then delete its lines from a=b.tsv' ] || fail "again: $out"
ok 'the list keeps every name as it is'
printf '2026-01-01\t1\told' >edited.tsv
note edited.tsv 1 <<< new
[ "$out" = $'FLAKY: failed, then passed alone: old\nFLAKY: failed, then passed alone: new' ] || fail "after an edit: $out"
ok 'a last line without its end stays a line'

name=$(printf '%5000s' '' | tr ' ' n)
for writer in 1 2 3 4; do
	for n in {1..40}; do echo "$writer $n $name"; done | "$src/tools/flaky-tests" both.tsv 1 >/dev/null &
done
wait
[ "$(grep -cE "^[0-9-]{10}"$'\t1\t'"[1-4] [0-9]+ n{5}" both.tsv)" = 160 ] && [ "$(wc -l <both.tsv | tr -d ' ')" = 160 ] ||
	fail 'writers at the same time mixed their lines'
ok 'writers at the same time keep their lines whole'

chmod a-w both.tsv
if [ ! -w both.tsv ]; then
	note both.tsv 1 <<< more
	[ "$rc" = 1 ] && [[ $out == 'flaky-tests: '* ]] || fail "a read-only list: $rc: $(cut -c1-200 <<< "$out")"
	ok 'a list that cannot be written is an error'
	mkdir closed
	chmod a-x closed
	note closed/list.tsv 1 </dev/null
	chmod a+x closed
	[ "$rc" = 1 ] && [[ $out == 'flaky-tests: '* ]] || fail "a closed folder: $rc: $out"
	ok 'a list that cannot be read is an error'
fi
