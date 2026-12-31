#!/bin/bash
# Exercise the Discovery, Git and forge readers on fixtures.
set -eu
cd "$(dirname "$0")/.."
tmp=$(mktemp -d /tmp/simul-layers-test.XXXXXX)
tmp=$(cd "$tmp" && pwd -P)
trap 'rm -rf "$tmp"' EXIT
export HOME="$tmp/home"
root="$HOME/projects"
direct="$root/direct"
nested="$root/plugin set/project"
outside="$tmp/outside root/absolute project"
git init -q "$direct"
git -C "$direct" -c user.email=test@example.invalid -c user.name=Test commit -q --allow-empty -m fixture
git -C "$direct" worktree add -q --detach "$nested"
git init -q "$outside"
mkdir -p "$outside/subfolder" "$direct/sub/.git" "$root/.hidden/skip/.git" "$root/bundle/.skip/.git" "$root/deep/container/skip/.git"
sessions="$tmp/custom sessions"
mkdir -p "$sessions/-any"
# omp's transcripts start with a padded title slot; the session record follows.
omp_session() {
	jq -nc --arg title "$2" '{type:"title",v:1,title:$title,source:"auto",pad:(" " * 180)}'
	jq -nc --arg cwd "$1" '{type:"session",version:3,cwd:$cwd}'
}
omp_session "$outside/subfolder" "RESUME: fixture" >"$sessions/-any/2000-01-01T00-00Z_resumed.jsonl"
session_alias="$tmp/session alias"
ln -s "$sessions" "$session_alias"
excluded="$root/excluded"
home_repo="$HOME/not-a-root"
symlink_target="$tmp/symlink target"
stale="$tmp/stale"
for folder in "$excluded" "$home_repo" "$symlink_target" "$stale"; do mkdir -p "$folder/.git"; done
ln -s "$symlink_target" "$root/follow-me"
jq -nc --arg cwd "$stale" '{type:"session",cwd:$cwd}' >"$sessions/-any/stale.jsonl"
touch -t 200001010000 "$sessions/-any/stale.jsonl"
# Enough folders for more than one pass. A cursor must advance without
# probing a repository again, even if roots overlap.
mkdir "$root"/empty-{1..110}
stamp=$(date +%s)
request=$(jq -nc --argjson at "$stamp" --arg home "$HOME" --arg root "$root" --arg nested "$nested" \
	--arg excluded "$excluded" '{at:$at,input:[7,[$root,$root,$nested,$home],[],[$excluded],$home]}')
discover() {
	GIT_TRACE="$tmp/trace" sh tools/layers.sh repos "$session_alias" <<<"$1"
}
out=$(discover "$request")
jq -e '.repos_partial and .scan.more' <<<"$out" >/dev/null
for pass in {1..8}; do
	resumed=$(jq -c --argjson request "$request" '$request + {scan:.scan}' <<<"$out")
	out=$(discover "$resumed")
	jq -e '.scan.more' <<<"$out" >/dev/null || break
done
assert_discovery() {
	jq -e --arg direct "$direct" --arg nested "$nested" --arg outside "$outside" --arg excluded "$excluded" '
		(.repos | map(.c) | sort) == ([$direct,$nested,$outside] | sort)
		and (.repos[] | select(.c == $outside) | .t == 0 and .session_at > 0)
		and (.scan.cache | has($excluded) | not) and (.repos_partial | not)
	' <<<"$1" >/dev/null || { echo "FAIL unexpected discovery result: $1"; exit 1; }
}
assert_discovery "$out"
resumed=$(jq -c --argjson request "$request" '$request + {scan:.scan}' <<<"$out")
for pass in {1..8}; do
	out=$(discover "$resumed")
	jq -e '.scan.more' <<<"$out" >/dev/null || break
	resumed=$(jq -c --argjson request "$request" '$request + {scan:.scan}' <<<"$out")
done
assert_discovery "$out"
logs=$(grep -c 'built-in: git log ' "$tmp/trace" || :)
[ "$logs" = 3 ] || { echo "FAIL expected one git log per real root, saw $logs calls"; exit 1; }
echo 'ok   Discovery: partial cursor, exact resumed-session activity, exclusions, no home or symlink walk, cached commits'

# A cursor for the old store must not delay discovery in the new store.
# Keep the old store in place so stale session facts still look valid there.
# Walk the old store until the cursor sits in its session index (old
# transcripts give it more entries than one pass reads).
mkdir -p "$sessions/-old"
touch -t 200001010000 "$sessions/-old"/old-{1..200}.jsonl
old_store=$(discover "$request")
for pass in {1..8}; do
	jq -e '.scan.more and (.scan.stack[0].kind == "index" or .scan.stack[0].kind == "sessions")' <<<"$old_store" >/dev/null && break
	old_store=$(discover "$(jq -c --argjson request "$request" '$request + {scan:.scan}' <<<"$old_store")")
done
jq -e '.scan.more and (.scan.stack[0].kind == "index" or .scan.stack[0].kind == "sessions")' <<<"$old_store" >/dev/null
new_sessions="$tmp/new sessions"
mkdir -p "$new_sessions/-any" "$tmp/linked session logs"
omp_session "$stale" "ACTIVE: fixture" >"$new_sessions/-any/active.jsonl"
cp "$sessions/-any/2000-01-01T00-00Z_resumed.jsonl" "$tmp/linked session logs/ignored.jsonl"
ln -s "$tmp/linked session logs" "$new_sessions/-linked"
ln -s "$tmp/linked session logs/ignored.jsonl" "$new_sessions/-any/ignored.jsonl"
rm "$session_alias"
ln -s "$new_sessions" "$session_alias"
retargeted=$(jq -c --argjson request "$request" '$request + {scan:.scan}' <<<"$old_store")
retargeted_out=$(discover "$retargeted")
jq -e --argjson old "$(jq '.scan.generation' <<<"$old_store")" '.scan.generation == $old + 1' <<<"$retargeted_out" >/dev/null \
	|| { echo "FAIL a new store did not restart the walk: $retargeted_out"; exit 1; }
for pass in {1..8}; do
	jq -e '.scan.more' <<<"$retargeted_out" >/dev/null || break
	retargeted_out=$(discover "$(jq -c --argjson request "$request" '$request + {scan:.scan}' <<<"$retargeted_out")")
done
jq -e --arg stale "$stale" --arg outside "$outside" '
	any(.repos[]; .c == $stale and .session_at > 0)
	and (any(.repos[]; .c == $outside) | not)
' <<<"$retargeted_out" >/dev/null
echo 'ok   Discovery follows the configured store, restarts on retarget, and skips links inside the store'

# A fresh walk reads the spheres' folders before the session index, so a
# large index cannot hold their cards back; a title slot longer than one
# read still gives the session record behind it.
order_root="$tmp/order root"
git init -q "$order_root/repo"
git -C "$order_root/repo" -c user.email=test@example.invalid -c user.name=Test commit -q --allow-empty -m fixture
# An old commit and a recent session: the session alone keeps its card.
quiet="$order_root/quiet"
git init -q "$quiet"
GIT_COMMITTER_DATE=2000-01-01T00:00:00 git -C "$quiet" -c user.email=test@example.invalid -c user.name=Test commit -q --allow-empty -m fixture
long_titled="$tmp/long titled"
git init -q "$long_titled"
big_sessions="$tmp/big sessions"
for i in 1 2 3; do mkdir -p "$big_sessions/-s$i"; touch -t 200001010000 "$big_sessions/-s$i"/old-{1..60}.jsonl; done
mkdir -p "$big_sessions/-long"
{ jq -nc --arg pad "$(printf '%*s' 9000 '')" '{type:"title",v:1,title:"LONG: fixture",pad:$pad}'
	jq -nc --arg cwd "$long_titled" '{type:"session",version:3,cwd:$cwd}'; } >"$big_sessions/-long/long.jsonl"
mkdir -p "$big_sessions/-quiet"
omp_session "$quiet" "QUIET: fixture" >"$big_sessions/-quiet/quiet.jsonl"
order_request=$(jq -nc --argjson at "$stamp" --arg root "$order_root" --arg home "$HOME" \
	'{at:$at,input:[7,[$root],[],[],$home]}')
order_out=$(sh tools/layers.sh repos "$big_sessions" <<<"$order_request")
jq -e --arg repo "$order_root/repo" '.scan.more and any(.repos[]; .c == $repo)' <<<"$order_out" >/dev/null \
	|| { echo "FAIL the first pass did not reach the sphere folder: $order_out"; exit 1; }
for pass in {1..8}; do
	order_out=$(sh tools/layers.sh repos "$big_sessions" <<<"$(jq -c --argjson request "$order_request" '$request + {scan:.scan}' <<<"$order_out")")
	jq -e '.scan.more' <<<"$order_out" >/dev/null || break
done
jq -e --arg long "$long_titled" '(.repos_partial | not) and any(.repos[]; .c == $long and .session_at > 0)' <<<"$order_out" >/dev/null \
	|| { echo "FAIL a long title slot hid the session record: $order_out"; exit 1; }
jq -e --arg quiet "$quiet" 'any(.repos[]; .c == $quiet and .session_at > 0)' <<<"$order_out" >/dev/null
# The next walk reaches the Git roots first; the card keeps its session.
order_out=$(sh tools/layers.sh repos "$big_sessions" <<<"$(jq -c --argjson request "$order_request" '$request + {scan:.scan}' <<<"$order_out")")
jq -e --arg quiet "$quiet" '.scan.more and any(.repos[]; .c == $quiet and .session_at > 0)' <<<"$order_out" >/dev/null \
	|| { echo "FAIL a new walk dropped a card that only its session holds: $order_out"; exit 1; }
echo 'ok   Discovery walks the sphere folders before the session index and reads the record behind a title slot'

# A session in a linked worktree (omp's ~/.omp/wt) counts for its main
# checkout, the card an agent there is on: no card for the worktree folder,
# whether its `.git` names the repo by an absolute or a relative path.
wt_main="$tmp/wt main"
git init -q "$wt_main"
GIT_COMMITTER_DATE=2000-01-01T00:00:00 git -C "$wt_main" -c user.email=test@example.invalid -c user.name=Test commit -q --allow-empty -m fixture
wt_abs="$tmp/omp wt/absolute"
wt_rel="$tmp/omp wt/relative"
git -C "$wt_main" worktree add -q --detach "$wt_abs"
git -C "$wt_main" worktree add -q --detach "$wt_rel"
printf 'gitdir: ../../wt main/.git/worktrees/relative\n' >"$wt_rel/.git"
mkdir -p "$wt_abs/sub"
wt_sessions="$tmp/wt sessions"
mkdir -p "$wt_sessions/-abs" "$wt_sessions/-rel"
omp_session "$wt_abs/sub" "WTABS: fixture" >"$wt_sessions/-abs/abs.jsonl"
omp_session "$wt_rel" "WTREL: fixture" >"$wt_sessions/-rel/rel.jsonl"
wt_request=$(jq -nc --argjson at "$stamp" --arg home "$HOME" '{at:$at,input:[7,[],[],[],$home]}')
wt_out=$(sh tools/layers.sh repos "$wt_sessions" <<<"$wt_request")
for pass in {1..4}; do
	jq -e '.scan.more' <<<"$wt_out" >/dev/null || break
	wt_out=$(sh tools/layers.sh repos "$wt_sessions" <<<"$(jq -c --argjson request "$wt_request" '$request + {scan:.scan}' <<<"$wt_out")")
done
jq -e --arg main "$wt_main" '(.repos | map(.c)) == [$main] and .repos[0].session_at > 0 and (.repos_partial | not)' <<<"$wt_out" >/dev/null \
	|| { echo "FAIL a worktree session did not count for its main checkout: $wt_out"; exit 1; }
echo 'ok   Discovery counts a worktree session for its main checkout'

# A session in an ovnfs checkout counts for the folder the checkout was opened
# on, also from a folder that only the checkout has. One of a linked worktree
# counts for the main checkout. A checkout that ovnfs does not list, or whose
# source is gone, keeps its own card.
ov_mount="$tmp/checkouts"
for name in so-1 so-2 lost gone; do
	git init -q "$ov_mount/$name"
	mkdir -p "$ov_mount/$name/only here" "$tmp/ov sessions/-$name"
	omp_session "$ov_mount/$name/only here" "OV: $name" >"$tmp/ov sessions/-$name/s.jsonl"
