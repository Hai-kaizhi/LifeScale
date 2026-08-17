package com.lifescale.backend.common.security;

import lombok.AllArgsConstructor;
import lombok.Getter;

import java.io.Serializable;
import java.security.Principal;

/**
 * 鉴权后的管理员主体（v0.3.2 R-140 中台 JWT 鉴权填充）。
 *
 * 携带管理员 ID 与用户名，供中台受保护接口（用户管理/内测码/审计）从 SecurityContext 读取当前管理员。
 * 与 {@link AuthenticatedUser} 隔离（不同 role、不同 audience）。
 */
@Getter
@AllArgsConstructor
public class AuthenticatedAdmin implements Principal, Serializable {

    private final Long adminId;
    private final String username;

    @Override
    public String getName() {
        return username;
    }
}
