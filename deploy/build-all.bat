@echo off
setlocal EnableExtensions EnableDelayedExpansion
cd /d "%~dp0"

REM Build all ends: backend + admin-web + desktop + mobile
REM A failed end does not stop the rest; summary at the end.
set "LIFESCALE_NO_PAUSE=1"
set /a FAIL_COUNT=0
set "FAILED_LIST="

for %%e in (backend admin-web desktop mobile) do (
  echo.
  echo ============================================================
  echo   build %%e
  echo ============================================================
  call build-%%e.bat
  if errorlevel 1 (
    set /a FAIL_COUNT+=1
    set "FAILED_LIST=!FAILED_LIST! %%e"
  )
)

echo.
echo ============================================================
if %FAIL_COUNT%==0 (
  echo   [OK] all 4 ends built, see releases\ directory.
) else (
  echo   [WARN] %FAIL_COUNT% end(s) failed:%FAILED_LIST%
)
echo ============================================================
pause
exit /b %FAIL_COUNT%
