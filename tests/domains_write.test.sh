#!/bin/bash
# tools/domains-write.sh, the lock and rename of the agent-domains registry
# (CONTRACT.md §5), on a temp registry: a free lock, a lock held by a live
# pid (refused after about 2 s, exit 3, the file unchanged), a lock whose pid
# is dead (removed, the write goes through), a file another program changed
# after Radar's read (exit 4, nothing written), no file yet, and the vendored
# fixtures' wrapper. XDG_CONFIG_HOME and XDG_STATE_HOME point at the temp
# folder, and the real ~/.config/agent-domains/domains.json must be exactly
# as it was before (or still absent).
set -u
cd "$(dirname "$0")/.."
SCRIPT=$PWD/tools/domains-write.sh
fail=0
check() { if [ "$2" = 0 ]; then echo "ok   $1"; else echo "FAIL $1"; fail=1; fi; }

REAL=$HOME/.config/agent-domains/domains.json
real_state() { if [ -e "$REAL" ]; then stat -f '%i %m %z' "$REAL"; shasum "$REAL" | cut -d' ' -f1; else echo absent; fi; [ -e "$REAL.lock" ] && echo locked; true; }
before=$(real_state)

tmp=$(mktemp -d /tmp/ar-domains-test.XXXXXX)
trap 'rm -rf "$tmp"' EXIT
export XDG_CONFIG_HOME=$tmp/config XDG_STATE_HOME=$tmp/state
dir=$XDG_CONFIG_HOME/agent-domains
reg=$dir/domains.json
lock=$reg.lock
mkdir -p "$dir"

newtmp() { t=$dir/.domains.json.test-$RANDOM.tmp; printf '%s\n' "$1" >"$t"; echo "$t"; }

# No file yet: created.
t=$(newtmp '{"v":1}')
sh "$SCRIPT" "$reg" "$lock" "$t" absent </dev/null
check "no file: the write creates it" $([ $? = 0 ] && [ "$(cat "$reg")" = '{"v":1}' ] && echo 0 || echo 1)
check "the lock is gone after a write" $([ ! -e "$lock" ] && echo 0 || echo 1)
check "the temp file is gone after a write" $([ ! -e "$t" ] && echo 0 || echo 1)

# The file read matches: replaced.
t=$(newtmp '{"v":2}')
sh "$SCRIPT" "$reg" "$lock" "$t" present <"$reg"
check "the text read still there: replaced" $([ $? = 0 ] && [ "$(cat "$reg")" = '{"v":2}' ] && echo 0 || echo 1)

# Another program changed it after the read: exit 4, nothing written.
t=$(newtmp '{"v":3}')
printf '%s\n' '{"v":2,"other":true}' >"$tmp/seen-by-other"
cp "$tmp/seen-by-other" "$reg"
printf '%s\n' '{"v":2}' | sh "$SCRIPT" "$reg" "$lock" "$t" present
rc=$?
check "changed since the read: exit 4" $([ $rc = 4 ] && echo 0 || echo 1)
check "changed since the read: the other program's text stays" $(cmp -s "$reg" "$tmp/seen-by-other" && echo 0 || echo 1)
check "changed since the read: no temp file, no lock left" $([ ! -e "$t" ] && [ ! -e "$lock" ] && echo 0 || echo 1)

# The lock is removed once per run, by its own writer: a second removal could
# delete the lock another writer took after the first (review of 29c966b).
t=$(newtmp '{"v":3}')
removals=$(printf '%s\n' '{"v":2}' | sh -x "$SCRIPT" "$reg" "$lock" "$t" present 2>&1 | grep -c "rm -rf $lock\$")
check "changed since the read: the lock is removed exactly once ($removals)" $([ "$removals" = 1 ] && echo 0 || echo 1)
cp "$reg" "$tmp/now"
t=$(newtmp '{"v":2}')
removals=$(sh -x "$SCRIPT" "$reg" "$lock" "$t" present <"$tmp/now" 2>&1 | grep -c "rm -rf $lock\$")
check "a write: the lock is removed exactly once ($removals)" $([ "$removals" = 1 ] && echo 0 || echo 1)
cp "$tmp/seen-by-other" "$reg"

