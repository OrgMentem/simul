#!/bin/bash
# tools/kv-sweep.sh --stale-lists names both shapes of
# a closed roster's list, the legacy roster_v2:<pane> and the store pointer
# store_v1:roster_v2:<pane>, keeps an open pane's (roster_blocks panes or
# excess), and with --apply removes a removed pointer's slot files, except one
# a key left in kv.json still points at. A fixture kv.json in a temporary
# folder; synthetic keys only. Exits non-zero when a check fails.
set -u
cd "$(dirname "$0")/.." || exit 1

tmp=$(mktemp -d) || exit 1
trap 'rm -rf "$tmp"' EXIT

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

kv="$tmp/kv.json"
cat >"$kv" <<'EOF'
{
  "roster_blocks": { "panes": [1], "excess": [5] },
  "roster_v2:1": { "agents": [] },
  "roster_v2:2": { "agents": [] },
  "store_v1:roster_v2:1": { "file": "store-roster_v2%3a1-A.json", "rev": 4 },
  "store_v1:roster_v2:3": { "file": "store-roster_v2%3a3-B.json", "rev": 9 },
  "store_v1:roster_v2:5": { "file": "store-roster_v2%3a5-A.json", "rev": 2 },
  "store_v1:roster_winlist_v2:main": { "file": "store-roster_winlist_v2%3amain-A.json", "rev": 3 },
  "elsewhere": { "file": "store-roster_v2%3a3-A.json" }
}
EOF
for name in store-roster_v2%3a1-A.json store-roster_v2%3a3-A.json store-roster_v2%3a3-B.json \
	store-roster_v2%3a5-A.json store-roster_v2%3a6-A.json store-roster_winlist_v2%3amain-A.json; do
	echo '{}' >"$tmp/$name"
done

dry=$(bash tools/kv-sweep.sh --file "$kv" --stale-lists 2>&1)
check "dry run names the legacy key" 'printf "%s\n" "$dry" | grep -q "^roster_v2:2	"'
check "dry run names the store pointer" 'printf "%s\n" "$dry" | grep -q "^store_v1:roster_v2:3	"'
check "dry run lists the pointer's slot files" 'printf "%s\n" "$dry" | grep -q "^store-roster_v2%3a3-A.json	" && printf "%s\n" "$dry" | grep -q "^store-roster_v2%3a3-B.json	"'
check "dry run keeps the open and excess panes" '! printf "%s\n" "$dry" | grep -Eq "^(store_v1:)?roster_v2:[15]	|%3a[15]-"'
check "dry run leaves other keys" '! printf "%s\n" "$dry" | grep -Eq "^(store_v1:roster_winlist|elsewhere)"'
check "dry run changes nothing" '[ -f "$tmp/store-roster_v2%3a3-B.json" ] && jq -e "has(\"store_v1:roster_v2:3\")" "$kv" >/dev/null'

bash tools/kv-sweep.sh --file "$kv" --stale-lists --apply >"$tmp/out" 2>&1
rc=$?
check "apply exits 0" '[ "$rc" -eq 0 ]'
check "apply removes both stale keys" 'jq -e "(has(\"roster_v2:2\") or has(\"store_v1:roster_v2:3\")) | not" "$kv" >/dev/null'
check "apply keeps the open keys" 'jq -e "has(\"roster_v2:1\") and has(\"store_v1:roster_v2:1\") and has(\"store_v1:roster_v2:5\") and has(\"elsewhere\")" "$kv" >/dev/null'
check "apply removes the stale pointer's slot file" '[ ! -e "$tmp/store-roster_v2%3a3-B.json" ]'
check "apply keeps a slot file another key points at" '[ -f "$tmp/store-roster_v2%3a3-A.json" ] && grep -q "kept store-roster_v2%3a3-A.json" "$tmp/out"'
check "apply keeps the open panes' files and unnamed files" '[ -f "$tmp/store-roster_v2%3a1-A.json" ] && [ -f "$tmp/store-roster_v2%3a5-A.json" ] && [ -f "$tmp/store-roster_v2%3a6-A.json" ] && [ -f "$tmp/store-roster_winlist_v2%3amain-A.json" ]'

