package com.lifescale.backend.sync.entity;

import com.baomidou.mybatisplus.annotation.TableName;
import lombok.Data;
import lombok.EqualsAndHashCode;

/**
 * 文件对象（稳定对象身份与当前相对路径）。
 *
 * 对应 sync_file_object 表（V5 迁移）。R-INF-209。
 */
@Data
@EqualsAndHashCode(callSuper = true)
@TableName("sync_file_object")
public class SyncFileObject extends SyncBaseEntity {

    /** 关联 sync_vault.vault_id */
    private String vaultId;

    /** 对象稳定身份（obj_ 前缀短码），全局唯一 */
    private String objectId;

    /** 仓库内规范化相对路径 */
    private String normalizedPath;

    /** 当前服务端版本号（0=无版本） */
    private Long currentVersion;

    /** 是否删除：0否 1是（tombstone 标记） */
    private Integer isDeleted;
}
