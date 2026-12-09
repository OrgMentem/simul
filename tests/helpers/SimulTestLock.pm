package SimulTestLock;
use strict;
use warnings;
use Time::HiRes ();

# A lock's retry delay advances a logical clock without waiting for the OS.
my $ms = 0;
if ($ENV{SIMUL_TEST_SLEEP_LOG}) {
    no warnings 'redefine';
    my $time = sub () { $ms / 1000 };
    my @handoffs = split /,/, ($ENV{SIMUL_TEST_LOCK_HANDOFFS} // "");
    my $lock = $ENV{SIMUL_TEST_LOCK_PATH};
    my $next = 750;
    my $sleep = sub (;@) {
        $ms += int(1000 * $_[0] + 0.5);
        return unless @handoffs && $ms >= $next;
        $next += 750;
        if (my $pid = shift @handoffs) {
            open my $file, '>', "$lock/pid" or die $!;
            print {$file} "$pid\n";
            close $file or die $!;
        } else {
            unlink "$lock/pid" or die $!;
            rmdir $lock or die $!;
        }
    };
    *main::time = *Time::HiRes::time = $time;
    *main::sleep = *Time::HiRes::sleep = $sleep;
}
END {
    if (my $log = $ENV{SIMUL_TEST_SLEEP_LOG}) {
        open my $f, '>', $log or die "$log: $!";
        print {$f} "$ms\n";
    }
}

# Report real lock contention before the fixture updates the input and
# releases the holder. The next retry cannot race the fixture's update.
if (my $waiting = $ENV{SIMUL_TEST_LOCK_WAITING}) {
    *CORE::GLOBAL::flock = sub (*$) {
        my $got = CORE::flock($_[0], $_[1]);
        my $errno = $!;
        if (!$got && !-e $waiting) {
            open my $f, '>', $waiting or die "$waiting: $!";
            close $f;
            Time::HiRes::sleep(0.01) until -e "$waiting.go";
        }
        $! = $errno;
        return $got;
    };
}

1;
