@echo off
setlocal
for /f "usebackq tokens=*" %%i in (`"%ProgramFiles(x86)%\Microsoft Visual Studio\Installer\vswhere.exe" -latest -prerelease -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath`) do set "VSROOT=%%i"
call "%VSROOT%\VC\Auxiliary\Build\vcvarsall.bat" x64_x86 || exit /b 1
set "PATH=%PATH%;C:\Program Files\Git\usr\bin"
cl.exe /nologo /W4 /O2 "%~dp0jobwatch.c" || exit /b 1
if "%~1"=="signals" (
  cl.exe /nologo /W4 /O2 "%~dp0yieldprobe.c" || exit /b 1
)
cd src || exit /b 1
cmake -G Ninja -S . -B b -DCMAKE_BUILD_TYPE=Release -DCMAKE_UNITY_BUILD=ON ^
 -DCURL_DISABLE_HTTPSIG=OFF -DCURL_DROP_UNUSED=ON -DCURL_STATIC_CRT=ON ^
 -DCURL_USE_LIBPSL=OFF -DCURL_USE_SCHANNEL=ON -DUSE_WIN32_IDN=ON ^
 -DCURL_WERROR=ON -DBUILD_SHARED_LIBS=ON ^
 -DPERL_EXECUTABLE:FILEPATH="C:/Program Files/Git/usr/bin/perl.exe" || exit /b 1
cmake --build b --parallel 2 || exit /b 1
cmake --build b --parallel 2 --target testdeps || exit /b 1
set "PATH=%CD%\b\lib;%PATH%"
b\src\curl.exe -V || exit /b 1
if "%~2"=="" exit /b 0
copy /y b\tests\server\servers.exe ..\stock.exe || exit /b 1
git apply --check "%~dp0%~2" || exit /b 1
git apply "%~dp0%~2" || exit /b 1
cmake --build b --parallel 2 --target testdeps || exit /b 1
copy /y b\tests\server\servers.exe ..\wait.exe || exit /b 1
git apply -R "%~dp0%~2" || exit /b 1
