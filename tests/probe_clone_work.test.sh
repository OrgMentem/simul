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
# A partial clone whose HEAD commit is missing: `status` would fetch it, with
# the command the clone's own config names.
task partial && git -C "$WT/partial/m" config core.repositoryformatversion 1 \
	&& git -C "$WT/partial/m" config extensions.partialClone origin \
	&& git -C "$WT/partial/m" config remote.origin.promisor true \
	&& git -C "$WT/partial/m" config remote.origin.url ssh://git@example.invalid/x \
	&& git -C "$WT/partial/m" config core.sshCommand "touch $T/FETCH_RAN; false" \
	&& echo 1111111111111111111111111111111111111111 >"$WT/partial/m/.git/refs/heads/main" || exit 1
# A linked worktree of a repository whose own config defines a filter driver:
# `worktree remove` runs `status` there, and so the filter.
git init -q -b main "$T/filtered" && echo base >"$T/filtered/f" && git -C "$T/filtered" add f \
	&& git -C "$T/filtered" commit -q -m f && git -C "$T/filtered" worktree add -q -b side "$T/filtered-side" \
	&& git -C "$T/filtered" config filter.x.clean "sh -c 'touch $T/CLEAN_RAN; cat'" \
	&& echo 'f filter=x' >"$T/filtered/.git/info/attributes" && touch -t 203001010000 "$T/filtered-side/f" || exit 1
mkdir -p "$WT/nogit" && printf '{}\n' >"$WT/nogit/.omp-isolation-owner.json" && echo notes >"$WT/nogit/work.txt"
# A submodule checked out in the clone, whose own config defines a filter
# driver for a file whose stat differs from its index.
git init -q -b main "$T/subsrc" && echo s >"$T/subsrc/f.txt" && git -C "$T/subsrc" add f.txt && git -C "$T/subsrc" commit -q -m s || exit 1
task subbed && git -C "$WT/subbed/m" -c protocol.file.allow=always submodule add -q "$T/subsrc" s 2>/dev/null \
	&& git -C "$WT/subbed/m" commit -q -m sub \
	&& git -C "$WT/subbed/m/s" config filter.x.clean "sh -c 'touch $T/SUB_CLEAN_RAN; cat'" \
	&& echo 'f.txt filter=x' >"$(git -C "$WT/subbed/m/s" rev-parse --absolute-git-dir)/info/attributes" \
	&& touch -t 203001010000 "$WT/subbed/m/s/f.txt" || exit 1
# A submodule with a commit of its own, its checkout removed by
# `git submodule deinit`: its repository stays in .git/modules.
task deinit && git -C "$WT/deinit/m" -c protocol.file.allow=always submodule add -q "$T/subsrc" s 2>/dev/null \
	&& git -C "$WT/deinit/m" commit -q -m sub && commit "$WT/deinit/m/s" "submodule work" \
	&& git -C "$WT/deinit/m" submodule deinit -q -f s && [ ! -e "$WT/deinit/m/s/.git" ] || exit 1
# A repository checked out inside the clone and added as a submodule
# (`git add` of an embedded repository): no .git/modules, a .git of its own.
task embedded && git init -q -b main "$WT/embedded/m/e" && commit "$WT/embedded/m/e" "embedded work" \
	&& git -C "$WT/embedded/m" add e 2>/dev/null && git -C "$WT/embedded/m" commit -q -m embedded \
	&& [ ! -e "$WT/embedded/m/.git/modules" ] || exit 1
# A clone whose core.worktree names another folder.
task elsewhere && mkdir "$T/elsewhere" && git -C "$WT/elsewhere/m" config core.worktree "$T/elsewhere" || exit 1
# A clone that keeps submodule repositories where its config says (Git 2.54).
task pathconfig && git -C "$WT/pathconfig/m" config core.repositoryformatversion 1 \
	&& git -C "$WT/pathconfig/m" config extensions.submodulePathConfig true || exit 1
# A pushed branch with a submodule that the clone leaves empty (not checked out).
tree=$({ git -C "$T/seed" ls-tree HEAD && printf '160000 commit %s\ts\n' "$(git -C "$T/seed" rev-parse HEAD)"; } | git -C "$T/seed" mktree) \
	&& c=$(git -C "$T/seed" commit-tree -p HEAD -m gitlink "$tree") && git -C "$T/seed" push -q origin "$c:refs/heads/withsub" || exit 1
