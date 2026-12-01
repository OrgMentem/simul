#!/bin/bash
# The Hindsight layer provider (layers/hindsight.sh) against a stub curl
# (tests/fixtures/hindsight/curl) that answers Hindsight's calls from a
# generated bank, with Git folders, a linked worktree, folders that share a
# tag, an omp config and session store in a temporary home. Then Simul's
# own parser (Layers.provider_take) takes the provider's actual answer.
set -eu
cd "$(dirname "$0")/.."
tmp=$(mktemp -d /tmp/simul-hindsight-test.XXXXXX)
trap 'rm -rf "$tmp"' EXIT
provider=$PWD/layers/hindsight.sh
mkdir -p "$tmp/bin" "$tmp/run/tmp" "$tmp/home/.omp/agent/sessions"
ln -s "$PWD/tests/fixtures/hindsight/curl" "$tmp/bin/curl"
[ -x /usr/bin/jq ] || { echo "FAIL the test needs /usr/bin/jq"; exit 1; }

fail() { echo "FAIL $*"; exit 1; }

now=$(date +%s)
iso() { jq -n -r --argjson s "$1" '$s | todate | sub("Z$"; ".123456+00:00")'; }

# Folders. simul is a Git repo, wt its linked worktree under another name
# (both project:simul, one root); Big is a plain folder (project:big); a/app
# and b/app are two folders with one tag (project:app); ran has no memories
# but a recent session; quiet has no memories; gone does not exist.
w=$tmp/w
mkdir -p "$w/simul" "$w/Big" "$w/a/app" "$w/b/app" "$w/ran" "$w/quiet" "$w/live-only"
git -C "$w/simul" init -q -b main
git -C "$w/simul" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
git -C "$w/simul" worktree add -q "$w/wt" -b topic

# omp's config: quoted values, a comment, a prefix; another block's keys
# that must not count.
cat >"$tmp/home/.omp/agent/config.yml" <<'YAML'
memory:
  backend: hindsight
other:
  apiUrl: http://wrong.test
hindsight:
  apiUrl: "http://hs.test:8888/"
  apiToken: 'sekrit-token' # the bearer
  bankId: user
  bankIdPrefix: pre
  recallTypes:
    - world
theme:
  dark: x
YAML

# The session store: sessions in live-only (a folder Simul does not send)
# and in old (gone); a session folder holds sessions of two folders; a file
# without a header and a broken line are skipped.
s=$tmp/home/.omp/agent/sessions
mkdir -p "$s/-live" "$s/-old" "$s/-junk"
printf '{"type":"title","v":1}\n{"type":"session","version":3,"id":"1","cwd":"%s"}\n{"type":"message"}\n' "$w/live-only" >"$s/-live/a.jsonl"
printf '{"type":"title","v":1}\n{"type":"session","version":3,"id":"2","cwd":"%s"}\n' "$w/old" >"$s/-live/b.jsonl"
printf '{"type":"session","version":3,"id":"3","cwd":"%s"}\n' "$w/old" >"$s/-old/c.jsonl"
printf 'not json\n{"type":"message"}\n{"type":"message"}\n{"type":"session","cwd":"%s"}\n' "$w/quiet" >"$s/-junk/d.jsonl"

# The bank. project:Big differs from Big's tag only in case; old's folder
# is gone; alias has no folder but every memory also carries another tag;
# live-only is live through the session store only.
data=$tmp/data.json
jq -n --arg newest "$(iso $((now - 7200)))" --arg simul "$(iso $((now - 5 * 86400)))" \
	--arg big "$(iso $((now - 7200)))" --arg app "$(iso $((now - 86400)))" '{
	stats: { total_nodes: 12345, last_memory_write_at: "2000-01-01T00:00:00+00:00" },
	newest: { items: [{ updated_at: $newest }] },
	tags: [
		{ tag: "project:simul", count: 227 }, { tag: "project:big", count: 50 }, { tag: "project:Big", count: 12 },
		{ tag: "project:app", count: 9 }, { tag: "project:live-only", count: 5 }, { tag: "project:old", count: 40 },
		{ tag: "project:alias", count: 30 }, { tag: "project:empty", count: 0 }],
	last: { "project:simul": $simul, "project:big": $big, "project:app": $app },
	exact: { "project:Big": 7, "project:old": 40, "project:alias": 0 }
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
		HS_STUB_DATA="$data" HS_STUB_LOG="$tmp/run/$name.log" HS_STUB_BASE=http://hs.test:8888/v1/default/banks/pre-user \
		HS_STUB_TOKEN=sekrit-token ${extra[@]+"${extra[@]}"} \
		/bin/sh "$provider" >"$tmp/run/$name.out" 2>"$tmp/run/$name.err"
	echo $? >"$tmp/run/$name.rc"
	set -e
	[ -z "$(ls -A "$tmp/run/tmp")" ] || fail "$name left temporary files: $(ls -A "$tmp/run/tmp")"
}
rc() { cat "$tmp/run/$1.rc"; }
# A failed run: exit 1, nothing on stdout, the reason on stderr.
refused() {
	local name=$1 why=$2
	[ "$(rc "$name")" = 1 ] || fail "$name: expected exit 1, got $(rc "$name"): $(head -c 300 "$tmp/run/$name.out")"
	[ ! -s "$tmp/run/$name.out" ] || fail "$name: a failed run wrote an answer: $(head -c 300 "$tmp/run/$name.out")"
	grep -qF -- "$why" "$tmp/run/$name.err" || fail "$name: stderr does not say '$why': $(cat "$tmp/run/$name.err")"
}

