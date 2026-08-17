package com.lifescale.backend.common.security;

import lombok.AllArgsConstructor;
import lombok.Getter;

import java.io.Serializable;
import java.security.Principal;

/**
 * 鉴权后的用户主体（v0.3.1 JWT 鉴权过滤器填充）。
 *
 * 携带 JWT 解析出的 userId（主键）/ userCode（对外用户码）/ jti（当前会话）等必要信息，
 * 供受保护接口（修改密码、退出、/users/me 等）从 SecurityContext 读取当前用户。
 */
@Getter
@AllArgsConstructor
public class AuthenticatedUser implements Principal, Serializable {

    private final Long userId;
    private final String userCode;
    private final String jti;
    private final String platform;
    private final String deviceId;

    @Override
    public String getName() {
        return userCode;
    }
}
