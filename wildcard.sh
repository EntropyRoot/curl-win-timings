#!/usr/bin/env bash
# Keep the server binary fixed at curl/curl#24531. Only change ftpserver.pl.
set -euo pipefail
cd curl
dest=../results/wildcard
ftpd=tests/ftpserver.pl
server=bld/tests/server/Debug/servers.exe
mkdir -p "$dest"
export PATH="$PWD/bld/lib/Debug:$(cygpath -u "$VCPKG_INSTALLATION_ROOT")/installed/$ARCH-windows/Debug/bin:$PATH"
cp ../B.exe "$server"
sha256sum "$server" bld/src/Debug/curl.exe bld/tests/libtest/Debug/libtests.exe > "$dest/binaries.sha256"
cp "$ftpd" ../comma.pl
git apply ../order.patch
cp "$ftpd" ../separate.pl

use_script() {
  cp "../$1.pl" "$ftpd"
  local blob
  blob=$(git hash-object "$ftpd")
  case "$1" in
    comma) test "$blob" = 3627b0fccf8e3db558f59c59479fefc6860bc8ac ;;
    separate) test "$blob" = 0028e91a151386211c8884238d3dc250d277a50d ;;
  esac
  echo "$1 $blob"
}

for version in comma separate; do
  use_script "$version"
  perl -Itests -MO=Deparse,-p tests/ftpserver.pl |
    grep -F -e '($size bytes).\r\n' -e 'senddata($content[1])' | tee "$dest/$version.txt"
done

run() {
  local which=$1 n=$2 version=$3 expected=$4 log
  log="$dest/$which-$n-$version"
  use_script "$version"
  export CURL_TEST_MIN="$expected"
  ../jobwatch.exe 0 "$log.csv" cmake.exe --build bld --config Debug --target test-ci > "$log.raw" 2>&1 || {
    tail -50 "$log.raw"
    exit 1
  }
  sha256sum -c "$dest/binaries.sha256"
  cmp "../$version.pl" "$ftpd"
  tr -d '\r' < "$log.raw" | awk '
    /^Test suite total running time breakdown/ { keep=1 }
    /^::endgroup::/ { keep=0 }
    keep || /^(test [0-9]+ |TESTDONE:|RETRIED:|JOBWATCH |STOPTOTAL |[*] (Args|Seed))/ { print }
  ' > "$log.txt"
  mv "$log.raw" "../$which-$n-$version.raw"
  grep -E '^(TESTDONE:|RETRIED:|JOBWATCH |STOPTOTAL )' "$log.txt"
  grep -q "TESTDONE: $expected tests out of $expected reported OK" "$log.txt"
  if [[ $which == pair ]]; then
    for side in ctrl data; do
      find bld/tests/log -type f -name "ftp_sock$side.log" -exec awk -v side="$side" '
        /> 0 bytes data, server => client/ { empty++ }
        /Received DATA .on stdin./ { frames++ }
        /150 Binary data connection for / { retr++ }
        END { printf "%s empty=%d frames=%d retr=%d\n", side, empty, frames, retr }
      ' {} + | tee "$log.$side"
    done
    grep -q 'retr=18$' "$log.ctrl"
    grep -q 'empty=3 ' "$log.data"
    if [[ $version == comma ]]; then
      grep -q 'empty=18 ' "$log.ctrl"
    else
      grep -q 'empty=0 ' "$log.ctrl"
    fi
  fi
}

export TFLAGS="-j1 -rf --seed=202822 --min=2 574 575"
run pair 0 comma 2
run pair 1 separate 2
run pair 2 separate 2
run pair 3 comma 2

ids=$(awk '$1 == "ftp" { for(i = 2; i <= NF; i++) printf "%s ", $i }' ../arm64-cases.txt)
export TFLAGS="-j8 -rf --seed=202822 --min=244 $ids"
if [[ $ARCH == arm64 ]]; then
  run ftp 0 comma 244
  run ftp 1 separate 244
else
  run ftp 0 separate 244
  run ftp 1 comma 244
fi
