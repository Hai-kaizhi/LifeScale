package com.lifescale.backend.admin.dto.req;

import io.swagger.v3.oas.annotations.media.Schema;
import jakarta.validation.constraints.NotBlank;
import lombok.Data;

/**
 * 管理员登录第一步请求（R-140）：账号 + 密码。
 *
 * 校验通过后发送二次邮箱验证码；不泄露账号存在性（统一提示"账号或密码错误"）。
 */
@Data
@Schema(description = "管理员登录第一步（账号密码）")
public class AdminLoginStep1Request {

    @Schema(description = "管理员用户名", requiredMode = Schema.RequiredMode.REQUIRED, example = "admin")
    @NotBlank(message = "用户名不能为空")
    private String username;

    @Schema(description = "密码", requiredMode = Schema.RequiredMode.REQUIRED, example = "admin123456")
    @NotBlank(message = "密码不能为空")
    private String password;
}
