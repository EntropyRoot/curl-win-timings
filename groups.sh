#!/usr/bin/env bash
# The same servers.exe handles both sides, including the HTTP-only control.
set -euo pipefail
server=bld/tests/server/Debug/servers.exe
clients=(bld/src/Debug/curl.exe bld/tests/libtest/Debug/libtests.exe)
dest=../results/groups
rc=0

# Start one FTP test per four HTTP tests. Keep HTTP order the same either way.
cases() {
  awk -v mode="$1" '
    $1 == "http" { for(i = 2; i <= NF; i++) h[++nh] = $i }
    $1 == "ftp"  { for(i = 2; i <= NF; i++) f[++nf] = $i }
    END {
      if(nh != 984 || nf != 244) exit 1
      for(i = 1; i <= nh; i++) {
        if(mode == "mixed" && (i - 1) % 4 == 0 && j < nf)
          printf "%s ", f[++j]
        printf "%s ", h[i]
      }
    }' ../arm64-cases.txt
}

pair() {
  local mode=$1 order=$2 expected=$3 n log variant
  export CURL_TEST_MIN="$expected"
  TFLAGS="-j8 -rf --seed=202822 --min=$expected -vc $(cygpath -u "$SYSTEMROOT/System32/curl.exe") $(cases "$mode")"
  export TFLAGS
  for n in 0 1; do
    variant=${order:n:1}
    log="$dest/$mode-$n-$variant"
    export SF_WAIT="$variant"
    echo "$mode $n ($variant)"
    sha256sum -c ../clients.sha256
    sha256sum "$server" "${clients[@]}" > "$log.sha256"
    cat "$log.sha256"
    ../jobwatch.exe 0 "$log.csv" cmake.exe --build bld --config Debug --target test-ci > "$log.raw" 2>&1 || rc=1
    sha256sum -c "$log.sha256"
    tr -d '\r' < "$log.raw" | awk '
      /^Test suite total running time breakdown/ { stats = 1 }
      /^::endgroup::/ { stats = 0 }
      stats || /^(test [0-9]+ |[^ ]+ OK \([0-9]|TESTDONE:|TESTFAIL:|RETRIED:|FAIL-IGNORED|JOBWATCH |STOPTIME |STOPTOTAL |PENDING |[*] (Args|Perl|System|Seed|curl |libcurl))/ { print }
    ' > "$log.txt"
    mv "$log.raw" "../$mode-$n-$variant.raw"
    grep -E '^(TEST(DONE|FAIL)|RETRIED|JOBWATCH |STOPTIME |STOPTOTAL |PENDING |[*] (Perl|Seed))' "$log.txt" || rc=1
    grep -q '^STOPTOTAL ' "$log.txt" || rc=1
    grep -q 'TESTDONE: .* tests out of .* reported OK' "$log.txt" || rc=1
    awk -v mode="$mode" -f ../arm64-times.awk ../arm64-cases.txt "$log.txt" || rc=1
    awk -F, 'tolower($2) == "servers.exe" { cpu += $6 + $7; n++ }
             END { printf "servers.exe CPU %.3fs (%d processes)\n", cpu, n }' "$log.csv"
  done
}

cd curl
mkdir -p "$dest"
git apply ../idle-wait.patch
git apply ../reader.patch
git apply ../switch.patch
test "$(git hash-object tests/server/sockfilt.c)" = faf28236b7ed9ce20df2770015f3953eb6f38fb1
cmake --build bld --config Debug --parallel 5 --target testdeps
file "$server"
sha256sum "$server" "${clients[@]}" | tee "$dest/binaries.sha256"
export PATH="$PWD/bld/lib/Debug:$(cygpath -u "$VCPKG_INSTALLATION_ROOT")/installed/$ARCH-windows/Debug/bin:$PATH"

if [[ $FIRST == http ]]; then
  pair http "$HTTP_ORDER" 984
  pair mixed "$MIXED_ORDER" 1228
else
  pair mixed "$MIXED_ORDER" 1228
  pair http "$HTTP_ORDER" 984
fi
sha256sum -c "$dest/binaries.sha256"

for v in B C; do
  printf 'PING\nQUIT\n' | SF_WAIT=$v "$server" sockfilt --bindonly --port 0 \
    --pidfile probe.pid --logfile "$dest/probe-$v.log"
  grep -F "SF_WAIT $v" "$dest/probe-$v.log"
done
python.exe -u ../roundtrip.py "$server" "$dest/rtt.csv" "$MIXED_ORDER"
exit "$rc"
