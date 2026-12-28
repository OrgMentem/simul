#!/bin/bash
# tools/spheres-write.sh, the lock and rename of Simul's spheres file
# (compare and swap protocol), on a temp spheres_file: a free lock, a lock held by a live
# pid (refused after about 2 s, exit 3, the file unchanged), a lock whose pid
# is dead (removed, the write goes through), a file another program changed
# after Simul's read (exit 4, nothing written), no file yet, and the shared
# fixtures' wrapper. XDG_CONFIG_HOME and XDG_STATE_HOME point at the temp
# folder, and the real ~/.config/simul/spheres.json must be exactly
# as it was before (or still absent).
set -u
cd "$(dirname "$0")/.."
SCRIPT=$PWD/tools/spheres-write.sh
fail=0
check() { if [ "$2" = 0 ]; then echo "ok   $1"; else echo "FAIL $1"; fail=1; fi; }


tmp=$(mktemp -d /tmp/ar-spheres-test.XXXXXX)
tmp=$(cd "$tmp" && pwd -P)
trap 'rm -rf "$tmp"' EXIT
export XDG_CONFIG_HOME=$tmp/config XDG_STATE_HOME=$tmp/state
dir=$XDG_CONFIG_HOME/simul
reg=$dir/spheres.json
lock=$reg.lock
mkdir -p "$dir"

newtmp() { t=$dir/.spheres.json.test-$RANDOM.tmp; printf '%s\n' "$1" >"$t"; echo "$t"; }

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

# Preserve the last readable policy when the candidate exceeds the editor's read bound.
t=$(newtmp '{}')
perl -e 'print " " x (1024 * 1024)' >>"$t"
out=$(sh "$SCRIPT" "$reg" "$lock" "$t" present <"$reg")
rc=$?
check "an oversized write leaves the readable policy intact" $([ "$rc" = 1 ] && [[ $out == *"1 MiB"* ]] && [ "$(cat "$reg")" = '{"v":2}' ] && [ ! -e "$t" ] && [ ! -e "$lock" ] && echo 0 || echo 1)

# The policy keeps the mode the person gave it; a new file is 0600.
check "no file: the new file is 0600" $([ "$(perl -e 'printf "%o", (stat shift)[2] & 07777' "$reg")" = 600 ] && echo 0 || echo 1)
chmod 640 "$reg"
t=$(newtmp '{"v":2}'); chmod 666 "$t"
sh "$SCRIPT" "$reg" "$lock" "$t" present <"$reg"
check "a write keeps the file's mode" $([ $? = 0 ] && [ "$(perl -e 'printf "%o", (stat shift)[2] & 07777' "$reg")" = 640 ] && echo 0 || echo 1)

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

# A file appeared where Simul saw none: exit 4.
t=$(newtmp '{"v":4}')
sh "$SCRIPT" "$reg" "$lock" "$t" absent </dev/null
check "a file appeared after a read of none: exit 4" $([ $? = 4 ] && echo 0 || echo 1)

# A lock held by a live pid: refused after about 2 s, its pid printed.
sleep 30 &
live=$!
mkdir "$lock" && echo "$live" >"$lock/pid"
t=$(newtmp '{"v":5}')
out=$(PERL5LIB="$PWD/tests/helpers" PERL5OPT=-MSimulTestLock SIMUL_TEST_SLEEP_LOG="$tmp/sleep-ms" \
	sh "$SCRIPT" "$reg" "$lock" "$t" present <"$reg")
rc=$?
check "a live lock: exit 3" $([ $rc = 3 ] && echo 0 || echo 1)
check "a live lock: the holder's pid is printed" $([ "$out" = "$live" ] && echo 0 || echo 1)
check "a live lock: it tried for 2 s on the logical clock" $([ "$(cat "$tmp/sleep-ms")" = 2000 ] && echo 0 || echo 1)
check "a live lock: still there, untouched" $([ "$(cat "$lock/pid")" = "$live" ] && echo 0 || echo 1)
check "a live lock: the file is unchanged" $(cmp -s "$reg" "$tmp/seen-by-other" && echo 0 || echo 1)
kill "$live" 2>/dev/null
wait "$live" 2>/dev/null

