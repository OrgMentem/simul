#!/bin/sh
# The shell and Bun writer use the same directory lock implementation.
# Usage: spheres-write.sh REG LOCK TMP present|absent [RESOLVER [FROM TO]] (stdin: prior text)
#        spheres-write.sh --folders|--markers (stdin: NUL-separated paths)
# Exit: 0 complete; 3 held (stdout: the holder's pid of REG.lock, else what to show); 4 changed; 1 error (stdout: cause).
PATH=/usr/bin:/bin
tmp= prior= work= held= lock=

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

# Use a stable entry only for the configured policy that enrolled it.
policy_file() {
	config=${XDG_CONFIG_HOME:-"$HOME/.config"}
	kit_state=${XDG_STATE_HOME:-"$HOME/.local/state"}/simul/kit-journal
	selected=$1
	[ -f "$kit_state/.policy-origin" ] || return 0
	selected=$(perl -MJSON::PP -e '
		sub normal {
			my ($p) = @_;
			my @parts;
			for (split m{/+}, $p) {
				next if $_ eq "" || $_ eq ".";
				if ($_ eq ".." && @parts && $parts[-1] ne "..") { pop @parts; }
				elsif ($_ ne ".." || $p !~ m{^/}) { push @parts, $_; }
			}
			return ($p =~ m{^/} ? "/" : "") . join("/", @parts);
		}
		my ($file, $configured, $state) = @ARGV;
		$configured = normal($configured);
		if (normal($file) eq $configured) {
			open my $origin, "<", "$state/.policy-origin" or die $!;
			local $/;
			my $enrolled = decode_json(<$origin>);
			$file = "$state/.policy-file" if defined($enrolled) && !ref($enrolled) && $enrolled eq $configured;
		}
		print "$file\n";
	' -- "$1" "$config/simul/spheres.json" "$kit_state")
}

fail() {
	[ -z "$2" ] || printf '%s\n' "$2"
	exit "$1"
}

release() {
	if [ -n "$held" ] && IFS= read -r lock_owner 2>/dev/null <"$lock/pid" && [ "$lock_owner" = "$$" ]; then
		rm -rf "$lock"
	fi
	if [ -n "$queue_held" ] && IFS= read -r lock_owner 2>/dev/null <"$queue/pid" && [ "$lock_owner" = "$$" ]; then
		rm -rf "$queue"
	fi
	[ -z "$tmp" ] || rm -f "$tmp"
	[ -z "$prior" ] || rm -f "$prior"
	[ -z "$work" ] || rm -rf "$work"
}

# The populated directory appears in one exclusive rename. A kernel guard on the parent
# serializes reapers without leaving a file that can itself become an abandoned lock.
spheres_lock() {
	perl -MErrno=EEXIST,ENOTEMPTY,ESRCH -MFcntl=:flock -MFile::Basename=dirname -MFile::Path=remove_tree -MFile::Temp=tempdir -MPOSIX=uname -MTime::HiRes=time,sleep -e '
		use strict;
		use warnings;
		my ($lock, $owner, $timeout, $expected) = @ARGV;
		my $wait_for_progress = !defined($timeout) || $timeout eq "";
		$timeout = 2000 if $wait_for_progress;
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
		my $limit = $until + 6;
		my ($holder, $last_holder);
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
				if ($wait_for_progress && defined($holder)) {
					# A handoff proves that writers are making progress. Do not wait
					# longer for the same owner, or beyond eight seconds overall.
					if (defined($last_holder) && $holder ne $last_holder) {
						my $next = time() + $timeout / 1000;
						$until = $next < $limit ? $next : $limit;
					}
					$last_holder = $holder;
				}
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
	result=$(spheres_lock "$lock" "$$")
	status=$?
	case $status in
		0) held=1 ;;
		3) fail 3 "$result" ;;
		*) fail 1 "could not lock $lock" ;;
	esac
}

if [ "$1" = --lock ]; then
	shift
	spheres_lock "$@"
	exit $?
fi

