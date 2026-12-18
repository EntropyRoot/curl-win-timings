#!/usr/bin/env bash
# ARM64 setup adapted from curl's .github/workflows/windows.yml
# Copyright (C) Viktor Szakats
# SPDX-License-Identifier: curl
set -euo pipefail

server=bld/tests/server/Debug/servers.exe
src=tests/server/sockfilt.c

deps() {
  uname -a
  perl -V:version
  echo "Logical processors: $NUMBER_OF_PROCESSORS"
  vcpkg x-set-installed zlib 'libssh2[core,zlib]' --triplet=arm64-windows

  local ssh=10.4.0.0p1-Preview pkg=stunnel-5.82-win64-installer.exe
  local fetch=(curl --disable -fsSL --proto '=https' --retry 3 --connect-timeout 15 --max-time 120)
  cd /c
  "${fetch[@]}" "https://github.com/PowerShell/Win32-OpenSSH/releases/download/$ssh/OpenSSH-ARM64.zip" -o ssh.zip
  echo 'd2b1928225479fec9e0c938f527fdb5ed676446cca1bbcc5af84aca1f272842e  ssh.zip' | sha256sum -c -
  unzip -q ssh.zip

  mkdir -p /c/my-stunnel
  cd /c/my-stunnel
  "${fetch[@]}" "https://www.stunnel.org/archive/5.x/$pkg" -o "$pkg"
  "${fetch[@]}" "https://www.stunnel.org/archive/5.x/$pkg.sha256" -o checksum
  grep -Eio '[[:xdigit:]]{64}' checksum | grep -Fxi "$(sha256sum "$pkg" | cut -c1-64)"
  7z x -y "$pkg" >/dev/null
  bin/tstunnel -version
}

