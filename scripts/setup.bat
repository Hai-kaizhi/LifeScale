@echo off
REM ============================================================
REM  LifeScale one-click deploy (Windows)
REM  前置：Docker Desktop 已安装并处于运行状态
REM  用法：双击运行，或 cmd 中执行 scripts\setup.bat
REM  幂等：已存在 .env 时不会覆盖；已启动的服务直接复用。
REM ============================================================
setlocal EnableExtensions
cd /d "%~dp0.."

echo ============================================================
echo   LifeScale one-click deploy (Windows)
echo ============================================================
echo.

where docker >nul 2>nul
if errorlevel 1 (
  echo [ERROR] Docker not found. Install Docker Desktop first.
  echo         https://www.docker.com/products/docker-desktop/
  pause
  exit /b 1
)
docker compose version >nul 2>nul
if errorlevel 1 (
  echo [ERROR] Docker Compose v2 not available. Update Docker Desktop.
  pause
  exit /b 1
)

if not exist ".env" (
  echo [1/3] creating .env from template ...
  copy .env.example .env >nul
  echo [2/3] generating random secrets ...
  powershell -NoProfile -ExecutionPolicy Bypass -File "scripts\gen-secret.ps1"
) else (
  echo [1/3] .env already exists, skip init.
  echo [2/3] skip secret generation.
)

echo [3/3] docker compose up -d --build ^(first build takes a few minutes^) ...
docker compose up -d --build
if errorlevel 1 (
  echo [FAIL] docker compose up failed.
  pause
  exit /b 1
)

echo.
echo  ============================================================
echo   Deploy done!
echo    Admin Web : http://localhost:8080/admin/
echo    Backend   : http://localhost:18080/api/ping
echo    Admin acct: admin / see ADMIN_BOOTSTRAP_PASSWORD in .env
echo    Verify code prints in backend logs if no SMTP configured:
echo       docker compose logs -f backend
echo  ============================================================
echo.
pause
exit /b 0