# The same lock now that its pid is dead: removed, the write goes through.
t=$(newtmp '{"v":6}')
sh "$SCRIPT" "$reg" "$lock" "$t" present <"$reg"
check "a dead pid's lock is removed and the write goes through" $([ $? = 0 ] && [ "$(cat "$reg")" = '{"v":6}' ] && [ ! -e "$lock" ] && [ ! -e "$lock.break" ] && echo 0 || echo 1)

# An ownerless legacy lock can still belong to a paused writer, even after a long delay.
mkdir "$lock"
touch -t 200001010000 "$lock"
t=$(newtmp '{"v":7}')
out=$(sh "$SCRIPT" "$reg" "$lock" "$t" present <"$reg")
rc=$?
check "an old ownerless lock stays put with clear removal guidance" $([ "$rc" = 3 ] && [ "$out" = "The lock $lock has no recorded owner. Remove it only when no writer runs." ] && [ -d "$lock" ] && [ ! -e "$lock/pid" ] && echo 0 || echo 1)
: >"$lock/pid"
touch -t 200001010000 "$lock" "$lock/pid"
t=$(newtmp '{"v":7}')
out=$(sh "$SCRIPT" "$reg" "$lock" "$t" present <"$reg")
rc=$?
check "an old empty pid file also stays put" $([ "$rc" = 3 ] && [ "$out" = "The lock $lock has no recorded owner. Remove it only when no writer runs." ] && [ -f "$lock/pid" ] && [ ! -s "$lock/pid" ] && [ "$(cat "$reg")" = '{"v":6}' ] && echo 0 || echo 1)
rm -rf "$lock"

sleep 30 &
live=$!
mkdir "$lock"
printf '%s\n' "$live" >"$lock/pid"
printf '%s\n' "an earlier owner with the same pid" >"$lock/start"
t=$(newtmp '{"v":7,"reused":true}')
sh "$SCRIPT" "$reg" "$lock" "$t" present <"$reg"
check "a changed start time proves the recorded owner is gone" $([ $? = 0 ] && kill -0 "$live" && [ "$(cat "$reg")" = '{"v":7,"reused":true}' ] && [ ! -e "$lock" ] && echo 0 || echo 1)
kill "$live" 2>/dev/null
wait "$live" 2>/dev/null

# Two writers that read the same text: one writes, the other gets exit 4 (Simul then reads again).
printf '%s\n' '{"v":8}' >"$reg"
cp "$reg" "$tmp/v8"
t1=$(newtmp '{"v":"a"}'); t2=$(newtmp '{"v":"b"}')
sh "$SCRIPT" "$reg" "$lock" "$t1" present <"$tmp/v8" & p1=$!
sh "$SCRIPT" "$reg" "$lock" "$t2" present <"$tmp/v8" & p2=$!
wait $p1; r1=$?; wait $p2; r2=$?
check "two writers on the same read: one writes, the other is told the file changed ($r1 $r2)" $( { [ $r1 = 0 ] && [ $r2 = 4 ]; } || { [ $r1 = 4 ] && [ $r2 = 0 ]; } && echo 0 || echo 1)

