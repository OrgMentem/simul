#!/bin/bash
# Runs the transcript reader's shell script (lib/transcript_reader.luau) on real files
# in a temporary folder: the candidate filter, the byte offset that never passes
# the last newline, a restart after a shrink or a new file identity, the first
# read cap, the line cap and the output cap (small caps, so the files stay
# small), and bounded candidate work at the contract's caps on a 5 MiB file.
# Exits non-zero when a check fails. Synthetic lines only.
set -u
cd "$(dirname "$0")/.." || exit 1

tmp=$(mktemp -d) || exit 1
trap 'rm -rf "$tmp"' EXIT
script=$(luau tests/helpers/reader_script.luau) || { echo "FAIL cannot print the reader script"; exit 1; }
[ -n "$script" ] || { echo "FAIL the reader script is empty"; exit 1; }

failures=0
# check NAME CONDITION: the condition is shell text, evaluated here.
check() {
	if eval "$2"; then
		echo "ok   $1"
	else
		echo "FAIL $1"
		failures=$((failures + 1))
	fi
}

# reader PATH OFFSET ID FIRST LINE_CAP OUT_CAP: sets size, id, next, restart
# and gap from the header, and leaves the candidate lines in $tmp/body.
reader() {
	if [ -n "${READ_WORK:-}" ]; then
		: > "$READ_WORK"
		READ_SCOPE="$1" READ_WORK="$READ_WORK" /bin/sh -c '. ./tests/helpers/byte-reads.sh
'"$script" sh "$@" > "$tmp/out"
	else
		/bin/sh -c "$script" sh "$@" > "$tmp/out"
	fi
	set -- $(head -n 1 "$tmp/out")
	size=${2:-} id=${3:-} next=${4:-} restart=${5:-} gap=${6:-}
	tail -n +2 "$tmp/out" > "$tmp/body"
}

A='{"type":"message","id":"a1","message":{"role":"assistant","content":[{"type":"text","text":"done"}],"stopReason":"stop"}}'
U='{"type":"message","id":"u1","message":{"role":"user","content":"hello","attribution":"user"}}'
T='{"type":"message","id":"t1","message":{"role":"toolResult","toolCallId":"c","toolName":"todo","details":{"phases":[]}}}'
K='{"type":"message","id":"k1","message":{"role":"toolResult","toolCallId":"c","toolName":"ask","content":[]}}'
R='{"type":"message","id":"r1","message":{"role":"toolResult","toolCallId":"c","toolName":"read","content":[]}}'
# Any other tool result: a stub with its call id, so its call ends.
R_STUB='{"type":"message","message":{"role":"toolResult","toolCallId":"c"}}'
S='{"type":"session","id":"s1"}'

f="$tmp/session.jsonl"
big=1000000
bytes() { wc -c < "$1" | tr -d ' '; }
body_is() { printf '%s\n' "$@" | cmp -s - "$tmp/body"; }
body_empty() { [ ! -s "$tmp/body" ]; }
numbered() { # COUNT: assistant lines n1..nCOUNT
	for i in $(seq 1 "$1"); do
		printf '{"type":"message","id":"n%s","message":{"role":"assistant","content":[],"stopReason":"stop"}}\n' "$i"
	done
}

# First sight of a small file: the candidates only, in order.
printf '%s\n' "$S" "$U" "$R" "$T" "$A" "$K" > "$f"
reader "$f" -1 - $big 65536 262144
check "first read: user, a stub per other result, todo result, assistant and ask result" 'body_is "$U" "$R_STUB" "$T" "$A" "$K"'
check "first read: size, restart and no gap" '[ "$size" = "$(bytes "$f")" ] && [ "$restart" = 1 ] && [ "$gap" = 0 ]'
check "first read: the offset is the end of the last line" '[ "$next" = "$(bytes "$f")" ]'
check "first read: the identity is reported" '[ -n "$id" ]'
old_id=$id
old_next=$next

