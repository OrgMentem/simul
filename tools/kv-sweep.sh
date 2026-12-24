#!/bin/bash
# Removes kv keys of Simul from a kv.json, without Tern's UI. Dry run by
# default: it prints the keys it would remove and their sizes. With --apply it
# takes a snapshot of the file, chooses the keys from it (a stale list is a
# roster not open in that snapshot), backs it up, builds the new file with jq,
# and moves it into place only if the file's hash and mtime still match the
# snapshot (else it chooses again from a new one, up to 5 times), keeping the
# file's mode. Tern rewrites the whole file from its own copy, so --apply is
# refused while Tern runs on that file (quit Tern first) or when `ps` fails. The recipe is
# runtime.md "kv and settings".
#
# Only keys no running code writes are safe to remove this way (a writer that
# does not read kv again before it writes would put a key back, or lose the
# change):
#   --old          the 0.13 keys: roster, roster_action, roster_handled
#   --stale-lists  every roster list whose pane is not in roster_blocks (panes
#                  or excess): the legacy roster_v2:<pane> and the store
#                  pointer store_v1:roster_v2:<pane> (a closed roster's list;
#                  before 0.49 nothing removed them, and lib/store.luau keeps
#                  a deleted list's pointer and its tombstone file; this
#                  catches those and what a window closed too soon left)
#   KEY...         any other key, by name
#
# A store_v1:roster_v2:<pane> pointer goes with its slot files next to the
# kv.json, store-roster_v2%3a<pane>-A.json and -B.json: listed in the dry run,
# removed with --apply once the new kv.json is in place, except a file that a
# key left in it still points at. Before anything changes, --apply copies those
# slot files into `<backup>.slots/`, next to the file's own backup
# (`<file>.bak-<time>.<random>`: no sweep reuses a name), and prints the
# command that puts both back (the slot files first); a slot file that
# cannot be saved stops it with nothing changed.
#
# Usage: tools/kv-sweep.sh [--apply] [--file KV_JSON] [--old] [--stale-lists] [KEY...]
# The file defaults to $SIMUL_KV, else the live Tern's simul kv.json.
set -euo pipefail

apply=0
file=${SIMUL_KV:-"$HOME/Library/Application Support/Tern/plugin-data/simul/kv.json"}
old=0
stale=0
keys=()
while [ $# -gt 0 ]; do
  case $1 in
    --apply) apply=1 ;;
    --file) file=$2; shift ;;
    --old) old=1 ;;
    --stale-lists) stale=1 ;;
    -h|--help) sed -n '2,34p' "$0"; exit 0 ;;
    -*) echo "kv-sweep: unknown option $1" >&2; exit 2 ;;
    *) keys+=("$1") ;;
  esac
  shift
done

command -v jq >/dev/null 2>&1 || { echo "kv-sweep: jq is required" >&2; exit 2; }
[ -f "$file" ] || { echo "kv-sweep: no such file: $file" >&2; exit 2; }
# The absolute physical path, used from here on: the Tern check below reads the
# folder that holds `plugin-data/`, which a relative path (run from that folder)
# does not name.
file=$(cd "$(dirname "$file")" && pwd -P)/$(basename "$file")
jq -e 'type == "object"' "$file" >/dev/null || { echo "kv-sweep: $file is not a JSON object" >&2; exit 2; }

# What to remove is chosen from one snapshot of the file, the same one whose
# hash the final move checks (a roster that registers meanwhile changes the
# file, and the next try chooses again): `explicit` are the keys named on the
# command line, `keys` all the keys chosen, `present` those the snapshot holds,
# `slots` the slot files of the store pointers among them.
explicit=(${keys[@]+"${keys[@]}"})
dir=$(dirname "$file")
snap=
tmp=
trap 'rm -f "$snap" "$tmp"' EXIT

case $(uname) in
  Darwin) mode() { stat -f %Lp "$1"; }; stamp() { stat -f %m "$1"; } ;;
  *) mode() { stat -c %a "$1"; }; stamp() { stat -c %Y "$1"; } ;;
esac
digest() { shasum -a 256 "$1" | cut -d' ' -f1; }

