package com.lifescale.backend.account.dto.req;

import io.swagger.v3.oas.annotations.media.Schema;
import jakarta.validation.constraints.Email;
import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.Size;
import lombok.Data;

/**
 * 发送注册验证码请求（R-130 注册流程第一步）。
 *
 * 字段校验（R130-4 / PRD 输入校验表）：
 * - email：邮箱格式（规范化在 Service 层用 EmailNormalizer）
 * - phone：非空（E.164 规范化在 Service 层用 PhoneNormalizer）
 * - password：10~64 字符（强度"字母+数字"在 Service 层 PasswordPolicy 补校验）
 * - betaCode：非空（有效性在 Service 层用 BetaCodeService 校验）
 */
@Data
@Schema(description = "发送注册验证码请求")
public class SendRegisterCodeRequest {

    @Schema(description = "邮箱", requiredMode = Schema.RequiredMode.REQUIRED, example = "user@example.com")
    @NotBlank(message = "邮箱不能为空")
    @Email(message = "邮箱格式不正确")
    private String email;

    @Schema(description = "手机号（支持11位裸号或+86前缀，注册后保存为未验证）", requiredMode = Schema.RequiredMode.REQUIRED, example = "13812345678")
    @NotBlank(message = "手机号不能为空")
    private String phone;

    @Schema(description = "密码（8~20字符，至少含字母和数字）", requiredMode = Schema.RequiredMode.REQUIRED, example = "Abcd1234xy")
    @NotBlank(message = "密码不能为空")
    @Size(min = 8, max = 20, message = "密码长度需为8~20字符")
    private String password;

    @Schema(description = "内测码", requiredMode = Schema.RequiredMode.REQUIRED, example = "LS2026ABCD")
    @NotBlank(message = "内测码不能为空")
    private String betaCode;
}
