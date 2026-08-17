package com.lifescale.backend.audit.service;

/**
 * 认证事件类型（auth_event.event_type 枚举值）。
 */
public enum AuditEventType {

    REGISTER,
    LOGIN,
    REFRESH,
    RESET,
    LOCK,
    DISABLE,
    REVOKE,
    EMAIL_SEND,
    BETA_USE,

    // ===== v0.4.0 云同步事件（R-INF-209 / R-144） =====
    /** 仓库初始化（首次开启同步时建立云端仓库） */
    SYNC_VAULT_INIT,
    /** 首次分析（上传/恢复/合并路径判定） */
    SYNC_ANALYSIS,
    /** 对象上传成功提交（写入元数据与版本） */
    SYNC_UPLOAD,
    /** 首次恢复下载并校验启用 */
    SYNC_RESTORE,
    /** 关闭云同步（仅停止，保留云端数据） */
    SYNC_PAUSE,
    /** 关闭云同步并清除云端数据（软清除） */
    SYNC_CLEAR,
    /** 管理员调整账号配额（R-156，记录操作者/目标/调整前后额度） */
    SYNC_QUOTA_CONFIG
}