# `choose SNAPSHOT SHOW`: sets keys, present and slots; with SHOW 1 it lists
# them with their sizes (the slot files of the store pointers, lib/store.luau
# `filename`: the key's `:` is `%3a`).
choose() {
  local from=$1 show=$2 key pane slot name
  keys=(${explicit[@]+"${explicit[@]}"})
  if [ "$old" = 1 ]; then
    keys+=(roster roster_action roster_handled)
  fi
  if [ "$stale" = 1 ]; then
    while IFS= read -r key; do
      [ -n "$key" ] && keys+=("$key")
    done < <(jq -r '
      ((.roster_blocks.panes // []) + (.roster_blocks.excess // []) | map(tostring)) as $open
      | keys[]
      | select(startswith("roster_v2:") or startswith("store_v1:roster_v2:"))
      | select((ltrimstr("store_v1:") | ltrimstr("roster_v2:")) as $p | ($open | index($p)) == null)
    ' "$from")
  fi
  present=()
  slots=()
  [ ${#keys[@]} -gt 0 ] || return 0
  for key in "${keys[@]}"; do
    if jq -e --arg k "$key" 'has($k)' "$from" >/dev/null; then
      present+=("$key")
      [ "$show" != 1 ] || printf '%s\t%s bytes\n' "$key" "$(jq -c --arg k "$key" '.[$k]' "$from" | wc -c | tr -d ' ')"
    fi
  done
  for key in ${present[@]+"${present[@]}"}; do
    pane=${key#store_v1:roster_v2:}
    [ "$pane" != "$key" ] && [[ $pane =~ ^[0-9]+$ ]] || continue
    for slot in A B; do
      name="store-roster_v2%3a$pane-$slot.json"
      if [ -f "$dir/$name" ]; then
        slots+=("$name")
        [ "$show" != 1 ] || printf '%s\t%s bytes (slot file)\n' "$name" "$(wc -c <"$dir/$name" | tr -d ' ')"
      fi
    done
  done
}

# A copy of the file that is whole: its hash before and after the copy match.
# Sets snap, before_hash, before_stamp and file_mode.
take_snapshot() {
  rm -f "$snap"
  snap=$(mktemp "${TMPDIR:-/tmp}/kv-sweep-snap.XXXXXX")
  before_hash=$(digest "$file")
  before_stamp=$(stamp "$file")
  file_mode=$(mode "$file")
  # `cp -p`: the snapshot, and the backup made from it, keep the file's mode
  # and times, not the private mode of the temporary file.
  cp -p "$file" "$snap"
  [ "$(digest "$snap")" = "$before_hash" ]
}

# The keys can only be named once the snapshot is: an empty choice is an error.
if [ "$old" != 1 ] && [ "$stale" != 1 ] && [ ${#explicit[@]} -eq 0 ]; then
  echo "kv-sweep: no keys named (see --help)" >&2
  exit 2
fi

if [ "$apply" != 1 ]; then
  take_snapshot || { echo "kv-sweep: $file changed while it was read; run again" >&2; exit 1; }
  choose "$snap" 1
  total=$(wc -c <"$snap" | tr -d ' ')
  if [ ${#keys[@]} -eq 0 ]; then
    echo "kv-sweep: no keys named (see --help)" >&2
    exit 2
  fi
  if [ ${#present[@]} -eq 0 ]; then
    echo "kv-sweep: none of these keys is in $file ($total bytes)"
    exit 0
  fi
  echo "kv-sweep: dry run; $file is $total bytes; --apply backs up the file and those slot files, then removes the ${#present[@]} keys and ${#slots[@]} slot files above"
  exit 0
fi

# Each slot file no key left in the new kv.json points at.
remove_slots() {
  local name removed=0
  for name in ${slots[@]+"${slots[@]}"}; do
    if jq -e --arg f "$name" 'any(.[]; type == "object" and .file == $f)' "$file" >/dev/null; then
      echo "kv-sweep: kept $name: a key still points at it"
    elif rm -f "$dir/$name"; then
      removed=$((removed + 1))
    fi
  done
  [ ${#slots[@]} -eq 0 ] || echo "kv-sweep: removed $removed of ${#slots[@]} slot files"
}

# Tern (its daemon and its app) rewrites the whole file from its own copy, so a
# roster that registers between the last check and the move would be lost. An
# apply on the file of a running Tern is refused. The daemon of an instance
# runs with its socket under the folder that holds `plugin-data/`; a file
# outside such a folder (a copy, a sandbox's) has no live Tern to wait for.
tern_root=${file%%/plugin-data/*}
if [ "$tern_root" != "$file" ]; then
  # `ps`, not `pgrep`: pgrep leaves out the processes above it, and a sweep run
  # from a Tern pane has the daemon above it.
  procs=$(ps -axo args= 2>/dev/null) || { echo "kv-sweep: cannot list processes, so Tern may be running; nothing changed" >&2; exit 1; }
  case $procs in
    *"tern daemon --socket $tern_root/"*)
      echo "kv-sweep: Tern is running on $tern_root; quit Tern first, then run --apply again (a roster that registers during the sweep would be lost)" >&2
      exit 1 ;;
  esac
fi

# A backup name no other sweep has (`mktemp`: the second of the time and a
# random part), so two sweeps in one second keep both: neither overwrites the
# other's kv.json copy, and each has its own slot folder.
backup=$(mktemp "$file.bak-$(date +%Y%m%d-%H%M%S).XXXXXX")
slot_backup="$backup.slots"

for try in 1 2 3 4 5; do
  if ! take_snapshot; then
    echo "kv-sweep: $file changed while it was read; try $try of 5" >&2
    sleep 0.2
    continue
  fi
  choose "$snap" 1
  total=$(wc -c <"$snap" | tr -d ' ')
  if [ ${#keys[@]} -eq 0 ]; then
    rm -rf "$backup" "$slot_backup"
    echo "kv-sweep: no keys named (see --help)" >&2
    exit 2
  fi
  if [ ${#present[@]} -eq 0 ]; then
    rm -rf "$backup" "$slot_backup"
    echo "kv-sweep: none of these keys is in $file ($total bytes)"
    exit 0
  fi
  # The file, and the slot files the sweep may remove, go to the backup before
  # anything changes: the old kv.json is of no use without the files its
  # pointers select. A slot file that cannot be saved stops the sweep with
  # nothing changed. The slot folder is made again each try, so it holds only
  # what the choice of this try removes.
  cp -p "$snap" "$backup"
  rm -rf "$slot_backup"
  if [ ${#slots[@]} -gt 0 ]; then
    mkdir "$slot_backup"
    for name in "${slots[@]}"; do
      cp -p "$dir/$name" "$slot_backup/$name" || { echo "kv-sweep: cannot back up $name; nothing changed" >&2; exit 1; }
    done
  fi
  tmp=$(mktemp "$dir/.kv-sweep.XXXXXX")
  if ! jq 'reduce $ARGS.positional[] as $k (.; del(.[$k]))' "$snap" --args "${present[@]}" >"$tmp"; then
    echo "kv-sweep: jq failed; nothing changed" >&2
    exit 1
  fi
  if ! jq -e 'type == "object"' "$tmp" >/dev/null; then
    echo "kv-sweep: the new file is not a JSON object; nothing changed" >&2
    exit 1
  fi
  chmod "$file_mode" "$tmp"
  if [ "$(digest "$file")" = "$before_hash" ] && [ "$(stamp "$file")" = "$before_stamp" ]; then
    echo "kv-sweep: backup $backup"
    if [ ${#slots[@]} -gt 0 ]; then
      echo "kv-sweep: backup of ${#slots[@]} slot files $slot_backup"
      printf 'kv-sweep: to undo: cp -p %q/* %q/ && cp -p %q %q\n' "$slot_backup" "$dir" "$backup" "$file"
    else
      printf 'kv-sweep: to undo: cp -p %q %q\n' "$backup" "$file"
    fi
    mv -f "$tmp" "$file"
    tmp=
    echo "kv-sweep: removed ${#present[@]} keys; $total -> $(wc -c <"$file" | tr -d ' ') bytes"
    remove_slots
    exit 0
  fi
  echo "kv-sweep: $file changed while the new one was built; try $try of 5" >&2
  rm -f "$tmp"
  tmp=
  sleep 0.2
done
echo "kv-sweep: the file kept changing; nothing changed (backup $backup)" >&2
exit 1
