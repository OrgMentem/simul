#!/bin/bash
# The kata layer provider (connectors/kata/layer.sh) against a stub kata
# (tests/fixtures/kata/kata) that answers by its arguments and by folder,
# from synthetic cases for kata 0.23 through 0.28. Then Simul's own parser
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
ln -s "$fixtures/curl" "$tmp/bin/curl"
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
		KATA_HOME="$tmp/kata-home" KATA_SERVER=http://127.0.0.1:9 \
		KATA_STUB_HTTP="$tmp/inventory" KATA_STUB_HTTP_LOG="$tmp/run/$name.http" ${extra[@]+"${extra[@]}"} \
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
	and .moves == true and has("options") == false
	and ([.cols[] | { id, label, kind, unit, lines }] == [
		{ id: "ready", label: "Ready", kind: "num", unit: "ready", lines: true },
		{ id: "blocked", label: "Blocked", kind: "num", unit: "blocked", lines: true },
		{ id: "open", label: "Open total", kind: "num", unit: "open", lines: null }])
	and .view == { shape: "list", head: ["ready"], facts: ["ready"], start: ["ready"] } and .actions == [{ kind: "refresh" }]
	and has("dirs") == false' "$tmp/run/describe.out" >/dev/null || fail "describe answer: $(cat "$tmp/run/describe.out")"
[ ! -s "$tmp/run/describe.log" ] || fail "describe called kata: $(cat "$tmp/run/describe.log")"
echo "ok   describe: chip, cols, view, refresh and moves, without a kata call"

# --- Moves: only a local alias without a surviving binding needs a row.
move_req() {
	jq -nc --arg phase "$1" --arg from "$2" --arg to "$3" \
		'{simul_layer: 4, move: {$phase, $from, $to, id: "test", changes: [], outcome: "moved"}}'
}
move_ok() {
	[ "$(rc "$1")" = 0 ] || fail "$1 exited $(rc "$1"): $(cat "$tmp/run/$1.err")"
	jq -e '.simul_layer == 4 and .move.changes == [] and .move.holds == false and .move.refuse == null' \
		"$tmp/run/$1.out" >/dev/null || fail "$1 is not a move plan: $(cat "$tmp/run/$1.out")"
}
src=$tmp/old
dst="$tmp/new \$folder"
alias_root="$src/alias only"
mkdir -p "$tmp/inventory" "$tmp/home" "$src"
for dir in "$alias_root" "$src/toml" "$src/remote"; do
	env -i HOME="$tmp/home" PATH=/usr/bin:/bin git -c init.templateDir= init -q "$dir"
done
printf 'version = 1\n[project]\nname = "demo"\n' >"$src/toml/.kata.toml"
env -i HOME="$tmp/home" PATH=/usr/bin:/bin git -C "$src/remote" remote add upstream https://example.test/demo
printf '%s\n' '{"projects":[{"id":1,"name":"demo"},{"id":2,"name":"unbound"}]}' >"$tmp/inventory/projects"
jq -nc --arg src "$src" --arg alias "$alias_root" '
	{project: {id: 1, name: "demo"}, aliases: ([$alias, "\($src)/toml", "\($src)/remote"] |
		map({alias_identity: "local://\(.)", alias_kind: "local"}))}
' >"$tmp/inventory/1"
printf '%s\n' '{"project":{"id":2,"name":"unbound"},"aliases":null}' >"$tmp/inventory/2"
run move_plan -- "$(move_req plan "$src" "$dst")"
move_ok move_plan
jq -e --arg next "$dst/alias only" --arg command "Run kata init --workspace \"${dst//\$/\\\$}/alias only\" --project demo" '
	.move.manual == [{file: "\($next)/.kata.toml", todo: $command,
		why: "Kata knows this folder only by its old path, so kata commands there will not find demo"}]