# omp's restore runs a pending ask again: its start is a stub with its call
# id (lib/transcript.luau `tool_start`), and so is that of an `eval` cell,
# which can ask too; another tool's start is no candidate.
XA='{"type":"custom","customType":"tool_execution_start","data":{"toolCallId":"call_1|fc_2","toolName":"ask","startedAt":"2026-11-19T03:42:32.145Z"},"id":"7c","timestamp":"2026-11-19T03:42:32.145Z"}'
XB='{"type":"custom","customType":"tool_execution_start","data":{"toolCallId":"call_3","toolName":"bash","startedAt":"2026-11-19T03:42:32.145Z"},"id":"7d"}'
XA_STUB='{"type":"tool_start","toolName":"ask","toolCallId":"call_1|fc_2"}'
XE='{"type":"custom","customType":"tool_execution_start","data":{"toolCallId":"call_4","toolName":"eval","startedAt":"2026-11-19T03:42:33.145Z"},"id":"7e"}'
XE_STUB='{"type":"tool_start","toolName":"eval","toolCallId":"call_4"}'
printf '%s\n' "$S" "$XB" "$XA" "$XE" > "$tmp/start.jsonl"
reader "$tmp/start.jsonl" -1 - $big 65536 262144
check "the start of an ask or an eval cell is a stub with its call id; another tool's start is left out" 'body_is "$XA_STUB" "$XE_STUB"'

# The user's to-do edit and /clear.
TE='{"type":"custom","customType":"user_todo_edit","data":{"phases":[]},"id":"e1"}'
RB='{"type":"reset_boundary","id":"b1","parentId":"e1"}'
printf '%s\n' "$S" "$TE" "$RB" > "$tmp/edit.jsonl"
reader "$tmp/edit.jsonl" -1 - $big 65536 262144
check "a to-do edit passes whole, /clear as its type" 'body_is "$TE" "{\"type\":\"reset_boundary\"}"'
{ printf '%s\n' "$TE"; numbered 60; } > "$tmp/edit.jsonl"
reader "$tmp/edit.jsonl" -1 - $big 65536 2000
check "a cut read keeps the last to-do edit" '[ "$(head -n 1 "$tmp/body")" = "$TE" ]'
{ printf '%s\n' "$TE" "$RB"; numbered 60; } > "$tmp/edit.jsonl"
reader "$tmp/edit.jsonl" -1 - $big 65536 2000
check "a cut read keeps /clear instead of the earlier to-do list" '[ "$(head -n 1 "$tmp/body")" = "{\"type\":\"reset_boundary\"}" ]'
if /bin/sh -c 'awk() { return 1; }
'"$script" sh "$tmp/edit.jsonl" -1 - $big 65536 2000 > "$tmp/failed"; then
	check "a filter failure makes the host retry" false
fi
check "a failed filter publishes no new offset" '[ ! -s "$tmp/failed" ]'

# A provider's refusal: omp keeps only a `provider_refusal` entry (omp
# 19.4.10, as written on 2026-12-10), and the reader turns it into the
# assistant message that ended the turn with an error, with omp's words.
# Its own id and time come after its data, which can hold the same keys.
PR='{"type":"custom","customType":"provider_refusal","data":{"api":"anthropic-messages","stopType":"refusal","category":"cyber","explanation":"Flagged \"x\".","errorMessage":"Refusal (cyber): Flagged \"x\".","timestamp":1796875403126,"content":[{"type":"toolCall","id":"toolu_1","name":"read","arguments":{"path":"a","timestamp":"2020-01-01T00:00:00.000Z","id":"x","parentId":"y"}}]},"id":"25fef63c","parentId":"320ba11c","timestamp":"2026-12-10T04:03:29.782Z","runtime":{"version":"19.4.10"}}'
PR_STUB='{"type":"message","id":"ts:1796875403126","timestamp":"2026-12-10T04:03:29.782Z","message":{"role":"assistant","stopReason":"error","content":[],"errorMessage":"Refusal (cyber): Flagged \"x\"."}}'
long_words=$(printf '%*s' 3000 '' | tr ' ' 'w')
PR_LONG='{"type":"custom","customType":"provider_refusal","data":{"errorMessage":"'"$long_words"'"},"id":"26","parentId":null,"timestamp":"2026-12-10T04:03:30.000Z"}'
PR_LONG_STUB='{"type":"message","id":"26","timestamp":"2026-12-10T04:03:30.000Z","message":{"role":"assistant","stopReason":"error","content":[]}}'
printf '%s\n' "$S" "$PR" "$PR_LONG" > "$tmp/refusal.jsonl"
reader "$tmp/refusal.jsonl" -1 - $big 65536 262144
check "a refusal is an error stub with the id the feed gives it (else its entry id), its time and words; words too long to keep whole are left out" 'body_is "$PR_STUB" "$PR_LONG_STUB"'

