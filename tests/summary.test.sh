#!/bin/bash
# Runs the session explorer's summary script (lib/past.luau SUMMARY_SCRIPT) on
# synthetic omp session files in a temporary directory, then reads its output
# with Past.parse_summaries under the plain `luau` CLI: the first user message
# (array and string content, JSON escapes, cut at the byte cap), the last
# assistant text found from the file's end past a large trailing entry, the
# last message's time (not a later custom entry's), the model, the user
# messages, the files of edit and write calls (each once, omp URLs left out),
# the scan cap, the tail cap (only the file's last bytes are read backwards
# even for a 40 MB session), an empty session and
# a missing file. Exits non-zero when a check fails. Synthetic lines only.
set -u
cd "$(dirname "$0")/.." || exit 1

# Inside tests/, so the generated Luau check can require ../../lib/past.
tmp=$(mktemp -d "$PWD/tests/.summary.XXXXXX") || exit 1
trap 'rm -rf "$tmp"' EXIT
script=$(luau tests/helpers/summary_script.luau) || { echo "FAIL cannot print the summary script"; exit 1; }
[ -n "$script" ] || { echo "FAIL the summary script is empty"; exit 1; }

failures=0
check() {
	if eval "$2"; then
		echo "ok   $1"
	else
		echo "FAIL $1"
		failures=$((failures + 1))
	fi
}

case "$(uname)" in Darwin) os=macos ;; *) os=linux ;; esac
d="$tmp/sessions/-@dev-ledger"
mkdir -p "$d"
one="$d/2026-11-05T02-42-17-496Z_0001.jsonl"
two="$d/2026-11-04T10-00-00-000Z_0002.jsonl"
empty="$d/2026-11-03T10-00-00-000Z_0003.jsonl"

{
	printf '%s\n' '{"type":"title","v":1,"title":"LEDGER: Split the import","source":"auto","pad":"    "}'
	printf '%s\n' '{"type":"session","version":3,"id":"0001","timestamp":"2026-11-05T02:42:17.496Z","cwd":"/w/ledger"}'
	printf '%s\n' '{"type":"model_change","id":"m1","timestamp":"2026-11-05T02:42:17.842Z","model":"anthropic/claude-opus-5-5"}'
	printf '%s\n' '{"type":"custom","customType":"memory_recall","data":{"text":"\"role\":\"user\" in a string is no message"}}'
	printf '%s\n' '{"type":"message","id":"u1","timestamp":"2026-11-05T02:42:26.091Z","message":{"role":"user","content":[{"type":"text","text":"Split the \"import\" job:\nfetch, then write. Caf\u00e9 \u2192 done"}],"attribution":"user","timestamp":1}}'
	printf '%s\n' '{"type":"message","id":"a1","timestamp":"2026-11-05T02:42:29.262Z","message":{"role":"assistant","content":[{"type":"thinking","thinking":"plan"},{"type":"toolCall","id":"t1","name":"edit","arguments":{"i":"split it","input":"[jobs/import.py#1A2B]\nPUT 3:\n+x\n"}}],"model":"claude-opus-5-5"}}'
	printf '%s\n' '{"type":"message","id":"a2","timestamp":"2026-11-05T02:43:00.000Z","message":{"role":"assistant","content":[{"type":"toolCall","id":"t2","name":"write","arguments":{"path":"/w/ledger/jobs/queue.py","content":"q = 1\n"}},{"type":"toolCall","id":"t3","name":"edit","arguments":{"input":"[jobs/import.py#3C4D]\nPUT 4:\n+y\n"}},{"type":"toolCall","id":"t4","name":"write","arguments":{"path":"local://notes.md","content":"n"}},{"type":"toolCall","id":"t5","name":"edit","arguments":{"path":"tests/test_import.py","edits":[]}}],"model":"claude-opus-5-5"}}'
	printf '%s\n' '{"type":"message","id":"u2","timestamp":"2026-11-05T03:00:00.000Z","message":{"role":"user","content":"and the tests?","attribution":"user","timestamp":2}}'
	printf '%s\n' '{"type":"message","id":"a3","timestamp":"2026-11-05T03:34:17.496Z","message":{"role":"assistant","content":[{"type":"thinking","thinking":"done"},{"type":"text","text":"Split **import_job** in two; the \"exports\" no longer wait.\n\n- 12 min end to end"}],"api":"x","provider":"anthropic","model":"claude-sonnet-5-5"}}'
	printf '{"type":"compaction","id":"c1","timestamp":"2026-11-05T03:40:00.000Z","summary":"%s"}\n' "$(printf '%*s' 200000 '' | tr ' ' 'x')"
	printf '%s\n' '{"type":"custom","customType":"session_exit","data":{"reason":"sighup"},"id":"e1","timestamp":"2026-11-05T09:00:00.000Z"}'
} > "$one"

