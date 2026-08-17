# 更新日志 / Changelog

本仓库为 LifeScale 的开源版（open source edition），从 v0.6.0 起的版本演进记录于此。
格式遵循 [Keep a Changelog](https://keepachangelog.com/zh-CN/1.0.0/)。

## [Unreleased]

### Added
- 开源版仓库骨架：MIT 许可证、社区工程文件（CONTRIBUTING / SECURITY / CODE_OF_CONDUCT / CHANGELOG）
- 一键部署：根目录 `docker-compose.yml`（MySQL + Redis + backend + 中台 Web）与 `scripts/setup.sh` / `setup.bat`
- GitHub Actions CI：backend 测试 + admin-web / desktop 静态检查 + Docker 镜像冒烟构建
- 生产部署模板：`deploy/server/`（docker-compose.server.yml + .env.server.example + deploy.sh）

### Changed
- 敏感信息清理：个人邮箱、手机号、生产域名、SSH 别名、内部路径全部替换为占位符
- backend Dockerfile 改用官方 maven 镜像构建（原引用不存在的 mvnw wrapper）
- 中台 `VITE_BASE_PATH` 支持环境变量覆盖（默认 `/admin/`）
- 目录重命名：`lifescale-backend` → `backend`、`lifescale-admin-web` → `admin-web`、
  `lifescale-desktop` → `desktop`、`lifescale-mobile` → `mobile`

### Removed
- 内部治理文档（需求池 / 版本档案 / 变更台账）、第三方参考文档、开发期运行数据与构建产物
