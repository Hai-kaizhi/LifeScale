# 基础设施容器化设计

> **定位**：LifeScale 服务端（backend + 中台 Web）容器化部署与本地开发基础设施的设计说明。
> 实际编排文件为仓库根目录的 [docker-compose.yml](../docker-compose.yml)（all-in-one）与
> [deploy/server/docker-compose.server.yml](../deploy/server/docker-compose.server.yml)（生产）。
> 目标是：开发者**一条命令**拉起 MySQL + Redis + backend + 中台 Web，无需手动安装配置任何数据库/缓存。

## 1. 设计目标与边界

### 1.1 设计目标

- **本地一键起全栈**：仓库根目录执行 `./scripts/setup.sh`（或 `scripts\setup.bat`）即可拉起 MySQL + Redis + backend + 中台 Web，开箱即用。
- **数据可重置**：开发环境数据可随时清空重建（`docker compose down -v`），便于反复调试与回归。
- **配置外置**：凭据/端口/库名走 `.env`（模板 [.env.example](../.env.example)），开发与生产差异通过环境隔离，不进镜像不进代码。
- **健康检查驱动依赖**：backend 通过 `depends_on + condition: service_healthy` 等待 MySQL/Redis 就绪，Flyway 在 backend 启动时自动建表。

### 1.2 边界声明

| ✅ 本仓库负责 | ❌ 不做（留给下游） |
|---|---|
| 根 `docker-compose.yml` 的服务编排（mysql/redis/minio/backend/admin-web） | 业务表 DDL（由 backend 启动时 Flyway 迁移） |
| 镜像版本锁定、健康检查、命名卷持久化、端口映射 | 完整生产运维手册（备份脚本/监控告警/扩缩容） |
| `.env.example` 模板与一键脚本（自动生成强随机密钥） | 云厂商托管数据库/缓存方案 |

## 2. 工程结构

```
LifeScale-open/
├─ docker-compose.yml        # all-in-one：mysql + redis + backend + admin-web（minio 可选 profile）
├─ .env.example              # 环境变量模板（复制为 .env 使用；.env 不入库）
├─ scripts/
│  ├─ setup.sh / setup.bat   # 一键部署（复制 .env → 生成强随机密钥 → compose up）
│  └─ gen-secret.ps1         # Windows 随机密钥生成辅助
├─ backend/                  # Spring Boot 服务端（含 Dockerfile，dev/prod 双 profile）
├─ admin-web/                # 中台 Web（含 Dockerfile + nginx.conf，静态托管 /admin/）
└─ deploy/server/            # 生产编排（backend + MySQL + Redis，仅绑定 127.0.0.1 由反代终结 TLS）
```

## 3. 服务编排（根 docker-compose.yml）

### 3.1 MySQL

- 镜像：`mysql:8.4`（锁定小版本，禁止 `latest`）。
- 端口：宿主机 `13306` → 容器 `3306`（避免与本机已装 MySQL 冲突，可用 `MYSQL_HOST_PORT` 覆盖）。
- 字符集：启动参数固化 `utf8mb4` + `utf8mb4_0900_ai_ci` + InnoDB。
- 持久化：命名卷挂载 `/var/lib/mysql`，`docker compose down -v` 可清空。
- 凭据：root/业务账号/库名全部走 `.env`，一键脚本自动生成强随机值。
- 健康检查：`mysqladmin ping`，供 backend `service_healthy` 依赖。
- **不在此建业务表**：表结构由 backend 启动时的 Flyway 迁移执行（`backend/src/main/resources/db/migration/`）。

### 3.2 Redis

- 镜像：`redis:7.4-alpine`。
- 端口：宿主机 `16379` → 容器 `6379`。
- 持久化：默认开启 AOF（`appendonly yes`）。
- 密码：`.env` 的 `REDIS_PASSWORD`，留空则本地演示不设密码；生产必填。
- 健康检查：`redis-cli ping`。

### 3.3 backend

- 构建：`./backend` 的 Dockerfile（多阶段：maven 镜像编译 → temurin JRE 运行，非 root 用户）。
- Profile：`dev`（开箱即用：控制台打印验证码、演示管理员、弱凭据默认值），生产用 `prod`（无默认密钥，未注入直接启动失败）。
- 环境变量注入：`MYSQL_HOST=mysql`、`REDIS_HOST=redis` 等容器网络主机名；`JWT_SECRET`、`ADMIN_BOOTSTRAP_PASSWORD` 来自 `.env`。
- 端口：`18080`（可用 `BACKEND_PORT` 覆盖）。
- 数据卷：`lifescale-sync-data` 挂载 `/data/sync`（对象存储本地模式）。

### 3.4 admin-web

- 构建：`./admin-web` 的 Dockerfile（node:20-alpine + pnpm 构建 → nginx:1.27-alpine 静态托管）。
- 子路径：默认部署在 `/admin/`（`VITE_BASE_PATH`，与 nginx.conf 的 location 对应）。
- API 地址：构建参数 `VITE_API_BASE_URL`，默认 `http://localhost:18080`（跨域直连，后端 dev CORS 放行）。
- 端口：`8080`（可用 `ADMIN_WEB_PORT` 覆盖），浏览器访问 `http://localhost:8080/admin/`。

### 3.5 MinIO（可选）

- 通过 `--profile minio` 启用：`docker compose --profile minio up -d`。
- 端口：API `19000`、Console `19001`。
- 启用 S3 模式：`.env` 中 `SYNC_STORAGE_TYPE=minio` 并填写 `MINIO_ROOT_*` / `SYNC_*` 密钥。

## 4. 配置外置与 .env 规划

- `.env.example`（入库）列出全部变量与用途；`.env`（不入库，`.gitignore` 排除）填实际值。
- 一键脚本（`scripts/setup.sh` / `setup.bat`）首次运行时复制模板并自动生成强随机密钥（MySQL/Redis/JWT/MinIO）。
- 开发 vs 生产差异：

| 项 | 开发环境 | 生产环境 |
|---|---|---|
| 凭据 | 一键脚本生成，`.env` 本地保存 | 强密码 + 密钥管理（云 KMS/Vault），禁止入代码 |
| Redis 密码 | 可空（仅本地） | 必填 requirepass |
| 端口暴露 | 宿主机映射便于调试 | 仅内网/网关可达，HTTPS 由反代终结 |
| 邮件 | 未配置 SMTP 时验证码打印后端日志 | 必须真实 SMTP，禁止控制台降级 |
| 文档 | Knife4j/Swagger 开启 | 关闭 |

## 5. 数据卷与初始化策略

- **基础设施初始化**：MySQL 容器通过 `MYSQL_DATABASE/MYSQL_USER/MYSQL_PASSWORD` 环境变量完成「建库 + 建账号」。
- **业务表迁移**：backend 启动时 Flyway 执行 `db/migration/`（当前 11 个迁移），不在 compose 内重复定义。
- **重置策略**：`docker compose down -v && docker compose up -d --build`，然后重启 backend 自动重建表。

## 6. 生产环境差异说明

生产编排见 `deploy/server/`：backend + MySQL + Redis，端口仅绑定 `127.0.0.1`，由你自己的 Nginx/Caddy 终结 HTTPS 并反向代理到 `127.0.0.1:18080`；`deploy/server/deploy.sh` 负责 jar 发布与状态检查，`.env.server.example` 是生产密钥模板（全部 ChangeMe 占位）。完整步骤见 [部署方案](deploy/docs/部署方案.md)。
