package com.lifescale.backend.account.dto.resp;

import io.swagger.v3.oas.annotations.media.Schema;
import lombok.AllArgsConstructor;
import lombok.Data;

/**
 * 发送验证码响应。
 */
@Data
@AllArgsConstructor
@Schema(description = "发送验证码响应")
public class SendCodeResponse {

    @Schema(description = "验证码有效期（秒）", example = "600")
    private long expireIn;
}
