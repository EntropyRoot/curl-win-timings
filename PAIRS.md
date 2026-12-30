# Windows test completion

This branch compares curl/curl at `894d5fa9` (A) with `2e62ada8` (B).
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
