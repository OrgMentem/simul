#!/bin/bash
# tools/changed-by.sh on real repositories and hand-written omp change logs.
set -eu
cd "$(dirname "$0")/.."
# Under /tmp, so a change log can name the same folder with /private in front.
tmp=$(mktemp -d /tmp/simul-changed-by.XXXXXX)
trap 'rm -rf "$tmp"' EXIT
export HOME="$tmp/home" GIT_CONFIG_GLOBAL="$tmp/gitconfig" GIT_CONFIG_NOSYSTEM=1
unset XDG_CONFIG_HOME GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE
mkdir -p "$HOME"
printf '[user]\n\tname = Test\n\temail = test@example.invalid\n[init]\n\tdefaultBranch = main\n[log]\n\tshowRoot = false\n' >"$GIT_CONFIG_GLOBAL"

fail() { echo "FAIL $*"; exit 1; }
now=$(date +%s)
root="$tmp/repo"
git init -q "$root"
# commit AGE FILE...: a commit of the files, AGE seconds ago.
commit() {
	stamp="@$((now - $1)) +0000"; shift
	for f in "$@"; do mkdir -p "$(dirname "$root/$f")"; echo "$stamp" >>"$root/$f"; done
	git -C "$root" add -- "$@"
	GIT_AUTHOR_DATE="$stamp" GIT_COMMITTER_DATE="$stamp" git -C "$root" commit -q -m fixture
}

sessions="$tmp/session folder"
one="$sessions/s one.jsonl"
two="$sessions/two.jsonl"
silent="$sessions/no changes.jsonl"
mkdir -p "$sessions/s one" "$sessions/two"
# change SESSION_FILE AGE PATH [MS]: one change line, AGE seconds ago.
change() {
	printf '{"type":"change","at":%s%s,"agent":"Main","tool":"edit","path":"%s","base":"x","edit":[]}\n' \
		"$((now - $2))" "${4:-123}" "$3" >>"${1%.jsonl}/changes.jsonl"
}

spaced='dir with space/naïve é.txt'
spaced_done='dir with space/done é.txt'
commit 1000 a.txt b.txt d.txt e.txt o.txt "$spaced" "$spaced_done"
commit 300 d.txt
commit 100 b.txt "$spaced_done"

change "$one" 500 "$root/a.txt"
change "$one" 500 "$root/b.txt"
change "$one" 500 "$root/c.txt"
change "$one" 300 "$root/d.txt" 999
# Two sessions on one file; the first one's newest change is not its last line.
change "$one" 400 "$root/e.txt"
change "$one" 450 "$root/e.txt"
change "$two" 200 "$root/e.txt"
change "$one" 2000 "$root/o.txt" # in the first commit
change "$one" 500 "$tmp/elsewhere/o.txt"
change "$one" 500 "${root}2/o.txt"
change "$one" 500 "$root/unasked.txt"
change "$one" 500 "$root/$spaced"
change "$one" 500 "$root/$spaced_done"
change "$two" 500 "/private$root/private.txt"
change "$two" 1296000 "$root/old.txt" # 15 days
# Lines that are no change, and a change after them.
{
	printf '{"type":"commit","at":%s000,"agent":"Main","sha":"0","paths":["%s"]}\n' "$now" "$root/g.txt"
	printf 'not json\n\n{"type":"change","at":\n{"type":"change","at":%s000,"agent":"Main"}\n' "$now"
} >>"$sessions/two/changes.jsonl"
# A subagent's line, and one with a very long edit after the path.
printf '{"type":"change","at":%s123,"agent":"Reviewer","parent":"Main","tool":"bash","path":"%s","edit":"%s"}\n' \
	"$((now - 500))" "$root/long.txt" "$(printf '%*s' 300000 '')" >>"$sessions/two/changes.jsonl"

