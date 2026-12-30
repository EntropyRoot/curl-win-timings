#!/usr/bin/env bash
# Adapted from curl/curl .github/workflows/windows.yml at 082d2ee1.
# Copyright (C) Viktor Szakats
# SPDX-License-Identifier: curl
set -eo pipefail
slot=$1
case "$slot" in 1|2|3|4) ;; *) exit 2 ;; esac
variant=${ORDER:$((slot-1)):1}
label="$slot$variant"
cd c
test "$(git rev-parse HEAD)" = '082d2ee122d17d9d3cd75b3ff1fedf335e8dbdbb'
test "$(git rev-parse 'HEAD^{tree}')" = '26e352b1f34292fd4d049d7977a4ef0f5687d202'
mkdir -p ../results

# Use identical LF endings for both files even if the checkout uses CRLF.
git show HEAD:tests/servers.pm > tests/servers.pm
case "$variant" in
  A) sum=f4085b11828042f760d0152f034e827da9dbd3f8165e06a1fe1364de97f3007c ;;
  B)
    git -c core.autocrlf=false apply --whitespace=error ../bench24784/pid-owner.patch
    git -c core.autocrlf=false apply --whitespace=error ../bench24784/early-port.patch
    sum=41829951cf300d89a4cb8b2a1a9bea85ba9582602cf4f921a7d865190bd3cb48 ;;
  *) exit 2 ;;
esac
echo "$sum  tests/servers.pm" | sha256sum -c -
echo "sample=$label servers.pm=$sum"
perl -Itests -c tests/servers.pm
if [ "${2:-}" = --check ]; then exit 0; fi

export TFLAGS="-j8 --min=$MIN_TESTS --seed=$PAIR_SEED !498 ~3000 ~3001 ~3023 ~3024"
if [ "$MATRIX_ARCH" = arm64 ]; then
  TFLAGS+=' ~SCP ~SFTP'
  unset CURL_TEST_SSH_KEYALGO
  export CURL_TEST_SSH_ENABLE_KEX=diffie-hellman-group16-sha512
  PATH="/c/OpenSSH-ARM64:$PATH"
fi
TFLAGS+=' ~601 ~603 ~617 ~619 ~621 ~641 ~665 ~2004 ~3022'
if [ -x /c/msys64/usr/bin/curl.exe ]; then
  TFLAGS+=' -vc /c/msys64/usr/bin/curl.exe'
fi
export PATH="$PWD/bld/lib/Debug:$(cygpath --unix "$VCPKG_INSTALLATION_ROOT")/installed/$MATRIX_ARCH-windows/Debug/bin:$PATH:/c/my-stunnel/bin"
sha256sum bld/src/Debug/curl.exe bld/tests/server/Debug/servers.exe > "../results/$label.sha256"
cat "../results/$label.sha256"
perl ../bench24784/measure.pl "$label"
sha256sum -c "../results/$label.sha256"
