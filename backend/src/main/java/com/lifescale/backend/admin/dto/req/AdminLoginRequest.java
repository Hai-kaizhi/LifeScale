package com.lifescale.backend.admin.dto.req;

import io.swagger.v3.oas.annotations.media.Schema;
import jakarta.validation.constraints.NotBlank;
import lombok.Data;

/**
 * 管理员登录请求（账号密码一步登录）。
 */
@Data
@Schema(description = "管理员登录请求")
public class AdminLoginRequest {

    @Schema(description = "管理员用户名", requiredMode = Schema.RequiredMode.REQUIRED, example = "admin")
    @NotBlank(message = "用户名不能为空")
    private String username;

    @Schema(description = "密码", requiredMode = Schema.RequiredMode.REQUIRED, example = "admin123456")
    @NotBlank(message = "密码不能为空")
    private String password;
}
