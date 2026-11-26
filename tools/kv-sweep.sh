#!/bin/bash
# Removes kv keys of Simul from a kv.json that Tern may be writing at the
# same moment, without its UI. Dry run by default: it prints the keys it would
# remove and their sizes. With --apply it backs the file up once, builds the
# new file with jq from the current one (only the named keys go), and moves it
# into place only if the file's hash and mtime did not change meanwhile (else it
# tries again, up to 5 times), keeping the file's mode. Every VM reads kv.json
# again when it changes on disk. The recipe is runtime.md "kv and settings".
#
# Only keys no running code writes are safe to remove this way (a writer that
# does not read kv again before it writes would put a key back, or lose the
# change):
#   --old          the 0.13 keys: roster, roster_action, roster_handled
#   --stale-lists  every roster list whose pane is not in roster_blocks (panes
#                  or excess): the legacy roster_v2:<pane> and the store
#                  pointer store_v1:roster_v2:<pane> (a closed roster's list;
#                  before 0.49 nothing removed them, and lib/store.luau kept a
#                  deleted list's pointer and slot files until it reclaimed
#                  them; this catches what a window closed too soon left)
#   KEY...         any other key, by name
#
# A store_v1:roster_v2:<pane> pointer goes with its slot files next to the
# kv.json, store-roster_v2%3a<pane>-A.json and -B.json: listed in the dry run,
# removed with --apply once the new kv.json is in place, except a file that a
# key left in it still points at.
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
    -h|--help) sed -n '2,28p' "$0"; exit 0 ;;
    -*) echo "kv-sweep: unknown option $1" >&2; exit 2 ;;
    *) keys+=("$1") ;;
  esac
  shift
done

command -v jq >/dev/null 2>&1 || { echo "kv-sweep: jq is required" >&2; exit 2; }
[ -f "$file" ] || { echo "kv-sweep: no such file: $file" >&2; exit 2; }
jq -e 'type == "object"' "$file" >/dev/null || { echo "kv-sweep: $file is not a JSON object" >&2; exit 2; }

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
  ' "$file")
fi
if [ ${#keys[@]} -eq 0 ]; then
  echo "kv-sweep: no keys named (see --help)" >&2
  exit 2
fi

# The named keys the file holds, with their encoded sizes.
present=()
for key in "${keys[@]}"; do
  if jq -e --arg k "$key" 'has($k)' "$file" >/dev/null; then
    present+=("$key")
    size=$(jq -c --arg k "$key" '.[$k]' "$file" | wc -c | tr -d ' ')
    printf '%s\t%s bytes\n' "$key" "$size"
  fi
done
# The slot files of the store pointers named (lib/store.luau `filename`: the
# key's `:` is `%3a`).
dir=$(dirname "$file")
slots=()
for key in ${present[@]+"${present[@]}"}; do
  pane=${key#store_v1:roster_v2:}
  [ "$pane" != "$key" ] && [[ $pane =~ ^[0-9]+$ ]] || continue
  for slot in A B; do
    name="store-roster_v2%3a$pane-$slot.json"
    if [ -f "$dir/$name" ]; then
      slots+=("$name")
      printf '%s\t%s bytes (slot file)\n' "$name" "$(wc -c <"$dir/$name" | tr -d ' ')"
    fi
  done
done
total=$(wc -c <"$file" | tr -d ' ')
if [ ${#present[@]} -eq 0 ]; then
  echo "kv-sweep: none of these keys is in $file ($total bytes)"
  exit 0
fi
if [ "$apply" != 1 ]; then
  echo "kv-sweep: dry run; $file is $total bytes; --apply removes the ${#present[@]} keys and ${#slots[@]} slot files above"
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

case $(uname) in
  Darwin) mode() { stat -f %Lp "$1"; }; stamp() { stat -f %m "$1"; } ;;
  *) mode() { stat -c %a "$1"; }; stamp() { stat -c %Y "$1"; } ;;
esac
digest() { shasum -a 256 "$1" | cut -d' ' -f1; }

backup="$file.bak-$(date +%Y%m%d-%H%M%S)"
cp -p "$file" "$backup"
echo "kv-sweep: backup $backup"

for try in 1 2 3 4 5; do
  before_hash=$(digest "$file")
  before_stamp=$(stamp "$file")
  file_mode=$(mode "$file")
  tmp=$(mktemp "$dir/.kv-sweep.XXXXXX")
  if ! jq 'reduce $ARGS.positional[] as $k (.; del(.[$k]))' "$file" --args "${present[@]}" >"$tmp"; then
    rm -f "$tmp"
    echo "kv-sweep: jq failed; nothing changed" >&2
    exit 1
  fi
  if ! jq -e 'type == "object"' "$tmp" >/dev/null; then
    rm -f "$tmp"
    echo "kv-sweep: the new file is not a JSON object; nothing changed" >&2
    exit 1
  fi
  chmod "$file_mode" "$tmp"
  if [ "$(digest "$file")" = "$before_hash" ] && [ "$(stamp "$file")" = "$before_stamp" ]; then
    mv -f "$tmp" "$file"
    echo "kv-sweep: removed ${#present[@]} keys; $total -> $(wc -c <"$file" | tr -d ' ') bytes"
    remove_slots
    exit 0
  fi
  rm -f "$tmp"
  echo "kv-sweep: $file changed while the new one was built; try $try of 5" >&2
  sleep 0.2
done
echo "kv-sweep: the file kept changing; nothing changed (backup $backup)" >&2
exit 1
