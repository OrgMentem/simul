#!/bin/bash
# The Hindsight layer provider (connectors/hindsight/layer.sh) against a stub curl
# (tests/fixtures/hindsight/curl) that answers Hindsight's calls from a
# generated bank, with Git folders, a linked worktree, folders that share a
# tag, an omp config and session store in a temporary home. Then Simul's
# own parser (Layers.provider_take) takes the provider's actual answer.
set -eu
cd "$(dirname "$0")/.."
tmp=$(mktemp -d /tmp/simul-hindsight-test.XXXXXX)
trap 'rm -rf "$tmp"' EXIT
provider=$tmp/bin/hindsight
agent=$tmp/home/.omp/profiles/work/agent
store=$tmp/data/omp/profiles/work/sessions
mkdir -p "$tmp/bin" "$tmp/run/tmp" "$agent" "$store"
ln -s "$PWD/connectors/hindsight/layer.sh" "$provider"
ln -s "$PWD/tests/fixtures/hindsight/curl" "$tmp/bin/curl"
[ -x /usr/bin/jq ] || { echo "FAIL the test needs /usr/bin/jq"; exit 1; }

fail() { echo "FAIL $*"; exit 1; }

# The provider's clock stands still at `now`: a busy machine needs minutes for
# all the runs, and neither an age nor the time a run has left may change.
now=$(date +%s)
cat >"$tmp/bin/date" <<'SH'
#!/bin/sh
if [ "$1" = +%s ]; then echo "$HS_STUB_NOW"; else exec /bin/date "$@"; fi
SH
chmod +x "$tmp/bin/date"
iso() { jq -n -r --argjson s "$1" '$s | todate | sub("Z$"; ".123456+00:00")'; }
stamp() { date -r "$1" +%Y%m%d%H%M.%S; }

export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1

# Folders. simul is a Git repo, wt its linked worktree under another name
# (both project:simul, one root); Big is a plain folder (project:big); a/app
# and b/app are two folders with one tag (project:app); ran has no memories
# but a missed session; quiet has nothing; gone does not exist.
w=$tmp/w
mkdir -p "$w/simul" "$w/Big" "$w/a/app" "$w/b/app" "$w/ran" "$w/quiet" "$w/live-only"
git -C "$w/simul" init -q -b main
git -C "$w/simul" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
git -C "$w/simul" worktree add -q "$w/wt" -b topic

# omp's config: quoted values, a comment, a prefix; another block's keys
# that must not count.
cat >"$agent/config.yaml" <<'YAML'
memory:
  backend: hindsight
other:
  apiUrl: http://wrong.test
hindsight:
  apiUrl: "http://hs.test:8888/"
  apiToken: 'sekrit-token' # the bearer
  bankId: demo-bank
  bankIdPrefix: pre
  recallTypes:
    - world
theme:
  dark: x
YAML

# The session store. session ID TITLE CWD AGE [USER]: a session file with
# a title, a header and (with USER) a prompt of yours, last written AGE
# seconds ago.
s=$store
session() {
	local f="$s/-$(basename "$3")/x_$1.jsonl"
	mkdir -p "$(dirname "$f")"
	{
		printf '{"type":"title","v":1,"title":"%s"}\n{"type":"session","version":3,"id":"%s","cwd":"%s"}\n' "$2" "$1" "$3"
		[ "${5:-}" != user ] || printf '{"type":"message","message":{"role":"user","content":"hi"}}\n'
	} >"$f"
	touch -t "$(stamp $((now - $4)))" "$f"
}
session s-kept "Kept work" "$w/simul" 7200 user          # in memory
session s-missed "Lost work" "$w/simul" 10800 user       # missed
session s-live "Running now" "$w/simul" 60 user          # too recent
session s-empty "No prompt" "$w/simul" 7200              # no prompt of yours
session s-old "Old work" "$w/simul" $((10 * 86400)) user # out of the window
session s-ran "Ran here" "$w/ran" 86400 user             # missed, no memories
session s-elsewhere "Elsewhere" "$w/live-only" 7200 user # not a Simul folder
session s-gone "Gone" "$w/old" 7200 user                 # gone folder: names old
# A long session: started 12 days ago, in memory 11 days ago, written to 2
# days ago. Its document predates the window but not the session.
f="$s/-simul/x_s-long.jsonl"
printf '{"type":"title","title":"Long work"}\n{"type":"session","id":"s-long","timestamp":"%s","cwd":"%s"}\n{"type":"message","message":{"role":"user"}}\n' \
	"$(jq -n -r --argjson s $((now - 12 * 86400)) '$s | todate | sub("Z$"; ".379Z")')" "$w/simul" >"$f"
touch -t "$(stamp $((now - 2 * 86400)))" "$f"
printf 'not json\n{"type":"message"}\n{"type":"message"}\n{"type":"session","id":"x","cwd":"%s"}\n' "$w/quiet" >"$s/-junk.jsonl"
mkdir -p "$s/-junk" && mv "$s/-junk.jsonl" "$s/-junk/d.jsonl"

# The bank. project:Big differs from Big's tag only in case; old's folder
# is gone; alias has no folder but every memory also carries another tag;
# live-only is live through the session store only.
data=$tmp/data.json
jq -n --argjson now "$now" --arg w "$w" '
	def iso($s): $s | todate | sub("Z$"; ".123456+00:00");
	{
	stats: { total_nodes: 12345 },
	tags: [
		{ tag: "project:simul", count: 227 }, { tag: "project:big", count: 50 }, { tag: "project:Big", count: 12 },
		{ tag: "project:app", count: 9 }, { tag: "project:live-only", count: 5 }, { tag: "project:old", count: 40 },
		{ tag: "project:alias", count: 30 }, { tag: "project:empty", count: 0 }],
	docs: [
		{ id: "d1", session_id: "s-kept", tags: ["project:simul"], updated_at: iso($now - 5000) },
		{ id: "d2", session_id: "s-older", tags: ["project:simul"], updated_at: iso($now - 5 * 86400) },
		{ id: "d3", session_id: "s-big", tags: ["project:big"], updated_at: iso($now - 20 * 86400) },
		{ id: "d4", session_id: "s-app", tags: ["project:app"], updated_at: iso($now - 86400) },
		{ id: "d5", session_id: "s-x", tags: ["project:live-only"], updated_at: iso($now - 600) },
		{ id: "d6", session_id: "s-long", tags: ["project:simul"], updated_at: iso($now - 11 * 86400) }],
	exact: { "project:Big": 7, "project:old": 40, "project:alias": 0 },
	models: [
		{ id: "project-decisions-simul", name: "Project Decisions", tags: ["project:simul"],
			last_refreshed_at: iso($now - 3600), last_refresh_failed_at: null, is_stale: true },
		{ id: "project-conventions-big", name: "Project Conventions", tags: ["project:big"],
			last_refreshed_at: iso($now - 3 * 86400), last_refresh_failed_at: null, is_stale: true },
		{ id: "project-decisions-app", name: "Project Decisions", tags: ["project:app"],
			last_refreshed_at: iso($now - 3 * 86400), last_refresh_failed_at: iso($now - 7200), is_stale: false },
		{ id: "user-preferences", name: "User Preferences", tags: [], last_refreshed_at: null, last_refresh_failed_at: null, is_stale: false }],
	failed: [
		{ operation_type: "retain", created_at: iso($now - 600) },
		{ operation_type: "refresh_mental_model", created_at: iso($now - 7200) },
		{ operation_type: "retain", created_at: iso($now - 3 * 86400) },
		{ operation_type: "retain", created_at: iso($now - 10 * 86400) }],
	pending: 3,
	recall: { "project:simul": { results: [
		{ text: "Older fact", type: "world", mentioned_at: iso($now - 9 * 86400), metadata: { session_id: "s-kept" } },
		{ text: "Newer fact", type: "world", mentioned_at: iso($now - 86400), metadata: { session_id: "s-kept" } },
		{ text: "An observation", type: "observation", mentioned_at: null, metadata: {} }] } }
}' >"$data"

