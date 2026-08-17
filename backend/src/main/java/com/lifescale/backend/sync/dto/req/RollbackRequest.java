package com.lifescale.backend.sync.dto.req;

import jakarta.validation.constraints.Min;
import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.NotNull;
import lombok.Data;

import java.io.Serializable;

/**
 * 版本回滚请求（v0.4.1 新增，R-153）。
 *
 * 快照式回滚：基于旧版本生成新版本，历史不可改写。
 * 回滚请求携带 mutationId 保持幂等。
 */
@Data
public class RollbackRequest implements Serializable {

    /** 回滚目标版本号（90 天可见历史窗口内） */
    @NotNull(message = "目标版本号不能为空")
    @Min(value = 1, message = "目标版本号不合法")
    private Long targetVersionNo;

    /** 全局唯一幂等键（客户端生成） */
    @NotBlank(message = "mutationId 不能为空")
    private String mutationId;
}