' "$tmp/run/move_plan.out" >/dev/null || fail "alias-only repo plan: $(cat "$tmp/run/move_plan.out")"
[ "$(cat "$tmp/run/move_plan.log")" = "daemon locate --workspace $alias_root --json" ] || fail "plan called another Kata command"
printf '/api/v1/projects\n/api/v1/projects/1\n/api/v1/projects/2\n' | diff - "$tmp/run/move_plan.http" || fail "plan called a route outside the alias inventory"
[ ! -e "$alias_root/.kata.toml" ] && [ ! -e "$dst" ] || fail "plan wrote a binding or destination"
for case_name in toml remote; do
	run "move_$case_name" -- "$(move_req plan "$src/$case_name" "$dst")"
	move_ok "move_$case_name"
	jq -e '.move.manual == []' "$tmp/run/move_$case_name.out" >/dev/null || fail "the $case_name repo does not need a row"
	[ ! -s "$tmp/run/move_$case_name.log" ] || fail "the $case_name repo does not need the daemon"
done
echo "ok   move plan: one row for an alias-only repo, none for a durable binding or remote"

for state in stopped failed; do
	run "move_$state" KATA_STUB_DAEMON="$state" -- "$(move_req plan "$alias_root" "$dst")"
	refused "move_$state" "$alias_root" "kata daemon locate failed"
	[ "$(cat "$tmp/run/move_$state.log")" = "daemon locate --workspace $alias_root --json" ] || fail "plan tried to start Kata"
	[ ! -s "$tmp/run/move_$state.http" ] || fail "plan used the API after the probe failed"
done
run move_incomplete KATA_STUB_HTTP_FAILURE=/api/v1/projects/2 -- "$(move_req plan "$alias_root" "$dst")"
refused move_incomplete "$alias_root" "cannot read the Kata alias inventory"
echo "ok   move plan: exit 1 for a stopped daemon, failed probe or unreadable inventory, without starting Kata"

mkdir "$src/toml/child"
printf '[server]\ndaemon = "work"\n' >"$src/toml/.kata.local.toml"
run move_override KATA_SERVER= KATA_STUB_SOURCE=.kata.local.toml -- "$(move_req plan "$src/toml/child" "$dst")"
move_ok move_override
jq -e --arg file "$src/toml/.kata.local.toml" '
	.move.manual == [{file: $file, todo: "Set the same Kata daemon for the new folder.",
		why: "This daemon override stays above the old folder and no longer applies after the move."}]
' "$tmp/run/move_override.out" >/dev/null || fail "missing parent daemon override: $(cat "$tmp/run/move_override.out")"
run move_shadowed -- "$(move_req plan "$src/toml/child" "$dst")"
move_ok move_shadowed
jq -e '.move.manual == []' "$tmp/run/move_shadowed.out" >/dev/null || fail "KATA_SERVER takes precedence over the override"
echo "ok   move plan: a selected parent daemon override needs a row unless KATA_SERVER takes precedence"

# A Git root can use a gitfile, as linked worktrees do. The inventory may
# contain more rows than Simul takes and names too long for a safe command.
bounds=$tmp/bounds
mkdir "$bounds"
for i in $(seq 10 74); do
	mkdir "$bounds/$i"
	printf 'gitdir: %s/.git\n' "$alias_root" >"$bounds/$i/.git"
done
jq -nc --arg bounds "$bounds" '
	{project: {id: 1, name: ("é" * 225)},
		aliases: [range(10; 75) | {alias_identity: "local://\($bounds)/\(.)", alias_kind: "local"}]}
' >"$tmp/inventory/1"
run move_bounds -- "$(move_req plan "$bounds" "$dst")"
move_ok move_bounds
jq -e --arg next "$dst" '
	.move.manual | length == 64 and (.[0].file == "\($next)/10/.kata.toml")
		and (.[63].file == "\($next)/73/.kata.toml")
		and all(.[]; (.todo | length == 200 and startswith("Bind this folder")) and (.why | length == 200))
' "$tmp/run/move_bounds.out" >/dev/null || fail "move rows or text exceed their bounds"
echo "ok   move plan: gitfile roots, up to 64 rows, and safe text up to 200 characters"

