"""Add timing messages to two pinned curl trees. Never change a timeout or exit code."""
from pathlib import Path
import sys


def instrument(directory):
    root = Path(directory) / "tests"

    def change(file, edits):
        path = root / file
        src = path.read_text(encoding="utf-8")
        for before, after in edits:
            if src.count(before) != 1:
                raise RuntimeError(f"{path}: unexpected match count for {before!r}")
            src = src.replace(before, after)
        path.write_bytes(src.encode())

    # This side channel does not flush the controller's buffered STDOUT.
    # Trace the worker before calling into server cleanup and after it returns.
    change("processhelp.pm", [
        ("                    my $pwsh;", """                    ci_mark("taskinfo", $pid) if $ci_trace;
                    my $pwsh;"""),
        ("my $has_win32_process;", r'''my $has_win32_process;
our $ci_trace;
sub ci_mark {
    local ($!, $?, $@);
    my $line = sprintf("CIP %.6f %d %s\n", Time::HiRes::time(), $$, join(" ", @_));
    syswrite STDERR, $line;
}'''),
        ("        kill($method, $pid);", r'''        ci_mark("signal", $method, $_[0], $pid) if $ci_trace;
        my $sent = kill($method, $pid);
        ci_mark("sent", $method, $_[0], $pid, $sent) if $ci_trace;
        return $sent;'''),
        ('    return waitpid($pid, $flags);', r'''    ci_mark("wait", $_[0], $pid) if !$flags && $ci_trace;
    my $p = waitpid($pid, $flags);
    ci_mark("reaped", $_[0], $pid, $p) if !$flags && $ci_trace;
    return $p;'''),
        ('    @requested = split(\' \', $pidlist);', r'''    ci_mark("kill-list", $pidlist) if $ci_trace;
    @requested = split(' ', $pidlist);'''),
        ('    # Mercilessly SIGKILL processes still alive.', r'''    ci_mark("remaining", @signalled) if $ci_trace && @signalled;
    # Mercilessly SIGKILL processes still alive.'''),
        ('    # Reap processes dead children for sure.', r'''    ci_mark("reaping", @reapchild) if $ci_trace;
    # Reap processes dead children for sure.''')
    ])
    mark = 'processhelp::ci_mark'
    change("runtests.pl", [
        ('createrunners($numrunners);', f'''{mark}("controller", Cygwin::pid_to_winpid($$), $totaltests);
createrunners($numrunners);'''),
        ('        $runnerids{$runnernum} = $id;', f'''        {mark}("runner", $runnernum, $id, Cygwin::pid_to_winpid($id) || 0);
        $runnerids{{$runnernum}} = $id;'''),
        ('        $countforrunner{$runnerid} = $count;', f'''        $countforrunner{{$runnerid}} = $count;
        {mark}("dispatch", $runnerid, $testnum, $count);'''),
        ('        $singletest_state{$runnerid} = ST_RUN;', f'''        $singletest_state{{$runnerid}} = ST_RUN;
        {mark}("run", $runnerid, $testnum);'''),
        ('                    # Test is complete', f'''                    {mark}("complete", $ridready, $testnum, $error);
                    # Test is complete'''),
        ('# Finish CI Test Run\ncitest_finishtestrun();', f'''# Finish CI Test Run
{mark}("end-loop", $count, $total, $ok, $sofar);
citest_finishtestrun();'''),
        ('    my ($rid, $unexpected_for_runner, $logs) = runnerar($runnerid);', f'''    {mark}("get-stop", $runnerid);
    my ($rid, $unexpected_for_runner, $logs) = runnerar($runnerid);
    {mark}("got-stop", $runnerid, $rid || 0);'''),
        ('    runnerac_shutdown($runnerid);', f'''    {mark}("shutdown", $runnerid);
    runnerac_shutdown($runnerid);'''),
        ('runtimestats($lasttest);', f'''{mark}("results");
runtimestats($lasttest);''')
    ])
    change("runner.pm", [
        ("        ($cmdres, $dumped_core) = normalize_cmdres(runclient($CMDLINE));", f"""        my $wire = runclient($CMDLINE);
        ($cmdres, $dumped_core) = normalize_cmdres($wire);
        {mark}("wire", $testnum, $wire, $cmdres) if $cmdres == 127 || $cmdres >= 1000 ||
            $testnum == 2643 || $testnum == 3105 || $testnum == 4999;"""),
        ("    my $error = stopservers($verbose);", f'''    local $processhelp::ci_trace = 1;
    {mark}("stop-enter", $LOGDIR);
    my $error = stopservers($verbose);
    {mark}("stop-leave", $LOGDIR);'''),
        ("sub runner_shutdown {", f'''sub runner_shutdown {{
    {mark}("close");''')
    ])
    change("servers.pm", [
        ('            $pidlist .= "$run{$server} ";', f'''            {mark}("owner", $server, $run{{$server}});
            $pidlist .= "$run{{$server}} ";'''),
        ("    killpid($verb, $pidlist);", f'''    {mark}("stop-list");
    killpid($verb, $pidlist);
    {mark}("stop-files");''')
    ])


if __name__ == "__main__":
    for directory in sys.argv[1:]:
        instrument(directory)
