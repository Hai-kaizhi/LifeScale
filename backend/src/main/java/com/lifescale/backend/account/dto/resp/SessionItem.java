package com.lifescale.backend.account.dto.resp;

import io.swagger.v3.oas.annotations.media.Schema;
import lombok.AllArgsConstructor;
import lombok.Builder;
import lombok.Data;

import java.time.LocalDateTime;

/**
 * 会话列表项（R-139）。⚠️ 不含令牌原文。
 *
 * 当前会话单独标记（isCurrent=true），可通过退出（R-134）结束。
 */
@Data
@Builder
@AllArgsConstructor
@Schema(description = "会话列表项")
public class SessionItem {

    @Schema(description = "会话 JTI（撤销时回传）")
    private String jti;

    @Schema(description = "设备标识")
    private String deviceId;

    @Schema(description = "平台 DESKTOP/ANDROID/WEB")
    private String platform;

    @Schema(description = "客户端 IP")
    private String clientIp;

    @Schema(description = "状态 ACTIVE/ROTATED/REVOKED/EXPIRED")
    private String status;

    @Schema(description = "最近活动时间")
    private LocalDateTime gmtActive;

    @Schema(description = "创建时间")
    private LocalDateTime gmtCreate;

    @Schema(description = "是否当前会话")
    private Boolean isCurrent;
}
