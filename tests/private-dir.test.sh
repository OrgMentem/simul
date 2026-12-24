#!/bin/bash
# tools/private-dir.sh: this user's own folder for Simul's passing files
# (pasted images, the classifier's marker, temp agents' folders). A new folder
# is made mode 700 in the user's own temporary folder; an existing one is used
# only when it is a folder of this user (not a link) with mode 700. Another
# user's folder is shown with a stub `id` that names another uid. Then a temp
# agent's folder (lib/new_folder.luau `temp_argv`): a new one for each start,
# in that own folder, never one that was there. Exits non-zero when a check
# fails.
set -u
cd "$(dirname "$0")/.." || exit 1
T=$(mktemp -d "${TMPDIR:-/tmp}/private-dir-test.XXXXXX") || exit 1
trap 'rm -rf "$T"' EXIT
# The script prints physical paths (links resolved), so the test's folders are named that way.
T=$(cd "$T" && pwd -P) || exit 1
SCRIPT="$PWD/tools/private-dir.sh"
uid=$(id -u)

failures=0
check() {
	if [ "$2" = ok ]; then
		echo "ok   $1"
	else
		echo "FAIL $1${3:+: $3}"
		failures=$((failures + 1))
	fi
}
mode() { stat -c %a "$1" 2>/dev/null || stat -f %Lp "$1"; }
owner() { stat -c %u "$1" 2>/dev/null || stat -f %u "$1"; }
pd() { TMPDIR=$1 /bin/sh "$SCRIPT" "$2" 2>"$T/err"; }

mkdir -m 700 "$T/own"
out=$(pd "$T/own" simul)
check "a new folder in the user's own temporary folder" "$([ "$out" = "$T/own/simul" ] && echo ok || echo bad)" "$out"
check "made mode 700, of this user" "$([ "$(mode "$T/own/simul")" = 700 ] && [ "$(owner "$T/own/simul")" = "$uid" ] && echo ok || echo bad)"
out=$(pd "$T/own/" simul)
check "the same folder again, a trailing slash or not" "$([ "$out" = "$T/own/simul" ] && echo ok || echo bad)" "$out"

chmod 755 "$T/own/simul"
out=$(pd "$T/own" simul); rc=$?
check "an existing folder others may read is refused" "$([ $rc -eq 1 ] && [ -z "$out" ] && grep -q 'not this user' "$T/err" && echo ok || echo bad)" "$rc $out"

mkdir -m 700 "$T/elsewhere"
ln -s "$T/elsewhere" "$T/own/linked"
out=$(pd "$T/own" linked); rc=$?
check "a link to a folder of this user is refused" "$([ $rc -eq 1 ] && [ -z "$out" ] && echo ok || echo bad)" "$rc $out"

printf 'x' >"$T/own/afile"
out=$(pd "$T/own" afile); rc=$?
check "a file is refused" "$([ $rc -eq 1 ] && [ -z "$out" ] && echo ok || echo bad)" "$rc $out"

# Another user's folder: the stub `id` names uid 4242, so this user's folders
# are someone else's to the script.
mkdir -p "$T/bin"
printf '#!/bin/sh\necho 4242\n' >"$T/bin/id"
chmod +x "$T/bin/id"
mkdir -m 700 "$T/own/theirs-4242"
out=$(PATH="$T/bin:$PATH" TMPDIR="$T/own" /bin/sh "$SCRIPT" theirs 2>/dev/null); rc=$?
check "another user's folder (owner and mode checked) is refused" "$([ $rc -eq 1 ] && [ -z "$out" ] && echo ok || echo bad)" "$rc $out"

mkdir -m 755 "$T/shared"
out=$(pd "$T/shared" simul)
check "in a temporary folder others may read, the name ends in -<uid>" "$([ "$out" = "$T/shared/simul-$uid" ] && [ "$(mode "$out")" = 700 ] && echo ok || echo bad)" "$out"

