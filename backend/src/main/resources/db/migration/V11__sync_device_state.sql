-- ============================================================
-- LifeScale v0.4.1 同步设备开关状态（V11）
--
-- sync_vault 描述账号级云端仓库生命周期；是否在某台设备开启同步必须单独记录。
-- 旧版本没有设备开关表，迁移时仅对已经完成过首次同步且仍有 ACTIVE 会话的设备
-- 做一次兼容回填。此后由 /sync/commit-baseline 与 /sync/disable 精确维护。
-- ============================================================

CREATE TABLE IF NOT EXISTS `sync_device_state` (
    `id`            BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
    `user_id`       BIGINT UNSIGNED NOT NULL COMMENT '关联 user.id（应用层维护）',
    `device_id`     VARCHAR(128) NOT NULL COMMENT '登录会话中的稳定设备标识',
    `platform`      VARCHAR(30) NOT NULL DEFAULT 'UNKNOWN' COMMENT 'DESKTOP/ANDROID/UNKNOWN',
    `enabled`       TINYINT UNSIGNED NOT NULL DEFAULT 0 COMMENT '该设备是否已开启同步',
    `enabled_at`    DATETIME NULL COMMENT '最近一次开启时间',
    `disabled_at`   DATETIME NULL COMMENT '最近一次关闭时间',
    `last_seen_at`  DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP COMMENT '最近同步设置活动时间',
    `is_deleted`    TINYINT UNSIGNED NOT NULL DEFAULT 0,
    `gmt_create`    DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
    `gmt_modified`  DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
    PRIMARY KEY (`id`),
    UNIQUE KEY `uk_user_device` (`user_id`, `device_id`),
    KEY `idx_user_enabled` (`user_id`, `enabled`)
) ENGINE = InnoDB DEFAULT CHARSET = utf8mb4 COLLATE = utf8mb4_0900_ai_ci
  COMMENT = '账号下各设备的云同步开关状态';

-- 兼容旧客户端：旧 revision 没有 source_device_id 时无法精确反推设备，只回填活跃会话。
INSERT INTO `sync_device_state`
    (`user_id`, `device_id`, `platform`, `enabled`, `enabled_at`, `last_seen_at`)
SELECT v.`user_id`, s.`device_id`, MAX(s.`platform`), 1,
       COALESCE(v.`first_synced_at`, MIN(s.`gmt_create`)), MAX(s.`gmt_active`)
FROM `sync_vault` v
JOIN `session` s ON s.`user_id` = v.`user_id`
WHERE v.`first_synced_at` IS NOT NULL
  AND v.`status` IN ('SYNCED', 'PAUSED', 'EMPTY')
  AND s.`status` = 'ACTIVE'
  AND s.`device_id` IS NOT NULL
  AND s.`device_id` <> ''
GROUP BY v.`user_id`, s.`device_id`
ON DUPLICATE KEY UPDATE
    `platform` = VALUES(`platform`),
    `enabled` = 1,
    `enabled_at` = COALESCE(`sync_device_state`.`enabled_at`, VALUES(`enabled_at`)),
    `last_seen_at` = GREATEST(`sync_device_state`.`last_seen_at`, VALUES(`last_seen_at`));
