#!/bin/bash
# The kata layer provider (connectors/kata/layer.sh) against a stub kata
# (tests/fixtures/kata/kata) that answers by its arguments and by folder,
# from cases captured from kata 0.23.0. Then Simul's own parser
# (Layers.provider_take) takes the provider's actual answer.
set -eu
cd "$(dirname "$0")/.."
tmp=$(mktemp -d /tmp/simul-kata-test.XXXXXX)
trap 'rm -rf "$tmp"' EXIT
fixtures=$PWD/tests/fixtures/kata
provider=$PWD/connectors/kata/layer.sh
mkdir -p "$tmp/bin" "$tmp/nojq" "$tmp/w" "$tmp/gen" "$tmp/run"
ln -s "$fixtures/kata" "$tmp/bin/kata"
ln -s "$fixtures/kata" "$tmp/nojq/kata"
# The real kata must never answer: /usr/bin and /bin hold none, and the stub
# comes first on the PATH. Should one be reached anyway, it finds an
# unreachable daemon and an empty home, never the real ledger.
for d in /usr/bin /bin; do [ ! -e "$d/kata" ] || { echo "FAIL $d/kata exists; the test needs a PATH without the real kata"; exit 1; }; done
[ -x /usr/bin/jq ] || { echo "FAIL the test needs /usr/bin/jq"; exit 1; }

fail() { echo "FAIL $*"; exit 1; }

# Folders: two share the demo project; site is another project; empty is a
# project with no open issue; plain has no binding at all; git-alias is a Git
# folder with no remote and git-remote one whose remote kata does not know
# (both no binding).
w=$tmp/w
for d in app api site empty plain git-alias git-remote missing notfound daemon listdaemon malformed notjson version truncated slow many big; do mkdir -p "$w/$d"; done
gen=$tmp/gen
map=$tmp/map
{
	printf '%s\t%s\n' "$w/app" demo "$w/api" demo "$w/site" web "$w/empty" empty "$w/git-alias" unbound-git "$w/git-remote" unbound-remote \
		"$w/missing" missing "$w/notfound" notfound "$w/daemon" daemon "$w/listdaemon" listdaemon \
		"$w/malformed" malformed "$w/notjson" notjson "$w/version" version "$w/truncated" truncated "$w/slow" slow \
		"$w/many" "$gen/many" "$w/big" "$gen/big" "$w/gone" gone
} >"$map"

# 201 ready and 65 blocked issues, in kata's order (most recently updated
# first). Each list's P0 comes last in the input, past the display limit.
mkdir -p "$gen/many" "$gen/big"
jq -n -c '[range(1; 202) | . as $i | {
	uid: "01MANY\($i | tostring | ("0" * (20 - length)) + .)", short_id: "m\($i)", project_uid: "01MANYPROJECT", qualified_id: "many#m\($i)",
	title: "Many issue \($i)", status: "open", priority: (if $i == 201 then 0 else 3 end) }]' >"$gen/many/rows"
jq -c '{ kata_api_version: 1, issues: . }' "$gen/many/rows" >"$gen/many/ready.json"
jq -c '{ kata_api_version: 1, complete: true, truncated: false, issues: (. + [range(1; 66) | {
	uid: "01MBLOCKED\(.)", short_id: "b\(.)", project_uid: "01MANYPROJECT", qualified_id: "many#b\(.)",
	title: "Blocked issue \(.)", status: "open", priority: (if . == 65 then 0 else 3 end) }]) }' "$gen/many/rows" >"$gen/many/list.json"
# 64 ready issues with 20,000-character titles: an answer over 1 MiB.
jq -n -c '{ kata_api_version: 1, issues: [range(1; 65) | {
	uid: "01MBIG\(.)", short_id: "b\(.)", qualified_id: "big#b\(.)", title: ("x" * 20000), status: "open", priority: 2 }] }' >"$gen/big/ready.json"
jq -c '. + { complete: true, truncated: false }' "$gen/big/ready.json" >"$gen/big/list.json"

