-- V2: 中台管理员登录与二次验证支持列（R-140，v0.3.2 启用 admin / admin_audit 占位表）
-- 承接 V1__init.sql 中 admin / admin_audit 建表占位，补充登录失败锁定、密码修改时间、二次验证码字段。

-- admin 表：登录失败计数 + 锁定 + 密码修改时间 + 二次邮箱验证码（哈希+过期）
ALTER TABLE `admin`
    ADD COLUMN `login_fail_count` INT UNSIGNED NOT NULL DEFAULT 0 COMMENT '连续登录失败次数' AFTER `status`,
    ADD COLUMN `lock_until` DATETIME NULL COMMENT '锁定到期时间(临时锁定,5次失败锁30分钟)' AFTER `login_fail_count`,
    ADD COLUMN `password_modified_at` DATETIME NULL COMMENT '密码修改时间' AFTER `password_hash`,
    ADD COLUMN `two_factor_code_hash` VARCHAR(100) NULL COMMENT '二次邮箱验证码哈希(一次性)' AFTER `email`,
    ADD COLUMN `two_factor_code_expire_at` DATETIME NULL COMMENT '二次验证码过期时间' AFTER `two_factor_code_hash`;

-- admin_audit 表：补充处置结果列（R-143 管理员操作审计记录结果）
ALTER TABLE `admin_audit`
    ADD COLUMN `result` VARCHAR(20) NULL COMMENT '处置结果 SUCCESS/FAILURE' AFTER `reason`;
