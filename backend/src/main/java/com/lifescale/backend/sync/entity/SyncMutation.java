package com.lifescale.backend.sync.entity;

import com.baomidou.mybatisplus.annotation.IdType;
import com.baomidou.mybatisplus.annotation.TableField;
import com.baomidou.mybatisplus.annotation.TableId;
import com.baomidou.mybatisplus.annotation.TableName;
import lombok.Data;

import java.io.Serializable;
import java.time.LocalDateTime;

/**
 * 变更提交记录（mutationId 全局唯一幂等键）。
 *
 * 对应 sync_mutation 表（V5 迁移）。追加写不改不删，不继承 SyncBaseEntity。
 * 重复 mutationId 由唯一索引 uk_mutation_id 兜底去重（RINF209-4 幂等）。
 */
@Data
@TableName("sync_mutation")
public class SyncMutation implements Serializable {

    @TableId(type = IdType.AUTO)
    private Long id;

    /** 全局唯一幂等键（客户端生成） */
    private String mutationId;

    /** 关联 sync_vault.vault_id */
    private String vaultId;

    /** 关联 sync_file_object.object_id（可为空，初始化场景） */
    private String objectId;

    /** 操作类型：UPLOAD / RESTORE / MERGE_INIT */
    private String operation;

    /** 提交时声明的基线版本 */
    private Long baseVersion;

    /** 提交会话 jti（关联 session） */
    @TableField("session_jti")
    private String sessionJti;

    /** 处理结果：APPLIED / DUPLICATED */
    private String result;

    @TableField(value = "gmt_create")
    private LocalDateTime gmtCreate;
}