# --- Describe: the chip, its cols, view, context and refresh; no call.
run describe -- '{"simul_layer":1,"dirs":[],"forge":[]}'
[ "$(rc describe)" = 0 ] || fail "describe exited $(rc describe): $(cat "$tmp/run/describe.err")"
jq -e '
	.simul_layer == 3 and .label == "Hindsight" and .icon == "brain" and .every == 600 and .wants == ["past"]
	and ([.cols[] | { id, kind, lines }] == [
		{ id: "units", kind: "num", lines: null }, { id: "last", kind: "age", lines: null }, { id: "split", kind: "num", lines: true }])
	and .view == { shape: "table", head: ["split"], facts: ["units", "last"] } and .actions == [{ kind: "refresh" }]
	and has("dirs") == false' "$tmp/run/describe.out" >/dev/null || fail "describe answer: $(cat "$tmp/run/describe.out")"
[ ! -s "$tmp/run/describe.log" ] || fail "describe called Hindsight: $(cat "$tmp/run/describe.log")"
echo "ok   describe: chip, cols, table view, past context and refresh, without a Hindsight call"

# --- Another scoping: no chip.
run scoped HINDSIGHT_SCOPING=per-project -- '{"simul_layer":1,"dirs":[],"forge":[]}'
refused scoped "project tags need per-project-tagged"
echo "ok   another scoping fails the describe call"

# --- A full run. Simul's past context: simul ran 1 hour ago (5 days after
# its last write: lags); Big 1 minute ago (its last write 2 hours ago: no
# lag); ran 3 days ago with no write (lags); a/app 10 days ago (too old).
req=$(jq -n -c --argjson now "$now" --arg w "$w" '{ simul_layer: 1, forge: [],
	dirs: ["\($w)/simul", "\($w)/wt", "\($w)/Big", "\($w)/a/app", "\($w)/b/app", "\($w)/ran", "\($w)/quiet", "\($w)/gone"],
	context: { past: {
		"\($w)/simul": { sessions: 4, last_at: ($now - 3600) },
		"\($w)/Big": { sessions: 1, last_at: ($now - 60) },
		"\($w)/ran": { sessions: 1, last_at: ($now - 3 * 86400) },
		"\($w)/a/app": { sessions: 1, last_at: ($now - 10 * 86400) } } } }')
run full -- "$req"
[ "$(rc full)" = 0 ] || fail "full run exited $(rc full): $(cat "$tmp/run/full.err")"
out=$tmp/run/full.out
jq -e --slurpfile chip "$tmp/run/describe.out" 'del(.dirs, .totals) == $chip[0]' "$out" >/dev/null \
	|| fail "the run does not repeat the describe answer: $(jq -c 'del(.dirs)' "$out")"
jq -e --arg w "$w" '(.dirs | keys) == (["a/app", "b/app", "Big", "ran", "simul", "wt"] | map("\($w)/\(.)") | sort)' "$out" >/dev/null \
	|| fail "folders: $(jq -c '.dirs | keys' "$out")"
echo "ok   folders: those with memories, a split tag or a lag; none for a folder without them or one that is gone"

jq -e --arg w "$w" --argjson now "$now" '.dirs as $d |
	($d["\($w)/simul"] | .vals == { units: 227, last: ($now - 5 * 86400) } and .tones == { last: "bad" } and .weight == 3
		and (has("quiet") | not) and (.title | startswith("project:simul · 227 memories · last write 5d ago · omp ran here 1h ago")))
	and ($d["\($w)/wt"] | .vals.units == 227 and .tones == {} and .weight == 0 and .quiet == true
		and .title == "project:simul · 227 memories · last write 5d ago")
	and ($d["\($w)/ran"] | .vals == { units: 0 } and .tones == { last: "bad" } and .weight == 3
		and .title == "project:ran · 0 memories · no write · omp ran here 3d ago, after the last write")' "$out" >/dev/null \
	|| fail "lag: $(jq -c --arg w "$w" '.dirs | with_entries(select(.key | test("/(simul|wt|ran)$")))' "$out")"
echo "ok   lag: a recent session over 12 hours after the last write (or with none) is bad; the worktree maps to its main checkout"

