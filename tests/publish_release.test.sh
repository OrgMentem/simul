#!/bin/bash
# tools/publish-release against a scratch public repository, with a stub Tern
# and a stub css-strip: what it publishes, what stops it, and that a failed run
# can be repeated.
. "$(dirname "$0")/helpers/scratch_public.sh"

# The catalog can say ready even when Tern cannot load a Luau entry.
export SIMUL_TEST_CALLER=outside
cat >"$tmp/bin/tern" <<'S'
#!/bin/bash
set -eu
tmp=${0%/bin/tern}
case "$1 $2" in
	'plugin install')
		mkdir -p "$TERN_CONFIG_DIR"
		printf '%s %s\n' "$(sed -n 's/^id = "\(.*\)"/\1/p' "$3/plugin.toml")" \
			"$(sed -n 's/^version = "\(.*\)"/\1/p' "$3/plugin.toml")" >>"$TERN_CONFIG_DIR/installed" ;;
	'plugin list')
		status=ready
		[ ! -e "$tmp/tern-broken" ] || status=failed
		sep=
		printf '{"plugins":['
		while read -r id version; do
			if [[ $id = simul && -e $tmp/lose-simul ]] && grep -q '^spheres ' "$TERN_CONFIG_DIR/installed"; then continue; fi
			printf '%s{"id":"%s","version":"%s","status":"%s"}' "$sep" "$id" "$version" "$status"
			sep=,
		done <"$TERN_CONFIG_DIR/installed"
		printf ']}\n' ;;
	'plugin --help')
		echo 'tern plugin link DIR'
		if [ ! -e "$tmp/old-tern" ]; then echo 'tern plugin test DIR SCENARIO'; fi ;;
	'plugin test')
		[[ -z ${SIMUL_TEST_CALLER:-} && $HOME != "$tmp/home" && $HOME -ef . && $TMPDIR == "$HOME" &&
			$SHELL == /usr/bin/false && $PATH == /usr/bin:/bin:/usr/sbin:/sbin &&
			$TERN_CONFIG_DIR == "$HOME/"* && $TERN_DAEMON_SOCKET == "$HOME/"* && $STENCIL_LOG_DIR == "$HOME/"* &&
			$3 == "$HOME/"* && $4 == "$HOME/"* && -s $4 && $5 == --out && $6 == "$HOME/"* ]] || exit 3
		if [ -e "$tmp/old-tern" ]; then exit 2; fi
		id=$(sed -n 's/^id = "\(.*\)"/\1/p' "$3/plugin.toml")
		[ "$(cat "$3/styles/a.css")" = '.a { color: red }' ] || exit 4
		printf '%s\n' "$id" >>"$tmp/loads"
		if [ -f "$tmp/load-$id" ]; then
			case $(cat "$tmp/load-$id") in
				host) echo "WARN tern_plugins: plugin failed to load plugin=\"$id\" error=syntax" >&2 ;;
				window) echo "  WARN tern: plugin window entry failed to load plugin=\"$id\" error=registers" ;;
				usage) exit 2 ;;
				silent) exit 0 ;;
			esac
		fi
		echo "WARN tern::plugin: WARN tern_plugins: plugin failed to load plugin=\"$id\"" ;;
	*) exit 2 ;;
esac
S
chmod +x "$tmp/bin/tern"
# css-strip: drop comment lines from the package's stylesheets.
cat >"$tmp/css-strip" <<'S'
import pathlib, sys
for sheet in pathlib.Path(sys.argv[1]).glob("styles/*.css"):
    sheet.write_text("".join(line for line in sheet.open() if not line.startswith("/*")))
S
export CSS_STRIP=$tmp/css-strip

# The published 1.0.0 package, and the release of 1.0.1 that is not public yet.
old=$(git commit-tree "$(git mktree </dev/null)" -m 'Simul 1.0.0')
git push -q "$public" "$old:refs/heads/release" "$old:refs/tags/v1.0.0"
manifests 1.0.1
mkdir spheres/styles
printf 'styles = ["styles/a.css"]\n' >>spheres/plugin.toml
printf '/* a comment */\n.a { color: red }\n' >styles/a.css
cp styles/a.css spheres/styles/a.css
printf '## Changes in 1.0.1\n\n- Second.\n\n## Changes in 1.0.0\n\n- First.\n' >CHANGELOG.md
mkdir docs
echo guide >docs/guide.md
# The real runner, with one test that needs the file of the other.
cp "$src/tests/run.sh" tests/run.sh
printf 'touch "%s"\n' "$tmp/ran-spheres" >tests/spheres.test.sh
printf '[ -e tests/spheres.test.sh ] && touch "%s"\n' "$tmp/ran-other" >tests/other.test.sh
# Tests that fail as often as their file in $tmp/fails has lines: the Luau one
# as a real one does, with a FAIL line and exit 0.
mkdir "$tmp/fails"
for n in 1 2 3 4 5; do
	printf 'f="%s/fails/${0##*/}"\n[ -s "$f" ] || exit 0\nsed 1d "$f" >"$f.next"\nmv "$f.next" "$f"\necho "FAIL of $0"\nexit 1\n' "$tmp" >"tests/f$n.test.sh"
