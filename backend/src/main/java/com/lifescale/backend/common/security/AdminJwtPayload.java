package com.lifescale.backend.common.security;

import lombok.AllArgsConstructor;
import lombok.Builder;
import lombok.Data;
import lombok.NoArgsConstructor;

/**
 * 管理员 JWT 令牌载荷（v0.3.2 R-140 中台身份域）。
 *
 * 与用户 JWT（JwtTokenPayload）隔离：
 * - 独立 audience `lifescale-admin`（用户为 `lifescale-client`）；
 * - 携带 adminId / username，不携带 userId / platform。
 */
@Data
@Builder
@NoArgsConstructor
@AllArgsConstructor
public class AdminJwtPayload {

    /** JWT ID */
    private String jti;

    /** 管理员 ID */
    private Long adminId;

    /** 管理员用户名（subject） */
    private String username;

    /** 签发时间（epoch 秒） */
    private long issuedAt;

    /** 过期时间（epoch 秒） */
    private long expiresAt;
}