# run NAME [ENV...] -- JSON: runs the provider with a clean environment;
# stdout, stderr and the exit status go to $tmp/run/NAME.{out,err,rc}, the
# stub's calls to NAME.log. Its temporary folder must be empty after.
run() {
	local name=$1
	shift
	local -a extra=()
	while [ "$1" != -- ]; do extra+=("$1"); shift; done
	shift
	: >"$tmp/run/$name.log"
	set +e
	printf '%s' "$1" | env -i HOME="$tmp/home" TMPDIR="$tmp/run/tmp" PATH="$tmp/bin:/usr/bin:/bin" \
		OMP_PROFILE=work PI_CODING_AGENT_DIR="$tmp/home/other-agent" XDG_DATA_HOME="$tmp/data" \
		HS_STUB_DATA="$data" HS_STUB_LOG="$tmp/run/$name.log" HS_STUB_BASE=http://hs.test:8888/v1/default/banks/pre-demo-bank \
		HS_STUB_TOKEN=sekrit-token HS_STUB_NOW="$now" ${extra[@]+"${extra[@]}"} \
		/bin/sh "$provider" >"$tmp/run/$name.out" 2>"$tmp/run/$name.err"
	echo $? >"$tmp/run/$name.rc"
	set -e
	[ -z "$(ls -A "$tmp/run/tmp")" ] || fail "$name left temporary files: $(ls -A "$tmp/run/tmp")"
}
rc() { cat "$tmp/run/$1.rc"; }
ok() { [ "$(rc "$1")" = 0 ] || fail "$1 exited $(rc "$1"): $(cat "$tmp/run/$1.err")"; }
# A failed run: exit 1, nothing on stdout, the reason on stderr.
refused() {
	local name=$1 why=$2
	[ "$(rc "$name")" = 1 ] || fail "$name: expected exit 1, got $(rc "$name"): $(head -c 300 "$tmp/run/$name.out")"
	[ ! -s "$tmp/run/$name.out" ] || fail "$name: a failed run wrote an answer: $(head -c 300 "$tmp/run/$name.out")"
	grep -qF -- "$why" "$tmp/run/$name.err" || fail "$name: stderr does not say '$why': $(cat "$tmp/run/$name.err")"
}

# --- Describe: the chip, its cols, view and refresh; no call.
run describe -- '{"simul_layer":1,"dirs":[],"forge":[]}'
ok describe
jq -e '
	.simul_layer == 3 and .label == "Hindsight" and .icon == "brain" and .every == 600 and has("wants") == false
	and ([.cols[] | [.id, .kind, .lines]] == [
		["units", "num", null], ["last", "age", null], ["missed", "num", true], ["models", "num", true], ["split", "num", true]])
	and .view == { shape: "table", head: ["missed", "split"], facts: ["units", "last", "missed"], start: ["models"] }
	and .options == { window: { label: "Failures", values: ["1h", "24h", "7d", "30d"], default: "24h" } }
	and .actions == [{ kind: "refresh" }] and has("dirs") == false' "$tmp/run/describe.out" >/dev/null \
	|| fail "describe answer: $(cat "$tmp/run/describe.out")"
[ ! -s "$tmp/run/describe.log" ] || fail "describe called Hindsight: $(cat "$tmp/run/describe.log")"
echo "ok   describe: chip, cols, table view, start page, the Failures option and refresh, without a Hindsight call"

run scoped HINDSIGHT_SCOPING=per-project -- '{"simul_layer":1,"dirs":[],"forge":[]}'
refused scoped "project tags need per-project-tagged"
echo "ok   another scoping fails the describe call"

# The first config file wins; no setting is taken from the fallback.
printf 'hindsight:\n  scoping: per-project\n' >"$agent/config.yml"
run config_order -- '{"simul_layer":1,"dirs":[],"forge":[]}'
refused config_order "project tags need per-project-tagged"
rm "$agent/config.yml"
echo "ok   config.yml takes precedence over config.yaml"

# --- A full run.
req=$(jq -n -c --arg w "$w" '{ simul_layer: 1, forge: [],
	dirs: ["\($w)/simul", "\($w)/wt", "\($w)/Big", "\($w)/a/app", "\($w)/b/app", "\($w)/ran", "\($w)/quiet", "\($w)/gone"] }')
run full -- "$req"
ok full
out=$tmp/run/full.out
jq -e --slurpfile chip "$tmp/run/describe.out" 'del(.dirs, .totals, .actions) == ($chip[0] | del(.actions))
	and .actions[0] == { kind: "refresh" } and (.actions[1] | .kind == "draft" and .prompt_from == "run" and .key == "lost")' "$out" >/dev/null \
	|| fail "the run does not repeat the describe answer with the lost-tag fix: $(jq -c 'del(.dirs)' "$out")"
jq -e --arg w "$w" '(.dirs | keys) == (["a/app", "b/app", "Big", "ran", "simul", "wt"] | map("\($w)/\(.)") | sort)' "$out" >/dev/null \
	|| fail "folders: $(jq -c '.dirs | keys' "$out")"
echo "ok   folders: those with memories or a missed session; none for a folder without them or one that is gone"

jq -e --arg w "$w" --argjson now "$now" '.dirs as $d |
	($d["\($w)/simul"] | .vals == { units: 227, models: 1, last: ($now - 5000), missed: 1 } and .tones == { missed: "bad" } and .weight == 3
		and .lines.missed == [{ key: "s-missed", text: "Lost work", sub: "ran 3h ago · not in memory · session s-missed", tone: "bad" }]
		and (.title | startswith("project:simul · 227 memories · last write 1h ago · 1 session of the last 7 days not in memory")))
	and ($d["\($w)/wt"] | .vals == { units: 227, models: 1, last: ($now - 5000) } and .quiet == true and .weight == 0)
	and ($d["\($w)/ran"] | .vals == { units: 0, models: 0, missed: 1 } and .lines.missed[0].key == "s-ran" and .weight == 3)' "$out" >/dev/null \
	|| fail "missed: $(jq -c --arg w "$w" '.dirs | with_entries(select(.key | test("/(simul|wt|ran)$")))' "$out")"
echo "ok   missed sessions: idle, recent, with a prompt and no document; not a running, empty, old or other folder's session"

