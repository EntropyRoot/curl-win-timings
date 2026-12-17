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
  if cmp -s ../A.exe ../B.exe; then
    echo 'Identical binaries'
    exit 1
  fi
  file ../A.exe ../B.exe bld/src/Debug/curl.exe
  sha256sum ../A.exe ../B.exe bld/src/Debug/curl.exe
  touch ../ready
}

pair() {
  local dest="../results/$1" n variant log rc=0
  cd curl
  mkdir -p "$dest"
  export PATH="$PWD/bld/lib/Debug:$(cygpath -u "$VCPKG_INSTALLATION_ROOT")/installed/arm64-windows/Debug/bin:/c/OpenSSH-ARM64:$PATH:/c/my-stunnel/bin"
  export CURL_TEST_SSH_ENABLE_KEX=diffie-hellman-group16-sha512
  export TFLAGS='-j8 --min=1850 !498 ~3000 ~3001 ~3023 ~3024 ~SCP ~SFTP ~601 ~603 ~617 ~619 ~621 ~641 ~665 ~2004 ~3022'
  TFLAGS+=" -vc $(cygpath -u "$SYSTEMROOT/System32/curl.exe")"
  bld/src/Debug/curl.exe --disable --version
  for n in "$2" "$3"; do
    variant=${ORDER:n:1}
    log="$dest/$n-$variant"
    cp "../$variant.exe" "$server"
    cmp "../$variant.exe" "$server"
    echo "Run $n ($variant)"
    sha256sum "$server" bld/src/Debug/curl.exe > "$log.sha256"
    cat "$log.sha256"
    ../jobwatch.exe 0 "$log.csv" cmake.exe --build bld --config Debug --target test-ci > "$log.txt" 2>&1 || rc=1
    sha256sum -c "$log.sha256"
    if grep -qE 'Task info \(via|before taskkill:' "$log.txt"; then
      grep -E '^(test [0-9]+ |[^ ]+ OK \([0-9]|TESTDONE:|TESTFAIL:|RETRIED:|FAIL-IGNORED|Spent |JOBWATCH )' "$log.txt" > "$log.filtered"
      mv "$log.filtered" "$log.txt"
    fi
    grep -E '^(TEST(DONE|FAIL)|RETRIED|JOBWATCH |Spent |[*] (Args|Perl|System|Seed)|test 0(574|575) )' "$log.txt" || tail -n 20 "$log.txt"
    awk -F, 'tolower($2) == "servers.exe" { cpu += $6 + $7; n++ }
             END { printf "servers.exe CPU %.3fs (%d processes)\n", cpu, n }' "$log.csv"
    grep -q 'TESTDONE: .* tests out of .* reported OK' "$log.txt" || rc=1
  done
  return "$rc"
}

case "$1" in
  deps) deps ;;
  build) build ;;
  first) pair first 0 1 ;;
  second) pair second 2 3 ;;
  *) exit 2 ;;
esac