# A file appeared where Radar saw none: exit 4.
t=$(newtmp '{"v":4}')
sh "$SCRIPT" "$reg" "$lock" "$t" absent </dev/null
check "a file appeared after a read of none: exit 4" $([ $? = 4 ] && echo 0 || echo 1)

# A lock held by a live pid: refused after about 2 s, its pid printed.
sleep 30 &
live=$!
mkdir "$lock" && echo "$live" >"$lock/pid"
t=$(newtmp '{"v":5}')
start=$(date +%s)
out=$(sh "$SCRIPT" "$reg" "$lock" "$t" present <"$reg")
rc=$?
took=$(($(date +%s) - start))
check "a live lock: exit 3" $([ $rc = 3 ] && echo 0 || echo 1)
check "a live lock: the holder's pid is printed" $([ "$out" = "$live" ] && echo 0 || echo 1)
check "a live lock: it tried for about 2 s ($took s)" $([ "$took" -ge 1 ] && [ "$took" -le 5 ] && echo 0 || echo 1)
check "a live lock: still there, untouched" $([ "$(cat "$lock/pid")" = "$live" ] && echo 0 || echo 1)
check "a live lock: the file is unchanged" $(cmp -s "$reg" "$tmp/seen-by-other" && echo 0 || echo 1)
kill "$live" 2>/dev/null
wait "$live" 2>/dev/null

# The same lock now that its pid is dead: removed, the write goes through.
t=$(newtmp '{"v":6}')
sh "$SCRIPT" "$reg" "$lock" "$t" present <"$reg"
check "a dead pid's lock is removed and the write goes through" $([ $? = 0 ] && [ "$(cat "$reg")" = '{"v":6}' ] && [ ! -e "$lock" ] && [ ! -e "$lock.break" ] && echo 0 || echo 1)

# A lock with no pid file (another writer between mkdir and its pid): waited on, never removed.
mkdir "$lock"
t=$(newtmp '{"v":7}')
sh "$SCRIPT" "$reg" "$lock" "$t" present <"$reg" >/dev/null
check "a lock with no pid yet: refused, not removed" $([ $? = 3 ] && [ -d "$lock" ] && echo 0 || echo 1)
rmdir "$lock"

# Two writers that read the same text: one writes, the other gets exit 4 (Radar then reads again).
printf '%s\n' '{"v":8}' >"$reg"
cp "$reg" "$tmp/v8"
t1=$(newtmp '{"v":"a"}'); t2=$(newtmp '{"v":"b"}')
sh "$SCRIPT" "$reg" "$lock" "$t1" present <"$tmp/v8" & p1=$!
sh "$SCRIPT" "$reg" "$lock" "$t2" present <"$tmp/v8" & p2=$!
wait $p1; r1=$?; wait $p2; r2=$?
check "two writers on the same read: one writes, the other is told the file changed ($r1 $r2)" $( { [ $r1 = 0 ] && [ $r2 = 4 ]; } || { [ $r1 = 4 ] && [ $r2 = 0 ]; } && echo 0 || echo 1)

# The vendored fixtures: the Luau wrapper is the JSON files, byte for byte.
check "tests/fixtures/agent-domains/fixtures.luau matches the JSON files (run wrap.sh)" $(bash tests/fixtures/agent-domains/wrap.sh | cmp -s - tests/fixtures/agent-domains/fixtures.luau && echo 0 || echo 1)
repo=${AGENT_DOMAINS_REPO:-$HOME/@dev/agent-domains}
commit=$(cat tests/fixtures/agent-domains/CONTRACT_COMMIT)
if git -C "$repo" cat-file -e "$commit" 2>/dev/null; then
	same=0
	for f in which registry focus focus-modes focus-looks seed base; do
		git -C "$repo" show "$commit:fixtures/$f.json" | cmp -s - "tests/fixtures/agent-domains/$f.json" || same=1
	done
	check "the vendored fixtures are the contract's at $commit" $same
else
	echo "ok   (skipped: $repo has no commit $commit)"
fi

after=$(real_state)
check "the real ~/.config/agent-domains/domains.json is untouched ($before)" $([ "$before" = "$after" ] && echo 0 || echo 1)
exit $fail