for phase in prepare apply release; do
	run "move_$phase" -- "$(move_req "$phase" "$src" "$dst")"
	[ "$(rc "move_$phase")" = 0 ] || fail "$phase exited $(rc "move_$phase")"
	[ ! -s "$tmp/run/move_$phase.log" ] && [ ! -s "$tmp/run/move_$phase.http" ] || fail "$phase called Kata"
done
jq -e '. == {simul_layer: 4, move: {held: true}}' "$tmp/run/move_prepare.out" >/dev/null || fail "prepare answer"
jq -e '. == {simul_layer: 4, move: {done: [], failed: []}}' "$tmp/run/move_apply.out" >/dev/null || fail "apply answer"
jq -e '. == {simul_layer: 4, move: {released: true}}' "$tmp/run/move_release.out" >/dev/null || fail "release answer"
echo "ok   move prepare, apply and release do not call Kata"

# The token goes over TLS or to this machine, never over plain HTTP elsewhere.
mkdir "$tmp/tcp"
printf '#!/bin/sh\nprintf '"'"'{"kata_api_version":1,"network":"tcp","request_base_url":"%%s"}\\n'"'"' "$KATA_STUB_URL"\n' >"$tmp/tcp/kata"
printf '#!/bin/sh\nprintf "%%s\\n" "$*" >>"$KATA_STUB_HTTP_LOG"\nexit 22\n' >"$tmp/tcp/curl"
chmod +x "$tmp/tcp/kata" "$tmp/tcp/curl"
for scheme in http https; do
	run "token_$scheme" PATH="$tmp/tcp:/usr/bin:/bin" KATA_STUB_URL="$scheme://kata.example:7777" KATA_AUTH_TOKEN=sekrit -- "$(move_req plan "$src" "$dst")"
	grep -q "$scheme://kata.example:7777" "$tmp/run/token_$scheme.http" || fail "the $scheme endpoint got no request"
done
! grep -q -- --header "$tmp/run/token_http.http" || fail "the token went over plain HTTP"
grep -q -- --header "$tmp/run/token_https.http" || fail "no token over HTTPS"
echo "ok   the Kata token: sent over HTTPS, not over plain HTTP to another machine"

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
		{ key: "0000000000000000000000D001", text: "Fix the login race", sub: "demo#d001 · P0", tone: "bad" },
		{ key: "0000000000000000000000D002", text: "Write retry test", sub: "demo#d002 · P1 · alice", tone: "warn" },
		{ key: "0000000000000000000000D003", text: "Tidy the readme", sub: "demo#d003", tone: null }]
	and ($s.lines.ready | map({ key, sub, tone })) == [
		{ key: "0000000000000000000000E002", sub: "site#e002 · P2 · bob", tone: null },
		{ key: "0000000000000000000000E001", sub: "site#e001 · P3", tone: null }]
	and ($s.lines.blocked | map([.sub, .tone])) == [["site#e003 · P0", "bad"]]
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
Work on kata issue demo#d001: Fix the login race

First run `kata show demo#d001 --agent` and read the issue. If it is open and nobody owns it, claim it with `kata claim demo#d001 --agent` before you change anything. If another actor owns it, or it is closed, stop and tell me.
When the work is verified, close it with evidence (`kata close demo#d001 --done -m "<what changed and how you verified it>"` with `--test`, `--commit` or `--pr`). If you stop early, leave it open and comment what remains.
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

# Kata 0.28 suggests a project for an unknown alias. It rejects a Git
# remote that names a local folder before it can look up the alias.
for d in suggested local-path bad-url; do
	mkdir -p "$w/$d" "$gen/$d"
	printf '%s\t%s\n' "$w/$d" "$gen/$d" >>"$map"
done
jq '.error.data.project = "nothing"' "$fixtures/cases/unbound-remote/ready.err" >"$gen/suggested/ready.err"
echo 4 >"$gen/suggested/ready.exit"
for d in local-path bad-url; do
	remote='/work/other checkout'
	[ "$d" != bad-url ] || remote='https://'
	jq -nc --arg url "$remote" '{error: {kind: "validation", exit_code: 3,
		message: "parse remote url \"\($url)\": not a recognized form"}}' >"$gen/$d/ready.err"
	echo 3 >"$gen/$d/ready.exit"
