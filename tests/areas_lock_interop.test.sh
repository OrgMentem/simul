#!/bin/bash
# Simul and agent-areas write one version 1 areas file through the same lock.
# The agent-areas path is a link to Simul's file. Check live and dead locks
# in both directions, then race the two writers and check every change.
set -euo pipefail
cd "$(dirname "$0")/.."
script=$PWD/tools/areas-write.sh
writer=$PWD/agent-areas/src/write.ts

check() {
  local label=$1
  shift
  if "$@"; then
    echo "ok   $label"
  else
    echo "FAIL $label" >&2
    exit 1
  fi
}

tmp=$(mktemp -d /tmp/ar-areas-interop.XXXXXX)
live=
cleanup() {
  if [[ -n $live ]]; then
    kill "$live" 2>/dev/null || true
    wait "$live" 2>/dev/null || true
  fi
  wait
  rm -rf "$tmp"
}
trap cleanup EXIT
export XDG_CONFIG_HOME=$tmp/config XDG_STATE_HOME=$tmp/state
dir=$XDG_CONFIG_HOME/simul
link_dir=$XDG_CONFIG_HOME/agent-areas
reg=$dir/areas.json
link=$link_dir/areas.json
lock=$reg.lock
mkdir -p "$dir" "$link_dir"
ln -s "$reg" "$link"

seed() { printf '%s\n' '{"version":1,"owner":"tools","areas":[]}' >"$reg"; }
prepare() {
  local name=$1 before=$2 candidate=$3
  cp "$reg" "$before" &&
    jq --arg name "$name" '.areas += [{name: $name, paths: ["/interop/" + $name]}]' \
      "$before" >"$candidate"
}

cat >"$tmp/write.ts" <<'TS'
import { existsSync, writeFileSync } from "node:fs";

const [, , module, file, name, mode, gate] = process.argv;
const { Refused, updateAreasFile } = await import(module);
if (gate) {
  writeFileSync(`${gate}/${name}.ready`, "");
  const deadline = Date.now() + 5000;
  while (!existsSync(`${gate}/start`)) {
    if (Date.now() >= deadline) throw new Error("agent-areas: start gate timed out");
    await Bun.sleep(10);
  }
}
try {
  updateAreasFile(file, (raw) => {
    if (mode === "busy") throw new Error("agent-areas entered the live lock");
    if (!raw) throw new Error("areas file is missing");
    raw.areas.push({ name, paths: [`/interop/${name}`] });
    return raw;
  }, mode === "busy" ? { timeoutMs: 150 } : {});
  if (mode === "busy") throw new Error("agent-areas did not refuse the live lock");
} catch (error) {
  if (!(mode === "busy" && error instanceof Refused && error.code === "lock-busy")) throw error;
}
TS

agent_write() { bun "$tmp/write.ts" "$writer" "$link" "$@"; }

