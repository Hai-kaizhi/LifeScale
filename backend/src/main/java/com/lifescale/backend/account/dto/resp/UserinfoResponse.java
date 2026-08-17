package com.lifescale.backend.account.dto.resp;

import io.swagger.v3.oas.annotations.media.Schema;
import lombok.AllArgsConstructor;
import lombok.Builder;
import lombok.Data;

/**
 * 用户资料响应（对外展示，不含密码哈希等敏感字段）。
 *
 * 注意：phoneVerified 仅表示短信归属验证状态，不影响手机号 + 密码登录。
 */
@Data
@Builder
@AllArgsConstructor
@Schema(description = "用户资料")
public class UserinfoResponse {

    @Schema(description = "用户码（8位字母数字，不可变对外标识）", example = "aB3k9Fq2")
    private String userCode;

    @Schema(description = "展示用邮箱", example = "user@example.com")
    private String email;

    @Schema(description = "展示用手机号（默认+86前缀）", example = "+8613812345678")
    private String phone;

    @Schema(description = "手机号是否已验证（首版始终 false）", example = "false")
    private Boolean phoneVerified;

    @Schema(description = "昵称", example = "LifeScale用户")
    private String nickname;

    @Schema(description = "账号状态", example = "ACTIVE")
    private String status;
}