# The session title is optional. A user message after the header still
# makes a session eligible, even when it comes after an assistant message.
session s-untitled "" "$w/ran" 14400
printf '%s\n' '{"type":"message","message":{"role":"assistant"}}' '{"type":"message","message":{"role":"user"}}' >>"$s/-ran/x_s-untitled.jsonl"
touch -t "$(stamp $((now - 14400)))" "$s/-ran/x_s-untitled.jsonl"
run untitled -- "$req"
ok untitled
jq -e --arg d "$w/ran" '.dirs[$d].lines.missed | map([.key,.text]) == [["s-untitled","Untitled session"],["s-ran","Ran here"]]' \
	"$tmp/run/untitled.out" >/dev/null || fail "missing an untitled session with a later prompt"
rm "$s/-ran/x_s-untitled.jsonl"
echo "ok   an untitled idle session with a later prompt counts as missed"

jq -e --arg w "$w" '.dirs as $d |
	($d["\($w)/simul"].lines.models == [{ key: "project-decisions-simul", text: "Project Decisions", sub: "refreshed 1h ago" }])
	and ($d["\($w)/Big"] | .tones.models == "warn"
		and .lines.models == [{ key: "project-conventions-big", text: "Project Conventions",
			sub: "refreshed 3d ago · stale: newer memories for over a day", tone: "warn" }])
	and ($d["\($w)/a/app"] | .tones.models == "bad" and .weight == 2
		and .lines.models[0].sub == "refreshed 3d ago · refresh failed 2h ago" and (.title | test("1 context model failed to refresh")))' "$out" >/dev/null \
	|| fail "models: $(jq -c '.dirs | map_values(.lines.models)' "$out")"
echo "ok   context models: fresh, stale for over a day (warn) and failed (bad); a stale model refreshed in the last day stays plain"

run capped_inventory HS_STUB_PAGE_LIMIT=2 -- "$req"
ok capped_inventory
jq -e --arg w "$w" '.dirs["\($w)/a/app"].tones.models == "bad" and .dirs["\($w)/Big"].vals.split == 1 and .totals[4].value == "2"' \
	"$tmp/run/capped_inventory.out" >/dev/null || fail "short tag and model pages lost the remaining inventory"
run stalled_inventory HS_STUB_PAGE_LIMIT=0 -- "$req"
refused stalled_inventory "the tags answer is out of shape"
jq '.models += [.models[0]]' "$data" >"$tmp/duplicate-model.json"
run duplicate_model HS_STUB_DATA="$tmp/duplicate-model.json" HS_STUB_PAGE_LIMIT=2 -- "$req"
refused duplicate_model "the mental models answer has repeated models"

jq -e --arg w "$w" '.dirs["\($w)/Big"] |
	.vals.units == 50 and .vals.split == 1 and .tones.split == "warn" and .weight == 2
	and (.lines.split | length == 1) and (.lines.split[0] | .key == "project:Big"
		and .sub == "7 memories only under this tag; recall here skips them"
		and .actions == [{ kind: "draft", prompt_from: "run", key: "merge", label: "Merge", icon: "merge",
			title: "Draft a first message for an agent that merges this tag into the folder tag" }])' "$out" >/dev/null \
	|| fail "split: $(jq -c --arg w "$w" '.dirs["\($w)/Big"]' "$out")"
echo "ok   split tag: a tag that differs only in case shows on the folder, with a Merge draft"

jq -e --arg w "$w" '([.dirs["\($w)/a/app"], .dirs["\($w)/b/app"]] | all(.vals.units == 9 and (.title | endswith("· shares its tag with 1 other folder"))))
	and all(.dirs[]; .tap.key == "brief" and .tap.prompt_from == "run" and .actions[0].key == "brief")' "$out" >/dev/null \
	|| fail "shared or brief: $(jq -c '.dirs | map_values([.title, .tap])' "$out")"
echo "ok   two folders with one tag and different roots say so; every folder offers a brief"

jq -e '.totals == [
	{ label: "Memories", value: "12.3k" },
	{ label: "Last write", value: "10m ago" },
	{ label: "Failed, 24h", value: "2", tone: "bad", sub: "1 refresh mental model · 1 retain" },
	{ label: "Queued", value: "3" },
	{ label: "Lost tags", value: "2", tone: "warn", sub: "old 40 · Big 7" }]' "$out" >/dev/null \
	|| fail "totals: $(jq -c .totals "$out")"
echo "ok   totals: failures of the last day by type, the queue, and lost tags (not aliased, live or empty tags)"

# omp lower-cases every letter, also under the C locale that env -i leaves.
mkdir -p "$w/Über ΟΔΟΣ"
jq '.tags += [{ tag: "project:über οδος", count: 8 }, { tag: "project:Über ΟΔΟΣ", count: 3 }]
	| .exact["project:Über ΟΔΟΣ"] = 3' "$data" >"$tmp/letters.json"
run letters HS_STUB_DATA="$tmp/letters.json" -- "$(jq -nc --arg d "$w/Über ΟΔΟΣ" '{ simul_layer: 1, dirs: [$d], forge: [] }')"
ok letters
jq -e --arg d "$w/Über ΟΔΟΣ" '.dirs[$d] | .vals.units == 8 and .vals.split == 1 and .lines.split[0].key == "project:Über ΟΔΟΣ"' \
	"$tmp/run/letters.out" >/dev/null || fail "letters beyond ASCII: $(jq -c '[.dirs, .totals[-1]]' "$tmp/run/letters.out")"
rmdir "$w/Über ΟΔΟΣ"
echo "ok   a folder name beyond ASCII gets omp's tag, and its split tag is found"

calls=$tmp/run/full.log
[ "$(grep -c -- 'start_date=' "$calls")" = 4 ] || fail "window reads: $(grep -- 'start_date=' "$calls")"
for t in simul big app ran; do grep -qF -- "/documents?tags=project%3A$t&start_date=" "$calls" || fail "no window read for $t"; done
# big has no document in the window: one newest read; ran has no memories.
[ "$(grep -c -- '/documents?tags=.*&limit=1$' "$calls")" = 1 ] || fail "newest reads: $(grep -- '&limit=1$' "$calls")"
[ "$(grep -c -- 'tags_match=exact' "$calls")" = 3 ] || fail "exact counts: $(grep -- 'tags_match=exact' "$calls")"
! grep -q sekrit "$calls" || fail "the token was on a command line"
echo "ok   calls: window reads per tag, one newest read, exact counts; the token only in the headers file"

# The retained session is behind 1,000 newer documents. A complete read
# still reports the genuinely missed session. An incomplete read reports
# neither, without hiding the missed session of another tag.
jq --arg newer "$(iso $((now - 4000)))" --arg older "$(iso $((now - 6000)))" '
	.docs += [range(0; 1497) | { id: "extra-\(.)", tags: ["project:simul"],
		updated_at: (if . < 1000 then $newer else $older end) }]
		+ [range(0; 501) | { id: "big-\(.)", tags: ["project:big"], updated_at: $older }]
	' "$data" >"$tmp/many_docs.json"
