-- ============================================================
-- LifeScale 初始迁移基线（V1）
-- 范围：账号域 6 表 + 审计域 3 表
-- 依据：mysql 开发规范 + 账号模块设计 ER
-- 规范落地：
--   - 主键 id (bigint unsigned auto_increment)
--   - gmt_create / gmt_modified (datetime) + is_deleted (逻辑删除 unsigned tinyint)
--   - utf8mb4 / utf8mb4_0900_ai_ci / InnoDB
--   - 无外键约束（应用层维护关系）
--   - 索引前缀 pk_ / uk_ / idx_
--   - 密码存哈希不存明文；不存验证码/token/正文
-- ============================================================

-- ------------------------------------------------------------
-- 账号域
-- ------------------------------------------------------------

-- 用户主表（不可变 UUID，状态：正常/临时锁定/禁用）
CREATE TABLE IF NOT EXISTS `user` (
    `id`                 BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
    `uuid`               CHAR(36)     NOT NULL COMMENT '对外不可变用户标识',
    `status`             VARCHAR(20)  NOT NULL DEFAULT 'ACTIVE' COMMENT '账号状态: ACTIVE/LOCKED/DISABLED',
    `nickname`           VARCHAR(64)  NULL COMMENT '昵称',
    `avatar_url`         VARCHAR(512) NULL COMMENT '头像 URL',
    `password_hash`      VARCHAR(100) NOT NULL COMMENT '密码哈希(bcrypt)，不存明文',
    `password_modified_at` DATETIME   NULL COMMENT '密码最近修改时间',
    `login_fail_count`   INT UNSIGNED NOT NULL DEFAULT 0 COMMENT '连续登录失败次数',
    `lock_until`         DATETIME     NULL COMMENT '锁定到期时间(临时锁定)',
    `is_deleted`         TINYINT UNSIGNED NOT NULL DEFAULT 0 COMMENT '逻辑删除: 0否 1是',
    `gmt_create`         DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP COMMENT '创建时间',
    `gmt_modified`       DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP COMMENT '修改时间',
    PRIMARY KEY (`id`),
    UNIQUE KEY `uk_uuid` (`uuid`)
) ENGINE = InnoDB DEFAULT CHARSET = utf8mb4 COLLATE = utf8mb4_0900_ai_ci COMMENT = '用户主表';

-- 用户邮箱（全局唯一，验证成功后才可建号和登录）
CREATE TABLE IF NOT EXISTS `user_email` (
    `id`                BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
    `user_id`           BIGINT UNSIGNED NOT NULL COMMENT '关联 user.id(应用层维护,无外键)',
    `normalized_email`  VARCHAR(255) NOT NULL COMMENT '规范化邮箱(去空格+小写域名),全局唯一',
    `display_email`     VARCHAR(255) NOT NULL COMMENT '展示用原始邮箱',
    `is_verified`       TINYINT UNSIGNED NOT NULL DEFAULT 0 COMMENT '是否已验证: 0否 1是',
    `verified_at`       DATETIME NULL COMMENT '验证时间',
    `is_primary`        TINYINT UNSIGNED NOT NULL DEFAULT 0 COMMENT '是否主邮箱: 0否 1是',
    `is_deleted`        TINYINT UNSIGNED NOT NULL DEFAULT 0,
    `gmt_create`        DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
    `gmt_modified`      DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
    PRIMARY KEY (`id`),
    UNIQUE KEY `uk_normalized_email` (`normalized_email`),
    KEY `idx_user_id` (`user_id`)
) ENGINE = InnoDB DEFAULT CHARSET = utf8mb4 COLLATE = utf8mb4_0900_ai_ci COMMENT = '用户邮箱';