# The backup holds the slot files the sweep may remove,
# and the printed command puts them back with the old kv.json.
slots_bak=$(ls -d "$kv".bak-*.slots 2>/dev/null | head -n 1)
check "apply saves the slot files of the pointers it removes next to the backup" '[ -n "$slots_bak" ] && [ -f "$slots_bak/store-roster_v2%3a3-A.json" ] && [ -f "$slots_bak/store-roster_v2%3a3-B.json" ] && [ "$(ls "$slots_bak" | wc -l | tr -d " ")" -eq 2 ]'
check "apply says where both backups are and how to put them back" 'grep -q "^kv-sweep: backup .*kv.json.bak-" "$tmp/out" && grep -q "^kv-sweep: backup of 2 slot files .*\.slots$" "$tmp/out" && grep -q "^kv-sweep: to undo: cp -p " "$tmp/out"'

# In a folder with a space in its name (Tern's is "Application Support"): the
# pointer and both slot files go, and the printed command brings them back.
d="$tmp/two words"
mkdir "$d"
cat >"$d/kv.json" <<'EOF'
{ "store_v1:roster_v2:8": { "file": "store-roster_v2%3a8-A.json", "rev": 3 }, "keep": 1 }
EOF
echo '{"slot":"8A"}' >"$d/store-roster_v2%3a8-A.json"
echo '{"slot":"8B"}' >"$d/store-roster_v2%3a8-B.json"
cp -p "$d/kv.json" "$tmp/kv8.orig"
bash tools/kv-sweep.sh --file "$d/kv.json" --apply store_v1:roster_v2:8 >"$tmp/out8" 2>&1
check "the pointer and both slot files are gone after the sweep" '! jq -e "has(\"store_v1:roster_v2:8\")" "$d/kv.json" >/dev/null && [ ! -e "$d/store-roster_v2%3a8-A.json" ] && [ ! -e "$d/store-roster_v2%3a8-B.json" ]'
undo=$(sed -n 's/^kv-sweep: to undo: //p' "$tmp/out8")
(cd / && eval "$undo")
check "the printed undo command restores the pointer and both slot files" 'cmp -s "$d/kv.json" "$tmp/kv8.orig" && [ "$(cat "$d/store-roster_v2%3a8-A.json")" = "{\"slot\":\"8A\"}" ] && [ "$(cat "$d/store-roster_v2%3a8-B.json")" = "{\"slot\":\"8B\"}" ]'

# A slot file that cannot be saved stops the sweep before anything changes.
if [ "$(id -u)" -ne 0 ]; then
	u="$tmp/unreadable"
	mkdir "$u"
	echo '{ "store_v1:roster_v2:9": { "file": "store-roster_v2%3a9-A.json", "rev": 1 }, "keep": 1 }' >"$u/kv.json"
	echo '{}' >"$u/store-roster_v2%3a9-A.json"
	chmod 000 "$u/store-roster_v2%3a9-A.json"
	before=$(cat "$u/kv.json")
	bash tools/kv-sweep.sh --file "$u/kv.json" --apply store_v1:roster_v2:9 >"$tmp/out9" 2>&1
	rc=$?
	chmod 600 "$u/store-roster_v2%3a9-A.json"
	check "a slot file that cannot be saved stops the sweep with nothing changed" '[ "$rc" -ne 0 ] && grep -q "cannot back up store-roster_v2%3a9-A.json; nothing changed" "$tmp/out9" && [ "$(cat "$u/kv.json")" = "$before" ] && [ -f "$u/store-roster_v2%3a9-A.json" ]'
fi

