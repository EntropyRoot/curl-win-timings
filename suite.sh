#!/usr/bin/env bash
# Same test-ci targets, exclusions and verification clients as curl/curl 894d5fa9.
# SPDX-License-Identifier: curl
set -e
cd "$1"
export TFLAGS='-j8'
if [ "$TOOLCHAIN" = msvc ]; then
  TFLAGS+=' --min=1860 --seed=257416'
else
  TFLAGS+=' --seed=223260'
fi
TFLAGS+=' !498 ~3000 ~3001 ~3023 ~3024 ~601 ~603 ~617 ~619 ~621 ~641 ~665 ~2004 ~3022'
if [ "$TOOLCHAIN" = msvc ]; then
  TFLAGS+=' -vc /c/msys64/usr/bin/curl.exe'
  PATH="$PWD/bld/lib/Debug:$(cygpath --unix "$VCPKG_INSTALLATION_ROOT")/installed/x64-windows/Debug/bin:$PATH:/c/my-stunnel/bin"
  set -- cmake --build bld --config Debug --target test-ci
else
  export CURL_TEST_SSH_DISABLE_KEX=mlkem768x25519-sha256
  TFLAGS+=" -vc $(cygpath "$SYSTEMROOT/System32/curl.exe")"
  PATH="$PWD/bld/lib:/c/OpenSSH-Win64:$PATH:/c/my-stunnel/bin"
  set -- cmake --build bld --verbose --target test-ci
fi
export PATH
"$(cygpath -u "$PROBE_PYTHON")" -u ../observe.py "$@"