-- 用户手机号（E.164，首版未验证不可登录）
CREATE TABLE IF NOT EXISTS `user_phone` (
    `id`            BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
    `user_id`       BIGINT UNSIGNED NOT NULL,
    `phone_e164`    VARCHAR(20) NOT NULL COMMENT 'E.164 规范手机号,全局唯一',
    `display_phone` VARCHAR(30) NOT NULL COMMENT '展示用手机号(默认+86)',
    `is_verified`   TINYINT UNSIGNED NOT NULL DEFAULT 0 COMMENT '是否已验证: 首版始终 0',
    `verified_at`   DATETIME NULL,
    `is_primary`    TINYINT UNSIGNED NOT NULL DEFAULT 0,
    `is_deleted`    TINYINT UNSIGNED NOT NULL DEFAULT 0,
    `gmt_create`    DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
    `gmt_modified`  DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
    PRIMARY KEY (`id`),
    UNIQUE KEY `uk_phone_e164` (`phone_e164`),
    KEY `idx_user_id` (`user_id`)
) ENGINE = InnoDB DEFAULT CHARSET = utf8mb4 COLLATE = utf8mb4_0900_ai_ci COMMENT = '用户手机号';

-- 会话（刷新令牌链可撤销；状态：有效/已轮换/已撤销/已过期）
CREATE TABLE IF NOT EXISTS `session` (
    `id`                  BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
    `user_id`             BIGINT UNSIGNED NOT NULL,
    `jti`                 VARCHAR(64)  NOT NULL COMMENT 'JWT ID,访问令牌唯一标识',
    `refresh_token_hash`  VARCHAR(100) NOT NULL COMMENT '刷新令牌哈希(存哈希不存原文)',
    `device_id`           VARCHAR(128) NULL COMMENT '设备标识',
    `platform`            VARCHAR(30)  NULL COMMENT '平台: DESKTOP/ANDROID/WEB',
    `client_ip`           VARCHAR(64)  NULL COMMENT '创建时客户端IP',
    `status`              VARCHAR(20)  NOT NULL DEFAULT 'ACTIVE' COMMENT '状态: ACTIVE/ROTATED/REVOKED/EXPIRED',
    `gmt_active`          DATETIME     NULL COMMENT '最近活动时间',
    `gmt_expire`          DATETIME     NOT NULL COMMENT '会话过期时间(刷新令牌链最长30天)',
    `gmt_revoked`         DATETIME     NULL COMMENT '撤销时间',
    `revoke_reason`       VARCHAR(100) NULL COMMENT '撤销原因',
    `is_deleted`          TINYINT UNSIGNED NOT NULL DEFAULT 0,
    `gmt_create`          DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
    `gmt_modified`        DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
    PRIMARY KEY (`id`),
    UNIQUE KEY `uk_jti` (`jti`),
    KEY `idx_user_id_status` (`user_id`, `status`)
) ENGINE = InnoDB DEFAULT CHARSET = utf8mb4 COLLATE = utf8mb4_0900_ai_ci COMMENT = '会话';

-- 内测码（状态：可用/用尽/过期/停用，不可恢复为可用）
CREATE TABLE IF NOT EXISTS `beta_code` (
    `id`            BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
    `code_hash`     VARCHAR(100) NOT NULL COMMENT '内测码哈希(存哈希不存原文)',
    `status`        VARCHAR(20)  NOT NULL DEFAULT 'AVAILABLE' COMMENT '状态: AVAILABLE/EXHAUSTED/EXPIRED/DISABLED',
    `max_uses`      INT UNSIGNED NOT NULL DEFAULT 1 COMMENT '最大使用次数',
    `used_count`    INT UNSIGNED NOT NULL DEFAULT 0 COMMENT '已使用次数',
    `gmt_expire`    DATETIME     NULL COMMENT '有效期到期时间',
    `gmt_disabled`  DATETIME     NULL COMMENT '停用时间',
    `creator`       VARCHAR(64)  NULL COMMENT '创建者',
    `remark`        VARCHAR(200) NULL COMMENT '备注',
    `is_deleted`    TINYINT UNSIGNED NOT NULL DEFAULT 0,
    `gmt_create`    DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
    `gmt_modified`  DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
    PRIMARY KEY (`id`),
    UNIQUE KEY `uk_code_hash` (`code_hash`),
    KEY `idx_status` (`status`)
) ENGINE = InnoDB DEFAULT CHARSET = utf8mb4 COLLATE = utf8mb4_0900_ai_ci COMMENT = '内测码';