done
run mixed -- "$(req "$w/app" "$w/suggested" "$w/local-path")"
[ "$(rc mixed)" = 0 ] && jq -e --arg dir "$w/app" '
	(.dirs | keys) == [$dir] and .dirs[$dir].vals.ready == 3 and .totals[0].value == "3"
' "$tmp/run/mixed.out" >/dev/null || fail "mixed bindings: $(cat "$tmp/run/mixed.err")"
run badurl -- "$(req "$w/bad-url")"
refused badurl "$w/bad-url" "parse remote url"
echo "ok   unregistered aliases with suggestions and local Git paths do not block other projects; invalid URLs still fail"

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

# A failed folder has a warning, never a zero or a draft. Healthy folders
# still refresh, and their shared issues still count just once.
mkdir -p "$w/refused"
printf '%s\tgone\n' "$w/refused" >>"$map"
broken=("$w"/{missing,notfound,daemon,listdaemon,malformed,notjson,version,truncated,refused,bad-url})
run partial -- "$(req "$w/app" "$w/api" "$w/plain" "$w/gone" "${broken[@]}")"
[ "$(rc partial)" = 0 ] && jq -e --arg w "$w" --slurpfile good "$out" '
	.dirs as $d | $ARGS.positional as $bad |
	($d | keys) == (($bad + ["\($w)/app", "\($w)/api"]) | sort)
	and all(["app", "api"][]; "\($w)/\(.)" as $k | $d[$k] == $good[0].dirs[$k])
	and all($bad[]; $d[.] | .bits[0].tone == "warn" and .items[0].tone == "warn"
		and .items[0].text != "" and .vals == null and .lines == null and .items[0].tap == null)
	and ([.totals[].value] == ["3", "1", "4", "10"])
	and all(.totals[:3][]; .sub == "Partial" and .tone == "warn")
	and (. | tostring | contains("selected daemon") | not)
' --args "${broken[@]}" <"$tmp/run/partial.out" >/dev/null || fail "partial results: $(cat "$tmp/run/partial.err")"
echo "ok   failed reads have warnings, no counts or actions; healthy folders keep their issues and partial totals"

# An issue closed between ready and list. Even an equally large Open list
# is not enough when it now contains another issue instead.
mkdir "$w/changed" "$gen/changed"
cp "$fixtures/cases/demo/ready.json" "$gen/changed/ready.json"
jq '.issues[0].uid = "replacement"' "$gen/changed/ready.json" >"$gen/changed/list.json"
printf '%s\t%s\n' "$w/changed" "$gen/changed" >>"$map"
run changed -- "$(req "$w/changed" "$w/site")"
[ "$(rc changed)" = 0 ] && jq -e --arg w "$w" --slurpfile good "$out" '
	.dirs["\($w)/changed"] as $bad |
	$bad.bits[0].tone == "warn" and $bad.vals == null and $bad.lines == null and $bad.items[0].tap == null
	and .dirs["\($w)/site"] == $good[0].dirs["\($w)/site"]
	and ([.totals[].value] == ["2", "1", "3", "1"])
' "$tmp/run/changed.out" >/dev/null || fail "inconsistent issue lists: $(cat "$tmp/run/changed.err")"
run changed_only -- "$(req "$w/changed")"
refused changed_only "$w/changed" "missing from the open list"
echo "ok   Ready issues missing from Open take only their own folder out of the results"

jq '(.issues[] | select(.priority == 0)) |= (.priority = 2 | .title = "Revised" | .owner = "bob")' \
	"$fixtures/cases/demo/list.json" >"$gen/changed/list.json"
run revised -- "$(req "$w/changed")"
jq -e --arg d "$w/changed" '.dirs[$d] | .weight == 2 and (.lines.ready[1] |
	.text == "Revised" and .sub == "demo#d001 · P2 · bob" and (.tap.prompt | startswith("Work on kata issue demo#d001: Revised\n")))' \
	"$tmp/run/revised.out" >/dev/null || fail "Ready still shows the old issue after its edit"
