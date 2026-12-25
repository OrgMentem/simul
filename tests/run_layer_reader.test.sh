#!/bin/bash
# The run layer's reader (lib/run_layer.luau READER) on real folders: names,
# byte counts, lock files without content, a folder that is gone, and one that
# hangs under the time limit (lib/deadline.luau).
set -euo pipefail
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
fail() { echo "FAIL $1"; exit 1; }

reader=$(luau tests/helpers/print_reader.luau -a reader)
wrapper=$(luau tests/helpers/print_reader.luau -a wrapper)

mkdir -p "$tmp/a b/docs" "$tmp/slow"
printf '{"name":"é"}' > "$tmp/a b/package.json"
printf 'lock' > "$tmp/a b/yarn.lock"
printf 'zensical\n\n' > "$tmp/a b/docs/requirements.txt"
printf 'x' > "$tmp/slow/justfile"

want=$'f 10 docs/requirements.txt\nzensical\n\nf 13 package.json\n{"name":"é"}f 0 yarn.lock\ne\ne'
got=$(/bin/sh -c "$reader" sh "$tmp/a b" "$tmp/gone")
[ "$got" = "$want" ] || fail "the reader's output: $got"
echo "ok   the reader gives each file with its bytes, and an end for each folder"

# `head` hangs in one folder.
mkdir "$tmp/bin"
printf '#!/bin/sh\ncase "$3" in *slow*) exec sleep 300;; esac\nexec /usr/bin/head "$@"\n' > "$tmp/bin/head"
chmod +x "$tmp/bin/head"
status=0
start=$SECONDS
got=$(PATH="$tmp/bin:$PATH" /usr/bin/perl -e "$wrapper" 6000 /bin/sh -c "$reader" sh "$tmp/a b" "$tmp/slow" "$tmp/gone") || status=$?
[ "$status" = 211 ] || fail "the limit's status: $status"
[ $((SECONDS - start)) -lt 120 ] || fail "the limit held: $((SECONDS - start)) s"
[ "$got" = "${want%$'\ne'}" ] || fail "what was read before the hang: $got"
echo "ok   a folder that hangs costs the limit, and the folders before it are read"