done
git init -q "$tmp/ov source"
ov_request=$(jq -nc --argjson at "$stamp" --arg home "$HOME" --arg mount "$ov_mount" --arg one "$tmp/ov source" --arg two "$wt_abs" --arg gone "$tmp/ov gone" \
	'{at:$at,input:[7,[],[],[],$home],checkouts:{mounts:[$mount,$mount],sources:{"so-1":$one,"so-2":$two,gone:$gone}}}')
ov_out=$(sh tools/layers.sh repos "$tmp/ov sessions" <<<"$ov_request")
for pass in {1..4}; do
	jq -e '.scan.more' <<<"$ov_out" >/dev/null || break
	ov_out=$(sh tools/layers.sh repos "$tmp/ov sessions" <<<"$(jq -c --argjson request "$ov_request" '$request + {scan:.scan}' <<<"$ov_out")")
done
jq -e --arg one "$tmp/ov source" --arg main "$wt_main" --arg mount "$ov_mount" \
	'(.repos | map(.c) | sort) == ([$one, $main, $mount + "/lost", $mount + "/gone"] | sort) and all(.repos[]; .session_at > 0) and (.repos_partial | not)' <<<"$ov_out" >/dev/null \
	|| { echo "FAIL an ovnfs checkout's session did not count for its source folder: $ov_out"; exit 1; }
# A scan from before the host named the sources held the checkout's own card.
ov_old=$(sh tools/layers.sh repos "$tmp/ov sessions" <<<"$(jq -c 'del(.checkouts)' <<<"$ov_request")")
jq -e --arg own "$ov_mount/so-1" 'any(.repos[]; .c == $own)' <<<"$ov_old" >/dev/null
ov_out=$(sh tools/layers.sh repos "$tmp/ov sessions" <<<"$(jq -c --argjson request "$ov_request" '$request + {scan:.scan}' <<<"$ov_old")")
jq -e --arg own "$ov_mount/so-1" 'all(.repos[]; .c != $own)' <<<"$ov_out" >/dev/null \
	|| { echo "FAIL the card of an ovnfs checkout outlived its source: $ov_out"; exit 1; }
# A checkout made anew from another folder takes its session along; the first
# source keeps its card by its own, older session.
omp_session "$tmp/ov source" "OV: own" >"$tmp/ov sessions/-so-1/own.jsonl"
touch -t "$(date -r $((stamp - 3600)) +%Y%m%d%H%M.%S 2>/dev/null || date -d "@$((stamp - 3600))" +%Y%m%d%H%M.%S)" "$tmp/ov sessions/-so-1/own.jsonl"
ov_out=$(sh tools/layers.sh repos "$tmp/ov sessions" <<<"$ov_request")
ov_moved=$(jq -c --arg two "$wt_abs" '.checkouts.sources["so-1"] = $two' <<<"$ov_request")
for pass in 1 2; do
	ov_out=$(sh tools/layers.sh repos "$tmp/ov sessions" <<<"$(jq -c --argjson request "$ov_moved" '$request + {scan:.scan}' <<<"$ov_out")")
done
jq -e --arg one "$tmp/ov source" 'any(.repos[]; .c == $one)' <<<"$ov_out" >/dev/null \
	|| { echo "FAIL a checkout's lost session hid its source's own: $ov_out"; exit 1; }
echo 'ok   Discovery counts an ovnfs checkout session for its source folder'

# A parent of home is not permission to enter home. Both a direct exclusion
# and an exclusion through a symlink must protect the same real repository.
parent="$tmp/explicit"
real_home="$parent/real-home"
home_alias="$tmp/home-alias"
blocked="$parent/blocked"
allowed="$parent/allowed"
elsewhere="$tmp/elsewhere"
for dir in "$real_home/private" "$blocked" "$allowed" "$elsewhere"; do git init -q "$dir"; done
for dir in "$real_home/private" "$blocked" "$elsewhere"; do
	git -C "$dir" -c user.email=test@example.invalid -c user.name=Test commit -q --allow-empty -m fixture
done
ln -s "$real_home" "$home_alias"
ln -s "$blocked" "$tmp/blocked-alias"
ln -s "$allowed" "$tmp/allowed-alias"
ln -s "$elsewhere" "$parent/follow-elsewhere"
request_alias=$(jq -nc --argjson at "$stamp" --arg parent "$parent" --arg home "$home_alias" \
	--arg out "$tmp/blocked-alias" --arg inc "$tmp/allowed-alias" --arg elsewhere "$elsewhere" \
	'{at:$at,input:[7,[$parent],[$inc,$elsewhere],[$out],$home]}')
out_alias=$(sh tools/layers.sh repos '' <<<"$request_alias")
jq -e --arg allowed "$allowed" --arg alias "$tmp/allowed-alias" --arg blocked "$blocked" --arg private "$real_home/private" \
	'(.repos | map({c,included_by})) == [{c:$allowed,included_by:$alias}]
		and (.scan.cache | has($blocked) or has($private) | not)' <<<"$out_alias" >/dev/null
echo 'ok   Discovery rejects the real home below a root and resolves override aliases without scanning them'

# Use native directory order to put the repository after the first
# enumeration batch, without assuming that the filesystem sorts its names.
many="$tmp/many"
mkdir -p "$many"
mkdir "$many"/entry-{1..290}
last=$(perl -e 'opendir my $d, $ARGV[0]; @n = grep { /^entry-/ } readdir $d; print $n[-1]' "$many")
late="$many/$last"
git init -q "$late"
git -C "$late" -c user.email=test@example.invalid -c user.name=Test commit -q --allow-empty -m fixture
page_request=$(jq -nc --argjson at "$stamp" --arg root "$many" --arg home "$HOME" \
	'{at:$at,input:[7,[$root],[],[],$home]}')
page_out=$(sh tools/layers.sh repos '' <<<"$page_request")
jq -e '.repos_partial and ([.scan.stack[] | select((.offset // 0) >= 256)] | length > 0)' <<<"$page_out" >/dev/null
for pass in {1..12}; do
	page_next=$(jq -c --argjson request "$page_request" '$request + {scan:.scan}' <<<"$page_out")
	page_out=$(sh tools/layers.sh repos '' <<<"$page_next")
	jq -e '.scan.more' <<<"$page_out" >/dev/null || break
done
jq -e --arg late "$late" '(.repos | map(.c)) == [$late] and (.repos_partial | not)' <<<"$page_out" >/dev/null
echo 'ok   Discovery resumes directory enumeration beyond the first batch'

# Keep the old cache while a partial pass is busy elsewhere. None of these
# roots still qualify: a symlink replaced one, the session disappeared,
# and an explicit root no longer covers the third.
mv "$direct" "$tmp/moved"
ln -s "$tmp/moved" "$direct"
rm "$sessions/-any/2000-01-01T00-00Z_resumed.jsonl"
invalid_request=$(jq -c --argjson request "$page_request" --arg busy "$many" \
	'$request + {scan:(.scan | .generation += 1 | .stack = [{dir:$busy,kind:"root"}])}' <<<"$out")
invalid_out=$(sh tools/layers.sh repos "$sessions" <<<"$invalid_request")
jq -e --arg direct "$direct" --arg outside "$outside" --arg nested "$nested" \
	'.repos_partial and (.repos | map(.c) | index($direct) == null and index($outside) == null and index($nested) == null)' \
	<<<"$invalid_out" >/dev/null
rm "$direct"
mv "$tmp/moved" "$direct"
echo 'ok   Discovery rechecks cached scopes and real paths before a partial publication'

# A git that fails is no answer: the card keeps its commit time and the pass
# is partial. A .git folder with no HEAD is no repository and has no commit.
failing="$tmp/failing"
mkdir -p "$failing/proj" "$failing/empty/.git" "$tmp/failing-bin"
git init -q "$failing/proj" && git -C "$failing/proj" -c user.email=test@example.invalid -c user.name=Test commit -q --allow-empty -m fixture
printf '#!/bin/sh\nexit 1\n' >"$tmp/failing-bin/git" && chmod +x "$tmp/failing-bin/git"
failing_request=$(jq -nc --argjson at "$(date +%s)" --arg root "$failing" --arg home "$HOME" '{at:$at,input:[7,[$root],[],[],$home]}')
failing_out=$(sh tools/layers.sh repos '' <<<"$failing_request")
jq -e --arg p "$failing/proj" '(.repos | map(.c)) == [$p] and (.repos_partial | not)' <<<"$failing_out" >/dev/null || { echo "FAIL a .git folder with no HEAD: $failing_out"; exit 1; }
failing_next=$(jq -c --argjson request "$failing_request" '$request + {at:($request.at + 200), scan:.scan}' <<<"$failing_out")
broken_out=$(PATH="$tmp/failing-bin:$PATH" sh tools/layers.sh repos '' <<<"$failing_next")
jq -e --arg p "$failing/proj" --argjson old "$failing_out" '(.repos | map([.c, .t])) == ($old.repos | map([.c, .t])) and .repos_partial' <<<"$broken_out" >/dev/null || { echo "FAIL a failing git: $broken_out"; exit 1; }
echo 'ok   a git that fails keeps the card and its commit time, and the list counts as partial'
# A git that runs and fails there: the repository is gone, and so is its card.
git init -q --separate-git-dir "$tmp/gone-gitdir" "$failing/moved"
git -C "$failing/moved" -c user.email=test@example.invalid -c user.name=Test commit -q --allow-empty -m fixture
gone_out=$(sh tools/layers.sh repos '' <<<"$failing_request")
rm -rf "$tmp/gone-gitdir"
gone_next=$(jq -c --argjson request "$failing_request" '$request + {at:($request.at + 200), scan:.scan}' <<<"$gone_out")
gone_after=$(sh tools/layers.sh repos '' <<<"$gone_next")
jq -e --arg p "$failing/moved" --argjson before "$gone_out" '([$before.repos[].c] | index($p)) and ([.repos[].c] | index($p) | not) and (.repos_partial | not)' <<<"$gone_after" >/dev/null || { echo "FAIL a .git file with no target: $gone_after"; exit 1; }
echo 'ok   a .git file whose target went away drops the card'

# A full activity cache of inactive checkouts must not keep a new active
# checkout out. Seed the cache directly to avoid a thousand Git processes.
full_request=$(jq -nc --argjson at "$stamp" --arg late "$late" --arg home "$HOME" \
	'{at:$at,input:[7,[$late],[],[],$home],scan:{generation:2,stack:[{dir:$late,kind:"root"}],
	cache:(reduce range(0;1024) as $i ({}; .["/cold/\($i)"] = {generation:2,checked:$at,t:0}))}}')
full_out=$(sh tools/layers.sh repos '' <<<"$full_request")
jq -e --arg late "$late" '(.repos | map(.c)) == [$late] and (.scan.cache | length == 1024)' <<<"$full_out" >/dev/null
echo 'ok   Discovery probes new roots and evicts inactive rows when the cache is full'

# A folder root (a sphere's `discover: "folders"`): every real, non-hidden
# direct folder at any age, Git or not, with no commit probe; a link, a
# file, a hidden folder and a grandchild stay out; an exclusion wins; past
# 64 a root marks the pass partial.
studio="$tmp/studio"
mkdir -p "$studio/cuts" "$studio/old/deeper" "$studio/.hidden" "$studio/gone"
touch -t 200001010000 "$studio/old" "$studio/file"
ln -s "$tmp/stale" "$studio/linked"
git init -q "$studio/repo" && git -C "$studio/repo" -c user.email=t@e.invalid -c user.name=T commit -q --allow-empty -m x
folder_request=$(jq -nc --argjson at "$stamp" --arg home "$HOME" --arg studio "$studio" \
	'{at:$at,input:[7,[],[],[$studio + "/gone"],$home,[$studio]]}')
