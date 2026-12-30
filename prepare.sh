#!/usr/bin/env bash
# MSVC toolchain settings from curl/curl 894d5fa9, .github/workflows/windows.yml
# Copyright (C) Viktor Szakats
# SPDX-License-Identifier: curl
set -e
if [ "$TOOLCHAIN" = msvc ]; then
  MATRIX_ARCH=x64
  MATRIX_CONFIG='-DENABLE_DEBUG=ON -DCURL_USE_OPENSSL=ON -DUSE_NGTCP2=ON -DOPENSSL_INCLUDE_DIR=/ucrt64/include -DSSL_EAY_DEBUG=/ucrt64/lib/libssl.dll.a -DSSL_EAY_RELEASE=/ucrt64/lib/libssl.dll.a -DLIB_EAY_DEBUG=/ucrt64/lib/libcrypto.dll.a -DLIB_EAY_RELEASE=/ucrt64/lib/libcrypto.dll.a -DUSE_WIN32_IDN=ON -DUSE_SSLS_EXPORT=ON -DBROTLI_INCLUDE_DIR=/ucrt64/include -DBROTLICOMMON_LIBRARY=/ucrt64/lib/libbrotlicommon.dll.a -DBROTLIDEC_LIBRARY=/ucrt64/lib/libbrotlidec.dll.a -DZSTD_INCLUDE_DIR=/ucrt64/include -DZSTD_LIBRARY=/ucrt64/lib/libzstd.dll.a -DLIBSSH2_INCLUDE_DIR=/ucrt64/include -DLIBSSH2_LIBRARY=/ucrt64/lib/libssh2.dll.a -DNGHTTP2_INCLUDE_DIR=/ucrt64/include -DNGHTTP2_LIBRARY=/ucrt64/lib/libnghttp2.dll.a -DNGHTTP3_INCLUDE_DIR=/ucrt64/include -DNGHTTP3_LIBRARY=/ucrt64/lib/libnghttp3.dll.a -DNGTCP2_INCLUDE_DIR=/ucrt64/include -DNGTCP2_LIBRARY=/ucrt64/lib/libngtcp2.dll.a -DNGTCP2_CRYPTO_OSSL_LIBRARY=/ucrt64/lib/libngtcp2_crypto_ossl.dll.a -DCURL_CA_NATIVE=ON -DUSE_PROXY_HTTP3=ON'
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
  cmake -B "bld" ${options} \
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
  PATH="$PWD/bld/lib/Debug:$PATH" bld/src/Debug/curl.exe --disable --version
else
  export CC='clang --driver-mode=gcc' LDFLAGS=-s MAKEFLAGS='-j 5'
  cmake -B bld -G Ninja -DCMAKE_INSTALL_PREFIX="$HOME"/curl-install \
    -DCMAKE_C_FLAGS=' -DCURL_DEBUG_NO_WIN32_WND' -DCMAKE_BUILD_TYPE=Debug \
    -DCMAKE_UNITY_BUILD=ON -DCMAKE_UNITY_BUILD_BATCH_SIZE=30 \
    -DCURL_WERROR=ON -DENABLE_DEBUG=ON -DBUILD_SHARED_LIBS=OFF \
    -DCURL_USE_GNUTLS=ON -DUSE_NGTCP2=ON -DCURL_USE_LIBSSH2=OFF -DCURL_USE_LIBSSH=ON
  cmake --build bld --parallel 5
  cmake --build bld --parallel 5 --target testdeps
  bld/src/curl.exe --disable --version
fi