# Two sweeps back to back, with `date` stopped at one second: each keeps its own
# kv.json copy and slot folder, and each undo command restores only its own.
mkdir "$tmp/clock" "$tmp/twice"
printf '#!/bin/sh\necho 20260101-000000\n' >"$tmp/clock/date"
chmod +x "$tmp/clock/date"
tw="$tmp/twice"
cat >"$tw/kv.json" <<'EOF'
{ "store_v1:roster_v2:10": { "file": "store-roster_v2%3a10-A.json", "rev": 1 }, "store_v1:roster_v2:11": { "file": "store-roster_v2%3a11-A.json", "rev": 1 }, "keep": 1 }
EOF
echo '{"slot":"10A"}' >"$tw/store-roster_v2%3a10-A.json"
echo '{"slot":"11A"}' >"$tw/store-roster_v2%3a11-A.json"
cp -p "$tw/kv.json" "$tmp/twice.orig"
PATH="$tmp/clock:$PATH" bash tools/kv-sweep.sh --file "$tw/kv.json" --apply store_v1:roster_v2:10 >"$tmp/out10" 2>&1
PATH="$tmp/clock:$PATH" bash tools/kv-sweep.sh --file "$tw/kv.json" --apply store_v1:roster_v2:11 >"$tmp/out11" 2>&1
bak1=$(sed -n 's/^kv-sweep: backup \(\/.*\)$/\1/p' "$tmp/out10")
bak2=$(sed -n 's/^kv-sweep: backup \(\/.*\)$/\1/p' "$tmp/out11")
check "two sweeps in one second keep two backups under two names" '[ -n "$bak1" ] && [ -n "$bak2" ] && [ "$bak1" != "$bak2" ] && [ -f "$bak1" ] && [ -f "$bak2" ] && [ -d "$bak1.slots" ] && [ -d "$bak2.slots" ]'
check "the first backup is the file before the first sweep, the second the file before the second" 'cmp -s "$bak1" "$tmp/twice.orig" && jq -e "has(\"store_v1:roster_v2:10\") | not" "$bak2" >/dev/null && jq -e "has(\"store_v1:roster_v2:11\")" "$bak2" >/dev/null'
check "each slot folder holds only its own sweep's slot file" '[ "$(ls "$bak1.slots")" = "store-roster_v2%3a10-A.json" ] && [ "$(ls "$bak2.slots")" = "store-roster_v2%3a11-A.json" ]'
undo2=$(sed -n 's/^kv-sweep: to undo: //p' "$tmp/out11")
(cd / && eval "$undo2")
check "the second sweep's undo brings back its own pointer and slot file, not the first's" 'jq -e "has(\"store_v1:roster_v2:11\") and (has(\"store_v1:roster_v2:10\") | not)" "$tw/kv.json" >/dev/null && [ -f "$tw/store-roster_v2%3a11-A.json" ] && [ ! -e "$tw/store-roster_v2%3a10-A.json" ]'
undo1=$(sed -n 's/^kv-sweep: to undo: //p' "$tmp/out10")
(cd / && eval "$undo1")
check "the first sweep's undo brings back the original file and its slot file" 'cmp -s "$tw/kv.json" "$tmp/twice.orig" && [ "$(cat "$tw/store-roster_v2%3a10-A.json")" = "{\"slot\":\"10A\"}" ]'

# The file changes on every try while the new one is built (a `chmod` wrapper
# appends to it right before the recheck): after five tries nothing changed,
# and no try leaves its temporary copy of kv.json behind.
mkdir "$tmp/busy" "$tmp/busybin"
cat >"$tmp/busy/kv.json" <<'EOF'
{ "store_v1:roster_v2:12": { "file": "store-roster_v2%3a12-A.json", "rev": 1 }, "keep": 1 }
EOF
echo '{}' >"$tmp/busy/store-roster_v2%3a12-A.json"
printf '#!/bin/sh\nprintf " " >>"%s"\nexec /bin/chmod "$@"\n' "$tmp/busy/kv.json" >"$tmp/busybin/chmod"
chmod +x "$tmp/busybin/chmod"
PATH="$tmp/busybin:$PATH" bash tools/kv-sweep.sh --file "$tmp/busy/kv.json" --apply store_v1:roster_v2:12 >"$tmp/outbusy" 2>&1
rc=$?
check "a file that keeps changing is left as it was, with no temporary copies" '[ "$rc" -ne 0 ] && grep -q "kept changing" "$tmp/outbusy" && [ -z "$(ls -A "$tmp/busy" | grep "^\.kv-sweep\.")" ] && jq -e "has(\"store_v1:roster_v2:12\")" "$tmp/busy/kv.json" >/dev/null'
# Another writer removes the key while the first try builds the new file: the
# second try finds nothing to remove and leaves no backup or slot folder.
mkdir "$tmp/gone" "$tmp/gonebin"
cat >"$tmp/gone/kv.json" <<'EOF'
{ "store_v1:roster_v2:13": { "file": "store-roster_v2%3a13-A.json", "rev": 1 }, "keep": 1 }
EOF
echo '{}' >"$tmp/gone/store-roster_v2%3a13-A.json"
printf '#!/bin/sh\nprintf "{ \\"keep\\": 1 }\\n" >"%s"\nexec /bin/chmod "$@"\n' "$tmp/gone/kv.json" >"$tmp/gonebin/chmod"
chmod +x "$tmp/gonebin/chmod"
PATH="$tmp/gonebin:$PATH" bash tools/kv-sweep.sh --file "$tmp/gone/kv.json" --apply store_v1:roster_v2:13 >"$tmp/outgone" 2>&1
rc=$?
check "a key removed by another writer during the sweep leaves no backup, slot folder or temporary copy" '[ "$rc" = 0 ] && grep -q "none of these keys" "$tmp/outgone" && [ -z "$(ls -A "$tmp/gone" | grep -E "\.bak-|^\.kv-sweep\.")" ]'

