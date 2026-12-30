@echo off
chcp 65001 >nul
setlocal

REM SouJu HarmonyOS unsigned HAP build (ASCII only, codepage-safe)
REM Priority: DEVECO_HOME env > arg1 > HARMONY_HOME > default
REM Optional: set CLEAN_BUILD=1 to wipe build cache first.
REM Optional: set BUILD_MODE=debug to keep source maps (default release, smaller hap).

set "DEVECO_ROOT=%DEVECO_HOME%"
if not defined DEVECO_ROOT if not "%~1"=="" set "DEVECO_ROOT=%~1"
if not defined DEVECO_ROOT if defined HARMONY_HOME set "DEVECO_ROOT=%HARMONY_HOME%"
if not defined DEVECO_ROOT set "DEVECO_ROOT=D:\studio\DevEco Studio"

echo [1/5] DevEco Studio: %DEVECO_ROOT%

set "JAVA_HOME=%DEVECO_ROOT%\jbr"
set "NODE_HOME=%DEVECO_ROOT%\tools\node"
set "DEVECO_SDK_HOME=%DEVECO_ROOT%\sdk"
set "OHOS_SDK_HOME=%DEVECO_ROOT%\sdk\default"
set "HVIGORW=%DEVECO_ROOT%\tools\hvigor\bin\hvigorw.bat"
set "PATH=%DEVECO_ROOT%\jbr\bin;%DEVECO_ROOT%\tools\node;%DEVECO_ROOT%\tools\ohpm\bin;%DEVECO_ROOT%\sdk\default\openharmony\toolchains;%PATH%"

echo [2/5] Checking toolchain...
for %%F in ("%DEVECO_ROOT%\jbr\bin\java.exe" "%DEVECO_ROOT%\tools\node\node.exe" "%DEVECO_ROOT%\tools\ohpm\bin\ohpm.bat" "%DEVECO_ROOT%\tools\hvigor\bin\hvigorw.bat" "%DEVECO_ROOT%\sdk\default\openharmony\toolchains\hdc.exe" "%DEVECO_ROOT%\sdk\default\sdk-pkg.json") do (
  if not exist %%F (
    echo [FAIL] Missing: %%F
    echo Please set DEVECO_HOME to the DevEco Studio install directory.
    pause
    exit /b 1
  )
)
echo       OK

cd /d "%~dp0"

set "LOG=%~dp0build-log.txt"
if exist "%LOG%" del "%LOG%"

if not defined BUILD_MODE set "BUILD_MODE=release"
echo       build mode: %BUILD_MODE%

if defined CLEAN_BUILD (
  echo [2.5/5] Clean build cache...
  call "%HVIGORW%" --mode module -p product=default clean --no-daemon >> "%LOG%" 2>&1
)

echo [3/5] Syncing project...  (log: build-log.txt)
call "%HVIGORW%" --sync --no-daemon >> "%LOG%" 2>&1
if errorlevel 1 (
  echo [FAIL] sync failed
  call :showlog
  pause
  exit /b 1
)

echo [4/5] Building unsigned HAP...  (this can take a few minutes)
call "%HVIGORW%" --mode module -p product=default -p buildMode=%BUILD_MODE% assembleHap --no-daemon >> "%LOG%" 2>&1
if errorlevel 1 (
  echo [FAIL] assembleHap failed  ^(compile error, see below^)
  call :showlog
  pause
  exit /b 1
)

set "HAP=%~dp0entry\build\default\outputs\default\entry-default-unsigned.hap"
if not exist "%HAP%" (
  echo [FAIL] unsigned HAP not generated
  call :showlog
  pause
  exit /b 1
)

REM Keep a copy outside build\, because DevEco "Clean Project" wipes outputs\.
set "DIST=%~dp0dist"
if not exist "%DIST%" mkdir "%DIST%"
set "COPY=%DIST%\SouJuYingshi-v1.59.2-unsigned.hap"
copy /Y "%HAP%" "%COPY%" >nul
if errorlevel 1 echo [WARN] could not copy to dist folder

echo [5/5] Verifying no signing material...
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\verify-no-signing.ps1" -ProjectRoot "%~dp0" >> "%LOG%" 2>&1
if errorlevel 1 (
  echo [FAIL] signing check failed
  call :showlog
  pause
  exit /b 1
)

echo.
echo DONE. Unsigned HAP:
echo   %HAP%
for %%A in ("%HAP%") do echo   built at %%~tA   size %%~zA bytes
echo.
echo Backup copy (keep this one, build\ gets wiped by Clean Project):
echo   %COPY%
echo.
echo Upload this unsigned package. Downloaders re-sign it with their own Huawei account + UDID.
echo.
echo Press any key to close...
pause >nul
exit /b 0

:showlog
echo.
echo ===== last 60 lines of build-log.txt =====
powershell -NoProfile -ExecutionPolicy Bypass -Command "if (Test-Path '%LOG%') { Get-Content -LiteralPath '%LOG%' -Tail 60 }"
echo ==========================================
echo Full log: %LOG%
echo.
echo If it says ArkTS Compiler Error, send me build-log.txt.
exit /b 0