mkfifo "$tmp/page_gate"
jq '.tags += [range(9) | {tag: "project:extra\(.)", count: 1}]' "$tmp/many_docs.json" >"$tmp/page_tags.json"
run docs_paged HS_STUB_DATA="$tmp/page_tags.json" HS_STUB_PAGE_GATE="$tmp/page_gate" HS_STUB_SLOW='tags_match=exact' HS_STUB_SECONDS=8 -- "$req"
ok docs_paged
jq -e --arg d "$w/Big" '.totals[4].value == "2" and .dirs[$d].lines.split[0].actions[0].key == "merge"' "$tmp/run/docs_paged.out" >/dev/null \
	|| fail "a pending page blocked the split-tag check"
run docs_capped HS_STUB_DATA="$tmp/many_docs.json" HS_STUB_DOCS_LIMIT=500 -- "$req"
run docs_no_total HS_STUB_DATA="$tmp/many_docs.json" HS_STUB_DOCS_LIMIT=500 HS_STUB_DOCS_NO_TOTAL=1 -- "$req"
for r in docs_paged docs_capped docs_no_total; do
	ok "$r"
	jq -e --arg d "$w/simul" '.dirs[$d].lines.missed | map(.key) == ["s-missed"]' \
		"$tmp/run/$r.out" >/dev/null || fail "$r: did not find the retained session on a later page"
done
jq '(.tags[] | select(.tag == "project:simul") | .count) = 0' "$tmp/many_docs.json" >"$tmp/zero_count.json"
run docs_page2fail HS_STUB_DATA="$tmp/zero_count.json" HS_STUB_FAIL='&offset=999' -- "$req"
run docs_ignore_offset HS_STUB_DATA="$tmp/many_docs.json" HS_STUB_DOCS_IGNORE_OFFSET=1 -- "$req"
run docs_dup_first HS_STUB_DOCS_DUP_OFFSET=0 -- "$req"
run docs_dup_later HS_STUB_DATA="$tmp/many_docs.json" HS_STUB_DOCS_DUP_OFFSET=999 -- "$req"
run docs_no_end HS_STUB_DATA="$tmp/many_docs.json" HS_STUB_DOCS_LIMIT=500 HS_STUB_DOCS_NO_TOTAL=1 HS_STUB_FAIL='&offset=1499' -- "$req"
for r in docs_page2fail docs_ignore_offset docs_dup_first docs_dup_later docs_no_end; do
	ok "$r"
	jq -e --arg d "$w/simul" --arg ran "$w/ran" '
		(.dirs[$d] | .vals.missed == null and .lines.missed == null and .tones.missed == null
			and (.title | contains("missed sessions unknown")))
		and .dirs[$ran].lines.missed[0].key == "s-ran"' \
		"$tmp/run/$r.out" >/dev/null || fail "$r: incomplete documents did not leave the tag unknown"
	if [ "$r" != docs_page2fail ]; then
		jq -e --arg d "$w/wt" '.dirs[$d] | .title | contains("missed sessions unknown") | not' \
			"$tmp/run/$r.out" >/dev/null || fail "$r: a folder without due sessions shares the unknown status"
	fi
done
doc_reads() { grep -c -- 'tags=project%3Asimul&start_date=' "$tmp/run/$1.log"; }
for r in docs_paged docs_page2fail docs_ignore_offset; do
	[ "$(doc_reads "$r")" = 2 ] || fail "$r did not stop after two document pages"
done
[ "$(doc_reads docs_capped)" = 4 ] || fail "a 500-document cap did not take four overlapping pages"
[ "$(doc_reads docs_no_total)" = 5 ] || fail "a read without a total did not check the end"
[ "$(grep -c -- 'tags=project%3Abig&start_date=' "$tmp/run/docs_no_total.log")" = 1 ] \
	|| fail "a tag without due sessions read later document pages"
jq -e --arg d "$w/Big" --argjson last "$((now - 6000))" '.dirs[$d] |
	.vals.last == $last and .vals.missed == null and (.title | contains("missed sessions unknown") | not)' \
	"$tmp/run/docs_no_total.out" >/dev/null || fail "a tag without due sessions lost its last write or showed an unknown count"
run docs_draft HS_STUB_DATA="$tmp/many_docs.json" -- "$(jq -c '. + { act: { key: "lost" } }' <<<"$req")"
ok docs_draft
[ "$(doc_reads docs_draft)" = 1 ] || fail "a draft read later document pages"
echo "ok   document pages: capped pages advance; a failed or repeated page leaves the tag unknown"

# --- The Failures option sets the window of the Failed total; an unknown
# value is the default, 24h.
failed_total() { jq -c '.totals[2]' "$tmp/run/$1.out"; }
failed_value() { jq -r '.totals[2].value' "$tmp/run/$1.out"; }
page_reads() { grep -c -- '/operations?status=failed&' "$tmp/run/$1.log"; }
with() { jq -c --arg win "$1" '. + { options: { window: $win } }' <<<"$req"; }
for win in 1h 7d 30d 2h; do
	run "window_$win" -- "$(with "$win")"
	ok "window_$win"
done
run window_nl -- "$(jq -c '. + { options: { window: "1h\n" } }' <<<"$req")"
ok window_nl
[ "$(failed_total window_1h)" = '{"label":"Failed, 1h","value":"1","tone":"bad","sub":"1 retain"}' ] || fail "1h: $(failed_total window_1h)"
[ "$(failed_total window_7d)" = '{"label":"Failed, 7d","value":"3","tone":"bad","sub":"1 refresh mental model · 2 retain"}' ] \
	|| fail "7d: $(failed_total window_7d)"
[ "$(failed_total window_30d)" = '{"label":"Failed, 30d","value":"4","tone":"bad","sub":"1 refresh mental model · 3 retain"}' ] \
	|| fail "30d: $(failed_total window_30d)"
for r in window_2h window_nl; do
	[ "$(failed_total "$r")" = "$(failed_total full)" ] || fail "an unknown window ($r): $(failed_total "$r")"
done
# A short page ends the list: one read, even when its last failure is in the window.
[ "$(page_reads full) $(page_reads window_30d)" = "1 1" ] || fail "reads of a short page: $(page_reads full), $(page_reads window_30d)"
echo "ok   Failures option: 1h, 7d and 30d set the Failed total's window; an unknown value keeps 24h; a short page is one read"

# Paging: failed retains 10 minutes apart, the newest 5 minutes old, each
# with an id. Pages of 100 overlap by one; a read stops at the page that
# ends before the window or the list, or after 10 pages.
ops() {
	jq --argjson now "$now" --argjson n "$1" 'def iso($s): $s | todate | sub("Z$"; ".123456+00:00");
		.failed = [range(0; $n) | { id: "op-\(.)", operation_type: "retain", created_at: iso($now - 300 - 600 * .) }]' "$data"
}
many=$tmp/many.json
ops 1100 >"$many"
ops 150 >"$tmp/end.json"
jq '.failed[150].created_at = "2026-13-01T00:00:00.123456+00:00"' "$many" >"$tmp/bad.json"
# A batch and its 100 retains, all with one created_at.
jq --argjson now "$now" 'def iso($s): $s | todate | sub("Z$"; ".123456+00:00");
	.failed = [range(0; 101) | { id: "op-\(.)", operation_type: (if . == 0 then "batch_retain" else "retain" end), created_at: iso($now - 300) }]' \
	"$data" >"$tmp/tie.json"
