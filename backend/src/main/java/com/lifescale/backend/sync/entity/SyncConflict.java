package com.lifescale.backend.sync.entity;

import com.baomidou.mybatisplus.annotation.TableName;
import lombok.Data;
import lombok.EqualsAndHashCode;

/**
 * 同步冲突（双方内容保全，标记待裁决）。
 *
 * 对应 sync_conflict 表（V5 迁移）。R-144（双方有内容时展示冲突且不静默选边）。
 * 本版本只记录与展示冲突，裁决 UI 留后续小版本。
 */
@Data
@EqualsAndHashCode(callSuper = true)
@TableName("sync_conflict")
public class SyncConflict extends SyncBaseEntity {

    /** 关联 sync_vault.vault_id */
    private String vaultId;

    /** 关联的稳定对象身份 */
    private String objectId;

    /** 冲突发生的相对路径 */
    private String path;

    /** 冲突类型：CONTENT / BINARY / DELETE_EDIT / PATH */
    private String conflictType;

    /** 共同基线版本 */
    private Long baselineVersion;

    /** 本地侧版本 */
    private Long localVersion;

    /** 远端侧版本 */
    private Long remoteVersion;

    /** 已安全落盘的本地候选正文 */
    private String candidateObjectKey;
    private String candidateContentHash;
    private Long candidateSize;
    private String candidateMediaType;
    private String candidateDeviceId;
    private String candidatePlatform;
    private String candidatePreviousPath;
    private String mutationId;

    /** 解决状态：PENDING / RESOLVED */
    private String resolveStatus;

    /** 另存为或路径裁决后的实际路径 */
    private String resolvedPath;
}
