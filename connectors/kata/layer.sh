#!/bin/sh
# kata's ready work as a Simul layer provider (the contract:
# docs/reference/layer-providers.md). Simul writes the project folders on
# stdin; for each folder that a kata project binds (kata's own lookup:
# .kata.toml at or above the folder, else a registered Git remote), this
# answers with separate Ready and Blocked lists, lowest priority number
# first, and an Open total count without lines. The layer's sheet shows a
# fact's lines when you check its Row or Start box. A tap on an issue drafts
# a first message for a new agent in that folder: you review it and start
# the agent; the agent claims the issue. The provider only reads: it never
# writes to kata.
#
# Per folder it runs `kata ready` and `kata list --status open`, both with
# --limit 0 (the list stops at 200 rows without it), --workspace and --json.
# A folder that kata finds no binding for (exit 4 with the diagnostic
# project_not_initialized, no configured project) gets no entry. Every other
# failure (a configured project kata does not know, any other error, exit 7
# when the daemon is unavailable, an answer out of shape, a kata_api_version
# other than 1) exits 1 and names the folder: an unknown ledger is not an
# empty one, and Simul keeps the last facts. So does a request that takes
# longer than DEADLINE_S, or an answer over 1 MiB.
#
# The totals count each issue once by its UID, so a project that several
# folders share counts once.
#
# It does not set PATH: Simul starts it with its own (Tern's environment plus
# /usr/bin, /bin, /opt/homebrew/bin, /usr/local/bin, ~/.local/bin), and a
# test puts a stub kata first. Without jq or kata it exits 1, so Simul shows
# no chip.
#
# Copy it for another ledger: keep the request, the deadline, the failure
# rules and the answer; replace fetch (the two reads and what counts as "no
# binding") and the issue fields in FOLDER_JQ.
#
# Install (once), from the live release so it follows Simul's updates:
#   ln -s ~/.local/share/tern-plugins/simul/current/connectors/kata/layer.sh ~/.config/simul/layers/kata
# Test: echo '{"simul_layer":1,"dirs":["'"$PWD"'"],"forge":[]}' | connectors/kata/layer.sh | jq .
umask 077
command -v jq >/dev/null 2>&1 || { echo "kata layer: jq is not on the PATH" >&2; exit 1; }
command -v kata >/dev/null 2>&1 || { echo "kata layer: kata is not on the PATH" >&2; exit 1; }

# One deadline for the whole request, below Simul's 30 seconds per call.
DEADLINE_S=${KATA_LAYER_DEADLINE_S:-25}
# kata calls at once.
JOBS=8
MAX_BYTES=1048576

fail() { echo "kata layer: $1" >&2; exit 1; }

tmp=$(mktemp -d "${TMPDIR:-/tmp}/kata-simul.XXXXXX") || exit 1
mkdir "$tmp/f" || exit 1
work_pid='' watch_pid=''
# Stop a background job: its process group (below), else, when the shell
# could not make one, the job itself.
stop() { kill -TERM -- "-$1" 2>/dev/null || kill -TERM "$1" 2>/dev/null; }
# On exit, stop the reads and the deadline, then delete the folder.
cleanup() {
	[ -n "$work_pid" ] && stop "$work_pid"
	[ -n "$watch_pid" ] && stop "$watch_pid"
	rm -rf "$tmp"
}
trap cleanup 0
trap 'exit 1' HUP INT TERM

cat >"$tmp/req"
jq -e 'type == "object"' "$tmp/req" >/dev/null 2>&1 || fail "the request is not a JSON object"
jq -r '.dirs[]? | select(type == "string" and startswith("/") and (test("\n") | not))' "$tmp/req" | sort -u >"$tmp/dirs"

# The chip, the cols, the view and the header's refresh. A run replaces the
# cols, the view and the header actions, so every answer carries them. By
# default the header, row and start page show Ready; check Blocked's Row
# or Start box for blocked issues too.
chip='{
	"simul_layer": 3, "label": "kata", "icon": "list-checks",
	"title": "Ready work in the kata project of each folder", "every": 120,
	"cols": [
		{ "id": "ready", "label": "Ready", "kind": "num", "unit": "ready", "lines": true },
		{ "id": "blocked", "label": "Blocked", "kind": "num", "unit": "blocked", "lines": true },
		{ "id": "open", "label": "Open total", "kind": "num", "unit": "open" }
	],
	"view": { "shape": "list", "head": ["ready"], "facts": ["ready"], "start": ["ready"] },
	"actions": [{ "kind": "refresh" }]
}'

