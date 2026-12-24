#!/bin/bash
# tools/push against a scratch public repository: every commit of a range is
# checked, a failed check publishes nothing, and no report repeats a match.
. "$(dirname "$0")/helpers/scratch_public.sh"

fresh() {
	git checkout -qf main
	git reset -q --hard "$base"
	git clean -qfd
	git -C "$public" update-ref refs/heads/main "$base"
}
# rejected NAME TEXT: tools/push HEAD fails, says TEXT, keeps the match to
# itself and publishes nothing.
rejected() {
	run tools/push HEAD
	[ "$rc" = 1 ] || fail "$1: exit $rc: $out"
	[[ $out == *"$2"* ]] || fail "$1: no '$2' in: $out"
	[[ $out != *zzz-private-word* && $out != *Quokka* ]] || fail "$1: the report repeats the match: $out"
	[ "$(remote refs/heads/main)" = "$base" ] || fail "$1: public main moved"
	ok "$1"
}

echo clean >clean.txt
commit 'Add a clean file'
run tools/push --check HEAD
[ "$rc" = 0 ] || fail "check of a clean commit: $out"
[ "$(remote refs/heads/main)" = "$base" ] || fail '--check pushed'
ok '--check passes a clean commit and pushes nothing'
git tag -a -m 'not for the public' local-tag
git config push.followTags true
run tools/push HEAD
[ "$rc" = 0 ] || fail "clean push: $out"
[ "$(remote refs/heads/main)" = "$(git rev-parse HEAD)" ] || fail 'the commit is not public main'
[ -z "$(git -C "$public" for-each-ref refs/tags)" ] || fail 'a tag went along'
git config --unset push.followTags
git tag -d local-tag >/dev/null
ok 'a clean commit becomes public main, without tags'
run tools/push "$base"
[ "$rc" = 0 ] && [[ $out == *'nothing to push'* ]] || fail "a public commit: $out"
ok 'a commit that is public already is nothing to push'

fresh
echo 'see zzz-private-word' >note.txt
commit 'Add a note'
added=$(git rev-parse --short=12 HEAD)
echo 'see the docs' >note.txt
commit 'Reword the note'
rejected 'a private word that a later commit removes' "note.txt:1 (commit $added)"

fresh
echo x >x.txt
commit 'Fix what Quokka reported'
echo y >x.txt
commit 'Follow up'
rejected 'a private word in a message' '(message)'

fresh
mkdir Quokka
echo x >Quokka/x.txt
commit 'Add a folder'
git rm -qr Quokka
git commit -qm 'Remove it'
rejected 'a private word in a path' '******/x.txt'

fresh
ln -s ../zzz-private-word/x link
commit 'Add a link'
git rm -q link
git commit -qm 'Remove it'
rejected 'a private word in a link target' 'link:1'

fresh
git checkout -qb side
echo side >side.txt
commit 'Side work'
git checkout -q main
echo main >main.txt
commit 'Main work'
git merge -q --no-ff --no-commit side >/dev/null 2>&1
echo zzz-private-word >resolved.txt
commit 'Merge side'
git rm -q resolved.txt
git commit -qm 'Tidy up'
git branch -qD side
rejected 'a private word that only a merge holds' 'resolved.txt:1'

fresh
echo x >x.txt
GIT_AUTHOR_NAME='Someone Else' GIT_AUTHOR_EMAIL=someone@example.invalid commit 'Add x'
rejected 'an unknown author' '(author)'
fresh
echo x >x.txt
GIT_COMMITTER_EMAIL=someone@example.invalid commit 'Add x'
rejected 'an unknown committer' '(committer)'

fresh
echo notes >PRODUCT.md
mkdir -p docs/research
echo x >docs/research/x.md
: >styles/.DS_Store
git add -f PRODUCT.md docs styles/.DS_Store
git commit -qm 'Add private files'
git rm -qr PRODUCT.md docs styles/.DS_Store
git commit -qm 'Remove them'
rejected 'excluded paths' 'PRODUCT.md (commit '
[[ $out == *'docs/research/x.md'*'excluded path'* && $out == *'styles/.DS_Store'*'excluded path'* ]] ||
	fail "excluded paths: $out"

fresh
git update-index --add --cacheinfo "160000,$base,vendored"
git commit -qm 'Add a submodule'
rejected 'a submodule entry' 'submodule entry'

fresh
echo 'a private capture' >capture.txt
commit 'Add a capture'
rejected 'a known private file' 'known private file'

fresh
printf '\211PNG\r\n\032\n\0\0' >shot.png
commit 'Add a picture'
rejected 'a new binary file that nobody looked at' 'shot.png (commit '
run tools/push --seen other.png HEAD
[ "$rc" = 1 ] || fail "--seen of another file: $out"
run tools/push --seen shot.png HEAD
[ "$rc" = 0 ] && [ "$(remote refs/heads/main)" = "$(git rev-parse HEAD)" ] || fail "--seen: $out"
ok '--seen names a looked-at binary file'

