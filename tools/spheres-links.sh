#!/bin/sh
# Move the Spheres links (the omp extension and the `simul` command) out of a
# tools/tern-release folder. A copy of another Mac's release folder carries
# links into it from spheres/install.sh, and no update moves that folder.
#
#   spheres-links.sh SIMUL_DIR
#
# SIMUL_DIR is the installed copy (`<tern plugin dir>/simul`), and the links
# go into it: every update writes it, and a failed one puts it back. Nothing
# moves if SIMUL_DIR is a release folder or a linked checkout: those links
# follow their own folder.
#
# A link moves only if it leads into the release folder. It is looked for in
# omp's agent folder, OMP_EXTENSIONS_DIR, every named profile and
# SIMUL_BIN_DIR. Safe to run again, and by two processes at once.
#
# Exit 0: nothing to do, or every link moved. Exit 1: a link could not move;
# stderr has one line for the user.
set -u
[ "$#" -eq 1 ] || { echo "usage: spheres-links.sh SIMUL_DIR" >&2; exit 2; }
here=$(CDPATH= cd -P "$(dirname "$0")" && pwd -P)
. "$here/omp-agent-dir.sh"

# Where the absolute PATH leads, as the system reads it: each link and `..` in
# turn, and what does not exist as written. A text prefix would take
# `<release folder>/../../checkout` for the release folder.
real_path() (
	rest=${1#/} dir= hops=0
	while [ -n "$rest" ]; do
		part=${rest%%/*}
		case $rest in */*) rest=${rest#*/} ;; *) rest= ;; esac
		case $part in
			''|.) ;;
			..) dir=${dir%/*} ;;
			*)
				if [ -L "$dir/$part" ]; then
					hops=$((hops + 1))
					[ "$hops" -le 40 ] || exit 1
					to=$(readlink "$dir/$part") || exit 1
					case $to in /*) dir= ;; esac
					rest=${to#/}${rest:+/$rest}
				else
					dir=$dir/$part
				fi ;;
		esac
	done
	printf '%s\n' "${dir:-/}"
)

store=$(real_path "$HOME/.local/share/tern-plugins/simul") || exit 0
real=$(CDPATH= cd -P "$1" 2>/dev/null && pwd -P) || exit 0
case $real/ in "$store"/*) exit 0 ;; esac
[ ! -e "$(dirname "$1")/simul.path" ] && [ ! -e "$real/.git" ] || exit 0
# The links name SIMUL_DIR as given, not where it leads today: that path is the
# one updates keep.
case $1 in /*) dir=$1 ;; *) dir=$PWD/$1 ;; esac

# Point LINK at SIMUL_DIR's FILE, if it now leads to FILE inside the release
# folder. A regular file is no link and stays.
follow() { # LINK FILE
	old=$(readlink "$1" 2>/dev/null) || return 0
	case $old in /*) at=$old ;; *) at=$(CDPATH= cd -P "$(dirname "$1")" && pwd -P)/$old ;; esac
	at=$(real_path "$at") || return 0
	case $at in "$store"/*) ;; *) return 0 ;; esac
	case $at in */"$2") ;; *) return 0 ;; esac
	[ -f "$dir/$2" ] || return 0
	# One rename, so the link is never missing. The Spheres installer or a
	# second run can change it meanwhile: move only the value read above.
	perl -e '
		my ($link, $old, $new) = @ARGV;
		my $tmp = "$link.new.$$";
		$SIG{$_} = sub { unlink $tmp; exit 1 } for qw(HUP INT TERM);
		symlink($new, $tmp) or exit 1;
		my $now = readlink($link);
		if (!defined $now || $now ne $old) { unlink $tmp; exit 0 }
		rename($tmp, $link) or do { unlink $tmp; exit 1 };
	' "$1" "$old" "$dir/$2"
}

failed=
move() { follow "$1" "$2" || failed=${failed:-$1}; }
extension() { move "$1/simul-spheres.ts" spheres/extension/simul-spheres.ts; }

root=$HOME/${PI_CONFIG_DIR:-.omp}
# The folder spheres/install.sh picks here, and the one it picks in a shell
# without this environment.
if agent=$(omp_agent_dir 2>/dev/null); then extension "$agent/extensions"; fi
extension "$root/agent/extensions"
[ -z "${OMP_EXTENSIONS_DIR:-}" ] || extension "$OMP_EXTENSIONS_DIR"
for agent in "$root"/profiles/*/agent; do
	extension "$agent/extensions"
done
move "${SIMUL_BIN_DIR:-$HOME/.local/bin}/simul" bin/simul

[ -z "$failed" ] && exit 0
case $failed in "$HOME"/*) failed="~${failed#"$HOME"}" ;; esac
echo "Simul cannot move the link $failed to its installed copy" >&2
exit 1
