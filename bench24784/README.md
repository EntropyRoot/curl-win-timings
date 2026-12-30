# Windows test-ci timings

This experiment uses curl/curl at [082d2ee1](https://github.com/curl/curl/commit/082d2ee122d17d9d3cd75b3ff1fedf335e8dbdbb).
Each MSVC job builds once. A uses the original tests/servers.pm and B applies
both patches in this directory. The wrapper verifies the file contents and
checks the curl and test server binaries before and after each sample.

The order is ABBA on Windows 11 ARM64 with Schannel and BAAB on Windows
2025 x64 with OpenSSL. Each sample runs the test-ci target with eight
workers and the same selection, seed and ten-minute step limit within
its job. CURL_TEST_NO_TASKKILL is set throughout the experiment.

The elapsed column measures the full CMake command including test server
cleanup. TESTDONE and the sums of per-worker timings have different scopes.
Compare the executed test IDs and non-OK lists before comparing samples.
The job totals include four suites and are unsuitable for estimating the
duration of a single upstream job. Two pairs on one VM per architecture
are exploratory measurements.