run many_1h HS_STUB_DATA="$many" -- "$(with 1h)"
run many_24h HS_STUB_DATA="$many" -- "$req"
run many_7d HS_STUB_DATA="$many" -- "$(with 7d)"
run end_7d HS_STUB_DATA="$tmp/end.json" -- "$(with 7d)"
run stale_7d HS_STUB_DATA="$tmp/end.json" HS_STUB_FAILED_TOTAL=100 -- "$(with 7d)"
run double_24h HS_STUB_DATA="$many" HS_STUB_FAILED_DOUBLE=1 -- "$req"
run tie_24h HS_STUB_DATA="$tmp/tie.json" HS_STUB_FAILED_SHIFT=tie -- "$req"
run insert_24h HS_STUB_DATA="$many" HS_STUB_FAILED_SHIFT=insert -- "$req"
run remove_24h HS_STUB_DATA="$many" HS_STUB_FAILED_SHIFT=remove -- "$req"
run page2fail_24h HS_STUB_DATA="$many" HS_STUB_FAIL='offset=99' -- "$req"
run baddate_24h HS_STUB_DATA="$tmp/bad.json" -- "$req"
run draft_many HS_STUB_DATA="$many" -- "$(jq -c '. + { act: { key: "lost", dir: "", item: "" } }' <<<"$req")"
expect() {
	ok "$1"
	[ "$(failed_value "$1") $(page_reads "$1")" = "$2" ] || fail "$1: $(failed_total "$1"), $(page_reads "$1") reads; want $2"
}
expect many_1h "6 1"
expect many_24h "144+ 2"
expect many_7d "991+ 10"
expect end_7d "150+ 2"
expect stale_7d "150+ 2"
expect double_24h "100+ 2"
expect tie_24h "100+ 2"
[ "$(jq -r '.totals[2].sub' "$tmp/run/tie_24h.out")" = "1 batch retain · 99 retain" ] || fail "tie: $(failed_total tie_24h)"
expect insert_24h "100+ 2"
expect remove_24h "100+ 2"
expect page2fail_24h "100+ 2"
expect baddate_24h "100+ 2"
ok draft_many
[ "$(page_reads draft_many)" = 1 ] || fail "a draft read later pages: $(page_reads draft_many)"
[ "$(grep -- '/operations?status=failed&' "$tmp/run/many_7d.log" | grep -o 'offset=[0-9]*' | tr '\n' ' ')" \
	= "offset=0 offset=99 offset=198 offset=297 offset=396 offset=495 offset=594 offset=693 offset=792 offset=891 " ] \
	|| fail "page offsets: $(grep -- '/operations?status=failed&' "$tmp/run/many_7d.log" | grep -o 'offset=[0-9]*' | tr '\n' ' ')"
echo "ok   failed operations: overlapping pages to the window's or the list's end, at most 10, never for a draft, never exact (+); a moved list, a failed later read or a row that does not parse stops the paging"

# Project reads fail independently. A worktree shares a failed read, but
# only the folder with due sessions needs a warning about missed sessions.
run tagbad HS_STUB_BAD='tags=project%3Asimul&start' -- "$req"
run timeout HS_STUB_TIMEOUT='tags=project%3Asimul&start' -- "$req"
for r in tagbad timeout; do
	ok "$r"
	jq -e --arg w "$w" --slurpfile full "$out" '
		.dirs as $d | ($d["\($w)/simul"] |
			.vals == {units:227,models:1} and .lines.missed == null and .tones.missed == null
			and .items[0].tone == "warn" and (.items[0].text | contains("Missed sessions unknown"))
			and .tap.key == "brief" and (.title | contains("last write unknown")))
		and ($d["\($w)/wt"] | .vals.last == null and .items[0].text == "Last write unavailable" and .quiet == null)
		and $d["\($w)/ran"].lines.missed[0].key == "s-ran"
		and $d["\($w)/Big"].vals == $full[0].dirs["\($w)/Big"].vals
		and .totals[:5] == $full[0].totals and .totals[5].value == "2" and .totals[5].tone == "warn"
	' "$tmp/run/$r.out" >/dev/null || fail "$r: a failed read changed other tags or invented missed sessions"
done
run lastfail HS_STUB_FAIL='tags=project%3Abig&limit=1' -- "$req"
ok lastfail
jq -e --arg w "$w" '
	(.dirs["\($w)/Big"] | .vals.last == null and .vals.split == 1 and .items[0].tone == "warn")
	and .dirs["\($w)/simul"].vals.missed == 1
' "$tmp/run/lastfail.out" >/dev/null || fail "a failed fallback lost healthy facts"
# More tags than concurrent reads. Failed first reads must free their
# slots and never count a response body that curl left behind.
mkdir -p "$w"/queue{1..9}
jq '.tags += [range(1;10) | {tag: "project:queue\(.)", count: 2}]' "$data" >"$tmp/queue.json"
run queue HS_STUB_DATA="$tmp/queue.json" HS_STUB_TIMEOUT='tags=project%3Aqueue' -- \
	"$(jq -nc --args '{simul_layer: 1, dirs:$ARGS.positional}' "$w"/queue{1..9} "$w/simul")"
ok queue
jq -e --arg w "$w" '.totals[-1].value == "9" and .dirs["\($w)/simul"].vals.missed == 1
	and .dirs["\($w)/queue9"].items[0].tone == "warn"' "$tmp/run/queue.out" >/dev/null || fail "queued projects did not refresh"
mkdir -p "$w"/queue{10..17}
jq '.tags += [range(10;18) | {tag: "project:queue\(.)", count: 2}]' "$tmp/queue.json" >"$tmp/slow.json"
run slow HS_STUB_DATA="$tmp/slow.json" HS_STUB_SLOW='tags=project%3Aqueue1&start' HS_STUB_SECONDS=8 -- \
	"$(jq -nc --args '{simul_layer: 3, dirs:$ARGS.positional}' "$w"/queue{1..17})"
ok slow
jq -e --arg d "$w/queue1" '.dirs[$d].quiet and (.totals | length) == 5' "$tmp/run/slow.out" >/dev/null \
	|| fail "a slow project lost its results despite spare time"
run serial HS_STUB_SLOW='/operations?status=pending' HS_STUB_SECONDS=21 -- "$req"
ok serial
jq -e '.totals[3].value == "3"' "$tmp/run/serial.out" >/dev/null || fail "a queued bank read lost the refresh"
jq '.docs[0].updated_at = "unknown"' "$data" >"$tmp/badtime.json"
run badtime HS_STUB_DATA="$tmp/badtime.json" -- "$(jq -nc --arg d "$w/simul" '{simul_layer:3, dirs:[$d]}')"
ok badtime
jq -e '.totals[1].value == "unknown"' "$tmp/run/badtime.out" >/dev/null || fail "a malformed last write is not an empty bank"
jq -e --arg d "$w/simul" '.dirs[$d] | (.lines.missed | map(.key)) == ["s-missed"]
	and .vals.last == null and (.title | contains("last write unknown"))' "$tmp/run/badtime.out" >/dev/null \
	|| fail "a bad timestamp hid a valid session check"
