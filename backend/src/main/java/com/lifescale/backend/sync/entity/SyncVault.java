package com.lifescale.backend.sync.entity;

import com.baomidou.mybatisplus.annotation.TableField;
import com.baomidou.mybatisplus.annotation.TableName;
import lombok.Data;
import lombok.EqualsAndHashCode;

import java.time.LocalDateTime;

/**
 * 同步仓库（单仓库模型：一个账号一个云端仓库）。
 *
 * 对应 sync_vault 表（V5 迁移）。R-INF-209 / R-144。
 *
 * 注意：`cursor` 是 MySQL 保留字，必须用 @TableField 显式加反引号转义，
 * 否则 MyBatis-Plus 自动生成的 SQL 会语法错误。
 */
@Data
@EqualsAndHashCode(callSuper = true)
@TableName("sync_vault")
public class SyncVault extends SyncBaseEntity {

    /** 关联 user.id（应用层维护，无外键） */
    private Long userId;

    /** 仓库对外标识（vlt_ 前缀短码），全局唯一 */
    private String vaultId;

    /** 仓库状态：UNINITIALIZED / EMPTY / SYNCED / PAUSED / CLEARED / DELETION_PENDING */
    private String status;

    /** 已确认游标（单调位置）。cursor 是 MySQL 保留字，显式反引号转义。 */
    @TableField("`cursor`")
    private String cursor;

    /** 当前内容配额占用（字节，只计当前版本） */
    private Long quotaUsed;

    /** 管理员覆盖配额（字节，null=用全局默认，R-156） */
    private Long quotaOverride;

    /** 首次同步完成时间 */
    @TableField("first_synced_at")
    private LocalDateTime firstSyncedAt;
}
