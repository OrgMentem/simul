#!/bin/bash
# tools/probe.sh remove clone: work that exists nowhere else. An omp task folder is deleted only when it holds
# no work that exists nowhere else. Fixture clones of a local "origin" under a
# fake ~/.omp/wt, with omp's owner file and a stub omp that lists them: a clean
# clone goes; a commit on a branch, on a detached HEAD, under a tag only, in a
# stash, or in a clone with no remote keeps it; a detached HEAD at a pushed
# commit goes. --force (an operator's) removes one with such a commit or stash
# but never one with uncommitted changes. Then linked checkouts: one prunable
# record goes alone, and only when nothing is lost with it. The script runs under /bin/bash, as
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

# status.showUntrackedFiles=no hides a new file from a plain `status`.
task hidden && git -C "$WT/hidden/m" config status.showUntrackedFiles no && echo new >"$WT/hidden/m/new.txt" || exit 1
printf '[{"path":"%s","kind":"task-isolation","orphanReason":"leftover"}]\n' "$WT/hidden" >"$T/omp.json"
out=$(remove hidden --force)
check "an untracked file that the config hides keeps a clone" "$([ "$out" = "@@ refused it has uncommitted changes" ] && [ "$(kept hidden)" = ok ] && echo ok || echo bad)" "$out"

# Git's linked checkouts, of the seed repository.
S=$T/seed
L=$(cd "$T" && pwd -P)/linked
mkdir "$L" || exit 1
linked() { git -C "$S" worktree add -q "$@" 2>/dev/null || exit 1; }
record() { /bin/bash "$PROBE" remove "$1" "$T/bin/omp" "$S" "$L/$2" 2>&1; }
listed() { git -C "$S" worktree list --porcelain | grep -qxF "worktree $L/$1" && echo ok || echo bad; }
unlisted() { [ "$(listed "$1")" = bad ] && echo ok || echo bad; }

linked --detach "$L/shown"
git -C "$S" config status.showUntrackedFiles no && echo new >"$L/shown/new.txt" || exit 1
out=$(record worktree shown)
check "an untracked file that the config hides keeps a linked checkout" "$([[ $out == "@@ refused git refused"* ]] && [ -f "$L/shown/new.txt" ] && echo ok || echo bad)" "$out"
git -C "$S" config --unset status.showUntrackedFiles

linked -b gone "$L/gone"
linked -b away "$L/away"
echo staged >"$L/away/b.txt" && git -C "$L/away" add b.txt && rm -rf "$L/gone" && mv "$L/away" "$T/unmounted" || exit 1
out=$(record prunable gone)
check "one prunable record goes" "$([ "$out" = "@@ ok" ] && [ "$(unlisted gone)" = ok ] && echo ok || echo bad)" "$out"
out=$(record prunable away)
check "staged changes keep a record" "$([ "$out" = "@@ refused its index differs from its HEAD" ] && [ "$(listed away)" = ok ] && echo ok || echo bad)" "$out"
mv "$T/unmounted" "$L/away"
out=$(git -C "$L/away" status --porcelain 2>&1)
check "the other checkout works when its folder is back" "$([ "$out" = "A  b.txt" ] && echo ok || echo bad)" "$out"
linked -b here "$L/here"
out=$(record prunable here)
check "a record whose folder is there stays" "$([ "$out" = "@@ refused its folder is there" ] && [ "$(listed here)" = ok ] && echo ok || echo bad)" "$out"

linked -b again "$L/again"
rm -rf "$L/again" && mkdir "$L/again" && echo built >"$L/again/out" || exit 1
out=$(record prunable again)
check "a folder made again without .git loses its record, not its files" "$([ "$out" = "@@ ok" ] && [ "$(unlisted again)" = ok ] && [ -f "$L/again/out" ] && echo ok || echo bad)" "$out"

