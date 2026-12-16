# Windows test timings

Small, manually dispatched experiments on Git for Windows Perl and an x86
MSVC Release build of [curl](https://github.com/curl/curl). Each job checks
out fixed curl revisions outside this repository. A comparison uses the
same VM and seed (258975). Each revision is built once. Only the server
binary is swapped in the pipe experiments.

* `stops` runs eight tests, four times per variant at each of -j10 and -j1.
  Both variants count external tasklist calls and separate server shutdown
  from the subsequent log lock wait.
* `shutdown` replays the VS2012 test selection from builds 55275754
  (`dec11`) and 55281054 (`dec12`) on Server 2022. Use mask 3. Order
  `ab` runs stock, child PID, stock, child PID. Order `ba` reverses it.
  Each POST line includes requested PIDs and their startup mappings,
  successful waits, polling rounds and tasklist matches. The probe skips
  native signals when the mapping is absent or has changed. Only the
  PID patch changes between runs. Check counts and retries in the logs.
* `focus` repeats the VS2012 selection with tests 1238, 1475, 250 and 251
  excluded on both sides. The hosted runner has a newer Windows and MSVC.
* `suite` uses the usual exclusions and crosses two independent changes.
* `pipe` and `pipe-vc` isolate a smaller change in the empty pipe branch
  with stock PID handling. Eight runs alternate in ABBA BAAB order or its
  complement. Only `pipe-vc` uses Git for Windows curl for server checks.
* `cohort` runs the selected revision and the parent of 123c11cb on one VM.
  The 1625 test IDs in cohort.txt were present in both periods of the
  AppVeyor VS2012 sample. This controls which tests are requested, while
  keeping each revision's own test definitions, tools and runner. Check
  which tests actually ran. Both revisions get the same POST diagnostics.
  Each signals entry gives the method, PID, return value and seconds spent
  inside Perl's kill call. Both server binaries are tested twice per build.
* `signals` measures a single Perl signal to a new sleeping child. This
  uses one logical processor then the selected non-zero mask. It compares
  the installed Perl and a Perl from Git for Windows 2.23.0 on the same
  machine. That release has msys2-runtime 3.0.7-3 and Perl 5.26.2. Its
  runtime is close in age to the one in the AppVeyor logs. It is a
  different distribution. The workflow checks the published SHA-256
  before extracting the portable archive in a temporary directory.
  Idle server processes answer PING before each batch and exit via QUIT.
  The child signals readiness after 200 ms. An exit via its own 20 second
  sleep is recorded as invalid, even if the caller reported success.
* `runtime` crosses MSYS 3.6.7-4 and 3.6.12-1 with stock and patched
  servers. Only the MSYS DLL changes in a disposable copy of Git for
  Windows 2.54.0. The Perl 5.42.2 binary and modules stay fixed. This is a
  diagnostic experiment. Both variants get the POST instrumentation.
* `affinity` fixes the build and VM and varies the processor mask between
  3, 5 and unrestricted. This profile overrides the selected mask, prints
  the logical processor masks grouped by core and uses the same server
  verification client as the pipe-vc profile.

* `legacy` runs four passes with MSYS2 runtime 3.0.7-6 and Perl 5.30.0-1.
  With `run5` it uses the four exclusions from AppVeyor job 8p95r0g332isexl0.
  Other revisions use the default selection. The compiler, runner OS and
  machine differ from AppVeyor. The build still uses the installed Perl.
* `legacy-cohort` uses those same MSYS2 tools to run the fixed 1625 IDs
  across two revisions. `legacy-signals` uses them in place of Git for
  Windows 2.23.0 for the signal comparison.
* `compatible` builds the same revision twice with CMake 3.21.7, the
  VS 2022 Win32 generator and Release. Each build and its tests use a
  matching Perl. One uses MSYS2 3.0.7-6 and Perl 5.30.0, the other uses
  [Git for Windows 2.55.0(5)](https://gitforwindows.org/requirements.html)
  with MSYS 3.6.10-1 and Perl 5.42.3. Both use the same verification
  client. The test OS is Windows Server 2022. Use the `runtime` profile
  to change just the DLL with a fixed interpreter and build.

The Python launcher now uses the drive prefix from the test shell.
In the first legacy runs the Python-based DICT and TELNET servers
couldn't start because that shell mounted C: at /cygdrive/c. A failed
server start now fails the benchmark even if all remaining tests pass.

The 2019 packages are from the [GNU Octave cache](https://mxe-pkg-src.octave.org/).
The package names and original x86_64 checksums come from
[MXE Octave](https://github.com/mmuetzel/mxe-octave/tree/c32aacd3596a0c478fb8d954a92ee00d79d21495/src).
`legacy.txt` pins SHA-256 for each archive. The test uses a fresh temporary
directory without running an installer or changing an installed toolchain.

`base` keeps the original PID handling. `alias` filters a native PID only
if it maps to a Cygwin child already in the same shutdown request.
`wait` tests an interruptible one-millisecond wait between pipe probes in
sockfilt. `both` enables both changes. These are experiments. In the stops,
focus and suite profiles, choosing `ba` swaps PID variants. In the pipe
profiles it swaps server binaries instead.

The mask is a Windows process affinity mask. Zero leaves the job unrestricted.
The job wrapper measures CPU time of the test process and its descendants.
Individual process lifetimes overlap. Compare shell real time, TESTDONE and
the aggregate worker phase times separately. Native taskkill is disabled.
Results are in the workflow logs and the per-run artifact.

Two selection checks use revision 'run5', CMake 3.21.7, the archived MSYS
toolchain, the stock test runner and server, and the usual short -r report.
They target the successful test IDs from AppVeyor jobs j71nh7yr2adixbt9
and y27kd3er6d0jdyoq. The compiler and Windows versions still differ.

* 'coverage' compares each full set with the 1629 IDs common to the two.
  The second half repeats the same comparisons in reverse order.
* 'omissions' keeps the December build fixed and rotates the reference,
  four exclusions and seven exclusions through three blocks on one VM.
  Those exclusions are only for replicating the historical measurements.

The 'pop3' profile measures test 993 and checks all 1000 timestamped LIST
log entries with and without a scoped append handle. It also runs the POP3
group on both toolchains. The 'matched' profile uses the four-exclusion
selection from AppVeyor job 8p95r0g332isexl0 (1675 tests). It crosses that
log change with the short sockfilt wait in one build of cbc91237. Neither
profile uses the optional signal instrumentation. In these profiles 'list'
means just the log change and 'both' means the log and pipe changes.

The 'sampled' profile takes five-second CPU deltas using Windows PowerShell.
It runs the same five conditions in both orders on one VM. 'plain' uses the
stock harness. 'probe' adds the signal timings. 'base', 'wait' and 'grace'
keep those timings and also start the CPU observer. They select the stock
server, the short empty-pipe wait and the wait after 50 ms respectively.
The run5 selection repeats the matched workload. dec15b uses 3968b286 with
the separate verification client and the default test selection.

CPU values are seconds in each sample interval. The top ten entries show
name/PID and CPU seconds. With default options unrelated names are grouped
as 'other' with a PID. The pipe column uses the worker PID files as hints.
A process which starts and exits between snapshots can be missed entirely.
The CSV from the job wrapper provides a second, lifetime-based measurement.

The 'remaining' profile uses the same observers in every slot. On run5 it
crosses the reference and seven-exclusion sets with the two server builds.
Check the POST rows for 1086, 1501 and 2330. All three request FTP server
shutdown in both selections. Compare the individual KILL and TERM calls
with the time spent waiting for the log lock.
