package com.lifescale.backend.sync.dto.req;

import jakarta.validation.constraints.NotBlank;
import lombok.Data;

import java.io.Serializable;

/**
 * 目录条目请求（v0.4.1 新增，V9 空目录同步）。
 *
 * path 为仓库内目录相对路径（以 / 结尾）。
 * mutationId 保证幂等（同 mutationId 重复提交不重复记录 revision）。
 */
@Data
public class DirEntryRequest implements Serializable {

    /** 仓库内目录相对路径（以 / 结尾） */
    @NotBlank(message = "目录路径不能为空")
    private String path;

    /** 全局唯一幂等键（客户端生成） */
    @NotBlank(message = "mutationId 不能为空")
    private String mutationId;
}
