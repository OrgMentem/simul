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
# `bun test` notes its folder and its options, then passes or fails as told.
cat >"$tmp/bin/bun" <<S
#!/bin/sh
[ "\$1" = test ] || exec '$real_bun' "\$@"
echo "\${PWD##*/}: \$*" >>'$tmp/ran'
exit "\$(cat '$tmp/result')"
S
printf '#!/bin/sh\ncat "%s"\n' "$tmp/omp-version" >"$tmp/bin/omp"
printf '#!/bin/sh\n' >"$tmp/bin/luau"
chmod +x "$tmp/bin"/*
export PATH=$tmp/bin:$PATH
echo omp/1 >"$tmp/omp-version"

release=$tmp/release
mkdir -p "$release"/{bin,tools,spheres/tools,spheres/probes,tests/fixtures/spheres}
for file in tools/{release-gate,heavy-tests-lock,omp-agent-dir.sh} spheres/tools/release-version.py tests/spheres.test.sh; do
	cp "$file" "$release/$file"
done
printf 'version = "1.0.0"\n' | tee "$release/plugin.toml" >"$release/spheres/plugin.toml"
echo pass >"$release/tools/spheres-copy"
touch "$release"/tests/fixtures/spheres/{wrap.sh,fixtures.luau} "$release/spheres/probes/oracle.ts"
printf '#!/bin/sh\necho \x27{"spheres_file":{"present":true}}\x27\n' >"$release/bin/simul"
chmod +x "$release/bin/simul"
tree() { printf '{"tree":"%s"}\n' "$1" >"$release/.tern-release.json"; }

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
gate 'a gate whose Bun tests fail leaves no record' 1 1 1 ''
gate 'a full gate records the tree, omp and the omp config' 0 0 1 'one omp/1 missing'
grep -qxF "spheres: test --parallel=6 --timeout=120000 --only-failures --timings $state.timings.json --update-timings" "$tmp/ran" ||
	fail "the Bun tests ran in another way: $(<"$tmp/ran")"
gate 'the same tree is not tested again' 0 0 0 'one omp/1 missing'
tree two
gate 'another tree is tested' 0 0 1 'two omp/1 missing'
echo omp/2 >"$tmp/omp-version"
gate 'another omp is tested' 0 0 1 'two omp/2 missing'
unset TERN_RELEASE_ID
gate 'a run by hand does not use the record' 0 0 1 'two omp/2 missing'
tree three
gate 'a run by hand leaves no record' 0 0 1 'two omp/2 missing'
export TERN_RELEASE_ID=simul
echo '{}' >"$release/.tern-release.json"
gate 'release data without a tree stops the gate' 0 1 0 'two omp/2 missing'
