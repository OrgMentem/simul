#!/bin/bash
# The reader of lib/mount_fs.luau on real files, and under the time limit
# (lib/deadline.luau) with a path that hangs: a stopped FIFO writer cannot
# stand in for one, because the reader opens plain files only, so SIGSTOP does.
set -euo pipefail
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'chmod -R u+rwx "$tmp"; rm -rf "$tmp"' EXIT
fail() { echo "FAIL $1"; exit 1; }
reader=$(luau tests/helpers/print_mount_reader.luau -a reader)
wrapper=$(luau tests/helpers/print_mount_reader.luau -a wrapper)

mkdir -p "$tmp/a b" "$tmp/shut"
printf 'gitdir: é\n\n' > "$tmp/a b/.git"
printf 'x' > "$tmp/shut/f"; printf 'secret' > "$tmp/a b/locked"
mkfifo "$tmp/fifo"; ln -s nowhere "$tmp/dangling"; ln -s "a b/.git" "$tmp/link"
chmod 0 "$tmp/shut" "$tmp/a b/locked"
got=$(/usr/bin/perl -e "$reader" -- "0:$tmp/a b/." "0:$tmp/a b/.git/." "1024:$tmp/a b/.git" "0:$tmp/a b/.git" "3:$tmp/a b/.git" "9:$tmp/fifo" "9:$tmp/dangling" "99:$tmp/link" "0:$tmp/shut/f" "99:$tmp/a b/locked" "9:$tmp/gone"; printf x)
size=$(stat -f %z "$tmp/a b" 2>/dev/null || stat -c %s "$tmp/a b")
want=$(printf 'd %s 0\n- 0 0\nf 12 12\ngitdir: é\n\nf 12 0\nf 12 0\no 0 0\n- 0 0\nf 12 12\ngitdir: é\n\n- 0 0\no 0 0\n- 0 0\nx' "$size")
[ "$got" = "$want" ] || fail "the reader's output: $(diff <(echo "$want") <(echo "$got"))"
echo "ok   the reader tells folders, files, links and what it may not open, and never opens a FIFO"

# The second path stops the process as a hanging file call does.
hang='BEGIN { *CORE::GLOBAL::stat = sub (;*) { kill "STOP", $$ if @_ && $_[0] =~ /hang/; @_ ? CORE::stat($_[0]) : CORE::stat($_) }; }'
status=0 start=$SECONDS
got=$(/usr/bin/perl -e "$wrapper" 1500 /usr/bin/perl -e "$hang $reader" -- "9:$tmp/gone" "9:$tmp/hang" "9:$tmp/gone") || status=$?
[ "$status" = 211 ] || fail "the limit's status: $status"
[ $((SECONDS - start)) -lt 6 ] || fail "the limit held: $((SECONDS - start)) s"
[ "$got" = "- 0 0" ] || fail "what was read before the hang: $got"
echo "ok   a path that hangs costs the limit, and the paths before it have their answer"
