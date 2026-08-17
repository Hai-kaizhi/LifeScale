-- ============================================================
-- LifeScale 同步域基线迁移（V5）
-- 范围：同步域 6 表（vault / file_object / file_version / mutation / tombstone / conflict）
-- 依据：mysql 开发规范 + 云同步模块设计 §3.3 详细 ER（R-INF-209）
-- 规范落地：
--   - 主键 id (bigint unsigned auto_increment)
--   - gmt_create / gmt_modified (datetime) + is_deleted (逻辑删除 unsigned tinyint)
--   - utf8mb4 / utf8mb4_0900_ai_ci / InnoDB
--   - 无外键约束（应用层维护关系）
--   - 索引前缀 pk_ / uk_ / idx_，单表索引 ≤5
--   - 不存正文/附件/验证码/token；正文落在对象存储，本表只存元数据
-- ============================================================

-- ------------------------------------------------------------
-- 同步仓库（单仓库模型：一个账号一个云端仓库）
-- ------------------------------------------------------------
CREATE TABLE IF NOT EXISTS `sync_vault` (
    `id`            BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
    `user_id`       BIGINT UNSIGNED NOT NULL COMMENT '关联 user.id(应用层维护,无外键)',
    `vault_id`      VARCHAR(40)  NOT NULL COMMENT '仓库对外标识(vlt_ 前缀短码),全局唯一',
    `status`        VARCHAR(20)  NOT NULL DEFAULT 'UNINITIALIZED' COMMENT '仓库状态: UNINITIALIZED/EMPTY/SYNCED',
    `cursor`        VARCHAR(64)  NOT NULL DEFAULT '' COMMENT '已确认游标(单调位置)',
    `quota_used`    BIGINT UNSIGNED NOT NULL DEFAULT 0 COMMENT '当前内容配额占用(字节,只计当前版本)',
    `first_synced_at` DATETIME   NULL COMMENT '首次同步完成时间',
    `is_deleted`    TINYINT UNSIGNED NOT NULL DEFAULT 0 COMMENT '逻辑删除: 0否 1是',
    `gmt_create`    DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP COMMENT '创建时间',
    `gmt_modified`  DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP COMMENT '修改时间',
    PRIMARY KEY (`id`),
    UNIQUE KEY `uk_user_id` (`user_id`),
    UNIQUE KEY `uk_vault_id` (`vault_id`)
) ENGINE = InnoDB DEFAULT CHARSET = utf8mb4 COLLATE = utf8mb4_0900_ai_ci COMMENT = '同步仓库(单仓库模型)';

-- ------------------------------------------------------------
-- 文件对象（稳定对象身份与当前相对路径）
-- ------------------------------------------------------------
CREATE TABLE IF NOT EXISTS `sync_file_object` (
    `id`                BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
    `vault_id`          VARCHAR(40)  NOT NULL COMMENT '关联 sync_vault.vault_id',
    `object_id`         VARCHAR(40)  NOT NULL COMMENT '对象稳定身份(obj_ 前缀短码),全局唯一',
    `normalized_path`   VARCHAR(512) NOT NULL COMMENT '仓库内规范化相对路径(限512,utf8mb4索引安全)',
    `current_version`   BIGINT UNSIGNED NOT NULL DEFAULT 0 COMMENT '当前服务端版本号(0=无版本)',
    `is_deleted`        TINYINT UNSIGNED NOT NULL DEFAULT 0 COMMENT '是否删除: 0否 1是(tombstone 标记)',
    `gmt_create`        DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP,
    `gmt_modified`      DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
    PRIMARY KEY (`id`),
    UNIQUE KEY `uk_object_id` (`object_id`),
    UNIQUE KEY `uk_vault_path` (`vault_id`, `normalized_path`),
    KEY `idx_vault_id` (`vault_id`)
) ENGINE = InnoDB DEFAULT CHARSET = utf8mb4 COLLATE = utf8mb4_0900_ai_ci COMMENT = '文件对象(稳定身份+当前路径)';

-- ------------------------------------------------------------
-- 文件版本（每次 mutation 提交生成一个版本，保留 30 天窗口）
-- ------------------------------------------------------------
CREATE TABLE IF NOT EXISTS `sync_file_version` (
    `id`              BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
    `object_id`       VARCHAR(40)  NOT NULL COMMENT '关联 sync_file_object.object_id',
    `vault_id`        VARCHAR(40)  NOT NULL COMMENT '冗余仓库标识,便于按仓库范围查询',
    `version_no`      BIGINT UNSIGNED NOT NULL COMMENT '版本号(仓库内单调递增)',
    `content_hash`    CHAR(16)    NOT NULL COMMENT '内容指纹 FNV-1a 64-bit(16位hex)',
    `size`            BIGINT UNSIGNED NOT NULL DEFAULT 0 COMMENT '内容字节数',
    `media_type`      VARCHAR(64) NOT NULL DEFAULT 'application/octet-stream' COMMENT '媒体类型',
    `object_key`      VARCHAR(384) NOT NULL COMMENT '对象存储键 vaults/{vaultId}/objects/{objectId}/{versionNo}(限384)',
    `parent_version`  BIGINT UNSIGNED NULL COMMENT '父版本号(快照式回滚链)',
    `gmt_create`      DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP COMMENT '版本生成时间',
    PRIMARY KEY (`id`),
    UNIQUE KEY `uk_object_version` (`object_id`, `version_no`),
    KEY `idx_vault_version` (`vault_id`, `version_no`)
) ENGINE = InnoDB DEFAULT CHARSET = utf8mb4 COLLATE = utf8mb4_0900_ai_ci COMMENT = '文件版本(快照式,30天窗口)';