# run NAME [ENV...] -- JSON: runs the provider with a clean environment;
# stdout, stderr and the exit status go to $tmp/run/NAME.{out,err,rc}.
# Its temporary folder goes to $tmp/run/tmp, which must be empty after.
mkdir -p "$tmp/run/tmp"
run() {
	local name=$1
	shift
	local -a extra=()
	while [ "$1" != -- ]; do extra+=("$1"); shift; done
	shift
	set +e
	printf '%s' "$1" | env -i HOME="$tmp/home" TMPDIR="$tmp/run/tmp" PATH="$tmp/bin:/usr/bin:/bin" \
		KATA_STUB_MAP="$map" KATA_STUB_CASES="$fixtures/cases" KATA_STUB_LOG="$tmp/run/$name.log" \
		KATA_HOME="$tmp/kata-home" KATA_SERVER=http://127.0.0.1:9 ${extra[@]+"${extra[@]}"} \
		/bin/sh "$provider" >"$tmp/run/$name.out" 2>"$tmp/run/$name.err"
	echo $? >"$tmp/run/$name.rc"
	set -e
	[ -z "$(ls -A "$tmp/run/tmp")" ] || fail "$name left temporary files: $(ls -A "$tmp/run/tmp")"
}
req() { jq -n -c '{ simul_layer: 1, dirs: $ARGS.positional, forge: [] }' --args "$@"; }
rc() { cat "$tmp/run/$1.rc"; }
# A failed run: exit 1, nothing on stdout, the folder named on stderr.
refused() {
	local name=$1 folder=$2 why=$3
	[ "$(rc "$name")" = 1 ] || fail "$name: expected exit 1, got $(rc "$name"): $(cat "$tmp/run/$name.out")"
	[ ! -s "$tmp/run/$name.out" ] || fail "$name: a failed run wrote an answer: $(head -c 300 "$tmp/run/$name.out")"
	grep -qF -- "$folder" "$tmp/run/$name.err" || fail "$name: stderr does not name $folder: $(cat "$tmp/run/$name.err")"
	grep -qF -- "$why" "$tmp/run/$name.err" || fail "$name: stderr does not say '$why': $(cat "$tmp/run/$name.err")"
}

# --- Describe: the chip, its cols with lines, view and refresh; no option
# and no kata call.
run describe -- '{"simul_layer":1,"dirs":[],"forge":[]}'
[ "$(rc describe)" = 0 ] || fail "describe exited $(rc describe): $(cat "$tmp/run/describe.err")"
jq -e '
	.simul_layer == 3 and .label == "kata" and .icon == "list-checks" and (.title | type == "string" and length > 0) and .every == 120
	and has("options") == false
	and ([.cols[] | { id, label, kind, unit, lines }] == [
		{ id: "ready", label: "Ready", kind: "num", unit: "ready", lines: true },
		{ id: "blocked", label: "Blocked", kind: "num", unit: "blocked", lines: true },
		{ id: "open", label: "Open total", kind: "num", unit: "open", lines: null }])
	and .view == { shape: "list", head: ["ready"], facts: ["ready"], start: ["ready"] } and .actions == [{ kind: "refresh" }]
	and has("dirs") == false' "$tmp/run/describe.out" >/dev/null || fail "describe answer: $(cat "$tmp/run/describe.out")"
[ ! -s "$tmp/run/describe.log" ] || fail "describe called kata: $(cat "$tmp/run/describe.log")"
echo "ok   describe: chip, cols with lines, view and the header refresh, no option, without a kata call"

# --- A run: two folders that share one project, another project, an empty
# project and two folders with no binding.
run full -- "$(req "$w/app" "$w/api" "$w/site" "$w/empty" "$w/plain" "$w/git-alias" "$w/git-remote")"
[ "$(rc full)" = 0 ] || fail "full run exited $(rc full): $(cat "$tmp/run/full.err")"
# No failure reason. (The shell itself may warn on stderr that it could not
# give a job its own process group; the provider then stops the job alone.)
! grep -q 'kata layer:' "$tmp/run/full.err" || fail "full run gave a reason: $(cat "$tmp/run/full.err")"
out=$tmp/run/full.out
jq -e --slurpfile chip "$tmp/run/describe.out" '
	# Every run repeats the describe metadata, the header refresh included.
	(. | del(.dirs, .totals)) == $chip[0]' "$out" >/dev/null || fail "the run does not repeat the describe answer: $(jq -c 'del(.dirs)' "$out")"
