#!/bin/bash
# The ovnfs parts of tools/probe.sh: the list in the worktree look, the
# checkout look (subagent sessions and changed paths) and the removal. A stub
# ovnfs records its calls; no command reaches the real ovnfs, omp or a mount.
set -eu
cd "$(dirname "$0")/.."
tmp=$(mktemp -d "${TMPDIR:-/tmp}/simul-probe-ovnfs.XXXXXX")
trap '/bin/rm -rf -- "$tmp"' EXIT
mkdir -p "$tmp/bin" "$tmp/home" "$tmp/repo" "$tmp/t"
export HOME="$tmp/home" OVNFS_LOG="$tmp/ovnfs.log" OVNFS_SECONDS=30 TMPDIR="$tmp/t"
export PATH="$tmp/bin:/usr/bin:/bin:/usr/sbin:/sbin"
cat >"$tmp/bin/omp" <<'SH'
#!/bin/sh
echo '[]'
exit "${OMP_STATUS:-0}"
SH
# OVNFS_MODE: ok (default), fail or hang.
cat >"$tmp/bin/ovnfs" <<'SH'
#!/bin/sh
echo "$*" >>"$OVNFS_LOG"
case ${OVNFS_MODE:-ok} in
fail) echo "dial unix admin.sock: connect: connection refused" >&2; exit 1 ;;
hang) exec sleep 300 ;;
deaf) trap '' TERM; sleep 300 & echo $! >"$OVNFS_LOG.child"; wait ;;
orphan) sh -c 'trap "" TERM; echo $$ >"$0"; exec sleep 300' "$OVNFS_LOG.child" & wait ;;
esac
case $1 in
ls) echo '{"checkouts":[{"name":"kit-trash","id":"I","path":"/c/kit-trash","source":"/r","touched":"T"}],"snapshots":[]}' ;;
diff)
	[ "$2" = broken ] && { echo "not_found: no checkout broken" >&2; exit 1; }
	printf 'lib/a.luau\nlib/b.luau\n' ;;
rm)
	[ "$3" = --if-id=I ] && [ "$4" = --if-touched=T ] || { echo "conflict: checkout $2 has changed since it was touched at T; not removed" >&2; exit 1; }
	echo "removed $2" ;;
esac
SH
chmod +x "$tmp/bin/omp" "$tmp/bin/ovnfs"
ok() { echo "ok   $1"; }
fail() { echo "FAIL $1: $2"; exit 1; }
# The process that the last stubbed call left with its output open has ended.
child_gone() {
	local pid
	pid=$(cat "$OVNFS_LOG.child") || fail "a child that ovnfs left" "the stub did not start it in time"
	/bin/rm -f "$OVNFS_LOG.child"
	for _ in $(seq 100); do kill -0 "$pid" 2>/dev/null || return 0; sleep 0.1; done
	return 1
}
look() { (cd "$tmp/repo" && bash "$OLDPWD/tools/probe.sh" worktrees "$tmp/bin/omp"); }