# A roster that registers between the choice of its stale list and the move of
# the new file: the keys are chosen from the snapshot whose hash the move
# checks, so the sweep chooses again and keeps that roster's pointer and files.
# A jq wrapper puts pane 3 into roster_blocks right after the first jq call
# that reads roster_blocks (the stale-list choice).
mkdir "$tmp/race" "$tmp/racebin"
rc_kv="$tmp/race/kv.json"
cat >"$rc_kv" <<'EOF'
{ "roster_blocks": { "panes": [1] }, "store_v1:roster_v2:3": { "file": "store-roster_v2%3a3-A.json", "rev": 4 },
  "store_v1:roster_v2:4": { "file": "store-roster_v2%3a4-A.json", "rev": 2 }, "keep": 1 }
EOF
echo '{"pane":3}' >"$tmp/race/store-roster_v2%3a3-A.json"
echo '{"pane":4}' >"$tmp/race/store-roster_v2%3a4-A.json"
real_jq=$(command -v jq)
cat >"$tmp/racebin/jq" <<EOF
#!/bin/bash
"$real_jq" "\$@"
status=\$?
case "\$*" in
  *roster_blocks*)
    if [ ! -e "$tmp/race/once" ]; then
      : >"$tmp/race/once"
      "$real_jq" '.roster_blocks.panes += [3]' "$rc_kv" >"$tmp/race/new" && cat "$tmp/race/new" >"$rc_kv"
    fi ;;
esac
exit \$status
EOF
chmod +x "$tmp/racebin/jq"
PATH="$tmp/racebin:$PATH" bash tools/kv-sweep.sh --file "$rc_kv" --stale-lists --apply >"$tmp/outrace" 2>&1
check "a roster that registered during the sweep keeps its pointer and slot file" 'jq -e "has(\"store_v1:roster_v2:3\")" "$rc_kv" >/dev/null && [ -f "$tmp/race/store-roster_v2%3a3-A.json" ]'
check "the sweep chose again and still removed the roster that stayed closed" '! jq -e "has(\"store_v1:roster_v2:4\")" "$rc_kv" >/dev/null && [ ! -e "$tmp/race/store-roster_v2%3a4-A.json" ] && grep -q "changed while the new one was built; try 1 of 5" "$tmp/outrace"'
check "the registered roster stays open in the file" 'jq -e ".roster_blocks.panes == [1, 3]" "$rc_kv" >/dev/null'
check "the second backup holds only the slot of the roster that went" 'b=$(sed -n "s/^kv-sweep: backup of 1 slot files //p" "$tmp/outrace"); [ -n "$b" ] && [ "$(ls "$b")" = "store-roster_v2%3a4-A.json" ]'

# The file's mode survives a backup and an undo: a 0640 kv.json is backed up as
# 0640 and comes back as 0640 (the temporary snapshot is private).
mode_of() { if [ "$(uname)" = Darwin ]; then stat -f %Lp "$1"; else stat -c %a "$1"; fi; }
mkdir "$tmp/modes"
printf '{ "roster_v2:30": { "agents": [] }, "keep": 1 }\n' >"$tmp/modes/kv.json"
chmod 640 "$tmp/modes/kv.json"
bash tools/kv-sweep.sh --file "$tmp/modes/kv.json" --apply roster_v2:30 >"$tmp/outmode" 2>&1
mbak=$(sed -n 's/^kv-sweep: backup \(\/.*\)$/\1/p' "$tmp/outmode")
check "the backup keeps the file's mode" '[ -n "$mbak" ] && [ "$(mode_of "$mbak")" = 640 ]'
check "the swept file keeps its mode" '[ "$(mode_of "$tmp/modes/kv.json")" = 640 ]'
(cd / && eval "$(sed -n 's/^kv-sweep: to undo: //p' "$tmp/outmode")")
check "the undo brings back the file with its mode" 'jq -e "has(\"roster_v2:30\")" "$tmp/modes/kv.json" >/dev/null && [ "$(mode_of "$tmp/modes/kv.json")" = 640 ]'

# --apply is refused while Tern runs on the file: the daemon of an instance has
# its socket under the folder that holds plugin-data/. A stub ps lists it.
tr_root="$tmp/Tern (live)"
mkdir -p "$tr_root/plugin-data/simul" "$tmp/psbin"
tr_root=$(cd "$tr_root" && pwd -P)
ln -s "$tr_root" "$tmp/tern-link"
repo=$PWD
printf '{ "roster_v2:31": { "agents": [] }, "keep": 1 }\n' >"$tr_root/plugin-data/simul/kv.json"
cat >"$tmp/psbin/ps" <<EOF
#!/bin/sh
echo "\$*" >>"$tmp/ps.log"
echo "/Applications/Tern.app/Contents/MacOS/tern tray"
echo "/Applications/Tern.app/Contents/MacOS/tern --control /tmp/tern-sandbox/simul/x/control.sock"
if [ -e "$tmp/tern-runs" ]; then
  echo "/Applications/Tern.app/Contents/MacOS/tern daemon --socket $tr_root/daemon.sock"
