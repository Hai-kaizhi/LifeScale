-- ============================================================
-- LifeScale 同步域补丁迁移（V6）
-- 范围：sync_conflict 补 is_deleted 列（V5 遗漏，SyncConflict 继承 SyncBaseEntity 需逻辑删除列）
-- 依据：SyncConflict extends SyncBaseEntity（@TableLogic isDeleted），表需对应列
-- 规范：逻辑删除列 is_deleted TINYINT UNSIGNED DEFAULT 0
-- ============================================================

ALTER TABLE `sync_conflict`
    ADD COLUMN `is_deleted` TINYINT UNSIGNED NOT NULL DEFAULT 0 COMMENT '逻辑删除: 0否 1是'
    AFTER `resolve_status`;