jq -e --arg w "$w" '(.dirs | keys) == ["\($w)/api", "\($w)/app", "\($w)/empty", "\($w)/site"]' "$out" >/dev/null \
	|| fail "folders: $(jq -c '.dirs | keys' "$out")"
echo "ok   run: folders with no binding (none found, Git folder with no or an unknown remote) get no entry and no error"
# Each col's lines: order by priority (0 first, none last), tones, the
# qualified id, P<n> and the owner in sub; the key is the UID.
# The blocked P0 keeps its tone without appearing in the Ready list.
jq -e --arg w "$w" '.dirs["\($w)/app"] as $a | .dirs["\($w)/site"] as $s |
	($a.lines.ready | map({ key, text, sub, tone })) == [
		{ key: "01M81VZ1MPX3CX29VVNT5NM5W8", text: "Fix the login race", sub: "demo#m5w8 · P0", tone: "bad" },
		{ key: "01M81VZ1NAB67E9MB4XCRAEX5C", text: "Write retry test", sub: "demo#ex5c · P1 · alice", tone: "warn" },
		{ key: "01M81VZ1NYW7V7KQD4E0Q17FQM", text: "Tidy the readme", sub: "demo#7fqm", tone: null }]
	and ($s.lines.ready | map({ key, sub, tone })) == [
		{ key: "01M81W3KB2JR6S9TQ1M4F7G3XE", sub: "site#g3xe · P2 · bob", tone: null },
		{ key: "01M81W3KA1HZ7C2WQ5V0N8D4PK", sub: "site#d4pk · P3", tone: null }]
	and ($s.lines.blocked | map([.sub, .tone])) == [["site#j2yf · P0", "bad"]]
	and all(.dirs[]; has("items") | not)' "$out" >/dev/null \
	|| fail "lines: $(jq -c '.dirs | map_values(.lines | map_values(map({ key, sub, tone })))' "$out")"