fi
EOF
chmod +x "$tmp/psbin/ps"
: >"$tmp/tern-runs"
PATH="$tmp/psbin:$PATH" bash tools/kv-sweep.sh --file "$tr_root/plugin-data/simul/kv.json" --apply roster_v2:31 >"$tmp/outtern" 2>&1
rc=$?
check "apply is refused while Tern runs on the file, and says to quit it" '[ "$rc" -ne 0 ] && grep -q "quit Tern first" "$tmp/outtern"'
# A relative path, run from the folder that holds plugin-data/, and a path
# through a symlink name the same file: both are refused.
(cd "$tr_root" && PATH="$tmp/psbin:$PATH" bash "$repo/tools/kv-sweep.sh" --file plugin-data/simul/kv.json --apply roster_v2:31) >"$tmp/outrel" 2>&1
rc=$?
check "a relative --file is refused while Tern runs, and nothing is removed" '[ "$rc" -ne 0 ] && grep -q "quit Tern first" "$tmp/outrel" && jq -e "has(\"roster_v2:31\")" "$tr_root/plugin-data/simul/kv.json" >/dev/null'
(cd "$tr_root/plugin-data/simul" && PATH="$tmp/psbin:$PATH" bash "$repo/tools/kv-sweep.sh" --file kv.json --apply roster_v2:31) >"$tmp/outrel" 2>&1
rc=$?
check "a bare file name from its own folder is refused too" '[ "$rc" -ne 0 ] && grep -q "quit Tern first" "$tmp/outrel" && jq -e "has(\"roster_v2:31\")" "$tr_root/plugin-data/simul/kv.json" >/dev/null'
PATH="$tmp/psbin:$PATH" bash tools/kv-sweep.sh --file "$tmp/tern-link/plugin-data/simul/kv.json" --apply roster_v2:31 >"$tmp/outrel" 2>&1
rc=$?
check "a path through a symlink is refused too" '[ "$rc" -ne 0 ] && grep -q "quit Tern first" "$tmp/outrel" && jq -e "has(\"roster_v2:31\")" "$tr_root/plugin-data/simul/kv.json" >/dev/null'
check "the refusal changes nothing and makes no backup" 'jq -e "has(\"roster_v2:31\")" "$tr_root/plugin-data/simul/kv.json" >/dev/null && [ "$(ls "$tr_root/plugin-data/simul" | wc -l | tr -d " ")" -eq 1 ]'
check "the sweep asks ps for the running processes" '[ -s "$tmp/ps.log" ]'
PATH="$tmp/psbin:$PATH" bash tools/kv-sweep.sh --file "$tr_root/plugin-data/simul/kv.json" roster_v2:31 >"$tmp/outtern" 2>&1
check "a dry run is not refused while Tern runs" 'grep -q "^roster_v2:31	" "$tmp/outtern" && grep -q "dry run" "$tmp/outtern"'
mkdir "$tmp/nops"
printf '#!/bin/sh\necho "ps: Operation not permitted" >&2\nexit 126\n' >"$tmp/nops/ps"
chmod +x "$tmp/nops/ps"
PATH="$tmp/nops:$PATH" bash tools/kv-sweep.sh --file "$tr_root/plugin-data/simul/kv.json" --apply roster_v2:31 >"$tmp/outnops" 2>&1
rc=$?
check "apply changes nothing when the processes cannot be listed" '[ "$rc" -ne 0 ] && grep -q "cannot list processes" "$tmp/outnops" && jq -e "has(\"roster_v2:31\")" "$tr_root/plugin-data/simul/kv.json" >/dev/null'
rm -f "$tmp/tern-runs"
PATH="$tmp/psbin:$PATH" bash tools/kv-sweep.sh --file "$tr_root/plugin-data/simul/kv.json" --apply roster_v2:31 >"$tmp/outtern" 2>&1
check "apply goes ahead once Tern is quit" '! jq -e "has(\"roster_v2:31\")" "$tr_root/plugin-data/simul/kv.json" >/dev/null'

[ "$failures" -eq 0 ]
