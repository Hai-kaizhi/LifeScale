package com.lifescale.backend.admin.dto.resp;

import io.swagger.v3.oas.annotations.media.Schema;
import lombok.AllArgsConstructor;
import lombok.Builder;
import lombok.Data;

import java.time.LocalDateTime;

/**
 * 管理员操作审计摘要（R-143）。
 *
 * 承接 admin_audit 表，记录管理员在中台的处置操作，可追溯。
 */
@Data
@Builder
@AllArgsConstructor
@Schema(description = "管理员操作审计")
public class AdminActionSummary {

    @Schema(description = "审计 ID")
    private Long id;

    @Schema(description = "操作管理员 ID")
    private Long adminId;

    @Schema(description = "操作类型")
    private String action;

    @Schema(description = "操作目标")
    private String target;

    @Schema(description = "操作原因")
    private String reason;

    @Schema(description = "处置结果")
    private String result;

    @Schema(description = "客户端 IP")
    private String clientIp;

    @Schema(description = "创建时间")
    private LocalDateTime gmtCreate;
}