echo "ok   lines: ready and blocked issues, lowest priority number first, none last; tones bad (P0) and warn (P1); UID keys"
for pair in app:demo api:demo site:web empty:empty; do
	folder=${pair%:*} case_dir=$fixtures/cases/${pair#*:}
	jq -e --arg dir "$w/$folder" --slurpfile ready "$case_dir/ready.json" --slurpfile open "$case_dir/list.json" '
		def uids($data): $data[0].issues | map(.uid) | sort;
		.dirs[$dir] |
		(.lines | has("open") | not)
		and ((.lines.ready | map(.key) | sort) == uids($ready))
		and ((.lines.blocked | map(.key) | sort) == (uids($open) - uids($ready)))
		and ((.lines.ready | map(.key)) as $keys | all(.lines.blocked[]; .key as $key | $keys | index($key) == null))
		and .vals.blocked == (.lines.blocked | length)
		and .vals.blocked == (.vals.open - .vals.ready)' "$out" >/dev/null || fail "issue partition for $folder"
done
echo "ok   ready and blocked share no key; blocked is open minus ready; Open total has no lines"
# Counts, weight and quiet: ready P0 weighs 3; ready P2/P3 only weigh 1 even
# with an open (blocked) P0; an empty project is quiet with weight 0.
jq -e --arg w "$w" '.dirs as $d |
	$d["\($w)/app"].vals == { ready: 3, blocked: 1, open: 4 } and $d["\($w)/app"].weight == 3 and ($d["\($w)/app"] | has("quiet") | not)
	and $d["\($w)/api"].vals == { ready: 3, blocked: 1, open: 4 } and $d["\($w)/api"].weight == 3
	and $d["\($w)/site"].vals == { ready: 2, blocked: 1, open: 3 } and $d["\($w)/site"].weight == 1
	and $d["\($w)/empty"] == { vals: { ready: 0, blocked: 0, open: 0 }, weight: 0, quiet: true, lines: { ready: [], blocked: [] }, title: "kata: 0 ready · 0 blocked · 0 open" }' "$out" >/dev/null \
	|| fail "counts: $(jq -c '.dirs | map_values(del(.lines))' "$out")"
echo "ok   vals, weight 3/1/0 and quiet only with nothing ready"
# Totals: strings, and the project two folders share counts once.
jq -e '.totals == [{ label: "Ready", value: "5" }, { label: "Blocked", value: "2" }, { label: "Open total", value: "7" }]' "$out" >/dev/null || fail "totals: $(jq -c .totals "$out")"
echo "ok   totals: string values; a project that two folders share counts once"
# Each line: one draft action, the same as its tap, in its own folder, with
# the prompt of the brief.
expected=$(cat <<'EOF'
Work on kata issue demo#m5w8: Fix the login race

First run `kata show demo#m5w8 --agent` and read the issue. If it is open and nobody owns it, claim it with `kata claim demo#m5w8 --agent` before you change anything. If another actor owns it, or it is closed, stop and tell me.
When the work is verified, close it with evidence (`kata close demo#m5w8 --done -m "<what changed and how you verified it>"` with `--test`, `--commit` or `--pr`). If you stop early, leave it open and comment what remains.
EOF
)
jq -e --arg w "$w" --arg prompt "$expected" '
	all(.dirs | to_entries[]; .key as $dir | all(.value.lines[][]; .actions == [.tap]
		and .tap == { kind: "draft", label: "Start", cwd: $dir, prompt: .tap.prompt }
		and ((.sub | split(" · ")[0]) as $q | .tap.prompt | startswith("Work on kata issue \($q): "))))
	and .dirs["\($w)/app"].lines.ready[0].tap.prompt == $prompt
	and .dirs["\($w)/api"].lines.ready[0].tap.cwd == "\($w)/api"' "$out" >/dev/null || fail "drafts: $(jq -c '.dirs[].lines.ready[0].tap' "$out")"
echo "ok   every line: tap = the one action, a draft Start in its folder with the full prompt"
# The calls: ready and list, each with --limit 0, --workspace and --json; no
# list for a folder with no binding.
sort "$tmp/run/full.log" >"$tmp/run/full.calls"
{
	for d in api app empty site; do
		c=$(awk -F '\t' -v d="$w/$d" '$1 == d { print $2 }' "$map")
		printf '%s\tkata ready --limit 0 --workspace %s --json\n' "$c" "$w/$d"
		printf '%s\tkata list --status open --limit 0 --workspace %s --json\n' "$c" "$w/$d"
	done
	printf -- '-\tkata ready --limit 0 --workspace %s --json\n' "$w/plain"
	printf 'unbound-git\tkata ready --limit 0 --workspace %s --json\n' "$w/git-alias"
	printf 'unbound-remote\tkata ready --limit 0 --workspace %s --json\n' "$w/git-remote"
} | sort | diff - "$tmp/run/full.calls" >/dev/null || fail "kata calls: $(cat "$tmp/run/full.calls")"
echo "ok   kata calls: ready and list with --limit 0, --workspace and --json; one call for an unbound folder"

# --- Counts use the full lists; display clips each list after sorting.
# The stub stops at 200 rows without --limit, as kata does.
KATA_STUB_MAP=$map KATA_STUB_CASES=$fixtures/cases "$fixtures/kata" list --workspace "$w/many" --json >"$tmp/run/default.json"
jq -e '(.issues | length) == 200 and .truncated == true' "$tmp/run/default.json" >/dev/null || fail "the stub's default list did not stop at 200"
run many -- "$(req "$w/many")"
[ "$(rc many)" = 0 ] || fail "many exited $(rc many): $(cat "$tmp/run/many.err")"
jq -e --arg w "$w" '.dirs["\($w)/many"] as $m | $m.vals == { ready: 201, blocked: 65, open: 266 } and $m.weight == 3
	and ($m.lines.ready | length == 64 and .[0].key == "01MANY00000000000000000201" and .[0].tone == "bad"
		and .[1].key == "01MANY00000000000000000001")
	and ($m.lines.blocked | length == 64 and .[0].key == "01MBLOCKED65" and .[0].tone == "bad"
		and .[1].key == "01MBLOCKED1")' "$tmp/run/many.out" >/dev/null \
	|| fail "many: $(jq -c '.dirs[] | { vals, weight, lines: (.lines | map_values({ n: length, first: .[0].key })) }' "$tmp/run/many.out")"
echo "ok   266 open issues: all counted, 64 lines in each list, each P0 first"

# --- Failures: each one exits 1 and names its folder; never an empty list.
run missing -- "$(req "$w/app" "$w/missing")"
refused missing "$w/missing" "project ghost is not registered"
run notfound -- "$(req "$w/app" "$w/notfound")"
refused notfound "$w/notfound" "kata ready exited 4: issue not found"
run daemon -- "$(req "$w/app" "$w/daemon")"
refused daemon "$w/daemon" "kata ready exited 7"
run listdaemon -- "$(req "$w/app" "$w/listdaemon")"
refused listdaemon "$w/listdaemon" "kata list exited 7"
run malformed -- "$(req "$w/app" "$w/malformed")"
refused malformed "$w/malformed" "the answer has no issues list"
run notjson -- "$(req "$w/app" "$w/notjson")"
refused notjson "$w/notjson" "not JSON"
run version -- "$(req "$w/app" "$w/version")"
refused version "$w/version" "unsupported kata_api_version 2"
run truncated -- "$(req "$w/app" "$w/truncated")"
refused truncated "$w/truncated" "kata list: the list is incomplete"
# A folder that exists but that kata refuses (exit 3) is a failure; the same
# answer for a folder that is gone is no binding.
mkdir -p "$w/refused"
printf '%s\tgone\n' "$w/refused" >>"$map"
run refused -- "$(req "$w/app" "$w/refused")"
refused refused "$w/refused" "kata ready exited 3"
run gone -- "$(req "$w/app" "$w/gone")"
[ "$(rc gone)" = 0 ] && jq -e --arg w "$w" '(.dirs | keys) == ["\($w)/app"]' "$tmp/run/gone.out" >/dev/null || fail "a folder that is gone: $(cat "$tmp/run/gone.err")"
echo "ok   failures name the folder and exit 1: configured but missing, other not-found, exit 7 (ready, list), malformed, not JSON, version, incomplete list, exit 3"

# --- One deadline for the whole request: a slow call stops the run.
start=$(date +%s)
run slow KATA_LAYER_DEADLINE_S=2 -- "$(req "$w/app" "$w/slow")"
took=$(($(date +%s) - start))
refused slow "within 2 seconds" "kata did not answer"
[ "$took" -le 4 ] || fail "the deadline took $took seconds"
sleep 0.2
! ps -ax -o command | grep -F -- "--workspace $w/slow" | grep -v grep >/dev/null || fail "a kata call outlived the deadline"
echo "ok   a slow kata call: exit 1 at the deadline; its call is stopped"

# --- An answer over 1 MiB is refused, not cut.
run big -- "$(req "$w/big")"
refused big "over the 1 MiB" "kata layer: the answer is"
echo "ok   an answer over 1 MiB: exit 1, nothing on stdout"

# --- kata or jq missing: exit 1 with one line, also for the describe call.
for req_json in '{"simul_layer":1,"dirs":[],"forge":[]}' "$(req "$w/app")"; do
	set +e
	printf '%s' "$req_json" | env -i HOME="$tmp/home" TMPDIR="$tmp/run/tmp" PATH=/usr/bin:/bin /bin/sh "$provider" >"$tmp/run/nokata.out" 2>"$tmp/run/nokata.err"
	r1=$?
	printf '%s' "$req_json" | env -i HOME="$tmp/home" TMPDIR="$tmp/run/tmp" PATH="$tmp/nojq" /bin/sh "$provider" >"$tmp/run/nojq.out" 2>"$tmp/run/nojq.err"
	r2=$?
	set -e
	[ "$r1" = 1 ] && [ ! -s "$tmp/run/nokata.out" ] && [ "$(cat "$tmp/run/nokata.err")" = "kata layer: kata is not on the PATH" ] \
		|| fail "kata missing: exit $r1, $(cat "$tmp/run/nokata.out" "$tmp/run/nokata.err")"
	[ "$r2" = 1 ] && [ ! -s "$tmp/run/nojq.out" ] && [ "$(cat "$tmp/run/nojq.err")" = "kata layer: jq is not on the PATH" ] \
		|| fail "jq missing: exit $r2, $(cat "$tmp/run/nojq.out" "$tmp/run/nojq.err")"
done
echo "ok   kata or jq not on the PATH: exit 1 with one line on stderr"

# --- Simul's parser takes the provider's actual answers (describe, then the
# full run): every col, value, total, line, tap and draft survives.
cp -R lib "$tmp/lib"
long_string() {
	local eq="=" text
	text=$(cat "$1")
	while [[ "$text" == *"]$eq]"* ]]; do eq="$eq="; done
	printf '[%s[\n%s]%s]' "$eq" "$text" "$eq"
}
{
	echo 'local DESCRIBE = '"$(long_string "$tmp/run/describe.out")"
	echo 'local FULL = '"$(long_string "$tmp/run/full.out")"
	cat <<'LUA'
local Layers = require("./lib/layers")
local J = require("./lib/ojson")
-- tern.json's decode: objects and arrays as tables, null members dropped.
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
check(Layers.provider_take("kata", describe, false) == nil, "the describe answer is refused")
check(Layers.provider_take("kata", full, true, nil, true) == nil, "the run is refused")
local p = Layers.provider("kata") :: any
check(p.label == "kata" and p.icon == "list-checks" and p.every == 120, "chip")
check(p.options == nil, "no option")
check(#p.cols == 3 and p.cols[1].id == "ready" and p.cols[2].id == "blocked" and p.cols[3].id == "open", "cols")
check(p.cols[1].lines == true and p.cols[2].lines == true and not p.cols[3].lines, "only Ready and Blocked have lines")
check(p.view.shape == "list", "view shape")
for _, place in { "head", "facts", "start" } do
	check(#p.view[place] == 1 and p.view[place][1] == "ready", "default for " .. place)
end
check(#p.actions == 1 and p.actions[1].kind == "refresh", "the header refresh")
check(#p.totals == #full.totals, "totals kept")
for i, t in full.totals do
	check(p.totals[i].label == t.label and p.totals[i].value == t.value, "total " .. t.label)
end
local folders = 0
for dir, raw in full.dirs do
	folders += 1
	local f = p.dirs[dir]
	check(f ~= nil, "folder " .. dir)
	check(f.vals.ready == raw.vals.ready and f.vals.blocked == raw.vals.blocked and f.vals.open == raw.vals.open, "vals " .. dir)
	check(f.quiet == raw.quiet and f.weight == raw.weight and f.title == raw.title, "quiet, weight, title " .. dir)
	check(f.items == nil, "no items outside the lines of " .. dir)
	check(not f.lines or f.lines.open == nil, "Open total has no lines in " .. dir)
	for _, id in { "ready", "blocked" } do
		local got_list = (f.lines or {})[id] or {}
		check(#got_list == #raw.lines[id], `every {id} line of {dir}`)
		for i, it in raw.lines[id] do
			local got = got_list[i]
			check(got.key == it.key and got.text == it.text and got.sub == it.sub and got.tone == it.tone, `{id} line {i} of {dir}`)
			for _, a in { got.tap, (got.actions or {})[1] } do
				check(a ~= nil and #got.actions == 1, `tap and action of {id} line {i} of {dir}`)
				check(a.kind == "draft" and a.label == "Start" and a.cwd == dir and a.prompt == it.tap.prompt, `draft of {id} line {i} of {dir}`)
			end
		end
	end
end
check(folders == 4, "four folders")
print("ok   Layers.provider_take keeps every col, value, total, line, tap and draft of the actual answer")
LUA
} >"$tmp/take.luau"
(cd "$tmp" && luau take.luau) || fail "Layers.provider_take did not take the answer"
