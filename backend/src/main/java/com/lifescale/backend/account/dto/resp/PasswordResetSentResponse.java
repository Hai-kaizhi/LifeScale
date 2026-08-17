package com.lifescale.backend.account.dto.resp;

import io.swagger.v3.oas.annotations.media.Schema;
import lombok.AllArgsConstructor;
import lombok.Builder;
import lombok.Data;

/**
 * 密码重置请求响应（R-135 第一步）。
 *
 * 防账号枚举：无论邮箱是否存在/已验证，均返回相同"已发送"结果（R135-3）。
 */
@Data
@Builder
@AllArgsConstructor
@Schema(description = "密码重置请求响应")
public class PasswordResetSentResponse {

    @Schema(description = "令牌有效期（秒）", example = "600")
    private long expireIn;

    @Schema(description = "统一文案（防账号枚举）", example = "若该邮箱已注册，重置邮件已发送，请查收（10 分钟内有效）。")
    private String message;
}