if [ "$1" = --resolve ]; then
	policy_file "$2" || exit 1
	# The target, then whether the leaf is a link: a missing target of a link
	# is dangling, a missing plain path is only absent.
	resolve_path "$selected" || exit 1
	if [ -L "$selected" ]; then echo link; else echo file; fi
	exit 0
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
		# A macOS volume finds a name in any letter case, and abs_path keeps the
		# typed one; omp compares the names on disk. getattrlist(2) gives a
		# folder its path on disk (ATTR_CMN_FULLPATH) without opening it. A file
		# keeps its name: a hard link could answer with another one.
		sub disk_case {
			my ($path) = @_;
			return $path if $^O ne "darwin" || $path eq "/";
			if (-d $path) {
				my ($name, $want, $out) = ($path, pack("SSL5", 5, 0, 0x08000000, 0, 0, 0, 0), "\0" x 4096);
				if (syscall(220, $name, $want, $out, 4096, 0) == 0) {
					my ($at, $length) = unpack("x4lL", $out);
					return substr($out, 4 + $at, $length - 1);
				}
			}
			my ($parent, $leaf) = $path =~ m{^(.*)/([^/]+)$};
			return $path unless defined $leaf;
			$parent = disk_case($parent || "/");
			return ($parent eq "/" ? "" : $parent) . "/" . $leaf;
		}
		my $strict = shift @ARGV eq "--markers";
		$| = 1;
		local $/ = "\0";
		while (defined(my $path = <STDIN>)) {
			chomp $path;
			my $real = $strict ? (-e $path ? abs_path($path) : undef) : resolve_folder($path, 0);
			print(defined $real ? disk_case($real) : "", "\0");
		}
	' -- "$1"
fi

check_kit_policy() {
	bun=$(command -v bun) || bun=
	for candidate in "$HOME/.bun/bin/bun" "$HOME/.local/bin/bun" /opt/homebrew/bin/bun /usr/local/bin/bun; do
		[ -n "$bun" ] && break
		[ -x "$candidate" ] && bun=$candidate
	done
	[ -n "$bun" ] || fail 1 "Bun is required to check a linked spheres file"
	package=$(dirname "$0")/..
	check=$package/src/kit/owners/index.ts
	[ -f "$check" ] || check=$package/spheres/src/kit/owners/index.ts
	message=$("$bun" "$check" "$reg" "$reg" 2>&1) || fail 1 "$message"
}

# Whether the file still is what this change was computed from.
unchanged() {
	if [ "$mode" = absent ]; then [ ! -e "$reg" ]; else cmp -s "$prior" "$reg"; fi
}

trap release EXIT
trap 'exit 1' HUP INT TERM

tmp=$3
mode=$4
[ -f "$tmp" ] || fail 1 "no temp file $tmp"
policy_file "$1" || fail 1 "could not read the stable policy entry"
reg=$(resolve_path "$selected") || fail 1 "could not follow $selected"
fence=${XDG_STATE_HOME:-"$HOME/.local/state"}/simul/kit-journal/.folder-move
[ ! -e "$fence" ] || check_kit_policy
[ -d "${reg%/*}" ] || mkdir -p "${reg%/*}" || fail 1 "could not create ${reg%/*}"
# The prior text is compared more than once, so it stays in a private file, beside the policy like the other
# temp files of this write.
prior=$(mktemp "${reg%/*}/.spheres-prior.XXXXXXXX") && cat >"$prior" || fail 1 "could not keep the prior text"
lock=$reg.lock
acquire
policy_file "$1" || fail 4 ""
[ "$(resolve_path "$selected")" = "$reg" ] || fail 4 ""
unchanged || fail 4 ""
if [ -e "$fence" ] || { [ -f "$reg" ] && perl -MJSON::PP -e '
	local $/;
	my $raw = eval { decode_json(<>) };
	exit(!(ref($raw) eq "HASH" && ref($raw->{editors}) eq "HASH"
		&& ref($raw->{editors}{simul}) eq "HASH" && exists($raw->{editors}{simul}{kit_folder})));
' -- "$reg"; }; then
	# The resolved file names a Kit folder: a clone may need its own host grant,
	# through a linked leaf or a linked parent folder. Check under the write's lock.
	check_kit_policy
fi
# A link can put the target on another volume. Rename only in its folder.
if [ "${tmp%/*}" != "${reg%/*}" ]; then
	work=$(mktemp -d "${reg%/*}/.spheres-write.XXXXXXXX") || fail 1 "could not make a write folder"
	cp "$tmp" "$work/new" || fail 1 "could not copy $tmp"
	candidate=$work/new
else
	candidate=$tmp
fi
if [ -n "$5" ]; then
	PATH="$HOME/.bun/bin:$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:$PATH" \
		bun "$5" "$reg" "$candidate" "$mode" "${6-}" "${7-}" || {
			# The resolver reads the file again, so a save since the compare can be what stopped it.
			unchanged || fail 4 ""
			fail 1 "Could not resolve the sphere links"
		}
fi
# Check the final bytes after link resolution. Store.read_text cannot reopen a larger file.
[ "$(wc -c <"$candidate")" -le 1048576 ] || fail 1 "The spheres file would exceed the 1 MiB read limit"
# Spheres file history (slice 15): with the host flag on, record the after-image before the rename and mark it
# landed after it, both under the lock. A failed record stops the write; a lost mark only delays the commit.
# The image queue lock (policy-image.ts withQueue) is held from the record to the mark, whatever the link names.
image= history= queue= queue_held=
if [ -f "${XDG_STATE_HOME:-"$HOME/.local/state"}/simul/kit-journal/policy-images/enabled" ]; then
	queue=${XDG_STATE_HOME:-"$HOME/.local/state"}/simul/kit-journal/policy-images/queue.lock
	queue_result=$(spheres_lock "$queue" "$$")
	case $? in
		0) queue_held=1 ;;
		3)
			# Status 3 with digits alone means the lock of the spheres file: name this one.
			case $queue_result in
				'' | '?') fail 3 "The spheres file history queue lock $queue is busy" ;;
				*[!0-9]*) fail 3 "$queue_result" ;;
				*) fail 3 "The spheres file history queue is locked by process $queue_result ($queue)" ;;
			esac ;;
		*) fail 1 "could not lock $queue" ;;
	esac
	history=$(dirname "$0")/../src/kit/policy-image.ts
	[ -f "$history" ] || history=$(dirname "$0")/../spheres/src/kit/policy-image.ts
	if ! image=$(PATH="$HOME/.bun/bin:$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:$PATH" bun "$history" intent "$reg" "$candidate"); then
		# A record may exist already: remove it before the candidate goes (release).
		PATH="$HOME/.bun/bin:$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:$PATH" bun "$history" abort "$reg" "$candidate" >/dev/null 2>&1 || true
		fail 1 "${image:-could not record the spheres file history}"
	fi