# Prepare requests through the production Luau writer, then execute its real
# lock/compare/rename script. The CLI has no filesystem API, so only IO is fake.
mkdir -p "$tmp/lib"
cp lib/spheres.luau lib/spheres_file.luau lib/ojson.luau lib/once.luau lib/trim.luau "$tmp/lib/"
cat >"$tmp/mode-requests.luau" <<'LUA'
local J = require("./lib/ojson")
local Spheres = require("./lib/spheres")
local Store = require("./lib/spheres_file")
local path = "/tmp/focus-writer/simul/spheres.json"
local initial = J.encode(J.decode([[{
  "version":2,"owner":"tools","unknown":{"z":17,"a":[false,null]},
  "spheres":[
    {"name":"dev","allow":["g"],"deny":["l"],"projects_folder":null,"from":"pattern","unknown":{"z":1,"a":2}},
    {"name":"pim","projects_folder":"~/pim","modes":["Personal"],"from":"seed"}
  ],
  "lists":{"g":{"restricted":true,"items":[],"unknown":true},"l":{"items":[]}},"x-root":["/usr"],
  "editors":{"other":{"untouched":true},"simul":{"seeded":1}}
}]]))
local files = { [path] = initial }
local requests, runs, writes, changed = {}, 0, 0, 0
local io = {
	getenv = function(k) return ({HOME="/Users/u", XDG_CONFIG_HOME="/tmp/focus-writer", SIMUL_FIXTURE="1"})[k] end,
	fs = {
		exists = function(p) return files[p] ~= nil end,
		read = function(p) return assert(files[p]) end,
		write = function(p, text) writes += 1; files[p] = text end,
		mkdir = function() end,
		remove = function(p) files[p] = nil end,
	},
	now = function() return 10000 end,
	plugin_dir = ".",
	run = function(argv, opts, done)
		runs += 1
	assert(argv[2] == "./tools/spheres-write.sh", "writer must resolve from the package's own root")
		local request = J.obj()
		J.set(request, "before", opts.stdin)
		J.set(request, "after", files[argv[5]])
		J.set(request, "mode", argv[6])
		table.insert(requests, request)
		files[path], files[argv[5]] = files[argv[5]], nil
		done({status=0})
	end,
}
for _ = 1, 2 do
	local done = false
	Store.change(io, {}, "/Users/u", function(tree)
		return Spheres.toggle_mode(tree, "dev", "Work")
	end, function(ok, why) assert(ok, why); done = true end)
	assert(done)
end
assert(runs == 2 and writes == 2 and files[path] == initial, "add/remove must restore every ordered key")
files[path] = string.gsub(initial, '"owner": "tools"', '"owner": "hand"')
local hand = files[path]
local refused = false
Store.change(io, {}, "/Users/u", function(tree)
	changed += 1
	return Spheres.toggle_mode(tree, "dev", "Work")
end, function(ok, why) refused = not ok and why ~= nil end)
assert(refused and changed == 0 and runs == 2 and writes == 2 and files[path] == hand, "hand must write nothing")
print(J.encode(J.arr(requests)))
LUA
luau "$tmp/mode-requests.luau" >"$tmp/mode-requests.json"
check "mode taps: prepared by Store.change, hand makes no request or temp write" $?
python3 - "$tmp" <<'PY'
import json, pathlib, sys
root = pathlib.Path(sys.argv[1])
requests = json.loads((root / "mode-requests.json").read_text())
assert len(requests) == 2
for i, request in enumerate(requests):
    before, after = json.loads(request["before"]), json.loads(request["after"])
    assert request["mode"] == "present"
    assert [d["name"] for d in after["spheres"]] == ["dev", "pim"]
    assert after["spheres"][0].get("modes") == (["Work"] if i == 0 else None)
    for value in (before, after):
        value["spheres"][0].pop("modes", None)
    assert before == after, "a mode tap changes no other value"
    # The ordered encoding also preserves every object's key order.
    assert json.dumps(before) == json.dumps(after), "a mode tap reorders no key"
    (root / f"mode-{i}.before").write_text(request["before"])
    (root / f"mode-{i}.after").write_text(request["after"])
PY
check "mode taps: grants, limits, projects folder, from, unknown keys and sphere/key order survive" $?
cp "$tmp/mode-0.before" "$reg"
for i in 0 1; do
	t=$(newtmp "")
	cp "$tmp/mode-$i.after" "$t"
	sh "$SCRIPT" "$reg" "$lock" "$t" present <"$tmp/mode-$i.before"
	rc=$?
	check "mode tap $i: real writer adds/removes the mode" $([ "$rc" = 0 ] && cmp -s "$reg" "$tmp/mode-$i.after" && [ ! -e "$lock" ] && [ ! -e "$t" ] && echo 0 || echo 1)