# The writer's entry for a worker's report passes whole; one over the line cap goes.
RE='{"type":"custom","customType":"simul-answered","data":{"id":"r1","to":16,"reply_to":"t1"},"id":"9","parentId":"8","timestamp":"2026-12-25T12:00:00.000Z"}'
printf '%s\n' "$S" "$RE" '{"type":"custom","customType":"simul-answered","data":{"id":"'"$long_words"'"}}' > "$tmp/report.jsonl"
reader "$tmp/report.jsonl" -1 - $big 2000 262144
check "a report's entry passes whole, an overlong one does not" 'body_is "$RE"'

# A continuing read: only the new bytes.
printf '%s\n' "$U" "$R" >> "$f"
reader "$f" "$old_next" "$old_id" $big 65536 262144
check "continuing read: only the new candidates" 'body_is "$U" "$R_STUB"'
check "continuing read: no restart, no gap, offset at the end" '[ "$restart" = 0 ] && [ "$gap" = 0 ] && [ "$next" = "$(bytes "$f")" ]'
old_next=$next

# Nothing new.
reader "$f" "$old_next" "$old_id" $big 65536 262144
check "no new bytes: empty body, the same offset" 'body_empty && [ "$next" = "$old_next" ]'

# A partial last line is not read, and is read whole next time.
head_part=${A:0:40}
tail_part=${A:40}
printf '%s\n%s' "$U" "$head_part" >> "$f"
reader "$f" "$old_next" "$old_id" $big 65536 262144
check "partial last line: the complete line only" 'body_is "$U"'
check "partial last line: the offset stops at the last newline" '[ "$next" -lt "$(bytes "$f")" ] && [ "$next" = $((old_next + ${#U} + 1)) ]'
partial_next=$next
printf '%s\n' "$tail_part" >> "$f"
reader "$f" "$partial_next" "$old_id" $big 65536 262144
check "partial last line: read whole once the newline is there" 'body_is "$A"'
check "partial last line: then the offset is the end" '[ "$next" = "$(bytes "$f")" ]'

# The file shrank (truncated in place).
printf '%s\n' "$U" > "$f"
reader "$f" "$next" "$old_id" $big 65536 262144
check "shrink: a restart that reads the file again" '[ "$restart" = 1 ] && body_is "$U" && [ "$next" = "$(bytes "$f")" ]'

# A new file at the path (a new identity), larger than the old offset.
shrunk_id=$id
printf '%s\n' "$U" "$A" "$U" "$A" > "$tmp/new.jsonl"
mv "$tmp/new.jsonl" "$f"
reader "$f" 10 "$shrunk_id" $big 65536 262144
check "new identity: a restart that reads the new file" '[ "$restart" = 1 ] && [ "$id" != "$shrunk_id" ] && body_is "$U" "$A" "$U" "$A"'

# A file that is not there.
reader "$tmp/missing.jsonl" 0 - $big 65536 262144
check "missing file: the header says gone" '[ "$(head -n 1 "$tmp/out")" = "@@ gone" ]'

# First read over the cap: the last bytes from a line start, flagged as a gap.
numbered 60 > "$f"
reader "$f" -1 - 1000 65536 262144
whole_lines=true
while IFS= read -r line; do
	grep -qxF -- "$line" "$f" || whole_lines=false
done < "$tmp/body"
check "first read over the cap: restart and gap" '[ "$restart" = 1 ] && [ "$gap" = 1 ]'
check "first read over the cap: only whole lines, the newest" '[ "$whole_lines" = true ] && [ -s "$tmp/body" ] && [ "$(tail -n 1 "$tmp/body")" = "$(tail -n 1 "$f")" ] && [ "$(wc -l < "$tmp/body" | tr -d " ")" -lt 20 ]'
check "first read over the cap: the offset is the end" '[ "$next" = "$(bytes "$f")" ]'
reader "$f" 0 "$id" 1000 65536 262144
check "an old offset far behind the end is clamped: a gap, no restart" '[ "$restart" = 0 ] && [ "$gap" = 1 ] && [ -s "$tmp/body" ]'