done
sed 's/^exit 1/exit 0/' tests/f1.test.sh >tests/f0.test.luau
printf '#!/bin/sh\nexec sh "$@"\n' >"$tmp/bin/luau"
chmod +x "$tmp/bin/luau"
commit 'Release 1.0.1'
next=$(git rev-parse HEAD)
export SIMUL_RELEASE_GATE_STATE=$tmp/gate-record

# folder COMMIT VERSION: a tern-release folder, as tools/release-publish gets it.
folder() {
	rm -rf "$tmp/release"
	mkdir "$tmp/release"
	printf '{"id":"simul","version":"%s","commit":"%s"}\n' "$2" "$1" >"$tmp/release/.tern-release.json"
}
publish() { run tools/publish-release "$tmp/release" "$@"; }
refs() { git -C "$public" for-each-ref --format='%(refname) %(objectname)'; }
# rejected NAME TEXT: publishing fails, says TEXT and changes no public ref.
rejected() {
	local before
	before=$(refs)
	publish --push
	[ "$rc" = 1 ] || fail "$1: exit $rc: $out"
	[[ $out == *"$2"* ]] || fail "$1: no '$2' in: $out"
	[[ $out != *zzz-private-word* ]] || fail "$1: the report repeats the match: $out"
	[ "$(refs)" = "$before" ] || fail "$1: a public ref changed: $(refs)"
	ok "$1"
}

folder "$next" 1.0.1
before=$(refs)
run tools/publish-release "" --push
[ "$rc" = 2 ] && [ "$(refs)" = "$before" ] || fail "empty release folder: $rc: $out"
run tools/publish-release --preflight HEAD --preflight "$base"
[ "$rc" = 2 ] || fail "two preflight revisions: $rc: $out"
run tools/publish-release --preflight --push
[ "$rc" = 2 ] || fail "missing preflight revision: $rc: $out"
run tools/publish-release --bump 1.0.2 --bump 1.0.3
[ "$rc" = 2 ] && git diff --quiet -- plugin.toml spheres/plugin.toml || fail "two bump versions: $rc: $out"
ok 'ambiguous commands do not change manifests or publish another release'
folder "$next" 1.0.2
publish --push
[ "$rc" = 2 ] && [[ $out == *'does not match source version'* ]] && [ "$(refs)" = "$before" ] ||
	fail "release metadata with a different version: $rc: $out"
folder "$next" 1.0.1
publish
[ "$rc" = 0 ] && [[ $out == *'--push'* ]] || fail "check without --push: $out"
[ "$(refs)" = "$before" ] || fail 'a run without --push changed a public ref'
ok 'without --push nothing is published'
[ "$(cat "$tmp/loads")" = $'simul\nspheres' ] || fail 'did not load both stripped packages'
ok 'both stripped packages load in isolation, ignoring plugin log text'

# bun_tests NAME WANT RECORD: with this record of tools/release-gate (its lines),
# a publish runs the spheres Bun tests (WANT: run) or leaves only them out.
omp_says() { printf '#!/bin/sh\n%s\n' "$1" >"$tmp/bin/omp"; chmod +x "$tmp/bin/omp"; }
bun_tests() {
	local got='left out'
	rm -f "$tmp"/ran-*
	printf '%s\n' "${@:3}" >"$SIMUL_RELEASE_GATE_STATE"
	publish
	[ "$rc" = 0 ] && [ -e "$tmp/ran-other" ] || fail "$1: $out"
	[ ! -e "$tmp/ran-spheres" ] || got=run
	[ "$got" = "$2" ] || fail "$1: $got"
	ok "$1"
}
tree=$(git rev-parse "$next^{tree}")
omp_says 'echo omp/1'
bun_tests 'the Bun tests do not run again on the tree that the gate passed' 'left out' "$tree" omp/1 missing
[[ $out == *'not running the spheres Bun tests again'* ]] || fail "a publish does not say what it left out: $out"
bun_tests 'they run when the gate passed another tree' run "$(git rev-parse "$base^{tree}")" omp/1 missing
bun_tests 'they run when the gate used another omp' run "$tree" omp/1 beta missing
omp_says 'exit 1'
bun_tests 'they run when omp does not answer' run "$tree" '' missing
rm "$SIMUL_RELEASE_GATE_STATE"

