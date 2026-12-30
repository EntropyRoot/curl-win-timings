# Windows test completion

The last control uses two fresh checkouts of the *same* upstream base
as A and B. These are directory names. Neither contains the HTTP/2 change.
One job per image, one workflow dispatch. Both copies get identical
test harness tracing, including the numeric MSYS result and Windows
exit status from descendants of the Python observer. The nested Job
Object imposes no limits. Process notifications can be missed. Sampling
can affect timing and PID reuse. On a surprising exit or test failure
the observer also launches a single group of independent offline checks.
System counters and a yes/no check for Win32k event 243 over the prior
ten minutes provide context. No registry or OS settings
are changed.

## Earlier comparison at commits 5598ccc and 3055d26

The first experiment compares curl/curl at `894d5fa9` (A) with `2e62ada8` (B).
Each VM builds both before running either suite. One VM per toolchain
runs A first, the other B first. The toolchain, test selection, number
of workers and seed are fixed within a pair.

The library, test programs and test definitions come from the respective
commits. Both copies of the Perl harness emit the same extra diagnostics
on stderr. The regular stdout buffering policy is unchanged. The observer
records process exit and pipe EOF separately. Trace times in the first
column are relative to the observer launch. CIP times use the Perl
process clock. Parent and worker records identify MSYS and native PIDs.

The experiment stops at the test suite. It skips unrelated configuration
checks, installation and the example build. The two suites share a VM,
so a first run that leaves processes behind can affect its pair. The
workflow is manual, restricted to this branch, and keeps only diagnostic
text for seven days. It does not update the upstream repository.
