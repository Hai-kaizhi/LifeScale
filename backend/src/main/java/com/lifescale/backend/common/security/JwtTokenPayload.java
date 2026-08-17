package com.lifescale.backend.common.security;

import lombok.AllArgsConstructor;
import lombok.Builder;
import lombok.Data;
import lombok.NoArgsConstructor;

/**
 * JWT 令牌载荷（业务语义层封装，供签发/解析使用）。
 *
 * 完整刷新轮换与重放检测编排属 v0.3.1 R-133；本批次提供签发/校验能力。
 */
@Data
@Builder
@NoArgsConstructor
@AllArgsConstructor
public class JwtTokenPayload {

    /** JWT ID（唯一标识，对应会话 jti） */
    private String jti;

    /** 用户码 userCode（subject，对外不可变标识） */
    private String subject;

    /** 用户 ID */
    private Long userId;

    /** 平台 */
    private String platform;

    /** 设备 ID */
    private String deviceId;

    /** 令牌类型：ACCESS / REFRESH */
    private String tokenType;

    /** 签发时间（epoch 秒） */
    private long issuedAt;

    /** 过期时间（epoch 秒） */
    private long expiresAt;
}
