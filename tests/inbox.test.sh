#!/bin/bash
# tools/inbox.sh: `take` moves only image files that are regular files
# directly in a real inbox folder into the private paste folder, under a new
# name, and skips a file that is gone; a linked inbox is refused; names with
# spaces, quotes and other scripts pass whole. `scan` moves files older than
# the limit to a fixture trash, judging the time at the move, and lists the
# rest newest-time first. Exits non-zero when a check fails.
set -u
cd "$(dirname "$0")/.." || exit 1
T=$(mktemp -d "${TMPDIR:-/tmp}/inbox-test.XXXXXX") || exit 1
trap 'rm -rf "$T"' EXIT
T=$(cd "$T" && pwd -P) || exit 1
SCRIPT="$PWD/tools/inbox.sh"

failures=0
check() {
	if [ "$2" = ok ]; then
		echo "ok   $1"
	else
		echo "FAIL $1${3:+: $3}"
		failures=$((failures + 1))
	fi
}
run() { TMPDIR="$T/tmp" /bin/bash "$SCRIPT" "$@" 2>"$T/err"; }

mkdir -m 700 "$T/tmp" "$T/in" "$T/in/sub" "$T/other"
odd=$'Shot "quoted" it\'s — 日本 1.PNG'
printf a > "$T/in/a.png"
printf b > "$T/in/$odd"
printf c > "$T/in/sub/c.png"
printf d > "$T/other/d.png"
ln -s "$T/other/d.png" "$T/in/link.png"
printf e > "$T/in/notes.txt"

# take
out=$(run take "$T/in" a.png "$odd" sub/c.png link.png notes.txt gone.png ../other/d.png)
rc=$?
n=$(printf '%s\n' "$out" | grep -c .)
check "take: exits 0" "$([ $rc -eq 0 ] && echo ok || echo bad)" "$rc $(cat "$T/err")"
check "take: two files taken, the rest skipped" "$([ "$n" = 2 ] && echo ok || echo bad)" "$out"
first=$(printf '%s\n' "$out" | sed -n 1p | cut -f1)
second=$(printf '%s\n' "$out" | sed -n 2p | cut -f1)
check "take: each line names the file it took" "$([ "$(printf '%s\n' "$out" | sed -n 2p | cut -f2-)" = "$odd" ] && echo ok || echo bad)" "$out"
check "take: into the private folder under a paste's name" "$(case $first in ("$T/tmp/simul/"[0-9][0-9][0-9][0-9]-[0-9][0-9][0-9][0-9][0-9][0-9]-??????.png) echo ok ;; (*) echo bad ;; esac)" "$first"
check "take: the files moved, with their bytes" "$([ "$(cat "$first")" = a ] && [ "$(cat "$second")" = b ] && [ ! -e "$T/in/a.png" ] && [ ! -e "$T/in/$odd" ] && echo ok || echo bad)"
check "take: the odd name's extension lower-cased" "$(case $second in (*.png) echo ok ;; (*) echo bad ;; esac)" "$second"
check "take: a subfolder's file, a link, a text file and an outside file stay" "$([ -e "$T/in/sub/c.png" ] && [ -L "$T/in/link.png" ] && [ -e "$T/other/d.png" ] && [ -e "$T/in/notes.txt" ] && echo ok || echo bad)"
check "take: no mktemp file is left" "$([ "$(ls "$T/tmp/simul" | grep -vc '\.png$')" = 0 ] && echo ok || echo bad)" "$(ls "$T/tmp/simul")"
out=$(run take "$T/in" a.png)
check "take: a file already gone is skipped" "$([ -z "$out" ] && echo ok || echo bad)" "$out"

mkdir -m 700 "$T/kinds"
for kind in jpg jpeg gif webp; do printf k > "$T/kinds/a.$kind"; done
out=$(run take "$T/kinds" a.jpg a.jpeg a.gif a.webp)
check "take: each image type" "$([ "$(printf '%s\n' "$out" | grep -c .)" = 4 ] && echo ok || echo bad)" "$out"

