package com.lifescale.backend.sync.dto.req;

import jakarta.validation.constraints.NotBlank;
import lombok.Data;

import java.io.Serializable;

/**
 * 删除对象请求（v0.4.1 新增，R-150 删除协调）。
 *
 * 携带 mutationId 保证删除幂等（同 mutationId 重复提交不产生第二条 tombstone）。
 * path 仅作校验/审计，权威路径以服务端 file_object 记录为准。
 */
@Data
public class DeleteObjectRequest implements Serializable {

    /** 全局唯一幂等键（客户端生成） */
    @NotBlank(message = "mutationId 不能为空")
    private String mutationId;

    /** 仓库内相对路径（校验/审计用） */
    @NotBlank(message = "path 不能为空")
    private String path;
}
