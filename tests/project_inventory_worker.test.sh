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

env -i HOME="$HOME" PATH="$PATH" XDG_DATA_HOME="$XDG_DATA_HOME" OMP_SESSION_DIRS="$OMP_SESSION_DIRS" \
  bun spheres/tools/project-inventory.ts > "$root/report" <<JSON
{"v":1,"panes":[],"roots":[{"path":"$root/projects","folders":false}],"fixed":[{"path":"$p/nested/demo","explicit":true}]}
JSON
jq -e --arg root "$root" '
  .v == 1 and (.gaps | length) == 0 and (.repos | length) == 2 and
  (first(.rows[] | select(.path == ($root + "/alias/doc"))) | .real | endswith("/linked/doc")) and
  (first(.rows[] | select(.path == ($root + "/missing"))) | .at > 0 and .real == null) and
  (any(.rows[]; .path == ($root + "/ignored")) | not) and
  any(.repos[]; (.primary | endswith("/projects/demo")) and any(.trees[]; .branch == "linked" and (.path | endswith("/linked"))))
' "$root/report" >/dev/null
if grep -q 'PRIVATE-BODY-TEST' "$root/report"; then echo 'The worker exposed a session body' >&2; exit 1; fi

# A second pass reuses the first pass's Git facts and headers: it reaches the
# same repositories with no git on PATH, and a commit makes it ask git again.
mkdir "$root/bin"
ln -s "$(command -v bun)" "$root/bin/bun"
again() {
  jq -c --arg root "$root" --arg p "$p" '{v: 1, panes: [], roots: [{path: ($root + "/projects"), folders: false}],
    fixed: [{path: ($p + "/nested/demo"), explicit: true}], headers: .headers, git: .git}' "$root/report" |
    env -i HOME="$HOME" PATH="$root/bin" XDG_DATA_HOME="$XDG_DATA_HOME" OMP_SESSION_DIRS="$OMP_SESSION_DIRS" \
    "$root/bin/bun" spheres/tools/project-inventory.ts
}
again > "$root/warm"
jq -e '(.gaps | length) == 0 and (.repos | length) == 2 and any(.repos[]; .primary | endswith("/projects/demo"))' "$root/warm" >/dev/null
sleep 0.05
git -C "$p" -c user.name=Fixture -c user.email=fixture@example.invalid commit --allow-empty -qm Again
again > "$root/stale"
jq -e '.gaps == ["Git checkout relationships"]' "$root/stale" >/dev/null
printf 'ok a later pass reuses Git facts until the checkout changes\n'

# A live pane's session file names its store. omp keeps each cwd's sessions in
# a "-…" folder inside the store, so the walk lists the store, not that folder.
mkdir -p "$root/stub" "$root/found" "$root/away/sessions/-demo"
mkdir "$root/away/sessions/-demo/s"{1..600}
printf '{"type":"session","cwd":"%s"}\n' "$p" > "$root/away/sessions/-demo/live.jsonl"
printf '{"type":"session","cwd":"%s"}\n' "$root/found" > "$root/away/sessions/-demo/older.jsonl"
cat > "$root/stub/tern" <<STUB
#!/bin/sh
printf '%s\n' '{"clients":[],"sessions":[{"name":"Default","tabs":[{"blocks":[{"id":7,"live":true}]}]}],"panes":[{"pane":7,"cwd":"$p","omp_session_file":"$root/away/sessions/-demo/live.jsonl","args":[]}]}'
STUB
chmod +x "$root/stub/tern"
env -i HOME="$HOME" PATH="$root/stub:$PATH" XDG_DATA_HOME="$XDG_DATA_HOME" OMP_SESSION_DIRS="$OMP_SESSION_DIRS" \
  bun spheres/tools/project-inventory.ts > "$root/live" <<JSON
{"v":1,"panes":[{"pane":7,"cwd":"$p","program":"omp"}],"roots":[],"fixed":[]}
JSON
jq -e --arg root "$root" '.gaps == [] and any(.rows[]; .path == ($root + "/found"))' "$root/live" >/dev/null
printf 'ok a live pane names its session store, not its cwd folder\n'
printf 'ok Git and omp headers cross the worker boundary without session bodies\n'