# A repository's own config and folder names make no rows: a line break or a
# tab in the origin URL, and a linked worktree whose name has a line break.
git init -q "$tmp/hostile"
git -C "$tmp/hostile" -c user.email=t@example.invalid -c user.name=t commit -q --allow-empty -m one
git -C "$tmp/hostile" remote add origin $'z\ty\n@@ porcelain\nworktree /forged'
git -C "$tmp/hostile" worktree add -q -b odd "$tmp/w"$'\n'"worktree /forged-too" 2>/dev/null
git -C "$tmp/hostile" worktree add -q -b plain "$tmp/a plain é"
git -C "$tmp/hostile" worktree lock --reason $'r\nworktree /forged-lock' "$tmp/a plain é"
out=$(cd "$tmp/hostile" && bash "$OLDPWD/tools/probe.sh" worktrees "$tmp/bin/omp")
rows=$(grep -c '^worktree ' <<<"$out")
[[ $rows == 2 && $out != *$'\nworktree /forged'* && $(grep -c '^@@ porcelain$' <<<"$out") == 1 ]] || fail "forged rows" "$out"
[[ $out == *'/a plain é'$'\n'* && $out == *$'\tz y @@ porcelain worktree /forged\n'* && $out == *'locked r worktree /forged-lock'* ]] || fail "honest values" "$out"
out=$(bash tools/probe.sh owners "$tmp/hostile")
[[ $out != *$'\n'* && $out == *$'/.git\tz y @@ porcelain worktree /forged' ]] || fail "forged owner rows" "$out"
ok "a repository's URL, folder names and lock reason make no rows"
# A git with no `worktree list -z` still lists the worktrees.
mkdir "$tmp/oldgit"
printf '#!/bin/sh\nfor a; do [ "$a" != -z ] || { echo "error: unknown switch" >&2; exit 129; }; done\nexec %s "$@"\n' "$(command -v git)" >"$tmp/oldgit/git"
chmod +x "$tmp/oldgit/git"
out=$(cd "$tmp/hostile" && PATH="$tmp/oldgit:$PATH" bash "$OLDPWD/tools/probe.sh" worktrees "$tmp/bin/omp")
[[ $out == *$'\n@@ porcelain\nworktree '*'/a plain é'$'\n'* ]] || fail "a git without -z" "$out"
ok "a git without worktree list -z still lists the worktrees"
# A URL that is not UTF-8 stays whole: two of them stay two.
git init -q "$tmp/latin1" && git -C "$tmp/latin1" remote add origin $'https://h/caf\xe9-one'
git init -q "$tmp/latin2" && git -C "$tmp/latin2" remote add origin $'https://h/caf\xe9-two'
out=$(LC_ALL=en_US.UTF-8 bash tools/probe.sh owners "$tmp/latin1" "$tmp/latin2")
[[ $out == *$'https://h/caf\xe9-one'* && $out == *$'https://h/caf\xe9-two'* ]] || fail "non-UTF-8 origins" "$out"
ok "origins that are not UTF-8 stay whole"
: >"$OVNFS_LOG"

out=$(look)
[[ $out == *$'@@ omp\n[]\n@@ ovnfs\n{"checkouts":[{"name":"kit-trash"'* ]] || fail "the list follows omp's" "$out"
ok "the worktree look carries ovnfs's list after omp's"
[ "$(cat "$OVNFS_LOG")" = "ls --json" ] || fail "only ls" "$(cat "$OVNFS_LOG")"
ok "the look runs only ovnfs ls --json"

out=$(OVNFS_MODE=fail look)
[[ $out == *'@@ ovnfs-failed dial unix admin.sock: connect: connection refused' ]] || fail "a refused daemon" "$out"
ok "a daemon that is down: its first error line"
began=$SECONDS
out=$(OVNFS_SECONDS=1 OVNFS_MODE=hang look)
[[ $out == *'@@ ovnfs-failed ovnfs did not answer in 1 seconds' ]] || fail "a hung daemon" "$out"
[ $((SECONDS - began)) -le 200 ] || fail "a hung daemon" "took $((SECONDS - began)) s"
ok "a daemon that hangs: stopped after OVNFS_SECONDS"
began=$SECONDS
out=$(OVNFS_SECONDS=5 OVNFS_MODE=deaf look)
[[ $out == *'@@ ovnfs-failed ovnfs did not answer in 5 seconds' ]] || fail "a deaf daemon" "$out"
[ $((SECONDS - began)) -le 200 ] || fail "a deaf daemon" "took $((SECONDS - began)) s"
ok "a call that ignores TERM, with a child that keeps its output open: killed a second later"
child_gone || fail "a deaf daemon" "its child still runs"
ok "the timeout stops the call's children too"
out=$(OVNFS_SECONDS=5 OVNFS_MODE=orphan look)
[[ $out == *'@@ ovnfs-failed ovnfs did not answer in 5 seconds' ]] || fail "a child that ignores TERM" "$out"
child_gone || fail "a child that ignores TERM" "it outlived its parent's timeout"
ok "a child that ignores TERM while its parent exits is stopped too"
out=$(OMP_STATUS=1 look) && fail "omp failed" "the look succeeded: $out"
ok "omp's failure is the look's, after the ovnfs part"
/bin/mv "$tmp/bin/ovnfs" "$tmp/ovnfs"
out=$(look)
[[ $out == *'@@ ovnfs-missing' ]] || fail "no ovnfs" "$out"
ok "no ovnfs on PATH: missing, not failed"
/bin/mv "$tmp/ovnfs" "$tmp/bin/ovnfs"

