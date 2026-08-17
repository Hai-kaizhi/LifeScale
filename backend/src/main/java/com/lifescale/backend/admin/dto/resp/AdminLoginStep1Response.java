package com.lifescale.backend.admin.dto.resp;

import io.swagger.v3.oas.annotations.media.Schema;
import lombok.AllArgsConstructor;
import lombok.Builder;
import lombok.Data;

/**
 * 管理员登录第一步响应（R-140）。
 *
 * 第一步成功后返回（不泄露账号存在性：第一步失败也返回相同结构，仅 message 不同由异常体表达）。
 */
@Data
@Builder
@AllArgsConstructor
@Schema(description = "管理员登录第一步响应")
public class AdminLoginStep1Response {

    @Schema(description = "验证码有效期（秒）", example = "600")
    private long expireIn;

    @Schema(description = "下一步提示", example = "已向管理员邮箱发送二次验证码，请查收")
    private String message;
}
