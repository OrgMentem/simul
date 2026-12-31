#!/bin/sh
# Reads Git facts, forge facts, or a bounded pass of repository discovery.
# Writes nothing to repositories or a forge. Git never refreshes the index.
# The layer providers (docs/reference/layer-providers.md) add the rest.
#
#   layers.sh GIT FORGE [FORGE_DIR...] < git-folders
#   layers.sh repos SESSIONS < discovery-request
#   layers.sh have
#
# GIT and FORGE are 1 or 0. Git reads one folder per line on stdin.
# Discovery takes a window, explicit folders and the private cursor from
# its last pass. It also reads recent omp session headers in SESSIONS.
# `have` says whether this machine can read a forge: {"forge":bool}.
#
# Forge facts come, per card folder, from the forge its origin names: GitHub
# through one `gh api graphql` call; any other host through the Forgejo API
# with the token in $XDG_CONFIG_HOME/simul/forgejo/<host> (one line; the
# token goes in a header file, never in argv). An https origin on another
# port than 443 is read on that port, with the token in <host>:<port> only:
# another port can be another service. A provider may fill the
# folders neither answers.
#
# Output: {"git":{dir:{"b":branch,"def":default branch,"d":changed,"a":ahead,"t":last commit epoch,
#                     "s":subject,"f":[{"x":XY status,"p":path}],"c":[{"h":short hash,"s":subject}]}},
#          "forge":{dir:{"pr":open PRs,"is":open issues,"u":"host[:port]/owner/repo",
#                       "prs":[{"n":number,"t":title,"u":URL}],"iss":[{"n":number,"t":title,"u":URL}]}},
#          "forge_failed":[dir, ...]}
# Discovery returns only the selected repos, its partial flag and the
# private scan cursor. Discovery never reads status.
# A forge read that FAILED is not one that answered with nothing. A folder
# whose read failed (git does not run or cannot parse its config, gh gave no
# data, or its Forgejo refused the token, was out of reach, or answered
# anything else without counts) is named in "forge_failed" and has no entry
# in "forge"; the host keeps that folder's last counts (lib/layers.luau merge)
# and logs it. A repo a forge does not know (HTTP 404 or a redirect, a GraphQL null) is an
# answer: it has no entry and is not named. A folder whose own config defines
# a filter driver gets no git facts (see own_filter).
# The caller's PATH first (the tests put stubs there), then the places the daemon's short PATH lacks.
PATH=${PATH:+$PATH:}/usr/bin:/bin:/opt/homebrew/bin:/usr/local/bin:$HOME/.local/bin
export PATH
umask 077
# Every git call: no lock taken, and none of the repo's own config that runs a
# program: core.fsmonitor is a command (or a daemon) the repo's .git/config
# names, log.showSignature runs its gpg.program. The repos here are folders
# found under the bases, not ones the user chose to trust, and one may be an
# unpacked archive or a copied tree the user owns (git's safe.directory check
# does not refuse that). Git has no switch against a clean filter, which
# `git status` runs on a file whose stat differs from the index: a filter
# driver in the repo's own config (.git/config, includes followed, and its
# worktree config) is a command it names too, so such a repo is not read with
# `status` (own_filter). Filters in ~/.gitconfig or the system config, such as
# git-lfs's, still run; a repo whose own config holds them (`git lfs install
# --local`) is skipped like any other. A checked-out submodule's own config is
# not obeyed either: plain `status` runs a second status inside it, under that
# config and its filter drivers, so `status` takes --ignore-submodules=dirty,
# which reads only the commit the submodule holds and starts no second status
# (changes inside a submodule are not counted). Covered: core.fsmonitor,
# log.showSignature, filter drivers of the repo's own config, the status git
# would run inside a submodule, and the fetch of a missing object in a partial
# clone, which runs the commands its config names (ssh, upload-pack): no lazy
# fetch, and no transport at all for git before 2.45, which ignores that.
# Not covered: any other config key that
# some git version runs on `status`.
rgit() { GIT_NO_LAZY_FETCH=1 GIT_ALLOW_PROTOCOL= git --no-optional-locks -c core.fsmonitor=false -c log.showSignature=false "$@"; }
# True when the repo in $1 defines a filter driver in its own config.
own_filter() {
	[ -n "$(git -C "$1" config --local --includes --get-regexp '^filter\.' 2>/dev/null)" ] ||
		[ -n "$(git -C "$1" config --worktree --includes --get-regexp '^filter\.' 2>/dev/null)" ]
}
# limited SECONDS COMMAND...: runs COMMAND, killed when it takes longer, so one
# hung network call does not take the whole run's time; fails like a failed
# command then. Its output belongs to the caller's redirections.
limited() {
	_s=$1; shift
	"$@" &
	_p=$!
	( sleep "$_s"; kill "$_p" ) >/dev/null 2>&1 &
	_w=$!
	wait "$_p"
	_rc=$?
	kill "$_w" 2>/dev/null
	return "$_rc"
}
CALL_S=${LAYERS_CALL_S:-15}
tokens=${XDG_CONFIG_HOME:-$HOME/.config}/simul/forgejo

