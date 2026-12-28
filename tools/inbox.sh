#!/bin/bash
# Simul's inbox folder (lib/inbox.luau): the image files another tool puts
# there, which Simul offers in the field being typed.
#
#   inbox.sh scan INBOX MAX_AGE TRASH
#   inbox.sh take INBOX NAME...
#   inbox.sh return INBOX PATH NAME [PATH NAME]...
#   inbox.sh copy INBOX PATH NAME [PATH NAME]...
#
# All work only on an INBOX that is a real folder (not a link) of this user,
# and only on its direct entries that are regular files (not links), whose
# names do not start with a dot and end in .png, .jpg, .jpeg, .gif or .webp.
#
# scan: moves each such file whose modification time is more than MAX_AGE
# seconds old to the Trash, reading the time again just before the move, and
# prints `MTIME<TAB>NAME` for each one left, one line each (an expired file
# that could not move is not listed). TRASH is
# `trash` (/usr/bin/trash), `keep` (move nothing) or a folder path (the tests'
# and the sandbox's fixture trash). Without /usr/bin/trash nothing moves and
# the script says so on stderr; it still prints the list and exits 0.
#
# take: moves each NAME into this user's private folder (tools/private-dir.sh
# simul, where pasted images go) under a new name made like a paste's
# (MMDD-HHMMSS-XXXXXX.EXT) and prints `NEW_PATH<TAB>NAME` for each, one line
# each, in the order given. A name that is gone, or that another roster took
# first, is skipped.
#
# return: puts taken files back (the field they were for closed first): each
# PATH, a regular file directly in the private folder, goes back to
# INBOX/NAME, never over a file that is there. Exits 1 when the inbox or the private folder is refused.
#
# copy: as return, but copies each PATH (its modification time too) and
# leaves it in the private folder: an image removed from a field can still be
# named by a send on its way.
set -u
umask 077

mode=${1:-}
inbox=${2:-}
	[ -n "$inbox" ] || { echo "usage: inbox.sh scan INBOX MAX_AGE TRASH | take INBOX NAME... | return|copy INBOX PATH NAME..." >&2; exit 2; }
shift 2
uid=$(id -u) || exit 1
if [ -L "$inbox" ] || [ -z "$(find "$inbox" -prune -type d -user "$uid" 2>/dev/null)" ]; then
	echo "$inbox is not a folder of this user (or is a link)" >&2
	exit 1
fi

# NAME is an image file Simul may offer or take.
offered() {
	case $1 in '' | .* | */* | *$'\n'*) return 1 ;; esac
	# No process here: a scan asks for each file in the folder.
	case $1 in
		*.[pP][nN][gG] | *.[jJ][pP][gG] | *.[jJ][pP][eE][gG] | *.[gG][iI][fF] | *.[wW][eE][bB][pP]) ;;
		*) return 1 ;;
	esac
	[ -f "$inbox/$1" ] && [ ! -L "$inbox/$1" ]
}

# GNU first: GNU stat -f is filesystem status and prints to stdout before it
# fails, while BSD stat -c fails with nothing on stdout.
mtime_of() { stat -c %Y "$1" 2>/dev/null || stat -f %m "$1" 2>/dev/null; }

case $mode in
scan)
	max=${1:-1800}
	trash=${2:-keep}
	if [ "$trash" = trash ] && [ ! -x /usr/bin/trash ]; then
		echo "no /usr/bin/trash: inbox files stay" >&2
		trash=keep
	fi
	now=$(date +%s)
	for path in "$inbox"/*; do
		name=${path##*/}
		offered "$name" || continue
		mtime=$(mtime_of "$path") || continue
		if [ $((now - mtime)) -gt "$max" ]; then
			# Read again at the move: a file replaced since is judged anew.
			if offered "$name" && mtime=$(mtime_of "$path") && [ $(($(date +%s) - mtime)) -gt "$max" ]; then
				if [ "$trash" = trash ]; then
					/usr/bin/trash "$path" >/dev/null 2>&1 || echo "could not move $name to the Trash" >&2
				elif [ "$trash" != keep ]; then
					mkdir -p "$trash" && mv -n "$path" "$trash/" 2>/dev/null
				fi
				# Expired: never listed, moved or not.
				continue
			fi
		fi
		printf '%s\t%s\n' "$mtime" "$name"
	done
	;;
take)
	dir=$(/bin/sh "$(dirname "$0")/private-dir.sh" simul) || exit 1
	for name in "$@"; do
		offered "$name" || continue
		ext=$(printf '%s' "${name##*.}" | tr '[:upper:]' '[:lower:]')
		base=$(mktemp "$dir/$(date +%m%d-%H%M%S)-XXXXXX") || exit 1
		if mv -n "$inbox/$name" "$base.$ext" 2>/dev/null && [ -f "$base.$ext" ]; then
			printf '%s\t%s\n' "$base.$ext" "$name"
		fi
		rm -f "$base"
	done
	;;
return | copy)
	dir=$(/bin/sh "$(dirname "$0")/private-dir.sh" simul) || exit 1
	while [ $# -ge 2 ]; do
		path=$1 name=$2
		shift 2
		case $name in '' | .* | */* | *$'\n'*) continue ;; esac
		[ "${path%/*}" = "$dir" ] && [ -f "$path" ] && [ ! -L "$path" ] || continue
		# mv -n treats an existing directory as a container, not a collision.
		[ -e "$inbox/$name" ] && continue
		if [ "$mode" = return ]; then
			mv -n "$path" "$inbox/$name" 2>/dev/null
		else
			# Under a new dot name first: a scan never offers a half-copied
			# file, and another tool's dot file stays its own.
			tmp=$(mktemp "$inbox/.simul-copy.XXXXXX") || continue
			cp -p "$path" "$tmp" 2>/dev/null && mv -n "$tmp" "$inbox/$name" 2>/dev/null
			rm -f "$tmp"
		fi
	done
	;;
*)
	echo "usage: inbox.sh scan INBOX MAX_AGE TRASH | take INBOX NAME... | return|copy INBOX PATH NAME..." >&2
	exit 2
	;;
esac
exit 0
