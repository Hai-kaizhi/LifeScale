@echo off
setlocal EnableExtensions
cd /d "%~dp0"
call build-config.bat

set "TARGET=%~1"
if "%TARGET%"=="" set "TARGET=all"
set "HOST=%LIFESCALE_SSH_HOST%"

echo ============================================================
echo   LifeScale push and deploy - target: %TARGET%
echo   server : %HOST% (~/.ssh/config)
echo ============================================================
echo.

ssh -o BatchMode=yes %HOST% "echo ok" >nul 2>nul
if errorlevel 1 (
  echo [ERROR] cannot SSH to %HOST%, check ~/.ssh/config
  goto :fail
)

if /I "%TARGET%"=="backend" goto :do_backend
if /I "%TARGET%"=="admin" goto :do_admin
if /I "%TARGET%"=="all" goto :do_backend
echo Usage: push-server.bat [backend^|admin^|all]
goto :fail

REM ---------------- backend: jar + compose files ----------------
:do_backend
call :read_latest backend || goto :fail
if not exist "releases\%LATEST%\lifescale-backend.jar" (
  echo [ERROR] releases\%LATEST%\lifescale-backend.jar missing, run build-backend.bat first
  goto :fail
)
echo [1/3] uploading jar and compose files ...
ssh %HOST% "mkdir -p ~/lifescale-incoming/backend"
if errorlevel 1 goto :fail
scp -q server\docker-compose.server.yml %HOST%:lifescale-incoming/ || goto :fail
scp -q server\Dockerfile.backend %HOST%:lifescale-incoming/backend/Dockerfile || goto :fail
scp -q server\deploy.sh %HOST%:lifescale-incoming/ || goto :fail
scp -q "releases\%LATEST%\lifescale-backend.jar" %HOST%:lifescale-incoming/backend/ || goto :fail

echo [2/3] placing files into /opt/lifescale ...
ssh %HOST% "sudo mkdir -p /opt/lifescale/backend /opt/lifescale/incoming && sudo cp ~/lifescale-incoming/docker-compose.server.yml /opt/lifescale/ && sudo cp ~/lifescale-incoming/deploy.sh /opt/lifescale/deploy.sh && sudo chmod +x /opt/lifescale/deploy.sh && sudo cp ~/lifescale-incoming/backend/Dockerfile ~/lifescale-incoming/backend/lifescale-backend.jar /opt/lifescale/backend/ && rm -rf ~/lifescale-incoming"
if errorlevel 1 goto :fail

echo [3/3] deploying backend on server ...
ssh %HOST% "sudo test -f /opt/lifescale/.env"
if errorlevel 1 (
  echo [HINT] /opt/lifescale/.env missing on server. Create it first
  echo        see deploy\docs - step 3 of first-time setup.
  goto :fail
)
ssh %HOST% "sudo /opt/lifescale/deploy.sh vhost && sudo /opt/lifescale/deploy.sh backend"
if errorlevel 1 goto :fail
if /I not "%TARGET%"=="all" goto :ok
goto :do_admin

REM ---------------- admin: static bundle ----------------
:do_admin
call :read_latest admin-web || goto :fail
if not exist "releases\%LATEST%\dist" (
  echo [ERROR] releases\%LATEST%\dist missing, run build-admin-web.bat first
  goto :fail
)
echo [1/3] zipping dist ...
if exist "releases\admin-dist-tmp.zip" del /q "releases\admin-dist-tmp.zip"
REM Windows bsdtar makes a standard zip with forward-slash paths (GNU tar cannot do -a zip)
"%SystemRoot%\System32\tar.exe" -a -c -f "releases\admin-dist-tmp.zip" -C "releases\%LATEST%" dist
if errorlevel 1 goto :fail

echo [2/3] uploading ...
ssh %HOST% "mkdir -p ~/lifescale-incoming"
if errorlevel 1 goto :fail
scp -q "releases\admin-dist-tmp.zip" %HOST%:lifescale-incoming/admin-dist.zip || goto :fail
del /q "releases\admin-dist-tmp.zip"

echo [3/3] publishing admin on server ...
ssh %HOST% "sudo mkdir -p /opt/lifescale/incoming && sudo cp ~/lifescale-incoming/admin-dist.zip /opt/lifescale/incoming/ && rm -rf ~/lifescale-incoming && sudo /opt/lifescale/deploy.sh admin"
if errorlevel 1 goto :fail
goto :ok

:read_latest
set "LATEST="
if exist "releases\LATEST-%~1.txt" set /p LATEST=<"releases\LATEST-%~1.txt"
if not defined LATEST (
  echo [ERROR] releases\LATEST-%~1.txt not found, run build-%~1.bat first
  exit /b 1
)
echo using latest release: %LATEST%
exit /b 0

:ok
echo.
echo [OK] push and deploy finished.
echo      check on server: sudo /opt/lifescale/deploy.sh status
if not defined LIFESCALE_NO_PAUSE pause
exit /b 0

:fail
echo.
echo [FAIL] push and deploy aborted.
if not defined LIFESCALE_NO_PAUSE pause
exit /b 1