fi
# The policy keeps its mode (0600 when new), and its data and the rename reach the disk. The steps above can take
# seconds, and an editor holds no lock: the last compare and the rename are one process, after the sync.
perl -MIO::Handle -MErrno=EEXIST -MPOSIX=uname -e '
	my ($candidate, $reg, $prior, $mode, $selected, $script, $configured) = @ARGV;
	$SIG{__DIE__} = sub { warn @_; exit 1 };
	sub bytes { open(my $f, "<:raw", $_[0]) or return undef; local $/; return scalar(<$f>) // ""; }
	my @s = stat $reg;
	chmod((@s ? $s[2] & 07777 : 0600), $candidate) or die "chmod: $!\n";
	open(my $f, "<", $candidate) or die "open: $!\n";
	$f->sync or die "fsync: $!\n";
	my $conflict = 0;
	if ($mode eq "absent") {
		# A dangling link has no inode to compare. Recheck the configured path, including the stable
		# policy entry, after the history queue and sync. Only the destination matters, not the link kind.
		open(my $check, "-|", "/bin/sh", $script, "--resolve", $configured) or die "resolve: $!\n";
		local $/;
		my $target = <$check>;
		exit 4 unless close($check) && ($target eq "$reg\nlink\n" || $target eq "$reg\nfile\n");
		# Neither an exclusive rename nor a link replaces a file that appeared. The rename comes first: a death
		# between a link and its unlink would leave a file with two names, which Kit refuses.
		my $arch = (uname())[4];
		my ($number, $cwd, $flag) = $^O eq "darwin" ? (488, -2, 4)
			: $^O eq "linux" && $arch eq "x86_64" ? (316, -100, 1)
			: $^O eq "linux" && $arch eq "aarch64" ? (276, -100, 1) : ();
		if (defined $number) {
			exit 0 if syscall($number, $cwd, $candidate, $cwd, $reg, $flag) == 0;
			exit 4 if $! == EEXIST;
		}
		if (link($candidate, $reg)) { unlink $candidate; exit 0; }
		$conflict = $! == EEXIST || -e $reg || -l $reg; # else a volume that has neither
	} else {
		# A link that now names another file, or one in place of the file, is a change too.
		my @named = stat $selected;
		my @now = lstat $reg;
		my $old = bytes($prior) // die "read $prior: $!\n";
		my $new = @now && -f _ ? bytes($reg) : undef;
		$conflict = !(defined($new) && $new eq $old && @named && $named[0] == $now[0] && $named[1] == $now[1]);
	}
	exit 4 if $conflict;
	rename($candidate, $reg) or die "rename: $!\n";
' -- "$candidate" "$reg" "$prior" "$mode" "$selected" "$0" "$1"
status=$?
if [ "$status" != 0 ]; then
	# A write that did not happen removes its own record before the candidate goes (release).
	[ -z "$image" ] || PATH="$HOME/.bun/bin:$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:$PATH" bun "$history" abort "$image" >/dev/null || true
	[ "$status" != 4 ] || fail 4 ""
	fail 1 "could not replace $reg with $candidate"
fi
perl -MIO::Handle -MPOSIX -e '
	my $fd = POSIX::open($ARGV[0], O_RDONLY) // die "open: $!\n";
	IO::Handle->new_from_fd($fd, "r")->sync or die "fsync: $!\n";
' -- "${reg%/*}" || fail 1 "could not sync ${reg%/*}"
[ -z "$image" ] || PATH="$HOME/.bun/bin:$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:$PATH" bun "$history" landed "$image" >/dev/null || true
exit 0