build() {
  local vc kits sdk cc bin inc lib
  vc=$(cygpath -ms "$PROGRAMFILES/Microsoft Visual Studio")/18/Enterprise/VC/Tools/MSVC
  vc=$(cygpath -m "$(find "$(cygpath -u "$vc")" -mindepth 1 -maxdepth 1 -type d -name '*.*' | sort | tail -1)")
  kits=$(cygpath -ms "$(printenv 'ProgramFiles(x86)')/Windows Kits")/10
  sdk=$(basename "$(find "$(cygpath -u "$kits")/lib" -mindepth 1 -maxdepth 1 -type d -name '*.*' | sort | tail -1)")
  cc="$vc/bin/Hostarm64/arm64/cl.exe"
  bin="$kits/bin/$sdk/arm64"
  inc="$kits/include/$sdk"
  lib="$kits/lib/$sdk"

  local cflags="-external:W0 -external:I$vc/include"
  cflags+=" -external:I$inc/shared -external:I$inc/ucrt -external:I$inc/um -external:I$inc/km"
  local ldflags="-libpath:$vc/lib/arm64 -libpath:$lib/ucrt/arm64 -libpath:$lib/um/arm64 -libpath:$lib/km/arm64"

  # shellcheck disable=SC2086
  "$cc" -nologo -O2 $cflags jobwatch.c -link $ldflags
  "$cc" -nologo -O2 $cflags burner.c -link $ldflags
  cd curl
  test "$(git rev-parse HEAD)" = d9b618c8f8840788405efa85ce33f2828f7359b6
  test "$(git hash-object "$src")" = 945388b62fe66c1eb761e5cc637ed6a78a500bad
  export CMAKE_GENERATOR='Ninja Multi-Config'
  cmake -B bld \
    -DCMAKE_C_COMPILER="$cc" -DCMAKE_RC_COMPILER="$bin/rc.exe" -DCMAKE_MT="$bin/mt.exe" \
    -DCMAKE_C_FLAGS="-DCURL_DEBUG_NO_WIN32_WND $cflags" \
    -DCMAKE_RC_FLAGS="-I$inc/shared -I$inc/um" \
    -DCMAKE_EXE_LINKER_FLAGS="$ldflags" -DCMAKE_SHARED_LINKER_FLAGS="$ldflags" \
    -DCMAKE_TOOLCHAIN_FILE="$VCPKG_INSTALLATION_ROOT/scripts/buildsystems/vcpkg.cmake" \
    -DVCPKG_INSTALLED_DIR="$VCPKG_INSTALLATION_ROOT/installed" \
    -DVCPKG_TARGET_TRIPLET=arm64-windows -DCMAKE_C_COMPILER_TARGET=arm64-windows \
    -DVCPKG_APPLOCAL_DEPS=OFF -DCMAKE_UNITY_BUILD=ON -DCURL_DROP_UNUSED=ON \
    -DCURL_WERROR=ON -DBUILD_SHARED_LIBS=OFF -DENABLE_DEBUG=ON \
    -DLIBPSL_INCLUDE_DIR="$MINGW_PREFIX/include" -DLIBPSL_LIBRARY="$MINGW_PREFIX/lib/libpsl.dll.a" \
    -DCURL_USE_SCHANNEL=ON -DUSE_WIN32_IDN=ON -DENABLE_UNICODE=ON -DUSE_SSLS_EXPORT=ON

  local make=(cmake --build bld --config Debug --parallel 5)
  "${make[@]}"
  "${make[@]}" --target testdeps
  cp "$server" ../A.exe
  # Give it a millisecond. Literally.
  git apply ../idle-wait.patch
  # Check the result against the sockfilt.c blob from curl/curl#24531.
  test "$(git hash-object "$src")" = 8db53b16dc6f7cd85e2d3225dcfb8ff8fa623627
  "${make[@]}" --target testdeps
  cp "$server" ../B.exe
  git apply -R ../idle-wait.patch
  git diff --exit-code -- "$src"
  # Same wait, but a millisecond that is actually one.
  git apply ../hires-wait.patch
  test "$(git hash-object "$src")" = 03c77a125995fbb01449ccca3ce449ac96c384d2
  "${make[@]}" --target testdeps
  cp "$server" ../C.exe
  git apply -R ../hires-wait.patch
  git diff --exit-code -- "$src"
  git apply ../stop-times.patch
  git apply ../kill-trace.patch
  local x y
  for x in A B C; do
    for y in A B C; do
      if [[ $x < $y ]] && cmp -s "../$x.exe" "../$y.exe"; then
        echo "Identical binaries: $x $y"
        exit 1
      fi
    done
  done
  file ../A.exe ../B.exe ../C.exe bld/src/Debug/curl.exe
  sha256sum ../A.exe ../B.exe ../C.exe bld/src/Debug/curl.exe
  touch ../ready
}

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
  local mode=$1 order=$2 n variant exe burner log flags expected
  case "$mode" in
    http)  expected=984 ;;
    mixed) expected=1228 ;;
    full)  expected=1850 ;;
    *) exit 2 ;;
  esac
  if [[ $mode == full ]]; then
    flags='!498 ~3000 ~3001 ~3023 ~3024 ~SCP ~SFTP ~601 ~603 ~617 ~619 ~621 ~641 ~665 ~2004 ~3022'
  else
    flags=$(cases "$mode")
  fi
  export TFLAGS="-j8 -rf --seed=202822 --min=$expected -vc $(cygpath -u "$SYSTEMROOT/System32/curl.exe") $flags"
  for ((n = 0; n < ${#order}; n++)); do
    variant=${order:n:1}
    log="$dest/$mode-$n-$variant"
    # D and E run B with the cores kept busy outside the measured job,
    # at normal and at idle priority.
    exe=$variant burner=
    unset TLS_NORMAL TLS_IDLE_SIG
    case "$variant" in
      S) exe=B; export TLS_IDLE_SIG=1 ;;
      N) exe=B; export TLS_NORMAL=1 ;;
      D) exe=B burner=normal ;;
      E) exe=B burner=idle ;;
    esac
    cp "../$exe.exe" "$server"
    cmp "../$exe.exe" "$server"
    echo "$mode $n ($variant)"
    sha256sum "$server" bld/src/Debug/curl.exe > "$log.sha256"
    cat "$log.sha256"
    if [[ -n $burner ]]; then
      rm -f ../burner.stop
      ../burner.exe "$NUMBER_OF_PROCESSORS" "$burner" "$(cygpath -aw ../burner.stop)" > "$log.burner" &
      burner=$!
    fi
    # One trace file per Perl process, merged after the run.
    TLS_THREADS=$(cygpath -am "$log.threads") \
    CURL_KILLTRACE=$(cygpath -am "$log.kill") \
    ../jobwatch.exe 0 "$log.csv" cmake.exe --build bld --config Debug --target test-ci > "$log.raw" 2>&1 || rc=1
    cat /dev/null "$log.kill".* 2>/dev/null | sort -n > "$log.kill" || true
    rm -f "$log.kill".*
    echo "kill trace: $(wc -l < "$log.kill") lines"
    if [[ -n $burner ]]; then
      touch ../burner.stop
      wait "$burner" || rc=1
      cat "$log.burner"
      grep -q '^BURNER ' "$log.burner" || rc=1
    fi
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

compare() {
  local dest="../results/$1" rc=0 other=http ab=$ORDER ba
  cd curl
  mkdir -p "$dest"
  export PATH="$PWD/bld/lib/Debug:$(cygpath -u "$VCPKG_INSTALLATION_ROOT")/installed/arm64-windows/Debug/bin:/c/OpenSSH-ARM64:$PATH:/c/my-stunnel/bin"
  export CURL_TEST_SSH_ENABLE_KEX=diffie-hellman-group16-sha512
  bld/src/Debug/curl.exe --disable --version
  [[ ${FIRST:-http} == http ]] && other=mixed
  ba=${ORDER:1:1}${ORDER:0:1}
  case "$1" in
    first)  pair "$FIRST" "$ab"; pair "$other" "$ba" ;;
    second) pair "$FIRST" "$ba"; pair "$other" "$ab" ;;
    full)   pair full "$ab" ;;
  esac
  return "$rc"
}

case "$1" in
  deps) deps ;;
  build) build ;;
  first|second|full) compare "$1" ;;
  *) exit 2 ;;
esac
