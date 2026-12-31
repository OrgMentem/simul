#!/bin/bash
# tools/release-gate on a small release folder, with stand-ins for `bun test`,
# omp and luau: when it runs the spheres Bun tests, and the record it leaves
# for the next gate and for tools/publish-release.
set -euo pipefail
cd "$(dirname "$0")/.."
for tool in bun jq perl; do
	command -v "$tool" >/dev/null || { echo "skipped: $tool is not installed"; exit 0; }
done
real_bun=$(type -P bun)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
fail() { printf 'FAIL %s\n' "$*" >&2; exit 1; }
ok() { printf 'ok   %s\n' "$*"; }

# The caller may be a release itself.
for name in $(compgen -e | grep -E '^(TERN_|SIMUL_|OMP_|PI_|XDG_)'); do unset "$name"; done
state=$tmp/state
export HOME=$tmp/home SIMUL_RELEASE_GATE_STATE=$state SIMUL_HEAVY_TESTS_LOCK=$tmp/heavy.lock
mkdir "$HOME" "$tmp/bin"
# `bun test` notes its folder and its options, then passes or fails as told. A
# whole run also leaves the report $tmp/report, when there is one.
cat >"$tmp/bin/bun" <<S
#!/bin/sh
[ "\$1" = test ] || exec '$real_bun' "\$@"
echo "\${PWD##*/}: \$*" >>'$tmp/ran'
for last; do :; done
case \$last in
--reporter-outfile=*) [ ! -e '$tmp/report' ] || cp '$tmp/report' "\${last#*=}"; exit "\$(cat '$tmp/result')" ;;
esac
! grep -qxF "\$last" '$tmp/fails-alone'
S
printf '#!/bin/sh\ncat "%s"\n' "$tmp/omp-version" >"$tmp/bin/omp"
printf '#!/bin/sh\n' >"$tmp/bin/luau"
chmod +x "$tmp/bin"/*
export PATH=$tmp/bin:$PATH
git config --global core.autocrlf true # HOME is the test's: the gate reads the bytes of the commit
echo omp/1 >"$tmp/omp-version"
: >"$tmp/fails-alone"

release=$tmp/release
mkdir -p "$release"/{bin,tools,spheres/tools,spheres/probes,tests/fixtures/spheres}
for file in tools/{release-gate,flaky-tests,heavy-tests-lock,omp-agent-dir.sh} spheres/tools/release-version.py tests/spheres.test.sh; do
	cp "$file" "$release/$file"
done
versions() { printf 'version = "%s"\n' "$1" | tee "$release/plugin.toml" >"$release/spheres/plugin.toml"; }
versions 1.0.0
echo pass >"$release/tools/spheres-copy"
touch "$release"/tests/fixtures/spheres/{wrap.sh,fixtures.luau} "$release/spheres/probes/oracle.ts"
printf '#!/bin/sh\necho \x27{"spheres_file":{"present":true}}\x27\n' >"$release/bin/simul"
chmod +x "$release/bin/simul"
# The commit whose quick public tests the gate runs: a stand-in runner that
# notes its run, and fails or names a flaky test as told.
source=$tmp/source
git init -q "$source"
mkdir "$source/tests"
echo 'tests/run.sh export-ignore' >"$source/.git/info/attributes" # changes nothing: the gate reads the commit
cat >"$source/tests/run.sh" <<S
#!/bin/sh
echo "\$*" >>'$tmp/quick'
! grep -q "\$(printf '\\r')" tests/run.sh || exit 1
echo 'ok tests/fine.test.sh (0 s)'
[ ! -s '$tmp/quick-flaky' ] || cat '$tmp/quick-flaky' >>"\$3"
[ ! -e '$tmp/quick-fails' ] || { echo 'FAIL tests/client_size.test.sh'; exit 1; }
S
git -C "$source" add tests/run.sh
git -C "$source" -c user.name=t -c user.email=t@example.com commit -qm one
commit=$(git -C "$source" rev-parse HEAD)
rm -r "$source/tests" # the gate reads the commit, not the checkout
tree() { printf '{"tree":"%s","repo":"%s","commit":"%s"}\n' "$1" "$source" "$commit" >"$release/.tern-release.json"; }

# gate NAME RESULT EXIT RUNS RECORD: the Bun tests give RESULT; the gate exits
# with EXIT, ran them RUNS times and leaves RECORD (its lines joined by spaces).
gate() {
	local rc=0
	: >"$tmp/ran"
	echo "$2" >"$tmp/result"
	TERN_RELEASE_DIR=$release bash "$release/tools/release-gate" >"$tmp/out" 2>&1 || rc=$?
	[ "$rc" = "$3" ] || fail "$1: exit $rc: $(<"$tmp/out")"
	[ "$(wc -l <"$tmp/ran" | tr -d ' ')" = "$4" ] || fail "$1: the Bun tests ran: $(<"$tmp/ran")"
	[ "$(cat "$state" 2>/dev/null | paste -s -d ' ' -)" = "$5" ] || fail "$1: the record is $(<"$state")"
	ok "$1"
}

export TERN_RELEASE_ID=simul
tree one
touch "$tmp/quick-fails"
gate 'quick public tests that fail stop the gate before the Bun tests' 0 1 0 ''
grep -qxF 'FAIL tests/client_size.test.sh' "$tmp/out" && ! grep -q '^ok tests/' "$tmp/out" || fail "the gate does not name the test alone: $(<"$tmp/out")"
rm "$tmp/quick-fails"
gate 'Bun tests that fail with no report stop the gate' 1 1 1 ''
echo '<testsuites><testcase name="a" file="test/a.test.ts"/></testsuites>' >"$tmp/report"
gate 'a report with no failure stops the gate' 1 1 1 ''
echo '<testsuites><testcase' >"$tmp/report"
gate 'a broken report stops the gate' 1 1 1 ''
cat >"$tmp/report" <<'S'
<testsuites><testsuite><testcase name="slow &gt; one" file="test/a.test.ts"><failure/></testcase>
<testcase name="two" file="test/a.test.ts"><failure/></testcase><testcase name="fine" file="test/b.test.ts"/>
<testcase name="(worker crashed)" file="test/c.test.ts"><failure/></testcase></testsuite></testsuites>
S
echo ./test/c.test.ts >"$tmp/fails-alone"
gate 'a file that fails twice stops the gate and leaves no record' 1 1 3 ''
grep -qF 'test/c.test.ts failed twice' "$tmp/out" || fail "the gate does not name the file: $(<"$tmp/out")"
[ "$(cut -f 2- "$state.flaky.tsv")" = $'1.0.0\ttest/a.test.ts: slow > one
1.0.0\ttest/a.test.ts: two' ] || fail "not the tests that passed: $(<"$state.flaky.tsv")"
rm "$state.flaky.tsv"
: >"$tmp/fails-alone"
gate 'files that pass alone pass the gate, each run once more' 1 0 3 'one omp/1 missing'
[ "$(grep '^FLAKY' "$tmp/out")" = 'FLAKY: failed, then passed alone: test/a.test.ts: slow > one
FLAKY: failed, then passed alone: test/a.test.ts: two
FLAKY: failed, then passed alone: test/c.test.ts: (worker crashed)' ] || fail "the gate does not name the tests: $(<"$tmp/out")"
grep -qxF 'spheres: test --parallel=6 --timeout=120000 --only-failures ./test/a.test.ts' "$tmp/ran" || fail "not alone: $(<"$tmp/ran")"
rm "$state"
versions 1.0.1
echo '<testsuites><testcase name="two" file="test/a.test.ts"><error/></testcase></testsuites>' >"$tmp/report"
gate 'a test that needs a second run in another release is told as such' 1 0 2 'one omp/1 missing'
[ "$(grep '^FLAKY' "$tmp/out")" = "FLAKY: failed, then passed alone: test/a.test.ts: two
FLAKY AGAIN: 2 times (1.0.0, 1.0.1): test/a.test.ts: two. Repair it, then delete its lines from $state.flaky.tsv" ] ||
	fail "the gate does not tell the repeat: $(<"$tmp/out")"
[ "$(cut -f 2- "$state.flaky.tsv")" = $'1.0.0\ttest/a.test.ts: slow > one
1.0.0\ttest/a.test.ts: two
1.0.0\ttest/c.test.ts: (worker crashed)
1.0.1\ttest/a.test.ts: two' ] || fail "the list: $(<"$state.flaky.tsv")"
rm "$state"
# files N: a report with a failure in each of N files.
files() { for ((i = 1; i <= $1; i++)); do printf '<testcase name="t" file="test/f%s.test.ts"><failure/></testcase>' "$i"; done; }
printf '<testsuites>%s</testsuites>\n' "$(files 6)" >"$tmp/report"
gate 'more than 5 failed files stop the gate at once' 1 1 1 ''
grep -qF '6 test files failed' "$tmp/out" || fail "the gate does not say why: $(<"$tmp/out")"
printf '<testsuites>%s</testsuites>\n' "$(files 5)" >"$tmp/report"
mv "$state.flaky.tsv" "$tmp/kept"
mkdir "$state.flaky.tsv"
gate 'a list that cannot be written stops the gate' 1 1 6 ''
grep -qF 'cannot keep the list' "$tmp/out" || fail "the gate does not say why: $(<"$tmp/out")"
echo ./test/f2.test.ts >"$tmp/fails-alone"
gate 'nor does it hide a file that fails twice' 1 1 3 ''
grep -q '^flaky-tests: ' "$tmp/out" && grep -qF 'test/f2.test.ts failed twice' "$tmp/out" || fail "one is missing: $(<"$tmp/out")"
: >"$tmp/fails-alone"
rmdir "$state.flaky.tsv"
mv "$tmp/kept" "$state.flaky.tsv"
gate '5 failed files run again' 1 0 6 'one omp/1 missing'
rm "$state"
gate 'a full gate records the tree, omp and the omp config' 0 0 1 'one omp/1 missing'
grep -qxF "spheres: test --parallel=6 --timeout=120000 --only-failures --timings $state.timings.json --update-timings --reporter=junit --reporter-outfile=" <(sed 's/\(outfile=\).*/\1/' "$tmp/ran") ||
	fail "the Bun tests ran in another way: $(<"$tmp/ran")"
