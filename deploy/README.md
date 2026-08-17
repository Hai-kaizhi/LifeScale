# deploy — 部署工作区

本目录承载 LifeScale 的打包与服务器部署：各端一键打包脚本、服务器编排、推送部署与部署文档。

## 目录结构

```
deploy/
├─ build-config.bat           打包集中配置（API 地址、SSH 别名，改这里）
├─ build-backend.bat          一键打包后端 jar（双击运行）
├─ build-admin-web.bat        一键打包中台 Web 静态资源
├─ build-desktop.bat          一键打包桌面端 NSIS 安装包
├─ build-mobile.bat           一键打包 Android APK
├─ build-all.bat              全端一键打包
├─ push-server.bat            推送最新打包到服务器并部署（backend|admin|all）
├─ releases/                  打包产物输出（每次打包自动建「日期时间_端名」子目录）
├─ server/                    服务器部署套件
│  ├─ docker-compose.server.yml   服务器生产编排（backend + MySQL + Redis）
│  ├─ Dockerfile.backend          后端运行镜像（jar 直装，服务器不编译）
│  ├─ .env.server.example         服务器 .env 模板（真实 .env 只放服务器）
│  └─ deploy.sh                   服务器端部署/更新脚本
└─ docs/
   └─ 部署方案.md             完整部署方案（现状、架构、步骤、配置清单、待办）
```

## 快速开始

1. 改一次配置：编辑 `build-config.bat` 里的 `LIFESCALE_API_BASE`（默认占位 `https://api.example.com`，改成你自己的 API 地址）。
2. 双击 `build-*.bat` 打包对应端，产物落在 `releases\yyyyMMdd-HHmmss_端名\`（同时生成 zip，
   并更新 `releases\LATEST-端名.txt` 指向最新一次打包，`push-server.bat` 依赖它）。
3. 服务器首次部署见 [docs/部署方案.md](./docs/部署方案.md)（约 10 分钟手工步骤，之后全部脚本化）。
4. 日常更新：`build-端名.bat` → `push-server.bat 端名`，两步完成。

## 打包产物命名

每次打包创建独立子目录，命名 `yyyyMMdd-HHmmss_端名`（如 `20260816-230512_backend`），
多轮打包互不覆盖，按名字排序最新的在最后；`LATEST-端名.txt` 记录各端最新目录名。
