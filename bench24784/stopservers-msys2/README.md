# MSYS2 HTTP server shutdown

Use a curl source checkout at [082d2ee1](https://github.com/curl/curl/commit/082d2ee122d17d9d3cd75b3ff1fedf335e8dbdbb). From the source root, using MSYS2 or Unix Perl with curl's usual Perl test dependencies, run

```sh
perl -Itests /path/to/stopservers.pl
```

The check loads curl's own Perl modules. It models one HTTP child with MSYS PID 41 and Windows PID 100. The child exits during the first wait. The pidfile still contains 4194304 + 100 and the Windows mapping is gone. The script intercepts process requests and prints each simulated lookup with its Perl call stack. No HTTP server, process query or signal is needed for this check.

| Source | TERM requests | Lookups under killpid | Lookups in the final check | Expected test exit |
| --- | ---: | ---: | ---: | ---: |
| Original | 2 | 3 | 2 | 1 |
| [Startup mapping only](https://github.com/EntropyRoot/curl-win-timings/blob/0b0728b06ca1ce63871e8a0aff3805919e78e8b0/pid-startnew.patch) | 1 | 0 | 2 | 1 |
| [Mapping through cleanup](https://github.com/EntropyRoot/curl-win-timings/blob/74d01daab05117917a68b59abf293f251e589ca8/bench24784/pid-owner.patch) | 1 | 0 | 0 | 0 |

The two linked changes are independent alternatives against the same checkout. The second includes the startup change.

## Local HTTP measurements

`live-http.csv` contains 24 observations from a separate live experiment on Windows 11 x64 using one native MSVC Debug build and MSYS2 Perl 5.44.0. The columns `block` and `iteration` preserve the collection order. Other variants ran in the intervening blocks and were excluded here. Each included variant ran in two groups of four. No startup polling change was applied to these three variants.

Each cycle started the HTTP server, checked the mapping and compared the response to `GET /verifiedserver` with the pidfile before calling `stopservers(0)`. `stop_s` measures only this last call. The Perl probe counted `tasklist` commands and TERM requests. It allowed signals only to the verified test child and used `CURL_TEST_NO_TASKKILL=1`. Every child was gone after cleanup. The durations describe this local experiment only.
