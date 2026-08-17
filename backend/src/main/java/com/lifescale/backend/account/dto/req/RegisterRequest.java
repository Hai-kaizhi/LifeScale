package com.lifescale.backend.account.dto.req;

import io.swagger.v3.oas.annotations.media.Schema;
import jakarta.validation.constraints.Email;
import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.Size;
import lombok.Data;

/**
 * 邮箱验证注册请求（R-130 注册流程第二步：邮箱验证 + 建号 + 占码 + 签发会话）。
 *
 * 客户端需回传完整资料（与 send-code 一致）+ 验证码；服务端无状态，重新校验资料 + 内测码 + 验证码，
 * 通过后原子建号。重复提交同一已成功验证凭据幂等返回同一账号（R130-7 / AC-D5-1-4）。
 */
@Data
@Schema(description = "邮箱验证注册请求")
public class RegisterRequest {

    @Schema(description = "邮箱", requiredMode = Schema.RequiredMode.REQUIRED, example = "user@example.com")
    @NotBlank(message = "邮箱不能为空")
    @Email(message = "邮箱格式不正确")
    private String email;

    @Schema(description = "手机号", requiredMode = Schema.RequiredMode.REQUIRED, example = "13812345678")
    @NotBlank(message = "手机号不能为空")
    private String phone;

    @Schema(description = "密码（8~20字符，至少含字母和数字）", requiredMode = Schema.RequiredMode.REQUIRED, example = "Abcd1234xy")
    @NotBlank(message = "密码不能为空")
    @Size(min = 8, max = 20, message = "密码长度需为8~20字符")
    private String password;

    @Schema(description = "内测码", requiredMode = Schema.RequiredMode.REQUIRED, example = "LS2026ABCD")
    @NotBlank(message = "内测码不能为空")
    private String betaCode;

    @Schema(description = "邮箱验证码（6位数字）", requiredMode = Schema.RequiredMode.REQUIRED, example = "123456")
    @NotBlank(message = "验证码不能为空")
    @Size(min = 6, max = 6, message = "验证码为6位数字")
    private String code;

    @Schema(description = "客户端平台（DESKTOP/ANDROID/WEB），用于会话记录", example = "DESKTOP")
    private String platform;

    @Schema(description = "设备标识，用于会话记录", example = "device-001")
    private String deviceId;
}
