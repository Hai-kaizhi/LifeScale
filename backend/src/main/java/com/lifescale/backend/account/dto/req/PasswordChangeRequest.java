package com.lifescale.backend.account.dto.req;

import io.swagger.v3.oas.annotations.media.Schema;
import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.Size;
import lombok.Data;

/**
 * 修改密码请求（R-136，已登录用户校验原密码后修改）。
 *
 * 必须先校验原密码（R136-1）；新密码不能与当前密码相同（R136-2）；
 * 成功后撤销除当前设备外全部会话（R136-3）。
 */
@Data
@Schema(description = "修改密码请求")
public class PasswordChangeRequest {

    @Schema(description = "原密码", requiredMode = Schema.RequiredMode.REQUIRED)
    @NotBlank(message = "原密码不能为空")
    private String oldPassword;

    @Schema(description = "新密码（8~20字符，至少含字母和数字）", requiredMode = Schema.RequiredMode.REQUIRED, example = "NewPass1234")
    @NotBlank(message = "新密码不能为空")
    @Size(min = 8, max = 20, message = "密码长度需为8~20字符")
    private String newPassword;
}
