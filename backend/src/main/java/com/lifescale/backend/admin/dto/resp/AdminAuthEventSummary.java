package com.lifescale.backend.admin.dto.resp;

import io.swagger.v3.oas.annotations.media.Schema;
import lombok.AllArgsConstructor;
import lombok.Builder;
import lombok.Data;

import java.time.LocalDateTime;

/**
 * 认证安全事件摘要（R-143）。⚠️ 脱敏：不含密码/验证码/令牌原文。
 *
 * 承接 auth_event 表，只展示必要安全元数据。
 */
@Data
@Builder
@AllArgsConstructor
@Schema(description = "认证安全事件（脱敏）")
public class AdminAuthEventSummary {

    @Schema(description = "事件 ID")
    private Long id;

    @Schema(description = "事件类型 REGISTER/LOGIN/REFRESH/RESET/LOCK/DISABLE/REVOKE/EMAIL_SEND/BETA_USE")
    private String eventType;

    @Schema(description = "关联用户 ID（可空）")
    private Long userId;

    @Schema(description = "相关邮箱（脱敏后）")
    private String email;

    @Schema(description = "客户端 IP")
    private String clientIp;

    @Schema(description = "结果 SUCCESS/FAILURE")
    private String result;

    @Schema(description = "脱敏详情")
    private String detail;

    @Schema(description = "创建时间")
    private LocalDateTime gmtCreate;
}
