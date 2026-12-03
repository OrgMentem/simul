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
cp lib/spheres.luau lib/spheres_file.luau lib/ojson.luau "$tmp/lib/"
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

# Pause after both locks are held, then create or retarget the destination.
legacy=$tmp/legacy.json
printf '%s\n' '{"version":1}' >"$legacy"
for mode in create appeared directory retarget; do
	dest=$tmp/migrate-$mode.json
	original=$dest
	if [ "$mode" = retarget ]; then
		original=$tmp/replaced-link-target.json
		ln -s "$original" "$dest"
	fi
	in=$tmp/migrate-in
	out=$tmp/migrate-out
	mkfifo "$in" "$out"
	sh "$SCRIPT" --migrate "$dest" "$legacy" "$tmp/no-source" <"$in" >"$out" &
	child=$!
	exec 3>"$in" 4<"$out"
	read -r ready work <&4
	[ "$ready" = ready ] || exit 1
	printf '%s\n' migrated >"$work/new"
	case $mode in
		appeared) printf '%s\n' external >"$dest" ;;
		directory) mkdir "$dest" ;;
		retarget)
			rm "$dest"
			ln -s "$tmp/new-link-target.json" "$dest"
			printf '%s\n' external >"$tmp/new-link-target.json"
			;;
	esac
	printf 'commit\n' >&3
	exec 3>&- 4<&-
	wait "$child"
	rc=$?
	case $mode in
		create)  [ "$rc" = 0 ] && [ "$(cat "$dest")" = migrated ] ;;
		appeared) [ "$rc" = 4 ] && [ "$(cat "$dest")" = external ] ;;
		directory) [ "$rc" = 4 ] && [ -d "$dest" ] && [ ! -e "$dest/new" ] ;;
		retarget) [ "$rc" = 4 ] && [ ! -e "$original" ] && [ "$(cat "$dest")" = external ] ;;
	esac
	check "migration commit: $mode" $?
	check "migration releases locks and removes the temp file: $mode" $([ ! -e "$original.lock" ] && [ ! -e "$legacy.lock" ] && [ ! -e "$work" ] && echo 0 || echo 1)
	rm "$in" "$out"
done

# A volume without hard links must refuse migration, never rename into place.
unsupported_script=$tmp/write-unsupported.sh
{
	cat <<'SH'
link() {
	case "$LINK_CASE" in
		dangling) ln -s "$2.target" "$2" ;;
		denied) echo 'Permission denied' >&2; return 1 ;;
	esac
	echo 'Operation not supported' >&2
	return 1
}
mv() { echo 'unexpected migration rename' >&2; return 99; }
SH
	cat "$SCRIPT"
} >"$unsupported_script"
for mode in unsupported dangling denied; do
	dest=$tmp/no-exclusive-create-$mode.json
	in=$tmp/no-exclusive-create-in
	out=$tmp/no-exclusive-create-out
	mkfifo "$in" "$out"
	LINK_CASE=$mode sh "$unsupported_script" --migrate "$dest" "$legacy" "$tmp/no-source" <"$in" >"$out" &
	child=$!
	exec 3>"$in" 4<"$out"
	read -r ready work <&4
	[ "$ready" = ready ] || exit 1
	printf '%s\n' migrated >"$work/new"
	printf 'commit\n' >&3
	exec 3>&-
	wait "$child"
	rc=$?
	result=$(cat <&4)
	exec 4<&-
	case $mode in
		unsupported) [ "$rc" = 5 ] && [ ! -e "$dest" ] && [[ "$result" = *"does not support exclusive creation"* ]] ;;
		dangling) [ "$rc" = 4 ] && [ -L "$dest" ] && [ "$(readlink "$dest")" = "$dest.target" ] && [ ! -e "$dest.target" ] ;;
		denied) [ "$rc" = 1 ] && [ ! -e "$dest" ] && [[ "$result" = *"Permission denied"* ]] ;;
	esac
	check "migration without a hard link: $mode" $?
	check "refused migration keeps its old file and releases both locks: $mode" $([ "$(cat "$legacy")" = '{"version":1}' ] && [ ! -e "$legacy.lock" ] && [ ! -e "$dest.lock" ] && [ ! -e "$work" ] && echo 0 || echo 1)
	rm "$in" "$out"
done

ln -s "$dir" "$tmp/folder-alias"
check "project paths resolve through folder links" $(printf '%s\0%s\0' "$tmp/folder-alias" "$dir" | sh "$SCRIPT" --folders | cmp -s - <(printf '%s\0%s\0' "$dir" "$dir") && echo 0 || echo 1)
ln -s "$target" "$dir/marker"
check "the resolver follows file links and paths below folder links" $(printf '%s\0%s\0' "$dir/marker" "$tmp/folder-alias/absent" | sh "$SCRIPT" --folders | cmp -s - <(printf '%s\0%s\0' "$target" "$dir/absent") && echo 0 || echo 1)
ln -s .. "$dir/parent-marker"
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

# The Luau wrapper holds the shared JSON fixtures, byte for byte.
check "tests/fixtures/spheres/fixtures.luau matches the JSON files (run wrap.sh)" $(bash tests/fixtures/spheres/wrap.sh | cmp -s - tests/fixtures/spheres/fixtures.luau && echo 0 || echo 1)

exit $fail