run outage HS_STUB_FAIL='/documents?tags=' -- "$req"
refused outage "no project answered"
echo "ok   project failures, malformed replies and timeouts leave other folders intact; a complete outage keeps the last snapshot"

# The lost-tag check has its own coverage. Do not offer to move tags on
# the strength of a partial count, or merge an unconfirmed split tag.
run tagfail HS_STUB_FAIL='tags=project%3Aold' -- "$req"
ok tagfail
jq -e --arg w "$w" '.totals[4].value == "1+" and .totals[4].tone == "warn" and (.totals[4].sub | contains("Partial"))
	and [.actions[].kind] == ["refresh"] and .dirs["\($w)/Big"].lines.split[0].actions[0].key == "merge"
	and .dirs["\($w)/simul"].vals.missed == 1' "$tmp/run/tagfail.out" >/dev/null || fail "unchecked lost tag"
run splitbad HS_STUB_BAD='tags=project%3ABig&tags_match' -- "$req"
ok splitbad
jq -e --arg d "$w/Big" '.dirs[$d] | .vals.split == null and .lines.split == null and .items[0].text == "Split tag check incomplete"
	and (.title | contains("split tag check incomplete"))' \
	"$tmp/run/splitbad.out" >/dev/null || fail "unchecked split tag"
echo "ok   incomplete lost and split checks hide only the affected drafts"

# Expire the optional budget after the fallback newest document read.
# A session folder outside the request must not turn into a lost tag.
mkdir "$tmp/clock"
cat >"$tmp/clock/date" <<'SH'
#!/bin/sh
if [ "$1" = +%s ] && grep -q 'tags=project%3Abig&limit=1$' "$HS_STUB_LOG"; then
	echo $(( HS_CLOCK_START + HS_CLOCK_ELAPSED ))
else
	if [ "$1" = +%s ]; then echo "$HS_CLOCK_START"; else exec /bin/date "$@"; fi
fi
SH
chmod +x "$tmp/clock/date"
run late PATH="$tmp/clock:$tmp/bin:/usr/bin:/bin" HS_CLOCK_START="$now" HS_CLOCK_ELAPSED=22 -- "$req"
ok late
jq -e --arg d "$w/Big" '.totals[4].value == "2" and .dirs[$d].lines.split[0].actions[0].key == "merge"' \
	"$tmp/run/late.out" >/dev/null || fail "the paging cutoff hid a confirmed split tag"
run budget PATH="$tmp/clock:$tmp/bin:/usr/bin:/bin" HS_CLOCK_START="$now" HS_CLOCK_ELAPSED=60 -- "$req"
ok budget
jq -e --arg w "$w" '
	.dirs["\($w)/simul"].vals.missed == 1 and .dirs["\($w)/Big"].vals.last != null
	and .totals[4].value == "0+" and .totals[4].tone == "warn"
	and [.actions[].kind] == ["refresh"]
' "$tmp/run/budget.out" >/dev/null || fail "an expired tag scan changed project facts or gave a false lost count"
run firstpage HS_STUB_TIMEOUT='/operations?status=pending' -- "$req"
refused firstpage "reading the queued operations failed"
echo "ok   current projects refresh before the lost-tag scan; a failed shared bank read still fails the run"

# Oversized context models cannot displace the other projects.
jq '.models[0].name = ("x" * 600000)' "$data" >"$tmp/large.json"
run large HS_STUB_DATA="$tmp/large.json" -- "$req"
ok large
[ "$(wc -c <"$tmp/run/large.out")" -le 1048576 ] && jq -e --arg w "$w" '
	(.dirs["\($w)/simul"] | .vals.units == 227 and .items[0].tone == "warn" and .lines == null)
	and .dirs["\($w)/Big"].lines.split[0].key == "project:Big"
' "$tmp/run/large.out" >/dev/null || fail "oversized models hid the other lists"
echo "ok   oversized project lists keep counts and leave smaller lists intact"

