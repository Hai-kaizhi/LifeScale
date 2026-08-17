-- ============================================================
-- LifeScale 同步域配额覆盖（V8）
-- 范围：sync_vault 加 quota_override 列（管理员 per-vault 配额配置，R-156）
-- 依据：v0.4.1 PRD R-156 中台配额配置
-- 设计：
--   - quota_override 为 NULL 时用全局默认额度（lifescale.sync.quota-bytes）；
--   - 非 NULL 时用覆盖值（管理员按账号设置，调整后客户端下次同步生效）。
--   - 客户端配额查询（GET /sync/quota）返回 max(used, quota_override) 的 limit。
-- ============================================================

ALTER TABLE `sync_vault`
    ADD COLUMN `quota_override` BIGINT UNSIGNED NULL COMMENT '管理员覆盖配额(字节,NULL=用全局默认)' AFTER `quota_used`;
