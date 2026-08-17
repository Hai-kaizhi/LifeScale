@echo off
setlocal EnableExtensions
cd /d "%~dp0"
call build-config.bat
set "CODE_ROOT=%~dp0.."

set "END=admin-web"
for /f %%i in ('powershell -NoProfile -Command "Get-Date -Format yyyyMMdd-HHmmss"') do set "STAMP=%%i"
set "REL=releases\%STAMP%_%END%"
mkdir "%REL%" 2>nul

echo ============================================================
echo   LifeScale build - admin web static bundle
echo   stamp   : %STAMP%
echo   api     : %LIFESCALE_API_BASE%
echo   output  : %~dp0%REL%
echo ============================================================
echo.

where pnpm >nul 2>nul
if errorlevel 1 (
  echo [ERROR] pnpm not found. Install pnpm and add it to PATH.
  goto :fail
)

echo [1/3] pnpm install ...
pushd "%CODE_ROOT%\admin-web"
call pnpm install
set "RC=%ERRORLEVEL%"
popd
if not "%RC%"=="0" goto :fail

echo [2/3] pnpm build ^(VITE_API_BASE_URL=%LIFESCALE_API_BASE%^) ...
pushd "%CODE_ROOT%\admin-web"
set "VITE_API_BASE_URL=%LIFESCALE_API_BASE%"
call pnpm build
set "RC=%ERRORLEVEL%"
popd
if not "%RC%"=="0" goto :fail

echo [3/3] collecting artifacts ...
robocopy "%CODE_ROOT%\admin-web\dist" "%REL%\dist" /E /NFL /NDL /NJH /NJS /NP >nul
if errorlevel 8 goto :fail

> "%REL%\BUILD-INFO.txt" (
  echo end=%END%
  echo stamp=%STAMP%
  echo api-base=%LIFESCALE_API_BASE%
  echo build-command=pnpm build
)
goto :finish

:finish
powershell -NoProfile -Command "Compress-Archive -Path '%REL%\*' -DestinationPath '%REL%.zip' -Force"
> "releases\LATEST-%END%.txt" echo %STAMP%_%END%
echo.
echo [OK] build done: %REL%
echo [OK] zip       : %REL%.zip
echo     deploy next: push-server.bat admin
if not defined LIFESCALE_NO_PAUSE pause
exit /b 0

:fail
echo.
echo [FAIL] admin-web build failed.
if not defined LIFESCALE_NO_PAUSE pause
exit /b 1
