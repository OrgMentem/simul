#!/bin/bash
# The Simul writer and TypeScript writer lock the real destination.
# Race writers that use different paths to the same file.
set -euo pipefail
cd "$(dirname "$0")/.."
script=$PWD/tools/spheres-write.sh
writer=$PWD/spheres/src/write.ts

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

tmp=$(mktemp -d /tmp/ar-spheres-interop.XXXXXX)
tmp=$(cd "$tmp" && pwd -P)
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
link_dir=$tmp/alias
reg=$dir/spheres.json
link=$link_dir/spheres.json
lock=$reg.lock
mkdir -p "$dir" "$link_dir"
ln -s "$reg" "$link"

seed() { printf '%s\n' '{"version":2,"owner":"tools","spheres":[]}' >"$reg"; }
prepare() {
  local name=$1 before=$2 candidate=$3
  cp "$reg" "$before" &&
    jq --arg name "$name" '.spheres += [{name: $name, projects_folder: "/interop/" + $name}]' \
      "$before" >"$candidate"
}

cat >"$tmp/write.ts" <<'TS'
import { existsSync, realpathSync, writeFileSync } from "node:fs";

const [, , module, file, name, mode, gate] = process.argv;
const { Refused, updateSpheresFile } = await import(module);
const busy = mode === "busy" || mode === "ownerless" || mode === "ownerless-break";
if (gate && mode !== "hold") {
  writeFileSync(`${gate}/${name}.ready`, "");
  const deadline = Date.now() + 60_000;
  while (!existsSync(`${gate}/start`)) {
    if (Date.now() >= deadline) throw new Error("spheres: start gate timed out");
    await Bun.sleep(10);
  }
}
try {
  updateSpheresFile(file, (raw) => {
    if (busy) throw new Error("spheres entered the live lock");
    if (!raw) throw new Error("spheres file is missing");
    if (mode === "hold") {
      writeFileSync(`${gate}/held`, "");
      const deadline = Date.now() + 60_000;
      const wait = new Int32Array(new SharedArrayBuffer(4));
      while (!existsSync(`${gate}/finish`)) {
        if (Date.now() >= deadline) throw new Error("spheres: finish gate timed out");
        Atomics.wait(wait, 0, 0, 10);
      }
    }
    raw.spheres.push({ name, projects_folder: `/interop/${name}` });
    return raw;
  }, busy ? { timeoutMs: 150 } : {});
  if (busy) throw new Error("spheres did not refuse the live lock");
} catch (error) {
  if (!(busy && error instanceof Refused && error.code === "lock-busy")) throw error;
  if (mode !== "busy") {
    const lock = `${realpathSync(file)}.lock${mode === "ownerless-break" ? ".break" : ""}`;
    if (error.message !== `The lock ${lock} has no recorded owner. Remove it only when no writer runs.`) throw error;
  }
}
TS

agent_write() { bun "$tmp/write.ts" "$writer" "$link" "$@"; }