done

# A linked destination can be missing, including its parent directory.
link=$dir/link.json
target=$tmp/target/new/spheres.json
ln -s "../../target/new/spheres.json" "$link"
t=$(newtmp '{"linked":true}')
sh "$SCRIPT" "$link" "$link.lock" "$t" absent </dev/null
check "a dangling link creates the real file and keeps the link" $([ $? = 0 ] && cmp -s "$target" "$link" && [ -L "$link" ] && [ ! -e "$target.lock" ] && echo 0 || echo 1)

ln -s "$dir" "$tmp/folder-alias"
check "project paths resolve through folder links" $(printf '%s\0%s\0' "$tmp/folder-alias" "$dir" | sh "$SCRIPT" --folders | cmp -s - <(printf '%s\0%s\0' "$dir" "$dir") && echo 0 || echo 1)
ln -s "$target" "$dir/marker"
check "the resolver follows file links and paths below folder links" $(printf '%s\0%s\0' "$dir/marker" "$tmp/folder-alias/absent" | sh "$SCRIPT" --folders | cmp -s - <(printf '%s\0%s\0' "$target" "$dir/absent") && echo 0 || echo 1)
ln -s .. "$dir/parent-marker"
ln -s "$tmp/gone.json" "$tmp/dangling.json"
check "--resolve marks a dangling leaf link" $([ "$(sh "$SCRIPT" --resolve "$tmp/dangling.json")" = "$tmp/gone.json
link" ] && echo 0 || echo 1)
check "--resolve marks an absent path under a folder link as a plain file" $([ "$(sh "$SCRIPT" --resolve "$tmp/folder-alias/none.json")" = "$dir/none.json
file" ] && echo 0 || echo 1)
check "a marker link to a parent resolves outside its folder" $(printf '%s\0' "$dir/parent-marker" | sh "$SCRIPT" --markers | cmp -s - <(printf '%s\0' "${dir%/*}") && echo 0 || echo 1)

markers=() marker_results=()
for (( i=0; i<800; i++ )); do
	markers+=("$dir/marker" "$dir/absent")
	marker_results+=("$target" "")
done
check "one marker process resolves a 1600-path batch and records misses" $(
	printf '%s\0' "${markers[@]}" | sh "$SCRIPT" --markers | cmp -s - <(printf '%s\0' "${marker_results[@]}") && echo 0 || echo 1
)
folders=() folder_results=()
for (( i=0; i<4000; i++ )); do
	folders+=("$tmp/folder-alias/archived/$i")
	folder_results+=("$dir/archived/$i")
done
check "the folder resolver handles archived paths under a symlinked ancestor" $(
	printf '%s\0' "${folders[@]}" | sh "$SCRIPT" --folders | cmp -s - <(printf '%s\0' "${folder_results[@]}") && echo 0 || echo 1
)

# A policy file inside its Kit folder needs the host grant, and the grant is
# checked for the resolved file: here the whole parent folder is the link, so
# the leaf is not a link, and the write still must ask.
mkdir -p "$tmp/Case/App"; : >"$tmp/Case/App/Marker"; ln -s CASE "$tmp/case-link"
if [ -d "$tmp/CASE" ]; then
	typed() { printf '%s\0%s\0%s\0' "$tmp/CASE/app" "$tmp/case-link/APP" "$tmp/case/APP/Marker"; }
	disk() { printf '%s\0%s\0%s\0' "$tmp/Case/App" "$tmp/Case/App" "$tmp/Case/App/Marker"; }
	for mode in --folders --markers; do
		check "$mode returns the folder names on disk" $(typed | sh "$SCRIPT" "$mode" | cmp -s - <(disk) && echo 0 || echo 1)
	done
	check "a missing folder keeps its typed name under the parent's name on disk" $(printf '%s\0' "$tmp/case/APP/New/Deep" | sh "$SCRIPT" --folders | cmp -s - <(printf '%s\0' "$tmp/Case/App/New/Deep") && echo 0 || echo 1)
else
	echo "skip folder names in another letter case: this volume is case-sensitive"
fi
consentdir=$tmp/consent
mkdir -p "$consentdir/real" "$consentdir/linked"
ln -s real "$consentdir/kit"
rmdir "$consentdir/linked"
policy='{"version":2,"owner":"tools","spheres":[],"editors":{"simul":{"kit_folder":"'"$consentdir"'/kit"}}}'
printf '%s\n' "$policy" >"$consentdir/real/spheres.json"
t=$(newtmp '{"v":9}')
out=$(sh "$SCRIPT" "$consentdir/kit/spheres.json" "$consentdir/kit/spheres.json.lock" "$t" present <"$consentdir/real/spheres.json" 2>&1)
rc=$?
check "a linked parent folder still asks for host consent" $([ "$rc" = 1 ] && [ "$out" = "No local consent to change $consentdir/real/spheres.json" ] && [ "$(cat "$consentdir/real/spheres.json")" = "$policy" ] && echo 0 || echo 1)

# An editor takes no lock: it can save while the writer records history, long after the first compare. The writer's
# wait for the history queue holds that window open.
(
	export HOME=$tmp/history-home
	mkdir -p "$HOME/.bun/bin" && ln -s "$(command -v bun)" "$HOME/.bun/bin/bun"
	q=$XDG_STATE_HOME/simul/kit-journal/policy-images
	mkdir -p "$q"
	echo '{"version":1,"snapshot":"x"}' >"$q/enabled"
	# window MODE: a write waits for the queue; "$@" runs as the outside program; rc is the writer's exit.
	window() {
		mode=$1; shift
		sleep 30 &
		holder=$!
		sh "$SCRIPT" --lock "$q/queue.lock" "$holder" 100
		t=$(newtmp '{"version":2,"owner":"tools","spheres":[{"name":"board"}]}')
		if [ "$mode" = absent ]; then sh "$SCRIPT" "$window_reg" "$window_reg.lock" "$t" absent </dev/null & else
			sh "$SCRIPT" "$window_reg" "$window_reg.lock" "$t" present <"$tmp/start" & fi
		writer=$!
		for (( i=0; i<1000; i++ )); do
			compgen -G "$q/.spheres-lock.*" >/dev/null && break
			sleep 0.01
		done
		"$@"
		rm -rf "$q/queue.lock"
		wait "$writer"
		rc=$?
		kill "$holder"; wait "$holder" 2>/dev/null
	}
	save() { printf '%s\n' "$outside" >"$reg.swp" && mv "$reg.swp" "$reg"; }
	left() { ls -A "$dir" "$q" | grep -cE '\.tmp$|^[0-9]+\.json$|spheres-write|spheres-prior|lock'; }
	outside='{"version":2,"owner":"tools","spheres":[{"name":"typed"}]}'
	printf '%s\n' '{"version":2,"owner":"tools","spheres":[]}' >"$tmp/start"
	window_reg=$reg

	cp "$tmp/start" "$reg"
	before=$(left)
	window present save
	check "a save during the history record: exit 4 and the save stays ($rc)" $([ "$rc" = 4 ] && [ "$(cat "$reg")" = "$outside" ] && echo 0 || echo 1)
	check "a save during the history record: no record, temp file or lock left" $([ "$(left)" = "$before" ] && echo 0 || echo 1)

	rm -f "$reg"
	window absent save
	check "a file made during a first write: exit 4 and that file stays ($rc)" $([ "$rc" = 4 ] && [ "$(cat "$reg")" = "$outside" ] && echo 0 || echo 1)

	rm -f "$reg"
	ln -s first.json "$reg"
	before=$(left)
	window absent ln -sfn second.json "$reg"
	check "a dangling link retargeted during a first write: exit 4 and neither file appears ($rc)" $([ "$rc" = 4 ] && [ "$(readlink "$reg")" = second.json ] && [ ! -e "$dir/first.json" ] && [ ! -e "$dir/second.json" ] && echo 0 || echo 1)
	check "a retargeted first write leaves no record, temp file or lock" $([ "$(left)" = "$before" ] && echo 0 || echo 1)

	rm -f "$reg"
	window absent true
	check "a first write with history still creates the file ($rc)" $([ "$rc" = 0 ] && [ -f "$reg" ] && ! ls -A "$dir" | grep -q spheres-prior && echo 0 || echo 1)

	cp "$tmp/start" "$tmp/one.json"; cp "$tmp/start" "$tmp/two.json"
	window_reg=$dir/repointed.json
	ln -s "$tmp/one.json" "$window_reg"
	window present ln -sfn "$tmp/two.json" "$window_reg"
	check "a link that names another file by the time of the rename: exit 4, both files stay ($rc)" $([ "$rc" = 4 ] && cmp -s "$tmp/one.json" "$tmp/start" && cmp -s "$tmp/two.json" "$tmp/start" && echo 0 || echo 1)
	# A held history queue is named: a number alone would read as the holder of the spheres file.
	sleep 30 &
	holder=$!
	mkdir "$q/queue.lock" && echo "$holder" >"$q/queue.lock/pid"
	cp "$tmp/start" "$reg"
	t=$(newtmp '{"version":2,"owner":"tools","spheres":[{"name":"board"}]}')
	out=$(PERL5LIB="$PWD/tests/helpers" PERL5OPT=-MSimulTestLock SIMUL_TEST_SLEEP_LOG="$tmp/queue-sleep-ms" \
		sh "$SCRIPT" "$reg" "$lock" "$t" present <"$tmp/start")
	rc=$?
	check "a held history queue: exit 3, its holder and lock named, nothing written ($out)" $([ "$rc" = 3 ] && [ "$out" = "The spheres file history queue is locked by process $holder ($q/queue.lock)" ] && cmp -s "$reg" "$tmp/start" && [ ! -e "$t" ] && echo 0 || echo 1)
	kill "$holder"; wait "$holder" 2>/dev/null
	rm -rf "$q/queue.lock"
	rm -f "$q/enabled"
	exit $fail
) || fail=1

# The writer needs no temp folder of the session.
t=$(newtmp '{"v":10}')
printf '%s\n' '{"v":9}' >"$reg"
printf '%s\n' '{"v":9}' | TMPDIR=$tmp/gone sh "$SCRIPT" "$reg" "$lock" "$t" present
check "a TMPDIR that is gone does not stop a write" $([ $? = 0 ] && [ "$(cat "$reg")" = '{"v":10}' ] && echo 0 || echo 1)

# A new file takes its place in one step. A writer that dies between a link and its unlink leaves two names.
printf '%s\n' 'package SimulTestKillLink; BEGIN { *CORE::GLOBAL::link = sub ($$) { CORE::link($_[0], $_[1]); kill "KILL", $$ } } 1;' >"$tmp/SimulTestKillLink.pm"
rm -f "$reg"
t=$(newtmp '{"v":11}')
PERL5LIB=$tmp PERL5OPT=-MSimulTestKillLink sh "$SCRIPT" "$reg" "$lock" "$t" absent </dev/null
check "a new file is published with one name" $([ $? = 0 ] && [ "$(perl -e 'print((stat shift)[3])' "$reg")" = 1 ] && echo 0 || echo 1)

# The Luau wrapper holds the shared JSON fixtures, byte for byte.
check "tests/fixtures/spheres/fixtures.luau matches the JSON files (run wrap.sh)" $(bash tests/fixtures/spheres/wrap.sh | cmp -s - tests/fixtures/spheres/fixtures.luau && echo 0 || echo 1)

exit $fail