-- ------------------------------------------------------------
-- 变更提交记录（mutationId 全局唯一幂等键）
-- ------------------------------------------------------------
CREATE TABLE IF NOT EXISTS `sync_mutation` (
    `id`             BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
    `mutation_id`    VARCHAR(128) NOT NULL COMMENT '全局唯一幂等键(客户端生成)',
    `vault_id`       VARCHAR(40)  NOT NULL COMMENT '关联 sync_vault.vault_id',
    `object_id`      VARCHAR(40)  NULL COMMENT '关联 sync_file_object.object_id(可为空,初始化场景)',
    `operation`      VARCHAR(20)  NOT NULL COMMENT '操作类型: UPLOAD/RESTORE/MERGE_INIT',
    `base_version`   BIGINT UNSIGNED NOT NULL DEFAULT 0 COMMENT '提交时声明的基线版本',
    `session_jti`    VARCHAR(64)  NULL COMMENT '提交会话 jti(关联 session)',
    `result`         VARCHAR(20)  NOT NULL DEFAULT 'APPLIED' COMMENT '处理结果: APPLIED/DUPLICATED',
    `gmt_create`     DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (`id`),
    UNIQUE KEY `uk_mutation_id` (`mutation_id`),
    KEY `idx_vault_id` (`vault_id`)
) ENGINE = InnoDB DEFAULT CHARSET = utf8mb4 COLLATE = utf8mb4_0900_ai_ci COMMENT = '变更提交记录(幂等去重)';

-- ------------------------------------------------------------
-- 删除标记（tombstone，保留 30 天窗口）
-- ------------------------------------------------------------
CREATE TABLE IF NOT EXISTS `sync_tombstone` (
    `id`              BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
    `object_id`       VARCHAR(40)  NOT NULL COMMENT '关联 sync_file_object.object_id',
    `vault_id`        VARCHAR(40)  NOT NULL COMMENT '冗余仓库标识',
    `deleted_version` BIGINT UNSIGNED NOT NULL COMMENT '删除时的服务端版本号',
    `original_path`   VARCHAR(512) NOT NULL COMMENT '删除时原相对路径(限512)',
    `expire_at`       DATETIME     NOT NULL COMMENT '保留截止时间(30天)',
    `gmt_create`      DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (`id`),
    UNIQUE KEY `uk_object_id` (`object_id`),
    KEY `idx_vault_expire` (`vault_id`, `expire_at`)
) ENGINE = InnoDB DEFAULT CHARSET = utf8mb4 COLLATE = utf8mb4_0900_ai_ci COMMENT = '删除标记(30天窗口)';

-- ------------------------------------------------------------
-- 同步冲突（双方内容保全，标记待裁决）
-- ------------------------------------------------------------
CREATE TABLE IF NOT EXISTS `sync_conflict` (
    `id`                 BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
    `vault_id`           VARCHAR(40)  NOT NULL COMMENT '关联 sync_vault.vault_id',
    `path`               VARCHAR(512) NOT NULL COMMENT '冲突发生的相对路径(限512)',
    `conflict_type`      VARCHAR(20)  NOT NULL DEFAULT 'CONTENT' COMMENT '冲突类型: CONTENT/BINARY/DELETE_EDIT/PATH',
    `baseline_version`   BIGINT UNSIGNED NULL COMMENT '共同基线版本',
    `local_version`      BIGINT UNSIGNED NULL COMMENT '本地侧版本',
    `remote_version`     BIGINT UNSIGNED NULL COMMENT '远端侧版本',
    `resolve_status`     VARCHAR(20)  NOT NULL DEFAULT 'PENDING' COMMENT '解决状态: PENDING/RESOLVED',
    `gmt_create`         DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP,
    `gmt_modified`       DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
    PRIMARY KEY (`id`),
    KEY `idx_vault_path` (`vault_id`, `path`),
    KEY `idx_vault_status` (`vault_id`, `resolve_status`)
) ENGINE = InnoDB DEFAULT CHARSET = utf8mb4 COLLATE = utf8mb4_0900_ai_ci COMMENT = '同步冲突(双方保全,待裁决)';
