#!/usr/bin/env bash
# A = base, B = #24531, C = reader. Y and Z skip zero-byte reads on A and B.
set -euo pipefail
server=bld/tests/server/Debug/servers.exe
src=tests/server/sockfilt.c
dest=../results/frames
cd curl
mkdir -p "$dest"

save() {
  test "$(git hash-object "$src")" = "$2"
  cmake --build bld --config Debug --parallel 5 --target testdeps
  cp "$server" "../$1.exe"
  sha256sum -c ../clients.sha256
}

git apply ../empty.patch
save Y 18fbddcddc20489af87fc4966367bb44a9756fa6
git apply ../idle-wait.patch
save Z dd7a989bca39c78b33415ace232fcbe6f276b66e
git apply -R ../idle-wait.patch
git apply -R ../empty.patch
git diff --exit-code -- "$src"
sha256sum ../{A,B,C,Y,Z}.exe | tee "$dest/binaries.sha256"
test "$(cut -c1-64 "$dest/binaries.sha256" | sort -u | wc -l)" = 5

export PATH="$PWD/bld/lib/Debug:$(cygpath -u "$VCPKG_INSTALLATION_ROOT")/installed/$ARCH-windows/Debug/bin:$PATH"
python.exe -c 'import sys; assert sys.platform == "win32"'
python.exe -u ../frames.py ../{A,B,C,Y,Z}.exe | tee "$dest/frames.csv"
awk -F, 'NR > 1 {
    total[$1,$3]++
    delayed[$1,$3]+=$4
  }
  END {
    split("A B C Y Z", v, " ")
    for(i = 1; i <= 5; i++) {
      name=v[i] ".exe"
      for(size = 0; size <= 1; size++) {
        n=total[name,size]
        late=delayed[name,size]
        printf "%s size=%d timeout=%d/%d\n", name, size, late, n
        if(n != 6 || (late && (size || v[i] !~ /^[AB]$/))) bad=1
      }
    }
    exit bad
  }' "$dest/frames.csv"

# Run the two wildcard tests with one worker, in both orders.
export CURL_TEST_MIN=2
export TFLAGS="-j1 -rf --seed=202822 --min=2 574 575"
order=BZZBZBBZ
for ((i = 0; i < 8; i++)); do
  v=${order:i:1}
  log="$dest/pair-$i-$v"
  cp "../$v.exe" "$server"
  ../jobwatch.exe 0 "$log.csv" cmake.exe --build bld --config Debug --target test-ci > "$log.raw" 2>&1 || {
    tail -50 "$log.raw"
    exit 1
  }
  cmp "../$v.exe" "$server"
  sha256sum -c ../clients.sha256
  tr -d '\r' < "$log.raw" | awk '
    /^Test suite total running time breakdown/ { keep=1 }
    /^::endgroup::/ { keep=0 }
    keep || /^(TESTDONE:|RETRIED:|JOBWATCH |STOPTOTAL |[*] (Args|Seed))/ { print }
  ' > "$log.txt"
  mv "$log.raw" "../pair-$i-$v.raw"
  echo "$i $v"
  grep -q 'TESTDONE: 2 tests out of 2 reported OK' "$log.txt"
  grep -E '^(TESTDONE:|RETRIED:|JOBWATCH |STOPTOTAL )' "$log.txt"
  find bld/tests/log -type f -name 'ftp_sock*.log' -exec awk '
    /> 0 bytes data, server => client/ { n++ }
    END { print "Empty frames in retained logs:", n+0 }
  ' {} + | tee "$log.count"
done
