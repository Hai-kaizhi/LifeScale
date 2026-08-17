package com.lifescale.backend.admin.dto.req;

import io.swagger.v3.oas.annotations.media.Schema;
import jakarta.validation.constraints.Min;
import lombok.Data;

import java.time.LocalDateTime;

/**
 * 中台内测码编辑请求（修改上限/有效期/备注，不改码值和已用次数）。
 */
@Data
@Schema(description = "中台内测码编辑请求")
public class AdminBetaCodeEditRequest {

    @Schema(description = "使用上限（≥1）", example = "10")
    @Min(value = 1, message = "使用上限必须大于 0")
    private Integer maxUses;

    @Schema(description = "有效期到期时间（null 表示永久）")
    private LocalDateTime expireAt;

    @Schema(description = "备注")
    private String remark;
}
