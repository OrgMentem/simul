#!/bin/bash
# Prove the worker's disk contract without an agent, daemon, or user profile.
set -euo pipefail
cd "$(dirname "$0")/.."
root=$(mktemp -d /tmp/project-inventory-test.XXXXXX)
trap 'rm -rf "$root"' EXIT
mkdir -p "$root/home" "$root/data/omp/profiles/lab/sessions/wrong-name" "$root/custom" "$root/projects"
export HOME="$root/home" XDG_DATA_HOME="$root/data"
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 OMP_SESSION_DIRS="$root/custom"
p="$root/projects/demo"
git init -q -b main "$p"
git -C "$p" -c user.name=Fixture -c user.email=fixture@example.invalid commit --allow-empty -qm Fixture
git -C "$p" worktree add -qb linked "$root/linked"
git -C "$p" remote add origin git@example.invalid:fixture/demo.git
mkdir -p "$p/nested/demo"
git init -q -b main "$p/nested/demo"
git -C "$p/nested/demo" remote add origin git@example.invalid:fixture/demo.git
mkdir -p "$root/linked/doc"
ln -s "$root/linked" "$root/alias"
printf '{"type":"session","cwd":"%s"}\n{"type":"message","text":"PRIVATE-BODY-TEST"}\n' "$root/alias/doc" > "$root/data/omp/profiles/lab/sessions/wrong-name/pane.jsonl"
printf '{"type":"session","cwd":"%s"}\n' "$root/missing" > "$root/custom/history.jsonl"
printf '{"type":"session","cwd":"%s","parentSession":"subagent"}\n' "$root/ignored" > "$root/custom/sub.jsonl"
# omp writes a padded title record before the session record of a named session.
printf '{"type":"title","v":1,"title":"Named","pad":"    "}\n{"type":"session","cwd":"%s"}\n' "$root/titled" > "$root/custom/titled.jsonl"

# Every request asks for a deep pass: its wider per-command limits keep a
# loaded machine from turning a slow git into a gap these checks do not expect.
env -i HOME="$HOME" PATH="$PATH" XDG_DATA_HOME="$XDG_DATA_HOME" OMP_SESSION_DIRS="$OMP_SESSION_DIRS" \
  bun spheres/tools/project-inventory.ts > "$root/report" <<JSON
{"v":1,"deep":true,"panes":[],"roots":[{"path":"$root/projects","folders":false}],"fixed":[{"path":"$p/nested/demo","explicit":true}]}
JSON
jq -e --arg root "$root" '
  .v == 1 and (.gaps | length) == 0 and (.repos | length) == 2 and
  (first(.rows[] | select(.path == ($root + "/alias/doc"))) | .real | endswith("/linked/doc")) and
  (first(.rows[] | select(.path == ($root + "/missing"))) | .at > 0 and .real == null) and
  (any(.rows[]; .path == ($root + "/ignored")) | not) and
  any(.rows[]; .path == ($root + "/titled")) and
  any(.repos[]; (.primary | endswith("/projects/demo")) and any(.trees[]; .branch == "linked" and (.path | endswith("/linked"))))
' "$root/report" >/dev/null
if grep -q 'PRIVATE-BODY-TEST' "$root/report"; then echo 'The worker exposed a session body' >&2; exit 1; fi

# A second pass reuses the first pass's cached Git facts and headers: it
# reaches the same repositories with no git on PATH, sees a checkout that went
# without a write in git's folders, and asks git again after a commit.
mkdir "$root/bin"
ln -s "$(command -v bun)" "$root/bin/bun"
again() {
  env -i HOME="$HOME" PATH="${1:-$root/bin}" XDG_DATA_HOME="$XDG_DATA_HOME" OMP_SESSION_DIRS="$OMP_SESSION_DIRS" \
    "$root/bin/bun" spheres/tools/project-inventory.ts <<JSON
{"v":1,"deep":true,"panes":[],"roots":[{"path":"$root/projects","folders":false}],"fixed":[{"path":"$p/nested/demo","explicit":true}]}
JSON
}
again > "$root/warm"
jq -e --arg root "$root" '(.gaps | length) == 0 and (.repos | length) == 2 and any(.repos[]; .primary | endswith("/projects/demo"))
  and any(.rows[]; .path == ($root + "/titled"))' "$root/warm" >/dev/null
