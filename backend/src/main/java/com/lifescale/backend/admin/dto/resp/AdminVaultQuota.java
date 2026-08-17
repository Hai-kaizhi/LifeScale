package com.lifescale.backend.admin.dto.resp;

import lombok.Builder;
import lombok.Data;

import java.io.Serializable;

/**
 * 中台云同步仓库配额视图（v0.4.1 R-156）。
 *
 * 仅展示仓库状态、配额用量与覆盖值，不含任何文件/正文信息（毕业条件 6）。
 */
@Data
@Builder
public class AdminVaultQuota implements Serializable {

    /** 账号 ID */
    private Long userId;

    /** 仓库 ID */
    private String vaultId;

    /** 仓库状态（UNINITIALIZED/EMPTY/SYNCED/PAUSED/CLEARED） */
    private String status;

    /** 已用配额（字节，只计当前版本） */
    private Long quotaUsed;

    /** 管理员覆盖配额（字节，null=用全局默认） */
    private Long quotaOverride;

    /** 有效配额上限（override 优先，否则全局默认） */
    private Long quotaLimit;

    /** 仓库游标（最后确认 revision） */
    private String cursor;
}
