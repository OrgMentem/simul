#!/bin/bash
# Exercise the clone-removal carrier on a disposable folder beside a sentinel.
# No command calls the real omp, Git or a mount.
set -eu
cd "$(dirname "$0")/.."
tmp=$(mktemp -d "${TMPDIR:-/tmp}/simul-probe-remove.XXXXXX")
trap '/bin/rm -rf -- "$tmp"' EXIT
target="$tmp/.omp/wt/old clone"
sibling="$tmp/.omp/wt/keep"
mkdir -p "$tmp/bin" "$target/m/.git"
touch "$target/.omp-isolation-owner.json" "$sibling"
export PATH="$tmp/bin:$PATH" PROBE_LIST="$tmp/list" PROBE_GIT_LOG="$tmp/git.log"
cat >"$tmp/bin/omp" <<'SH'
#!/bin/sh
[ "$*" = 'worktree list --json' ] || exit 1
cat "$PROBE_LIST"
exit "${PROBE_STATUS:-0}"
SH
# A git that finds nothing to object to, and records that it ran. Its work
# tree is the folder it runs in.
cat >"$tmp/bin/git" <<'SH'
#!/bin/sh
echo "$*" >>"$PROBE_GIT_LOG"
case " $* " in
*" rev-parse --show-toplevel "*)
	while [ "$1" != -C ]; do shift; done
	cd "$2" && pwd -P ;;
esac
exit 0
SH
chmod +x "$tmp/bin/omp" "$tmp/bin/git"

remove_clone() { bash tools/probe.sh remove clone "$tmp/bin/omp" "$tmp" "$target"; }
listing() { python3 -c 'import json, sys; print(sys.argv[1].replace("$path", json.dumps(sys.argv[2])))' "$1" "$target" >"$PROBE_LIST"; }
refused() {
	local out
	out=$(remove_clone)
	[[ $out == '@@ refused '* && -f "$target/.omp-isolation-owner.json" && -f "$sibling" ]] || { echo "FAIL $1: $out"; exit 1; }
	echo "ok   $1"
}

# A request for a former clone sees the current inventory, not the old page.
listing '[{"path":$path, "kind":"ovnfs", "parentRepo":"/project", "orphanReason":"source repository missing"}]'
refused 'the path now names an ovnfs leftover'
listing '[{"path":$path, "kind":"task-isolation"}]'
refused 'the task now has a live owner'
listing '[{"path":"/other", "kind":"task-isolation", "parentRepo":$path, "orphanReason":"leftover"}]'
refused 'only a different field matches the requested path'
listing '[{"path":$path, "kind":"task-isolation", "orphanReason":"leftover"}, {"path":$path, "kind":"ovnfs"}]'
refused 'the same path has competing owners'
printf '[' >"$PROBE_LIST"
refused 'the inventory is incomplete'
listing '[{"path":$path, "kind":"task-isolation", "orphanReason":""}]'
refused 'an empty reason does not mark a leftover'
listing '[{"path":$path, "kind":"task-isolation", "orphanReason":"task-isolation leftover (no live task owns it)"}]'
PROBE_STATUS=1 refused 'omp returned an error with its listing'
printf '#!/bin/sh\nexit 127\n' >"$tmp/bin/python3"
chmod +x "$tmp/bin/python3"
out=$(remove_clone)
[[ $out == '@@ refused '*python3* && -f "$target/.omp-isolation-owner.json" && -f "$sibling" ]] || { echo "FAIL unavailable python3: $out"; exit 1; }
echo 'ok   an unavailable python3 stops removal and names the missing runtime'
/bin/rm -- "$tmp/bin/python3"
for record in .omp-ovnfs-checkout.json .omp-retained-backend.json; do
	touch "$target/$record"
	if [ "$record" = .omp-ovnfs-checkout.json ]; then backend=ovnfs; else backend=native; fi
	out=$(bash tools/probe.sh owners "$target")
	[[ $out == "@@ $target"$'\t'"$backend"$'\t\t' ]] || { echo "FAIL owner look for $record: $out"; exit 1; }
	refused "the task has a backend record: $record"
	/bin/rm -- "$target/$record"
done
# The whole argument list is read before git or rm runs: with --force (which
# would delete this clone) any other argument, before or after it, is refused.
listing '[{"path":$path, "kind":"task-isolation", "orphanReason":"leftover"}]'
: >"$PROBE_GIT_LOG"
for spec in "--force --help|--help" "--force --dry-run|--dry-run" "--force --force|--force" "--force --yes --force|--yes" "--help --force|--help" "--dry-run --force|--dry-run" "--yes|--yes" "--force ''|"; do
	args=${spec%|*} expect=${spec#*|}
	eval "set -- $args"
	out=$(bash tools/probe.sh remove clone "$tmp/bin/omp" "$tmp" "$target" "$@")
	[[ $out == "@@ refused unknown option $expect" && -f "$target/.omp-isolation-owner.json" && ! -s "$PROBE_GIT_LOG" ]] || { echo "FAIL argument list '$args': $out"; exit 1; }
	echo "ok   '$args' is refused before git or rm runs"
done
out=$(bash tools/probe.sh remove worktree "$tmp/bin/omp" "$tmp" "$target" --force)
[[ $out == '@@ refused --force is for a clone only' && ! -s "$PROBE_GIT_LOG" ]] || { echo "FAIL --force for a worktree: $out"; exit 1; }
echo 'ok   --force is for a clone only'
out=$(bash tools/probe.sh remove prunable "$tmp/bin/omp" "$tmp" "$tmp/gone")
[[ $out == '@@ refused Git does not list it as prunable' ]] && ! grep -qE 'worktree (remove|prune)' "$PROBE_GIT_LOG" || { echo "FAIL unlisted prunable record: $out"; exit 1; }
echo 'ok   a record that Git no longer lists as prunable removes nothing'
out=$(remove_clone)
[[ $out == '@@ ok' && ! -e "$target" && -f "$sibling" ]] || { echo "FAIL clean clone: $out"; exit 1; }
echo 'ok   removal deletes only the disposable clone'
