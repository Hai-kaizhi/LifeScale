package com.lifescale.backend.admin.dto.req;

import io.swagger.v3.oas.annotations.media.Schema;
import jakarta.validation.constraints.Min;
import jakarta.validation.constraints.NotNull;
import lombok.Data;

import java.time.LocalDateTime;

/**
 * 中台内测码生成请求（R-142）。
 *
 * 批量生成：数量 + 有效期 + 使用上限。零次上限不允许创建（R142-6）。
 */
@Data
@Schema(description = "中台内测码生成请求")
public class AdminBetaCodeGenerateRequest {

    @Schema(description = "生成数量", requiredMode = Schema.RequiredMode.REQUIRED, example = "5")
    @NotNull(message = "数量不能为空")
    @Min(value = 1, message = "数量至少为 1")
    private Integer count;

    @Schema(description = "使用上限（每个码，必须≥1）", requiredMode = Schema.RequiredMode.REQUIRED, example = "1")
    @NotNull(message = "使用上限不能为空")
    @Min(value = 1, message = "使用上限必须大于 0")
    private Integer maxUses;

    @Schema(description = "有效期到期时间（null 表示不过期）", example = "2026-12-31T23:59:59")
    private LocalDateTime expireAt;

    @Schema(description = "备注")
    private String remark;
}