if [ "$1" = have ]; then
	forge=false
	if command -v gh >/dev/null 2>&1; then
		forge=true
	else
		for f in "$tokens"/*; do [ -s "$f" ] && forge=true && break; done
	fi
	printf '{"forge":%s}\n' "$forge"
	exit 0
fi

if [ "$1" = repos ]; then
	# fd 3 keeps the JSON request separate from the Perl source. Use core
	# modules only; spheres-write.sh already uses Perl for filesystem facts.
	exec perl -MJSON::PP -MCwd=abs_path -MTime::HiRes=time,alarm - "$2" 3<&0 <<'PERL'
use strict;
use warnings;
use utf8;

open my $in, '<&=3' or die "discovery request: $!";
my $request = decode_json(do { local $/; <$in> });
close $in;
my ($days, $roots, $include, $exclude, $home, $folder_roots) = @{$request->{input}};
my $sessions = shift;
utf8::decode($sessions);
my $at = $request->{at};
my $cutoff = $at - $days * 86400;
my $deadline = time() + 1.25;
my $walk_until = $deadline - 0.35;
my ($folders, $probes) = (96, 48);
my $max_entries = 256;
my $max_offset = 65536;
my $max_repos = 1024;
my $max_results = 256;
# Folder roots (a sphere's `discover: "folders"`): each direct folder is a
# card at any age. Names only: no commit or time probe. Their own allowance,
# per root and in all, so one large folder cannot push out the others.
my $max_found = 64;
my $max_found_results = 256;

# Only macOS's spelling of its own aliased folders may differ. Do not
# resolve a configured path or a child symlink to a different folder.
sub path_key {
	my ($path) = @_;
	return unless defined($path) && !ref($path) && $path =~ m{^/} && $path !~ /[[:cntrl:]]/;
	$path =~ s{/+$}{};
	$path = "/private$path" if $^O eq 'darwin' && $path =~ m{^/(?:tmp|var|etc)(?:/|$)};
	return $path;
}
sub resolve_dir {
	my ($path) = @_;
	return unless defined($path) && -d $path;
	my $real = abs_path($path);
	return defined($real) && utf8::decode($real) ? $real : undef;
}
sub real_dir {
	my ($path) = @_;
	my $real = resolve_dir($path);
	return defined($real) && $real eq $path ? $real : undef;
}
my $home_key = path_key($home);
my $home_root = resolve_dir($home_key) // $home_key // '';
sub project_folder {
	my ($path) = @_;
	my $real = real_dir(path_key($path));
	return defined($real) && $real ne '/' && $real ne $home_root ? $real : undef;
}
sub choices {
	my ($paths, $follow) = @_;
	my %set;
	for my $path (@{ref($paths) eq 'ARRAY' ? $paths : []}) {
		$path =~ s{^~(?=/)}{$home_root};
		my $key = path_key($path);
		next unless defined($key) && $key ne '' && $key ne $home_root;
		$set{$key} = $key;
		# Aliases are for matching overrides only. They never give the
		# scanner permission to enter a different folder.
		if ($follow) {
			my $real = resolve_dir($key);
			$set{$real} //= $key if defined($real) && $real ne $home_root && $real ne '/';
		}
	}
	return %set;
}
my %in = choices($include, 1);
my %out = choices($exclude, 1);
my %root = choices($roots, 0);
my %froot = choices($folder_roots, 0);
# The configured session store may be an alias. Its children still must
# pass the same real-path checks as the rest of the scan.
my $session_root = resolve_dir(path_key($sessions));
undef $session_root if defined($session_root) && ($session_root eq '/' || $session_root eq $home_root);
my $state = $request->{scan} // {};
my $cache = $state->{cache} //= {};
my $stack = $state->{stack} //= [];
my $found = $state->{found} //= {};
if (($state->{session_root} // '') ne ($session_root // '')) {
	@$stack = ();
	$state->{session_root} = $session_root;
}
if (!@$stack) {
	$state->{generation}++;
	delete $state->{capped};
	# Folder roots first: names only, so their cards come on the first pass.
	# The Git roots next: they are the spheres' own folders and take a few
	# passes, where a large session index takes many.
	push @$stack, map { { dir => $_, kind => 'froot' } } sort keys %froot;
	push @$stack, map { { dir => $_, kind => 'root' } } sort keys %root;
	push @$stack, { dir => $session_root, kind => 'index' } if defined $session_root;
}
my $generation = $state->{generation};
my $cache_size = scalar keys %$cache;
my @evict;
my $eviction_ready;

sub active {
	my ($dir, $commit, $session) = @_;
	return $in{$dir} || ($commit > 0 && $commit >= $cutoff) || ($session > 0 && $session >= $cutoff);
}

sub make_room {
	if (!$eviction_ready) {
		$eviction_ready = 1;
		@evict = sort { $cache->{$a}{checked} <=> $cache->{$b}{checked} || $a cmp $b }
			grep { !active($_, $cache->{$_}{t}, $cache->{$_}{session_at} // 0) } keys %$cache;
	}
	while (@evict) {
		my $dir = shift @evict;
		my $row = $cache->{$dir};
		next if !$row || active($dir, $row->{t}, $row->{session_at} // 0);
		delete $cache->{$dir};
		--$cache_size;
		return 1;
	}
	return 0;
}

sub git_marker {
	my ($dir) = @_;
	return !-l "$dir/.git" && (-d "$dir/.git" || -f "$dir/.git");
}

# A session in a linked worktree (omp's ~/.omp/wt) counts for its main
# checkout: the card an agent in that worktree is on (simul.repo). Its
# `.git` is a file `gitdir: <repo>/.git/worktrees/<name>`, absolute or
# relative to the worktree. Any other `.git` keeps `$dir`.
sub main_checkout {
	my ($dir) = @_;
	return $dir if -l "$dir/.git" || !-f _;
	open my $fh, '<:raw', "$dir/.git" or return $dir;
	my $text = '';
	read($fh, $text, 4096);
	close $fh;
	my ($link) = $text =~ /\Agitdir:[ \t]*([^\r\n]+?)[ \t]*\r?\n?\z/ or return $dir;
	utf8::decode($link) or return $dir;
	$link = "$dir/$link" unless $link =~ m{^/};
	my $admin = resolve_dir($link) // return $dir;
	my ($main) = $admin =~ m{\A(.+)/\.git/worktrees/[^/]+\z} or return $dir;
	my $real = project_folder($main);
	return defined($real) && git_marker($real) ? $real : $dir;
}

# A session in an ovnfs checkout counts for the folder the checkout was opened
# on, as a linked worktree's does for its main checkout. The host names the
# sources (lib/mount_fs.luau `checkouts`), so the mount is not asked. A folder
# that only the checkout has counts for the source itself.
my $checkouts = $request->{checkouts} // {};
my @mounts = grep { defined && $_ ne '' } map { path_key($_) } @{$checkouts->{mounts} // []};
sub checkout_source {
	my ($path) = @_;
	my $key = path_key($path) // return $path;
	for my $mount (@mounts) {
		next unless index($key, "$mount/") == 0;
		my ($name, $rest) = substr($key, length($mount) + 1) =~ m{^([^/]+)(.*)$};
		my $source = defined($name) ? resolve_dir(path_key($checkouts->{sources}{$name})) : undef;
		return $path if !defined($source) || index("$source/", "$mount/") == 0;
		return -d "$source$rest" ? "$source$rest" : $source;
	}
	return $path;
}

my $git_runs;
sub last_commit {
	my ($dir) = @_;
	my $pid = open my $git, '-|';
	return undef unless defined $pid;
	if (!$pid) {
		open STDERR, '>', '/dev/null' or exit 1;
		# The second one is for a git before 2.45, which does not know the first.
		@ENV{qw(GIT_NO_LAZY_FETCH GIT_ALLOW_PROTOCOL)} = (1, '');
		exec 'git', '--no-optional-locks', '-c', 'core.fsmonitor=false',
			'-c', 'log.showSignature=false', '-C', $dir, 'log', '-1', '--all', '--format=%ct' or exit 1;
	}
	my $stamp;
	my $ok = eval {
		local $SIG{ALRM} = sub { die "git timed out\n" };
		alarm(0.35);
		$stamp = <$git>;
		close $git;
		1;
	};
	alarm(0);
	if (!$ok) {
		kill 'KILL', $pid;
		close $git;
		return undef;
	}
	# A git that does not run (asked once a pass) says nothing about the last
	# commit. One that runs and fails here has a broken repository: none.
	if ($?) {
		$git_runs //= system('git --version >/dev/null 2>&1') == 0 ? 1 : 0;
		return $git_runs ? 0 : undef;
	}
	return defined($stamp) && $stamp =~ /^(\d+)\s*$/ ? 0 + $1 : 0;
}

# A new root or a stale Git fact needs a probe. Preserve the step that
# found one when this pass has no probe left.
sub visit {
	my ($dir, $base, $session_at, $source) = @_;
	return 1 if $dir eq $home_root || $out{$dir};
	my $row = $cache->{$dir};
	my $probe = !$row || $at - $row->{checked} >= 120;
	return 0 if $probe && !$probes;
	if ($probe) {
		--$probes;
		my $last = last_commit($dir);
		if (!defined $last) {
			$state->{capped} = 1;
			$last = $row ? $row->{t} : 0;
		}
		if (!$row) {
			if ($cache_size >= $max_repos) {
				return 1 unless active($dir, $last, $session_at // 0);
				if (!make_room()) {
					$state->{capped} = 1;
					return 1;
				}
			}
			$row = $cache->{$dir} = {};
			++$cache_size;
		}
		$row->{t} = $last;
		$row->{checked} = $at;
	}
	# A new walk asks again which root holds the row. Its session facts stay:
	# the walk reads the Git roots before the session index, and the output
	# checks each source again (known_session), so a card with an old commit
	# and a recent session does not vanish until the index comes round.
	if (($row->{generation} // 0) != $generation) {
		$row->{generation} = $generation;
		delete $row->{base};
		# Except the facts of a session that is this row's no more (a checkout
		# or worktree removed or made anew): its later time would keep out the
		# row's other sessions.
		delete @$row{qw(session_at source)} if defined($row->{source}) && !known_session($dir, $row->{source});
	}
	$row->{base} = $base if defined $base;
	if (defined($session_at) && $session_at > ($row->{session_at} // 0)) {
		$row->{session_at} = $session_at;
		$row->{source} = $source;
	}
	return 1;
}

# The session record in the first lines of a transcript. omp writes a title
# slot first (a padded `title` record), then the `session` record; older
# transcripts start with the session record. Like the host's own reader,
# look at five lines at most, and read no more than $max_header bytes.
my $max_header = 65536;
sub session_entry {
	my ($fh) = @_;
	my $buffer = '';
	my ($eof, $total) = (0, 0);
	for (1..5) {
		my $end = index($buffer, "\n");
		while ($end < 0 && !$eof && $total < $max_header) {
			my $got = read($fh, $buffer, $max_header - $total, length($buffer));
			if ($got) { $total += $got } else { $eof = 1 }
			$end = index($buffer, "\n");
		}
		my $line;
		if ($end >= 0) { $line = substr($buffer, 0, $end + 1, '') }
		elsif ($eof && length $buffer) { ($line, $buffer) = ($buffer, '') }
		else { return }
		my $entry = eval { decode_json($line) };
		return $entry if ref($entry) eq 'HASH' && ($entry->{type} // '') eq 'session';
	}
	return;
}

sub session_project {
	my ($file) = @_;
	my @stat = lstat $file;
	return if !@stat || !-f _ || -l _ || $stat[9] < $cutoff;
	open my $fh, '<:raw', $file or return;
	my $entry = session_entry($fh);
	close $fh;
	return unless $entry;
	my $dir = project_folder(checkout_source($entry->{cwd}));
	for (1..32) {
		last unless defined $dir && $dir ne $home_root && $dir ne '/';
		return (main_checkout($dir), $stat[9]) if git_marker($dir);
		$dir =~ s{/[^/]+$}{};
	}
	return;
}

my %checked_frames;
while (@$stack && $folders && time() < $walk_until) {
	my $frame = $stack->[0];
	my ($dir, $kind) = @$frame{qw(dir kind)};
	if (!exists $checked_frames{$dir}) {
		--$folders;
		$checked_frames{$dir} = $dir ne $home_root && defined real_dir($dir);
	}
	if (!$checked_frames{$dir}) {
		shift @$stack;
		next;
	}
	if (!$frame->{entries}) {
		if ($kind eq 'root' && git_marker($dir)) {
			last unless visit($dir, $dir);
			shift @$stack;
			next;
		}
		if (!opendir(my $dh, $dir)) {
			shift @$stack;
			next;
		} else {
			# An ordinal works across process starts, including on macOS
			# where Perl cannot always give us a usable directory cookie.
			# Replay names only; do not repeat stats or repository probes.
			my $offset = $frame->{offset} // 0;
			my $replay = $offset;
			while ($replay > 0) {
				if (!defined(scalar readdir $dh)) {
					$frame->{eof} = 1;
					last;
				}
				--$replay;
				last if $replay % 256 == 0 && time() >= $walk_until;
			}
			my @entries;
			my $left = $max_entries;
			while (!$replay && !$frame->{eof} && $left-- && time() < $walk_until) {
				if ($offset >= $max_offset) {
					$state->{capped} = 1;
					$frame->{eof} = 1;
					last;
				}
				my $name = readdir $dh;
				if (!defined $name) {
					$frame->{eof} = 1;
					last;
				}
				++$offset;
				next if $name =~ /^\./ || $name =~ /[[:cntrl:]]/;
				utf8::decode($name) or next;
				push @entries, $name;
			}
			$frame->{offset} = $offset;
			closedir $dh;
			$frame->{entries} = \@entries;
			$frame->{index} = 0;
		}
	}
	next unless $folders;
	my $name = $frame->{entries}[$frame->{index}];
	if (!defined $name) {
		if ($frame->{eof}) { shift @$stack }
		else { delete $frame->{entries} }
		next;
	}
	--$folders;
	my $path = "$dir/$name";
	if ($kind eq 'sessions') {
		if ($name =~ /\.jsonl$/) {
			my ($root, $stamp) = session_project($path);
			last if defined $root && !visit($root, undef, $stamp, $path);
		}
	} elsif ($path ne $home_root && !-l $path && -d $path) {
		if ($kind eq 'index') {
			unshift @$stack, { dir => $path, kind => 'sessions' };
		} elsif ($kind eq 'froot') {
			if (($frame->{n} // 0) < $max_found) {
				++$frame->{n};
				$found->{$path} = { base => $dir, generation => $generation };
			} else {
				# Past the cap: mark the pass partial and leave this root, so
				# the session index and the Git roots do not wait on it.
				$state->{capped} = 1;
				shift @$stack;
				next;
			}
		} elsif (git_marker($path)) {
			last unless visit($path, $frame->{base} // $dir);
		} elsif ($kind eq 'root') {
			unshift @$stack, { dir => $path, kind => 'child', base => $dir };
		}
	}
	$frame->{index}++;
}

$state->{more} = @$stack ? JSON::PP::true : JSON::PP::false;
if (!@$stack) {
	for my $dir (keys %$cache) {
		delete $cache->{$dir} if $cache->{$dir}{generation} != $generation;
	}
	for my $path (keys %$found) {
		delete $found->{$path} if $found->{$path}{generation} != $generation;
	}
}
sub in_root {
	my ($dir, $base) = @_;
	return 0 unless defined($base) && $root{$base} && defined real_dir($base);
	return 1 if $dir eq $base;
	return 0 if index($dir, "$base/") != 0 || git_marker($base);
	my $suffix = substr($dir, length($base) + 1);
	return 1 if $suffix !~ m{/};
	my ($parent) = $suffix =~ m{^([^/]+)/[^/]+$};
	return defined($parent) && !git_marker("$base/$parent");
}

sub known_session {
	my ($dir, $source) = @_;
	return 0 unless defined($source) && defined($session_root) && index($source, "$session_root/") == 0;
	my ($slug) = substr($source, length($session_root) + 1) =~ m{^([^/]+)/[^/]+\.jsonl$};
	return 0 unless defined($slug) && defined real_dir("$session_root/$slug");
	my ($current, $stamp) = session_project($source);
	return defined($current) && $current eq $dir ? $stamp : 0;
}

sub activity {
	my ($row) = @_;
	my $session = $row->{session_at} // 0;
	return $session > $row->{t} ? $session : $row->{t};
}

my @eligible = sort { activity($cache->{$b}) <=> activity($cache->{$a}) || $a cmp $b }
	grep { !$out{$_} && active($_, $cache->{$_}{t}, $cache->{$_}{session_at} // 0) } keys %$cache;
my @selected;
my $partial = $state->{more} || $state->{capped};
my $checks = $max_results;
for my $dir (@eligible) {
	my $row = $cache->{$dir};
	# A row no current root or session holds (a scope that changed while the
	# new walk is partial) is no candidate and uses no check.
	next unless $in{$dir} || defined($row->{source}) || (defined($row->{base}) && $root{$row->{base}});
	if (!$checks-- || time() >= $deadline) {
		$partial = 1;
		last;
	}
	# A prior pass is not proof that a path stayed inside the scan. Validate
	# each row before it leaves the private cache, even on a partial pass.
	next unless defined project_folder($dir) && git_marker($dir);
	my $session = known_session($dir, $row->{source});
	next unless ($session || in_root($dir, $row->{base})) && active($dir, $row->{t}, $session);
	my ($name) = $dir =~ m{([^/]+)$};
	push @selected, { c => $dir, n => $name, t => $row->{t},
		($session ? (session_at => $session) : ()), ($in{$dir} ? (included_by => $in{$dir}) : ()) };
}
# Each direct folder of a folder root, any age; a Git row for the same
# folder only gains the flag. `f` marks a row a folder root admitted.
my %row = map { ($_->{c} => $_) } @selected;
my $found_checks = $max_found_results;
for my $path (sort keys %$found) {
	my $entry = $found->{$path};
	next if $out{$path} || !$froot{$entry->{base}};
	if (!$found_checks-- || time() >= $deadline) {
		$partial = 1;
		last;
	}
	my ($parent, $name) = $path =~ m{^(.+)/([^/]+)$};
	next unless defined($parent) && $parent eq $entry->{base};
	my $real = project_folder($path);
	next unless defined($real) && $real eq $path;
	if (my $have = $row{$path}) {
		$have->{f} = JSON::PP::true;
		next;
	}
	push @selected, { c => $path, n => $name, t => ($cache->{$path} ? $cache->{$path}{t} : 0), f => JSON::PP::true };
}
print encode_json({ repos => \@selected, repos_partial => $partial ? JSON::PP::true : JSON::PP::false, scan => $state });
PERL
fi

want_git=$1; want_forge=$2
shift 2
tmp=$(mktemp -d /tmp/ar-layers.XXXXXX) || exit 1
trap 'rm -rf "$tmp"' 0
trap 'exit 1' HUP INT TERM
tab=$(printf '\t')

# A negative fetch refspec can subtract heads from a wildcard, in either
# order. Check each remote separately. Excluding tags does not hide heads.
tracks_all_heads() {
	rgit -C "$1" config --get-regexp '^remote\..*\.fetch$' 2>/dev/null | LC_ALL=C awk '
		$2 ~ /^[+]?refs\/heads\/[*]:refs\/remotes\// { full[$1] = 1 }
		$2 ~ /^\^/ {
			sub(/^\^/, "", $2)
			wild = sub(/[*].*/, "", $2)
			if (index($2, "refs/heads/") == 1 || (wild && ($2 == "" || index("refs/heads/", $2) == 1))) excluded[$1] = 1
		}
		END {
			for (remote in full) if (!excluded[remote]) exit 0
			exit 1
		}'
}

