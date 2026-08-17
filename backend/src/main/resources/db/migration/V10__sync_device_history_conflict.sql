-- ============================================================
-- LifeScale v0.4.1 同步收口（V10）
-- 设备来源版本历史、稳定冲突候选与 MOVE revision。
-- ============================================================

ALTER TABLE `sync_file_version`
    ADD COLUMN `source_device_id` VARCHAR(128) NULL COMMENT '提交设备稳定标识' AFTER `parent_version`,
    ADD COLUMN `source_platform` VARCHAR(30) NULL COMMENT '提交平台 DESKTOP/ANDROID' AFTER `source_device_id`,
    ADD COLUMN `history_visible` TINYINT UNSIGNED NOT NULL DEFAULT 0 COMMENT '是否为用户可见跨设备历史' AFTER `source_platform`,
    ADD KEY `idx_vault_history` (`vault_id`, `history_visible`, `gmt_create`);

-- 兼容历史数据：90 天内的非当前版本先作为来源未知历史保留；当前版本永不标记为历史。
UPDATE `sync_file_version` v
LEFT JOIN `sync_file_object` o
       ON o.`object_id` = v.`object_id` AND o.`vault_id` = v.`vault_id`
SET v.`history_visible` = CASE
    WHEN o.`current_version` = v.`version_no` THEN 0
    WHEN v.`gmt_create` >= DATE_SUB(NOW(), INTERVAL 90 DAY) THEN 1
    ELSE 0
END;

ALTER TABLE `sync_revision`
    ADD COLUMN `source_device_id` VARCHAR(128) NULL COMMENT '变更来源设备' AFTER `size`,
    ADD COLUMN `previous_path` VARCHAR(512) NULL COMMENT 'MOVE 前路径' AFTER `source_device_id`;

ALTER TABLE `sync_conflict`
    ADD COLUMN `object_id` VARCHAR(40) NULL COMMENT '稳定对象身份' AFTER `vault_id`,
    ADD COLUMN `candidate_object_key` VARCHAR(384) NULL COMMENT '本地候选正文对象键' AFTER `remote_version`,
    ADD COLUMN `candidate_content_hash` CHAR(16) NULL COMMENT '本地候选正文指纹' AFTER `candidate_object_key`,
    ADD COLUMN `candidate_size` BIGINT UNSIGNED NULL COMMENT '本地候选字节数' AFTER `candidate_content_hash`,
    ADD COLUMN `candidate_media_type` VARCHAR(64) NULL COMMENT '本地候选媒体类型' AFTER `candidate_size`,
    ADD COLUMN `candidate_device_id` VARCHAR(128) NULL COMMENT '候选来源设备' AFTER `candidate_media_type`,
    ADD COLUMN `candidate_platform` VARCHAR(30) NULL COMMENT '候选来源平台' AFTER `candidate_device_id`,
    ADD COLUMN `candidate_previous_path` VARCHAR(512) NULL COMMENT 'PATH 冲突的移动前路径' AFTER `candidate_platform`,
    ADD COLUMN `mutation_id` VARCHAR(128) NULL COMMENT '候选提交幂等键' AFTER `candidate_previous_path`,
    ADD COLUMN `resolved_path` VARCHAR(512) NULL COMMENT '另存为或路径裁决结果' AFTER `resolve_status`,
    ADD UNIQUE KEY `uk_conflict_mutation` (`mutation_id`);