# The describe call (no folders) asks only for the chip: no kata call.
if [ ! -s "$tmp/dirs" ]; then
	jq -c . <<EOF
$chip
EOF
	exit 0
fi

# One folder's two reads, as a record for the answer ($f.json) or a failure
# ($f.fail). The issues are checked, and each list sorted, clipped to 64 and
# given its drafts here; the counts come before the clip.
FOLDER_JQ='
	def issues($what):
		if length != 1 or (.[0] | type) != "object" then error("\($what): the answer is not one JSON object") else .[0] end
		| if .kata_api_version != 1 then error("\($what): unsupported kata_api_version \(.kata_api_version | tojson)")
		elif (.issues | type) != "array" then error("\($what): the answer has no issues list")
		elif .truncated == true or .complete == false then error("\($what): the list is incomplete")
		else .issues end
		| if all(.[]; type == "object"
			and (.uid | type == "string" and length > 0 and length <= 200 and (test("[[:cntrl:]]") | not))
			and (.title | type == "string")
			and (.qualified_id | type == "string" and length > 0)
			and .status == "open"
			and (.priority == null or (.priority | type == "number" and . >= 0 and . <= 4 and . == floor))
			and (.owner == null or (.owner | type == "string")))
		then . else error("\($what): an issue is out of shape") end;
	def rank: if .priority == null then 5 else .priority end;
	def clip($n): if length > $n then .[0:$n - 1] + "…" else . end;
	def prompt: (.qualified_id) as $q | (.title | gsub("[[:cntrl:]]"; " ") | clip(200)) as $t
		| "Work on kata issue \($q): \($t)\n\n"
		+ "First run `kata show \($q) --agent` and read the issue. If it is open and nobody owns it, claim it with `kata claim \($q) --agent` before you change anything. If another actor owns it, or it is closed, stop and tell me.\n"
		+ "When the work is verified, close it with evidence (`kata close \($q) --done -m \"<what changed and how you verified it>\"` with `--test`, `--commit` or `--pr`). If you stop early, leave it open and comment what remains.";
	def item($dir): { kind: "draft", label: "Start", cwd: $dir, prompt: prompt } as $draft
		| { key: .uid,
			text: (if .title | test("\\S") then .title else .qualified_id end),
			sub: ([.qualified_id] + (if .priority != null then ["P\(.priority)"] else [] end)
				+ (if (.owner // "") != "" then [.owner] else [] end) | join(" · ")) }
		+ (if .priority == 0 then { tone: "bad" } elif .priority == 1 then { tone: "warn" } else {} end)
		+ { tap: $draft, actions: [$draft] };
	def list($dir): to_entries | sort_by([(.value | rank), .key]) | map(.value) | .[0:64] | map(item($dir));
	($r | issues("kata ready")) as $ready
	| ($o | issues("kata list")) as $open
	| ($ready | map(.uid)) as $ready_uids
	| (reduce $ready_uids[] as $uid ({}; .[$uid] = true)) as $ready_set
	| ($open | map(select($ready_set[.uid] | not))) as $blocked
	| ($ready | map(.priority) | if any(. == 0) then 3 elif any(. == 1) then 2 elif length > 0 then 1 else 0 end) as $weight
	| (($ready[0].qualified_id // $open[0].qualified_id // "") | split("#")[0] // "") as $project
	| { dir: $dir,
		ready_uids: $ready_uids,
		blocked_uids: ($blocked | map(.uid)),
		open_uids: ($open | map(.uid)),
		facts: ({
			vals: { ready: ($ready | length), blocked: ($blocked | length), open: ($open | length) },
			weight: $weight,
			title: ("kata\(if $project != "" then " project \($project)" else "" end): \($ready | length) ready · \($blocked | length) blocked · \($open | length) open"),
			lines: { ready: ($ready | list($dir)), blocked: ($blocked | list($dir)) }
		} + (if ($ready | length) == 0 then { quiet: true } else {} end)) }'

# The message of a failed kata call: its JSON error, else its first line.
why() {
	m=$(jq -r -s 'map(.error.message? // empty | strings) | first // empty' "$1" 2>/dev/null)
	[ -n "$m" ] || m=$(head -n 1 "$1" | cut -c 1-300)
	printf '%s' "$m"
}

fetch() {
	d=$2 f=$tmp/f/$1
	kata ready --limit 0 --workspace "$d" --json </dev/null >"$f.ready" 2>"$f.ready.err"
	rc=$?
	if [ "$rc" = 4 ] && jq -e -s 'any(.[]; .error.code? == "project_not_initialized" and .error.data.project? == null)' "$f.ready.err" >/dev/null 2>&1; then
		return 0
	fi
	# A folder that is gone has no binding (kata refuses it with exit 3).
	if [ "$rc" != 0 ] && [ ! -e "$d" ]; then
		return 0
	fi
	if [ "$rc" != 0 ]; then
		printf '%s: kata ready exited %s: %s\n' "$d" "$rc" "$(why "$f.ready.err")" >"$f.fail"
		return 0
	fi
	kata list --status open --limit 0 --workspace "$d" --json </dev/null >"$f.open" 2>"$f.open.err"
	rc=$?
	if [ "$rc" != 0 ]; then
		printf '%s: kata list exited %s: %s\n' "$d" "$rc" "$(why "$f.open.err")" >"$f.fail"
		return 0
	fi
	if ! jq -n -c --arg dir "$d" --slurpfile r "$f.ready" --slurpfile o "$f.open" "$FOLDER_JQ" >"$f.json" 2>"$f.jq.err"; then
		rm -f "$f.json"
		m=$(sed -n -e 's/^jq: error (at [^)]*): //p' "$f.jq.err" | head -n 1 | cut -c 1-300)
		printf '%s: %s\n' "$d" "${m:-kata answered something that is not JSON}" >"$f.fail"
	fi
	return 0
}

# The reads and the answer, at most JOBS folders at once. Exits 1 when any
# folder failed (naming the first three); else writes the answer to
# $tmp/answer.
work() {
	n=0
	while IFS= read -r d; do
		n=$((n + 1))
		fetch "$n" "$d" </dev/null &
		[ $((n % JOBS)) -eq 0 ] && wait
	done <"$tmp/dirs"
	wait
	find "$tmp/f" -name '*.fail' -exec cat {} + | sort >"$tmp/failed"
	if [ -s "$tmp/failed" ]; then
		head -n 3 "$tmp/failed" | sed 's/^/kata layer: /' >&2
		more=$(($(wc -l <"$tmp/failed") - 3))
		[ "$more" -gt 0 ] && echo "kata layer: and $more more folders" >&2
		exit 1
	fi
	find "$tmp/f" -name '*.json' -exec cat {} + >"$tmp/records"
	jq -s -c --argjson chip "$chip" '
		$chip + {
			totals: [
				{ label: "Ready", value: (map(.ready_uids[]) | unique | length | tostring) },
				{ label: "Blocked", value: (map(.blocked_uids[]) | unique | length | tostring) },
				{ label: "Open total", value: (map(.open_uids[]) | unique | length | tostring) }
			],
			dirs: (map({ key: .dir, value: .facts }) | from_entries)
		}' "$tmp/records" >"$tmp/answer" || { echo "kata layer: the answer did not build" >&2; exit 1; }
}

# The work and the deadline each run in a process group of their own, so
# the deadline stops the work with its kata calls, and the exit (cleanup)
# stops the deadline's sleep. Neither holds Simul's pipes: the work writes
# its reasons to a file, so a kata call that outlives a work stopped without
# its group (stop, above) cannot keep Simul waiting.
set -m
(
	set +m
	work
) </dev/null >/dev/null 2>"$tmp/why" &
work_pid=$!
(
	sleep "$DEADLINE_S"
	: >"$tmp/late"
	stop "$work_pid"
) </dev/null >/dev/null 2>&1 &
watch_pid=$!
wait "$work_pid" 2>/dev/null
rc=$?
work_pid=''
set +m
# A work that finished wrote a whole answer, even if the deadline fires now.
if [ "$rc" != 0 ]; then
	[ -e "$tmp/late" ] && fail "kata did not answer within $DEADLINE_S seconds"
	cat "$tmp/why" >&2
	exit 1
fi
size=$(wc -c <"$tmp/answer")
[ "$size" -le "$MAX_BYTES" ] || fail "the answer is $size bytes, over the 1 MiB that Simul takes"
cat "$tmp/answer"