jq '.complete = "false"' "$fixtures/cases/demo/list.json" >"$gen/changed/list.json"
run malformed_complete -- "$(req "$w/changed")"
refused malformed_complete "$w/changed" "list is incomplete"

for list in ready list; do
	cp "$fixtures"/cases/demo/{ready,list}.json "$gen/changed/"
	jq '.issues += [.issues[0]]' "$fixtures/cases/demo/$list.json" >"$gen/changed/$list.json"
	run "duplicate_$list" -- "$(req "$w/changed")"
	refused "duplicate_$list" "$w/changed" "duplicate issue UID"
done
echo "ok   duplicate issue IDs cannot inflate the Ready or Open counts"

# With no successful project, keep the last snapshot. An unbound folder
# does not count as a success; an actual empty project does.
run outage -- "$(req "$w/plain" "$w/daemon" "$w/listdaemon")"
refused outage "$w/daemon" "kata ready exited 7"
refused outage "$w/listdaemon" "kata list exited 7"
run empty_ok -- "$(req "$w/empty" "$w/daemon")"
[ "$(rc empty_ok)" = 0 ] && jq -e --arg w "$w" '
	.dirs["\($w)/empty"].vals.open == 0 and .dirs["\($w)/daemon"].vals == null and .totals[3].value == "1"
' "$tmp/run/empty_ok.out" >/dev/null || fail "empty project: $(cat "$tmp/run/empty_ok.err")"
echo "ok   only a complete outage fails the run; an empty project is a successful read"

# A folder whose best ready issue is P1 weighs 2.
mkdir -p "$w/p1" "$gen/p1"
jq -n -c '{ kata_api_version: 1, issues: [{ uid: "01MP1", short_id: "p1", qualified_id: "p1#p1", title: "One", status: "open", priority: 1 }] }' >"$gen/p1/ready.json"
jq -c '. + { complete: true, truncated: false }' "$gen/p1/ready.json" >"$gen/p1/list.json"
printf '%s\t%s\n' "$w/p1" "$gen/p1" >>"$map"
run p1 -- "$(req "$w/p1")"
jq -e --arg w "$w" '.dirs["\($w)/p1"].weight == 2' "$tmp/run/p1.out" >/dev/null || fail "P1 weight: $(cat "$tmp/run/p1.out" "$tmp/run/p1.err")"
echo "ok   a ready P1 and no P0 weighs 2"

# Hold the first slot past the deadline. The ninth folder must still run.
# Advance the fixture clock only after all healthy reads have finished.
cat >"$tmp/bin/sleep" <<'EOF'
#!/bin/sh
# The slow case calls sleep 5. Hold these calls until the provider stops them.
if [ "$1" = 5 ]; then
	echo "$$" >>"$DEADLINE_READY.stalls"
	exec /bin/sleep 30
fi
if [ "${TAIL:-}" ]; then
	# Fire after the seven others finish, or after six if the scheduler
	# has received a slot but has not started the ninth folder yet.
	# Their reads (sleep 6) answer only after both timers have had their
	# effect: the shells that started the timers are gone.
	[ "$1" != "$KATA_LAYER_DEADLINE_S" ] || exec /bin/sleep 30
	# The ninth folder starts after the paused scheduler resumes.
	[ "$1" = 6 ] || [ ! -f "$TAIL.resumed" ] || exec /bin/sleep 30
	for n in $(seq 1 500); do
		if [ "$1" = 6 ]; then
			if [ -s "$TAIL" ] && [ "$(wc -l <"$TAIL")" -eq 2 ] &&
				! ps -o state= -p "$(paste -s -d , "$TAIL")" | grep -qv '^ *Z'; then exit 0; fi
		elif [ "$(find "$TMPDIR" -name '*.done' | wc -l)" -eq 7 ] ||
			{ [ -f "$TAIL.slot" ] && [ "$(find "$TMPDIR" -name '*.done' | wc -l)" -eq 6 ]; }; then
			echo "$PPID" >>"$TAIL"
			exit 0
		fi
		/bin/sleep 0.02
	done