# One candidate over the line cap is cut to cap + 1 bytes.
printf '%s\n' "$U" > "$f"
printf '{"type":"message","id":"big","message":{"role":"assistant","content":"%s"}}\n' "$(head -c 600 /dev/zero | tr '\0' y)" >> "$f"
printf '%s\n' "$A" >> "$f"
reader "$f" -1 - $big 200 262144
check "line cap: a long line comes back cut to cap + 1 bytes" '[ "$(sed -n 2p "$tmp/body" | wc -c | tr -d " ")" = 202 ] && [ "$(wc -l < "$tmp/body" | tr -d " ")" = 3 ]'
check "line cap: the lines around it are whole" '[ "$(sed -n 1p "$tmp/body")" = "$U" ] && [ "$(sed -n 3p "$tmp/body")" = "$A" ]'
# An assistant entry that holds an ask call may take the output cap: its form
# is what the card shows (2026-11-26, a 75 KB ask entry became a stub).
ASK_BIG='{"type":"message","id":"ab","message":{"role":"assistant","content":[{"type":"thinking","thinking":"'"$(head -c 600 /dev/zero | tr '\0' t)"'"},{"type":"toolCall","id":"a1","name":"ask","arguments":{"html":"<form></form>"}}]}}'
printf '%s\n' "$ASK_BIG" > "$f"
reader "$f" -1 - $big 200 262144
check "line cap: an ask call's entry comes back whole" 'body_is "$ASK_BIG"'

# Provider data omp keeps on an assistant entry, which no card shows, can make
# a short reply longer than the cap: its values come back null, the rest as
# written. The same words in a text or a tool call's arguments are the text of
# the turn and stay, as do quotes and backslashes before them.
hidden=$(head -c 900 /dev/zero | tr '\0' h)
words='say \"providerPayload\":{ and \\\",\"thinkingSignature\":\"x\\'
args='{"providerPayload":{"a":1},"thinkingSignature":"kept","content":[{"textSignature":"kept too"}]}'
reply() { # PAYLOAD SIGNATURE EXTRA
	printf '%s' '{"type":"message","id":"p1","message":{"role":"assistant","content":[{"type":"thinking","thinking":"hm","thinkingSignature":'"$2"',"summary":'"$3"'},{"type":"toolCall","id":"c","name":"bash","arguments":'"$args"',"partialArgs":'"$3"',"thoughtSignature":'"$2"'},{"type":"text","text":"'"$words"'","textSignature":'"$2"'}],"stopReason":"stop","providerPayload":'"$1"',"contextSnapshot":{"promptTokens":[1,{"n":2}]}}}'
}
PAID=$(reply '{"items":[{"s":"}]\"\\","t":"'"$hidden"'"},[]]}' '"sig\"'"$hidden"'\\"' '["'"$hidden"'"]')
BARE=$(reply null null null)
FIRST='{"type":"message","id":"p2","message":{"providerPayload":{"x":"'"$hidden"'"},"role":"assistant","content":[],"stopReason":"stop"}}'
FIRST_BARE='{"type":"message","id":"p2","message":{"providerPayload":null,"role":"assistant","content":[],"stopReason":"stop"}}'
printf '%s\n' "$PAID" "$FIRST" > "$f"
reader "$f" -1 - $big 700 262144
check "hidden provider data: left out of a long line, the shown fields as written" 'body_is "$BARE" "$FIRST_BARE"'
# A line that stays too long without that data, or that is not whole JSON, is
# cut as before.
LONG=$(args='{"command":"'"$hidden"'"}'; reply '{"t":"'"$hidden"'"}' null null)
OPEN='{"type":"message","message":{"role":"assistant","providerPayload":{"t":"'"$hidden"'"},"content":['
printf '%s\n' "$LONG" "$OPEN" > "$f"
reader "$f" -1 - $big 700 262144
check "hidden provider data: a line still over the cap or not whole is cut as before" 'body_is "$(printf %s "$LONG" | head -c 701)" "$(printf %s "$OPEN" | head -c 701)"'

