-- V3: 对外用户标识 uuid → user_code（列改名，不改类型/宽度）
-- 原 uuid 为 36 位标准 UUID，过长且不友好；改为 8 位纯字母数字短码（参考 QQ 号友好度）。
-- 本项目尚未投入使用，无存量数据需迁移；为兼容可能的测试残留数据，保留原列宽 CHAR(36) 不收窄，
-- 仅改列名与唯一索引名。新用户由 UserCodeGenerator 生成 8 位短码，旧数据（如有）保持原值不截断。
--
-- 字段语义：user_code 是面向用户展示的不可变对外标识（非数据库主键 id），
-- 由 UserCodeGenerator 生成（SecureRandom + 剔除易混淆字符的 Base62 变体），数据库唯一索引兜底防重复。

ALTER TABLE `user`
    CHANGE COLUMN `uuid` `user_code` CHAR(36) NOT NULL COMMENT '对外用户码（8位纯字母数字短码，非主键）';

ALTER TABLE `user`
    DROP KEY `uk_uuid`,
    ADD UNIQUE KEY `uk_user_code` (`user_code`);
