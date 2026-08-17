package com.lifescale.backend.account.entity;

import com.baomidou.mybatisplus.annotation.TableName;
import lombok.Data;
import lombok.EqualsAndHashCode;

import java.time.LocalDateTime;

/**
 * 会话。刷新令牌链可撤销；状态：ACTIVE / ROTATED / REVOKED / EXPIRED。
 */
@Data
@EqualsAndHashCode(callSuper = true)
@TableName("session")
public class Session extends BaseEntity {

    private Long userId;

    /** JWT ID，访问令牌唯一标识 */
    private String jti;

    /** 刷新令牌哈希(存哈希不存原文) */
    private String refreshTokenHash;

    private String deviceId;

    /** 平台: DESKTOP / ANDROID / WEB */
    private String platform;

    private String clientIp;

    /** 状态: ACTIVE / ROTATED / REVOKED / EXPIRED */
    private String status;

    private LocalDateTime gmtActive;

    /** 会话过期时间(刷新令牌链最长30天) */
    private LocalDateTime gmtExpire;

    private LocalDateTime gmtRevoked;

    private String revokeReason;
}
