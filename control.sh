#!/usr/bin/env bash
# Windows setup adapted from curl's .github/workflows/windows.yml
# Copyright (C) Viktor Szakats
# SPDX-License-Identifier: curl
set -euo pipefail

server=bld/tests/server/Debug/servers.exe
clients=(bld/src/Debug/curl.exe bld/tests/libtest/Debug/libtests.exe)
case "$ARCH" in
  arm64) ssh_arch=ARM64 ;;
  x64) ssh_arch=Win64 ;;
  *) exit 2 ;;
esac

compare() {
  local dest=../results/full rc=0 mode=full n variant log flags slot
  cd curl
  mkdir -p "$dest"
  export PATH="$PWD/bld/lib/Debug:$(cygpath -u "$VCPKG_INSTALLATION_ROOT")/installed/$ARCH-windows/Debug/bin:/c/OpenSSH-$ssh_arch:$PATH:/c/my-stunnel/bin"
  export CURL_TEST_SSH_ENABLE_KEX=diffie-hellman-group16-sha512
  bld/src/Debug/curl.exe --disable --version
  flags='!498 ~3000 ~3001 ~3023 ~3024 ~SCP ~SFTP ~601 ~603 ~617 ~619 ~621 ~641 ~665 ~2004 ~3022'
  export TFLAGS="-j8 -rf --seed=202822 --min=1850 -vc $(cygpath -u "$SYSTEMROOT/System32/curl.exe") $flags"
  for n in 0 1 2 3 4; do
    slot=${ORDER:n:1}
    log="$dest/$mode-$n-$slot"
    case "$slot" in
      A|P) variant=A ;;
      B|Q) variant=B ;;
      *) return 2 ;;
    esac
    cp "../$variant.exe" "$server"
    cmp "../$variant.exe" "$server"
    echo "$mode $n ($slot using $variant)"
    sha256sum -c ../clients.sha256
    sha256sum "$server" "${clients[@]}" > "$log.sha256"
    cat "$log.sha256"
    powershell.exe -NoProfile -File ../control.ps1 reference "$log"
    case "$slot" in
      P|Q)
        powershell.exe -NoProfile -File ../scan.ps1 begin "$log"
        CPU_LOG="$log.cpu" ../jobwatch.exe 0 "$log.csv" cmake.exe --build bld --config Debug --target test-ci > "$log.raw" 2>&1 || rc=1
        powershell.exe -NoProfile -File ../scan.ps1 end "$log"
        ;;
      A|B)
        powershell.exe -NoProfile -File ../control.ps1 begin "$log"
        ../jobwatch.exe 0 "$log.csv" cmake.exe --build bld --config Debug --target test-ci > "$log.raw" 2>&1 || rc=1
        powershell.exe -NoProfile -File ../control.ps1 end "$log"
        ;;
    esac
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
    python.exe ../control.py "$log" || rc=1
  done
  return "$rc"
}

compare
