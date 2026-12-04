#!/bin/sh
# The shell, Bun writer, and migration use the same directory lock implementation.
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

# The populated directory appears in one exclusive rename. A kernel guard on the parent
# serializes reapers without leaving a file that can itself become an abandoned lock.
spheres_lock() {
	perl -MErrno=EEXIST,ENOTEMPTY,ESRCH -MFcntl=:flock -MFile::Basename=dirname -MFile::Path=remove_tree -MFile::Temp=tempdir -MPOSIX=uname -MTime::HiRes=time,sleep -e '
		use strict;
		use warnings;
		my ($lock, $owner, $timeout, $expected) = @ARGV;
		my @staging;
		my $unowned;
		END { remove_tree($_) for @staging; }

		sub read_one {
			my ($file) = @_;
			open my $fh, "<", $file or return undef;
			my $v = <$fh>;
			return undef unless defined $v;
			$v =~ s/^\s+|\s+$//g;
			return length($v) ? $v : undef;
		}
		sub start_time {
			my ($pid) = @_;
			if ($^O eq "linux") {
				my $s = read_one("/proc/$pid/stat");
				my $boot = read_one("/proc/sys/kernel/random/boot_id");
				return undef unless defined($s) && defined($boot) && $s =~ /^\d+\s+\(.*\)\s+(.*)$/s;
				my @f = split / +/, $1;
				return defined($f[19]) ? "$boot:$f[19]" : undef;
			}
			local $ENV{LC_ALL} = "C";
			local $ENV{TZ} = "UTC0";
			open my $ps, "-|", "/bin/ps", "-p", $pid, "-o", "lstart=" or return undef;
			my $start = <$ps>;
			close $ps or return undef;
			return undef unless defined $start;
			$start =~ s/^\s+|\s+$//g;
			return length($start) ? $start : undef;
		}
		sub lock_state {
			my ($file) = @_;
			my @s = lstat $file;
			return (undef, 0) unless @s && -d _;
			my $pid = read_one("$file/pid");
			if (defined($pid) && $pid =~ /^[1-9]\d{0,9}$/ && $pid <= 2147483647) {
				return ($pid, 1) if !kill(0, $pid) && $! == ESRCH;
				my $saved = read_one("$file/start");
				my $start = defined($saved) ? start_time($pid) : undef;
				return ($pid, defined($start) && $start ne $saved);
			}
			# Age is not proof that a legacy writer stopped between mkdir and its pid write.
			return (undef, 0, $file);
		}
		sub stage {
			my ($file, $start) = @_;
			my $dir = tempdir(".spheres-lock.XXXXXXXX", DIR => dirname($file));
			push @staging, $dir;
			for my $entry (["pid", $owner], ["start", $start]) {
				open my $fh, ">", "$dir/$entry->[0]" or die "stage $file: $!";
				print {$fh} "$entry->[1]\n";
				close $fh or die "stage $file: $!";
			}
			return $dir;
		}
		sub publish {
			my ($stage, $file) = @_;
			# renameatx_np(RENAME_EXCL) and renameat2(RENAME_NOREPLACE) also protect a fresh legacy empty lock.
			my $arch = (uname())[4];
			my ($number, $cwd, $flag) = $^O eq "darwin" ? (488, -2, 4)
				: $^O eq "linux" && $arch eq "x86_64" ? (316, -100, 1)
				: $^O eq "linux" && $arch eq "aarch64" ? (276, -100, 1) : ();
			die "exclusive lock publication is not supported on $^O/$arch\n" unless defined $number;
			return 1 if syscall($number, $cwd, $stage, $cwd, $file, $flag) == 0;
			return 0 if $! == EEXIST || $! == ENOTEMPTY;
			die "could not publish $file: $!\n";
		}
		sub reap {
			my ($start, $expected) = @_;
			my $breaker = "$lock.break";
			if (-e $breaker || -l $breaker) {
				my (undef, $dead, $missing_owner) = lock_state($breaker);
				if (!$dead) { $unowned = $missing_owner; return 0; }
				remove_tree($breaker);
			}
			return 0 unless publish(stage($breaker, $start), $breaker);
			my ($pid, $dead) = lock_state($lock);
			# omp inherits this lease. An executor can die while its child still holds the lock.
			my $lease;
			my $leased = open($lease, "<", $lock) && flock($lease, LOCK_EX | LOCK_NB);
			my $removed = 0;
			if ($leased && $dead && (!defined($expected) || (defined($pid) && $pid eq $expected))) {
				remove_tree($lock);
				$removed = !-e $lock && !-l $lock;
			}
			remove_tree($breaker);
			return $removed;
		}

		my $start = start_time($owner);
		die "could not identify the lock owner\n" unless defined $start;
		my $stage = defined($expected) ? undef : stage($lock, $start);
		if (defined $stage && defined(my $gate = $ENV{SIMUL_SPHERES_LOCK_TEST_GATE})) {
			open my $ready, ">", "$gate/staged" or die $!;
			print {$ready} "$stage\n";
			close $ready;
			my $until = time() + 5;
			until (-e "$gate/publish") { die "lock test gate timed out\n" if time() >= $until; sleep 0.01; }
		}
		open my $guard, "<", dirname($lock) or die "lock directory: $!\n";
		my $until = time() + $timeout / 1000;
		my $holder;
		while (1) {
			if (flock($guard, LOCK_EX | LOCK_NB)) {
				if (defined $expected) {
					my ($pid, $dead) = lock_state($lock);
					exit($dead && defined($pid) && $pid eq $expected && reap($start, $expected) ? 0 : 3);
				}
				exit 0 if publish($stage, $lock);
				my $dead;
				($holder, $dead, $unowned) = lock_state($lock);
				exit 0 if $dead && reap($start, $holder) && publish($stage, $lock);
				flock($guard, LOCK_UN) or die "unlock directory: $!\n";
			}
			if (time() >= $until) {
				print(defined($unowned) ? "The lock $unowned has no recorded owner. Remove it only when no writer runs.\n" : ($holder // "?") . "\n");
				exit 3;
			}
			sleep 0.05;
		}
	' -- "$@"
}

acquire() {
	result=$(spheres_lock "$lock" "$$" 2000)
	status=$?
	case $status in
		0) held="$1 $held" ;;
		3) fail 3 "$result" ;;
		*) fail 1 "could not lock $lock" ;;
	esac
}

source_path() {
	if [ -e "$1" ] || [ -L "$1" ]; then
		target=$(resolve_path "$1") || fail 1 "could not follow $1"
		if [ -e "$target" ]; then printf '%s\n' "$target"; fi
	fi
}

if [ "$1" = --lock ]; then
	shift
	spheres_lock "$@"
	exit $?
fi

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
