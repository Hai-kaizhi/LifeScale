-- ============================================================
-- LifeScale 同步域目录条目（V9）
-- 范围：sync_dir 表（空目录同步，R-145/R-147 扩展）
-- 依据：v0.4.1 需求——移动端知识库与桌面端必须完全同步（含空目录）
-- 设计：
--   - 空目录（无任何子文件/子目录）作为独立条目同步；
--   - path 为仓库内目录相对路径，以 "/" 结尾（与文件路径区分）；
--   - 目录无内容对象，仅记录存在性；文件到达时目录自然创建，目录删除标记 is_deleted；
--   - revision 记录 kind=DIR_UPSERT / DIR_DELETE，与其他变更同一游标序列；
--   - 仅同步"空目录"（含子内容的目录由文件路径隐含，无需单独条目），
--     避免目录清单冗余；删除目录时若其下有文件，由文件删除逻辑覆盖。
-- 规范落地：与 V5/V7 一致（bigint unsigned auto_increment、utf8mb4、无外键、索引前缀）。
-- ============================================================

CREATE TABLE IF NOT EXISTS `sync_dir` (
    `id`          BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
    `vault_id`    VARCHAR(40)  NOT NULL COMMENT '关联 sync_vault.vault_id',
    `path`        VARCHAR(512) NOT NULL COMMENT '仓库内目录相对路径(以/结尾,限512)',
    `is_deleted`  TINYINT UNSIGNED NOT NULL DEFAULT 0 COMMENT '是否删除: 0否 1是',
    `gmt_create`  DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP,
    `gmt_modified` DATETIME    NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
    PRIMARY KEY (`id`),
    UNIQUE KEY `uk_vault_dir` (`vault_id`, `path`),
    KEY `idx_vault_dir` (`vault_id`)
) ENGINE = InnoDB DEFAULT CHARSET = utf8mb4 COLLATE = utf8mb4_0900_ai_ci COMMENT = '同步空目录条目(完全同步)';
