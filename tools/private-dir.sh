#!/bin/sh
# This user's own folder NAME for Simul's passing files (pasted images,
# the classifier's skip marker, temp agents' folders):
#
#   private-dir.sh NAME
#
# prints the folder's full physical path (links in $TMPDIR resolved, and the
# folder checked at that path) and exits 0, or says why on stderr and exits 1.
# The folder sits in the user's own temporary folder: $TMPDIR, else macOS's
# `getconf DARWIN_USER_TEMP_DIR`, else /tmp. In a temporary folder that is not
# this user's alone (a folder of this user, mode 700) the name ends in -<uid>.
# The temporary folder itself must be one only this user can write, or a
# root folder with the sticky bit (like /tmp); any other is refused, because
# someone else could swap the folder after it was checked. A missing folder is
# made mode 700; an existing one is used only when it is a folder (not a link)
# of this user with mode 700, so no other user can have made it, or put or
# swap a file in it.
set -u
umask 077

name=${1:-}
case $name in '' | */* | .*)
	echo "usage: private-dir.sh NAME (a plain name)" >&2
	exit 2
	;;
esac
uid=$(id -u) || exit 1

# A folder, not a link, of this user, with mode 700 exactly.
mine() { [ -n "$(find "$1" -prune -type d -user "$uid" -perm 700 2>/dev/null)" ]; }

# A parent this user may rely on: a folder, not a link, that only this user
# can write (theirs, and not group- or other-writable), or one of root's that
# others may write only with the sticky bit, as /tmp is (there nobody can
# rename or remove a folder another user made). In any other parent, someone
# else could swap the folder after it was checked.
safe_parent() {
	[ -n "$(find "$1" -prune -type d -user "$uid" ! -perm -020 ! -perm -002 2>/dev/null)" ] ||
		[ -n "$(find "$1" -prune -type d -user 0 -perm -1000 2>/dev/null)" ]
}

t=${TMPDIR:-}
[ -n "$t" ] || t=$(getconf DARWIN_USER_TEMP_DIR 2>/dev/null) || t=
[ -n "$t" ] || t=/tmp
while [ "$t" != / ] && [ "${t%/}" != "$t" ]; do t=${t%/}; done
# The parent is judged where it really is (/tmp is a link on macOS).
real=$(cd "$t" 2>/dev/null && pwd -P)
if [ -z "$real" ] || ! safe_parent "$real"; then
	echo "$t is not a safe place for a private folder (it must be a folder of uid $uid that no one else can write, or a root folder with the sticky bit, as /tmp is)" >&2
	exit 1
fi
mine "$real" || name="$name-$uid"
# The folder is made, checked and named by its physical path, so what a caller
# gets is the folder that was checked, whatever happens to a link in TMPDIR.
dir="$real/$name"
mkdir -m 700 "$dir" 2>/dev/null
if ! mine "$dir"; then
	echo "$dir is not this user's own folder (a folder of uid $uid, mode 700)" >&2
	exit 1
fi
printf '%s\n' "$dir"
