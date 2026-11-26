#!/bin/bash
# tools/probe.sh remove clone: work that exists nowhere else. An omp task folder is deleted only when it holds
# no work that exists nowhere else. Fixture clones of a local "origin" under a
# fake ~/.omp/wt, with omp's owner file and a stub omp that lists them: a clean
# clone goes; a commit on a branch, on a detached HEAD, under a tag only, in a
# stash, or in a clone with no remote keeps it; a detached HEAD at a pushed
# commit goes. --force (an operator's) removes one with such a commit or stash
# but never one with uncommitted changes. The script runs under /bin/bash, as
# the host runs it (bash 3.2 on macOS). Exits non-zero when a check fails.
set -u
cd "$(dirname "$0")/.." || exit 1
T=$(mktemp -d "${TMPDIR:-/tmp}/probe-remove-test.XXXXXX") || exit 1
trap 'rm -rf "$T"' EXIT
PROBE="$PWD/tools/probe.sh"

export GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.invalid GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.invalid

failures=0
check() {
	if [ "$2" = ok ]; then
		echo "ok   $1"
	else
		echo "FAIL $1${3:+: $3}"
		failures=$((failures + 1))
	fi
}

# The origin: two commits on main, the first tagged v1.
git init -q --bare -b main "$T/origin.git" || exit 1
git clone -q "$T/origin.git" "$T/seed" 2>/dev/null || exit 1
for n in one two; do
	echo "$n" >"$T/seed/a.txt"
	git -C "$T/seed" add a.txt && git -C "$T/seed" commit -q -m "$n" || exit 1
done
git -C "$T/seed" tag v1 HEAD~1 || exit 1
git -C "$T/seed" push -q origin HEAD:main v1 || exit 1

# ~ holds a repository of its own that ignores everything (a dotfiles repo):
# git run in a folder with no repository would read that one.
WT=$T/home/.omp/wt
mkdir -p "$WT" "$T/bin"
git init -q "$T/home" && printf '*\n' >"$T/home/.gitignore" || exit 1
# task NAME [CLONE OPTION…]: a task folder whose clone is in m (clone-first
# isolation). `--branch v1` clones to a detached HEAD at the pushed v1.
task() {
	local name=$1
	shift
	mkdir -p "$WT/$name"
	printf '{}\n' >"$WT/$name/.omp-isolation-owner.json"
	git clone -q "$@" "$T/origin.git" "$WT/$name/m" 2>/dev/null || exit 1
}
# commit DIR TEXT: a new commit at DIR's HEAD (a branch or a detached HEAD).
commit() { echo "$2" >"$1/b.txt" && git -C "$1" add b.txt && git -C "$1" commit -q -m "$2"; }

task clean
task ahead && commit "$WT/ahead/m" "local work"
task detached --branch v1 && commit "$WT/detached/m" "detached work"
task pushed --branch v1
# A stash with the folder clean again: the stash commit of a change, stored
# as refs/stash with its reflog (what `git stash` leaves), the file put back.
task stashed && echo changed >"$WT/stashed/m/a.txt" && s=$(git -C "$WT/stashed/m" stash create) && [ -n "$s" ] \
	&& git -C "$WT/stashed/m" update-ref --create-reflog -m "WIP on main" refs/stash "$s" && echo two >"$WT/stashed/m/a.txt" || exit 1
# Two stash entries, the newest pushed to a remote branch: refs/stash is
# reachable from the remote, and the older entry lives in the stash reflog alone.
task stash2 && m=$WT/stash2/m \
	&& s1=$(git -C "$m" commit-tree -p HEAD -m "older stash" "HEAD^{tree}") && git -C "$m" update-ref --create-reflog -m "WIP older" refs/stash "$s1" \
	&& s2=$(git -C "$m" commit-tree -p HEAD -m "newest stash" "HEAD^{tree}") && git -C "$m" update-ref -m "WIP newest" refs/stash "$s2" \
	&& git -C "$m" push -q origin "$s2:refs/heads/stash-pushed" 2>/dev/null || exit 1
# A commit only a tag holds: no branch, no HEAD.
task tagged && c=$(git -C "$WT/tagged/m" commit-tree -p HEAD -m "tagged work" "HEAD^{tree}") && git -C "$WT/tagged/m" tag keep "$c" || exit 1
task lonely && git -C "$WT/lonely/m" remote remove origin
task dirty --branch v1 && commit "$WT/dirty/m" "detached work" && echo edit >"$WT/dirty/m/a.txt"
mkdir -p "$WT/nogit" && printf '{}\n' >"$WT/nogit/.omp-isolation-owner.json" && echo notes >"$WT/nogit/work.txt"

