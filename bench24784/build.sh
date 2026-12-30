#!/usr/bin/env bash
# Test timing experiment adapted from curl/curl .github/workflows/windows.yml at 082d2ee1.
# Copyright (C) Viktor Szakats
# SPDX-License-Identifier: curl
set -eo pipefail
cd c
options=''
cflags=' -DCURL_DEBUG_NO_WIN32_WND'
rcflags=''
ldflags=''
[[ "$(uname -s)" = *'ARM64'* ]] && MSVC_HOST='arm64' || MSVC_HOST='x64'  # x86
MSVC_ROOTD="$(cygpath --mixed --short-name "$PROGRAMFILES/Microsoft Visual Studio")"  # to avoid spaces in directory names
echo 'Installed MSVC versions:'
/usr/bin/find "$(cygpath --unix "$MSVC_ROOTD")" -mindepth 2 -maxdepth 2 -type d -name '*' || true
MSVC_EDITION='18/Enterprise/vc/tools/msvc'
echo 'Installed MSVC roots:'
/usr/bin/find "$(cygpath --unix "$MSVC_ROOTD/$MSVC_EDITION")" -mindepth 1 -maxdepth 1 -type d -name '*.*'
MSVC_ROOTU="$(/usr/bin/find "$(cygpath --unix "$MSVC_ROOTD/$MSVC_EDITION")" -mindepth 1 -maxdepth 1 -type d -name '*.*' | sort | tail -n 1)"
MSVC_ROOTW="$(cygpath --mixed "$MSVC_ROOTU")"
MSVC_ROOTU="$(cygpath --unix "$MSVC_ROOTW")"
MSVC_BINU="$MSVC_ROOTU/bin/Host$MSVC_HOST/$MATRIX_ARCH"
MSDK_ROOTW="$(cygpath --mixed --short-name "$(printenv 'ProgramFiles(x86)')/Windows Kits")/10"
MSDK_ROOTU="$(cygpath --unix "$MSDK_ROOTW")"
echo 'Installed Windows Kits:'
/usr/bin/find "$MSDK_ROOTU/lib" -mindepth 1 -maxdepth 1 -type d -name '*.*'
MSDK_VER="$(basename "$(/usr/bin/find "$MSDK_ROOTU/lib" -mindepth 1 -maxdepth 1 -type d -name '*.*' | sort | tail -n 1)")"
MSDK_LIBW="$MSDK_ROOTW/lib/$MSDK_VER"
MSDK_INCW="$MSDK_ROOTW/include/$MSDK_VER"
MSDK_BINU="$MSDK_ROOTU/bin/$MSDK_VER/$MSVC_HOST"
cflags+=' -external:W0'
cflags+=" -external:I$MSVC_ROOTW/include"
cflags+=" -external:I$MSDK_INCW/shared"
cflags+=" -external:I$MSDK_INCW/ucrt"
cflags+=" -external:I$MSDK_INCW/um"
cflags+=" -external:I$MSDK_INCW/km"
rcflags+=" -I$MSDK_INCW/shared"
rcflags+=" -I$MSDK_INCW/um"
ldflags+=" -libpath:$MSVC_ROOTW/lib/$MATRIX_ARCH"
ldflags+=" -libpath:$MSDK_LIBW/ucrt/$MATRIX_ARCH"
ldflags+=" -libpath:$MSDK_LIBW/um/$MATRIX_ARCH"
ldflags+=" -libpath:$MSDK_LIBW/km/$MATRIX_ARCH"
options+=" -DCMAKE_RC_COMPILER=$MSDK_BINU/rc.exe"
options+=" -DCMAKE_MT=$MSDK_BINU/mt.exe"
options+=" -DCMAKE_C_COMPILER=$MSVC_BINU/cl.exe"
export CMAKE_GENERATOR='Ninja Multi-Config'  # pass it via env to avoid space issues
echo "Using MSVC: ${MSVC_ROOTW}"
echo "Using Windows SDK: ${MSDK_VER}"
if [ -n "${MATRIX_INSTALL_VCPKG}" ]; then
  options+=" -DCMAKE_TOOLCHAIN_FILE=$VCPKG_INSTALLATION_ROOT/scripts/buildsystems/vcpkg.cmake"
  options+=" -DVCPKG_INSTALLED_DIR=$VCPKG_INSTALLATION_ROOT/installed"
  options+=" -DVCPKG_TARGET_TRIPLET=${MATRIX_ARCH}-${MATRIX_PLAT}"
  options+=" -DCMAKE_C_COMPILER_TARGET=${MATRIX_ARCH}-${MATRIX_PLAT}"
  options+=' -DVCPKG_APPLOCAL_DEPS=OFF'
fi
cmake -B bld ${options} \
  -DCMAKE_C_FLAGS="${cflags}" \
  -DCMAKE_RC_FLAGS="${rcflags}" \
  -DCMAKE_EXE_LINKER_FLAGS="${ldflags}" \
  -DCMAKE_SHARED_LINKER_FLAGS="${ldflags}" \
  -DCMAKE_UNITY_BUILD=ON \
  -DCURL_DROP_UNUSED=ON \
  -DCURL_WERROR=ON \
  -DLIBPSL_INCLUDE_DIR="${MINGW_PREFIX}/include" \
  -DLIBPSL_LIBRARY="${MINGW_PREFIX}/lib/libpsl.dll.a" \
  -DBUILD_SHARED_LIBS=OFF \
  ${MATRIX_CONFIG}
cmake --build bld --config Debug --parallel 5
cmake --build bld --config Debug --parallel 5 --target testdeps
PATH="$PWD/bld/lib/Debug:$(cygpath --unix "$VCPKG_INSTALLATION_ROOT")/installed/$MATRIX_ARCH-windows/Debug/bin:$PATH"
bld/src/Debug/curl.exe --disable --version
