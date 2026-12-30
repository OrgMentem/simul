#!/bin/bash
# Runs the script of lib/cut_off.luau on small session files: which sessions
# omp would go on with after a restart, by the rules of omp 19.9.
set -u
cd "$(dirname "$0")/.." || exit 1
tmp=$(mktemp -d) || exit 1
trap 'rm -rf "$tmp"' EXIT
script=$(luau tests/helpers/cut_off_script.luau) || exit 1
failures=0
check() {
	if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: got '$2', want '$3'"; failures=1; fi
}

# One entry a line. The minute of the hour is the entry's time.
at() { printf '"id":"x","parentId":"y","timestamp":"2026-01-02T03:%02d:00.000Z"' "$1"; }
start() { echo "{\"type\":\"custom\",$(at "$1"),\"customType\":\"session_activation\"}"; }
user() { echo "{\"type\":\"message\",$(at "$1"),\"message\":{\"role\":\"user\",\"content\":\"${2:-go}\"}}"; }
call() { echo "{\"type\":\"message\",$(at "$1"),\"message\":{\"role\":\"assistant\",\"content\":[{\"type\":\"toolCall\",\"id\":\"c$1\",\"name\":\"bash\",\"arguments\":{}}],\"stopReason\":\"${2:-toolUse}\"}}"; }
result() { echo "{\"type\":\"message\",$(at "$1"),\"message\":{\"role\":\"toolResult\",\"toolCallId\":\"c\",\"content\":[{\"type\":\"text\",\"text\":\"${2:-x}\"}]}}"; }
said() { echo "{\"type\":\"message\",$(at "$1"),\"message\":{\"role\":\"assistant\",\"content\":[{\"type\":\"text\",\"text\":\"${3:-done}\"}],\"stopReason\":\"${2:-stop}\"}}"; }
note() { echo "{\"type\":\"custom_message\",$(at "$1"),\"customType\":\"$2\",\"content\":\"x\"}"; }
snapshot() { echo "{\"type\":\"message\",$(at "$1"),\"message\":{\"role\":\"custom\",\"customType\":\"eval-state-context\",\"content\":\"x\"}}"; }
left() { echo "{\"type\":\"custom\",$(at "$1"),\"customType\":\"session_exit\",\"data\":{\"reason\":\"r\",\"kind\":\"$2\",\"recordedAt\":\"z\"}}"; }
resumed() { echo "{\"type\":\"message\",$(at "$1"),\"message\":{\"role\":\"assistant\",\"content\":[],\"stopReason\":\"aborted\",\"errorMessage\":\"Previous OMP process exited before completing the turn.\"$2}}"; }

# Gives each entry on stdin an id of its own, and the one before it as parent.
chain() { perl -pe 's/"id":"x","parentId":"y"/sprintf q("id":"n%d","parentId":"n%d"), $., $. - 1/e'; }
# judge NAME: the script's words on the session on stdin, less pane and time.
judge() {
	chain >"$tmp/$1.jsonl"
	/usr/bin/perl -e "$script" -- 7 "$tmp/$1.jsonl" | sed -E 's/^7\t([0-9]+\t)?//' | tr '\t' ' '
}

check "a turn that ended" "$({ start 1; user 2; call 3; result 4; said 5; } | judge a)" "0 0"
check "a call with no result" "$({ start 1; user 2; call 3; } | judge a)" "1 0"
check "a result with no answer" "$({ start 1; user 2; call 3; result 4; } | judge a)" "1 0"
check "a prompt with no answer" "$({ start 1; user 2; said 3; user 4; } | judge a)" "1 0"
check "a message that woke omp, with no answer" "$({ start 1; user 2; said 3; note 4 async-result; } | judge a)" "0 0"
check "a result under a turn you stopped" "$({ start 1; user 2; call 3 aborted; result 4; } | judge a)" "0 0"
check "a turn that failed" "$({ start 1; user 2; said 3 error; } | judge a)" "0 0"
check "omp's snapshot after a finished turn is no turn" "$({ start 1; user 2; said 3; snapshot 4; note 4 eval-state-context; } | judge a)" "0 0"
check "you quit omp in the middle of the turn" "$({ start 1; user 2; call 3; result 4; left 5 normal; } | judge a)" "0 0"
check "a signal ended omp in the middle of the turn" "$({ start 1; user 2; call 3; result 4; left 5 signal; } | judge a)" "1 0"
check "a second restart, before omp went on" "$({ start 1; user 2; call 3; result 4; start 5; resumed 5 ',"completedAt":1'; } | judge a)" "1 0"
check "nothing is known of a session with no message" "$({ start 1; } | judge a)" "-"
check "an answer that the crash cut short is no entry" "$({ start 1; user 2; call 3; result 4; said 5 | head -c 150; } | judge a)" "1 0"
check "nor is one with more after it" "$({ start 1; user 2; call 3; result 4; said 5 | head -c 150; echo; } | judge a)" "1 0"