# --seen PATH covers the tip's version alone, also for a path with an @.
fresh
printf '\0one' >icon@2x.png
commit 'Add an icon'
one=$(git rev-parse --short=12 HEAD:icon@2x.png)
printf '\0two' >icon@2x.png
commit 'Redraw the icon'
printf '\0gone' >old.png
commit 'Add a capture'
gone=$(git rev-parse --short=12 HEAD:old.png)
git rm -q old.png
git commit -qm 'Remove it'
run tools/push --seen icon@2x.png --seen old.png HEAD
[ "$rc" = 1 ] && [[ $out == *'2 finding(s)'* && $out == *"--seen PATH@$one"* && $out == *"--seen PATH@$gone"* ]] ||
	fail "--seen PATH waived an unopened version: $out"
[ "$(remote refs/heads/main)" = "$base" ] || fail 'pushed an unopened version'
run tools/push --seen icon@2x.png --seen "icon@2x.png@$one" --seen "old.png@$gone" HEAD
[ "$rc" = 0 ] && [ "$(remote refs/heads/main)" = "$(git rev-parse HEAD)" ] || fail "--seen PATH@OID: $out"
ok '--seen PATH@OID names an older or deleted version'

fresh
git checkout -q --orphan other
git rm -qrf .
echo x >x.txt
git add x.txt
git commit -qm 'Another history'
git checkout -q main
git merge -q --allow-unrelated-histories --no-edit other
git branch -qD other
rejected 'a second root' 'only root'

if [ -n "$real_gitleaks" ]; then
	fresh
	# Put together here, so no scanner reads it in this file.
	sample='ghp_'"1a2B3c4D5e6F7g8H9i0J1k2L3m4N5o6P7q8R"
	echo "$sample" >sample.txt
	commit 'Add a sample'
	echo gone >sample.txt
	commit 'Drop it'
	rejected 'gitleaks reads every commit' 'sample.txt:1'
	[[ $out == *gitleaks* && $out != *"$sample"* ]] || fail "gitleaks report: $out"
fi

fresh
echo x >x.txt
commit 'Add x'
list=dev/publish/private-patterns.txt
cp "$list" "$tmp/list"
rm "$list"
run tools/push HEAD
[ "$rc" = 1 ] && [[ $out == *'private list'* ]] || fail "missing list: $out"
printf '# nothing here\n\n' >"$list"
run tools/push HEAD
[ "$rc" = 1 ] && [[ $out == *'no patterns'* ]] || fail "empty list: $out"
[ "$(remote refs/heads/main)" = "$base" ] || fail 'pushed without a list'
cp "$tmp/list" "$list"
ok 'a missing or empty pattern list stops the push'
run env SIMUL_PUBLIC_REMOTE=https://example.invalid/simul.git SIMUL_PRIVATE_DIR="$tmp" tools/push HEAD
[ "$rc" = 1 ] && [[ $out == *'SIMUL_PRIVATE_DIR cannot be used to push'* ]] || fail "other lists: $out"
ok 'other private lists cannot serve a real push'

fresh
echo x >x.txt
commit 'Add x'
other=$(git commit-tree "$base^{tree}" -p "$base" -m 'Someone else')
git push -q "$public" "$other:refs/heads/elsewhere"
run env SIMUL_TEST_MOVE="refs/heads/main $other" tools/push HEAD
[ "$rc" = 1 ] && [[ $out == *'refs/heads/main moved after the check'* ]] || fail "moved main: $out"
[ "$(remote refs/heads/main)" = "$other" ] || fail 'the push replaced the moved main'
ok 'public main that moves after the check stops the push'
# A move to a commit of the range would fast-forward; it still stops.
fresh
echo x >x.txt
commit 'Add x'
middle=$(git rev-parse HEAD)
echo y >y.txt
commit 'Add y'
git push -q "$public" "$middle:refs/heads/elsewhere" --force
run env SIMUL_TEST_MOVE="refs/heads/main $middle" tools/push HEAD
[ "$rc" = 1 ] && [ "$(remote refs/heads/main)" = "$middle" ] || fail "moved into the range: $out"
ok 'even a move that would fast-forward stops the push'

fresh
echo x >x.txt
commit 'Add x'
git config --global url.no-direct-push:use-tools/push.pushInsteadOf "$tmp/"
! git push -q "$public" HEAD:refs/heads/main 2>/dev/null || fail 'the block does not block'
run tools/push HEAD
[ "$rc" = 0 ] && [ "$(remote refs/heads/main)" = "$(git rev-parse HEAD)" ] || fail "blocked push URL: $out"
: >"$GIT_CONFIG_GLOBAL"
ok 'a global pushInsteadOf block does not stop the tool'

fresh
ln -s ../../tools/commit-msg .git/hooks/commit-msg
echo x >x.txt
git add x.txt
! git commit -qm 'Ask Quokka' 2>/dev/null || fail 'the hook took a private word'
git commit -qm 'Ask the reporter' || fail 'the hook refused a clean message'
ok 'the commit-msg hook checks the message'
