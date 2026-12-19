#!/usr/bin/env bash
# Windows setup adapted from curl's .github/workflows/windows.yml
# Copyright (C) Viktor Szakats
# SPDX-License-Identifier: curl
set -euo pipefail

server=bld/tests/server/Debug/servers.exe
src=tests/server/sockfilt.c
clients=(bld/src/Debug/curl.exe bld/tests/libtest/Debug/libtests.exe)
case "$ARCH" in
  arm64) ssh_arch=ARM64
         ssh_sha=d2b1928225479fec9e0c938f527fdb5ed676446cca1bbcc5af84aca1f272842e ;;
  x64)   ssh_arch=Win64
         ssh_sha=b67ff8becd203502190ec42ac7787c24c2cd3325ed7700485fe7a1c83d2a7957 ;;
  *) exit 2 ;;
esac

deps() {
  uname -a
  perl -V:version
  echo "Logical processors: $NUMBER_OF_PROCESSORS"
  vcpkg x-set-installed zlib 'libssh2[core,zlib]' --triplet=$ARCH-windows

  local ssh=10.4.0.0p1-Preview pkg=stunnel-5.82-win64-installer.exe
  local fetch=(curl --disable -fsSL --proto '=https' --retry 3 --connect-timeout 15 --max-time 120)
  cd /c
  "${fetch[@]}" "https://github.com/PowerShell/Win32-OpenSSH/releases/download/$ssh/OpenSSH-$ssh_arch.zip" -o ssh.zip
  echo "$ssh_sha  ssh.zip" | sha256sum -c -
  unzip -q ssh.zip

  mkdir -p /c/my-stunnel
  cd /c/my-stunnel
  "${fetch[@]}" "https://www.stunnel.org/archive/5.x/$pkg" -o "$pkg"
  "${fetch[@]}" "https://www.stunnel.org/archive/5.x/$pkg.sha256" -o checksum
  grep -Eio '[[:xdigit:]]{64}' checksum | grep -Fxi "$(sha256sum "$pkg" | cut -c1-64)"
  7z x -y "$pkg" >/dev/null
  bin/tstunnel -version
}

build_variant() {
  git apply "../$1.patch"
  test "$(git hash-object "$src")" = "$3"
  cmake --build bld --config Debug --parallel 5 --target testdeps
  cp "$server" "../$2.exe"
  git apply -R "../$1.patch"
}

build() {
  local vc kits sdk cc bin inc lib
  local vswhere vs
  vswhere="$(cygpath -u "$(printenv 'ProgramFiles(x86)')")/Microsoft Visual Studio/Installer/vswhere.exe"
  vs=$("$vswhere" -latest -products '*' -property installationPath | tr -d '\r')
  vc=$(cygpath -ms "$vs")/VC/Tools/MSVC
  vc=$(cygpath -m "$(find "$(cygpath -u "$vc")" -mindepth 1 -maxdepth 1 -type d -name '*.*' | sort | tail -1)")
  kits=$(cygpath -ms "$(printenv 'ProgramFiles(x86)')/Windows Kits")/10
  sdk=$(basename "$(find "$(cygpath -u "$kits")/lib" -mindepth 1 -maxdepth 1 -type d -name '*.*' | sort | tail -1)")
  cc="$vc/bin/Host$ARCH/$ARCH/cl.exe"
  bin="$kits/bin/$sdk/$ARCH"
  inc="$kits/include/$sdk"
  lib="$kits/lib/$sdk"

  local cflags="-external:W0 -external:I$vc/include"
  cflags+=" -external:I$inc/shared -external:I$inc/ucrt -external:I$inc/um -external:I$inc/km"
  local ldflags="-libpath:$vc/lib/$ARCH -libpath:$lib/ucrt/$ARCH -libpath:$lib/um/$ARCH -libpath:$lib/km/$ARCH"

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
    -DVCPKG_TARGET_TRIPLET=$ARCH-windows -DCMAKE_C_COMPILER_TARGET=$ARCH-windows \
    -DVCPKG_APPLOCAL_DEPS=OFF -DCMAKE_UNITY_BUILD=ON -DCURL_DROP_UNUSED=ON \
    -DCURL_WERROR=ON -DBUILD_SHARED_LIBS=OFF -DENABLE_DEBUG=ON \
    -DLIBPSL_INCLUDE_DIR="$MINGW_PREFIX/include" -DLIBPSL_LIBRARY="$MINGW_PREFIX/lib/libpsl.dll.a" \
    -DCURL_USE_SCHANNEL=ON -DUSE_WIN32_IDN=ON -DENABLE_UNICODE=ON -DUSE_SSLS_EXPORT=ON

  local make=(cmake --build bld --config Debug --parallel 5)
  "${make[@]}"
  "${make[@]}" --target testdeps
  cp "$server" ../A.exe
  sha256sum "${clients[@]}" > ../clients.sha256
  git apply ../idle-wait.patch
  # Check the result against the sockfilt.c blob from curl/curl#24531.
  test "$(git hash-object "$src")" = 8db53b16dc6f7cd85e2d3225dcfb8ff8fa623627
  "${make[@]}" --target testdeps
  cp "$server" ../B.exe
  # All follow-ups apply on top of B.
  local versions
  if [[ $ORDER == *A* ]]; then
    versions=(../A.exe ../B.exe ../C.exe)
    build_variant reader C 80db8be58cdd1e4ea48ddddddfcf0ce3a5011549
  else
    versions=(../B.exe ../E.exe ../L.exe)
    build_variant signal-once E 5c0cfd8a2cd2c3bbecf8262e88711f9b0e39d107
    build_variant shorter-log L fbd03b2618799c7ca3cd040420089443b2d80027
  fi
  sha256sum -c ../clients.sha256
  git apply -R ../idle-wait.patch
  git diff --exit-code -- "$src"
  git apply ../stop-times.patch
  if [[ $(sha256sum "${versions[@]}" | cut -c1-64 | sort -u | wc -l) != 3 ]]; then
    echo 'Identical binaries'
    exit 1
  fi
  file "${versions[@]}" "${clients[@]}"
  sha256sum "${versions[@]}" "${clients[@]}"
  touch ../ready
}

