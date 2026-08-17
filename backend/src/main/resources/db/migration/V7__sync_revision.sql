-- ============================================================
-- LifeScale 同步域增量同步游标（V7）
-- 范围：sync_revision 变更序列表（仓库级单调递增 revision）
-- 依据：v0.4.1 PRD R-145/R-147 增量同步闭环（业界 revision/changeset 模型）
-- 设计：
--   - revision 与 mutationId 解耦：mutationId 是客户端去重键，revision 是仓库状态序列号
--   - 每次产生可观察状态变更（新增/修改版本、删除 tombstone）分配一个仓库级单调 rev
--   - 游标 = 客户端最后确认的 rev；GET /sync/changes?cursor=N 返回 rev>N 的 changeset
--   - 客户端全部应用成功后推进本地游标；服务端游标由 vault.cursor 记录（沿用既有字段）
-- 规范落地：与 V5 一致（bigint unsigned auto_increment、utf8mb4、无外键、索引前缀）
-- ============================================================

CREATE TABLE IF NOT EXISTS `sync_revision` (
    `id`          BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
    `vault_id`    VARCHAR(40)  NOT NULL COMMENT '关联 sync_vault.vault_id',
    `rev`         BIGINT UNSIGNED NOT NULL COMMENT '仓库级单调递增版本号(从 1 开始)',
    `object_id`   VARCHAR(40)  NULL COMMENT '关联 sync_file_object.object_id(删除场景可为空)',
    `kind`        VARCHAR(20)  NOT NULL COMMENT '变更类型: UPSERT(新增/修改版本) / DELETE(删除)',
    `version_no`  BIGINT UNSIGNED NULL COMMENT '对应 sync_file_version.version_no(DELETE 时为空)',
    `path`        VARCHAR(512) NOT NULL COMMENT '仓库内规范化相对路径(限512)',
    `content_hash` CHAR(16)   NULL COMMENT '内容指纹 FNV-1a 64-bit(UPSERT 携带,DELETE 为空)',
    `size`        BIGINT UNSIGNED NULL COMMENT '内容字节数(UPSERT 携带)',
    `gmt_create`  DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (`id`),
    UNIQUE KEY `uk_vault_rev` (`vault_id`, `rev`),
    KEY `idx_vault_rev` (`vault_id`, `rev`)
) ENGINE = InnoDB DEFAULT CHARSET = utf8mb4 COLLATE = utf8mb4_0900_ai_ci COMMENT = '同步变更序列(revision游标模型)';

-- sync_vault.cursor 字段沿用（语义改为最后确认的 revision 数字串）。
-- 类型 VARCHAR(64) 已足够存数字串，无需改类型。