# The temporary folder itself must be safe: this user's alone, or a root folder
# with the sticky bit. Anything someone else can write could swap the folder
# after the check.
mkdir -m 775 "$T/groupw"
out=$(pd "$T/groupw" simul); rc=$?
check "a group-writable parent without the sticky bit is refused" "$([ $rc -eq 1 ] && [ -z "$out" ] && grep -q 'not a safe place' "$T/err" && [ ! -e "$T/groupw/simul" ] && [ ! -e "$T/groupw/simul-$uid" ] && echo ok || echo bad)" "$rc $out $(cat "$T/err")"
mkdir -m 757 "$T/otherw"
out=$(pd "$T/otherw" simul); rc=$?
check "an other-writable parent is refused" "$([ $rc -eq 1 ] && [ -z "$out" ] && echo ok || echo bad)" "$rc $out"
mkdir -m 1777 "$T/stickyown"
out=$(pd "$T/stickyown" simul); rc=$?
check "a sticky parent that is this user's own and others may write is refused" "$([ $rc -eq 1 ] && [ -z "$out" ] && echo ok || echo bad)" "$rc $out"
out=$(pd "$T/missing" simul); rc=$?
check "a parent that is not there is refused" "$([ $rc -eq 1 ] && [ -z "$out" ] && echo ok || echo bad)" "$rc $out"
# A root-owned sticky parent, as /tmp is, passes (needs the real one: no stub can make root own a folder).
root_tmp=
for c in /private/tmp /tmp; do
	[ -d "$c" ] && [ ! -L "$c" ] && [ "$(owner "$c")" = 0 ] && [ -n "$(find "$c" -prune -perm -1000)" ] && { root_tmp=$c; break; }