# omp lists every one of them as a leftover.
{
	printf '['
	sep=
	for t in "$WT"/*; do
		printf '%s{"path":"%s","kind":"task-isolation","orphanReason":"leftover"}' "$sep" "$t"
		sep=,
	done
	printf ']\n'
} >"$T/omp.json"
cat >"$T/bin/omp" <<EOF
#!/bin/sh
[ "\$1 \$2 \$3" = "worktree list --json" ] && exec cat "$T/omp.json"
exit 1
EOF
chmod +x "$T/bin/omp"

# remove NAME [--force]: the script's one line for that task folder.
remove() { /bin/bash "$PROBE" remove clone "$T/bin/omp" "$T/seed" "$WT/$1" ${2:+"$2"} 2>&1; }
gone() { [ ! -e "$WT/$1" ] && echo ok || echo bad; }
kept() { [ -d "$WT/$1" ] && echo ok || echo bad; }

out=$(remove clean)
check "a clean clone is deleted" "$([ "$out" = "@@ ok deleted the clone" ] && [ "$(gone clean)" = ok ] && echo ok || echo bad)" "$out"
out=$(remove ahead)
check "a commit on a branch keeps it" "$([ "$out" = "@@ refused it has a commit that exists nowhere else" ] && [ "$(kept ahead)" = ok ] && echo ok || echo bad)" "$out"
out=$(remove detached)
check "a commit on a detached HEAD keeps it" "$([ "$out" = "@@ refused its detached HEAD has a commit that exists nowhere else" ] && [ "$(kept detached)" = ok ] && echo ok || echo bad)" "$out"
out=$(remove pushed)
check "a detached HEAD at a pushed commit is no work: deleted" "$([ "$out" = "@@ ok deleted the clone" ] && [ "$(gone pushed)" = ok ] && echo ok || echo bad)" "$out"
out=$(remove stashed)
check "a stash (the folder clean) keeps it" "$([ "$out" = "@@ refused it has a stash" ] && [ "$(kept stashed)" = ok ] && echo ok || echo bad)" "$out"
out=$(remove stash2)
check "an older stash that only the stash reflog holds keeps it, though a remote holds the newest" "$([ "$out" = "@@ refused it has a stash" ] && [ "$(kept stash2)" = ok ] && echo ok || echo bad)" "$out"
out=$(remove tagged)
check "a commit only a tag holds keeps it" "$([ "$out" = "@@ refused it has a commit that exists nowhere else" ] && [ "$(kept tagged)" = ok ] && echo ok || echo bad)" "$out"
out=$(remove lonely)
check "a clone with no remote keeps its commits" "$([ "$out" = "@@ refused it has a commit that exists nowhere else" ] && [ "$(kept lonely)" = ok ] && echo ok || echo bad)" "$out"
out=$(remove nogit)
check "a folder with no repository of its own is not read through a parent's" "$([ "$out" = "@@ refused not a Git clone" ] && [ "$(kept nogit)" = ok ] && echo ok || echo bad)" "$out"

# The operator's override.
out=$(remove dirty --force)
check "--force never removes uncommitted changes" "$([ "$out" = "@@ refused it has uncommitted changes" ] && [ "$(kept dirty)" = ok ] && echo ok || echo bad)" "$out"
out=$(remove detached --force)
check "--force removes a detached HEAD's commit, and says so" "$([ "$out" = "@@ ok deleted the clone (forced: its detached HEAD has a commit that exists nowhere else)" ] && [ "$(gone detached)" = ok ] && echo ok || echo bad)" "$out"
out=$(remove stash2 --force)
check "--force removes it, and says so" "$([ "$out" = "@@ ok deleted the clone (forced: it has a stash)" ] && [ "$(gone stash2)" = ok ] && echo ok || echo bad)" "$out"
out=$(remove stashed --force)
check "--force removes a stash" "$([ "$out" = "@@ ok deleted the clone (forced: it has a stash)" ] && [ "$(gone stashed)" = ok ] && echo ok || echo bad)" "$out"
out=$(remove ahead --yes)
check "an unknown option is refused, nothing removed" "$([ "$out" = "@@ refused unknown option --yes" ] && [ "$(kept ahead)" = ok ] && echo ok || echo bad)" "$out"
# The whole argument list is read before anything is removed: with --force
# (which would delete `ahead`) an option after it, or before it, is refused.
for spec in "--force --help|--help" "--force --dry-run|--dry-run" "--force --force|--force" "--force --yes --force|--yes" "--help --force|--help" "--dry-run --force|--dry-run"; do
	args=${spec%|*} expect=${spec#*|}
	out=$(/bin/bash "$PROBE" remove clone "$T/bin/omp" "$T/seed" "$WT/ahead" $args 2>&1)
	check "'$args' is refused, nothing removed" "$([ "$out" = "@@ refused unknown option $expect" ] && [ "$(kept ahead)" = ok ] && echo ok || echo bad)" "$out"
done
out=$(/bin/bash "$PROBE" remove worktree "$T/bin/omp" "$T/seed" "$WT/ahead" --force 2>&1)
check "--force is for a clone only" "$([ "$out" = "@@ refused --force is for a clone only" ] && [ "$(kept ahead)" = ok ] && echo ok || echo bad)" "$out"

if [ "$failures" -gt 0 ]; then
	echo "$failures failed"
	exit 1
fi
echo "all passed"