# Thinking text goes too when the line is still over the cap without that
# data: the reply and how the turn ended are what the card needs.
THINK='{"type":"message","id":"p3","message":{"role":"assistant","content":[{"type":"thinking","thinking":"'"$hidden"'","thinkingSignature":"'"$hidden"'"},{"type":"text","text":"Delete the branch?"}],"stopReason":"stop"}}'
THOUGHTLESS='{"type":"message","id":"p3","message":{"role":"assistant","content":[{"type":"thinking","thinking":null,"thinkingSignature":null},{"type":"text","text":"Delete the branch?"}],"stopReason":"stop"}}'
printf '%s\n' "$THINK" > "$f"
reader "$f" -1 - $big 700 262144
check "long thinking text: left out of a line that stays over the cap, the reply kept" 'body_is "$THOUGHTLESS"'

# Lines of very many quotes: the reader takes that data out only until the
# read has split 300,000 of them, then cuts as before.
quotes=$(head -c 55000 /dev/zero | tr '\0' q | sed 's/q/"",/g')
MANY=$(reply '['"$quotes"'0]' null null)
printf '%s\n' "$MANY" "$MANY" "$MANY" > "$f"
reader "$f" -1 - $big 700 262144
check "hidden provider data: the quote limit counts over the whole read" 'body_is "$BARE" "$BARE" "$(printf %s "$MANY" 2>/dev/null | head -c 701)"'

# Over the output cap: the newest candidates, and the last todo result in front.
{ printf '%s\n' "$T"; numbered 60; } > "$f"
reader "$f" -1 - $big 65536 1000
check "output cap: a gap" '[ "$gap" = 1 ]'
check "output cap: the body is about the cap" '[ "$(bytes "$tmp/body")" -le $((1000 + ${#T} + 1)) ]'
check "output cap: the last todo result stays in front" '[ "$(head -n 1 "$tmp/body")" = "$T" ]'
check "output cap: the newest line is the last" '[ "$(tail -n 1 "$tmp/body")" = "$(tail -n 1 "$f")" ]'
check "output cap: the oldest assistant lines are left out" '! grep -q "\"id\":\"n1\"" "$tmp/body"'

# A jump into the middle of a file with no newline in the window.
printf '%s\n' "$U" > "$f"
printf '{"type":"message","id":"long","message":{"role":"assistant","content":"%s' "$(head -c 5000 /dev/zero | tr '\0' z)" >> "$f"
reader "$f" -1 - 1000 65536 262144
check "no line boundary in a jumped read: nothing printed, offset -1" 'body_empty && [ "$next" = -1 ] && [ "$restart" = 1 ]'

# The contract's caps on a 5 MiB file: the todo result at its start is out of reach.
filler='{"type":"message","id":"f","timestamp":"2026-10-29T10:05:00.000Z","message":{"role":"assistant","content":[{"type":"toolCall","id":"c","name":"bash","arguments":{"command":"echo '$(head -c 900 /dev/zero | tr '\0' x)'"}}],"stopReason":"toolUse"}}'
{ printf '%s\n' "$T"; yes "$filler" | head -n 5000; } > "$f"
check "5 MiB file: the file is over the first-read cap" '[ "$(bytes "$f")" -gt 4194304 ]'
READ_WORK="$tmp/reader-work"
reader "$f" -1 - 4194304 65536 262144
check "5 MiB file: the reader takes at most the last 4 MiB plus a boundary byte" '[ -s "$READ_WORK" ] && [ "$(awk "{n+=\$1} END {print n}" "$READ_WORK")" -le 4194305 ]'
check "5 MiB file: the to-do result before the window is not printed" '! grep -q "\"toolName\":\"todo\"" "$tmp/body"'
check "5 MiB file: a gap and a restart, output within the output cap" '[ "$gap" = 1 ] && [ "$restart" = 1 ] && [ "$(bytes "$tmp/body")" -le 262144 ]'