elif [ "${SATURATED:-}" ]; then
	# Advance only the first eight folder timers, together, after every
	# slot is stuck. The global alarm waits for the stopped read's record
	# and the ninth folder's.
	if [ "$1" = "$KATA_LAYER_DEADLINE_S" ]; then
		for n in $(seq 1 500); do
			[ "$(find "$TMPDIR" -name '*.done' | wc -l)" -lt 2 ] || exit 0
			/bin/sleep 0.02
		done
		exit 1
	fi
	[ ! -e "$DEADLINE_READY.released" ] || exec /bin/sleep 30
	echo "$$" >>"$DEADLINE_READY.timers"
	for n in $(seq 1 500); do
		if [ -s "$DEADLINE_READY.stalls" ] && [ "$(wc -l <"$DEADLINE_READY.stalls")" -eq 8 ] &&
			[ "$(wc -l <"$DEADLINE_READY.timers")" -eq 8 ]; then
			: >"$DEADLINE_READY.released"
			exit 0
		fi
		/bin/sleep 0.02
	done
else
	[ "$1" = "$KATA_LAYER_DEADLINE_S" ] || exec /bin/sleep 30
	for n in $(seq 1 500); do
		if [ -s "$DEADLINE_READY" ] && [ "$(find "$TMPDIR" -name '*.done' | wc -l)" -eq 8 ]; then exit 0; fi
		/bin/sleep 0.02
	done
fi
exit 1
EOF
chmod +x "$tmp/bin/sleep"
mkdir "$w/0-slow"
printf '%s\tslow\n' "$w/0-slow" >>"$map"
run slow KATA_LAYER_DEADLINE_S=2 DEADLINE_READY="$tmp/kata-hang" -- "$(req "$w/0-slow" "$w/app" "$w/site" "$w"/plain{1..6})"
[ "$(rc slow)" = 0 ] && jq -e --arg w "$w" '
	.dirs["\($w)/0-slow"] as $slow | ($slow.title | contains("within 2 seconds"))
	and $slow.vals == null and .dirs["\($w)/app"].vals.open == 4
	and .dirs["\($w)/site"].vals.open == 3 and .totals[2].value == "7"
' "$tmp/run/slow.out" >/dev/null || fail "deadline: $(cat "$tmp/run/slow.err")"
[ -s "$tmp/kata-hang" ] || fail "the deadline fired before kata started"
kata_pid=$(cat "$tmp/kata-hang")
for _ in $(seq 1 100); do
	case "$(ps -p "$kata_pid" -o state= | tr -d ' ')" in '' | Z*) break ;; esac
	sleep 0.02
done
case "$(ps -p "$kata_pid" -o state= | tr -d ' ')" in
	'' | Z*) ;;
	*) fail "a kata call outlived the deadline" ;;
esac
echo "ok   the deadline stops a hung call without blocking later folders or dropping their results"

stalled=("$w"/0-stall{1..8})
mkdir "${stalled[@]}"
printf '%s\tslow\n' "${stalled[@]}" >>"$map"
run saturated KATA_LAYER_DEADLINE_S=2 SATURATED=1 DEADLINE_READY="$tmp/full-pool" -- "$(req "${stalled[@]}" "$w/site")"
[ -e "$tmp/full-pool.released" ] && [ "$(rc saturated)" = 0 ] &&
	jq -e --arg w "$w" --slurpfile good "$out" '
		.dirs as $d | all($ARGS.positional[]; $d[.] | .bits[0].tone == "warn" and .vals == null and .lines == null)
		and ([$ARGS.positional[] | select($d[.].title | contains("within 1 seconds"))] | length) == 1
		and $d["\($w)/site"] == $good[0].dirs["\($w)/site"]
		and ([.totals[].value] == ["2", "1", "3", "8"])
	' --args "${stalled[@]}" <"$tmp/run/saturated.out" >/dev/null || fail "eight stalled folders: $(cat "$tmp/run/saturated.err")"
echo "ok   one of eight stalled folders gives its slot to the ninth project; the others keep the request deadline"

