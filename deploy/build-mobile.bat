@echo off
setlocal EnableExtensions
cd /d "%~dp0"
call build-config.bat
set "CODE_ROOT=%~dp0.."

set "END=mobile"
for /f %%i in ('powershell -NoProfile -Command "Get-Date -Format yyyyMMdd-HHmmss"') do set "STAMP=%%i"
set "REL=releases\%STAMP%_%END%"
mkdir "%REL%" 2>nul

echo ============================================================
echo   LifeScale build - Android APK (release)
echo   stamp   : %STAMP%
echo   api     : %LIFESCALE_API_BASE%
echo   output  : %~dp0%REL%
echo   note    : release APK still uses debug signing (keystore TODO,
echo             see deploy docs)
echo ============================================================
echo.

where flutter >nul 2>nul
if errorlevel 1 (
  echo [ERROR] flutter not found. Install Flutter and add it to PATH.
  goto :fail
)

echo [1/2] flutter pub get ...
pushd "%CODE_ROOT%\mobile"
call flutter pub get
set "RC=%ERRORLEVEL%"
popd
if not "%RC%"=="0" goto :fail

echo [2/2] flutter build apk --release ...
pushd "%CODE_ROOT%\mobile"
call flutter build apk --release --dart-define=LIFESCALE_API_BASE=%LIFESCALE_API_BASE%
set "RC=%ERRORLEVEL%"
popd
if not "%RC%"=="0" goto :fail

copy /Y "%CODE_ROOT%\mobile\build\app\outputs\flutter-apk\app-release.apk" "%REL%\LifeScale-android.apk" >nul

> "%REL%\BUILD-INFO.txt" (
  echo end=%END%
  echo stamp=%STAMP%
  echo api-base=%LIFESCALE_API_BASE%
  echo build-command=flutter build apk --release --dart-define=LIFESCALE_API_BASE=%LIFESCALE_API_BASE%
  echo signing=debug ^(release keystore TODO^)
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
echo [FAIL] mobile build failed.
if not defined LIFESCALE_NO_PAUSE pause
exit /b 1
