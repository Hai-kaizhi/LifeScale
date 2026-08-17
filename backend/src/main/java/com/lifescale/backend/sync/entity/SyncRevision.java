package com.lifescale.backend.sync.entity;

import com.baomidou.mybatisplus.annotation.IdType;
import com.baomidou.mybatisplus.annotation.TableField;
import com.baomidou.mybatisplus.annotation.TableId;
import com.baomidou.mybatisplus.annotation.TableName;
import lombok.Data;

import java.io.Serializable;
import java.time.LocalDateTime;

/**
 * 同步变更序列（revision 游标模型，v0.4.1 新增，R-145/R-147）。
 *
 * 对应 sync_revision 表（V7 迁移）。追加写不改不删，不继承 SyncBaseEntity。
 *
 * revision 与 mutationId 解耦：mutationId（sync_mutation）是客户端去重键，
 * revision（本表）是仓库级单调递增状态序列号，每次产生可观察状态变更分配一个 rev。
 * 游标 = 客户端最后确认的 rev，GET /sync/changes?cursor=N 返回 rev>N 的 changeset。
 */
@Data
@TableName("sync_revision")
public class SyncRevision implements Serializable {

    @TableId(type = IdType.AUTO)
    private Long id;

    /** 关联 sync_vault.vault_id */
    private String vaultId;

    /** 仓库级单调递增版本号（从 1 开始） */
    private Long rev;

    /** 关联 sync_file_object.object_id（删除场景可为空） */
    private String objectId;

    /** 变更类型：UPSERT / DELETE / MOVE / DIR_UPSERT / DIR_DELETE */
    private String kind;

    /** 对应 sync_file_version.version_no（DELETE 时为空） */
    private Long versionNo;

    /** 仓库内规范化相对路径（限 512） */
    private String path;

    /** 内容指纹 FNV-1a 64-bit（UPSERT 携带，DELETE 为空） */
    private String contentHash;

    /** 内容字节数（UPSERT 携带） */
    private Long size;

    /** 变更来源设备（用于客户端忽略自己的回声） */
    private String sourceDeviceId;

    /** MOVE 前路径，其余类型为空 */
    private String previousPath;

    @TableField(value = "gmt_create")
    private LocalDateTime gmtCreate;
}
