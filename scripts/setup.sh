#!/usr/bin/env bash
# ============================================================
# LifeScale 一键部署（Linux / macOS）
# 前置：Docker + Docker Compose v2
# 用法：./scripts/setup.sh
# 幂等：已存在 .env 时不会覆盖；已启动的服务直接复用。
# ============================================================
set -euo pipefail
cd "$(dirname "$0")/.."

say() { printf "\033[1;36m[LifeScale]\033[0m %s\n" "$*"; }
die() { printf "\033[1;31m[LifeScale][错误]\033[0m %s\n" "$*" >&2; exit 1; }

command -v docker >/dev/null 2>&1 || die "未检测到 Docker，请先安装 Docker Desktop / Docker Engine"
docker compose version >/dev/null 2>&1 || die "需要 Docker Compose v2（docker compose）"

# ---------- 1. 初始化 .env ----------
if [ ! -f .env ]; then
  cp .env.example .env
  say "已从模板创建 .env"
  if command -v openssl >/dev/null 2>&1; then
    rand() { openssl rand -base64 18 | tr -dc 'A-Za-z0-9' | head -c 24; }
    MYSQL_PASSWORD="$(rand)"
    MYSQL_ROOT_PASSWORD="$(rand)"
    JWT_SECRET="$(openssl rand -base64 48 | tr -dc 'A-Za-z0-9' | head -c 48)"
    MINIO_ROOT_PASSWORD="$(rand)"
    MINIO_SECRET_KEY="$(rand)"
    sed -i.bak \
      -e "s|^MYSQL_PASSWORD=.*|MYSQL_PASSWORD=${MYSQL_PASSWORD}|" \
      -e "s|^MYSQL_ROOT_PASSWORD=.*|MYSQL_ROOT_PASSWORD=${MYSQL_ROOT_PASSWORD}|" \
      -e "s|^JWT_SECRET=.*|JWT_SECRET=${JWT_SECRET}|" \
      -e "s|^MINIO_ROOT_PASSWORD=.*|MINIO_ROOT_PASSWORD=${MINIO_ROOT_PASSWORD}|" \
      -e "s|^MINIO_SECRET_KEY=.*|MINIO_SECRET_KEY=${MINIO_SECRET_KEY}|" \
      .env
    rm -f .env.bak
    say "已生成强随机密钥（MySQL / JWT / MinIO）写入 .env"
  else
    say "未找到 openssl，请手动编辑 .env 替换全部 ChangeMe_ 占位"
  fi
else
  say ".env 已存在，跳过初始化（如需重置请删除 .env 后重跑）"
fi

# ---------- 2. 构建并启动 ----------
say "构建并启动全部服务（首次构建需几分钟）..."
docker compose up -d --build

# ---------- 3. 等待后端就绪 ----------
say "等待后端健康检查 /api/ping ..."
ready=0
for _ in $(seq 1 60); do
  if curl -sf http://localhost:18080/api/ping >/dev/null 2>&1; then
    ready=1
    break
  fi
  sleep 3
done
if [ "$ready" != "1" ]; then
  docker compose logs --tail 80 backend || true
  die "后端 3 分钟内未通过健康检查，请查看上方日志"
fi

# ---------- 4. 输出访问信息 ----------
ADMIN_PWD="$(grep -E '^ADMIN_BOOTSTRAP_PASSWORD=' .env | cut -d= -f2)"
ADMIN_PWD="${ADMIN_PWD:-admin123456}"
echo ""
echo "  ============================================================"
echo "   LifeScale 部署完成！"
echo "    中台 Web   : http://localhost:8080/admin/"
echo "    后端 API   : http://localhost:18080/api/ping"
echo "    管理员账号 : admin / ${ADMIN_PWD}（仅演示，请尽快修改）"
echo "    邮箱验证码 : 未配置 SMTP 时打印在后端日志"
echo "                 docker compose logs -f backend"
echo "  ============================================================"
echo ""
say "常用命令：docker compose ps / logs -f backend / down"
