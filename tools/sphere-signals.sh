#!/bin/sh
# Stdin: NUL-separated project paths. Stdout per path: marker flag, Git config
# entries (NUL-terminated), an empty field, then the NUL-terminated kata name.
# A flag of "?" means at least one input could not be read or parsed.
PATH="/usr/bin:/bin${PATH:+:$PATH}:/opt/homebrew/bin:/usr/local/bin:$HOME/.local/bin:$HOME/.bun/bin"
export PATH
exec perl -MCwd=abs_path -MFcntl=O_RDONLY,O_NONBLOCK -MIPC::Open2 -MMIME::Base64=encode_base64 -e '
	sub regular_size {
		my ($path, $limit, $follow) = @_;
		my @st = $follow ? stat($path) : lstat($path);
		unless (@st) {
			my $missing = $!{ENOENT} || $!{ENOTDIR};
			return $missing && !($follow && -l $path) ? 0 : undef;
		}
		return -f _ && $st[7] <= $limit ? $st[7] : undef;
	}

	sub bounded_read {
		my ($fh, $limit) = @_;
		my $out = "";
		while (length($out) <= $limit) {
			my $n = read($fh, $out, $limit + 1 - length($out), length($out));
			return undef unless defined $n;
			last if !$n;
		}
		return length($out) <= $limit ? $out : undef;
	}

	sub bounded_file {
		my ($path, $limit, $follow) = @_;
		my $size = regular_size($path, $limit, $follow);
		return undef unless defined $size;
		return "" unless $size;
		sysopen(my $fh, $path, O_RDONLY | O_NONBLOCK) or return undef;
		return undef unless -f $fh && -s $fh <= $limit;
		my $out = bounded_read($fh, $limit);
		return defined $out && index($out, "\0") < 0 ? $out : undef;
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
		return -d $git ? "$git/config" : undef;
	}

	sub git_remotes {
		my ($root) = @_;
		my $config = common_config($root);
		return $config if !defined $config || $config eq "";
		my $limit = 1024 * 1024;
		my $size = regular_size($config, $limit, 1);
		return undef unless defined $size;
		return "" unless $size;
		open(my $git, "-|", "git", "config", "--no-includes", "--file", $config,
			"-z", "--get-regexp", "^remote\\..*\\.url\$") or return undef;
		my $out = bounded_read($git, $limit);
		close $git;
		return undef unless defined $out && ($? == 0 || ($? == 256 && $out eq ""));
		return $out;
	}

	# Use the same parser as the enforcement path. Start it once per batch,
	# and only when a project has a nonempty manifest.
	my ($kata_pid, $kata_in, $kata_out, $kata_started);
	sub kata_name {
		my ($manifest) = @_;
		return $manifest if !defined $manifest || $manifest eq "";
		unless ($kata_started) {
			$kata_started = 1;
			$kata_pid = eval {
				open2($kata_out, $kata_in, "bun", "--no-env-file", "-e", q{
					import { createInterface } from "node:readline";
					const decoder = new TextDecoder("utf-8", { fatal: true, ignoreBOM: true });
					for await (const line of createInterface({ input: process.stdin })) {
						try {
							const text = decoder.decode(Buffer.from(line, "base64"));
							const name = Bun.TOML.parse(text).project?.name;
							process.stdout.write(typeof name !== "string" ? "+\0" :
								name.includes("\0") ? "?\0" : "+" + name + "\0");
						} catch {
							process.stdout.write("?\0");
						}
					}
				});
			};
		}
		return undef unless defined $kata_pid;
		local $SIG{PIPE} = "IGNORE";
		return undef unless print {$kata_in} encode_base64($manifest, ""), "\n";
		my $name = <$kata_out>;
		return undef unless defined $name && chomp($name) && substr($name, 0, 1) eq "+";
		return substr($name, 1);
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
		my $remotes = git_remotes($real);
		# The manifest is read through a link, as the enforcement readers do; a
		# link to a missing file names no project there, so none here either.
		my $manifest = "$real/.kata.toml";
		my $kata;
		if (defined $remotes) {
			my $dangling = -l $manifest && !stat($manifest) && ($!{ENOENT} || $!{ENOTDIR});
			$kata = $dangling ? "" : kata_name(bounded_file($manifest, 64 * 1024, 1));
		}
		if (!defined $remotes || !defined $kata) { print "?\0\0\0"; next; }
		print($under ? "1" : "0", "\0", $remotes, "\0", $kata, "\0");
	}
	if (defined $kata_pid) {
		close $kata_in;
		close $kata_out;
		waitpid($kata_pid, 0);
	}
' --
