package com.lifescale.backend.admin.dto.resp;

import io.swagger.v3.oas.annotations.media.Schema;
import lombok.AllArgsConstructor;
import lombok.Builder;
import lombok.Data;

/**
 * 管理员登录第二步响应（R-140）：签发管理员访问令牌。
 *
 * 后台会话最长 8 小时（R140-5）；audience=lifescale-admin（与用户身份域隔离）。
 */
@Data
@Builder
@AllArgsConstructor
@Schema(description = "管理员登录第二步响应")
public class AdminLoginResponse {

    @Schema(description = "管理员访问令牌（audience=lifescale-admin，8 小时有效）")
    private String accessToken;

    @Schema(description = "令牌类型", example = "Bearer")
    private String tokenType;

    @Schema(description = "有效期（秒）", example = "28800")
    private long expiresIn;

    @Schema(description = "管理员用户名", example = "admin")
    private String username;
}