# Count successful peeks for the same 32 commands and QUIT. No timing here.
probe() {
  local v log
  for v in B E L; do
    log="../results/full/probe-$v"
    { printf 'PING\n%.0s' {1..32}; printf 'QUIT\n'; } |
      "../$v.exe" sockfilt --bindonly --ipv4 --port 0 --pidfile probe.pid \
        --logfile "$log.log" > "$log.out"
    test "$(tr -d '\r' < "$log.out" | grep -cx PONG)" = 32
    awk -v v="$v" '
      /PeekNamedPipe len:/ { peek++ }
      /data available, PIPE:/ { announced++ }
      /Received (PING|QUIT) \(on stdin\)/ { commands++ }
      END {
        printf "%s commands=%d peeks=%d announced=%d\n", v, commands, peek, announced
        if(commands != 33 || peek < commands) exit 1
      }' "$log.log" || return 1
  done
}

compare() {
  local dest=../results/full rc=0 mode n variant log flags
  cd curl
  mkdir -p "$dest"
  export PATH="$PWD/bld/lib/Debug:$(cygpath -u "$VCPKG_INSTALLATION_ROOT")/installed/$ARCH-windows/Debug/bin:/c/OpenSSH-$ssh_arch:$PATH:/c/my-stunnel/bin"
  export CURL_TEST_SSH_ENABLE_KEX=diffie-hellman-group16-sha512
  bld/src/Debug/curl.exe --disable --version
  flags='!498 ~3000 ~3001 ~3023 ~3024 ~SCP ~SFTP ~601 ~603 ~617 ~619 ~621 ~641 ~665 ~2004 ~3022'
  for mode in full serial; do
    if [[ $mode == full ]]; then
      export TFLAGS="-j8 -rf --seed=202822 --min=1850 -vc $(cygpath -u "$SYSTEMROOT/System32/curl.exe") $flags"
    else
      export CURL_TEST_MIN=2
      export TFLAGS="-j1 -rf --seed=202822 --min=2 574 575"
    fi
    for n in 0 1 2; do
      variant=${ORDER:n:1}
      log="$dest/$mode-$n-$variant"
      cp "../$variant.exe" "$server"
      cmp "../$variant.exe" "$server"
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
      if [[ $mode == full ]]; then
        awk -v mode="$mode" -f ../arm64-times.awk ../arm64-cases.txt "$log.txt" || rc=1
      else
        grep -q 'TESTDONE: 2 tests out of 2 reported OK' "$log.txt" || rc=1
      fi
      awk -F, 'tolower($2) == "servers.exe" { cpu += $6 + $7; n++ }
               END { printf "servers.exe CPU %.3fs (%d processes)\n", cpu, n }' "$log.csv"
    done
  done
  if [[ $ORDER == *E* ]]; then
    probe
  fi
  return "$rc"
}

case "$1" in
  deps) deps ;;
  build) build ;;
  full) compare ;;
  *) exit 2 ;;
esac