grep -q '^--quick --flaky ' "$tmp/quick" || fail "the quick tests ran in another way: $(<"$tmp/quick")"
: >"$tmp/quick"
gate 'the same tree is not tested again' 0 0 0 'one omp/1 missing'
[ ! -s "$tmp/quick" ] || fail 'the quick tests ran again on the same tree'
tree two
gate 'another tree is tested' 0 0 1 'two omp/1 missing'
echo omp/2 >"$tmp/omp-version"
echo tests/slowly.test.sh >"$tmp/quick-flaky"
gate 'another omp is tested' 0 0 1 'two omp/2 missing'
grep -qxF 'FLAKY: failed, then passed alone: tests/slowly.test.sh' "$tmp/out" || fail "the gate does not name the public test: $(<"$tmp/out")"
sed -i.bak '/slowly/d' "$state.flaky.tsv"
rm "$tmp/quick-flaky" "$state.flaky.tsv.bak"
unset TERN_RELEASE_ID
gate 'a run by hand does not use the record' 0 0 1 'two omp/2 missing'
tree three
gate 'a run by hand leaves no record' 0 0 1 'two omp/2 missing'
listed=$(<"$state.flaky.tsv")
gate 'a run by hand names the tests too' 1 0 6 'two omp/2 missing'
[ "$(grep -c '^FLAKY: ' "$tmp/out")" = 5 ] || fail "no names: $(<"$tmp/out")"
[ "$(<"$state.flaky.tsv")" = "$listed" ] || fail "a run by hand changed the list: $(<"$state.flaky.tsv")"
export TERN_RELEASE_ID=simul
echo '{}' >"$release/.tern-release.json"
gate 'release data without a tree stops the gate' 0 1 0 'two omp/2 missing'
