# 部署指南 / Deployment Guide

## 1. 本地一键部署（Docker 全栈）

最快的方式——只需安装 [Docker Desktop](https://www.docker.com/products/docker-desktop/)（Windows/macOS）或 Docker Engine（Linux）：

```bash
# Linux / macOS
./scripts/setup.sh

# Windows（cmd 或双击）
scripts\setup.bat
```

脚本自动完成：复制 `.env.example` 为 `.env` → 生成 MySQL/Redis/JWT/MinIO 强随机密钥 → `docker compose up -d --build` → 等待后端健康检查 → 打印访问信息。

手动执行等价于：

```bash
cp .env.example .env
# 编辑 .env，把 ChangeMe_ 占位替换为强随机值（或直接运行 scripts/gen-secret.ps1 / 用 openssl）
docker compose up -d --build
```

部署完成后：

| 入口 | 地址 |
|---|---|
| 中台 Web | http://localhost:8080/admin/ |
| 后端健康检查 | http://localhost:18080/api/ping |
| 接口文档（dev） | http://localhost:18080/doc.html |
| MySQL（宿主机端口） | localhost:13306 |
| Redis（宿主机端口） | localhost:16379 |

默认管理员：`admin` / `admin123456`（**仅本地演示**，正式使用前请修改或生产走 `ADMIN_BOOTSTRAP_PASSWORD` 注入）。
未配置 SMTP 时，注册/登录验证码打印在后端日志：`docker compose logs -f backend`。

### 常用命令

```bash
docker compose ps                  # 查看容器状态
docker compose logs -f backend     # 跟踪后端日志
docker compose down                # 停止（保留数据）
docker compose down -v             # 停止并清空数据卷（重新初始化）
docker compose --profile minio up -d   # 额外启用 MinIO 对象存储
```

## 2. 配置说明

所有配置在 `.env`（由 `.env.example` 复制而来），关键项：

| 变量 | 说明 |
|---|---|
| `MYSQL_PASSWORD` / `MYSQL_ROOT_PASSWORD` | MySQL 业务账号/root 密码（必填） |
| `REDIS_PASSWORD` | Redis 密码，本地演示可留空，生产必填 |
| `JWT_SECRET` | JWT HS256 密钥，≥32 字节，`openssl rand -base64 48` 生成 |
| `ADMIN_BOOTSTRAP_PASSWORD` | 中台超级管理员初始密码（dev 首次启动预置） |
| `VITE_API_BASE_URL` | 中台浏览器访问后端 API 的地址 |
| `VITE_BASE_PATH` | 中台部署子路径（默认 `/admin/`，与 admin-web/nginx.conf 同步） |
| `SYNC_STORAGE_TYPE` | 同步对象存储：`local`（默认，落容器卷）/ `minio` |

生产环境（backend `prod` profile）所有敏感配置无默认值，未注入环境变量会直接启动失败——见第 3 节。

## 3. 生产部署

生产建议使用 [deploy/server/](../deploy/server/) 的编排：backend + MySQL + Redis，端口仅绑定 `127.0.0.1`，由你自己的 Nginx/Caddy 终结 HTTPS。

```bash
# 服务器上（/opt/lifescale）
cp .env.server.example .env && chmod 600 .env   # 替换全部 ChangeMe 为强随机值
sudo ./deploy.sh backend                          # 构建并启动后端（Flyway 自动建表）
sudo ./deploy.sh status                           # 查看状态
```

完整步骤（架构图、Nginx 反代示例、日常更新、常见问题）见 [部署方案](deploy/docs/部署方案.md)。

## 4. 常见问题 / Troubleshooting

**Q：端口被占用？** 修改 `.env` 里的 `MYSQL_HOST_PORT` / `REDIS_HOST_PORT` / `BACKEND_PORT` / `ADMIN_WEB_PORT` 后重启。

**Q：后端一直 unhealthy？** `docker compose logs backend` 查看；最常见原因是 `.env` 密码与 `MYSQL_PASSWORD` 不一致或 `JWT_SECRET` 未设置。

**Q：中台页面打不开 / 刷新 404？** 确认访问的是 `http://localhost:8080/admin/`（带子路径）；若改过 `VITE_BASE_PATH`，需同步 `admin-web/nginx.conf` 的 location。

**Q：中台 API 请求跨域失败？** 开发模式后端 CORS 已放行；如后端运行在其他地址，把 `VITE_API_BASE_URL` 改为对应地址后重新构建。

**Q：想清空数据重新开始？** `docker compose down -v` 删除数据卷，重新 `docker compose up -d --build`，Flyway 会重建全部表。