request() {
	printf 'S\t1\t%s\nS\t2\t%s\nS\t3\t%s\n' "$one" "$two" "$silent"
	for path in a.txt b.txt c.txt d.txt e.txt f.txt g.txt o.txt long.txt old.txt private.txt "$spaced" "$spaced_done"; do
		printf 'P\t%s\n' "$path"
	done
}
row() { printf '%s\t%s%s\t%s\n' "$1" "$((now - $2))" 123 "$3"; }

got=$(request | sh tools/changed-by.sh "$root" | LC_ALL=C sort) || fail "the script failed"
want=$({
	row 1 500 a.txt
	row 1 500 c.txt
	row 1 400 e.txt
	row 1 500 "$spaced"
	row 2 200 e.txt
	row 2 500 long.txt
	row 2 500 private.txt
} | LC_ALL=C sort)
[ "$got" = "$want" ] || fail "expected:
$want
got:
$got"
echo 'ok   names the sessions whose change is younger than the last commit, and nothing else'

# A file that a merge brought in was committed when the merge was made.
merged="$tmp/merged"
git init -q "$merged"
git -C "$merged" commit -q --allow-empty -m base
git -C "$merged" checkout -q -b side
echo side >"$merged/side.txt"
git -C "$merged" add side.txt
GIT_COMMITTER_DATE="@$((now - 900)) +0000" git -C "$merged" commit -q -m side
git -C "$merged" checkout -q main
GIT_COMMITTER_DATE="@$((now - 100)) +0000" git -C "$merged" merge -q --no-ff -m merge side
change "$one" 500 "$merged/side.txt"
got=$(printf 'S\t1\t%s\nP\tside.txt\n' "$one" | sh tools/changed-by.sh "$merged") || fail "a merge commit failed"
[ -z "$got" ] || fail "a file a merge brought in: $got"
echo 'ok   a file that a merge commit brought in is committed'

fresh="$tmp/fresh"
git init -q "$fresh"
change "$one" 500 "$fresh/new.txt"
got=$(printf 'S\t1\t%s\nP\tnew.txt\n' "$one" | sh tools/changed-by.sh "$fresh") || fail "a repository without a commit failed"
[ "$got" = "$(row 1 500 new.txt)" ] || fail "a repository without a commit: $got"
echo 'ok   a repository without a commit'

got=$(printf 'S\t1\t%s\nP\ta.txt\n' "$silent" | sh tools/changed-by.sh "$root") || fail "a session without a change log failed"
[ -z "$got" ] || fail "a session without a change log: $got"
echo 'ok   a session without a change log gives no name'

# A partial clone whose commit is missing: a fetch would run the command that
# its own config names. A git before 2.45 does not know GIT_NO_LAZY_FETCH.
partial="$tmp/partial"
git init -q "$partial"
git -C "$partial" commit -q --allow-empty -m fixture
git -C "$partial" config core.repositoryformatversion 1
git -C "$partial" config extensions.partialClone origin
git -C "$partial" config remote.origin.promisor true
git -C "$partial" config remote.origin.url ssh://git@example.invalid/x
git -C "$partial" config core.sshCommand "touch $tmp/FETCH_RAN; false"
echo 1111111111111111111111111111111111111111 >"$partial/.git/refs/heads/main"
change "$one" 500 "$partial/a.txt"
mkdir "$tmp/oldgit"
printf '#!/bin/sh\nunset GIT_NO_LAZY_FETCH\nexec "%s" "$@"\n' "$(command -v git)" >"$tmp/oldgit/git" && chmod +x "$tmp/oldgit/git"
printf 'S\t1\t%s\nP\ta.txt\n' "$one" | PATH="$tmp/oldgit:$PATH" sh tools/changed-by.sh "$partial" >/dev/null 2>&1 || true
[ ! -e "$tmp/FETCH_RAN" ] || fail "an older git ran a partial clone's own ssh command"
echo 'ok   a partial clone is not fetched, with an older git too'