# return puts a taken file back under its name, never over a file there,
# and takes nothing from outside the private folder.
out=$(run return "$T/in" "$first" back.png "$T/other/d.png" d.png)
check "return: the file goes back under its name" "$([ "$(cat "$T/in/back.png")" = a ] && [ ! -e "$first" ] && echo ok || echo bad)"
check "return: a file outside the private folder stays" "$([ -e "$T/other/d.png" ] && [ ! -e "$T/in/d.png" ] && echo ok || echo bad)"
printf z > "$T/in/z.png"
out=$(run return "$T/in" "$second" z.png)
check "return: never over a file that is there" "$([ "$(cat "$T/in/z.png")" = z ] && [ -e "$second" ] && echo ok || echo bad)"
mkdir "$T/in/taken.png"
out=$(run return "$T/in" "$second" taken.png)
check "return: a folder with the same name leaves the taken file in place" "$([ -f "$second" ] && [ ! -e "$T/in/taken.png/${second##*/}" ] && echo ok || echo bad)"

# copy puts a copy back with the file's time and keeps the taken file, which
# a send may still name; never over a file that is there.
touch -t 202601020304.05 "$second"
printf staged > "$T/in/.copied.png"
out=$(run copy "$T/in" "$second" copied.png)
check "copy: a copy goes back and the taken file stays" "$([ -e "$second" ] && [ "$(cat "$T/in/copied.png")" = "$(cat "$second")" ] && [ "$(/usr/bin/stat -f %m "$T/in/copied.png")" = "$(/usr/bin/stat -f %m "$second")" ] && echo ok || echo bad)"
check "copy: another tool's dot file stays, and no copy is left" "$([ "$(cat "$T/in/.copied.png")" = staged ] && [ -z "$(ls -A "$T/in" | grep '^\.simul-copy')" ] && echo ok || echo bad)"
out=$(run copy "$T/in" "$second" z.png)
check "copy: never over a file that is there" "$([ "$(cat "$T/in/z.png")" = z ] && [ ! -e "$T/in/.z.png" ] && echo ok || echo bad)"

# A linked inbox is refused.
ln -s "$T/other" "$T/linked"
out=$(run take "$T/linked" d.png); rc=$?
check "take: a linked inbox is refused" "$([ $rc -eq 1 ] && [ -z "$out" ] && [ -e "$T/other/d.png" ] && echo ok || echo bad)" "$rc $out"
out=$(run scan "$T/linked" 1800 "$T/trash"); rc=$?
check "scan: a linked inbox is refused" "$([ $rc -eq 1 ] && [ -z "$out" ] && echo ok || echo bad)" "$rc $out"

# scan
mkdir -m 700 "$T/in2"
printf o > "$T/in2/old.png"; touch -t "$(date -v-31M +%Y%m%d%H%M.%S)" "$T/in2/old.png"
printf e > "$T/in2/edge.png"; touch -t "$(date -v-29M +%Y%m%d%H%M.%S)" "$T/in2/edge.png"
printf n > "$T/in2/new.png"
ln -s "$T/in2/old.png" "$T/in2/oldlink.png"
out=$(run scan "$T/in2" 1800 "$T/trash")
check "scan: the expired file goes to the fixture trash" "$([ -e "$T/trash/old.png" ] && [ ! -e "$T/in2/old.png" ] && echo ok || echo bad)"
check "scan: the others are listed, links left out" "$([ "$(printf '%s\n' "$out" | sort -rn | cut -f2 | tr '\n' ,)" = "new.png,edge.png," ] && echo ok || echo bad)" "$out"
printf o > "$T/in2/old.png"; touch -t "$(date -v-31M +%Y%m%d%H%M.%S)" "$T/in2/old.png"
out=$(run scan "$T/in2" 1800 keep)
check "scan: keep moves nothing and lists no expired file" "$([ -e "$T/in2/old.png" ] && ! printf '%s\n' "$out" | grep -q 'old.png' && echo ok || echo bad)" "$out"
touch "$T/in2/old.png"
out=$(run scan "$T/in2" 1800 "$T/trash2")
check "scan: a file whose time changed is judged by its new time" "$([ -e "$T/in2/old.png" ] && [ ! -e "$T/trash2/old.png" ] && echo ok || echo bad)"

# GNU stat: -c gives the time; -f is filesystem status, which prints and fails.
mkdir "$T/bin"
cat > "$T/bin/stat" <<'SH'
#!/bin/sh
if [ "$1" = -c ] && [ "$2" = %Y ]; then exec /usr/bin/stat -f %m "$3"; fi
echo "  File: \"$3\""
echo "stat: cannot read file system information for '$2'" >&2
exit 1
SH
chmod +x "$T/bin/stat"
printf o > "$T/in2/old.png"; touch -t "$(date -v-31M +%Y%m%d%H%M.%S)" "$T/in2/old.png"
# Both the stat on PATH and /usr/bin/stat are GNU's there.
sed "s|/usr/bin/stat|$T/bin/stat|g" "$SCRIPT" > "$T/inbox-gnu.sh"
out=$(PATH="$T/bin:$PATH" /bin/bash "$T/inbox-gnu.sh" scan "$T/in2" 1800 "$T/trash3" 2>"$T/err")
check "scan: GNU stat gives the times too" "$([ -e "$T/trash3/old.png" ] && [ "$(printf '%s\n' "$out" | cut -f2 | sort | tr '\n' ,)" = "edge.png,new.png," ] && echo ok || echo bad)" "$out"

[ $failures -eq 0 ] || exit 1
echo "all checks passed"
