#!/bin/bash
# tools/publish-release against a scratch public repository, with a stub Tern
# and a stub css-strip: what it publishes, what stops it, and that a failed run
# can be repeated.
. "$(dirname "$0")/helpers/scratch_public.sh"

# Tern: install records the plugin, list reports it ready unless a flag file is there.
cat >"$tmp/bin/tern" <<S
#!/bin/bash
set -eu
case "\$1 \$2" in
	'plugin install')
		mkdir -p "\$TERN_CONFIG_DIR"
		printf '%s %s\n' "\$(sed -n 's/^id = "\(.*\)"/\1/p' "\$3/plugin.toml")" \
			"\$(sed -n 's/^version = "\(.*\)"/\1/p' "\$3/plugin.toml")" >>"\$TERN_CONFIG_DIR/installed" ;;
	'plugin list')
		status=ready
		[ ! -e '$tmp/tern-broken' ] || status=failed
		sep=
		printf '{"plugins":['
		while read -r id version; do
			printf '%s{"id":"%s","version":"%s","status":"%s"}' "\$sep" "\$id" "\$version" "\$status"
			sep=,
		done <"\$TERN_CONFIG_DIR/installed"
		printf ']}\n' ;;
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
printf '/* a comment */\n.a { color: red }\n' >styles/a.css
printf '## Changes in 1.0.1\n\n- Second.\n\n## Changes in 1.0.0\n\n- First.\n' >CHANGELOG.md
mkdir docs
echo guide >docs/guide.md
commit 'Release 1.0.1'
next=$(git rev-parse HEAD)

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
publish
[ "$rc" = 0 ] && [[ $out == *'--push'* ]] || fail "check without --push: $out"
[ "$(refs)" = "$before" ] || fail 'a run without --push changed a public ref'
ok 'without --push nothing is published'

: >"$tmp/tern-broken"
rejected 'a package that does not load stops both pushes' 'does not list as ready'
rm "$tmp/tern-broken"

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
: >tests/broken
commit 'Add notes and a broken test'
folder "$(git rev-parse HEAD)" 1.0.2
rejected 'failing public tests' 'public tests failed'

git rm -q tests/broken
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
