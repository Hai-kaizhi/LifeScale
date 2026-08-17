# lifescale-backend —— LifeScale 服务端

> 技术栈：Java 21 + Spring Boot 3.3.x + MyBatis Plus + MySQL 8 + Redis 7 + Flyway + JWT(Nimbus) + Knife4j
> 架构：模块化单体，按业务域包分模块（common / account / admin / audit），每域内 Controller/Service/DAO 分层。

## 1. 工程结构

```
src/main/java/com/lifescale/backend/
├─ BackendApplication.java        启动类
├─ common/                        跨域共享层（响应/异常/配置/安全/审计/邮件/工具）
├─ account/                       账号域（用户/邮箱/手机号/会话/内测码 + 认证安全能力）
├─ admin/                         中台域（v0.3.3 启用）
└─ audit/                         审计域（认证事件追加写）

src/main/resources/
├─ application.yml                主配置
├─ application-dev.yml            开发：连 infra-compose
├─ application-local.yml.example  本地 IDE 模板（实际值 gitignore）
├─ db/migration/                  Flyway 迁移
├─ mapper/                        MyBatis XML
└─ logback-spring.xml             日志（保留 15 天）
```

## 2. 快速开始

### 前置
- JDK 21、Maven 3.9+
- infra-compose 已启动（MySQL 13306 / Redis 16379 healthy）

### 启动
```bash
# 1. 启动基础设施（infra-compose 目录）
cd ../infra-compose
cp .env.example .env
docker compose up -d
docker compose ps   # 等待 mysql/redis healthy

# 2. 启动后端
cd ../lifescale-backend
mvn clean spring-boot:run
```

### 验证
- 健康检查：`curl http://localhost:18080/actuator/health` → `{"status":"UP", ...}`
- 接口文档：浏览器访问 `http://localhost:18080/doc.html`
- Flyway 建表：日志可见 `Successfully applied 1 migration`

## 3. 关键约定

| 维度 | 约定 |
|---|---|
| 统一响应 | `ApiResult<T>{code,message,data}`；HTTP 状态码语义化（成功 200/201、4xx/5xx） |
| 异常 | `@RestControllerAdvice` 兜底；业务异常 `BusinessException`；5xx 脱敏 + 日志 |
| 密码 | BCrypt work factor 10 |
| JWT | HS256（Nimbus）；access 30min；refresh 30天 |
| 验证码 | Redis 哈希 TTL 10min；一次性；失败 5 次作废 |
| 限频 | 同邮箱 60s / 同账号每日 / 同 IP；Lua 原子计数 |
| 审计 | 只记事件/邮箱/IP/时间/结果，不记密码/验证码/令牌/正文 |
| 邮件 | 配置 QQ 邮箱 SMTP 走 SmtpMailSender；未配置降级 ConsoleMailSender 打印验证码 |

## 4. QQ 邮箱配置

本地 IDE 调试时，复制 `application-local.yml.example` 为 `application-local.yml`，填入：

```yaml
spring.mail.host: smtp.qq.com
spring.mail.port: 465
spring.mail.username: <QQ邮箱>
spring.mail.password: <QQ邮箱授权码，非登录密码>
lifescale.mail.from: <QQ邮箱>
lifescale.mail.console-fallback: false
```

> 授权码在 QQ 邮箱「设置 → 账户 → POP3/SMTP 服务」生成。
> 未配置 SMTP 时（dev profile 默认），`ConsoleMailSender` 会在日志打印验证码，便于开发。

## 5. 常用命令

```bash
mvn clean test                 # 单元测试
mvn clean spring-boot:run      # 启动（dev profile）
mvn clean package              # 打包
mvn clean package -DskipTests  # 打包（跳过测试，CI 用）
```