# A folder move repairs a session file in place (same inode): its new folder counts.
printf '{"type":"title","v":1,"title":"Named","pad":"    "}\n{"type":"session","cwd":"%s"}\n' "$root/retitled" > "$root/custom/titled.jsonl"
again > "$root/repaired"
jq -e --arg root "$root" 'any(.rows[]; .path == ($root + "/retitled")) and (any(.rows[]; .path == ($root + "/titled")) | not)' "$root/repaired" >/dev/null
mv "$root/linked" "$root/moved"
again > "$root/moved.json"
jq -e 'any(.repos[].trees[]; .branch == "linked" and .exists == false)' "$root/moved.json" >/dev/null
sleep 0.05
git -C "$p" -c user.name=Fixture -c user.email=fixture@example.invalid commit --allow-empty -qm Again
again > "$root/stale"
jq -e '.gaps == ["Git checkout relationships"]' "$root/stale" >/dev/null
# Writes its input as the program FILE and starts it once, as an installed tern
# or git has been. macOS checks a new program at its first start, over the
# network: 0.3 s as a rule, up to 5.8 s on 2026-12-24. The worker waits only
# 0.45 s for tern and 1.4 s for git, then reports its time limit.
program() {
  cat > "$1"
  chmod +x "$1"
  "$1" --version > /dev/null
}
# A pass where one git command fails caches nothing for that repository.
mkdir "$root/flaky"
printf '#!/bin/sh\n[ "$3" = worktree ] && exit 1\nexec "%s" "$@"\n' "$(command -v git)" | program "$root/flaky/git"
again "$root/flaky:$root/bin" > "$root/flaky.json"
jq -e '.gaps == ["Git checkout relationships"]' "$root/flaky.json" >/dev/null
again > "$root/stale"
jq -e '.gaps == ["Git checkout relationships"]' "$root/stale" >/dev/null
# A git that answers after its limit is the time limit, not a Git fault.
mkdir "$root/slow"
printf '#!/bin/sh\n[ "$3" = rev-parse ] && /bin/sleep 3\nexec "%s" "$@"\n' "$(command -v git)" | program "$root/slow/git"
again "$root/slow:$root/bin" > "$root/slow.json"
jq -e '.gaps == ["Scan time limit"]' "$root/slow.json" >/dev/null
printf 'ok a later pass reuses Git facts until the checkout changes\n'

# A live pane's session file names its store. omp keeps each cwd's sessions in
# a folder named for the cwd inside the store, so the walk lists the whole store
# and finds sessions of other folders there.
b="$root/away/sessions/--$(printf %s "${p#/}" | tr / -)--"
mkdir -p "$root/stub" "$root/found" "$b" "$root/away/sessions/-other"
printf '{"type":"session","cwd":"%s"}\n' "$p" > "$b/live.jsonl"
printf '{"type":"session","cwd":"%s"}\n' "$root/found" > "$root/away/sessions/-other/older.jsonl"
program "$root/stub/tern" <<STUB
#!/bin/sh
printf '%s\n' '{"clients":[],"sessions":[{"name":"Default","tabs":[{"blocks":[{"id":7,"live":true}]}]}],"panes":[{"pane":7,"cwd":"$p","omp_session_file":"$b/live.jsonl","args":[]}]}'
STUB
env -i HOME="$HOME" PATH="$root/stub:$PATH" XDG_DATA_HOME="$XDG_DATA_HOME" OMP_SESSION_DIRS="$OMP_SESSION_DIRS" \
  bun spheres/tools/project-inventory.ts > "$root/live" <<JSON
{"v":1,"deep":true,"panes":[{"pane":7,"cwd":"$p","program":"omp"}],"roots":[],"fixed":[]}
JSON
jq -e --arg root "$root" '.gaps == [] and any(.rows[]; .path == ($root + "/found"))' "$root/live" >/dev/null
printf 'ok a live pane names its session store, not its cwd folder\n'
printf 'ok Git and omp headers cross the worker boundary without session bodies\n'
