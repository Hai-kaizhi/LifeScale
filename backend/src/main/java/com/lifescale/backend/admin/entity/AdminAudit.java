package com.lifescale.backend.admin.entity;

import com.baomidou.mybatisplus.annotation.IdType;
import com.baomidou.mybatisplus.annotation.TableId;
import com.baomidou.mybatisplus.annotation.TableName;
import lombok.Data;

import java.time.LocalDateTime;

/**
 * 管理员操作审计（admin_audit 表，追加写）。
 *
 * 与 auth_event 不同：本表记录管理员在中台的管理操作（禁用用户/停用码/强制撤销等），
 * 是 R-141/R-142/R-143 管理员处置的可追溯证据。追加写，不可改写删除单条。
 * 不含 is_deleted/gmt_modified（与 auth_event 一致，仅 gmt_create）。
 */
@Data
@TableName("admin_audit")
public class AdminAudit {

    @TableId(type = IdType.AUTO)
    private Long id;

    /** 操作管理员 ID */
    private Long adminId;

    /** 操作类型（如 DISABLE_USER / ENABLE_USER / UNLOCK_USER / DISABLE_BETA_CODE / FORCE_REVOKE / QUERY_AUDIT 等） */
    private String action;

    /** 操作目标（用户码 userCode / 内测码 ID / 会话 jti 等） */
    private String target;

    /** 操作原因（必填） */
    private String reason;

    /** 处置结果 SUCCESS / FAILURE */
    private String result;

    /** 客户端 IP */
    private String clientIp;

    /** 创建时间（追加写） */
    private LocalDateTime gmtCreate;
}
