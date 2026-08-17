<div align="center">

# LifeScale

**本地优先的「记录 — 回看 — 沉淀」工作台 / A local-first workbench for capturing, reviewing, and distilling**

[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](./LICENSE)
[![CI](https://img.shields.io/badge/CI-GitHub%20Actions-blue)](./.github/workflows/ci.yml)
[![Java](https://img.shields.io/badge/Java-21-orange)](./backend)
[![Spring Boot](https://img.shields.io/badge/Spring%20Boot-3.3-green)](./backend)
[![React](https://img.shields.io/badge/React-18-blue)](./admin-web)
[![Tauri](https://img.shields.io/badge/Tauri-2-purple)](./desktop)
[![Flutter](https://img.shields.io/badge/Flutter-3-blue)](./mobile)

</div>

---

## 项目简介 / About

LifeScale 是一个**本地优先（local-first）**的跨端工作台：桌面端负责日常记录与编辑，移动端负责随手速记，所有数据经**云同步**沉淀，并在「回看」中持续复用。本项目为 **LifeScale 开源版（Open Source Edition）**——在保留完整产品能力的前提下，移除了内部工程与个人信息，提供 Docker 一键部署，任何人都可以在自己的机器上跑起来。

LifeScale is a **local-first** cross-platform workbench: the desktop app handles daily capture and editing, the mobile app supports quick jotting on the go, all content is persisted through **cloud sync**, and distilled on review. This repository is the open source edition of LifeScale — full product capability, with internal engineering and personal data removed, deployable with a single Docker command.

### 功能特性 / Features

- 🖥️ **四端一体**：桌面端（Tauri + React，Windows）、移动端（Flutter，Android）、中台 Web（React + Ant Design）、服务端（Spring Boot）
- 📝 **Markdown 记录**：基于 Milkdown 的所见即所得编辑，文件即真相源（详见 [docs/file-architecture.md](./docs/file-architecture.md)）
- 🔄 **云同步**：多端数据同步 + 冲突处理 + 对象存储（本地卷 / MinIO / 兼容 S3）
- 🔐 **账号体系**：邮箱/手机号注册登录、JWT 双令牌、验证码、限频、审计日志
- 🧩 **模块化单体**：账号 / 中台 / 审计 / 同步四域清晰分层
- ⚙️ **一键部署**：`docker compose up -d --build` 跑起全栈（MySQL + Redis + backend + 中台）
- 📦 **自动化**：GitHub Actions CI（测试 / lint / 构建 / Docker 冒烟）

## 技术栈 / Tech Stack

| 端 | 技术栈 |
|---|---|
| backend | Java 21 · Spring Boot 3.3 · MyBatis Plus · MySQL 8 · Redis 7 · Flyway · JWT (Nimbus) |
| admin-web | React 18 · TypeScript · Vite 5 · Ant Design 6 · ProComponents |
| desktop | Tauri 2 (Rust) · React 18 · TypeScript · Vite · Milkdown 7 |
| mobile | Flutter 3 · Riverpod · go_router · dio · sqflite (FTS5) |
| 部署 | Docker Compose · Nginx · GitHub Actions |

## 架构总览 / Architecture

```
┌──────────────────────────────────────────────────────────────┐
│  桌面端 desktop (Tauri)       移动端 mobile (Flutter)         │
│  中台 Web admin-web (React)                                   │
└──────────────┬───────────────────────────┬───────────────────┘
               │  HTTPS / HTTP API         │  S3 / presigned
               ▼                           ▼
┌──────────────────────────────┐   ┌───────────────────────────┐
│  backend (Spring Boot 18080) │──▶│  对象存储 sync 数据卷       │
│  账号 · 中台 · 审计 · 同步     │   │  (local 卷 / MinIO / S3)   │
└───────┬──────────────┬───────┘   └───────────────────────────┘
        ▼              ▼
   MySQL 8 (Flyway)   Redis 7（验证码 / 限频 / 缓存）
```

仓库布局：`backend/` `admin-web/` `desktop/` `mobile/` `deploy/` `docs/` `scripts/`。

## 快速开始 / Quick Start

> 只需要安装 **Docker**（[Docker Desktop](https://www.docker.com/products/docker-desktop/) / Docker Engine），其余全部自动完成。

```bash
# Linux / macOS
./scripts/setup.sh

# Windows（cmd 或双击）
scripts\setup.bat
```

脚本会自动：复制并初始化 `.env` → 生成强随机密钥 → `docker compose up -d --build` → 等待后端健康检查。

或者手动执行：

```bash
git clone <your-fork-url> && cd LifeScale-open
cp .env.example .env        # 把 ChangeMe_ 占位替换为强随机值
docker compose up -d --build
```

启动后访问：

| 入口 | 地址 |
|---|---|
| 中台 Web | http://localhost:8080/admin/ |
| 后端健康检查 | http://localhost:18080/api/ping |
| 接口文档（dev） | http://localhost:18080/doc.html |

- 默认管理员：`admin` / `admin123456`（仅本地演示，请尽快修改）
- 未配置 SMTP 时，验证码打印在后端日志：`docker compose logs -f backend`

详见 [docs/deployment.md](./docs/deployment.md)。

## 本地开发（非 Docker）/ Development

不依赖 Docker 的逐端开发方式见 [docs/development.md](./docs/development.md)：后端 `mvn spring-boot:run`、中台 `pnpm dev`、桌面 `pnpm tauri dev`、移动 `flutter run`，各端均需 Java 21 / Node 20 / Rust / Flutter 工具链。

## 配置说明 / Configuration

所有配置通过 `.env`（模板 [.env.example](./.env.example)）注入，密钥永不入库：

- `MYSQL_PASSWORD` / `MYSQL_ROOT_PASSWORD`、`REDIS_PASSWORD`、`JWT_SECRET`（≥32 字节，`openssl rand -base64 48` 生成）
- `ADMIN_BOOTSTRAP_PASSWORD`：中台超级管理员初始密码
- `VITE_API_BASE_URL` / `VITE_BASE_PATH`：中台 API 地址与部署子路径（默认 `/admin/`）
- `SYNC_STORAGE_TYPE`：`local`（默认）或 `minio`（`docker compose --profile minio up -d` 启用）

## 生产部署 / Production

生产编排位于 [deploy/server/](./deploy/server/)：backend + MySQL + Redis 仅绑定 `127.0.0.1`，由你自己的 Nginx/Caddy 终结 HTTPS；Flyway 自动建表，`deploy.sh` 负责发布与状态检查。完整步骤见 [部署方案](./deploy/docs/部署方案.md)。

## 目录结构 / Repository Layout

```
├─ backend/        Spring Boot 服务端（模块化单体）
├─ admin-web/      中台 Web（React + Ant Design，Docker + nginx 托管）
├─ desktop/        桌面端（Tauri 2 + React）
├─ mobile/         Android 端（Flutter）
├─ cross-end-corpus/  桌面/移动共享测试语料
├─ deploy/         生产部署编排 + 打包脚本 + 部署文档
├─ docs/           架构与开发文档
├─ scripts/        一键部署脚本（setup.sh / setup.bat）
├─ docker-compose.yml   all-in-one 编排（快速开始）
└─ .github/        CI + issue/PR 模板 + dependabot
```

## 文档 / Documentation

- [部署指南](./docs/deployment.md) · [开发指南](./docs/development.md)
- [总体架构](./docs/architecture.md) · [文件唯一真相与衍生缓存架构](./docs/file-architecture.md) · [基础设施容器化设计](./docs/infrastructure.md)
- [账号模块设计](./docs/modules/account.md) · [云同步模块设计](./docs/modules/sync.md)

## 贡献 / Contributing

欢迎提交 Issue 与 PR。请阅读 [CONTRIBUTING.md](./CONTRIBUTING.md)（检查清单、提交规范、CI 说明）。所有 PR 都会经过 CI 验证。

## 许可证 / License

[MIT](./LICENSE) © 2026 LifeScale Contributors

---

*LifeScale 开源版由内部项目改造而来：已移除个人信息、生产密钥与内部工程文档，提供开箱即用的 Docker 部署。*
