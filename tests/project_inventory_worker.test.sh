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
printf 'ok Git and omp headers cross the worker boundary without session bodies\n'