# Git gives changed paths (including each untracked file), commits to push,
# and the last commit. Without origin/HEAD, main and master count as defaults.
# A folder whose own config defines a filter driver is skipped: unknown, not clean.
: >"$tmp/git"
: >"$tmp/git.subjects"
: >"$tmp/git.paths"
: >"$tmp/git.commits"
if [ "$want_git" = 1 ]; then
	while IFS= read -r d || [ -n "$d" ]; do
		[ -e "$d/.git" ] || continue
		own_filter "$d" && continue
		# Rename detection reads blobs, which a partial clone may not have
		# (nothing is fetched): without it those changes still count.
		s=$(rgit -C "$d" -c core.quotePath=false status --porcelain=v2 --branch --untracked-files=all --ignore-submodules=dirty 2>/dev/null) ||
			s=$(rgit -C "$d" -c core.quotePath=false status --porcelain=v2 --branch --untracked-files=all --ignore-submodules=dirty --no-renames 2>/dev/null) || continue
		# Byte-wise (LC_ALL=C): a name need not be UTF-8, which BSD sed and
		# awk refuse in a UTF-8 locale.
		b=$(printf '%s\n' "$s" | LC_ALL=C sed -n 's/^# branch\.head //p')
		def=false
		if [ "$b" = '(detached)' ]; then
			b=$(rgit -C "$d" rev-parse --short HEAD 2>/dev/null) || continue
		else
			default=$(rgit -C "$d" symbolic-ref --short refs/remotes/origin/HEAD 2>/dev/null)
			if [ -n "$default" ]; then
				[ "$b" = "${default#origin/}" ] && def=true
			else
				case $b in main|master) def=true ;; esac
			fi
		fi
		ab=$(printf '%s\n' "$s" | LC_ALL=C sed -n 's/^# branch\.ab //p')
		a=0
		if [ -n "$ab" ]; then
			a=${ab%% *}; a=${a#+}
			range='@{upstream}..HEAD'
		elif ! printf '%s\n' "$s" | LC_ALL=C grep -q '^# branch\.head (detached)$' &&
			[ -z "$(rgit -C "$d" config --get-all "branch.$b.merge" 2>/dev/null)" ] &&
			tracks_all_heads "$d"; then
			# A branch never pushed: the commits that no remote's branch
			# holds. Not when an upstream is set but gone: a branch merged by a
			# squash and deleted there would show commits that are not to push.
			# Only where Git keeps every branch of a remote in refs/remotes: a
			# bare or a single-branch clone cannot tell what is pushed.
			range='HEAD --not --remotes'
			a=$(rgit -C "$d" rev-list --count $range -- 2>/dev/null) || a=0
		fi
		# Paths are as written (core.quotePath=false); Git still quotes one with
		# a tab, a line break, a quote or a backslash, which keeps the rows
		# whole. A name that is not UTF-8 reaches the host with U+FFFD (jq),
		# and lib/layer_sources.luau opens no such path. For a rename/copy, the path comes before
		# the tab and the source path after it. Count even past the list cap.
		n=$(printf '%s\n' "$s" | LAYER_DIR=$d LC_ALL=C awk -v paths="$tmp/git.paths" '
			/^#/ || !NF { next }
			{
				count++
				if (count > 8) next
				x = $2
				if ($1 == "?") {
					x = "??"
					sub(/^[?] /, "")
				} else {
					fields = ($1 == "1" ? 8 : ($1 == "2" ? 9 : ($1 == "u" ? 10 : 0)))
					if (!fields) next
					rename = ($1 == "2")
					for (i = 0; i < fields; i++) sub(/^[^ ]+ /, "")
					if (rename) sub(/\t.*/, "")
				}
				printf "%s\t%s\t%s\n", ENVIRON["LAYER_DIR"], x, $0 >> paths
			}
			END { print count + 0 }')
		last=$(rgit -C "$d" log -1 --format='%ct%x09%s' 2>/dev/null) || last=
		t=${last%%"$tab"*}
		printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$d" "$b" "$def" "$n" "$a" "${t:-0}" >>"$tmp/git"
		case $last in
			*"$tab"?*) printf '%s\t%s\n' "$d" "${last#*"$tab"}" >>"$tmp/git.subjects" ;;
		esac
		if [ "$a" -gt 0 ] && commits=$(rgit -C "$d" log --format='%h%x09%s' -n 8 $range -- 2>/dev/null); then
			printf '%s\n' "$commits" | while IFS= read -r commit; do
				case $commit in *"$tab"*) printf '%s\t%s\n' "$d" "$commit" ;; esac
			done >>"$tmp/git.commits"
		fi
	done
