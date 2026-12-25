--!strict
-- A time limit that holds. At `timeout_ms` Tern kills only the child it
-- started and then waits for that child's output pipes: a hung grandchild (git
-- in a script, a provider's curl) or a background child left on the pipes
-- keeps the callback away, and the caller's busy flag stays set. The kill is
-- SIGKILL, so a script cannot remove its temporary files either.
--
-- `Deadline.run` runs the command under one small Perl process that owns the
-- child's output through its own pipes, so only Perl holds Tern's. The child
-- leads its own process group. At the limit the group gets TERM, and KILL half
-- a second later. When the child exits, Perl passes on what is there and its
-- status and does not wait for background children, which it leaves alone.
--
-- Use it only where stopping every process the command started is no worse
-- than stopping the first: not for a command that must finish what it began.
-- Without /usr/bin/perl, or its Fcntl or Time::HiRes, and on Windows, the
-- command runs as it is.
local Deadline = {}

local PERL = "/usr/bin/perl"
-- The wrapper's exit status when the limit ran out.
Deadline.TIMED_OUT = 211
-- Tern's own limit is this much later, so that the wrapper answers first.
Deadline.MARGIN_MS = 3000

-- Arguments: the limit in ms, then the command. Each stream holds at most one
-- read: a slow reader stops the child's writes, never the clock. After the
-- child has exited, at most 1 MiB more per stream is read, so that a
-- background child that writes all the time cannot hold the answer. The
-- command's status is the answer only when its output is passed on: what may
-- remain a second after the limit makes it a timeout. The clock is Tern's: on a
-- Mac it leaves out sleep, so a command does not run out of time at the wake.
Deadline.WRAPPER = [==[
BEGIN {
	# The user's Perl libraries stay the command's, not the wrapper's.
	for my $lib (grep { length } split /:/, $ENV{PERL5LIB} // $ENV{PERLLIB} // '') {
		@INC = grep { index("$_/", "$lib/") != 0 } @INC;
	}
	if (!eval { require Fcntl; require Time::HiRes; 1 }) {
		shift @ARGV;
		{ exec { $ARGV[0] } @ARGV }
		exit($! == 2 ? 127 : 126);
	}
}
use Fcntl;
use Time::HiRes qw(clock_gettime CLOCK_MONOTONIC);
my $clock = $^O eq 'darwin' ? 8 : CLOCK_MONOTONIC; # 8: CLOCK_UPTIME_RAW
my $end = clock_gettime($clock) + shift(@ARGV) / 1000;
pipe(my $or, my $ow) && pipe(my $er, my $ew) or die "pipe: $!\n";
my $pid = fork();
die "fork: $!\n" unless defined $pid;
if (!$pid) {
	setpgrp(0, 0);
	open(STDOUT, '>&', $ow);
	open(STDERR, '>&', $ew);
	{ exec { $ARGV[0] } @ARGV }
	my $no = $! + 0;
	print STDERR "$ARGV[0]: $!\n";
	exit($no == 2 ? 127 : 126);
}
setpgrp($pid, $pid);
close $ow;
close $ew;
open(STDIN, '<', '/dev/null');
my ($stop, $status, $code, $kill_at, $last_at);
$SIG{PIPE} = 'IGNORE';
$SIG{CHLD} = sub {};
$SIG{TERM} = $SIG{HUP} = $SIG{INT} = sub { $stop = 143 };
# Source, destination, waiting bytes, bytes left after the exit, nothing to read.
my @streams = ([$or, \*STDOUT, '', 1 << 20, 0], [$er, \*STDERR, '', 1 << 20, 0]);
fcntl($_->[1], F_SETFL, fcntl($_->[1], F_GETFL, 0) | O_NONBLOCK) for @streams;
# PERL_UNICODE may have put text layers on them.
binmode($_) for $or, $er, \*STDOUT, \*STDERR;
while (1) {
	if (!defined $status && waitpid($pid, 1) == $pid) {
		$status = $? & 127 ? 128 + ($? & 127) : $? >> 8;
		$_->[4] = 0 for @streams;
	}
	my $now = clock_gettime($clock);
	if (!defined $code) {
		if (defined $status) {
			# Output may remain.
			if ($stop || $now >= $end + 1) {
				$code = $stop || 211;
				last;
			}
		} elsif ($stop || $now >= $end) {
			$code = $stop || 211;
			$kill_at = $now + 0.5;
			kill 'TERM', -$pid;
		}
	}
	if (defined $kill_at && ($now >= $kill_at || (defined $status && !kill(0, -$pid)))) {
		kill 'KILL', -$pid;
		undef $kill_at;
		$last_at = $now + 0.3;
	}
	last if defined $last_at && $now >= $last_at;
	my ($read, $write) = ('', '');
	for (@streams) {
		if (length $_->[2]) { vec($write, fileno($_->[1]), 1) = 1 }
		elsif ($_->[0]) { vec($read, fileno($_->[0]), 1) = 1 }
	}
	my $wait = 0.05;
	$wait = 0 if defined $status && !defined $code && $write !~ /[^\0]/;
	next if select($read, $write, undef, $wait) < 0;
	for (@streams) {
		if (length $_->[2]) {
			next unless vec($write, fileno($_->[1]), 1);
			my $n = syswrite($_->[1], $_->[2]);
			if (defined $n) {
				substr($_->[2], 0, $n, '');
			} elsif (!$!{EAGAIN} && !$!{EINTR}) {
				# Nobody reads: the child gets SIGPIPE at its next write.
				close $_->[0] if $_->[0];
				$_->[0] = undef;
				$_->[2] = '';
			}
		} elsif ($_->[0]) {
			if (!vec($read, fileno($_->[0]), 1)) {
				$_->[4] = 1;
				next;
			}
			$_->[4] = 0;
			my $n = sysread($_->[0], $_->[2], 65536);
			next if !defined $n && $!{EINTR};
			$_->[3] -= $n if $n && defined $status;
			if (!$n || $_->[3] <= 0) {
				close $_->[0];
				$_->[0] = undef;
			}
		}
	}
	last if defined $status && !defined $kill_at
		&& !grep { length $_->[2] || ($_->[0] && !$_->[4]) } @streams;
}
exit($code // $status);
]==]

local usable: boolean? = nil

local function wraps(api: any): boolean
	if usable == nil then
		local ok, found = pcall(function()
			return api.runtime.os ~= "windows" and api.fs.exists(PERL)
		end)
		usable = ok and found == true
	end
	return usable == true
end

-- `api.process.run(argv, opts, done)` whose `opts.timeout_ms` also ends the
-- processes that the command started. `done` gets the same fields.
function Deadline.run(api: any, argv: { string }, opts: any, done: (...any) -> ())
	local limit = opts.timeout_ms
	if limit == nil or not wraps(api) then
		return api.process.run(argv, opts, done)
	end
	local wrapped: { string } = { PERL, "-e", Deadline.WRAPPER, string.format("%d", limit) }
	table.move(argv, 1, #argv, #wrapped + 1, wrapped)
	local options = table.clone(opts)
	options.timeout_ms = limit + Deadline.MARGIN_MS
	-- Perl's locale warning would be part of the command's stderr.
	local env = if opts.env then table.clone(opts.env) else {}
	env.PERL_BADLANG = "0"
	options.env = env
	return api.process.run(wrapped, options, function(result: any, cx: any)
		if result.status == Deadline.TIMED_OUT and not result.timed_out then
			result.status, result.timed_out = -1, true
		end
		done(result, cx)
	end)
end

return Deadline
