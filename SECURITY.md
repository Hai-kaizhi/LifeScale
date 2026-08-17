# 安全策略 / Security Policy

## 支持的版本 / Supported Versions

| 版本 | 支持状态 |
|---|---|
| main 分支 | ✅ 持续维护 |
| 正式 tag（v0.x.y） | ✅ 最近两个 minor 版本 |

## 漏洞报告 / Reporting a Vulnerability

**请勿在公开 issue 中披露安全漏洞。** 请通过以下私有渠道报告：

- GitHub Security Advisory（推荐）：仓库页面 → Security → Report a vulnerability
- 或直接联系维护者（联系方式见仓库主页）

我们会在收到报告后 72 小时内确认，并尽快修复与发布公告。

## 安全基线 / Security Baseline

- 生产环境的密钥（`JWT_SECRET`、数据库/Redis 密码、SMTP 授权码）全部通过环境变量注入，**禁止写入代码或提交**
- `.env`、`*.pem`、`*.key` 等文件已在 `.gitignore` 中排除
- 后端生产 profile（`application-prod.yml`）所有敏感配置无默认值，未注入直接启动失败
- 如发现仓库历史中已提交敏感信息，请立即轮换对应密钥并通知维护者

## 部署安全提醒 / Deployment Notes

- 生产部署必须使用强随机 `JWT_SECRET`（`openssl rand -base64 48`）与数据库密码
- 生产环境请启用 HTTPS 反向代理（Nginx/Caddy），不要让 backend 直接暴露公网
- 默认演示账号 `admin/admin123456` 仅限本地 Docker 演示，生产通过 `ADMIN_BOOTSTRAP_PASSWORD` 注入强密码