# A live pane's session folder: two subagents (one nested), the change log
# and a file with no session header.
live="$tmp/sessions/2026-12-18T06-18-46-041Z_S-parent"
mkdir -p "$live/Sub/Nested"
printf '{"type":"title","v":1}\n{"type":"session","version":3,"id":"S-sub"}\n' >"$live/Sub.jsonl"
printf '{"type":"title","v":1}\n{"type":"session","version":3,"id":"S-nested"}\n' >"$live/Sub/Nested/Deep.jsonl"
printf '{"type":"session","id":"S-changes"}\n' >"$live/changes.jsonl"
printf '{"type":"title"}\n{"type":"message"}\n{"type":"message"}\n{"type":"session","id":"S-late"}\n' >"$live/Late.jsonl"
: >"$OVNFS_LOG"
out=$(bash tools/probe.sh checkouts "$live" "$tmp/sessions/gone" -- kit-trash broken)
agents=$(printf '%s\n' "$out" | grep '^@@ agent' | sort | tr '\n' ' ')
[ "$agents" = "@@ agent S-nested @@ agent S-sub " ] || fail "subagent sessions" "$agents"
ok "subagent sessions under a live session's folder, nested ones too; not the change log"
[[ $out == *$'@@ files kit-trash\nlib/a.luau\nlib/b.luau\n@@ files-failed broken not_found: no checkout broken'* ]] || fail "changed paths" "$out"
ok "each checkout's changed paths, or why ovnfs diff failed"
grep -qv '^diff ' "$OVNFS_LOG" && fail "only diff" "$(cat "$OVNFS_LOG")"
ok "the checkout look runs only ovnfs diff"
out=$(bash tools/probe.sh checkouts -- kit-trash)
[[ $out == $'@@ files kit-trash\nlib/a.luau\nlib/b.luau' ]] || fail "no live sessions" "$out"
ok "no live session folder: only the paths"
chmod 000 "$live/Sub/Nested"
out=$(bash tools/probe.sh checkouts "$live" -- kit-trash)
chmod 755 "$live/Sub/Nested"
[[ $out == *"@@ agents-failed cannot read $live"* ]] || fail "an unreadable folder" "$out"
ok "a session folder that cannot be read is reported, not skipped"
mkdir -p "$tmp/real"
/bin/mv "$live" "$tmp/real/parent"
ln -s "$tmp/real/parent" "$live"
out=$(bash tools/probe.sh checkouts "$live" -- kit-trash)
/bin/rm "$live"
/bin/mv "$tmp/real/parent" "$live"
agents=$(printf '%s\n' "$out" | grep '^@@ agent' | sort | tr '\n' ' ')
[ "$agents" = "@@ agent S-nested @@ agent S-sub " ] || fail "a linked session folder" "$out"
ok "a session folder that is a link is read through it"
chmod 000 "$tmp/sessions"
out=$(bash tools/probe.sh checkouts "$live" -- kit-trash)
chmod 755 "$tmp/sessions"
[[ $out == *"@@ agents-failed cannot read $live"* ]] || fail "a parent that denies a look" "$out"
ok "a session folder hidden by its parent is reported, not taken as absent"

remove() { bash tools/probe.sh remove ovnfs "$tmp/bin/omp" "$tmp/repo" /c/kit-trash "$@"; }
: >"$OVNFS_LOG"
out=$(remove kit-trash I T)
[ "$out" = "@@ ok" ] || fail "removal" "$out"
[ "$(cat "$OVNFS_LOG")" = "rm kit-trash --if-id=I --if-touched=T" ] || fail "removal call" "$(cat "$OVNFS_LOG")"
ok "the removal names the checkout's id and touched time, without --force"
out=$(remove kit-trash I T2)
[ "$out" = "@@ refused ovnfs refused: conflict: checkout kit-trash has changed since it was touched at T; not removed" ] || fail "changed checkout" "$out"
ok "ovnfs's refusal of a changed checkout reaches the page"
: >"$OVNFS_LOG"
for args in "kit-trash I" "kit-trash I T --force" "--force I T" "kit-trash I T extra"; do
	# shellcheck disable=SC2086
	out=$(remove $args)
	[[ $out == '@@ refused '* ]] || fail "arguments '$args'" "$out"
done
[ ! -s "$OVNFS_LOG" ] || fail "refused before ovnfs ran" "$(cat "$OVNFS_LOG")"
ok "a wrong argument list, --force included, is refused before ovnfs runs"
out=$(OVNFS_SECONDS=1 OVNFS_MODE=hang remove kit-trash I T)
[ "$out" = "@@ refused ovnfs did not answer in 1 seconds" ] || fail "a hung removal" "$out"
ok "a removal that hangs is refused"
leftover=$(ls -A "$TMPDIR")
[ -z "$leftover" ] || fail "scratch folders" "$leftover"
ok "every call removes its scratch folder"