# Two slow reads outlast their share after the ninth folder got a slot.
# No folder waits, so both still publish their facts.
mkdir "$w"/0-tail{1,2} "$gen/tail"
cp "$fixtures"/cases/demo/{ready,list}.json "$gen/tail/"
echo 6 >"$gen/tail/ready.sleep"
printf '%s\t%s\n' "$w/0-tail1" "$gen/tail" "$w/0-tail2" "$gen/tail" >>"$map"
tail_req=$(req "$w"/0-tail{1,2} "$w"/plain{1..6} "$w/site")
run tail KATA_LAYER_DEADLINE_S=2 TAIL="$tmp/tail-timers" -- "$tail_req"
[ -s "$tmp/tail-timers" ] && [ "$(rc tail)" = 0 ] && jq -e --arg w "$w" --slurpfile good "$out" '
	.dirs as $d | $good[0].dirs as $g
	| all(["0-tail1", "0-tail2"][]; $d["\($w)/\(.)"] | .vals == $g["\($w)/app"].vals and (.lines.ready | length) == 3)
	and $d["\($w)/site"] == $g["\($w)/site"]
	and ([.totals[].value] == ["5", "2", "7"])
' "$tmp/run/tail.out" >/dev/null || fail "slow tail: $(cat "$tmp/run/tail.err")"
echo "ok   slow reads past their share still publish their facts when no folder waits"

# Pause the scheduler just after it receives the first completion. Both
# slow timers expire before it can act on that slot.
cat >"$tmp/paused" <<'EOF'
read() {
	command read "$@" || return 1
	if [ "$2" = slot ]; then
		: >"$TAIL.slot"
		sleep 6 || return 1
		: >"$TAIL.resumed"
	fi
}
. "$LAYER"
EOF
layer=$provider
provider="$tmp/paused" run paused LAYER="$layer" KATA_LAYER_DEADLINE_S=2 TAIL="$tmp/paused-timers" -- "$tail_req"
rm "$tmp/bin/sleep"
[ -f "$tmp/paused-timers.slot" ] && [ "$(rc paused)" = 0 ] &&
	jq -e --slurpfile tail "$tmp/run/tail.out" '. == $tail[0]' "$tmp/run/paused.out" >/dev/null ||
	fail "a timer took the last ticket after a slot opened: $(cat "$tmp/run/paused.err")"
echo "ok   a free slot reserves the last folder even when the scheduler pauses"

# --- Keep the smaller project's drafts and all counts under the byte limit.
run big -- "$(req "$w/app" "$w/big")"
[ "$(rc big)" = 0 ] && [ "$(wc -c <"$tmp/run/big.out")" -le 1048576 ] &&
	jq -e --arg w "$w" --slurpfile good "$out" '
		.dirs["\($w)/big"] as $b | $b.vals.open == 64 and $b.lines == null
		and $b.items[0].tone == "warn" and .totals[2].value == "68"
		and .dirs["\($w)/app"] == $good[0].dirs["\($w)/app"]
	' "$tmp/run/big.out" >/dev/null || fail "large answer: $(cat "$tmp/run/big.err")"
echo "ok   an oversized list keeps its counts and leaves the other project's drafts intact"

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
	echo 'local PARTIAL = '"$(long_string "$tmp/run/partial.out")"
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
check(describe.moves == true, "the describe answer advertises moves")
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
local partial = decode(PARTIAL)
check(Layers.provider_take("kata", partial, true, nil, true) == nil, "partial answer refused")
local mixed = Layers.provider("kata") :: any
check(mixed.totals[1].sub == "Partial", "partial totals")
for dir, raw in partial.dirs do
	local f = mixed.dirs[dir]
	if raw.bits then
		check(f.bits[1].tone == "warn" and f.items[1].text == raw.items[1].text and not f.vals and not f.lines, "failed folder " .. dir)
	else
		check(f.lines.ready[1].tap.kind == "draft", "healthy draft " .. dir)
	end
end
print("ok   Simul accepts partial totals, folder warnings and healthy drafts together")
LUA
} >"$tmp/take.luau"
(cd "$tmp" && luau take.luau) || fail "Layers.provider_take did not take the answer"