file_has() {
  jq -es --args '
    length == 1 and (.[0] |
      .version == 1 and .owner == "tools" and
      (.areas | sort_by(.name)) ==
        ($ARGS.positional | map({name: ., paths: ["/interop/" + .]}) | sort_by(.name)))
  ' "$@" <"$reg" >/dev/null
}
link_intact() { [[ -L $link && $(readlink "$link") == "$reg" && ! -L $reg ]]; }
no_debris() (
  shopt -s dotglob nullglob
  entries=("$dir"/* "$link_dir"/*)
  [[ ${#entries[@]} == 2 && -f $reg ]] && link_intact
)

hold_lock() {
  sleep 30 &
  live=$!
  mkdir "$lock"
  printf '%s\n' "$live" >"$lock/pid"
}
unchanged() {
  kill -0 "$live" && [[ $(<"$lock/pid") == "$live" && ! -e $lock.break ]] &&
    cmp -s "$tmp/live.before" "$reg" && link_intact
}
leave_dead_lock() {
  kill "$live"
  wait "$live" 2>/dev/null || true
  live=
}
leave_dead_locks() {
  hold_lock
  mkdir "$lock.break"
  cp "$lock/pid" "$lock.break/pid"
  leave_dead_lock
}

# Model each holder at the point after mkdir and pid, before it writes.
seed
hold_lock
prepare simul-stale "$tmp/live.before" "$dir/.areas.json.simul-live.tmp"
status=0
out=$(sh "$script" "$reg" "$lock" "$dir/.areas.json.simul-live.tmp" present <"$tmp/live.before") || status=$?
check "Simul reports the live agent-areas lock (exit 3, holder pid)" test "$status:$out" = "3:$live"
check "Simul leaves the live agent-areas lock and file unchanged" unchanged
check "Simul removes its rejected candidate" test ! -e "$dir/.areas.json.simul-live.tmp"
leave_dead_lock
prepare simul-stale "$tmp/live.before" "$dir/.areas.json.simul-live.tmp"
check "Simul writes after the agent-areas holder dies" \
  sh "$script" "$reg" "$lock" "$dir/.areas.json.simul-live.tmp" present <"$tmp/live.before"
check "Simul's stale-lock write survives" file_has simul-stale
check "Simul leaves no lock or temp file" no_debris

hold_lock
cp "$reg" "$tmp/live.before"
check "agent-areas refuses the live Simul lock (lock-busy)" agent_write agent-stale busy
check "agent-areas leaves the live Simul lock and file unchanged" unchanged
leave_dead_lock
check "agent-areas writes after the Simul holder dies" agent_write agent-stale write
check "agent-areas' stale-lock write preserves Simul's write" file_has simul-stale agent-stale
check "agent-areas leaves no lock or temp file" no_debris

leave_dead_locks
prepare simul-break "$tmp/live.before" "$dir/.areas.json.simul-break.tmp"
check "Simul writes after the main and break lock holder dies" \
  sh "$script" "$reg" "$lock" "$dir/.areas.json.simul-break.tmp" present <"$tmp/live.before"
check "Simul's break-lock write survives" file_has simul-stale agent-stale simul-break
check "Simul removes both dead locks" no_debris

leave_dead_locks
check "agent-areas writes after the main and break lock holder dies" agent_write agent-break write
check "agent-areas' break-lock write preserves Simul's write" file_has simul-stale agent-stale simul-break agent-break
check "agent-areas removes both dead locks" no_debris

until_exists() {
  local deadline=$((SECONDS + 5))
  until [[ -e $1 ]]; do
    ((SECONDS < deadline)) || return 1
    sleep 0.02
  done
}

simul_write() {
  local name=$1 gate=$2 before=$2/$1.before candidate=$dir/.areas.json.$1.tmp
  local status deadline
  # All Simul writers prepare against the same file before either side starts.
  prepare "$name" "$before" "$candidate" || return 1
  touch "$gate/$name.ready" || return 1
  until_exists "$gate/start" || return 1
  deadline=$((SECONDS + 8))
  while true; do
    status=0
    sh "$script" "$reg" "$lock" "$candidate" present <"$before" || status=$?
    case $status in
      0) return 0 ;;
      3|4)
        ((SECONDS < deadline)) || break
        prepare "$name" "$before" "$candidate" || return 1
        ;;
      *) echo "Simul writer $name: exit $status" >&2; return 1 ;;
    esac
  done
  echo "Simul writer $name: retries timed out (exit $status)" >&2
  return 1
}

race() {
  local gate=$tmp/round-$1 i name ok=0
  local pids=() names=()
  mkdir "$gate" && seed || return 1
  for ((i=1; i<=8; i++)); do
    simul_write "simul-$i" "$gate" & pids+=("$!")
    agent_write "agent-$i" write "$gate" & pids+=("$!")
    names+=("simul-$i" "agent-$i")
  done
  for name in "${names[@]}"; do
    until_exists "$gate/$name.ready" || { echo "Writer $name did not reach the start gate" >&2; ok=1; break; }
  done
  touch "$gate/start" || ok=1
  for i in "${!pids[@]}"; do
    wait "${pids[i]}" || { echo "Writer ${names[i]} failed" >&2; ok=1; }
  done
  [[ $ok == 0 ]] && file_has "${names[@]}"
}

for round in 1 2 3; do
  check "round $round: all 16 changes survive in one version 1 areas file" race "$round"
  check "round $round: link intact; no lock or temp file" no_debris
done
