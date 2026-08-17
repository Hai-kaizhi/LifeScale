package com.lifescale.backend.account.dto.resp;

import io.swagger.v3.oas.annotations.media.Schema;
import lombok.AllArgsConstructor;
import lombok.Builder;
import lombok.Data;

/**
 * 令牌刷新成功响应（R-133 滚动轮换）。
 *
 * 刷新成功即作废旧刷新令牌、签发新的访问令牌 + 刷新令牌。
 */
@Data
@Builder
@AllArgsConstructor
@Schema(description = "令牌刷新成功响应")
public class RefreshResponse {

    @Schema(description = "新的访问令牌（HS256，有效期30分钟）")
    private String accessToken;

    @Schema(description = "新的刷新令牌（旧令牌已作废）")
    private String refreshToken;

    @Schema(description = "刷新令牌有效期（秒）", example = "2592000")
    private long refreshTokenTtl;

    @Schema(description = "令牌类型", example = "Bearer")
    private String tokenType;
}