# The to-do result inside the window but older than the newest 256 KiB is kept.
{ yes "$filler" | head -n 1800; printf '%s\n' "$T"; yes "$filler" | head -n 1800; printf '%s\n' "$A"; } > "$f"
check "cut read: the fixture fits within the read window" '[ "$(bytes "$f")" -le 4194304 ]'
reader "$f" -1 - 4194304 65536 262144
check "cut read: the last to-do result is kept in front of the newest lines" '[ "$(head -n 1 "$tmp/body")" = "$T" ] && [ "$(tail -n 1 "$tmp/body")" = "$A" ] && [ "$gap" = 1 ]'
check "cut read: the input is read once and fits the read window" '[ -s "$READ_WORK" ] && [ "$(awk "{n+=\$1} END {print n}" "$READ_WORK")" -le 4194305 ]'
unset READ_WORK
check "cut read: the rest is within the output cap" '[ "$(bytes "$tmp/body")" -le $((262144 + ${#T} + 1)) ]'


# A stub keeps the entry's time and the error mark, never the output.
printf '%s\n' '{"type":"message","id":"e1","parentId":"x","timestamp":"2026-11-07T01:00:00.000Z","message":{"role":"toolResult","toolCallId":"e","toolName":"bash","content":[{"type":"text","text":"\"timestamp\":\"bad\""}],"isError":true}}' >> "$f"
reader "$f" "$next" "$id" $big 65536 262144
check "stub: time, error mark and call id" 'body_is "{\"type\":\"message\",\"timestamp\":\"2026-11-07T01:00:00.000Z\",\"message\":{\"role\":\"toolResult\",\"isError\":true,\"toolCallId\":\"e\"}}"'

# Hidden messages come as stubs of their kind, never their text: a
# `custom_message` entry, and omp's `developer` and `custom` role messages.
H='{"type":"custom_message","customType":"ttsr-injection","content":"<system-reminder> \"role\":\"user\" quoted </system-reminder>","display":false,"id":"h1","parentId":"a1","timestamp":"2026-11-07T01:00:01.000Z"}'
D='{"type":"message","id":"d1","parentId":"h1","timestamp":"2026-11-07T01:00:02.000Z","message":{"role":"developer","content":"You stopped with 1 incomplete todo item(s)"}}'
C='{"type":"message","id":"c1","parentId":"d1","timestamp":"2026-11-07T01:00:03.000Z","message":{"role":"custom","customType":"eval-state-context","content":"state"}}'
printf '%s\n' "$A" "$H" "$D" "$C" "$A" > "$f"
reader "$f" -1 - $big 65536 262144
check "hidden messages: stubs of their kind between the replies" 'body_is "$A" "{\"customType\":\"ttsr-injection\",\"type\":\"custom_message\"}" "{\"type\":\"message\",\"message\":{\"role\":\"developer\"}}" "{\"type\":\"message\",\"message\":{\"role\":\"custom\",\"customType\":\"eval-state-context\"}}" "$A"'
# Your continue of a stopped turn keeps its mark (lib/transcript.luau `owed`).
DU='{"type":"message","id":"d2","parentId":"c1","timestamp":"2026-11-07T01:00:04.000Z","message":{"role":"developer","content":"Continue.","userInitiated":true}}'
printf '%s\n' "$DU" > "$f"
reader "$f" -1 - $big 65536 262144
check "a continue you asked for keeps its mark" 'body_is "{\"type\":\"message\",\"message\":{\"role\":\"developer\",\"userInitiated\":true}}"'
# Kinds come from the entry itself: a hidden message's details may hold
# objects with a role, and a tool call's arguments may too.
HD='{"type":"custom_message","customType":"async-result","content":"done","details":{"messages":[{"role":"user","content":"x"}]},"id":"h2"}'
AC='{"type":"message","id":"a2","message":{"role":"assistant","content":[{"type":"toolCall","id":"c","name":"send","arguments":{"messages":[{"role":"custom"}]}}],"stopReason":"toolUse"}}'
printf '%s\n' "$HD" "$AC" > "$f"
reader "$f" -1 - $big 65536 262144
check "hidden messages: a role inside details or arguments does not decide the kind" 'body_is "{\"customType\":\"async-result\",\"type\":\"custom_message\"}" "$AC"'