folder_out=$(sh tools/layers.sh repos '' <<<"$folder_request")
jq -e --arg s "$studio" '
	(.repos | map(.c) | sort) == ([$s + "/cuts", $s + "/old", $s + "/repo"] | sort)
	and all(.repos[]; .f == true)
	and (.repos[] | select(.c == $s + "/cuts") | .t == 0)
	and (.repos_partial | not)' <<<"$folder_out" >/dev/null || { echo "FAIL folder root: $folder_out"; exit 1; }
mkdir "$studio"/many-{1..70}
many_out=$(sh tools/layers.sh repos '' <<<"$folder_request")
for pass in {1..4}; do
	jq -e '.scan.more' <<<"$many_out" >/dev/null || break
	many_out=$(sh tools/layers.sh repos '' <<<"$(jq -c --argjson request "$folder_request" '$request + {scan:.scan}' <<<"$many_out")")
done
jq -e '(.scan.found | length) == 64 and .repos_partial' <<<"$many_out" >/dev/null || { echo "FAIL folder root cap: $(jq -c '{n:(.scan.found|length),p:.repos_partial}' <<<"$many_out")"; exit 1; }
echo 'ok   Discovery lists each direct folder of a folder root, at any age, up to 64'

# Use one status read and one last-commit read. The path list keeps the
# order and quoting from porcelain v2, including rename and conflict paths.
mkdir "$tmp/git-bin"
cat >"$tmp/git-bin/git" <<'SH'
#!/bin/sh
[ "$1 $2 $3 $4 $5 $6" = '--no-optional-locks -c core.fsmonitor=false -c log.showSignature=false -C' ] || exit 1
shift 7
case "$*" in
'-c core.quotePath=false status --porcelain=v2 --branch --untracked-files=all --ignore-submodules=dirty')
	printf '%s\n' '# branch.head main' "# branch.ab +${GIT_TEST_AHEAD:-9} -0"
	printf '%s\n' '1 .M N... 100644 100644 100644 aaa bbb  file with spaces'
	printf '%s\t%s\n' '2 R. N... 100644 100644 100644 aaa bbb R100 new path' 'old path'
	printf '%s\n' 'u UU N... 100644 100644 100644 100644 aaa bbb ccc conflict' '? "tab\tand\\slash"'
	for i in 1 2 3 4 5 6; do printf '? untracked%s\n' "$i"; done
	;;
'log -1 --format=%ct%x09%s') printf '1720000000\tA subject\twith tabs\n' ;;
'log --format=%h%x09%s -n 8 @{upstream}..HEAD --')
	if [ "${GIT_TEST_FAIL:-0}" = 1 ]; then printf 'deadbee\tPartial output\n'; exit 1; fi
	for i in 9 8 7 6 5 4 3 2; do printf 'abc000%s\tCommit %s\n' "$i" "$i"; done
	;;
*) exit 1 ;;
esac
SH
chmod +x "$tmp/git-bin/git"
git_run() { PATH="$tmp/git-bin:$PATH" sh tools/layers.sh 1 0 <<<"$direct"; }
out=$(git_run)
jq -e --arg d "$direct" '.git[$d] |
	.b == "main" and .def and .d == 10 and .a == 9 and .t == 1720000000 and .s == "A subject\twith tabs"
	and .f == [
		{x:".M", p:" file with spaces"}, {x:"R.", p:"new path"}, {x:"UU", p:"conflict"},
		{x:"??", p:"\"tab\\tand\\\\slash\""},
		(range(1; 5) | {x:"??", p:"untracked\(.)"})
	]
	and .c == [range(9; 1; -1) | {h:"abc000\(.)", s:"Commit \(.)"}]
' >/dev/null <<<"$out" || { echo "FAIL git detail: $out"; exit 1; }
out=$(GIT_TEST_FAIL=1 git_run)
jq -e --arg d "$direct" '.git[$d] | .a == 9 and (.f | length) == 8 and (has("c") | not)' >/dev/null <<<"$out"
out=$(GIT_TEST_AHEAD=0 git_run)
jq -e --arg d "$direct" '.git[$d] | .a == 0 and (has("c") | not)' >/dev/null <<<"$out"
echo 'ok   git details: subject, ordered paths and commits, with no list on a failed or unnecessary upstream read'
# A branch with no upstream counts the commits that no remote's branch has; one
# whose upstream is gone, a detached HEAD, and a repository with no remote none.
(
	set -e
	export GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.invalid GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.invalid
	p="$tmp/push"
	mkdir "$p"
	git init -q --bare -b main "$p/o.git"
	git init -q -b main "$p/r"
	save() { git -C "$1" commit -q --allow-empty -m "$2"; }
	save "$p/r" base
	facts() { printf '%s\n' "$1" "$p/r" | sort -u | sh tools/layers.sh 1 0 | jq -c --arg d "$1" '.git[$d] | [.a, [.c[]?.s]]'; }
	want() { [ "$2" = "$3" ] || { echo "FAIL $1: $2"; exit 1; }; }
	want 'no remote' "$(facts "$p/r")" '[0,[]]'
	git -C "$p/r" remote add origin "$p/o.git"
	want 'a remote that has nothing' "$(facts "$p/r")" '[1,["base"]]'
	git -C "$p/r" push -q origin main
	want 'pushed without an upstream' "$(facts "$p/r")" '[0,[]]'
	git -C "$p/r" switch -q -c topic
	: >"$p/r/head"; git -C "$p/r" add head # a file that Git could take for HEAD
	save "$p/r" one; save "$p/r" two
	want 'a branch never pushed' "$(facts "$p/r")" '[2,["two","one"]]'
	git -C "$p/r" worktree add -q --detach "$p/d" topic
	want 'a detached HEAD' "$(facts "$p/d")" '[0,[]]'
	git -C "$p/r" push -q -u origin topic
	save "$p/r" three
	want 'an upstream' "$(facts "$p/r")" '[1,["three"]]'
	git -C "$p/r" update-ref -d refs/remotes/origin/topic
	want 'an upstream that is gone' "$(facts "$p/r")" '[0,[]]'
	git clone -q --single-branch -b main "$p/o.git" "$p/s"
	git -C "$p/s" switch -q -c new
	save "$p/s" new
	want 'a single-branch clone' "$(facts "$p/s")" '[0,[]]'
	git -C "$p/s" push -q "$p/o.git" HEAD:refs/heads/hidden
	git -C "$p/s" config remote.origin.fetch '+refs/heads/*:refs/remotes/origin/*'
	git -C "$p/s" config --add remote.origin.fetch '^refs/heads/hidden'
	git -C "$p/s" fetch -q origin
	want 'a pushed branch hidden by a negative refspec' "$(facts "$p/s")" '[0,[]]'
	git -C "$p/s" remote add complete "$p/o.git"
	git -C "$p/s" config --add remote.complete.fetch '^refs/tags/*'
	git -C "$p/s" fetch -q complete
	save "$p/s" local
	want 'a second remote tracks all heads but not tags' "$(facts "$p/s")" '[1,["local"]]'
	git clone -q --bare "$p/o.git" "$p/b.git"
	git -C "$p/b.git" worktree add -q "$p/bw" main
	want 'a worktree of a bare clone' "$(facts "$p/bw")" '[0,[]]'
) || exit 1
echo 'ok   commits to push on a branch with no upstream'
# A name beyond ASCII is shown as written; one that would break a row stays
# quoted. A name that is not UTF-8 (only the index can hold it on macOS) comes
# with U+FFFD, under any locale.
git init -q "$tmp/names"
: >"$tmp/names/Überblick ü.md"; : >"$tmp/names/q\"uote"; : >"$tmp/names/"$'ta\tb'
git -C "$tmp/names" update-index --add --cacheinfo "100644,$(git -C "$tmp/names" hash-object -w --stdin </dev/null),"$'bad\351name'
out=$(LC_ALL=en_US.UTF-8 sh tools/layers.sh 1 0 <<<"$tmp/names")
jq -e --arg d "$tmp/names" '.git[$d] | .d == 4 and ([.f[].p] | sort) == (["Überblick ü.md", "\"q\\\"uote\"", "\"ta\\tb\"", "bad\ufffdname"] | sort)' >/dev/null <<<"$out" \
	|| { echo "FAIL changed names: $out"; exit 1; }
echo 'ok   changed names are shown as written; tab and quote names stay quoted'

# Drive the real host scheduler, process callbacks and layer store with a fixture clock.
cp -R lib "$tmp/lib"
xdg="$tmp/data"
profile_root="$xdg/omp/profiles/work"
mkdir -p "$profile_root"
shell_sessions=$(env -i HOME="$HOME" PATH=/usr/bin:/bin OMP_PROFILE=work PI_CONFIG_DIR=./.omp \
	PI_CODING_AGENT_DIR=/other XDG_DATA_HOME="$xdg" /bin/sh -c '. tools/omp-agent-dir.sh; omp_agent_dir --sessions')
[ "$shell_sessions" = "$profile_root/sessions" ]
shell_default=$(env -i HOME="$HOME" PATH=/usr/bin:/bin OMP_PROFILE=default PI_PROFILE=work PI_CONFIG_DIR=./.omp \
	PI_CODING_AGENT_DIR="$HOME/.omp/profiles/work/agent" /bin/sh -c '. tools/omp-agent-dir.sh; omp_agent_dir')
[ "$shell_default" = "$HOME/.omp/agent" ]
shell_literal=$(env -i HOME="$HOME" PATH=/usr/bin:/bin PI_CODING_AGENT_DIR='~/agent' \
	/bin/sh -c '. tools/omp-agent-dir.sh; omp_agent_dir')
[ "$shell_literal" = "$(pwd -P)/~/agent" ]
printf 'local HOME = %s\nlocal xdg = %s\nlocal profile_sessions = %s\n' \
	"$(jq -n --arg p "$HOME" '$p')" "$(jq -n --arg p "$xdg" '$p')" "$(jq -n --arg p "$shell_sessions" '$p')" >"$tmp/host.luau"
cat >>"$tmp/host.luau" <<'LUA'
local on, dirs = { git = true, forge = true }, { "/card one" }
local roots, configured = "/roots one", "/custom sessions"
local discovery_on = true
local jobs, provider_dirs, shown = {}, nil, nil
local clock = 0
local os = { time = function() return clock end }
local fixture = { enabled = false }
local warnings = 0
local function warn_once(key, message, detail)
	assert(key == "layers", `{key}: {message}: {detail}`)
	warnings += 1
