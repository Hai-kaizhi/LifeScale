package com.lifescale.backend.account.dto.req;

import io.swagger.v3.oas.annotations.media.Schema;
import jakarta.validation.constraints.Email;
import jakarta.validation.constraints.NotBlank;
import lombok.Data;

/**
 * 邮箱变更请求（R-137 第一步：发送新邮箱验证码）。
 *
 * 复用 R-130 邮箱验证通道（一次性凭据、10 分钟有效、60 秒冷却、多维限频）。
 */
@Data
@Schema(description = "邮箱变更请求（发送新邮箱验证码）")
public class EmailChangeRequest {

    @Schema(description = "新邮箱", requiredMode = Schema.RequiredMode.REQUIRED, example = "new@example.com")
    @NotBlank(message = "新邮箱不能为空")
    @Email(message = "邮箱格式不正确")
    private String newEmail;
}