# A /collab guest's prompt goes whole, and one over the line cap is cut as yours is.
G='{"type":"custom_message","customType":"collab-prompt","content":"hello","display":true,"details":{"from":"Gus"},"attribution":"user","id":"g1"}'
GBIG='{"type":"custom_message","customType":"collab-prompt","content":"'"$(head -c 800 /dev/zero | tr '\0' x)"'","details":{"from":"Gus"},"id":"g2"}'
GM='{"type":"message","id":"g3","message":{"role":"custom","customType":"collab-prompt","content":[{"type":"text","text":"hello"}],"details":{"from":"Sam"},"attribution":"user"}}'
GMBIG='{"type":"message","id":"g4","message":{"role":"custom","customType":"collab-prompt","content":"'"$(head -c 800 /dev/zero | tr '\0' y)"'","details":{"from":"Sam"}}}'
printf '%s\n' "$G" "$GBIG" "$GM" "$GMBIG" > "$f"
reader "$f" -1 - $big 400 262144
check "guest prompts: both stored shapes pass whole or cut at the line cap" 'body_is "$G" "$(printf %s "$GBIG" | head -c 401)" "$GM" "$(printf %s "$GMBIG" | head -c 401)"'

# IRC wake matching uses only the bounded details id and sender. The entry's id and body stay out.
IRC='{"type":"custom_message","customType":"irc:incoming","content":"<irc>work</irc>","details":{"from":"412/Helper","progress":false,"id":"notice:\"42","message":"work"},"id":"entry-1"}'
IRCBIG='{"type":"custom_message","customType":"irc:incoming","details":{"id":"'"$(head -c 800 /dev/zero | tr '\0' x)"'"},"id":"entry-2"}'
IRCLOCAL='{"type":"custom_message","customType":"irc:incoming","details":{"id":"note:1","from":"Reviewer","message":"done"},"id":"entry-3"}'
IRCMSG='{"type":"message","id":"entry-4","message":{"role":"custom","customType":"irc:incoming","details":{"id":"note:2","from":"412","message":"work"}}}'
printf '%s\n' "$IRC" "$IRCBIG" "$IRCLOCAL" "$IRCMSG" > "$f"
reader "$f" -1 - $big 65536 262144
check "IRC stubs keep the escaped details id and sender, never the body or an overlong id" 'body_is "{\"customType\":\"irc:incoming\",\"type\":\"custom_message\",\"details\":{\"id\":\"notice:\\\"42\",\"from\":\"412/Helper\"}}" "{\"customType\":\"irc:incoming\",\"type\":\"custom_message\"}" "{\"customType\":\"irc:incoming\",\"type\":\"custom_message\",\"details\":{\"id\":\"note:1\",\"from\":\"Reviewer\"}}" "{\"type\":\"message\",\"message\":{\"role\":\"custom\",\"customType\":\"irc:incoming\",\"details\":{\"id\":\"note:2\",\"from\":\"412\"}}}"'

# The sender is the id in details, not the display label, message text or
# session entry id. A custom-role message can put details first.
LOCAL_NOTE='{"type":"custom_message","customType":"irc:incoming","content":"<irc>123/Other</irc>","attribution":"agent","details":{"id":"one","from":"Build.Test","message":"done","fromLabel":"123/Other"},"id":"entry-5"}'
PEER_NOTE='{"type":"message","id":"entry-6","message":{"details":{"id":"two","fromLabel":"Build.Test","message":"\"from\":\"Build.Test\"","from":"123/Other"},"role":"custom","customType":"irc:incoming"}}'
printf '%s\n' "$LOCAL_NOTE" "$PEER_NOTE" > "$f"
reader "$f" -1 - $big 65536 262144
check "IRC sender comes only from details.from in either message shape" 'body_is "{\"customType\":\"irc:incoming\",\"type\":\"custom_message\",\"details\":{\"id\":\"one\",\"from\":\"Build.Test\"}}" "{\"type\":\"message\",\"message\":{\"role\":\"custom\",\"customType\":\"irc:incoming\",\"details\":{\"id\":\"two\",\"from\":\"123/Other\"}}}"'

