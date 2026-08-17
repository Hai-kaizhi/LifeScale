package com.lifescale.backend.account.dto.req;

import io.swagger.v3.oas.annotations.media.Schema;
import jakarta.validation.constraints.Email;
import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.Size;
import lombok.Data;

/**
 * 邮箱变更确认请求（R-137 第二步：凭验证码原子替换邮箱）。
 *
 * 新邮箱成登录标识、旧邮箱不能再登录；新邮箱被占用拒绝且原邮箱保持有效。
 */
@Data
@Schema(description = "邮箱变更确认（凭验证码替换邮箱）")
public class EmailChangeConfirmRequest {

    @Schema(description = "新邮箱", requiredMode = Schema.RequiredMode.REQUIRED, example = "new@example.com")
    @NotBlank(message = "新邮箱不能为空")
    @Email(message = "邮箱格式不正确")
    private String newEmail;

    @Schema(description = "邮箱验证码（6 位数字）", requiredMode = Schema.RequiredMode.REQUIRED, example = "123456")
    @NotBlank(message = "验证码不能为空")
    @Size(min = 6, max = 6, message = "验证码为 6 位数字")
    private String code;
}
