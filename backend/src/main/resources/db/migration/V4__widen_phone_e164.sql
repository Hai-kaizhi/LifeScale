-- V4: 扩大 phone_e164 列宽，支持删除用户时加后缀释放唯一索引
-- 原 VARCHAR(20) 仅够 E.164 标准号；删除用户时需加 .deleted-{id} 后缀释放 uk_phone_e164，
-- 原 20 字符放不下后缀。扩到 VARCHAR(40) 兼顾 E.164 号 + 后缀。
ALTER TABLE `user_phone`
    MODIFY COLUMN `phone_e164` VARCHAR(40) NOT NULL COMMENT 'E.164 规范手机号,全局唯一';