# Dispatches keep the JSON-escaped path, never the work copied into both
# content and details. Two long requests cannot crowd out the user prompt.
work=$(head -c 70000 /dev/zero | tr '\0' x)
child='/s/par\"ent\\dir/FlakyRetryTest.jsonl'
TAN='{"type":"custom_message","customType":"background-tan-dispatch","content":"'"$work"'","details":{"jobId":"bg_1","work":"'"$work"' \"sessionFile\":\"/wrong.jsonl\"","sessionFile":"'"$child"'"}}'
TAN_STUB='{"customType":"background-tan-dispatch","type":"custom_message","details":{"sessionFile":"'"$child"'"}}'
printf '%s\n' "$U" "$TAN" "$TAN" "$A" > "$f"
reader "$f" -1 - $big 65536 1024
check "named tangent: long work keeps only the escaped path without losing prior facts" 'body_is "$U" "$TAN_STUB" "$TAN_STUB" "$A" && [ "$gap" = 0 ]'
printf '%s\n' "$TAN" > "$f"
reader "$f" -1 - $big 100 262144
check "named tangent: a path stub over the line cap keeps only the kind" 'body_is "{\"customType\":\"background-tan-dispatch\",\"type\":\"custom_message\"}"'

# A command omp moved to the background, and how its job ended.
BG='{"type":"message","id":"r1","timestamp":"2026-11-07T01:00:00.000Z","message":{"role":"toolResult","toolCallId":"c1","toolName":"bash","content":[{"type":"text","text":"Backgrounded"}],"details":{"async":{"state":"running","jobId":"bg_1","type":"bash"}},"isError":false}}'
RES='{"type":"custom_message","customType":"async-result","content":"<system-notice> \"jobId\":\"no\" </system-notice>","display":true,"details":{"jobs":[{"jobId":"bg_1","type":"bash","status":"failed","label":"bun test"},{"jobId":"bg_2","status":"completed"}]},"id":"j1","timestamp":"2026-11-07T01:00:05.000Z"}'
BG_STUB='{"type":"message","timestamp":"2026-11-07T01:00:00.000Z","message":{"role":"toolResult","details":{"async":{"state":"running","jobId":"bg_1"}},"toolCallId":"c1"}}'
RES_STUB='{"customType":"async-result","timestamp":"2026-11-07T01:00:05.000Z","type":"custom_message","details":{"jobs":[{"jobId":"bg_1","type":"bash","status":"failed"},{"jobId":"bg_2","status":"completed"}]}}'
printf '%s\n' "$BG" "$RES" > "$f"
reader "$f" -1 - $big 65536 262144
check "background jobs: the stubs keep the job id and how each job ended" 'body_is "$BG_STUB" "$RES_STUB"'
# A call omp never ran, or cut while it ran, keeps that mark in its stub.
SK='{"type":"message","id":"s1","message":{"role":"toolResult","toolCallId":"s1","toolName":"bash","content":[{"type":"text","text":"Skipped due to queued user message."}],"details":{"__synthetic":true,"source":"interrupt_skipped","executed":false},"isError":true}}'
AB='{"type":"message","id":"s2","message":{"role":"toolResult","toolCallId":"s2","toolName":"bash","content":[{"type":"text","text":"Tool was not executed because the run was aborted: Interrupted by user."}],"details":{},"isError":true}}'
CUT='{"type":"message","id":"s3","message":{"role":"toolResult","toolCallId":"s3","toolName":"bash","content":[{"type":"text","text":"x"}],"details":{"__interrupted":true,"source":"interrupt_skipped","execution":"started"},"isError":true}}'
printf '%s\n' "$SK" "$AB" "$CUT" > "$f"
reader "$f" -1 - $big 65536 262144
never='{"type":"message","message":{"role":"toolResult","isError":true,"details":{"__synthetic":true,"executed":false},"toolCallId":'
check "halted calls: the stubs keep that they never ran, or were cut" 'body_is "$never\"s1\"}}" "$never\"s2\"}}" "{\"type\":\"message\",\"message\":{\"role\":\"toolResult\",\"isError\":true,\"details\":{\"__interrupted\":true},\"toolCallId\":\"s3\"}}"'

# Only the message's own error mark counts, not one in the result's details.
printf '%s\n' '{"type":"message","id":"n1","message":{"role":"toolResult","toolCallId":"n","toolName":"bash","content":[],"details":{"inner":{"isError":true}},"isError":false,"timestamp":1}}' > "$f"
reader "$f" -1 - $big 65536 262144
check "stub: an error mark in the details is not the call's" 'body_is "{\"type\":\"message\",\"message\":{\"role\":\"toolResult\",\"toolCallId\":\"n\"}}"'

[ "$failures" -eq 0 ] || { echo "$failures check(s) failed"; exit 1; }
echo "all checks passed"
