package com.lifescale.backend.account.dto.req;

import com.fasterxml.jackson.annotation.JsonAlias;
import io.swagger.v3.oas.annotations.media.Schema;
import jakarta.validation.constraints.NotBlank;
import lombok.Data;

/**
 * 账号密码登录请求（邮箱或手机号 + 密码）。
 */
@Data
@Schema(description = "邮箱或手机号密码登录请求")
public class LoginRequest {

    @Schema(description = "登录账号（已验证邮箱或已绑定手机号）", requiredMode = Schema.RequiredMode.REQUIRED,
            example = "user@example.com")
    @NotBlank(message = "请输入邮箱或手机号")
    @JsonAlias("email")
    private String identifier;

    @Schema(description = "密码", requiredMode = Schema.RequiredMode.REQUIRED, example = "Abcd1234xy")
    @NotBlank(message = "密码不能为空")
    private String password;

    @Schema(description = "客户端平台（DESKTOP/ANDROID/WEB），用于会话记录", example = "DESKTOP")
    private String platform;

    @Schema(description = "设备标识，用于会话记录", example = "device-001")
    private String deviceId;
}
