package com.lifescale.backend.admin.dto.resp;

import io.swagger.v3.oas.annotations.media.Schema;
import lombok.AllArgsConstructor;
import lombok.Builder;
import lombok.Data;

import java.time.LocalDateTime;

/**
 * 中台内测码摘要（R-142）。
 *
 * 中台只在创建结果完整展示一次码值，之后列表只显示掩码（R142-2）。
 */
@Data
@Builder
@AllArgsConstructor
@Schema(description = "中台内测码摘要")
public class AdminBetaCodeSummary {

    @Schema(description = "内测码 ID")
    private Long id;

    @Schema(description = "码值（仅创建结果完整返回，列表查询返回掩码）")
    private String code;

    @Schema(description = "是否掩码（列表查询 true，创建结果 false）")
    private Boolean masked;

    @Schema(description = "状态 AVAILABLE/EXHAUSTED/EXPIRED/DISABLED")
    private String status;

    @Schema(description = "使用上限")
    private Integer maxUses;

    @Schema(description = "已使用次数")
    private Integer usedCount;

    @Schema(description = "有效期到期时间")
    private LocalDateTime gmtExpire;

    @Schema(description = "停用时间")
    private LocalDateTime gmtDisabled;

    @Schema(description = "创建者")
    private String creator;

    @Schema(description = "备注")
    private String remark;

    @Schema(description = "创建时间")
    private LocalDateTime gmtCreate;
}
