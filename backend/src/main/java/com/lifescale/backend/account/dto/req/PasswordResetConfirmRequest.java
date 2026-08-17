package com.lifescale.backend.account.dto.req;

import io.swagger.v3.oas.annotations.media.Schema;
import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.Size;
import lombok.Data;

/**
 * 密码重置确认请求（R-135 第二步：凭重置令牌设置新密码）。
 *
 * 重置令牌一次性、10 分钟有效（R135-1）；新密码不能与当前密码相同（R135-5）。
 */
@Data
@Schema(description = "密码重置确认（设置新密码）")
public class PasswordResetConfirmRequest {

    @Schema(description = "一次性重置令牌", requiredMode = Schema.RequiredMode.REQUIRED)
    @NotBlank(message = "重置令牌不能为空")
    private String resetToken;

    @Schema(description = "新密码（8~20字符，至少含字母和数字）", requiredMode = Schema.RequiredMode.REQUIRED, example = "NewPass1234")
    @NotBlank(message = "新密码不能为空")
    @Size(min = 8, max = 20, message = "密码长度需为8~20字符")
    private String newPassword;
}
