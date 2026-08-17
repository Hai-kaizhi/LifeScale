# 贡献指南 / Contributing Guide

感谢你愿意为 LifeScale 贡献代码！以下约定帮助你快速上手。

## 工具链 / Toolchain

| 端 | 要求 |
|---|---|
| backend | JDK 21、Maven 3.9+ |
| admin-web / desktop | Node.js 20+、pnpm 10 |
| desktop (Tauri) | 另需 Rust stable（见 [Tauri 官方文档](https://v2.tauri.app/start/prerequisites/)） |
| mobile | Flutter SDK 3.x + Android SDK |

## 开发环境

快速起服务端全栈（MySQL + Redis + backend + 中台）：

```bash
./scripts/setup.sh        # Linux / macOS（Windows 用 scripts\setup.bat）
```

仅起基础设施（供本地 IDE 调试 backend / 前端）：

```bash
cp .env.example .env
docker compose up -d mysql redis
cd backend && mvn clean spring-boot:run   # http://localhost:18080
```

## 检查清单 / Before submitting

- [ ] `backend`: `mvn test` 通过
- [ ] `admin-web`: `pnpm lint && pnpm typecheck && pnpm build` 通过
- [ ] `desktop`: `pnpm lint && pnpm typecheck` 通过
- [ ] Docker 改动：`docker compose config` 通过
- [ ] 不引入敏感信息：环境变量/密钥只出现在 `.env.example` / `.env.prod.example`，绝不写死进代码或文档

## 工作流 / Workflow

1. Fork 本仓库并创建分支：`feat/xxx` 或 `fix/xxx`
2. 提交信息建议使用 [Conventional Commits](https://www.conventionalcommits.org/)：
   `feat: ...` / `fix: ...` / `docs: ...` / `chore: ...` / `ci: ...`
3. 提交 Pull Request，CI 会自动运行
4. 维护者 review 后合并

## 行为准则

参见 [CODE_OF_CONDUCT.md](./CODE_OF_CONDUCT.md)。