{
	printf '%s\n' '{"type":"session","version":3,"id":"0002","timestamp":"2026-11-04T10:00:00.000Z","cwd":"/w/ledger"}'
	printf '{"type":"message","id":"u1","timestamp":"2026-11-04T10:00:01.000Z","message":{"role":"user","content":"%s"}}\n' "$(printf '%*s' 400 '' | tr ' ' 'p')"
	printf '%s\n' '{"type":"message","id":"a1","timestamp":"2026-11-04T10:05:00.000Z","message":{"role":"assistant","content":[{"type":"text","text":"Short \"answer\""}],"model":"gpt-6"}}'
} > "$two"

printf '%s\n' '{"type":"title","v":1,"title":"","pad":"  "}' '{"type":"session","version":3,"id":"0003","cwd":"/w/ledger"}' > "$empty"

# run TEXT_CAP SCAN_CAP [TAIL_CAP, LIMIT.summary_tail by default] [FILES…]
run() {
	local textb=$1 scan=$2 tailb=${3:-262144}
	shift 2
	[ $# -gt 0 ] && shift
	[ $# -gt 0 ] || set -- "$one" "$two" "$empty" "$d/missing.jsonl"
	local prefix=''
	if [ -n "${READ_WORK:-}" ]; then
		export READ_WORK READ_SCOPE
		prefix='. ./tests/helpers/byte-reads.sh
'
	fi
	sh -c "$prefix$script" sh "$textb" "$scan" "$tailb" $((tailb * 16)) 40 "$os" "$@" > "$tmp/out"
}
facts() { awk -v f="$1" '/^@@@ sum /{on = ($3 == f)} on' "$tmp/out"; }

run 16384 134217728
check "a marker per file, in the order given" '[ "$(grep -c "^@@@ sum " "$tmp/out")" = 4 ]'
check "the first user message, not a string that names the role" 'facts "$one" | grep -q "^A \"text\":\"Split the"'
check "the last message's time, not the later custom entry's" 'facts "$one" | grep -qx "E \"timestamp\":\"2026-11-05T03:34:17.496Z\""'
check "the last assistant text past a 200 KB trailing entry" 'facts "$one" | grep -q "^O \"type\":\"text\",\"text\":\"Split \*\*import_job\*\*"'
check "that reply's model" 'facts "$one" | grep -qx "M \"model\":\"claude-sonnet-5-5\""'
check "two user messages" 'facts "$one" | grep -qx "T 2"'
check "each file once, first named first" '[ "$(facts "$one" | grep "^F " | tr "\n" "|")" = "F jobs/import.py|F /w/ledger/jobs/queue.py|F local://notes.md|F tests/test_import.py|" ]'
check "the empty session has no prompt and no reply" '[ -z "$(facts "$empty" | grep "^[AO] " | cut -c3-)" ]'
check "a missing file prints its marker alone" '[ "$(facts "$d/missing.jsonl" | wc -l | tr -d " ")" = 1 ]'
cp "$tmp/out" "$tmp/full.out"

run 100 134217728
check "the first message is cut at the byte cap" '[ "$(facts "$two" | grep "^A " | cut -c3- | wc -c | tr -d " ")" -le 101 ]'
cp "$tmp/out" "$tmp/cut.out"

run 16384 1000
check "a file over the scan cap gets no turns and no files" '! facts "$one" | grep -q "^[TF] " && facts "$two" | grep -q "^T 1$"'

run 16384 134217728 10000
check "only the last bytes are read backwards: a reply before a trailing entry longer than the longest tail is not found" '! facts "$one" | grep -q "^[OE] \"" && facts "$two" | grep -q "^O \"type\":\"text\",\"text\":\"Short"'

# A 40 MB session among small ones: its tail is read, not the whole file.
big="$d/2026-11-02T10-00-00-000Z_0004.jsonl"
{
	printf '%s\n' '{"type":"session","version":3,"id":"0004","cwd":"/w/ledger"}'
	printf '%s\n' '{"type":"message","id":"u1","timestamp":"2026-11-02T10:00:01.000Z","message":{"role":"user","content":"a long one"}}'
	yes '{"type":"custom","customType":"pad","data":{"text":"xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx"}}' | head -c 40000000
	printf '\n%s\n' '{"type":"message","id":"a1","timestamp":"2026-11-02T11:00:00.000Z","message":{"role":"assistant","content":[{"type":"text","text":"Big done"}],"model":"gpt-6"}}'
} > "$big"
READ_SCOPE="$big" READ_WORK="$tmp/read-work" run 16384 1000 262144 "$two" "$big" "$empty"
check "a 40 MB session: its last reply and time from the tail" 'facts "$big" | grep -q "^O \"type\":\"text\",\"text\":\"Big done\"" && facts "$big" | grep -qx "E \"timestamp\":\"2026-11-02T11:00:00.000Z\""'
check "a 40 MB session leaves the small ones theirs" 'facts "$two" | grep -q "^O \"type\":\"text\",\"text\":\"Short"'
check "a 40 MB session: reads for the last reply and time fit two bounded tail windows" 'awk "{ bytes += \$1 } END { exit !(bytes > 0 && bytes <= 4 * 262144 + 2) }" "$tmp/read-work"'
rm -f "$big"

# A tail that starts exactly at a line start keeps that line; one that splits a line drops it.
edge="$d/2026-11-01T10-00-00-000Z_0005.jsonl"
reply='{"type":"message","id":"a1","timestamp":"2026-11-01T11:00:00.000Z","message":{"role":"assistant","content":[{"type":"text","text":"Edge done"}],"model":"gpt-6"}}'
trail='{"type":"custom","customType":"pad","data":{"text":"yyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyy"}}'
{ printf '%s\n' '{"type":"message","id":"u1","timestamp":"2026-11-01T10:00:01.000Z","message":{"role":"user","content":"edge"}}' "$reply" "$trail"; } > "$edge"
exact=$(( ${#reply} + ${#trail} + 2 ))
run 16384 134217728 "$exact" "$edge"
check "a tail that starts at a line start keeps that line's reply and time" 'facts "$edge" | grep -q "^O \"type\":\"text\",\"text\":\"Edge done\"" && facts "$edge" | grep -qx "E \"timestamp\":\"2026-11-01T11:00:00.000Z\""'
# The longest tail (16 times this one) starts a few bytes into the reply's line.
run 16384 134217728 $(( (exact - 1) / 16 )) "$edge"
check "a tail that splits the reply's line does not read it" '! facts "$edge" | grep -q "^O \""'
rm -f "$edge"

# A last reply whose line is longer than the first tail read (a reply can carry
# large hidden provider data): the tail grows until it holds the line.
for kb in 600 2000; do
	long="$d/2026-10-30T10-00-00-000Z_$kb.jsonl"
	{
		printf '%s\n' '{"type":"session","version":3,"id":"0006","cwd":"/w/ledger"}'
		printf '%s\n' '{"type":"message","id":"u1","timestamp":"2026-10-30T10:00:01.000Z","message":{"role":"user","content":"one"}}'
		printf '{"type":"message","id":"a1","timestamp":"2026-10-30T11:00:00.000Z","message":{"role":"assistant","content":[{"type":"text","text":"Long line done"}],"providerPayload":{"data":"%s"},"model":"gpt-6"}}\n' "$(printf '%*s' $((kb * 1000)) '' | tr ' ' 'z')"
	} > "$long"
	run 16384 134217728 262144 "$long"
	check "a last reply line of $kb KB: the reply, its model and time" 'facts "$long" | grep -q "^O \"type\":\"text\",\"text\":\"Long line done\"" && facts "$long" | grep -qx "M \"model\":\"gpt-6\"" && facts "$long" | grep -qx "E \"timestamp\":\"2026-10-30T11:00:00.000Z\""'
	rm -f "$long"
done

# The output read with Past.parse_summaries (the test helper's JSON decoder
# stands in for tern.json.decode).
{
	printf 'local Past = require("../../lib/past")\nlocal json = require("../helpers/json")\n'
	printf 'local full = Past.parse_summaries([==[\n%s\n]==], json.decode)\n' "$(cat "$tmp/full.out")"
	printf 'local cut = Past.parse_summaries([==[\n%s\n]==], json.decode)\n' "$(cat "$tmp/cut.out")"
	cat <<EOF
local function say(name, ok) print((if ok then "ok   " else "FAIL ") .. name) end
local one, two = full["$one"], full["$two"]
say("parse: the first prompt, its escapes decoded", one ~= nil and one.prompt == "Split the \"import\" job:\nfetch, then write. Café → done")
say("parse: the last reply as Markdown, its escapes decoded", one ~= nil and one.outcome == "Split **import_job** in two; the \"exports\" no longer wait.\n\n- 12 min end to end")
say("parse: it ran from the file name's start to the last message, 52 min", one ~= nil and one.started ~= nil and one.ended ~= nil and one.ended - one.started == 52 * 60)
say("parse: model, turns and files, omp URLs left out", one ~= nil and one.model == "claude-sonnet-5-5" and one.turns == 2 and one.files ~= nil and table.concat(one.files, ",") == "jobs/import.py,/w/ledger/jobs/queue.py,tests/test_import.py")
say("parse: a string content and a short reply", two ~= nil and two.outcome == "Short \"answer\"" and two.turns == 1 and two.model == "gpt-6")
say("parse: the empty session and the missing file have no summary", full["$empty"] == nil and full["$d/missing.jsonl"] == nil)
local c = cut["$two"]
say("parse: a prompt cut at the cap ends in an ellipsis", c ~= nil and c.prompt ~= nil and string.sub(c.prompt, -3) == "…" and #c.prompt <= 100 + 3)
EOF
} > "$tmp/check.luau"
while IFS= read -r line; do
	echo "$line"
	case $line in FAIL*) failures=$((failures + 1)) ;; esac
done < <(luau "$tmp/check.luau" 2>&1)

if [ "$failures" -gt 0 ]; then
	echo "$failures failed"
	exit 1
fi
echo "all passed"