-- 内测码占用记录（占用与建号同事务原子完成；uk 防重复占用）
CREATE TABLE IF NOT EXISTS `beta_code_use` (
    `id`            BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
    `beta_code_id`  BIGINT UNSIGNED NOT NULL,
    `user_id`       BIGINT UNSIGNED NOT NULL,
    `client_ip`     VARCHAR(64) NULL COMMENT '占用时客户端IP',
    `is_deleted`    TINYINT UNSIGNED NOT NULL DEFAULT 0,
    `gmt_create`    DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
    `gmt_modified`  DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
    PRIMARY KEY (`id`),
    UNIQUE KEY `uk_beta_code_user` (`beta_code_id`, `user_id`),
    KEY `idx_beta_code_id` (`beta_code_id`),
    KEY `idx_user_id` (`user_id`)
) ENGINE = InnoDB DEFAULT CHARSET = utf8mb4 COLLATE = utf8mb4_0900_ai_ci COMMENT = '内测码占用记录';

-- ------------------------------------------------------------
-- 审计域
-- ------------------------------------------------------------

-- 认证事件审计（追加写；只记事件/邮箱/IP/时间/结果，不记密码/验证码/令牌/正文）
CREATE TABLE IF NOT EXISTS `auth_event` (
    `id`          BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
    `event_type`  VARCHAR(30)  NOT NULL COMMENT '事件类型: REGISTER/LOGIN/REFRESH/RESET/LOCK/DISABLE/REVOKE/EMAIL_SEND/BETA_USE',
    `user_id`     BIGINT UNSIGNED NULL COMMENT '关联用户(可空,如未注册阶段事件)',
    `email`       VARCHAR(255) NULL COMMENT '相关邮箱(脱敏后安全元数据)',
    `client_ip`   VARCHAR(64)  NULL COMMENT '客户端IP',
    `result`      VARCHAR(20)  NOT NULL COMMENT '结果: SUCCESS/FAILURE',
    `detail`      VARCHAR(500) NULL COMMENT '脱敏详情(不含敏感值)',
    `gmt_create`  DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP COMMENT '事件时间(追加写,不改不删)',
    PRIMARY KEY (`id`),
    KEY `idx_user_id` (`user_id`),
    KEY `idx_event_type_gmt` (`event_type`, `gmt_create`)
) ENGINE = InnoDB DEFAULT CHARSET = utf8mb4 COLLATE = utf8mb4_0900_ai_ci COMMENT = '认证事件审计';

-- 超级管理员（v0.3.3 启用，本批次建表占位）
CREATE TABLE IF NOT EXISTS `admin` (
    `id`             BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
    `username`       VARCHAR(64)  NOT NULL COMMENT '登录用户名,唯一',
    `email`          VARCHAR(255) NOT NULL COMMENT '邮箱(中台二次验证码用),唯一',
    `password_hash`  VARCHAR(100) NOT NULL COMMENT '密码哈希(bcrypt)',
    `status`         VARCHAR(20)  NOT NULL DEFAULT 'ACTIVE' COMMENT '状态: ACTIVE/DISABLED',
    `is_deleted`     TINYINT UNSIGNED NOT NULL DEFAULT 0,
    `gmt_create`     DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
    `gmt_modified`   DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
    PRIMARY KEY (`id`),
    UNIQUE KEY `uk_username` (`username`),
    UNIQUE KEY `uk_email` (`email`)
) ENGINE = InnoDB DEFAULT CHARSET = utf8mb4 COLLATE = utf8mb4_0900_ai_ci COMMENT = '超级管理员';

-- 管理员审计（v0.3.3 启用，本批次建表占位）
CREATE TABLE IF NOT EXISTS `admin_audit` (
    `id`           BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
    `admin_id`     BIGINT UNSIGNED NOT NULL,
    `action`       VARCHAR(50)  NOT NULL COMMENT '操作类型',
    `target`       VARCHAR(100) NULL COMMENT '操作目标',
    `reason`       VARCHAR(300) NULL COMMENT '操作原因(必填)',
    `client_ip`    VARCHAR(64)  NULL,
    `gmt_create`   DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP COMMENT '追加写',
    PRIMARY KEY (`id`),
    KEY `idx_admin_id_gmt` (`admin_id`, `gmt_create`)
) ENGINE = InnoDB DEFAULT CHARSET = utf8mb4 COLLATE = utf8mb4_0900_ai_ci COMMENT = '管理员审计';
