@echo off
setlocal EnableExtensions
cd /d "%~dp0"
call build-config.bat
set "CODE_ROOT=%~dp0.."

set "END=desktop"
for /f %%i in ('powershell -NoProfile -Command "Get-Date -Format yyyyMMdd-HHmmss"') do set "STAMP=%%i"
set "REL=releases\%STAMP%_%END%"
mkdir "%REL%" 2>nul

echo ============================================================
echo   LifeScale build - desktop installer (Windows NSIS)
echo   stamp   : %STAMP%
echo   api     : %LIFESCALE_API_BASE%
echo   output  : %~dp0%REL%
echo   note    : Rust compile takes a while (10+ min first time)
echo ============================================================
echo.

where pnpm >nul 2>nul
if errorlevel 1 (
  echo [ERROR] pnpm not found. Install pnpm and add it to PATH.
  goto :fail
)

echo [1/2] pnpm install ...
pushd "%CODE_ROOT%\desktop"
call pnpm install
set "RC=%ERRORLEVEL%"
popd
if not "%RC%"=="0" goto :fail

REM tauri-winres needs the Windows SDK rc.exe to embed the app icon into the exe.
REM It is usually on PATH; if installed elsewhere, set LIFESCALE_WIN_SDK_BIN to the
REM bin folder containing rc.exe (e.g. "...\Windows Kits\10\bin\<ver>\x64").
set "RC_DIR="
if defined LIFESCALE_WIN_SDK_BIN if exist "%LIFESCALE_WIN_SDK_BIN%\rc.exe" set "RC_DIR=%LIFESCALE_WIN_SDK_BIN%"
if not defined RC_DIR for /f "delims=" %%v in ('dir /b /o-n "%ProgramFiles(x86)%\Windows Kits\10\bin" 2^>nul') do if not defined RC_DIR if exist "%ProgramFiles(x86)%\Windows Kits\10\bin\%%v\x64\rc.exe" set "RC_DIR=%ProgramFiles(x86)%\Windows Kits\10\bin\%%v\x64"
if defined RC_DIR (
  set "PATH=%RC_DIR%;%PATH%"
  set "RC=%RC_DIR%\rc.exe"
)
if not defined RC_DIR echo [WARN] rc.exe not found, icon embed may fail

echo [2/2] pnpm tauri build ^(VITE_LIFESCALE_API_BASE=%LIFESCALE_API_BASE%^) ...
pushd "%CODE_ROOT%\desktop"
set "VITE_LIFESCALE_API_BASE=%LIFESCALE_API_BASE%"
call pnpm tauri build
set "RC=%ERRORLEVEL%"
popd
if not "%RC%"=="0" goto :fail

copy /Y "%CODE_ROOT%\desktop\src-tauri\target\release\bundle\nsis\*.exe" "%REL%\" >nul

> "%REL%\BUILD-INFO.txt" (
  echo end=%END%
  echo stamp=%STAMP%
  echo api-base=%LIFESCALE_API_BASE%
  echo build-command=pnpm tauri build
)
goto :finish

:finish
powershell -NoProfile -Command "Compress-Archive -Path '%REL%\*' -DestinationPath '%REL%.zip' -Force"
> "releases\LATEST-%END%.txt" echo %STAMP%_%END%
echo.
echo [OK] build done: %REL%
echo [OK] zip       : %REL%.zip
if not defined LIFESCALE_NO_PAUSE pause
exit /b 0

:fail
echo.
echo [FAIL] desktop build failed.
if not defined LIFESCALE_NO_PAUSE pause
exit /b 1
