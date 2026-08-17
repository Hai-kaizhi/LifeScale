package com.lifescale.backend.account.dto.resp;

import io.swagger.v3.oas.annotations.media.Schema;
import lombok.AllArgsConstructor;
import lombok.Builder;
import lombok.Data;

/**
 * 注册成功响应（R130-10：建号即进入登录态）。
 *
 * 返回访问令牌 + 刷新令牌 + 用户资料。客户端可直接使用 accessToken 访问受保护资源，
 * refreshToken 用于后续刷新（刷新轮换完整流程在 v0.3.1 R-133）。
 */
@Data
@Builder
@AllArgsConstructor
@Schema(description = "注册成功响应")
public class RegisterResponse {

    @Schema(description = "访问令牌（HS256，有效期30分钟）")
    private String accessToken;

    @Schema(description = "刷新令牌（有效期30天，滚动轮换）")
    private String refreshToken;

    @Schema(description = "刷新令牌有效期（秒）", example = "2592000")
    private long refreshTokenTtl;

    @Schema(description = "令牌类型", example = "Bearer")
    private String tokenType;

    @Schema(description = "用户资料")
    private UserinfoResponse user;
}