fi


# Forge gives counts and optional lists for each card folder's origin.
# A failed list call must not turn a good count into a failed repo read.
forgejo_list() {
	_code=$(limited "$CALL_S" curl -sS -m 10 -H @"$hdr" -o "$2" -w '%{http_code}' "$1" 2>/dev/null) || _code=0
	case $_code in 2??) ;; *) : >"$2" ;; esac
}
# forge_of URL: sets host, o, r and site (empty when the URL names no
# repository), and succeeds when a forge here reads it.
forge_of() {
	_url=$1
	host= o= r= site=
	# https://host[:port]/owner/repo, ssh://user@host[:port]/owner/repo, user@host:owner/repo
	# shellcheck disable=SC2046
	set -- $(printf '%s\n' "$_url" | sed -E -n 's#^([a-z+]+://)?([^@/]*@)?([^/:]+)(:[0-9]+)?[:/]+([^/]+)/([^/]+)/?$#\3 \5 \6#p')
	[ $# = 3 ] || return 1
	case "$1$2${3%.git}" in *[!A-Za-z0-9._-]*) return 1 ;; esac
	host=$1 o=$2 r=${3%.git}
	# An https origin's port is its forge's web and API port, and names its
	# token file; an ssh origin's port is the ssh server's, so that one is
	# dropped.
	site=$host
	case $_url in
	https://*)
		at=${_url#https://}; at=${at%%/*}; at=${at##*@}
		case $at in "$host":*) port=${at#"$host":} ;; *) port= ;; esac
		case $port in '' | *[!0-9]*) ;; *)
			# :0443 is :443, the host's own port.
			while case $port in 0?*) true ;; *) false ;; esac; do port=${port#0}; done
			[ "$port" = 443 ] || site=$host:$port ;;
		esac ;;
	esac
	[ "$host" = github.com ] || [ -s "$tokens/$site" ]
}
: >"$tmp/gh.map"
if [ "$want_forge" = 1 ]; then
	set -f
	have_gh=0
	command -v gh >/dev/null 2>&1 && have_gh=1
	q=''
	i=0
	order='first: 8, orderBy: {field: UPDATED_AT, direction: DESC}'
	fields='totalCount nodes { number title url }'
	# A git that does not run (a broken developer folder) fails `config` with
	# the status of a missing key: then every folder's read failed.
	git --version >/dev/null 2>&1 || { printf '%s\n' "$@" >"$tmp/faildir.git"; set --; }
	for d do
		url=$(rgit -C "$d" config --get remote.origin.url 2>/dev/null) || {
			# 1 is no such key. A folder that is gone or has no repository is
			# an answer too; a config git cannot parse is a failed read.
			[ $? -eq 1 ] || case $(LC_ALL=C rgit -C "$d" config --get remote.origin.url 2>&1 >/dev/null) in
			*'bad config'*) printf '%s\n' "$d" >>"$tmp/faildir.git" ;;
			esac
			continue
		}
		# The origin as written; Git's insteadOf rewrite only when that names no
		# forge here (a short form), so a rule for a mirror or an ssh alias keeps
		# the forge the origin names.
		if ! forge_of "$url"; then
			url=$(rgit -C "$d" ls-remote --get-url origin 2>/dev/null) || {
				printf '%s\n' "$d" >>"$tmp/faildir.git"
				continue
			}
			forge_of "$url" || [ -n "$site" ] || continue
		fi
		if [ "$host" = github.com ] && [ "$have_gh" = 1 ]; then
			q="$q r$i: repository(owner: \"$o\", name: \"$r\") { pullRequests(states: OPEN, $order) { $fields } issues(states: OPEN, $order) { $fields } }"
			printf 'r%s\t%s\t%s\n' "$i" "$d" "$host/$o/$r" >>"$tmp/gh.map"
			i=$((i + 1))
		elif [ -s "$tokens/$site" ]; then
			hdr="$tmp/h.$site"
			[ -f "$hdr" ] || printf 'Authorization: token %s\n' "$(head -n 1 "$tokens/$site" | tr -d '[:space:]')" >"$hdr"
			( api="https://$site/api/v1/repos/$o/$r"
			  code=$(curl -sS -m 10 -H @"$hdr" -o "$tmp/fj.body.$i" -w '%{http_code}' "$api" 2>/dev/null) || code=0
			  case $code in
			  2??)
				repo=$(jq -cs --arg u "$site/$o/$r" '
					select(length == 1) | .[0] | objects
					| select(.open_pr_counter != null and .open_issues_count != null)
					| {pr: (.open_pr_counter | tonumber), is: (.open_issues_count | tonumber), u: $u}
					| select(all(.pr, .is; . >= 0 and . < 1e9))
				' "$tmp/fj.body.$i" 2>/dev/null) || { printf '%s\n' "$d" >"$tmp/faildir.fj.$i"; exit; }
				[ -n "$repo" ] || { printf '%s\n' "$d" >"$tmp/faildir.fj.$i"; exit; }
				: >"$tmp/fj.prs.$i"
				: >"$tmp/fj.iss.$i"
				forgejo_list "$api/pulls?state=open&limit=8&sort=recentupdate" "$tmp/fj.prs.$i" &
				forgejo_list "$api/issues?state=open&type=issues&limit=8&sort=recentupdate" "$tmp/fj.iss.$i" &
				wait
				jq -nc --arg d "$d" --argjson repo "$repo" --rawfile prs "$tmp/fj.prs.$i" --rawfile iss "$tmp/fj.iss.$i" '
					def list:
						(try fromjson catch null)
						| if type == "array" then .[:8] | map(objects | {n: .number, t: .title, u: .html_url}) else [] end;
					{key: $d, value: ($repo + {prs: ($prs | list), iss: ($iss | list)} | with_entries(select(.value != [])))}
				' >"$tmp/forge.fj.$i" ;;
			  # Not followed: the forge has no repository under this name.
			  3?? | 404) ;;
			  *) printf '%s\n' "$d" >"$tmp/faildir.fj.$i" ;;
			  esac ) &
			i=$((i + 1))
		fi
	done
	if [ -n "$q" ]; then
		# A missing repo makes gh exit 1 with the other repos' data still on
		# stdout; no data at all (logged out, offline, rate limited, too slow) is
		# a failure. Per repo: only a null that GitHub's own per-repo error calls
		# NOT_FOUND (its path starts with the repo's alias) is a repo it does not
		# know, which is an answer; any other null, an alias with no entry, or
		# counts that are not numbers (a rate limit, a timeout, a permission) is a
		# failure for that folder.
		limited "$CALL_S" gh api graphql -f query="{$q }" >"$tmp/gh.out" 2>/dev/null
		if jq -sr --rawfile map "$tmp/gh.map" '
				def list:
					if type == "array" then .[:8] | map(objects | {n: .number, t: .title, u: .url}) else [] end;
				if length == 1 and (.[0].data | type == "object") then .[0] else error("no data") end
				| (.errors | if type == "array" then . else [] end) as $errs
				| (.data) as $data
				| $map | split("\n") | map(select(length > 0) | split("\t"))[]
				| . as [$alias, $d, $u]
				| $data[$alias] as $v
				| if $v == null then
					(if ($data | has($alias)) and ($errs | any(.[] | objects; .type == "NOT_FOUND" and (.path | type == "array") and .path[0] == $alias)) then empty else ["fail", $d] end)
				  elif ($v | type == "object") and all($v.pullRequests, $v.issues;
					type == "object" and (.totalCount | type == "number" and . >= 0 and . < 1e9)) then
					["ok", ({key: $d, value: ({pr: $v.pullRequests.totalCount, is: $v.issues.totalCount, u: $u,
						prs: ($v.pullRequests.nodes | list), iss: ($v.issues.nodes | list)} | with_entries(select(.value != [])))} | tojson)]
				  else ["fail", $d] end
				| map(tostring) | join("\t")' "$tmp/gh.out" >"$tmp/gh.rows" 2>/dev/null; then
			awk -F '\t' '$1 == "ok" { print $2 }' "$tmp/gh.rows" >"$tmp/forge.gh"
			awk -F '\t' '$1 == "fail" { print $2 }' "$tmp/gh.rows" >"$tmp/faildir.gh"
		else
			cut -f2 "$tmp/gh.map" >"$tmp/faildir.gh"
		fi
	fi
	wait
	set +f
