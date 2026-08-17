@echo off
setlocal EnableExtensions
cd /d "%~dp0"
call build-config.bat
set "CODE_ROOT=%~dp0.."

set "END=backend"
for /f %%i in ('powershell -NoProfile -Command "Get-Date -Format yyyyMMdd-HHmmss"') do set "STAMP=%%i"
set "REL=releases\%STAMP%_%END%"
mkdir "%REL%" 2>nul

echo ============================================================
echo   LifeScale build - backend jar
echo   stamp  : %STAMP%
echo   output : %~dp0%REL%
echo ============================================================
echo.

where mvn >nul 2>nul
if errorlevel 1 (
  echo [ERROR] mvn not found. Install Maven and add it to PATH.
  goto :fail
)

echo [1/2] mvn clean package -DskipTests ...
pushd "%CODE_ROOT%\backend"
call mvn -DskipTests clean package
set "RC=%ERRORLEVEL%"
popd
if not "%RC%"=="0" goto :fail

set "JAR="
for /f "delims=" %%f in ('dir /b /o-d "%CODE_ROOT%\backend\target\backend-*.jar" 2^>nul') do if not defined JAR set "JAR=%%f"
if not defined JAR (
  echo [ERROR] no backend-*.jar found under target\
  goto :fail
)

echo [2/2] collecting artifacts ...
copy /Y "%CODE_ROOT%\backend\target\%JAR%" "%REL%\backend.jar" >nul

> "%REL%\BUILD-INFO.txt" (
  echo end=%END%
  echo stamp=%STAMP%
  echo original-artifact=%JAR%
  echo build-command=mvn -DskipTests clean package
)
goto :finish

:finish
powershell -NoProfile -Command "Compress-Archive -Path '%REL%\*' -DestinationPath '%REL%.zip' -Force"
> "releases\LATEST-%END%.txt" echo %STAMP%_%END%
echo.
echo [OK] build done: %REL%
echo [OK] zip       : %REL%.zip
echo     deploy next: push-server.bat backend
if not defined LIFESCALE_NO_PAUSE pause
exit /b 0

:fail
echo.
echo [FAIL] backend build failed.
if not defined LIFESCALE_NO_PAUSE pause
exit /b 1