# A public test that fails: once more at the end, and the list of the gate.
list=$SIMUL_RELEASE_GATE_STATE.flaky.tsv
[ ! -e "$list" ] || fail "a publish with no failure wrote a list: $(<"$list")"
printf '2026-01-01\t1.0.0\ttests/f2.test.sh\n2026-01-02\t1.0.1\ttest/a.test.ts: of the gate\n' >"$list"
echo once | tee "$tmp/fails/f0.test.luau" >"$tmp/fails/f2.test.sh"
publish
[ "$rc" = 0 ] || fail "tests that fail once: exit $rc: $out"
[ "$(grep '^FLAKY' <<< "$out")" = "FLAKY: failed, then passed alone: test/a.test.ts: of the gate
FLAKY: failed, then passed alone: tests/f0.test.luau
FLAKY: failed, then passed alone: tests/f2.test.sh
FLAKY AGAIN: 2 times (1.0.0, 1.0.1): tests/f2.test.sh. Repair it, then delete its lines from $list" ] || fail "flaky tests: $out"
[ "$(tail -n 2 "$list" | cut -f 2-)" = $'1.0.1\ttests/f0.test.luau\n1.0.1\ttests/f2.test.sh' ] || fail "the list: $(<"$list")"
ok 'tests that fail once pass, and the publish names them and those of the gate'
rm "$list"
echo once >"$tmp/fails/f1.test.sh"
printf 'one\ntwo\n' >"$tmp/fails/f3.test.sh"
rejected 'a test that fails twice stops both pushes' 'Running tests/f3.test.sh again.'
[[ $out == *'public tests failed'* ]] && [ "$(cut -f 2- "$list")" = $'1.0.1\ttests/f1.test.sh' ] ||
	fail "fails twice: $out"
rm "$list"
for test in f0.test.luau f{1,2,3,4,5}.test.sh; do echo once >"$tmp/fails/$test"; done
rejected 'more than 5 failed tests stop both pushes at once' '6 tests failed'
[[ $out != *Running* ]] || fail "they ran again: $out"
echo once >"$tmp/fails/f1.test.sh"
run bash tests/run.sh
[ "$rc" = 1 ] && [[ $out == *'FAIL tests/f1.test.sh'* && $out != *Running* ]] || fail "run.sh alone: $rc: $out"
ok 'without --flaky a failed test does not run again'
rm "$tmp"/fails/*
mkdir "$list"
echo once >"$tmp/fails/f1.test.sh"
rejected 'a list that cannot be written stops both pushes' 'cannot keep the list'
echo once >"$tmp/fails/f1.test.sh"
printf 'one\ntwo\n' >"$tmp/fails/f3.test.sh"
rejected 'nor does it hide a test that fails twice' 'public tests failed'
[[ $out == *'flaky-tests: '* ]] || fail "no word on the list: $out"
rmdir "$list"

: >"$tmp/tern-broken"
rejected 'a failed catalog entry stops both pushes' 'does not list as ready'
rm "$tmp/tern-broken"
: >"$tmp/lose-simul"
rejected 'installing Spheres must leave Simul ready too' 'simul does not list as ready'
rm "$tmp/lose-simul"

echo host >"$tmp/load-simul"
rejected 'a host failure on stderr with status zero stops both pushes' 'simul load test failed: WARN tern_plugins:'
rm "$tmp/load-simul"
echo window >"$tmp/load-spheres"
rejected 'a window failure on stdout with status zero stops both pushes' 'spheres load test failed: WARN tern:'
echo silent >"$tmp/load-spheres"
rejected 'missing load output stops both pushes' 'no output'
echo usage >"$tmp/load-spheres"
rejected 'a usage error with a supported test command stops both pushes' 'spheres load test failed: exit 2'
rm "$tmp/load-spheres"
: >"$tmp/old-tern"
publish --no-tests
[ "$rc" = 0 ] && [[ $out == *'checked installation only'* ]] || fail "older Tern: $out"
rm "$tmp/old-tern"
ok 'Tern without plugin test still checks installation and warns'

# main goes out, then the server refuses the package.
printf '#!/bin/sh\n[ "$1" != refs/heads/release ]\n' >"$public/hooks/update"
chmod +x "$public/hooks/update"
publish --push
[ "$rc" = 1 ] || fail "refused package: exit $rc: $out"
[ "$(remote refs/heads/main)" = "$next" ] || fail 'main did not go out before the package'
[ "$(remote refs/heads/release)" = "$old" ] && [ "$(remote refs/tags/v1.0.1)" = none ] ||
	fail "release and tag did not stay together: $(refs)"
rm "$public/hooks/update"
# The source checkout's push URL and a global block stand in the way of a direct push.
git config --global url.no-direct-push:use-tools/push.pushInsteadOf "$tmp/"
publish --push
[ "$rc" = 0 ] || fail "repeat: $out"
: >"$GIT_CONFIG_GLOBAL"
release=$(remote refs/heads/release)
[ "$(git -C "$public" rev-parse "$release^")" = "$old" ] || fail 'the old release head is not the parent'
[ "$(remote refs/tags/v1.0.1)" = "$release" ] || fail 'the tag is not on the package commit'
files=$(git -C "$public" ls-tree -r --name-only "$release")
[[ $files == *plugin.toml* && $files == *spheres/plugin.toml* ]] || fail "package files: $files"
[[ $files != *docs/* && $files != *tests/* && $files != *dev/* ]] || fail "package files: $files"
[ "$(git -C "$public" show "$release:styles/a.css")" = '.a { color: red }' ] || fail 'styles are not stripped'
[ "$(git -C "$public" rev-parse "$release:CHANGELOG.md")" = "$(git rev-parse "$next:CHANGELOG.md")" ] ||
	fail 'CHANGELOG.md is not the committed one'
ok 'a repeat after a failed package push publishes release and tag'
ok 'a blocked push URL does not stop the tool'

before=$(refs)
publish --push
[ "$rc" = 0 ] && [[ $out == *'already published: v1.0.1'* ]] || fail "repeat: $out"
[ "$(refs)" = "$before" ] || fail 'a repeat changed a public ref'
ok 'a published version is left alone'

echo more >lib.txt
commit 'Change the package without a new version'
folder "$(git rev-parse HEAD)" 1.0.1
rejected 'a tag that holds other files' 'v1.0.1 is published with other files'

manifests 1.0.2
commit 'Release 1.0.2 without notes'
folder "$(git rev-parse HEAD)" 1.0.2
rejected 'a version without a changelog entry' 'needs an entry'

printf '## Changes in 1.0.2\n\n- Third.\n\n%s\n' "$(cat CHANGELOG.md)" >CHANGELOG.md
echo 'exit 1' >tests/broken.test.sh
commit 'Add notes and a broken test'
folder "$(git rev-parse HEAD)" 1.0.2
rejected 'failing public tests' 'public tests failed'

git rm -q tests/broken.test.sh
echo 'zzz-private-word' >note.txt
git add -A
git commit -qm 'Add a note'
folder "$(git rev-parse HEAD)" 1.0.2
rejected 'a private word in the package' 'package note.txt:1'
run tools/publish-release --preflight HEAD
[ "$rc" = 1 ] && [[ $out == *'package note.txt:1'* ]] || fail "preflight: $out"
ok '--preflight checks the package'

git rm -q note.txt
git commit -qm 'Remove the note'
sed -i.bak 's|styles/a.css|styles/missing.css|' plugin.toml && rm plugin.toml.bak
commit 'Name a missing style'
run tools/publish-release --preflight HEAD
[ "$rc" = 1 ] && [[ $out != *'Preflight passed'* ]] || fail "preflight of a missing style: $out"
git reset -q --hard HEAD~1
ok '--preflight stops when it cannot measure the styles'
# The raw files fit exactly, but Tern inserts a newline between them.
printf 'id = "simul"\nversion = "1.0.2"\nstyles = ["styles/a.css", "styles/b.css"]\n' >plugin.toml
printf '%262143s' '' >styles/a.css
printf x >styles/b.css
commit 'Fill the style budget before separators'
run tools/publish-release --preflight HEAD
[ "$rc" = 1 ] && [[ $out == *'styles total 262145 bytes'* ]] || fail "style separators: $out"
git reset -q --hard HEAD~1
ok '--preflight counts missing newlines between styles'
git reset -q --soft "$next"
git commit -qm 'Release 1.0.2'
final=$(git rev-parse HEAD)
run tools/publish-release --preflight HEAD
[ "$rc" = 0 ] || fail "preflight: $out"
folder "$final" 1.0.2
before=$(refs)
run env SIMUL_TEST_MOVE="refs/heads/release $next" tools/publish-release "$tmp/release" --push
[ "$rc" = 1 ] && [[ $out == *'refs/heads/release moved after the check'* ]] || fail "moved release: $out"
[ "$(remote refs/heads/release)" = "$next" ] && [ "$(remote refs/tags/v1.0.2)" = none ] ||
	fail "release or tag was pushed over a moved head: $(refs)"
git -C "$public" update-ref refs/heads/release "$release"
ok 'a release branch that moves stops release and tag'

publish --push
[ "$rc" = 0 ] && [ "$(remote refs/tags/v1.0.2)" = "$(remote refs/heads/release)" ] || fail "1.0.2: $out"
folder "$next" 1.0.1
git -C "$public" update-ref -d refs/tags/v1.0.1
rejected 'an older release after a newer one' 'v1.0.2 is already published'
