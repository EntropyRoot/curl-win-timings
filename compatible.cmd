@echo off
setlocal
if "%VSROOT%"=="" for /f "usebackq tokens=*" %%i in (`"%ProgramFiles(x86)%\Microsoft Visual Studio\Installer\vswhere.exe" -latest -prerelease -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath`) do set "VSROOT=%%i"
call "%VSROOT%\VC\Auxiliary\Build\vcvarsall.bat" x64_x86 || exit /b 1
set "PATH=%PATH%;%~2\..\..\mingw64\bin;%~2"
set "MSYSTEM=MSYS"
cl.exe /nologo /W4 /O2 "%~dp0jobwatch.c" || exit /b 1
set gen=-G "Ninja Multi-Config"
if "%~3"=="vs" set gen=-G "Visual Studio 17 2022" -A Win32
cd src || exit /b 1
"%~1" %gen% -S . -B b -DCMAKE_UNITY_BUILD=ON -DCURL_WERROR=ON ^
 -DCMAKE_VS_GLOBALS=TrackFileAccess=false -DCURL_STATIC_CRT=ON ^
 -DCURL_DROP_UNUSED=ON -DCURL_USE_SCHANNEL=ON -DCURL_USE_LIBPSL=OFF ^
 -DCURL_DISABLE_HTTPSIG=OFF -DUSE_WIN32_IDN=ON ^
 -DPERL_EXECUTABLE:FILEPATH="%~2\perl.exe" || exit /b 1
"%~1" --build b --config Release --parallel 2 || exit /b 1
"%~1" --build b --config Release --parallel 2 --target testdeps || exit /b 1
set "PATH=%CD%\b\lib\Release;%PATH%"
b\src\Release\curl.exe -V || exit /b 1
copy /y b\tests\server\Release\servers.exe ..\stock.exe || exit /b 1
git apply --check "%~dp0idle-wait.patch" || exit /b 1
git apply "%~dp0idle-wait.patch" || exit /b 1
"%~1" --build b --config Release --parallel 2 --target testdeps || exit /b 1
copy /y b\tests\server\Release\servers.exe ..\wait.exe || exit /b 1
git apply -R "%~dp0idle-wait.patch" || exit /b 1
if not "%~4"=="sampled" exit /b 0
git apply --check "%~dp0grace.patch" || exit /b 1
git apply "%~dp0grace.patch" || exit /b 1
"%~1" --build b --config Release --parallel 2 --target servers || exit /b 1
copy /y b\tests\server\Release\servers.exe ..\grace.exe || exit /b 1
git apply -R "%~dp0grace.patch" || exit /b 1
