#!/bin/sh
# Stdin: NUL-separated project paths. Stdout per path: marker flag, common
# Git config, and .kata.toml, each NUL-terminated. Flush each complete record.
# A flag of "?" means at least one input could not be read within its bound.
PATH=/usr/bin:/bin
exec perl -MCwd=abs_path -MFcntl=O_RDONLY,O_NONBLOCK -e '
	sub bounded_file {
		my ($path, $limit, $git_input) = @_;
		# Git follows links to its config, but the marker file must be local.
		my @st = $git_input ? stat($path) : lstat($path);
		unless (@st) {
			my $missing = $!{ENOENT} || $!{ENOTDIR};
			return $missing && !($git_input && -l $path) ? "" : undef;
		}
		return $git_input ? undef : "" unless -f _;
		return undef if $st[7] > $limit;
		sysopen(my $fh, $path, O_RDONLY | O_NONBLOCK) or return undef;
		return undef unless -f $fh && -s $fh <= $limit;
		my $out = "";
		while (length($out) <= $limit) {
			my $n = read($fh, $out, $limit + 1 - length($out), length($out));
			return undef unless defined $n;
			last if !$n;
		}
		return length($out) <= $limit && index($out, "\0") < 0 ? $out : undef;
	}

	sub relative_to {
		my ($dir, $path) = @_;
		return $path =~ m{^/} ? $path : "$dir/$path";
	}

	sub common_config {
		my ($root) = @_;
		my $git = "$root/.git";
		unless (-d $git) {
			my $git_file = bounded_file($git, 4096, 1);
			return undef unless defined $git_file;
			return -e $git ? undef : "" if $git_file eq "";
			my ($link) = $git_file =~ /\Agitdir:\s*([^\r\n]+?)\s*\z/;
			return undef unless defined $link;
			$git = relative_to($root, $link);
			return undef unless -d $git;
			my $common_file = bounded_file("$git/commondir", 4096, 1);
			return undef unless defined $common_file;
			my ($common) = $common_file =~ /\A\s*(\S.*?)\s*\z/;
			if (defined $common) { $git = relative_to($git, $common); }
			else {
				return undef if $common_file ne "";
				$git =~ s{/worktrees/[^/]+$}{};
			}
		}
		return -d $git ? bounded_file("$git/config", 1024 * 1024, 1) : undef;
	}

	$| = 1;
	local $/ = "\0";
	while (defined(my $root = <STDIN>)) {
		last unless chomp $root;
		my $real = -d $root ? abs_path($root) : undef;
		if (!defined $real) {
			print(($!{ENOENT} || $!{ENOTDIR} || -e $root) ? "0\0\0\0" : "?\0\0\0");
			next;
		}
		my $marker = -e "$real/.obsidian" ? abs_path("$real/.obsidian") : undef;
		my $under = defined $marker && ($real eq "/" || $marker eq $real || index($marker, "$real/") == 0);
		my $config = common_config($real);
		my $kata = bounded_file("$real/.kata.toml", 64 * 1024);
		if (!defined $config || !defined $kata) { print "?\0\0\0"; next; }
		print($under ? "1" : "0", "\0", $config, "\0", $kata, "\0");
	}
' --
