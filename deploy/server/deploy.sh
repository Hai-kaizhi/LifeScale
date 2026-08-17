#!/usr/bin/env bash
# ============================================================================
# LifeScale 服务器部署/更新脚本（在 /opt/lifescale 下执行，需要 sudo）
# 用法：
#   sudo ./deploy.sh backend   # 构建并重启后端容器（需 backend/lifescale-backend.jar）
#   sudo ./deploy.sh admin     # 发布中台静态资源（需 incoming/admin-dist.zip）
#   sudo ./deploy.sh status    # 查看容器与后端健康
#   sudo ./deploy.sh all       # backend + admin + status
#
# 路径默认值面向通用 Nginx 部署，可用环境变量覆盖：
#   ADMIN_WWWROOT    中台静态资源发布目录（默认 /var/www/lifescale/admin）
#   ADMIN_WWW_OWNER  发布目录属主（默认 www-data）
# ============================================================================
set -euo pipefail
cd "$(dirname "$0")"

COMPOSE_FILE=docker-compose.server.yml
ADMIN_WWWROOT="${ADMIN_WWWROOT:-/var/www/lifescale/admin}"
ADMIN_WWW_OWNER="${ADMIN_WWW_OWNER:-www-data}"

log() { echo "[deploy] $*"; }
die() { echo "[deploy][错误] $*" >&2; exit 1; }

[ "$(id -u)" -eq 0 ] || die "请用 sudo 执行"
[ -f "$COMPOSE_FILE" ] || die "缺少 $COMPOSE_FILE"
[ -f .env ] || die "缺少 .env（首次部署请从 .env.server.example 复制并填写）"

deploy_backend() {
  [ -f backend/lifescale-backend.jar ] || die "缺少 backend/lifescale-backend.jar（先在开发机运行 push-server.bat backend）"
  [ -f backend/Dockerfile ] || die "缺少 backend/Dockerfile"
  log "构建并启动 backend ..."
  docker compose -f "$COMPOSE_FILE" --env-file .env up -d --build backend
  log "等待健康检查 /api/ping ..."
  local i
  for i in $(seq 1 40); do
    if curl -sf http://127.0.0.1:18080/api/ping >/dev/null 2>&1; then
      log "后端已就绪: http://127.0.0.1:18080/api/ping"
      return 0
    fi
    sleep 3
  done
  docker logs --tail 50 lifescale-backend || true
  die "后端 120 秒内未通过健康检查，请查日志: docker logs lifescale-backend"
}

deploy_admin() {
  [ -f incoming/admin-dist.zip ] || die "缺少 incoming/admin-dist.zip（先在开发机运行 push-server.bat admin）"
  local stamp
  stamp=$(date +%Y%m%d_%H%M%S)
  log "发布中台静态资源到 $ADMIN_WWWROOT ..."
  rm -rf incoming/admin-dist
  mkdir -p incoming/admin-dist
  if command -v unzip >/dev/null 2>&1; then
    unzip -q incoming/admin-dist.zip -d incoming/admin-dist
  else
    python3 -c "import zipfile;zipfile.ZipFile('incoming/admin-dist.zip').extractall('incoming/admin-dist')"
  fi
  # zip 内可能是 dist/ 一层
  local src=incoming/admin-dist
  [ -d "$src/dist" ] && src="$src/dist"
  if [ -d "$ADMIN_WWWROOT" ]; then
    cp -a "$ADMIN_WWWROOT" "${ADMIN_WWWROOT}.bak.${stamp}"
  fi
  rm -rf "$ADMIN_WWWROOT"
  mkdir -p "$ADMIN_WWWROOT"
  cp -a "$src/." "$ADMIN_WWWROOT/"
  chown -R "$ADMIN_WWW_OWNER:$ADMIN_WWW_OWNER" "$ADMIN_WWWROOT"
  log "中台发布完成（旧版本备份: ${ADMIN_WWWROOT}.bak.${stamp}）"
}

show_status() {
  docker compose -f "$COMPOSE_FILE" --env-file .env ps
  if curl -sf http://127.0.0.1:18080/api/ping >/dev/null 2>&1; then
    log "健康检查 OK: http://127.0.0.1:18080/api/ping"
  else
    log "[警告] /api/ping 不可用"
  fi
}

case "${1:-}" in
  backend) deploy_backend ;;
  admin)   deploy_admin ;;
  status)  show_status ;;
  all)     deploy_backend; deploy_admin; show_status ;;
  *) echo "用法: sudo ./deploy.sh backend|admin|status|all"; exit 1 ;;
esac