# The volume mounts while the checks run: at the index comparison, the last of them.
linked -b late "$L/late"
echo .env >>"$S/.git/info/exclude" && echo SECRET >"$L/late/.env" && mv "$L/late" "$T/late" || exit 1
real=$(command -v git)
cat >"$T/bin/git" <<EOF
#!/bin/sh
case " \$* " in *" diff-index "*) [ -e "$T/late" ] && mv "$T/late" "$L/late" ;; esac
exec "$real" "\$@"
EOF
chmod +x "$T/bin/git"
out=$(PATH="$T/bin:$PATH" /bin/bash "$PROBE" remove prunable "$T/bin/omp" "$S" "$L/late" 2>&1)
rm "$T/bin/git"
check "a folder that comes back during the removal keeps its ignored files" "$([ "$out" = "@@ refused its folder is there" ] && [ -f "$L/late/.env" ] && [ "$(listed late)" = ok ] && echo ok || echo bad)" "$out"

linked -b sm "$L/sm"
git -C "$L/sm" -c protocol.file.allow=always submodule add -q "$T/subsrc" s 2>/dev/null && git -C "$L/sm" commit -q -m sub \
	&& commit "$L/sm/s" "submodule work" && rm -rf "$L/sm" || exit 1
out=$(record prunable sm)
check "a record that keeps a submodule repository stays" "$([ "$out" = "@@ refused it has a submodule, whose work this check does not read" ] && [ -d "$S/.git/worktrees/sm/modules/s" ] && echo ok || echo bad)" "$out"

linked -b moved "$L/moved"
rm -rf "$L/moved" && git -C "$S" update-ref refs/heads/moved HEAD~1 || exit 1
out=$(record prunable moved)
check "a branch moved by another writer is no staged work" "$([ "$out" = "@@ ok" ] && [ "$(unlisted moved)" = ok ] && echo ok || echo bad)" "$out"

linked -b twice "$L/twice"
rm -rf "$L/twice" && cp -R "$S/.git/worktrees/twice" "$S/.git/worktrees/twice2" || exit 1
out=$(record prunable twice)
check "a path that two records name keeps both" "$([ "$out" = "@@ refused Git has two records of it" ] && [ -d "$S/.git/worktrees/twice" ] && [ -d "$S/.git/worktrees/twice2" ] && echo ok || echo bad)" "$out"
rm -rf "$S/.git/worktrees/twice2"

# Git before 2.36 has no \`worktree list -z\`.
linked -b old "$L/old"
rm -rf "$L/old" || exit 1
cat >"$T/bin/git" <<EOF
#!/bin/sh
case " \$* " in *" worktree list "*" -z "*) exit 129 ;; esac
exec "$real" "\$@"
EOF
chmod +x "$T/bin/git"
out=$(PATH="$T/bin:$PATH" /bin/bash "$PROBE" remove prunable "$T/bin/omp" "$S" "$L/old" 2>&1)
rm "$T/bin/git"
check "a Git without \`worktree list -z\` removes a record" "$([ "$out" = "@@ ok" ] && [ "$(unlisted old)" = ok ] && echo ok || echo bad)" "$out"

linked --detach "$L/lone"
commit "$L/lone" "lone work" && rm -rf "$L/lone" || exit 1
out=$(record prunable lone)
check "a commit that only a detached record holds keeps it" "$([ "$out" = "@@ refused its detached HEAD has a commit that exists nowhere else" ] && [ "$(listed lone)" = ok ] && echo ok || echo bad)" "$out"
linked --detach "$L/held"
commit "$L/held" "held work" && git -C "$S" branch holds "$(git -C "$L/held" rev-parse HEAD)" && rm -rf "$L/held" || exit 1
out=$(record prunable held)
check "a detached record whose commit a branch holds goes" "$([ "$out" = "@@ ok" ] && [ "$(unlisted held)" = ok ] && echo ok || echo bad)" "$out"
linked -b relative "$L/relative"
rel=$(git -C "$L/relative" rev-parse --absolute-git-dir) && rm -rf "$L/relative" \
	&& perl -MFile::Spec -e 'print File::Spec->abs2rel($ARGV[0], $ARGV[1]), "\n"' "$L/relative/.git" "$rel" >"$rel/gitdir" || exit 1
