package com.lifescale.backend.account.dto.resp;

import io.swagger.v3.oas.annotations.media.Schema;
import lombok.AllArgsConstructor;
import lombok.Builder;
import lombok.Data;

/**
 * 登录成功响应（R-132）。
 *
 * 字段结构与 {@link RegisterResponse} 一致（访问令牌 + 刷新令牌 + 用户资料），
 * 便于双客户端复用同一套令牌持久化逻辑。
 */
@Data
@Builder
@AllArgsConstructor
@Schema(description = "登录成功响应")
public class LoginResponse {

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
