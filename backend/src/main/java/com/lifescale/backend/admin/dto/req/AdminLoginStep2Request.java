package com.lifescale.backend.admin.dto.req;

import io.swagger.v3.oas.annotations.media.Schema;
import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.Size;
import lombok.Data;

/**
 * 管理员登录第二步请求（R-140）：二次邮箱验证码。
 *
 * 第一步通过后服务端向管理员邮箱发送 6 位验证码；第二步提交验证码完成登录。
 */
@Data
@Schema(description = "管理员登录第二步（二次邮箱验证码）")
public class AdminLoginStep2Request {

    @Schema(description = "管理员用户名（与第一步一致）", requiredMode = Schema.RequiredMode.REQUIRED, example = "admin")
    @NotBlank(message = "用户名不能为空")
    private String username;

    @Schema(description = "二次邮箱验证码（6 位数字）", requiredMode = Schema.RequiredMode.REQUIRED, example = "123456")
    @NotBlank(message = "验证码不能为空")
    @Size(min = 6, max = 6, message = "验证码为 6 位数字")
    private String code;
}