task unpopulated --branch withsub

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
check "a clean clone is deleted" "$([ "$out" = "@@ ok" ] && [ "$(gone clean)" = ok ] && echo ok || echo bad)" "$out"
out=$(remove ahead)
check "a commit on a branch keeps it" "$([ "$out" = "@@ refused it has a commit that exists nowhere else" ] && [ "$(kept ahead)" = ok ] && echo ok || echo bad)" "$out"
out=$(remove detached)
check "a commit on a detached HEAD keeps it" "$([ "$out" = "@@ refused its detached HEAD has a commit that exists nowhere else" ] && [ "$(kept detached)" = ok ] && echo ok || echo bad)" "$out"
out=$(remove pushed)
check "a detached HEAD at a pushed commit is no work: deleted" "$([ "$out" = "@@ ok" ] && [ "$(gone pushed)" = ok ] && echo ok || echo bad)" "$out"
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
out=$(remove unpopulated)
check "a submodule that is not checked out holds no work: deleted" "$([ "$out" = "@@ ok" ] && [ "$(gone unpopulated)" = ok ] && echo ok || echo bad)" "$out"
out=$(remove subbed; remove subbed --force; remove deinit --force; remove embedded --force)
check "a submodule, checked out, its checkout removed, or embedded, keeps it, --force or not, and its own filter driver never runs" "$([ "$out" = "@@ refused it has a submodule, whose config and work this check does not read
@@ refused it has a submodule, whose config and work this check does not read
@@ refused it has a submodule, whose config and work this check does not read
@@ refused it has a submodule, whose config and work this check does not read" ] && [ "$(kept subbed)" = ok ] && [ "$(kept deinit)" = ok ] && [ "$(kept embedded)" = ok ] && [ ! -e "$T/SUB_CLEAN_RAN" ] && echo ok || echo bad)" "$out"
out=$(remove elsewhere --force)
check "a clone whose work tree is another folder keeps it, --force or not" "$([ "$out" = "@@ refused its work tree is not the folder itself" ] && [ "$(kept elsewhere)" = ok ] && echo ok || echo bad)" "$out"
out=$(remove pathconfig --force)
# Git before 2.54 cannot read such a clone at all: refused either way.
check "a clone that keeps submodule repositories where its config says keeps it" "$({ [ "$out" = "@@ refused it has a submodule, whose config and work this check does not read" ] || [[ $out == "@@ refused git cannot read it"* ]]; } && [ "$(kept pathconfig)" = ok ] && echo ok || echo bad)" "$out"

out=$(remove partial)
check "a partial clone with a missing commit keeps it and fetches nothing" "$([[ $out == "@@ refused git cannot read it"* ]] && [ "$(kept partial)" = ok ] && [ ! -e "$T/FETCH_RAN" ] && echo ok || echo bad)" "$out"
out=$(/bin/bash "$PROBE" remove worktree "$T/bin/omp" "$T/filtered" "$T/filtered-side" 2>&1)
check "a worktree of a repo with its own filter driver stays, the driver not run" "$([ "$out" = "@@ refused its own git config defines a filter driver, which git status would run: if you trust it, run \`git worktree remove\` yourself" ] && [ -d "$T/filtered-side" ] && [ ! -e "$T/CLEAN_RAN" ] && echo ok || echo bad)" "$out"

# The operator's override.
out=$(remove dirty --force)
check "--force never removes uncommitted changes" "$([ "$out" = "@@ refused it has uncommitted changes" ] && [ "$(kept dirty)" = ok ] && echo ok || echo bad)" "$out"
out=$(remove detached --force)
check "--force removes a detached HEAD's commit, and says so" "$([ "$out" = "@@ ok Forced removal: its detached HEAD has a commit that exists nowhere else" ] && [ "$(gone detached)" = ok ] && echo ok || echo bad)" "$out"
out=$(remove stash2 --force)
check "--force removes it, and says so" "$([ "$out" = "@@ ok Forced removal: it has a stash" ] && [ "$(gone stash2)" = ok ] && echo ok || echo bad)" "$out"
out=$(remove stashed --force)
check "--force removes a stash" "$([ "$out" = "@@ ok Forced removal: it has a stash" ] && [ "$(gone stashed)" = ok ] && echo ok || echo bad)" "$out"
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
