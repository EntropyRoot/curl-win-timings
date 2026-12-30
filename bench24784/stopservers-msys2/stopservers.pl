#!/usr/bin/env perl
# From the curl source root, run perl -Itests /path/to/stopservers.pl
# Uses the real Perl harness. Process operations and the Windows mapping
# are simulated. No native test binaries or network access are needed.
# SPDX-License-Identifier: curl
use strict;
use warnings;
use Cwd qw(getcwd);
use File::Temp qw(tempdir);
our ($alive, @calls, @requests);
BEGIN {
    die "Use MSYS2, Cygwin or Unix Perl\n" if $^O eq 'MSWin32';
    $ENV{srcdir} = getcwd() . '/tests';
    $ENV{CURL_TEST_NO_TASKKILL} = 1;
    $INC{'Win32/Process.pm'} = undef; # exercise the tasklist fallback
    *CORE::GLOBAL::fork = sub () { 41 };
    *CORE::GLOBAL::kill = sub {
        die "unexpected kill" unless $_[0] eq '0' && $_[1] == 41;
        return $alive;
    };
    *CORE::GLOBAL::waitpid = sub ($$) {
        die "unexpected wait" if $_[0] && $_[0] != 41;
        return $alive ? 0 : $_[0];
    };
    *CORE::GLOBAL::system = sub { die "unexpected command" };
    *CORE::GLOBAL::readpipe = sub {
        die "unexpected lookup" if $alive || $_[0] !~ /^tasklist .*PID eq 100"/;
        my @trace;
        for my $i (1..8) {
            my @c = caller($i);
            last unless @c && defined($c[3]);
            push @trace, $c[3] if $c[3] =~ /^(?:processhelp|servers)::/;
        }
        push @calls, join(' <- ', @trace);
        return '';
    };
}
use servers ();
use serverhelp ();
use processhelp ();
my $cwd = getcwd();
my $dir = tempdir(CLEANUP => 1);
chdir($dir) or die $!;
mkdir 'log' or die $!;
mkdir 'log/server' or die $!;
my $file = serverhelp::server_pidfilename('log/server', 'http', 4, 1);
my $tag = 4194304 + 100;
$alive = 1;
my $stopping = 0;
{
    no warnings qw(once redefine);
    local $ENV{USER} = 'tester';
    local *servers::checkcmd = sub { '' };
    local *servers::checkdied = sub { die "unexpected startup wait" };
    local *servers::killallsockfilters = sub {};
    local *servers::pidfromfile = sub {
        return processhelp::pidfromfile(@_) if $stopping;
        return 8888 if $_[0] =~ /\.port$/;
        die "unexpected pidfile" unless $_[0] eq $file;
        open(my $fh, '>', $file) or die $!;
        print $fh "$tag\n";
        close $fh or die $!;
        return $tag;
    };
    local *processhelp::os_is_win = sub { 1 };
    local *processhelp::winpid_to_pid = sub {
        return ($_[0] == $tag && $alive) ? 41 : $_[0];
    };
    local *processhelp::pid_term_or_kill = sub {
        my $pid = processhelp::winpid_to_pid($_[0]);
        push @requests, "$_[1]($pid)";
    };
    local *Time::HiRes::sleep = sub {
        die "unexpected wait" unless $stopping && $alive && @requests;
        $alive = 0; # the child exits on the first wait and loses its mapping
    };
    servers::initserverconfig();
    my ($why, $err) = servers::startservers('http');
    die "$why ($err)" if $err;
    $stopping = 1;
    my $rc = servers::stopservers(0);
    die "incomplete cleanup" if $rc || -e $file || $alive;
}
chdir($cwd) or die $!;
print "# $_\n" for @calls;
print "mocked requests = @requests\n";
print "mocked tasklist calls = ", scalar(@calls), "\n";
my $ok = "@requests" eq 'TERM(41)' && !@calls;
print "1..1\n", ($ok ? 'ok' : 'not ok'), " 1 - stop the mapped child once\n";
exit($ok ? 0 : 1);
