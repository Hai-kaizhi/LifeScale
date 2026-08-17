package com.lifescale.backend.account.dto.req;

import io.swagger.v3.oas.annotations.media.Schema;
import jakarta.validation.constraints.Email;
import jakarta.validation.constraints.NotBlank;
import lombok.Data;

/**
 * 密码重置请求（R-135 第一步：请求重置邮件）。
 *
 * 无论邮箱是否存在/已验证，请求页均显示相同成功结果，防账号枚举（R135-3）。
 */
@Data
@Schema(description = "密码重置请求（发送重置邮件）")
public class PasswordResetRequest {

    @Schema(description = "注册邮箱", requiredMode = Schema.RequiredMode.REQUIRED, example = "user@example.com")
    @NotBlank(message = "邮箱不能为空")
    @Email(message = "邮箱格式不正确")
    private String email;
}