fi
cat "$tmp"/forge.* 2>/dev/null >"$tmp/forge" || : >"$tmp/forge"
cat "$tmp"/faildir.* 2>/dev/null >"$tmp/faildir" || : >"$tmp/faildir"

jq -n -c \
	--rawfile git "$tmp/git" \
	--rawfile subjects "$tmp/git.subjects" \
	--rawfile paths "$tmp/git.paths" \
	--rawfile commits "$tmp/git.commits" \
	--slurpfile forge "$tmp/forge" \
	--rawfile faildir "$tmp/faildir" '
	def rows($s): $s | split("\n") | map(select(length > 0) | split("\t"));
	def first_tab: index("\t") as $i | [.[0:$i], .[$i+1:]];
	def text_rows($s): $s | split("\n") | map(select(length > 0) | first_tab);
	def lists($s): reduce text_rows($s)[] as [$d, $row] ({}; .[$d] += [$row | first_tab]);
	(text_rows($subjects) | map({key: .[0], value: .[1]}) | from_entries) as $ss
	| lists($paths) as $fs | lists($commits) as $cs
	| ($faildir | split("\n") | map(select(length > 0)) | unique) as $fd
	| ($forge | from_entries) as $ff
	| {
		git: (rows($git) | map(
			. as [$d, $b, $def, $n, $a, $t]
			| {key: $d, value: ({b: $b, def: ($def == "true"), d: ($n | tonumber), a: ($a | tonumber), t: ($t | tonumber)}
				+ (if $ss[$d] != null then {s: $ss[$d]} else {} end)
				+ (if $fs[$d] != null then {f: ($fs[$d] | map({x: .[0], p: .[1]}))} else {} end)
				+ (if $cs[$d] != null then {c: ($cs[$d] | map({h: .[0], s: .[1]}))} else {} end))}
		) | from_entries),
		forge: $ff,
		forge_failed: ($fd - ($ff | keys))
	}' 2>/dev/null
