# 本地开发指南 / Development Guide

> 不依赖 Docker 的本地开发方式。想要一条命令跑起全栈请走 [快速开始](../README.md#快速开始-quick-start)。

## 通用前置 / Prerequisites

| 端 | 工具链 | 验证命令 |
|---|---|---|
| backend | JDK 21、Maven 3.9+ | `java -version` / `mvn -version` |
| admin-web | Node.js 20+、pnpm 10 | `node -v` / `pnpm -v` |
| desktop | Node.js 20+、pnpm 10、Rust stable | `rustc --version`（另需 [Tauri 系统依赖](https://v2.tauri.app/start/prerequisites/)） |
| mobile | Flutter 3.x、Android SDK | `flutter doctor` |

## 1. 基础设施（MySQL / Redis）

两种方式任选：

```bash
# 方式 A：根编排只起基础设施（推荐，端口与 backend dev profile 默认值一致）
cp .env.example .env
docker compose up -d mysql redis
docker compose ps          # 等 mysql/redis 变 healthy

# 方式 B：本地手动安装 MySQL 8（端口 13306）+ Redis 7（端口 16379），
# 并创建库 lifescale / 账号 lifescale，凭据与 backend dev 配置保持一致
```

## 2. backend（Spring Boot）

```bash
cd backend
mvn clean spring-boot:run        # dev profile 默认，端口 18080
```

- 健康检查：`curl http://localhost:18080/actuator/health`
- 接口文档：`http://localhost:18080/doc.html`（Knife4j，仅 dev）
- IDE 调试模板：复制 `src/main/resources/application-local.yml.example` 为 `application-local.yml`（已 gitignore）填入本地值，用 `-Dspring.profiles.active=local` 启动
- 测试：`mvn test`（其中两个集成测试需要本地 MySQL/Redis 就绪）

## 3. admin-web（React + Vite）

```bash
cd admin-web
pnpm install
pnpm dev                     # 端口 1422，API 默认 http://localhost:18080
```

- API 地址：复制 `.env.example` 为 `.env.development`，修改 `VITE_API_BASE_URL`
- 检查：`pnpm lint` / `pnpm typecheck` / `pnpm build`

## 4. desktop（Tauri 2）

```bash
cd desktop
pnpm install
pnpm tauri dev               # 桌面窗口 + Vite dev server（端口 1420）
```

- 单元测试：`pnpm test`（Vitest）；E2E：`pnpm test:e2e`（WebdriverIO，需打包后的应用）
- 构建安装包（Windows NSIS）：`pnpm tauri build`
- API 地址：开发默认 `http://localhost:18080`（`tauri.conf.json` CSP 需包含你的 API 域名）
- Mock 模式：`pnpm tauri:dev:mock`（使用 `src-tauri/tauri.mock.conf.json`）

## 5. mobile（Flutter）

```bash
cd mobile
flutter pub get
flutter run                  # 连接设备/模拟器；Android 模拟器访问宿主机用 http://10.0.2.2:18080
```

- API 地址：构建时注入 `--dart-define=LIFESCALE_API_BASE=http://10.0.2.2:18080`
- 测试：`flutter test`；构建 APK：`flutter build apk --release`

## 6. 代码质量约定

- 提交前跑对应端检查（见各端 `package.json` / Maven）：`pnpm lint`、`pnpm typecheck`、`mvn test`
- 环境变量/密钥只进 `.env*`（`.env`、`.env.development` 等），永不写死进代码
- 后端模块划分：`common`（跨域共享）/ `account`（账号域）/ `admin`（中台域）/ `audit`（审计域）/ `sync`（云同步域）
