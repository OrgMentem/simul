#!/bin/sh
# The spheres writer and migration share the v1 directory/pid/.break protocol.
# Usage: spheres-write.sh REG LOCK TMP present|absent (stdin: prior text)
#        spheres-write.sh --migrate REG LEGACY1 LEGACY2
#        spheres-write.sh --folders|--markers (stdin: NUL-separated paths)
# Exit: 0 complete; 3 held (stdout: pid); 4 changed; 5 no exclusive create;
#       1 error (stdout: cause).
PATH=/usr/bin:/bin
tmp= work= held= lock=

# Canonicalize the parent, then follow links at the leaf, including dangling
# ones. The last component may be a file that does not exist yet.
resolve_path() (
	p=$1 depth=${2:-0}
	[ "$depth" -lt 40 ] || exit 1
	case $p in
		/*) ;;
		*) p=$PWD/$p ;;
	esac
	parent=${p%/*}
	[ -n "$parent" ] || parent=/
	if [ -d "$parent" ]; then
		parent=$(cd -P -- "$parent" && pwd -P) || exit 1
	else
		parent=$(resolve_path "$parent" "$((depth + 1))") || exit 1
	fi
	p=${parent%/}/${p##*/}
	if [ -L "$p" ]; then
		next=$(readlink "$p") || exit 1
		case $next in /*) ;; *) next=${parent%/}/$next ;; esac
		resolve_path "$next" "$((depth + 1))"
	else
		printf '%s\n' "$p"
	fi
)

fail() {
	[ -z "$2" ] || printf '%s\n' "$2"
	exit "$1"
}

release() {
	for path in $held; do
		case $path in 2) drop=$lock ;; 1) drop=$legacy_lock ;; esac
		[ "$(pid_in "$drop")" != "$$" ] || rm -rf "$drop"
	done
	[ -z "$tmp" ] || rm -f "$tmp"
	[ -z "$work" ] || rm -rf "$work"
}

pid_in() {
	p=$(cat "$1/pid" 2>/dev/null)
	case $p in '' | *[!0-9]*) echo ;; *) echo "$p" ;; esac
}

alive() {
	kill -0 "$1" 2>/dev/null || ps -p "$1" >/dev/null 2>&1
}

# The Bun writer uses the same grace period. A fresh empty lock may still be acquiring a pid.
old_ownerless_lock() {
	[ -z "$(pid_in "$1")" ] &&
		perl -e 'my @s = lstat $ARGV[0]; exit(!(@s && -d _ && time() - $s[9] >= 30))' -- "$1"
}

reap_ownerless_lock() {
	old_ownerless_lock "$1" && rmdir "$1" 2>/dev/null
}

# Removes LOCK when it is still old and empty, or its pid is still the dead one read before ($1).
break_stale() {
	if ! mkdir "$lock.break" 2>/dev/null; then
		h=$(pid_in "$lock.break")
		[ -n "$h" ] && ! alive "$h" && rm -rf "$lock.break"
		[ -n "$h" ] || reap_ownerless_lock "$lock.break"
		return 1
	fi
	echo $$ >"$lock.break/pid"
	r=1
	if [ -z "$1" ]; then
		reap_ownerless_lock "$lock" && r=0
	elif [ "$(pid_in "$lock")" = "$1" ]; then
		rm -rf "$lock" && r=0
	fi
	rm -rf "$lock.break"
	return $r
}

acquire() {
	tries=0
	while ! mkdir "$lock" 2>/dev/null; do
		[ -d "${lock%/*}" ] || fail 1 "no folder ${lock%/*}"
		p=$(pid_in "$lock")
		if [ -n "$p" ]; then
			if ! alive "$p" && break_stale "$p"; then continue; fi
		elif old_ownerless_lock "$lock" && break_stale ""; then
			continue
		fi
		tries=$((tries + 1))
		[ "$tries" -ge 20 ] && fail 3 "${p:-?}"
		sleep 0.1
	done
	if ! echo $$ >"$lock/pid"; then
		rmdir "$lock"
		fail 1 "could not write $lock/pid"
	fi
	held="$1 $held"
}

source_path() {
	if [ -e "$1" ] || [ -L "$1" ]; then
		target=$(resolve_path "$1") || fail 1 "could not follow $1"
		if [ -e "$target" ]; then printf '%s\n' "$target"; fi
	fi
}

if [ "$1" = --resolve ]; then
	resolve_path "$2"
	exit $?
fi

if [ "$1" = --folders ] || [ "$1" = --markers ]; then
	# One process for all paths. Flush each result so a timeout keeps the prefix.
	exec perl -MCwd=abs_path,getcwd -e '
		sub resolve_folder {
			my ($path, $depth) = @_;
			return undef if $depth >= 40;
			if ($path !~ m{^/}) { $path = getcwd() . "/" . $path; }
			my $real = abs_path($path);
			return $real if defined $real && !-l $path;
			$path =~ s{/+$}{} unless $path eq "/";
			my ($parent, $leaf) = $path =~ m{^(.*)/([^/]*)$};
			return undef unless defined $parent;
			$parent = resolve_folder($parent || "/", $depth + 1);
			return undef unless defined $parent;
			$real = ($parent eq "/" ? "" : $parent) . "/" . $leaf;
			if (-l $real) {
				my $next = readlink($real);
				return undef unless defined $next;
				return resolve_folder($next =~ m{^/} ? $next : "$parent/$next", $depth + 1);
			}
			return $real;
		}
		my $strict = shift @ARGV eq "--markers";
		$| = 1;
		local $/ = "\0";
		while (defined(my $path = <STDIN>)) {
			chomp $path;
			my $real = $strict ? (-e $path ? abs_path($path) : undef) : resolve_folder($path, 0);
			print($real // "", "\0");
		}
	' -- "$1"
fi

trap release EXIT
trap 'exit 1' HUP INT TERM

if [ "$1" = --migrate ]; then
	reg=$(resolve_path "$2") || fail 1 "could not follow $2"
	if [ -e "$reg" ]; then
		printf 'existing %s\n' "$reg"
		exit 0
	fi
	first=$(source_path "$3") || fail 1 "$first"
	second=$(source_path "$4") || fail 1 "$second"
	[ -n "$first$second" ] || { echo none; exit 0; }
	legacy_lock=${first:-$second}.lock
	lock=$legacy_lock
	acquire 1
	mkdir -p "${reg%/*}" || fail 1 "could not create ${reg%/*}"
	lock=$reg.lock
	acquire 2
	[ "$(resolve_path "$2")" = "$reg" ] || fail 4 ""
	if [ -e "$reg" ]; then
		printf 'existing %s\n' "$reg"
		exit 0
	fi
	[ "$(source_path "$3")" = "$first" ] && [ "$(source_path "$4")" = "$second" ] || fail 4 ""
	work=$(mktemp -d "${reg%/*}/.spheres-migrate.XXXXXXXX") || fail 1 "could not make a migration folder"
	printf '%s' "$first" >"$work/first" && printf '%s' "$second" >"$work/second" || fail 1 "could not record the migration sources"
	# The host reads and converts while we hold both locks. EOF aborts.
	printf 'ready %s\n' "$work"
	IFS= read -r choice || fail 1 "the host stopped the migration"
	[ "$choice" != abort ] || exit 0
	[ "$choice" = commit ] && [ -f "$work/new" ] || fail 1 "no migrated text"
	[ "$(resolve_path "$2")" = "$reg" ] || fail 4 ""
	if ! link_error=$(LC_ALL=C link "$work/new" "$reg" 2>&1); then
		[ ! -e "$reg" ] && [ ! -L "$reg" ] || fail 4 ""
		case $link_error in
			*"Operation not supported"*|*"Not supported"*|*"Function not implemented"*)
				fail 5 "The volume does not support exclusive creation of the spheres file" ;;
			*) fail 1 "could not create $reg: $link_error" ;;
		esac
	fi
	exit 0
fi

tmp=$3
mode=$4
[ -f "$tmp" ] || fail 1 "no temp file $tmp"
reg=$(resolve_path "$1") || fail 1 "could not follow $1"
mkdir -p "${reg%/*}" || fail 1 "could not create ${reg%/*}"
lock=$reg.lock
acquire 2
[ "$(resolve_path "$1")" = "$reg" ] || fail 4 ""
if [ "$mode" = absent ]; then
	[ -e "$reg" ] && fail 4 ""
else
	cmp -s - "$reg" || fail 4 ""
fi
# A link can put the target on another volume. Rename only in its folder.
if [ "${tmp%/*}" != "${reg%/*}" ]; then
	work=$(mktemp -d "${reg%/*}/.spheres-write.XXXXXXXX") || fail 1 "could not make a write folder"
	cp "$tmp" "$work/new" || fail 1 "could not copy $tmp"
	candidate=$work/new
else
	candidate=$tmp
fi
mv -f "$candidate" "$reg" || fail 1 "could not rename $candidate over $reg"
exit 0