if [ "$(listed relative)" = ok ]; then # Git before 2.48 reads no relative link.
	out=$(record prunable relative)
	check "a record with a relative link goes" "$([ "$out" = "@@ ok" ] && [ "$(unlisted relative)" = ok ] && echo ok || echo bad)" "$out"
fi
linked -b locked "$L/locked"
git -C "$S" worktree lock "$L/locked" && rm -rf "$L/locked" || exit 1
out=$(record prunable locked)
check "a locked record stays" "$([ "$out" = "@@ refused it is locked" ] && [ "$(listed locked)" = ok ] && echo ok || echo bad)" "$out"

# The files that Git ignores one by one, which a removal deletes: the nearest
# three names and the count, for a linked checkout and a task clone.
linked -b keeps "$L/keeps"
( cd "$L/keeps" && printf '.env\n*.local\nnode_modules/\n.DS_Store\n' >.gitignore && git add .gitignore && git commit -q -m ignore \
	&& mkdir -p node_modules/x config/deep && : >node_modules/x/.env && : >.DS_Store && : >config/deep/z.local \
	&& : >config/b.local && : >.env && : >"$(printf 'a\tb.local')" ) || exit 1
ignored() { /bin/bash "$PROBE" ignored "$@" 2>&1; }
out=$(ignored worktree "$L/keeps")
rest=${out#*"$(printf '\t')4$(printf '\t')"}
check "ignored files: the count and the nearest names; no ignored folder, no .DS_Store" \
	"$([ "${rest#*"$(printf '\t')"}" = "$(printf '.env\ta b.local\tconfig/b.local')" ] && echo ok || echo bad)" "$out"
before=${rest%%"$(printf '\t')"*}
: >"$L/keeps/config/deep/y.local"
after=$(ignored worktree "$L/keeps" | cut -f 3)
check "ignored files: a file past the names changes the digest" "$([ -n "$before" ] && [ -n "$after" ] && [ "$before" != "$after" ] && echo ok || echo bad)" "$before $after"
task env && printf '.env\n' >"$WT/env/m/.git/info/exclude" && : >"$WT/env/m/.env"
task plain
out=$(ignored clone "$WT/env" clone "$WT/plain" worktree "$L/none")
said=$(printf '%s\n' "$out" | cut -f 1,2,4)
want=$(printf '@@ ignored %s\t1\t.env\n@@ ignored %s\t0\n@@ ignored-failed %s\tit is not a Git checkout' "$WT/env" "$WT/plain" "$L/none")
check "ignored files: a task clone, one with none, and a folder that is gone" "$([ "$said" = "$want" ] && echo ok || echo bad)" "$out"
git -C "$WT/plain/m" config filter.x.clean "touch $T/ran"
out=$(ignored clone "$WT/plain")
check "ignored files: a filter driver of its own is not run, and the list is unread" "$([[ $out == "@@ ignored-failed $WT/plain"*'filter driver'* && ! -e $T/ran ]] && echo ok || echo bad)" "$out"
cat >"$T/bin/git" <<EOF
#!/bin/sh
case " \$* " in *" status "*) sleep 30 ;; esac
exec "$real" "\$@"
EOF
chmod +x "$T/bin/git"
out=$(PATH="$T/bin:$PATH" IGNORED_SECONDS=1 /bin/bash "$PROBE" ignored worktree "$L/keeps" clone "$WT/env" 2>&1)
rm "$T/bin/git"
check "ignored files: a slow Git ends the look and says so" "$([ "$out" = "$(printf '@@ ignored-failed %s\tGit took too long\n@@ ignored-failed %s\tGit took too long' "$L/keeps" "$WT/env")" ] && echo ok || echo bad)" "$out"

if [ "$failures" -gt 0 ]; then
	echo "$failures failed"
	exit 1
fi
echo "all passed"