done
if [ -n "$root_tmp" ]; then
	nm="private-dir-test-$$"
	out=$(pd "$root_tmp" "$nm"); rc=$?
	check "a root-owned sticky parent (like /tmp) passes, the name ends in -<uid>" "$([ $rc -eq 0 ] && [ "$out" = "$root_tmp/$nm-$uid" ] && [ "$(mode "$out")" = 700 ] && echo ok || echo bad)" "$rc $out $(cat "$T/err")"
	rm -rf "$root_tmp/$nm-$uid"
	# Through a link, as macOS's /tmp is: the folder it leads to is judged.
	ln -s "$root_tmp" "$T/tmplink"
	out=$(pd "$T/tmplink" "$nm"); rc=$?
	check "a link to such a parent is judged by where it leads, and the folder is named by where it really is" "$([ $rc -eq 0 ] && [ "$out" = "$root_tmp/$nm-$uid" ] && [ "${out#"$T"/}" = "$out" ] && echo ok || echo bad)" "$rc $out $(cat "$T/err")"
	rm -rf "$root_tmp/$nm-$uid"
else
	echo "skip a root-owned sticky parent: no such /tmp here"
fi
# The path printed is the one that was checked, not a path through TMPDIR's link: a link
# to the user's own folder yields the physical path of that folder.
mkdir -m 700 "$T/real-own"
ln -s "$T/real-own" "$T/own-link"
out=$(pd "$T/own-link" simul); rc=$?
check "a link to the user's own folder prints the physical folder, not a path through the link" "$([ $rc -eq 0 ] && [ "$out" = "$T/real-own/simul" ] && [ -d "$out" ] && echo ok || echo bad)" "$rc $out"
# A link to a folder others can write is refused.
mkdir -m 777 "$T/wide"
ln -s "$T/wide" "$T/widelink"
out=$(pd "$T/widelink" simul); rc=$?
check "a link to a writable parent is refused" "$([ $rc -eq 1 ] && [ -z "$out" ] && echo ok || echo bad)" "$rc $out"

out=$(pd "$T/own" "a/b"); rc=$?
check "a name with a slash is refused" "$([ $rc -eq 2 ] && [ -z "$out" ] && echo ok || echo bad)" "$rc"

# The paste script passes the refusal on: its stderr names the folder and why
# (the roster shows that line, lib/images.luau `save_failure`).
chmod 755 "$T/shared/simul-$uid"
out=$(TMPDIR="$T/shared" /bin/bash tools/clip-image.sh 2>"$T/err"); rc=$?
check "clip-image.sh: a private folder that fails is named on stderr, exit 1" "$([ $rc -eq 1 ] && [ -z "$out" ] && grep -q "^$T/shared/simul-$uid is not this user's own folder" "$T/err" && echo ok || echo bad)" "$rc $(cat "$T/err")"
chmod 700 "$T/shared/simul-$uid"

# A save that fails, or a clipboard that cannot be read, is no "no image". A
# copy of the script asks a stub in place of osascript.
mkdir "$T/clip"
mkdir -m 700 "$T/clip-tmp"
cp tools/private-dir.sh "$T/clip/"
sed "s#/usr/bin/osascript#$T/clip/osascript#g" tools/clip-image.sh >"$T/clip/clip-image.sh"
cat >"$T/clip/osascript" <<'EOF'
#!/bin/sh
if [ "$1" = -e ]; then
	[ "$CLIP" != unreadable ] || exit 1
	echo "$CLIP"
	exit 0
fi
echo "disk full" >&2
exit 1
EOF
chmod +x "$T/clip/osascript"
for clip in '«class PNGf», 10' 'JPEG picture, 10' 'TIFF picture, 10' unreadable; do
	out=$(CLIP=$clip TMPDIR="$T/clip-tmp" /bin/bash "$T/clip/clip-image.sh" 2>"$T/err"); rc=$?
	check "clip-image.sh: exit 1, not 'no image', for $clip that cannot be saved or read" "$([ $rc -eq 1 ] && [ -z "$out" ] && grep -q '^clip-image: cannot' "$T/err" && echo ok || echo bad)" "$rc $(cat "$T/err")"
done
out=$(CLIP='Unicode text, 4' TMPDIR="$T/clip-tmp" /bin/bash "$T/clip/clip-image.sh" 2>"$T/err"); rc=$?
check "clip-image.sh: no image on the clipboard is exit 2" "$([ $rc -eq 2 ] && [ -z "$out" ] && echo ok || echo bad)" "$rc"

# A temp agent's folder, made by the window half's script.
temp_script=$(luau tests/helpers/temp_script.luau) || { echo "FAIL cannot print the temp script"; exit 1; }
mkdir -m 700 "$T/tmpdir"
stamp=1109-142507-p7-1
a=$(TMPDIR="$T/tmpdir" /bin/sh -c "$temp_script" sh "$SCRIPT" "$stamp" 2>/dev/null)
b=$(TMPDIR="$T/tmpdir" /bin/sh -c "$temp_script" sh "$SCRIPT" "$stamp" 2>/dev/null)
case $a in "$T/tmpdir/omp-scratch/$stamp."?*) under=ok ;; *) under=bad ;; esac
check "temp: a new folder for the stamp in the user's own omp-scratch" "$under" "$a"
check "temp: mode 700, of this user, omp-scratch too" "$([ -d "$a" ] && [ "$(mode "$a")" = 700 ] && [ "$(owner "$a")" = "$uid" ] && [ "$(mode "$T/tmpdir/omp-scratch")" = 700 ] && echo ok || echo bad)"
check "temp: the same stamp again is another new folder, never the first" "$([ -n "$b" ] && [ "$a" != "$b" ] && [ -d "$b" ] && echo ok || echo bad)" "$a $b"
chmod 755 "$T/tmpdir/omp-scratch"
c=$(TMPDIR="$T/tmpdir" /bin/sh -c "$temp_script" sh "$SCRIPT" "$stamp" 2>"$T/err"); rc=$?
check "temp: an omp-scratch others may read is refused, no folder made" "$([ $rc -ne 0 ] && [ -z "$c" ] && [ "$(ls "$T/tmpdir/omp-scratch" | wc -l | tr -d ' ')" = 2 ] && echo ok || echo bad)" "$rc $c"
chmod 700 "$T/tmpdir/omp-scratch"
c=$(PATH="$T/bin:$PATH" TMPDIR="$T/tmpdir" /bin/sh -c "$temp_script" sh "$SCRIPT" "$stamp" 2>/dev/null); rc=$?
check "temp: another user's omp-scratch is refused" "$([ $rc -ne 0 ] && [ -z "$c" ] && echo ok || echo bad)" "$rc $c"

if [ "$failures" -gt 0 ]; then
	echo "$failures failed"
	exit 1
fi
echo "all passed"
