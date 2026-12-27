#!/bin/bash
# Runs the past sessions' shell script (lib/past.luau) on session folders in a
# temporary directory: newest first by modification time, the live files left
# out by base name, at most `keep` sessions per folder, only `*.jsonl` files at
# the folder's top (not subagents' files in subfolders), the head cut at the
# byte cap, a path with a space, and a folder that does not exist. Exits
# non-zero when a check fails. Synthetic lines only.
set -u
cd "$(dirname "$0")/.." || exit 1

tmp=$(mktemp -d) || exit 1
trap 'rm -rf "$tmp"' EXIT
script=$(luau tests/helpers/past_script.luau) || { echo "FAIL cannot print the past script"; exit 1; }
[ -n "$script" ] || { echo "FAIL the past script is empty"; exit 1; }

failures=0
check() {
	if eval "$2"; then
		echo "ok   $1"
	else
		echo "FAIL $1"
		failures=$((failures + 1))
	fi
}

title() { printf '{"type":"title","v":1,"title":"%s","pad":"   "}\n{"type":"session","version":3,"id":"x","cwd":"/w"}\n' "$1"; }

a="$tmp/sessions/-@dev-a"
b="$tmp/sessions/-@dev-b c"
mkdir -p "$a/2026-10-03T00-00-00-000Z_s3" "$b"
title "first" > "$a/2026-10-01T00-00-00-000Z_s1.jsonl"
title "second" > "$a/2026-10-02T00-00-00-000Z_s2.jsonl"
title "third, live" > "$a/2026-10-03T00-00-00-000Z_s3.jsonl"
title "fourth" > "$a/2026-10-04T00-00-00-000Z_s4.jsonl"
title "a subagent" > "$a/2026-10-03T00-00-00-000Z_s3/0-Task.jsonl"
printf 'not a session\n' > "$a/notes.txt"
printf '{"type":"title","v":1,"title":"long","pad":"%s"}\n' "$(printf '%*s' 9000 '')" > "$b/2026-10-05T00-00-00-000Z_s5.jsonl"
# Modification times out of name order: s2 newest, then s4, s3, s1.
touch -t 202610010000 "$a/2026-10-01T00-00-00-000Z_s1.jsonl"
touch -t 202610030000 "$a/2026-10-03T00-00-00-000Z_s3.jsonl"
touch -t 202610040000 "$a/2026-10-04T00-00-00-000Z_s4.jsonl"
touch -t 202610050000 "$a/2026-10-02T00-00-00-000Z_s2.jsonl"

# The system's name as tern.runtime.os gives it: it picks stat's flags.
case "$(uname)" in Darwin) os=macos ;; *) os=linux ;; esac
run() { printf '%s' "$1" | sh -c "$script" sh "$2" "$3" "$os" "$a" "$b" "$tmp/sessions/-@dev-missing" > "$tmp/out"; }
files() { grep '^@@@ file ' "$tmp/out" | cut -d' ' -f4-; }

run "2026-10-03T00-00-00-000Z_s3.jsonl" 10 4096
check "folders in the order given, each with its marker" '[ "$(grep -c "^@@@ dir " "$tmp/out")" = 3 ]'
check "newest first by modification time, the live file left out" '[ "$(files | sed "s|.*_||" | tr "\n" " ")" = "s2.jsonl s4.jsonl s1.jsonl s5.jsonl " ]'
check "no subagent file, no other file" '! grep -q "0-Task\|notes.txt" "$tmp/out"'
check "the mtime is epoch seconds" '[ "$(grep "_s4.jsonl" "$tmp/out" | cut -d" " -f3)" = "$(stat -c %Y "$a/2026-10-04T00-00-00-000Z_s4.jsonl" 2>/dev/null || stat -f %m "$a/2026-10-04T00-00-00-000Z_s4.jsonl")" ]'
check "a folder with a space in its path" 'grep -q "^@@@ file [0-9]* $b/2026-10-05T00-00-00-000Z_s5.jsonl$" "$tmp/out"'
check "each session prints its first lines" 'grep -q "\"title\":\"fourth\"" "$tmp/out" && grep -q "\"type\":\"session\"" "$tmp/out"'
check "a missing folder prints its marker and nothing else" 'grep -q "^@@@ dir $tmp/sessions/-@dev-missing$" "$tmp/out" && [ "$(tail -n 1 "$tmp/out")" = "@@@ dir $tmp/sessions/-@dev-missing" ]'

run "" 2 4096
check "at most keep sessions per folder" '[ "$(files | sed "s|.*_||" | tr "\n" " ")" = "s2.jsonl s4.jsonl s5.jsonl " ]'
check "with nothing live, the live file counts" '! grep -q "_s3.jsonl" "$tmp/out"'

run "" 10 100
long=$(awk '/_s5.jsonl$/ { getline; print length($0) }' "$tmp/out")
check "the head is cut at the byte cap" '[ "$long" = 100 ]'

run "2026-10-01T00-00-00-000Z_s1.jsonl
2026-10-02T00-00-00-000Z_s2.jsonl
2026-10-04T00-00-00-000Z_s4.jsonl" 10 4096
check "several live files, one per line on stdin" '[ "$(files | sed "s|.*_||" | tr "\n" " ")" = "s3.jsonl s5.jsonl " ]'

# Inject a directory read error without depending on permission bits or uid.
printf '' | sh -c 'ls() { if [ "$3" = "$bad" ]; then return 1; fi; command ls "$@"; }
bad=$4
'"$script" sh 10 4096 "$os" "$a" "$b" > "$tmp/out"
check "one listing failure identifies only that folder and still lists its neighbor" \
	'[ "$(sed -n "2p" "$tmp/out")" = "@@@ failed" ] && [ "$(grep -c "^@@@ failed" "$tmp/out")" = 1 ] && [ "$(files)" = "$b/2026-10-05T00-00-00-000Z_s5.jsonl" ]'
printf '' | sh -c 'head() { case "$4" in *_s4.jsonl) return 1 ;; esac; command head "$@"; }
'"$script" sh 10 4096 "$os" "$a" "$b" > "$tmp/out"
check "a failed header read marks its folder incomplete and the next folder still answers" \
	'grep -q "^@@@ failed$" "$tmp/out" && grep -q "\"title\":\"long\"" "$tmp/out"'

# A folder of 400 sessions reads only the ten selected headers.
many="$tmp/sessions/-@dev-many"
mkdir -p "$many"
for i in $(seq 1 400); do title "s$i" > "$many/2026-10-01T00-00-00-000Z_m$i.jsonl"; done
printf '' | READ_SCOPE="$many/" READ_WORK="$tmp/read-work" /bin/sh -c '. ./tests/helpers/byte-reads.sh
'"$script" sh 10 4096 "$os" "$many" > "$tmp/out"
check "400 sessions: 10 listed" '[ "$(grep -c "^@@@ file " "$tmp/out")" = 10 ]'
check "400 sessions: only the 10 selected headers are read" 'awk "{ n++; bytes += \$1 } END { exit !(n == 10 && bytes <= 10 * 4096) }" "$tmp/read-work"'

if [ "$failures" -gt 0 ]; then
	echo "$failures failed"
	exit 1
fi
echo "all passed"
