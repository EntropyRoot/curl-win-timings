#!/usr/bin/env perl
# SPDX-License-Identifier: curl
# Keep only test IDs, times, summary counters and the test target's status.
use strict;
use warnings;
use Time::HiRes qw(time);
use Digest::SHA qw(sha256_hex);

$| = 1;
my ($label, $replay) = @ARGV;
die "expected a slot number and variant" unless $label =~ /^[1-4][AB]$/;
my $started = time();
my $input;
if(defined $replay) {
    open($input, '<', $replay) or die $!;
}
else {
    open($input, '-|', 'cmake --build bld --config Debug --target test-ci 2>&1')
        or die "could not run cmake: $!";
}
my (@info, @ran, @ok, @skip, @details);
my ($total, $passes, $suite, $minimum, $jobs, $seed, $current);
my ($giveup, $waits, $unexpected, $taskinfo, $precheck) = (0,0,0,0,0);
while(<$input>) {
    s/\r?\n$//;
    s/^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d\.\d+Z // if defined $replay;
    if(/^\* (Jobs|Seed): (\d+)/) {
        $jobs = $2 if $1 eq 'Jobs';
        $seed = $2 if $1 eq 'Seed';
        print "$label $_\n";
    }
    if(/^test\s+(\d+) \[/) {
        $current = 0 + $1;
        push @ran, $current;
        printf "%s progress=%d wall=%.2fs\n", $label, scalar(@ran), time()-$started
            if scalar(@ran) % 400 == 0;
    }
    elsif(/^test\s+(\d+) SKIPPED:/) {
        push @skip, 0 + $1;
    }
    elsif(defined($current) && / OK \((\d+)\s+out of\s+\d+.*took ([\d.]+)s/) {
        push @ok, $current;
        push @details, "$1 $current $2";
        undef $current;
    }
    if(/^TESTDONE: \d+ tests were considered during (\d+) seconds/) { $suite = $1; }
    if(/^TESTDONE: (\d+) tests out of (\d+) reported OK/) { ($passes, $total) = ($1,$2); }
    if(/^TESTDONE: minimum number of tests was met: (\d+)/) { $minimum = $1; }
    ++$giveup if /pidwait: giving up/;
    ++$waits if /pidwait: still waiting/;
    ++$taskinfo if /via tasklist\) for \d+ before taskkill/;
    ++$unexpected if /server unexpectedly alive/;
    ++$precheck if /server precheck FAILED/;
    push @info, $_ if /^(?:Spent [0-9.]+ seconds |TESTDONE: |TESTFAIL: These test cases failed: |TESTFAIL: number of tests run )/;
}
close $input;
my $status = $?;
my $wall = time() - $started;
my %ok = map { $_ => 1 } @ok;
my @other = grep { !$ok{$_} } @ran;
sub numbers {
    return join(' ', sort { $a <=> $b } @_);
}
my $set = numbers(@ran);
my $digest = sha256_hex($set);
my $elapsed = defined($replay) ? 'replay' : sprintf('%.3f', $wall);
push @info, "sample=$label elapsed=$elapsed status=$status counted=" . scalar(@ran) .
    " parsed_ok=" . scalar(@ok) . " test_ids=$digest";
push @info, "precheck=$precheck taskinfo=$taskinfo pid_waits=$waits gave_up=$giveup unexpected=$unexpected";
push @info, 'no_ok_line=' . numbers(@other);
print "$label $_\n" for @info;
open(my $out, '>', "../results/$label.txt") or die $!;
print $out "$_\n" for @info;
print $out "executed=$set\nok=",numbers(@ok),"\nskipped=",numbers(@skip),"\n";
print $out "slot test seconds\n";
print $out "$_\n" for @details;
close($out) or die $!;
die "test target failed ($status)" if $status;
die "incomplete test result" unless defined($suite) && $total && $minimum &&
    defined($passes) && $jobs == 8 && defined($seed);
if($ENV{PAIR_SEED}) {
    die "different seed" if $seed != $ENV{PAIR_SEED};
}
warn "Check the ID lists against TESTDONE\n" if @ran != $total || @ok != $passes;
