#!/bin/sh
# Agent Radar's write of the agent-domains registry (CONTRACT.md §5), run by
# lib/domains_file.luau through tern.process.run (tern.fs has no rename and
# no exclusive create). Radar has read the registry, changed only its own
# keys and written the new text to TMP (a file in the registry's folder);
# this script does the part that needs the lock:
#
#   1. mkdir LOCK (atomic) and write this shell's pid into LOCK/pid. A lock
#      that exists: try again for 2 s, then exit 3 and print its pid. Another
#      program's lock is removed only when its pid is dead (kill -0, then ps
#      for a pid of another user), never because of its age; the removal
#      goes through LOCK.break, so a writer that acts on an old reading never
#      removes a lock another writer took meanwhile (as the agent-domains CLI).
#   2. Under the lock, the registry must still be what Radar read: stdin holds
#      that text (MODE "present"), or MODE "absent" says there was no file.
#      Another program changed it: exit 4, and Radar reads and changes again.
#   3. mv -f TMP over REG (same folder: a rename), remove the lock, exit 0.
#
# Usage: domains-write.sh REG LOCK TMP present|absent   (stdin: the text read)
# Exit: 0 written; 3 held (stdout: the pid, or ?); 4 changed since the read;
# 1 anything else (stderr says what). TMP is gone after every exit but 0's
# rename.
PATH=/usr/bin:/bin
reg=$1 lock=$2 tmp=$3 mode=$4
held=

# The lock is removed in one place only, the EXIT trap, and only while its
# pid is this shell's: a second removal after the first could delete the lock
# another writer took in between.
fail() {
	rm -f "$tmp"
	[ -n "$2" ] && echo "$2"
	exit "$1"
}

release() {
	[ -n "$held" ] && [ "$(pid_in "$lock")" = "$$" ] && rm -rf "$lock"
	held=
}

pid_in() {
	p=$(cat "$1/pid" 2>/dev/null)
	case $p in '' | *[!0-9]*) echo ;; *) echo "$p" ;; esac
}

alive() {
	kill -0 "$1" 2>/dev/null || ps -p "$1" >/dev/null 2>&1
}

# Removes LOCK when its pid is still the dead one read before ($1).
break_stale() {
	if ! mkdir "$lock.break" 2>/dev/null; then
		h=$(pid_in "$lock.break")
		[ -n "$h" ] && ! alive "$h" && rm -rf "$lock.break"
		return 1
	fi
	echo $$ >"$lock.break/pid"
	r=1
	if [ "$(pid_in "$lock")" = "$1" ]; then
		rm -rf "$lock" && r=0
	fi
	rm -rf "$lock.break"
	return $r
}

[ -f "$tmp" ] || fail 1 "no temp file $tmp"
tries=0
while ! mkdir "$lock" 2>/dev/null; do
	[ -d "${reg%/*}" ] || fail 1 "no folder ${reg%/*}"
	p=$(pid_in "$lock")
	if [ -n "$p" ] && ! alive "$p" && break_stale "$p"; then
		continue
	fi
	tries=$((tries + 1))
	[ "$tries" -ge 20 ] && fail 3 "${p:-?}"
	sleep 0.1
done
echo $$ >"$lock/pid"
held=1
trap release EXIT
trap 'exit 1' HUP INT TERM

if [ "$mode" = absent ]; then
	[ -e "$reg" ] && fail 4 ""
else
	cmp -s - "$reg" || fail 4 ""
fi
mv -f "$tmp" "$reg" || fail 1 "could not rename $tmp over $reg"
exit 0