# --- Simul's parser takes the answer.
long_string() {
	local text eq=""
	text=$(cat "$1")
	while [[ "$text" == *"]$eq]"* ]]; do eq="$eq="; done
	printf '[%s[\n%s]%s]' "$eq" "$text" "$eq"
}
{
	echo 'local DESCRIBE = '"$(long_string "$tmp/run/describe.out")"
	echo 'local FULL = '"$(long_string "$out")"
	echo 'local PARTIAL = '"$(long_string "$tmp/run/timeout.out")"
	cat <<'LUA'
local Layers = require("./lib/layers")
local J = require("./lib/ojson")
local function plain(v: any): any
	if v == J.null then return nil end
	if J.is_obj(v) then
		local t = {}
		for _, k in v.keys do t[k] = plain(v.map[k]) end
		return t
	elseif J.is_arr(v) then
		local t = {}
		for i, x in v.items do t[i] = plain(x) end
		return t
	elseif J.is_num(v) then
		return J.number(v)
	end
	return v
end
local function decode(text: string): any
	local v, err = J.decode(text)
	assert(err == nil, err)
	return plain(v)
end
local function check(cond: boolean, what: string)
	if not cond then error("FAIL " .. what, 2) end
end
local describe, full = decode(DESCRIBE), decode(FULL)
check(Layers.provider_take("hindsight", describe, false) == nil, "the describe answer is refused")
check(Layers.provider_take("hindsight", full, true, nil, true) == nil, "the run is refused")
local p = Layers.provider("hindsight") :: any
check(p.label == "Hindsight" and p.icon == "brain" and p.every == 600, "chip")
check(#p.cols == 5, "cols")
check(p.view.shape == "table" and p.view.start[1] == "models", "view")
check(#p.totals == 5 and p.totals[5].sub == "old 40 · Big 7", "totals")
check(#p.actions == 2 and p.actions[2].kind == "draft" and p.actions[2].key == "lost", "the lost-tag fix")
local opt = (p.options or {})[1]
check(p.options ~= nil and #p.options == 1 and opt.id == "window" and opt.label == "Failures"
	and table.concat(opt.values, " ") == "1h 24h 7d 30d" and opt.default == "24h", "the Failures option")
local folders = 0
for dir, raw in full.dirs do
	folders += 1
	local f = p.dirs[dir]
	check(f ~= nil, "folder " .. dir)
	for _, id in { "units", "last", "missed", "models", "split" } do
		check(f.vals[id] == raw.vals[id], `{id} of {dir}`)
	end
	check(f.quiet == raw.quiet and f.weight == raw.weight and f.title == raw.title, "quiet, weight, title " .. dir)
	check(f.tap ~= nil and f.tap.kind == "draft" and f.tap.key == "brief", "brief tap of " .. dir)
	for _, id in { "missed", "models", "split" } do
		local want = (raw.lines or {})[id] or {}
		local got = (f.lines or {})[id] or {}
		check(#got == #want, `{id} lines of {dir}`)
		for i, it in want do
			check(got[i].key == it.key and got[i].sub == it.sub and got[i].tone == it.tone, `{id} line {i} of {dir}`)
		end
	end
	local split = ((f.lines or {}).split or {})[1]
	if split then
		check(split.actions and #split.actions == 1 and split.actions[1].key == "merge", "merge action of " .. dir)
	end
end
check(folders == 6, "six folders")
print("ok   Layers.provider_take keeps every col, value, total, line and draft of the actual answer")
local partial = decode(PARTIAL)
check(Layers.provider_take("hindsight", partial, true, nil, true) == nil, "partial run refused")
local mixed = Layers.provider("hindsight") :: any
check(mixed.totals[6].label == "Partial folders", "partial coverage")
for dir, raw in partial.dirs do
	local f = mixed.dirs[dir]
	if raw.items then
		check(f.items[1].tone == "warn" and not f.vals.last and not f.vals.missed and not f.lines.missed, "stale facts: " .. dir)
	else
		check(f.vals.units == raw.vals.units and f.tap.key == "brief", "healthy folder: " .. dir)
	end
end
print("ok   Simul replaces stale facts with warnings while healthy folders keep their briefs")
LUA
} >"$tmp/take.luau"
cp -R lib "$tmp/lib"
(cd "$tmp" && luau take.luau) || fail "Layers.provider_take did not take the answer"

# --- Drafts.
act() { jq -c --arg k "$1" --arg d "$2" --arg i "$3" '. + { act: { key: $k, dir: $d, item: $i } }' <<<"$req"; }
run brief -- "$(act brief "$w/wt" "")"
ok brief
jq -e --arg w "$w" '.simul_layer == 3 and .cwd == "\($w)/wt" and (.prompt | type == "string")' "$tmp/run/brief.out" >/dev/null \
	|| fail "brief: $(cat "$tmp/run/brief.out")"
jq -r .prompt "$tmp/run/brief.out" >"$tmp/brief.txt"
grep -qF 'Briefing from omp memory (Hindsight, project:simul)' "$tmp/brief.txt" || fail "brief head: $(cat "$tmp/brief.txt")"
day() { jq -n -r --argjson s "$1" '$s | todate | .[0:10]'; }
[ "$(grep -E '^- .*(fact|observation)$' "$tmp/brief.txt" | tr '\n' '|')" = "- $(day $((now - 86400))): Newer fact|- $(day $((now - 9 * 86400))): Older fact|- An observation|" ] \
	|| fail "brief facts, newest first, undated last: $(cat "$tmp/brief.txt")"
grep -qF -- '- Kept work · session s-kept · 2 of the facts above (omp --resume s-kept)' "$tmp/brief.txt" || fail "brief sessions: $(cat "$tmp/brief.txt")"
tail -n 1 "$tmp/brief.txt" | grep -qx 'Task: ' || fail "brief ends without a task line"
[ "$(wc -l <"$tmp/run/brief.log" | tr -d ' ')" = 1 ] || fail "a brief makes one call: $(cat "$tmp/run/brief.log")"
echo "ok   brief: one recall on the folder's tag (a worktree's main checkout), facts newest first, the sessions they came from"

jq '.recall["project:simul"].results = ([range(15) | {text:"Earlier", mentioned_at:"2026-01-01", metadata:{session_id:"early"}}]
	+ [{text:"Latest", mentioned_at:"2026-01-02", metadata:{session_id:"late"}}])' "$data" >"$tmp/brief-many.json"
run brief_many HS_STUB_DATA="$tmp/brief-many.json" -- "$(act brief "$w/wt" "")"
ok brief_many
jq -e '.prompt | contains("Latest") and contains("session early · 14 of the facts above")' \
	"$tmp/run/brief_many.out" >/dev/null || fail "brief counted facts outside the displayed selection"

run brief_empty -- "$(act brief "$w/quiet" "")"
ok brief_empty
jq -r .prompt "$tmp/run/brief_empty.out" | grep -qF 'Memory has nothing on this project yet.' || fail "empty brief: $(cat "$tmp/run/brief_empty.out")"
echo "ok   brief of a folder without memories says so"

run lost -- "$(act lost "" "")"
ok lost
jq -e --arg home "$tmp/home" '.cwd == $home' "$tmp/run/lost.out" >/dev/null || fail "lost cwd: $(jq -c .cwd "$tmp/run/lost.out")"
jq -r .prompt "$tmp/run/lost.out" >"$tmp/lost.txt"
grep -qxF -- "- project:old: 40 / 40; omp ran in $w/old" "$tmp/lost.txt" || fail "lost list: $(cat "$tmp/lost.txt")"
grep -qxF -- "- project:Big: 7 / 12" "$tmp/lost.txt" || fail "lost list: $(cat "$tmp/lost.txt")"
! grep -q 'project:alias\|project:live-only' "$tmp/lost.txt" || fail "lost list has a covered tag"
grep -qF 'wait for my yes before any write' "$tmp/lost.txt" || fail "lost: no confirmation step"
grep -qF 'PATCH http://hs.test:8888/v1/default/banks/pre-demo-bank/documents/<id> with {"add_tags": ["<new>"]}' "$tmp/lost.txt" || fail "lost: no PATCH step"
grep -qF -- "omp's session store in $store" "$tmp/lost.txt" || fail "lost: wrong session store"
grep -qF -- "hindsight.apiToken in $agent/config.yaml" "$tmp/lost.txt" || fail "lost: wrong config file"
! grep -q sekrit "$tmp/lost.txt" || fail "the lost-tag draft holds the token"
echo "ok   lost-tag fix: every lost tag with its counts and old folder, a plan first, the token out of the prompt"

jq '.tags += [range(10) | {tag: ("project:" + ("x" * 850) + tostring), count:1}]
	| reduce .tags[].tag as $tag (.; .exact[$tag] //= 1)' "$data" >"$tmp/lost-many.json"
run lost_many HS_STUB_DATA="$tmp/lost-many.json" -- "$(act lost "" "")"
ok lost_many
jq -e '.prompt | length <= 8000 and contains("more tags omitted") and contains("wait for my yes before any write")' \
	"$tmp/run/lost_many.out" >/dev/null || fail "the lost-tag list displaced the confirmation step"

run merge -- "$(act merge "$w/Big" project:Big)"
ok merge
jq -e --arg w "$w" '.cwd == "\($w)/Big" and (.prompt | startswith("The Hindsight tag project:Big differs from this folder'"'"'s tag project:big only in case"))' \
	"$tmp/run/merge.out" >/dev/null || fail "merge: $(cat "$tmp/run/merge.out")"
echo "ok   merge: the split tag into the folder's tag, in that folder"

# --- Failures: the run exits 1, writes nothing and says why.
run down HS_STUB_DOWN=1 -- "$req"
refused down "reading the bank pre-demo-bank at http://hs.test:8888 failed: curl: (7)"
run token HS_STUB_TOKEN=other -- "$req"
refused token "error: 401"
run lostfail HS_STUB_FAIL='tags=project%3Aold' -- "$(act lost "" "")"
refused lostfail "the lost-tag check is incomplete"
run mergefail HS_STUB_BAD='tags=project%3ABig&tags_match' -- "$(act merge "$w/Big" project:Big)"
refused mergefail "cannot confirm the split tag"
run modelsbad HS_STUB_BAD='/mental-models' -- "$req"
refused modelsbad "the mental models answer is out of shape"
jq '.tags[0].count = -1' "$data" >"$tmp/badcount.json"
run badcount HS_STUB_DATA="$tmp/badcount.json" -- "$req"
refused badcount "the tags answer is out of shape"
jq '.models[1].is_stale = "true"' "$data" >"$tmp/bad-stale.json"
run bad_stale HS_STUB_DATA="$tmp/bad-stale.json" -- "$req"
refused bad_stale "the mental models answer is out of shape"
jq '., (.stats.total_nodes = 0)' "$data" >"$tmp/double-bank.json"
run double_bank HS_STUB_DATA="$tmp/double-bank.json" -- "$req"
refused double_bank "out of shape"
jq '.failed = [{ operation_type: "retain", created_at: "unknown" }]' "$data" >"$tmp/bad-first.json"
run bad_first HS_STUB_DATA="$tmp/bad-first.json" -- "$req"
refused bad_first "the operations answer is out of shape"
run recallfail HS_STUB_FAIL='/memories/recall' -- "$(act brief "$w/simul" "")"
refused recallfail "the recall for project:simul failed"
run late HINDSIGHT_LAYER_DEADLINE_S=0 -- "$req"
refused late "the run took over 0 seconds"
echo "ok   failures: no server, a refused token, failed or malformed reads, a failed recall and the deadline exit 1 with the reason"

# --- The environment wins over the config file.
run env HINDSIGHT_API_URL=http://env.test HS_STUB_BASE=http://env.test/v1/default/banks/pre-other HINDSIGHT_BANK_ID=other -- "$req"
ok env
echo "ok   HINDSIGHT_API_URL and HINDSIGHT_BANK_ID override the config file"

# --- A user:password@ in the URL (made up): curl gets it percent-decoded as
# Basic auth in the header file, a set token wins over it, and it is in no
# command line, message or draft.
secret='http://me:FAKE%3Apw%40x%c3%a9@hs.test:8888'
basic="Authorization: Basic $(printf 'me:FAKE:pw@x\303\251' | base64)"
cp "$agent/config.yaml" "$tmp/config.keep"
sed '/apiToken/d' "$tmp/config.keep" >"$agent/config.yaml"
run basic HINDSIGHT_API_URL="$secret" HS_STUB_TOKEN= HS_STUB_AUTH="$basic" -- "$(act lost "" "")"
ok basic
jq -r .prompt "$tmp/run/basic.out" >"$tmp/basic.txt"
grep -qF 'GET http://hs.test:8888/v1/default/banks/pre-demo-bank/documents' "$tmp/basic.txt" || fail "basic: draft URL: $(cat "$tmp/basic.txt")"
grep -qF 'from the URL in HINDSIGHT_API_URL in your shell' "$tmp/basic.txt" || fail "basic: the draft does not say where the credentials are"
run basic_down HINDSIGHT_API_URL="$secret" HS_STUB_DOWN=1 -- "$req"
refused basic_down "at http://hs.test:8888 failed"
! grep -q 'FAKE' "$tmp"/run/basic*.out "$tmp"/run/basic*.err "$tmp"/run/basic*.log || fail "basic: the password got out"
run basic_slash HINDSIGHT_API_URL='http://me:FAKE/pw@hs.test:8888' -- "$req"
refused basic_slash "percent-encode"
! grep -q 'FAKE' "$tmp/run/basic_slash.err" "$tmp/run/basic_slash.log" || fail "basic: a malformed URL's password got out"
cp "$tmp/config.keep" "$agent/config.yaml"
run path_at HINDSIGHT_API_URL=http://hs.test/t/@team HS_STUB_BASE=http://hs.test/t/@team/v1/default/banks/pre-demo-bank -- "$req"
ok path_at
run basic_token HINDSIGHT_API_URL="$secret" -- "$(act lost "" "")"
ok basic_token
! grep -q 'FAKE' "$tmp/run/basic_token.out" "$tmp/run/basic_token.log" || fail "basic: the password got out beside a token"
echo "ok   URL credentials: Basic auth from the header file, a token wins, never on a command line or in a message or draft"

# --- omp's .env files: the agent folder's, the config root's, then ~/.env,
# after the environment and before the config file.
root=${agent%/agent}
printf '#HINDSIGHT_API_TOKEN=no\nHINDSIGHT_API_TOKEN=old\nHINDSIGHT_API_TOKEN_2=no\r\n export HINDSIGHT_API_TOKEN = "from # agent" # note\r\nHINDSIGHT_BANK_ID=\n' >"$agent/.env"
printf "HINDSIGHT_API_TOKEN=from-root\nHINDSIGHT_BANK_ID='root-bank'\n" >"$root/.env"
printf 'HINDSIGHT_API_TOKEN=from-home # note\nHINDSIGHT_BANK_ID=home-bank\nHINDSIGHT_API_URL=http://home.test\n' >"$tmp/home/.env"
stub=http://home.test/v1/default/banks
run env_agent HS_STUB_TOKEN="from # agent" HS_STUB_BASE="$stub/pre-root-bank" -- "$(act lost "" "")"
ok env_agent
jq -r .prompt "$tmp/run/env_agent.out" >"$tmp/env_agent.txt"
grep -qF "The token is HINDSIGHT_API_TOKEN in $agent/.env (" "$tmp/env_agent.txt" || fail "lost: wrong place of the .env token"
! grep -q 'from # agent' "$tmp/env_agent.txt" "$tmp/run/env_agent.log" || fail "the .env token is in the draft or on a command line"
run env_process HINDSIGHT_API_TOKEN=from-process HS_STUB_TOKEN=from-process HS_STUB_BASE="$stub/pre-root-bank" -- "$(act lost "" "")"
ok env_process
jq -r .prompt "$tmp/run/env_process.out" | grep -qF "The token is HINDSIGHT_API_TOKEN in your shell's environment (" || fail "lost: wrong place of the environment's token"
# A byte order mark; a line inside another key's quoted value is no setting.
printf '\357\273\277HINDSIGHT_API_TOKEN=after-bom\nNOTE="a \\" b\nHINDSIGHT_API_TOKEN=inside\nc" # end\nOPEN="no end\n' >"$agent/.env"
run env_quoted HS_STUB_TOKEN=after-bom HS_STUB_BASE="$stub/pre-root-bank" -- "$req"
ok env_quoted
rm "$agent/.env"
run env_root HS_STUB_TOKEN=from-root HS_STUB_BASE="$stub/pre-root-bank" -- "$req"
ok env_root
rm "$root/.env"
run env_home HS_STUB_TOKEN=from-home HS_STUB_BASE="$stub/pre-home-bank" -- "$req"
ok env_home
rm "$tmp/home/.env"
echo "ok   omp's .env files: agent folder, config root, home; after the environment, before the config file; the token out of the draft; a byte order mark and values over several lines"
