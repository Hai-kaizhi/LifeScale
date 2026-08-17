package com.lifescale.backend.account.dto.req;

import io.swagger.v3.oas.annotations.media.Schema;
import jakarta.validation.constraints.NotBlank;
import lombok.Data;

/**
 * 手机号更新请求（R-138）。
 *
 * 校验并规范化为 E.164；保存后短信归属未验证，但立即可作为密码登录别名。
 */
@Data
@Schema(description = "手机号更新（未验证）")
public class PhoneUpdateRequest {

    @Schema(description = "新手机号（11 位或 +86 前缀）", requiredMode = Schema.RequiredMode.REQUIRED, example = "13812345678")
    @NotBlank(message = "手机号不能为空")
    private String phone;
}