jq -e --arg w "$w" '.dirs["\($w)/Big"] |
	.vals.units == 50 and .vals.split == 1 and .tones == { split: "warn" } and .weight == 2 and (has("quiet") | not)
	and .lines == { split: [{ key: "project:Big", text: "project:Big", tone: "warn",
		sub: "7 memories only under this tag; recall here skips them" }] }
	and (.title | endswith("· 7 memories only under 1 split tag"))' "$out" >/dev/null \
	|| fail "split: $(jq -c --arg w "$w" '.dirs["\($w)/Big"]' "$out")"
echo "ok   split tag: a tag that differs only in case shows on the folder, with its lines"

jq -e --arg w "$w" '[.dirs["\($w)/a/app"], .dirs["\($w)/b/app"]] | all(.vals.units == 9 and .quiet == true
	and (.title | endswith("· shares its tag with 1 other folder")))' "$out" >/dev/null \
	|| fail "shared: $(jq -c '.dirs | map_values(.title)' "$out")"
echo "ok   two folders with one tag and different roots say so"

jq -e '.totals == [
	{ label: "Memories", value: "12.3k" },
	{ label: "Last write", value: "2h ago" },
	{ label: "Orphan tags", value: "2", tone: "warn", sub: "old 40 · Big 7" }]' "$out" >/dev/null \
	|| fail "totals: $(jq -c .totals "$out")"
echo "ok   totals: orphan tags by memories with no other tag (not aliased, live or empty tags); the bank's newest document"

# The calls: stats, the newest document, one tags page, one last write per
# tag with memories of Simul's folders, one exact count per orphan
# candidate; the token never on a command line.
calls=$tmp/run/full.log
[ "$(grep -c -- '/documents?tags=' "$calls")" = 3 ] || fail "last-write reads: $(grep -- '/documents?tags=' "$calls")"
for t in simul big app; do grep -qF -- "/documents?tags=project%3A$t&limit=1" "$calls" || fail "no last-write read for $t"; done
[ "$(grep -c -- 'tags_match=exact' "$calls")" = 3 ] || fail "exact counts: $(grep -- 'tags_match=exact' "$calls")"
for t in Big old alias; do grep -qF -- "tags=project%3A$t&tags_match=exact" "$calls" || fail "no exact count for $t"; done
[ "$(wc -l <"$calls" | tr -d ' ')" = 9 ] || fail "calls: $(cat "$calls")"
! grep -q sekrit "$calls" || fail "the token was on a command line"
echo "ok   calls: 9, the token only in the headers file"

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
check(#p.cols == 3 and p.cols[3].id == "split" and p.cols[3].lines == true, "cols")
check(p.view.shape == "table", "view shape")
check(#p.totals == 3 and p.totals[3].label == "Orphan tags" and p.totals[3].sub == "old 40 · Big 7", "totals")
local folders = 0
for dir, raw in full.dirs do
	folders += 1
	local f = p.dirs[dir]
	check(f ~= nil, "folder " .. dir)
	check(f.vals.units == raw.vals.units and f.vals.last == raw.vals.last and f.vals.split == raw.vals.split, "vals " .. dir)
	check(f.quiet == raw.quiet and f.weight == raw.weight and f.title == raw.title, "quiet, weight, title " .. dir)
	local want = (raw.lines or {}).split or {}
	local got = (f.lines or {}).split or {}
	check(#got == #want, "split lines of " .. dir)
	for i, it in want do
		check(got[i].key == it.key and got[i].sub == it.sub and got[i].tone == it.tone, `split line {i} of {dir}`)
	end
end
check(folders == 6, "six folders")
print("ok   Layers.provider_take keeps every col, value, total and line of the actual answer")
LUA
} >"$tmp/take.luau"
cp -R lib "$tmp/lib"
(cd "$tmp" && luau take.luau) || fail "Layers.provider_take did not take the answer"

# --- Failures: the run exits 1, writes nothing and says why.
run down HS_STUB_DOWN=1 -- "$req"
refused down "reading the bank pre-user at http://hs.test:8888 failed: curl: (7)"
run token HS_STUB_TOKEN=other -- "$req"
refused token "error: 401"
run tagfail HS_STUB_FAIL='tags=project%3Aold' -- "$req"
refused tagfail "reading project:old failed: curl: (22) The requested URL returned error: 500"
run tagbad HS_STUB_BAD='tags=project%3Asimul' -- "$req"
refused tagbad "the answer for project:simul is out of shape"
run late HINDSIGHT_LAYER_DEADLINE_S=0 -- "$req"
refused late "the run took over 0 seconds"
echo "ok   failures: no server, a refused token, a failed or malformed tag read and the deadline exit 1 with the reason"

# --- The environment wins over config.yml.
run env HINDSIGHT_API_URL=http://env.test HS_STUB_BASE=http://env.test/v1/default/banks/pre-other HINDSIGHT_BANK_ID=other -- "$req"
[ "$(rc env)" = 0 ] || fail "env run exited $(rc env): $(cat "$tmp/run/env.err")"
echo "ok   HINDSIGHT_API_URL and HINDSIGHT_BANK_ID override config.yml"
