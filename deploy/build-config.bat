@echo off
REM ============================================================
REM  LifeScale build configuration (shared by all build scripts)
REM
REM  When changing the API address, also sync:
REM   1. CSP connect-src in desktop\src-tauri\tauri.conf.json
REM   2. nginx vhost on the server (see deploy\docs)
REM ============================================================

REM Backend API base URL used by clients (desktop/mobile) and admin web
set "LIFESCALE_API_BASE=https://api.example.com"

REM SSH host alias used by push-server.bat (~/.ssh/config Host entry)
set "LIFESCALE_SSH_HOST=your-ssh-host"
