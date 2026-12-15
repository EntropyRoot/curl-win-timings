# Windows Perl runner probe. The only target is our own fresh child.
use strict;
use warnings;
use Time::HiRes qw(time);
$| = 1;
my ($mode, $native) = @ARGV;
die "bad mode" unless $mode =~ /^(native|perl)-(term|kill|zero)$/;
my ($type,$signal) = ($1,$2);
my $child = fork();
die "fork" unless defined $child;
if(!$child) {
    if($type eq 'native') {
        exec $native, 'child' or die "child exec failed: $!";
    }
    Time::HiRes::sleep(0.2);
    print "ready\n";
    sleep 20;
    exit 23;
}
$signal = $signal eq 'zero' ? 0 : uc($signal);
die "go" unless defined <STDIN>;
my $start = time();
my $result = kill($signal, $child);
my $elapsed = time() - $start;
printf "done %.9f %d\n", $elapsed, $result;
die "ack" unless defined <STDIN>;
kill('TERM', $child) if(!$signal);
my $wait = waitpid($child, 0);
my $status = $?;
die "unexpected result" unless $wait == $child && $result;
print "reaped $status\n";
