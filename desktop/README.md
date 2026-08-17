# LifeScale Desktop（Tauri 2 / Windows）

LifeScale 的桌面端：本地优先的日常记录工作台（Tauri 2 · React 18 · TypeScript · Vite 5 · Milkdown 7 Markdown 编辑器）。

## 开发

前置：Node.js 20+、pnpm 10、Rust stable，以及 [Tauri 系统依赖](https://v2.tauri.app/start/prerequisites/)。

```bash
pnpm install
pnpm tauri dev          # 桌面窗口 + 前端 dev server（端口 1420）
```

常用命令：

```bash
pnpm test               # Vitest 单元测试
pnpm lint               # ESLint
pnpm typecheck          # TypeScript 类型检查
pnpm test:e2e           # WebdriverIO E2E（需要先构建应用）
pnpm tauri build        # 构建 Windows NSIS 安装包
```

## 配置

- 后端 API 地址：开发默认 `http://localhost:18080`；发布构建通过 `VITE_LIFESCALE_API_BASE` 注入
- CSP 白名单：修改 `src-tauri/tauri.conf.json` 的 `app.security.csp` 中 `connect-src`，加入你的 API 域名
- 应用图标：`src-tauri/icons/` 为产品自带图标，可按需替换（`pnpm tauri icon <png>` 重新生成全套）