check "an answer whose newline alone is gone counts" "$({ start 1; user 2; call 3; result 4; printf %s "$(said 5)"; } | judge a)" "0 0"
check "an odd time in an older message stops nothing" "$({ start 1; user 2 | sed 's/2026-01-02/2026-13-02/'; call 3; } | judge a)" "1 0"
check "a tool's own activeLeafId is not the session's" "$({ start 1; user 2; call 3; result 4 | sed 's/"toolCallId":"c"/"toolCallId":"c","details":{"activeLeafId":null}/'; } | judge a)" "1 0"

# The active branch: `on ID UP` gives the entry on stdin its place in the tree.
on() { sed -E "s/\"id\":\"x\",\"parentId\":\"y\"/\"id\":\"$1\",\"parentId\":\"$2\"/"; }
tree() { start 1 | on a z; user 2 | on b a; said 3 | on c b; user 4 | on d c; call 5 | on e d; result 6 | on f e; }
check "the branch that the file ends with counts" "$(tree | judge a)" "1 0"
check "a rewind left the cut turn" "$({ tree; note 7 branch_summary | sed 's/"custom_message"/"branch_summary"/' | on g c; } | judge a)" "0 0"
usage() { echo "{\"type\":\"model_usage\",$(at "$1"),\"purpose\":\"title\",\"activeLeafId\":\"$2\"}"; }
check "a side call's entry names the branch it was made on" "$({ tree; usage 7 c | on g c; } | judge a)" "0 0"
check "keys inside a text count for nothing" \
	"$({ start 1; user 2; call 3; result 4; said 5 stop '\"stopReason\":\"toolUse\",\"type\":\"toolCall\"'; } | judge a)" "0 0"
out=$({ start 1; user 2; call 3; result 4; } | chain >"$tmp/t.jsonl"; /usr/bin/perl -e "$script" -- 7 "$tmp/t.jsonl" 8 "$tmp/none.jsonl" 9 "$tmp/t.jsonl")
check "the last message's time, and a file that is gone says nothing" "$out" "7	1767323040	1	0
8	-
9	1767323040	1	0"
{ start 1; user 2; call 3 | sed 's/2026-01-02/2026-13-02/'; } | chain >"$tmp/odd.jsonl"
out=$(/usr/bin/perl -e "$script" -- 7 "$tmp/odd.jsonl" 9 "$tmp/t.jsonl" 2>/dev/null)
check "a file with an odd time stops no other" "$out" "7	-
9	1767323040	1	0"

# A last answer beyond the first bytes read.
big=$(head -c 400000 /dev/zero | tr '\0' x)
check "a result longer than the first read" "$({ start 1; user 2; call 3; result 4 "$big"; } | judge a)" "1 0"

# The subagents: `<session>/<name>.jsonl`, each begun with a session_init.
sub() { # NAME MINUTE [isolated]
	mkdir -p "$(dirname "$tmp/s/$1.jsonl")"
	{ echo '{"type":"session","id":"x"}'; echo "{\"type\":\"session_init\",$(at "$2"),\"task\":\"t\"${3:-}}"; user "$2"; call "$2"; } >"$tmp/s/$1.jsonl"
}
session() { start 10; user 11; call 12; said 13; }
sub Old 5
check "a subagent from before the session's last start" "$(session | judge s)" "0 0"
sub Cut 12; sub Cut/Nested 12; sub Copy 12 ',"isolated":true'; sub Killed 12; : >"$tmp/s/Killed.jsonl.tombstone"; sub __advisor 12
{ user 12; said 13; } >"$tmp/s/Done.jsonl"
check "the turn ended while two subagents ran" "$(session | judge s)" "0 2"
check "one that omp started again after the last start counts too" "$({ session; echo "{\"type\":\"custom\",$(at 14),\"customType\":\"subagent_reactivation\",\"data\":\"Old\"}"; } | judge s)" "0 3"
# omp compares milliseconds; a folder's own name filters no subagent.
mkdir -p "$tmp/x.bak"
rm -rf "$tmp/s"
{ session; start 14 | sed 's/00.000Z/00.100Z/'; } | chain >"$tmp/x.bak/s.jsonl"
sub Late 14
sed -i.old 's/03:14:00.000Z/03:14:00.900Z/' "$tmp/s/Late.jsonl" && rm "$tmp/s/Late.jsonl.old"
mv "$tmp/s" "$tmp/x.bak/s"
out=$(/usr/bin/perl -e "$script" -- 7 "$tmp/x.bak/s.jsonl" | cut -f3,4)
check "a subagent that wrote in the second of the last start, under a .bak folder" "$out" "0	1"
exit $failures