file_has() {
  jq -es --args '
    length == 1 and (.[0] |
      .version == 2 and .owner == "tools" and
      (.spheres | sort_by(.name)) ==
        ($ARGS.positional | map({name: ., projects_folder: "/interop/" + .}) | sort_by(.name)))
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
prepare simul-stale "$tmp/live.before" "$dir/.spheres.json.simul-live.tmp"
status=0
out=$(sh "$script" "$reg" "$lock" "$dir/.spheres.json.simul-live.tmp" present <"$tmp/live.before") || status=$?
check "Simul reports the live spheres lock (exit 3, holder pid)" test "$status:$out" = "3:$live"
check "Simul leaves the live spheres lock and file unchanged" unchanged
check "Simul removes its rejected candidate" test ! -e "$dir/.spheres.json.simul-live.tmp"
leave_dead_lock
prepare simul-stale "$tmp/live.before" "$dir/.spheres.json.simul-live.tmp"
check "Simul writes after the spheres holder dies" \
  sh "$script" "$reg" "$lock" "$dir/.spheres.json.simul-live.tmp" present <"$tmp/live.before"
check "Simul's stale-lock write survives" file_has simul-stale
check "Simul leaves no lock or temp file" no_debris

hold_lock
cp "$reg" "$tmp/live.before"
check "spheres refuses the live Simul lock (lock-busy)" agent_write agent-stale busy
check "spheres leaves the live Simul lock and file unchanged" unchanged
leave_dead_lock
check "spheres writes after the Simul holder dies" agent_write agent-stale write
check "spheres' stale-lock write preserves Simul's write" file_has simul-stale agent-stale
check "spheres leaves no lock or temp file" no_debris

leave_dead_locks
prepare simul-break "$tmp/live.before" "$dir/.spheres.json.simul-break.tmp"
check "Simul writes after the main and break lock holder dies" \
  sh "$script" "$reg" "$lock" "$dir/.spheres.json.simul-break.tmp" present <"$tmp/live.before"
check "Simul's break-lock write survives" file_has simul-stale agent-stale simul-break
check "Simul removes both dead locks" no_debris

leave_dead_locks
check "spheres writes after the main and break lock holder dies" agent_write agent-break write
check "spheres' break-lock write preserves Simul's write" file_has simul-stale agent-stale simul-break agent-break
check "spheres removes both dead locks" no_debris

# Legacy ownerless locks may belong to a paused writer, even when their age exceeds ten minutes.
mkdir "$lock"
touch -t 200001010000 "$lock"
check "spheres reports the ownerless lock and leaves it alone" agent_write agent-ownerless ownerless
check "spheres leaves the older ownerless lock empty" test ! -e "$lock/pid"
: >"$lock/pid"
touch -t 200001010000 "$lock" "$lock/pid"
check "spheres reports the older empty pid file and leaves it alone" agent_write agent-ownerless ownerless
check "the policy stays unchanged" file_has simul-stale agent-stale simul-break agent-break
rm -rf "$lock"

hold_lock
mkdir "$lock.break"
touch -t 200001010000 "$lock.break"
leave_dead_lock
check "spheres reports an ownerless break lock instead of taking it" agent_write agent-ownerless-break ownerless-break
check "spheres keeps the ownerless break lock" test -d "$lock.break"
rm -rf "$lock" "$lock.break"

sleep 30 &
live=$!
check "shell publishes an owner under a different locale and timezone" \
  env LC_ALL=en_US.UTF-8 TZ=Asia/Tokyo sh "$script" --lock "$lock" "$live" 100
stamp=$(<"$lock/start")
check "Bun still recognizes the same live owner" env LC_ALL=C TZ=America/New_York \
  bun "$tmp/write.ts" "$writer" "$link" different-locale busy
check "the locale does not change the recorded owner" test "$(<"$lock/pid"):$(<"$lock/start")" = "$live:$stamp"
leave_dead_lock
check "the other locale can reclaim a dead owner" agent_write new-locale write
check "the locale check leaves no debris" no_debris

until_exists() {
  local deadline=$((SECONDS + 60))
  until [[ -e $1 ]]; do
    ((SECONDS < deadline)) || return 1
    sleep 0.02
  done
}

paused_publication() (
  local gate=$tmp/paused-publication candidate=$dir/.spheres.json.paused.tmp
  local early owner_pid owner_start status=0
  mkdir "$gate"
  seed
  prepare paused "$gate/before" "$candidate"
  trap 'touch "$gate/publish" "$gate/finish"; wait' EXIT
  SIMUL_SPHERES_LOCK_TEST_GATE=$gate sh "$script" "$reg" "$lock" "$candidate" present <"$gate/before" >"$gate/result" &
  early=$!
  until_exists "$gate/staged" || return 1
  local staged
  staged=$(<"$gate/staged")
  [[ ! -e $lock && -s $staged/pid && -s $staged/start ]] || return 1
  touch -t 200001010000 "$staged"
  agent_write owner hold "$gate" &
  local holder=$!
  until_exists "$gate/held" || return 1
  owner_pid=$(<"$lock/pid")
  owner_start=$(<"$lock/start")
  touch "$gate/publish"
  wait "$early" || status=$?
  [[ $status == 3 && $(<"$gate/result") == "$owner_pid" && $(<"$lock/pid") == "$owner_pid" &&
    -n $owner_start && $(<"$lock/start") == "$owner_start" ]] || return 1
  touch "$gate/finish"
  wait "$holder" && file_has owner && no_debris
)

check "a paused shell publisher cannot replace the Bun writer's live lock" paused_publication

simul_write() {
  local name=$1 gate=$2 before=$2/$1.before candidate=$dir/.spheres.json.$1.tmp
  local status deadline
  # All Simul writers prepare against the same file before either side starts.
  prepare "$name" "$before" "$candidate" || return 1
  touch "$gate/$name.ready" || return 1
  until_exists "$gate/start" || return 1
  deadline=$((SECONDS + 60))
  while true; do
    status=0
    sh "$script" "$link" "$link.lock" "$candidate" present <"$before" || status=$?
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
  check "round $round: all 16 changes survive in one version 2 spheres file" race "$round"
  check "round $round: link intact; no lock or temp file" no_debris
done