end
local tern = {
	plugin = { dir = "/fixture" },
	getenv = function(key) return ({ HOME = HOME, OMP_PROFILE = "work", PI_CONFIG_DIR = "./.omp", PI_CODING_AGENT_DIR = "/other", XDG_DATA_HOME = xdg })[key] end,
	fs = { exists = function(path) return path == xdg .. "/omp/profiles/work" end },
	kv = { get = function(key) assert(key == "sessions_dir"); return configured end },
	json = { decode = function(raw) return raw end, encode = function(raw) return raw end },
	process = { run = function(argv, opts, cb)
		assert(argv[1] == "/bin/sh" and argv[2] == "/fixture/tools/layers.sh")
		assert(opts.timeout_ms == (if argv[3] == "repos" then 3000 else 30000))
		local flags = if argv[3] == "have" then "have" elseif argv[3] == "repos" then "001" else table.concat(argv, "", 3, 4) .. "0"
		assert(jobs[flags] == nil, "duplicate " .. flags)
		local batch
		if flags == "100" then
			batch = string.split(opts.stdin, "\n")
			assert(#argv == 4)
		elseif flags == "001" then
			assert(#argv == 4 and argv[4] == (configured or profile_sessions))
			assert(opts.stdin.input == roots)
		elseif flags ~= "have" then
			assert(flags == "010" and opts.stdin == nil and #argv == 4 + math.min(64, #dirs))
			batch = table.move(argv, 5, #argv, 1, {})
		end
		if batch then assert(#batch <= 64) end
		jobs[flags] = { cb = cb, batch = batch, request = if flags == "001" then opts.stdin else nil }
	end },
}
local Layers = require("./lib/layers")
local Providers = { step = function(_now, _on, folders) provider_dirs = folders end, push_step = function() end }
local function discovery_input()
	if not discovery_on then return nil, nil end
	-- The scope leaves out the exclusions; roots stands in for both here.
	return roots, configured or profile_sessions, roots, {}
end
LUA
sed -n -e '/^local function sessions_dir(/,/^end$/p' \
	-e '/^local LAYERS_S =/,/^local have_poll =/p' \
	-e '/^local function spawn_layers(/,/^end$/p' \
	-e '/^local function layer_due(/,/^end$/p' \
	-e '/^local function run_git(/,/^end$/p' \
	-e '/^local function run_layers(/,/^end$/p' host.luau >>"$tmp/host.luau"
cat >>"$tmp/host.luau" <<'LUA'
local function tick(now, expected)
	clock = now
	jobs = {}
	Layers.want(1, on, dirs, nil, nil, nil, nil, nil, shown)
	run_layers(now)
	local flags = {}
	for key in jobs do table.insert(flags, key) end
	table.sort(flags)
	local got = table.concat(flags, ",")
	if expected ~= false then assert(got == (expected or ""), `at {now}: expected {expected}, got {got}`) end
	return jobs
end
local function finish(job, raw, timeout)
	job.cb({ status = if timeout then -1 else 0, timed_out = timeout or false, stderr = "", stdout = raw or {} })
end
local function poll(now, expected)
	for _, job in tick(now, expected) do finish(job) end
end
poll(0, "010,100,have")
poll(1)
on.repos = true; poll(2, "001")
roots = "/roots two"; poll(3, "001")
configured = nil; poll(4, "001")
on.repos = nil; poll(5)
poll(29); poll(30, "100")
on.repos = true; poll(31, "001")
poll(59); poll(60, "100"); poll(61, "001")
on.git = nil; poll(62)
on.repos = nil; poll(63)
poll(300, "010"); poll(301)
dirs = { "/other card" }; poll(302, "010")
on.forge = nil; poll(303)
on.forge = true; poll(304, "010")

-- More folders than a provider accepts. Each reader starts with the shown
-- folder, then rotates through the rest without moving the other cursors.
dirs = {}
for i = 1, 1004 do table.insert(dirs, string.format("/repo/%04d", i)) end
local visible = dirs[1004]
shown = { [visible] = true }
local function batch(job, first)
	assert(#job.batch == 64 and job.batch[1] == visible)
	for i = 2, 64 do assert(job.batch[i] == dirs[first + i - 2]) end
end
local function row(branch) return { b = branch, d = 0, a = 0, t = 10 } end
local function git(branch, first)
	return { git = { [visible] = row(branch), [dirs[first]] = row(branch), [dirs[999]] = row("unsolicited") } }
end
on.git, on.repos = true, true
local first = tick(305, "001,010,100")
assert(#provider_dirs == 1000 and provider_dirs[1] == dirs[1004] and provider_dirs[1000] == dirs[999])
batch(first["100"], 1); batch(first["010"], 1)
finish(first["100"], git("first", 1))
finish(first["010"], { forge = { [visible] = { pr = 3, is = 1 } } })
finish(first["001"], nil, true)
assert(Layers.view().forge[visible].pr == 3 and Layers.view().git[visible].b == "first")
on.forge = nil; poll(306)
local second = tick(335, "001,100")
batch(second["100"], 64)
finish(second["001"])
finish(second["100"], { git = { [dirs[64]] = row("second") } })
local view = Layers.view()
assert(view.git[visible] == nil and view.git[dirs[1]].b == "first" and view.git[dirs[64]].b == "second")
assert(view.git[dirs[999]] == nil)

-- A hanging git child cannot delay or discard the forge and discovery
-- answer. Its eventual timeout must retain both earlier git batches.
on.forge = true
local pending = tick(365, "001,010,100")
batch(pending["100"], 127); batch(pending["010"], 64)
finish(pending["001"], { repos = { { n = "seen", c = "/discovered", t = 1 } } })
finish(pending["010"], { forge = { [visible] = { pr = 7, is = 1 } } })
assert(view.repos[1].c == "/discovered" and view.forge[visible].pr == 7)
finish(pending["100"], nil, true)
assert(warnings == 2 and view.git[dirs[1]].b == "first" and view.git[dirs[64]].b == "second")

-- The context-only reader has its own rotation and merges into the
-- provider request without changing the chip. Switching back resumes it.
Layers.provider_take("tracker", { simul_layer = 1, label = "Tracker", wants = { "git" } }, false)
on.git, on.repos, on.forge, on.tracker = nil, nil, nil, true
local ctx1 = tick(366, "100")["100"]
batch(ctx1, 1); finish(ctx1, git("ctx1", 1))
local ctx2 = tick(396, "100")["100"]
batch(ctx2, 64); finish(ctx2, git("ctx2", 64))
local ctx = Layers.context("tracker", { visible, dirs[1], dirs[64], dirs[999] }, function() error("unexpected past read") end)
assert(ctx.git[visible].branch == "ctx2" and ctx.git[dirs[1]].branch == "ctx1" and ctx.git[dirs[64]].branch == "ctx2")
assert(ctx.git[dirs[999]] == nil and view.git[visible] == nil and view.git[dirs[1]].b == "first")
on.git = true
local resumed = tick(397, "100")["100"]
assert(#resumed.batch == 32 and resumed.batch[1] == visible and resumed.batch[32] == dirs[157])
finish(resumed, git("resumed", 127))
local rest = tick(398, "100")["100"]
assert(#rest.batch == 32 and rest.batch[1] == dirs[158] and rest.batch[32] == dirs[189])
finish(rest, { git = { [dirs[158]] = row("rest") } })
assert(view.git[visible].b == "resumed" and view.git[dirs[158]].b == "rest" and view.git[dirs[1]].b == "first")

-- Every batch containing the shown folder takes the entire 30 seconds.
-- Let two singleton attempts time out before the disk recovers. During
-- each five-minute wait, all 70 quick folders must publish fresh facts.
for _, context_only in { false, true } do
	local root = if context_only then "/context/" else "/git/"
	local start = if context_only then 3000 else 1000
	local slow = root .. "shown"
	on = if context_only then { tracker = true } else { git = true }
	dirs, shown = { slow }, { [slow] = true }
	for i = 1, 70 do table.insert(dirs, root .. i) end
	local function facts()
		return if context_only then Layers.context("tracker", dirs, function() error("unexpected past read") end).git else view.git
	end
	local branch = if context_only then "branch" else "b"
	local pending, deadline, last_timeout = nil, 0, 0
	local failed_alone, rejoined = 0, false
	for now = start, start + 1300, 2 do
		clock = now
		if pending and now == deadline then
			finish(pending, nil, true)
			assert(facts()[slow][branch] == "seed", "a timeout discarded the last good fact")
			if #pending.batch == 1 then
				failed_alone += 1
				last_timeout = now
			end
			pending = nil
		end
		local jobs = tick(now, false)
		if jobs.have then finish(jobs.have) end
		local job = jobs["100"]
		if not job then continue end
		assert(not pending, "the previous Git process is still running")
		local has_slow = table.find(job.batch, slow) ~= nil
		rejoined = has_slow and failed_alone == 2 and #job.batch > 1 and facts()[slow][branch] ~= "seed"
		if has_slow and failed_alone > 0 and not rejoined then
			assert(#job.batch == 1 and now >= last_timeout + 300, "retry the slow folder alone, only after its backoff")
			local latest = facts()
			for i = 2, #dirs do
				local fact = latest[dirs[i]]
				assert(fact and (tonumber(fact[branch]) or 0) > last_timeout, dirs[i] .. " starved between retries")
			end
		end
		if has_slow and now > start and failed_alone < 2 then
			pending, deadline = job, now + 30
		else
			local rows = {}
			for _, dir in job.batch do rows[dir] = row(if now == start then "seed" else tostring(now)) end
			finish(job, { git = rows })
			if rejoined then break end
		end
	end
	assert(failed_alone == 2 and rejoined, "a successful singleton retry must rejoin the normal rotation")
end
print("ok   slow shown folders retain their facts without starving Git or provider-context reads")

on = { repos = true }
local function discovery_tick()
	local jobs = tick(clock + 1, false)
	if jobs.have then finish(jobs.have) end
	return jobs["001"]
end
local late = assert(discovery_tick())
discovery_on = false
finish(late, { repos = { { n = "late", c = "/late", t = 1 } }, repos_partial = true })
assert(discovery_tick() == nil and #Layers.view().repos == 0 and Layers.view().repos_partial == nil)
discovery_on = true
local resumed = assert(discovery_tick())
assert(resumed.request.scan == nil)
finish(resumed, { repos = {}, repos_partial = true, scan = { more = true, tag = "continue" } })
assert(Layers.view().repos_partial)
local continued = assert(discovery_tick())
assert(continued.request.scan.tag == "continue")
finish(continued, { repos = {}, repos_partial = false, scan = { more = false } })
assert(discovery_tick() == nil and Layers.view().repos_partial == nil)

-- A new scope (here a new sphere root) keeps the cards and the cache and
-- walks again from the top; Off clears both.
roots = "/roots three"
local walk = assert(discovery_tick())
finish(walk, { repos = { { n = "kept", c = "/kept", t = 1 } }, repos_partial = false,
	scan = { more = false, stack = {}, cache = { ["/kept"] = { t = 1 } } } })
roots = "/roots four"
local again = assert(discovery_tick())
assert(again.request.scan ~= nil and again.request.scan.stack == nil and again.request.scan.cache["/kept"] ~= nil,
	"a new scope keeps the cache and walks again")
assert(#Layers.view().repos == 1 and Layers.view().repos[1].c == "/kept", "a new scope keeps the cards until its pass")
finish(again, { repos = { { n = "kept", c = "/kept", t = 1 } }, repos_partial = false, scan = { more = false, cache = {} } })
discovery_on = false
assert(discovery_tick() == nil and #Layers.view().repos == 0)
discovery_on = true
assert(assert(discovery_tick()).request.scan == nil)
print("ok   Discovery stops even with a stale request; a late result cannot publish, and a partial cursor resumes")
print("ok   Discovery keeps its cards and cache for a new scope and clears them when Off")
LUA
luau "$tmp/host.luau"
echo 'ok   independent 64-folder git, provider-context and forge batches; merges and discovery survive a git timeout'
# A non-directory ancestor counts as a missing folder, not a transient error.
list_script=$(sed -n '/^function Providers.list(/,/^]]$/p' host.luau | sed '1,/local script = \[\[/d;$d')
touch "$tmp/not-a-folder"
/bin/sh -c "$list_script" simul-list "$tmp/not-a-folder/layers" "$tmp/missing" >"$tmp/list-output" 2>"$tmp/list-state"
printf 'OK\0' | cmp - "$tmp/list-output"
mkdir "$tmp/candidates"
touch "$tmp/candidates/ci.sh" "$tmp/candidates/ci.json" "$tmp/candidates/bad!.json" "$tmp/candidates/abcdefghijklmnopqrstuvwxyz1234567.sh"
chmod +x "$tmp/candidates/"*
touch "$tmp/candidates/ci.conf"
ln -s "$tmp" "$tmp/candidates/ci"
/bin/sh -c "$list_script" simul-list "$tmp/candidates" "$tmp/candidates" >"$tmp/list-output" 2>"$tmp/list-state"
tr '\0' '\n' <"$tmp/list-output" | LC_ALL=C sort >"$tmp/sorted"
printf '%s\n' ./ci.json ./ci.sh @./ci OK | cmp - "$tmp/sorted"
printf './ci.json\0OK\0' | cmp - "$tmp/list-state"

# The listing never follows links. Its separate target check admits only
# executable files, not searchable folders, dangling links or data files.
target_script=$(sed -n 's/^[[:space:]]*TARGET = \[\[\(.*\)\]\],$/\1/p' host.luau)
ln -s "$tmp/candidates/ci.conf" "$tmp/data-link"
ln -s "$tmp/missing" "$tmp/broken-link"
ln -s "$tmp/candidates/ci.sh" "$tmp/program-link"
for path in "$tmp/candidates/ci" "$tmp/data-link" "$tmp/broken-link"; do
	if /bin/sh -c "$target_script" simul-target "$path"; then echo "FAIL accepted $path as a provider"; exit 1; fi
done
/bin/sh -c "$target_script" simul-target "$tmp/program-link"

# Drive provider callbacks separately from the clock. The host and layer store
# are real; only directory listings, the JSON transport and child processes are fake.
cat >"$tmp/providers.luau" <<'LUA'
local Layers = require("./lib/layers")
local HOME, HAVE_S = "/fixture", 600
local config, state = HOME .. "/.config/simul/layers", HOME .. "/.local/state/simul/layers"
local programs, files = {}, { "p01.json" }
for i = 1, 12 do
	programs[i] = string.format("p%02d.sh", i)
	table.insert(files, string.format("f%02d.json", i))
end
local jobs, reads = {}, {}
local peak_jobs, peak_reads, requests, samples = 0, 0, 0, 0
local fail_spawn, fail_read
local function warn_once() end
local context = Layers.context
Layers.context = function(...)
	samples += 1
	return context(...)
end
local tern = {
	getenv = function() return nil end,
	json = {
		array = function() return {} end,
		encode = function(request) requests += 1; return request end,
		decode = function(text)
			if text == "invalid" then error("invalid JSON") end
			if text == "draft" then return { simul_layer = 2, prompt = "Draft" } end
			return { simul_layer = 2, label = text, every = 3600, wants = { "lanes" } }
		end,
	},
	process = { run = function(argv, opts, cb)
		if argv[1] == "/bin/sh" then
			assert(argv[5] == config and argv[6] == state and opts.timeout_ms == 5000)
			cb({ stdout = "./" .. table.concat(programs, "\0./") .. "\0OK\0", stderr = "./" .. table.concat(files, "\0./") .. "\0OK\0", status = 0 })
		elseif argv[1] == "/usr/bin/head" then
			local id = assert(string.match(argv[4], "/([^/]+)%.json$"))
			if id == fail_read then error("cannot start head") end
			table.insert(reads, { id = id, argv = argv, opts = opts, cb = cb })
			peak_reads = math.max(peak_reads, #reads)
		else
			local id = assert(string.match(argv[1], "/([^/.]+)%.[^/]+$"))
			if id == fail_spawn then error("cannot start program") end
			table.insert(jobs, { id = id, request = opts.stdin, cb = cb, opts = opts })
			peak_jobs = math.max(peak_jobs, #jobs)
		end
	end },
}
LUA
sed -n '/^type ProviderEntry =/,/^-- A disabled reader/p' host.luau >>"$tmp/providers.luau"
cat >>"$tmp/providers.luau" <<'LUA'
local function finish(job, text, status, timed_out)
	job.cb({ stdout = text or job.id, stderr = "", status = status or 0, timed_out = timed_out or false })
end
local on, dirs = {}, { "/old" }
for now = 0, 2 do
	Providers.step(now, on, dirs, dirs)
	Providers.push_step(now)
	assert(#jobs == 4 and #reads == 4)
	for _, r in reads do assert(r.id ~= "p01", "a program and file discovered together must never publish the pushed chip") end
	while #jobs > 0 do
		local j = table.remove(jobs)
		assert(#j.request.dirs == 0 and #j.request.forge == 0 and j.opts.timeout_ms == 30000)
		finish(j)
	end
	while #reads > 0 do
		local r = table.remove(reads)
		assert(r.argv[2] == "-c" and tonumber(r.argv[3]) == 1024 * 1024 + 1 and r.opts.timeout_ms == 5000)
		finish(r)
	end
end
assert(#Layers.view().providers == 24)
assert(not Layers.provider("p01").pushed and Layers.provider("f12").pushed)

-- p12 waits behind the first four. Newly enabled p05..p11 must wait behind p12.
for i = 1, 4 do on[string.format("p%02d", i)] = true end
on.p12 = true
Providers.step(3, on, dirs, dirs)
assert(#jobs == 4 and samples == 4)
for i = 5, 11 do on[string.format("p%02d", i)] = true end
dirs = {}
for i = 1, 64 do dirs[i] = string.format("/project/%02d", i) end
local before = requests
for now = 4, 6 do Providers.step(now, on, dirs, dirs) end
assert(samples == 4 and requests == before, "waiting providers must not build requests or sample context")
finish(table.remove(jobs))
Providers.step(7, on, dirs, dirs)
assert(#jobs == 4 and jobs[4].id == "p12", "the oldest due provider goes first")
local ran = {}
for now = 8, 15 do
	while #jobs > 0 do
		local j = table.remove(jobs)
		if j.request.dirs[1] == dirs[1] then
			assert(table.concat(j.request.dirs, ":") == table.concat(dirs, ":"))
			ran[j.id] = true
		end
		finish(j)
	end
	Providers.step(now, on, dirs, dirs)
end
for id in on do assert(ran[id], id .. " never ran with the current folders") end

local delivered = {}
for id in on do
	Layers.ask_prompt(id, { act = { key = "draft", dir = dirs[1], item = "one" }, cwd = dirs[1],
		current = function() return true end, deliver = function() delivered[id] = true end })
end
fail_spawn = "p01"
for now = 16, 21 do
	Providers.step(now, on, dirs, dirs)
	while #jobs > 0 do
		local j = table.remove(jobs)
		assert(j.request.act.key == "draft")
		finish(j, if j.id == "p03" then "invalid" else "draft", if j.id == "p04" then 1 else 0, j.id == "p02")
	end
end
for id in on do
	assert(Layers.pending_prompt(id, true) == nil and (delivered[id] == true) == (id > "p04"))
end
assert(peak_jobs == 4 and Providers.running == 0, "all kinds of program completion release the slot")

-- Replace an id while its old child still holds a slot. Its late answer is stale.
fail_spawn = nil
dirs = { "/different" }
Providers.step(29, on, dirs, dirs)
assert(#jobs == 4 and jobs[1].id == "p01")
programs[1] = "p01.replacement"
Providers.step(30, on, dirs, dirs)
assert(#jobs == 4)
finish(table.remove(jobs, 1), "stale")
assert(Layers.provider("p01") == nil)
for now = 31, 40 do
	Providers.step(now, on, dirs, dirs)
	while #jobs > 0 do finish(table.remove(jobs)) end
end
assert(Layers.provider("p01").label == "p01" and peak_jobs == 4)

fail_read = "f01"
for now = 30, 35 do
	Providers.push_step(now)
	while #reads > 0 do
		local r = table.remove(reads)
		finish(r, if r.id == "f02" then string.rep("x", 1024 * 1024 + 1) else "updated", 0, r.id == "f03")
	end
end
for i = 1, 12 do
	local id = string.format("f%02d", i)
	assert(Layers.provider(id).label == (if i <= 3 then id else "updated"))
end
assert(peak_reads == 4 and Providers.reading == 0)

-- JSON providers can distinguish a line break inside one path from two
-- separate paths. Only the built-in reader excludes its record delimiters.
do
	local joined, tab, vertical = "/a\n/b", "/tab\tname", "/v\vname"
	programs, on, dirs = { "paths.sh" }, { paths = true, forge = true }, { joined, tab, vertical, "/safe" }
	local response = { simul_layer = 2, label = "Paths", wants = { "lanes" }, forge = {}, every = 3600 }
	tern.json.decode = function() return response end
	local function tick(now)
		Layers.want(1, on, dirs)
		local chips, builtin, facts, shown, fallback = Layers.wanted()
		Providers.step(now, chips, facts, fallback)
		assert(#jobs == 1 and jobs[1].id == "paths", "expected a fresh request for the current folders")
		local job = table.remove(jobs)
		finish(job)
		return job.request, builtin, shown
	end
	tick(80) -- describe
	local request, builtin, shown = tick(81)
	assert(shown == 2 and #builtin == 2 and builtin[1] == "/safe" and builtin[2] == vertical)
	assert(#request.dirs == 4 and request.dirs[1] == joined and request.dirs[3] == tab and request.dirs[4] == vertical)
	assert(request.context.lanes[joined] and request.context.lanes[tab])
	assert(#request.forge == 2 and request.forge[1] == joined and request.forge[2] == tab)
	on.forge = false
	tick(82)
	dirs = { "/a", "/b", tab, "/safe" }
	local split = tick(83)
	assert(#split.dirs == 4 and split.dirs[1] == "/a" and split.dirs[2] == "/b")
	Layers.want(1, nil)
end

-- Change the usage window just before the next describe. Its chip must
-- still name the window of the retained values and chart.
do
	programs, on, dirs = { "omp.sh" }, { omp = true }, { "/usage" }
	local function usage(now, choice, status)
		Layers.want(1, on, dirs, nil, { omp = { window = choice } })
		Providers.step(now, on, dirs, {})
		local job = assert(table.remove(jobs))
		assert(job.id == "omp" and not job.request.act)
		local window = if job.request.options then job.request.options.window else "7d"
		local hourly = window == "24h"
		local response = {
			simul_layer = 1, label = "omp " .. window, every = 300,
			options = { window = { values = { "24h", "7d", "30d" }, default = "7d" } },
			cols = { { id = "cost", label = "Cost", kind = "money" },
				{ id = "spend", label = if hourly then "Spend per hour" else "Spend per day", kind = "trend" } },
		}
		if #job.request.dirs > 0 then
			response.dirs = { [dirs[1]] = { vals = { cost = if hourly then 24 else 70,
				spend = if hourly then table.create(24, 1) else table.create(7, 10) } } }
		end
		tern.json.decode = function() return response end
		finish(job, nil, status)
		return job.request
	end
	assert(usage(120, nil).options == nil)
	assert(usage(121, nil).options.window == "7d")
	assert(usage(719, "24h").dirs[1] == dirs[1])
	-- Switch back exactly at the describe deadline. The new full read fails.
	local request = usage(720, "7d")
	assert(#request.dirs == 0 and request.options.window == "24h")
	local function check_hourly()
		local p = Layers.provider("omp")
		local vals = p.dirs[dirs[1]].vals
		assert(p.label == "omp 24h" and vals.cost == 24 and p.cols[2].label == "Spend per hour" and #vals.spend == 24)
	end
	check_hourly()
	local failed = usage(721, "7d", 1)
	assert(failed.dirs[1] == dirs[1] and failed.options.window == "7d")
	check_hourly()
	-- No further facts calls: the next describe must ignore the failed attempt.
	on = {}
	assert(#usage(1320, "7d").dirs == 0)
	check_hourly()
	Layers.want(1, nil)
end

-- Four 30-second runs per round take longer than HAVE_S to visit 88
-- providers. Every provider keeps wanting facts, even when its next
-- describe comes due. The Projects view must get both kinds of answer.
programs, on, dirs = {}, { agents = false, history = false }, { "/under load" }
for i = 1, 88 do
	local id = string.format("slow%02d", i)
	programs[i], on[id] = id .. ".sh", true
end
local describes = {}
local function answer(job, raw)
	tern.json.decode = function() return raw end
	finish(job)
end
for round = 0, 87 do
	Providers.step(1360 + round * 30, on, dirs, {})
	assert(#jobs == 4, "a full queue must use exactly four slots")
	while #jobs > 0 do
		local job = table.remove(jobs)
		local response = { simul_layer = 2, label = job.id, every = 30 }
		if #job.request.dirs == 0 then
			describes[job.id] = (describes[job.id] or 0) + 1
			if describes[job.id] > 1 then response.options = { period = { label = "Period", values = { "day", "week" } } } end
		else
			assert(job.request.dirs[1] == dirs[1])
			response.dirs = { [dirs[1]] = { bits = { { text = job.id } } } }
		end
		answer(job, response)
	end
end
local columns = require("./lib/facts").columns({ layers = Layers.view(), on = on, now = 3970 })
assert(#columns == 88, "all providers must appear in Projects")
for _, column in columns do
	local cell = column.cells[dirs[1]]
	assert(cell and cell.bits[1].text == column.id, column.id .. " never published its folder facts")
	assert(column.options and column.options[1].label == "Period", column.id .. " never published its new option")
end
print("ok   provider dispatch: 88 enabled layers publish folder facts and new options under sustained load")

-- These two lists have the same newline-joined text. The Projects view
-- must lose the old folder and gain both new ones without waiting for a poll.
programs, on, dirs = { "linebreak.sh" }, { linebreak = true }, { "/one\n/two" }
local function answer_folders(now)
	Providers.step(now, on, dirs, {})
	local job = assert(table.remove(jobs), "new folders must trigger a facts call")
	assert(job.id == "linebreak" and #job.request.dirs == #dirs and #jobs == 0)
	local response = { simul_layer = 2, label = job.id, every = 3600, dirs = {} }
	for _, dir in job.request.dirs do response.dirs[dir] = { bits = { { text = "here" } } } end
	answer(job, response)
end
Providers.step(4000, on, dirs, {})
answer(assert(table.remove(jobs)), { simul_layer = 2, label = "linebreak" })
answer_folders(4001)
assert(Layers.provider("linebreak").dirs[dirs[1]])
dirs = { "/one", "/two" }
answer_folders(4002)
local current = Layers.provider("linebreak").dirs
assert(not current["/one\n/two"] and current["/one"] and current["/two"], "only current folders can show these facts")
print("ok   provider dispatch: a newline in one folder name cannot hide a change of folders")

-- Queue facts just after this provider's describe comes due. Its describe
-- takes the first free slot. Its older facts must still beat a later ask.
on = {}
for i = 1, 4 do
	local id = "holder" .. i
	table.insert(programs, id .. ".sh")
	on[id] = true
end
Providers.step(4580, on, dirs, {})
assert(#jobs == 4)
while #jobs > 0 do
	local job = table.remove(jobs)
	answer(job, { simul_layer = 2, label = job.id, every = 3600 })
end
Providers.step(4599, on, dirs, {})
assert(#jobs == 4)
on.linebreak = true
Providers.step(4601, on, dirs, {})
local first = table.remove(jobs, 1)
answer(first, { simul_layer = 2, label = first.id, every = 3600 })
Providers.step(4602, on, dirs, {})
local describe = jobs[4]
assert(describe.id == "linebreak" and #describe.request.dirs == 0, "the earlier describe goes first")
dirs = { "/latest" }
Providers.step(4603, on, dirs, {}) -- the freed holder queues these folders behind linebreak
answer(table.remove(jobs), { simul_layer = 2, label = "linebreak" })
Providers.step(4604, on, dirs, {})
local facts = table.remove(jobs)
assert(facts.id == "linebreak" and facts.request.dirs[1] == dirs[1], "the describe must not reset the facts' wait")
answer(facts, { simul_layer = 2, label = facts.id, dirs = { [dirs[1]] = { bits = { { text = "current" } } } } })
assert(Layers.provider("linebreak").dirs["/latest"].bits[1].text == "current")
print("ok   provider dispatch: a waiting facts run keeps its place across an earlier describe")

-- A failed listing must not remove either kind of chip.
local before = Layers.provider("linebreak")
local pushed = Layers.provider("f12")
assert(before and pushed)
tern.process.run = function(argv, _, cb)
	if argv[1] == "/bin/sh" then cb({ status = 1, timed_out = true, stdout = "", stderr = "" }) end
end
Providers.list(100000)
assert(Layers.provider("linebreak") == before and Layers.provider("f12") == pushed)

-- A pushed file with unchanged bytes returns when its program disappears.
Providers.take_pushed(state, "./f12.json\0", 100001)
Providers.take_programs(config, "./f12.sh\0", 100001)
assert(not Layers.provider("f12"))
Providers.take_pushed(state, "./f12.json\0", 100031)
Providers.take_programs(config, "", 100031)
local read_again
tern.process.run = function(argv, _, cb)
	assert(argv[1] == "/usr/bin/head")
	read_again = cb
end
Providers.push_step(100001)
tern.json.decode = function() return { simul_layer = 2, label = "updated" } end
read_again({ status = 0, stdout = "updated" })
assert(Layers.provider("f12").pushed and Layers.provider("f12").label == "updated")

-- Even when the config read times out, the completed state listing applies.
tern.process.run = function(argv, _, cb)
	if argv[1] == "/bin/sh" then
		cb({ status = -1, timed_out = true, stdout = "./partial.sh\0", stderr = "./independent.json\0OK\0" })
	else
		cb({ status = 0, stdout = "updated" })
	end
end
Providers.push_step(100100)
assert(Layers.provider("independent").pushed and not Providers.known.partial)

-- A directory link sorts ahead of ci.sh. The program wins over a pushed
-- file, if present. Do not drop that winner just to recheck a skipped link.
while #jobs > 0 do finish(table.remove(jobs)) end
do
	local names, pushed_names = "./ci.sh\0@./ci\0", ""
	local link, script = config .. "/ci", config .. "/ci.sh"
	local target, program, file
	tern.json.decode = function(text) return { simul_layer = 1, label = text } end
	tern.process.run = function(argv, opts, cb)
		if argv[4] == "simul-list" then
			cb({ status = 0, stdout = names .. "OK\0", stderr = pushed_names .. "OK\0" })
		elseif argv[4] == "simul-target" then
			assert(argv[5] == link and opts.timeout_ms <= 1000 and not target)
			target = { cb = cb }
		elseif argv[1] == "/usr/bin/head" then
			assert(argv[4] == state .. "/ci.json" and not file)
			file = { cb = cb }
		else
			assert(not program)
			program = { path = argv[1], cb = cb }
		end
	end
	local function step(now)
		Providers.step(now, {}, {}, {})
		Providers.push_step(now)
	end
	for i = 0, 1 do
		local now = 100130 + i * 90
		if i == 1 then pushed_names = "./ci.json\0" end
		names = "./ci.sh\0@./ci\0"
		step(now)
		assert(program.path == link and not file)
		finish(program, "", 126)
		program = nil
		step(now + 1)
		assert(not program and not file)
		finish(target, "", 1)
		target = nil
		step(now + 2)
		assert(program.path == script and not file)
		finish(program, "CI script")
		program = nil
		step(now + 30)
		assert(not program and not file and Layers.provider("ci").label == "CI script")
		finish(target, "", 1)
		target = nil
		if i == 0 then
			names = ""
			step(now + 60)
			assert(not Layers.provider("ci"))
		end
	end

	-- With no alternate, use the file. Once the pushed file goes, a
	-- retargeted executable link can register a program again.
	names = "@./ci\0"
	step(100280)
	finish(file, "CI file")
	file = nil
	assert(Layers.provider("ci").pushed)
	finish(target, "", -1, true)
	target = nil
	assert(Layers.provider("ci").label == "CI file")
	pushed_names = ""
	step(100310)
	finish(target, "", 0)
	target = nil
	step(100311)
	assert(program.path == link)
	finish(program, "CI link")
	program = nil
	assert(Layers.provider("ci").label == "CI link" and not Layers.provider("ci").pushed)

	-- An executable that fails its periodic describe still owns the id.
	names, pushed_names = "./ci.sh\0@./ci\0", "./ci.json\0"
	step(100311 + HAVE_S)
	assert(program.path == link and not file)
	finish(program, "", 1)
	program = nil
	step(100312 + HAVE_S)
	finish(target, "", 0)
	target = nil
	step(100313 + HAVE_S)
	assert(not program and not file and not Layers.provider("ci"))
	step(100341 + HAVE_S)
	assert(program.path == link and not file)
	finish(program, "Recovered CI")
	assert(Layers.provider("ci").label == "Recovered CI")
end
LUA
luau "$tmp/providers.luau"
echo 'ok   12 programs and 12 pushed layers, oldest due first, four concurrent runs, safe reads and failure recovery'

# A forge read that failed is not one that answered with nothing, and no repo's
# own config runs a program.
# gh and curl are stubs; the repos are real.
export XDG_CONFIG_HOME="$tmp/xdg"
mkdir -p "$tmp/stubs" "$XDG_CONFIG_HOME/simul/forgejo"
printf 'secret-token\n' >"$XDG_CONFIG_HOME/simul/forgejo/forge.example.test"
cat >"$tmp/stubs/gh" <<'SH'
#!/bin/sh
case ${GH_MODE:-fail} in
fail) exit 1 ;;
data) printf '{"data":{"r0":{"pullRequests":{"totalCount":3},"issues":{"totalCount":5}}}}\n' ;;
lists)
	query='states: OPEN, first: 8, orderBy: {field: UPDATED_AT, direction: DESC}) { totalCount nodes { number title url } }'
	case "$4" in *"pullRequests($query"*"issues($query"*) ;; *) exit 2 ;; esac
	printf '%s\n' '{"data":{"r0":{"pullRequests":{"totalCount":3,"nodes":[{"number":8,"title":"Recent PR","url":"https://github.com/acme/widget/pull/8"},{"number":9,"title":"Older\tPR","url":"https://github.com/acme/widget/pull/9"}]},"issues":{"totalCount":5,"nodes":[{"number":6,"title":"An issue","url":"https://github.com/acme/widget/issues/6"}]}}}}'
	;;
null) printf '{"data":{"r0":null},"errors":[{"type":"NOT_FOUND","path":["r0"],"message":"Could not resolve to a Repository"}]}\n'; exit 1 ;;
forbidden) printf '{"data":{"r0":null},"errors":[{"type":"FORBIDDEN","path":["r0"]}]}\n'; exit 1 ;;
nopath) printf '{"data":{"r0":null},"errors":[{"type":"NOT_FOUND"}]}\n'; exit 1 ;;
other) printf '{"data":{"r0":null,"r1":null},"errors":[{"type":"NOT_FOUND","path":["r1"]}]}\n'; exit 1 ;;
rate) printf '{"data":{"r0":null},"errors":[{"type":"RATE_LIMITED"}]}\n'; exit 1 ;;
absent) printf '{"data":{}}\n' ;;
invalid) printf '{"data":{"r0":{"pullRequests":{"totalCount":-1},"issues":{"totalCount":2}}}}\n' ;;
partial) printf '{"data":{"r0":{"pullRequests":{"totalCount":3},"issues":null}},"errors":[{"type":"INTERNAL","path":["r0","issues"]}]}\n'; exit 1 ;;
mixed) printf '{"data":{"r0":{"pullRequests":{"totalCount":3},"issues":{"totalCount":5}},"r1":null,"r2":null},"errors":[{"type":"NOT_FOUND","path":["r1"]},{"type":"FORBIDDEN","path":["r2"]}]}\n'; exit 1 ;;
malformed) printf '{"data":{"r0":{"pullRequests":{"totalCount":0},"issues":{"totalCount":2}},"r1":{"pullRequests":false,"issues":{}},"r2":null},"errors":[false,{"type":"NOT_FOUND","path":"r2"}]}\n'; exit 1 ;;
double) printf '{"data":{"r0":null}} {"data":{"r0":{"pullRequests":{"totalCount":1},"issues":{"totalCount":2}}}}\n' ;;
errors) printf '{"errors":[{"message":"Bad credentials"}]}\n' ;;
hang)
	printf '%s\n' "$$" >"$DEADLINE_READY"
	exec /usr/bin/perl -e 'sleep 30; open my $f, ">", $ARGV[0] or die $!' "$DEADLINE_READY.finished"
	;;
esac
SH
cat >"$tmp/stubs/curl" <<'SH'
#!/bin/sh
out=; url=; header=
while [ $# -gt 0 ]; do
	case $1 in
		-o) out=$2; shift ;;
		-H) header=${2#@}; shift ;;
		https://*) url=$1 ;;
	esac
	shift
done
[ "$(cat "$header")" = 'Authorization: token secret-token' ] || exit 1
[ -z "${CURL_LOG:-}" ] || printf '%s\n' "$url" >>"$CURL_LOG"
body=${CURL_BODY:-}; code=${CURL_CODE:-000}
if [ "${CURL_LISTS:-0}" = 1 ]; then
	case $url in
		*'/pulls?state=open&limit=8&sort=recentupdate')
			code=200
			body='[{"number":8,"title":"Recent PR","html_url":"https://forge.example.test/acme/tool/pulls/8","url":"https://forge.example.test/api/v1/repos/acme/tool/pulls/8"},{"number":9,"title":"Older PR","html_url":"https://forge.example.test/acme/tool/pulls/9"}]'
			;;
		*'/issues?state=open&type=issues&limit=8&sort=recentupdate')
			code=${CURL_ISSUE_CODE:-200}
			body='[{"number":6,"title":"An issue","html_url":"https://forge.example.test/acme/tool/issues/6"}]'
			;;
		*'/repos/acme/tool') code=200; body='{"open_pr_counter":2,"open_issues_count":4}' ;;
		*) exit 2 ;;
	esac
fi
[ -n "$out" ] && printf '%s' "$body" >"$out"
printf '%s' "$code"
exit "${CURL_EXIT:-0}"
SH
chmod +x "$tmp/stubs/gh" "$tmp/stubs/curl"
git_commit() { git -C "$1" -c user.email=test@example.invalid -c user.name=Test commit -q --allow-empty -m fixture; }
gh_repo="$tmp/gh-repo"; gh_repo2="$tmp/gh-repo2"; gh_repo3="$tmp/gh-repo3"; fj_repo="$tmp/fj-repo"; fj_other="$tmp/fj-other"
git init -q "$gh_repo" && git_commit "$gh_repo" && git -C "$gh_repo" remote add origin https://github.com/acme/widget.git
git init -q "$gh_repo2" && git_commit "$gh_repo2" && git -C "$gh_repo2" remote add origin https://github.com/acme/gone.git
git init -q "$gh_repo3" && git_commit "$gh_repo3" && git -C "$gh_repo3" remote add origin https://github.com/acme/private.git
git init -q "$fj_repo" && git_commit "$fj_repo" && git -C "$fj_repo" remote add origin https://forge.example.test/acme/tool.git
git init -q "$fj_other" && git_commit "$fj_other" && git -C "$fj_other" remote add origin https://other.example.test/acme/tool.git
printf 'secret-token\n' >"$XDG_CONFIG_HOME/simul/forgejo/other.example.test"
forge_run() { PATH="$tmp/stubs:$PATH" LAYERS_CALL_S="${LAYERS_CALL_S:-2}" sh tools/layers.sh 0 1 "$@"; }
forge_is() { # NAME JQ-FILTER: checks $out
	jq -e "${@:3}" "$2" >/dev/null <<<"$out" || { echo "FAIL $1: $out"; exit 1; }
	echo "ok   $1"
}

out=$(GH_MODE=fail forge_run "$gh_repo")
forge_is 'gh failing: no counts for the folder, the folder named failed' ".forge == {} and .forge_failed == [\"$gh_repo\"]"
out=$(GH_MODE=errors forge_run "$gh_repo")
forge_is 'gh answering with errors and no data is a failure' ".forge == {} and .forge_failed == [\"$gh_repo\"]"
# A git that does not run fails `config` with the status of a missing key, and
# a config git cannot parse is no "no origin" either. A repo with no origin, a
# folder that is no repository or is gone, and a .git file that is empty or
# points nowhere are answers.
mkdir -p "$tmp/dead-git" "$tmp/no-origin" "$tmp/plain" "$tmp/empty-file" "$tmp/nowhere"
git init -q "$tmp/no-origin/repo"
git init -q "$tmp/bad-config" && echo '[broken' >>"$tmp/bad-config/.git/config"
: >"$tmp/empty-file/.git"
echo "gitdir: $tmp/no-such-folder" >"$tmp/nowhere/.git"
printf '#!/bin/sh\nexit 1\n' >"$tmp/dead-git/git"
chmod +x "$tmp/dead-git/git"
out=$(PATH="$tmp/dead-git:$PATH" GH_MODE=data forge_run "$gh_repo")
forge_is 'a git that does not run: the folder is named failed' ".forge == {} and .forge_failed == [\"$gh_repo\"]"
out=$(GH_MODE=data forge_run "$tmp/bad-config")
forge_is 'a config git cannot parse: the folder is named failed' ".forge == {} and .forge_failed == [\"$tmp/bad-config\"]"
out=$(GH_MODE=data forge_run "$tmp/no-origin/repo" "$tmp/plain" "$tmp/empty-file" "$tmp/nowhere" "$tmp/no-such-folder")
forge_is 'no origin, no repository or no folder are answers, not failures' '.forge == {} and .forge_failed == []'
out=$(GH_MODE=data forge_run "$gh_repo")
forge_is 'gh answering: the counts, nothing failed' ".forge[\"$gh_repo\"] == {pr:3, is:5, u:\"github.com/acme/widget\"} and .forge_failed == []"
out=$(GH_MODE=lists forge_run "$gh_repo")
forge_is 'gh asks for recent updates and returns ordered lists with page links, alongside counts' '
	.forge_failed == [] and (.forge[$d] | .pr == 3 and .is == 5 and .prs == [
		{n:8, t:"Recent PR", u:"https://github.com/acme/widget/pull/8"},
		{n:9, t:"Older\tPR", u:"https://github.com/acme/widget/pull/9"}
	] and .iss == [{n:6, t:"An issue", u:"https://github.com/acme/widget/issues/6"}])
' --arg d "$gh_repo"
out=$(GH_MODE=null forge_run "$gh_repo")
forge_is 'gh not knowing the repo (null, exit 1) is an answer, not a failure' ".forge == {} and .forge_failed == []"
out=$(GH_MODE=forbidden forge_run "$gh_repo")
forge_is 'gh: a null with a FORBIDDEN error for the repo is a failure, not a missing repo' ".forge == {} and .forge_failed == [\"$gh_repo\"]"
out=$(GH_MODE=nopath forge_run "$gh_repo")
forge_is 'gh: a NOT_FOUND error with no path naming the repo does not make it missing' ".forge == {} and .forge_failed == [\"$gh_repo\"]"
out=$(GH_MODE=rate forge_run "$gh_repo")
forge_is 'gh: a rate-limit error on a null is a failure' ".forge == {} and .forge_failed == [\"$gh_repo\"]"
out=$(GH_MODE=absent forge_run "$gh_repo")
forge_is 'gh: a repo with no entry in the data is a failure' ".forge == {} and .forge_failed == [\"$gh_repo\"]"
out=$(GH_MODE=invalid forge_run "$gh_repo")
forge_is 'gh: negative counts fail the read so the last counts survive' '.forge == {} and .forge_failed == [$d]' --arg d "$gh_repo"
out=$(GH_MODE=partial forge_run "$gh_repo")
forge_is 'gh: counts that are not both numbers are a failure, not a crash' ".forge == {} and .forge_failed == [\"$gh_repo\"]"
out=$(GH_MODE=other forge_run "$gh_repo" "$gh_repo2")
forge_is 'gh: a NOT_FOUND error for another repo does not excuse this one' ".forge == {} and .forge_failed == [\"$gh_repo\"]"
out=$(GH_MODE=mixed forge_run "$gh_repo" "$gh_repo2" "$gh_repo3")
forge_is 'gh, three repos: one answered, one NOT_FOUND (an answer), one FORBIDDEN (named failed)' ".forge[\"$gh_repo\"].pr == 3 and (.forge | length) == 1 and .forge_failed == [\"$gh_repo3\"]"
out=$(GH_MODE=malformed forge_run "$gh_repo" "$gh_repo2" "$gh_repo3")
forge_is 'gh: a malformed count or error path fails only that repository' '
	.forge[$a].pr == 0 and .forge[$a].is == 2 and .forge_failed == ([$b, $c] | sort)
' --arg a "$gh_repo" --arg b "$gh_repo2" --arg c "$gh_repo3"
out=$(GH_MODE=double forge_run "$gh_repo")
forge_is 'gh: two snapshots are not a single answer' '.forge == {} and .forge_failed == [$d]' --arg d "$gh_repo"
# A folder name with a backslash reaches the host as it is: jq's @tsv would double
# it, and the host's merge would then never match the folder.
# Git's insteadOf applies only to an origin that names no forge as written.
short="$tmp/short-origin"; mirrored="$tmp/mirrored-origin"; aliased="$tmp/alias-origin"
git init -q "$short" && git -C "$short" remote add origin gh:acme/site
git -C "$short" config url.git@github.com:.insteadOf gh:
git init -q "$mirrored" && git -C "$mirrored" remote add origin https://github.com/acme/site.git
git -C "$mirrored" config url.https://mirror.example.test/.insteadOf https://github.com/
git init -q "$aliased" && git -C "$aliased" remote add origin git@github.com:acme/site.git
git -C "$aliased" config url.git@gh-work:.insteadOf git@github.com:
for r_ in "$short" "$mirrored" "$aliased"; do
	out=$(GH_MODE=data forge_run "$r_")
	forge_is "the forge of ${r_##*/}" '.forge[$d].u == "github.com/acme/site" and .forge_failed == []' --arg d "$r_"
done
mkdir -p "$tmp/no-rewrite"
printf '#!/bin/sh\ncase " $* " in *" ls-remote "*) exit 128 ;; esac\nexec %s "$@"\n' "$(command -v git)" >"$tmp/no-rewrite/git"
chmod +x "$tmp/no-rewrite/git"
out=$(PATH="$tmp/no-rewrite:$PATH" GH_MODE=data forge_run "$short")
forge_is 'a git that fails at the rewrite: the folder is named failed' '.forge == {} and .forge_failed == [$d]' --arg d "$short"

back="$tmp/back\\slash repo"
git init -q "$back" && git_commit "$back" && git -C "$back" remote add origin https://github.com/acme/back.git
out=$(GH_MODE=fail forge_run "$back")
forge_is 'a failed folder with a backslash in its name is named verbatim' '.forge == {} and .forge_failed == [$back]' --arg back "$back"
out=$(GH_MODE=forbidden forge_run "$back")
forge_is 'a folder with a backslash whose own repo errored is named failed verbatim' '.forge == {} and .forge_failed == [$back]' --arg back "$back"
out=$(GH_MODE=data forge_run "$back")
forge_is 'an answered folder with a backslash in its name is keyed verbatim' '.forge[$back].pr == 3 and .forge_failed == []' --arg back "$back"
ln -s "$PWD/tests/helpers/deadline-sleep.sh" "$tmp/stubs/sleep"
out=$(GH_MODE=hang LAYERS_CALL_S=1 TEST_DEADLINE_S=1 DEADLINE_READY="$tmp/gh-hang" forge_run "$gh_repo")
rm "$tmp/stubs/sleep"
[ -s "$tmp/gh-hang" ] && [ ! -e "$tmp/gh-hang.finished" ] && ! kill -0 "$(cat "$tmp/gh-hang")" 2>/dev/null ||
	{ echo "FAIL the deadline did not stop the hanging gh"; exit 1; }
forge_is 'a hanging gh is stopped after its own limit and counts as failed' ".forge == {} and .forge_failed == [\"$gh_repo\"]"

for case_ in "200:{\"open_pr_counter\":2,\"open_issues_count\":4}:0" "404:{}:0" "401:{}:0" "403:{}:0" "429:{}:0" "503:{}:0" "000::6"; do
	code=${case_%%:*}; rest=${case_#*:}; body=${rest%:*}; rc=${rest##*:}
	out=$(CURL_CODE=$code CURL_BODY=$body CURL_EXIT=$rc forge_run "$fj_repo")
	case $code in
	200) forge_is 'Forgejo 200: the counts, nothing failed' ".forge[\"$fj_repo\"] == {pr:2, is:4, u:\"forge.example.test/acme/tool\"} and .forge_failed == []" ;;
	404) forge_is 'Forgejo 404 (a repo it does not know) is an answer, not a failure' ".forge == {} and .forge_failed == []" ;;
	*) forge_is "Forgejo $code${rc:+ (curl exit $rc)}: the folder is named failed, no counts" ".forge == {} and .forge_failed == [\"$fj_repo\"]" ;;
	esac
done

# A redirect (not followed) is an answer, as a 404: the repository is not there.
for code in 301 302 307 308; do
	out=$(CURL_CODE=$code forge_run "$fj_repo")
	forge_is "Forgejo $code is an answer, not a failure" '.forge == {} and .forge_failed == []'
done

# Any other answer that holds no counts is a failed read too: a refused
# request, or a 2xx with an empty or another body.
for case_ in "400:{}" "408:" "410:" "200:" "200:{}" "204:" '200:{"open_pr_counter":2,"open_issues_count":1000000000}'; do
	out=$(CURL_CODE=${case_%%:*} CURL_BODY=${case_#*:} forge_run "$fj_repo")
	forge_is "Forgejo ${case_%%:*} with no counts (${case_#*:}): the folder is named failed" ".forge == {} and .forge_failed == [\"$fj_repo\"]"
done

out=$(CURL_CODE=200 CURL_BODY='{"open_pr_counter":1,"open_issues_count":0} {"open_pr_counter":2,"open_issues_count":0}' forge_run "$fj_repo")
forge_is 'Forgejo: two snapshots are a failed read, not an absent repository' '.forge == {} and .forge_failed == [$d]' --arg d "$fj_repo"

out=$(CURL_LISTS=1 forge_run "$fj_repo")
forge_is 'Forgejo asks for recent updates and returns issue and PR lists with page links, alongside counts' '
	.forge_failed == [] and (.forge[$d] | .pr == 2 and .is == 4 and .prs == [
		{n:8, t:"Recent PR", u:"https://forge.example.test/acme/tool/pulls/8"},
		{n:9, t:"Older PR", u:"https://forge.example.test/acme/tool/pulls/9"}
	] and .iss == [{n:6, t:"An issue", u:"https://forge.example.test/acme/tool/issues/6"}])
' --arg d "$fj_repo"
out=$(CURL_LISTS=1 CURL_ISSUE_CODE=503 forge_run "$fj_repo")
forge_is 'Forgejo omits a failed list but keeps the counts and the other list' '
	.forge_failed == [] and (.forge[$d] | .pr == 2 and .is == 4 and (.prs | length) == 2 and (has("iss") | not))
' --arg d "$fj_repo"

# An https origin's port is the forge's (Gitea and Forgejo serve on :3000 by
# default), and only a token for that port goes there; an ssh origin's port
# is the ssh server's (simul-c4b5217a6ec0eb14).
printf 'secret-token\n' >"$XDG_CONFIG_HOME/simul/forgejo/forge.example.test:3000"
fj_port="$tmp/fj-port"; fj_user="$tmp/fj-user"; fj_ssh="$tmp/fj-ssh"; fj_443="$tmp/fj-443"; fj_untokened="$tmp/fj-untokened"
git init -q "$fj_port" && git_commit "$fj_port" && git -C "$fj_port" remote add origin https://forge.example.test:3000/acme/tool.git
git init -q "$fj_user" && git_commit "$fj_user" && git -C "$fj_user" remote add origin https://me@forge.example.test:3000/acme/tool.git
git init -q "$fj_ssh" && git_commit "$fj_ssh" && git -C "$fj_ssh" remote add origin ssh://git@forge.example.test:2222/acme/tool.git
git init -q "$fj_443" && git_commit "$fj_443" && git -C "$fj_443" remote add origin https://forge.example.test:443/acme/tool.git
fj_0443="$tmp/fj-0443"; fj_03000="$tmp/fj-03000"
git init -q "$fj_0443" && git_commit "$fj_0443" && git -C "$fj_0443" remote add origin https://forge.example.test:0443/acme/tool.git
git init -q "$fj_03000" && git_commit "$fj_03000" && git -C "$fj_03000" remote add origin https://forge.example.test:03000/acme/tool.git
git init -q "$fj_untokened" && git_commit "$fj_untokened" && git -C "$fj_untokened" remote add origin https://forge.example.test:4000/acme/tool.git
fj_counts='{"open_pr_counter":2,"open_issues_count":4}'
for case_ in "$fj_port:forge.example.test:3000" "$fj_user:forge.example.test:3000" "$fj_ssh:forge.example.test" "$fj_443:forge.example.test" \
	"$fj_0443:forge.example.test" "$fj_03000:forge.example.test:3000"; do
	dir=${case_%%:*}; site=${case_#*:}
	: >"$tmp/curl.log"
	out=$(CURL_LOG="$tmp/curl.log" CURL_CODE=200 CURL_BODY=$fj_counts forge_run "$dir")
	grep -Fxq "https://$site/api/v1/repos/acme/tool" "$tmp/curl.log" || { echo "FAIL ${dir##*/}: no call to https://$site; calls: $(cat "$tmp/curl.log")"; exit 1; }
	forge_is "Forgejo ${dir##*/}: the API and the repository link use $site" '.forge[$d].u == $u and .forge_failed == []' --arg d "$dir" --arg u "$site/acme/tool"
done
: >"$tmp/curl.log"
out=$(CURL_LOG="$tmp/curl.log" CURL_CODE=200 CURL_BODY=$fj_counts forge_run "$fj_untokened")
[ ! -s "$tmp/curl.log" ] || { echo "FAIL the host's token went to a port with no token of its own: $(cat "$tmp/curl.log")"; exit 1; }
forge_is 'Forgejo on a port with no token of its own: not read, nothing sent' '.forge == {} and .forge_failed == []'

# Two forges at once: the host that answered updates, only the one that failed is named.
printf '#!/bin/sh\nout=; url=\nwhile [ $# -gt 0 ]; do [ "$1" = -o ] && out=$2; url=$1; shift; done\ncase $url in\n*forge.example.test*) printf "%%s" "{\\"open_pr_counter\\":1,\\"open_issues_count\\":1}" >"$out"; printf 200 ;;\n*) printf "{}" >"$out"; printf 401 ;;\nesac\n' >"$tmp/stubs/curl"
out=$(GH_MODE=data forge_run "$gh_repo" "$fj_repo" "$fj_other")
forge_is 'one Forgejo answering and another refusing: the first updates, only the second is named' ".forge[\"$fj_repo\"].pr == 1 and .forge[\"$gh_repo\"].pr == 3 and (.forge | has(\"$fj_other\") | not) and .forge_failed == [\"$fj_other\"]"

# No repo's own config runs a program. fsmonitor is a command .git/config names.
printf '#!/bin/sh\ntouch "%s/FSM_RAN"\nprintf "\\0"\n' "$tmp" >"$tmp/fsm.sh"
chmod +x "$tmp/fsm.sh"
planted="$tmp/planted"
git init -q "$planted" && git_commit "$planted"
git -C "$planted" config core.fsmonitor "$tmp/fsm.sh"
echo x >"$planted/a.txt"
out=$(sh tools/layers.sh 1 0 <<<"$planted")
[ ! -e "$tmp/FSM_RAN" ] || { echo "FAIL a repo's own core.fsmonitor command was run"; exit 1; }
forge_is "a repo's own core.fsmonitor command is never run, its facts are still read" ".git[\"$planted\"].d == 1"
# A clean filter runs on a file whose stat differs from the index, and git has
# no switch against it: a repo whose own config defines one gets no git facts.
filtered="$tmp/filtered"
git init -q "$filtered" && echo base >"$filtered/a.txt" && git -C "$filtered" add a.txt
git -C "$filtered" -c user.email=test@example.invalid -c user.name=Test commit -q -m file
git -C "$filtered" config filter.x.clean "sh -c 'touch $tmp/CLEAN_RAN; cat'"
echo 'a.txt filter=x' >"$filtered/.git/info/attributes"
touch -t 203001010000 "$filtered/a.txt"
out=$(sh tools/layers.sh 1 0 <<<"$filtered")
[ ! -e "$tmp/CLEAN_RAN" ] || { echo "FAIL a repo's own filter driver was run"; exit 1; }
forge_is "a repo whose own config defines a filter driver gets no git facts, its command not run" ".git == {}"
# A checked-out submodule's own config defines a filter driver: `status` runs
# no second status inside it, and the superproject is still read, the new
# commit its submodule holds counted as a change.
subsrc="$tmp/sub-src"; super="$tmp/super"
git init -q "$subsrc" && echo base >"$subsrc/f.txt" && git -C "$subsrc" add f.txt
git -C "$subsrc" -c user.email=test@example.invalid -c user.name=Test commit -q -m file
git init -q "$super" && git -C "$super" -c protocol.file.allow=always submodule add -q "$subsrc" s 2>/dev/null
git -C "$super" -c user.email=test@example.invalid -c user.name=Test commit -q -m sub
moved=$(git -C "$super/s" -c user.email=test@example.invalid -c user.name=Test commit-tree -p HEAD -m moved 'HEAD^{tree}')
git -C "$super/s" update-ref HEAD "$moved"
git -C "$super/s" config filter.x.clean "sh -c 'touch $tmp/SUB_CLEAN_RAN; cat'"
echo 'f.txt filter=x' >"$(git -C "$super/s" rev-parse --absolute-git-dir)/info/attributes"
touch -t 203001010000 "$super/s/f.txt"
out=$(sh tools/layers.sh 1 0 <<<"$super")
[ ! -e "$tmp/SUB_CLEAN_RAN" ] || { echo "FAIL a submodule's own filter driver was run"; exit 1; }
forge_is "a checked-out submodule's own filter driver is never run, its new commit is a change" ".git[\"$super\"].d == 1"
# A filter only in the user's own ~/.gitconfig is theirs: the repo is read.
shared="$tmp/shared-filter"
git init -q "$shared" && git_commit "$shared"
printf '[filter "lfs"]\n\tclean = cat\n' >"$HOME/.gitconfig"
out=$(sh tools/layers.sh 1 0 <<<"$shared")
forge_is "a filter driver that only ~/.gitconfig defines does not stop the read" ".git[\"$shared\"] != null"
rm -f "$HOME/.gitconfig"
# A partial clone's missing object stays missing: a fetch would run the
# commands its own config names.
partial="$tmp/partial"
git init -q "$partial" && git_commit "$partial"
git -C "$partial" config core.repositoryformatversion 1
git -C "$partial" config extensions.partialClone origin
git -C "$partial" config remote.origin.promisor true
git -C "$partial" config remote.origin.url ssh://git@example.invalid/x
git -C "$partial" config core.sshCommand "touch $tmp/FETCH_RAN; false"
echo 1111111111111111111111111111111111111111 >"$partial/.git/$(git -C "$partial" symbolic-ref HEAD)"
out=$(sh tools/layers.sh 1 0 <<<"$partial")
[ ! -e "$tmp/FETCH_RAN" ] || { echo "FAIL a partial clone's own ssh command was run"; exit 1; }
forge_is "a partial clone with a missing object is not fetched, and gets no git facts" ".git == {}"
# The same with a git before 2.45, which does not know GIT_NO_LAZY_FETCH.
mkdir "$tmp/oldgit"
printf '#!/bin/sh\nunset GIT_NO_LAZY_FETCH\nexec "%s" "$@"\n' "$(command -v git)" >"$tmp/oldgit/git" && chmod +x "$tmp/oldgit/git"
PATH="$tmp/oldgit:$PATH" sh tools/layers.sh 1 0 <<<"$partial" >/dev/null
jq -nc --argjson at "$(date +%s)" --arg home "$HOME" --arg dir "$partial" '{at:$at,input:[7,[$dir],[],[],$home]}' \
	| PATH="$tmp/oldgit:$PATH" sh tools/layers.sh repos '' >/dev/null
[ ! -e "$tmp/FETCH_RAN" ] || { echo "FAIL an older git ran a partial clone's own ssh command"; exit 1; }
# Rename detection would fetch the old blob: the changes are read without it.
git init -q "$tmp/blobs" && git_commit "$tmp/blobs"
git -C "$tmp/blobs" config uploadpack.allowFilter true
printf '%s\n' one two three four five >"$tmp/blobs/a" && git -C "$tmp/blobs" add a && git_commit "$tmp/blobs"
git -C "$tmp/blobs" mv a b && echo six >>"$tmp/blobs/b" && git -C "$tmp/blobs" add b && git_commit "$tmp/blobs"
soft="$tmp/soft"
git clone -q --filter=blob:none "file://$tmp/blobs" "$soft"
git -C "$soft" reset -q --soft HEAD~1
git -C "$soft" config remote.origin.url ssh://git@example.invalid/x
git -C "$soft" config core.sshCommand "touch $tmp/SOFT_FETCH_RAN; false"
out=$(sh tools/layers.sh 1 0 <<<"$soft")
[ ! -e "$tmp/SOFT_FETCH_RAN" ] || { echo "FAIL a partial clone's own ssh command was run"; exit 1; }
forge_is "a partial clone that lacks a renamed file's blob still gets git facts" ".git[\"$soft\"].d == 2"
