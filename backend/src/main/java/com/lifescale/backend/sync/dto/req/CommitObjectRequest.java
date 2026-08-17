package com.lifescale.backend.sync.dto.req;

import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.NotNull;
import lombok.Data;

import java.io.Serializable;

/**
 * 提交对象元数据请求（R-INF-209）。
 *
 * 客户端直传对象存储成功后，提交元数据建立版本与服务端基线。
 * mutationId 全局唯一幂等键，重复提交只应用一次（RINF209-4）。
 */
@Data
public class CommitObjectRequest implements Serializable {

    /** 全局唯一幂等键（客户端生成） */
    @NotBlank
    private String mutationId;

    /** 对象稳定身份 */
    @NotBlank
    private String objectId;

    /** 仓库内规范化相对路径 */
    @NotBlank
    private String path;

    /** 内容指纹（与服务端对象校验一致，否则拒绝） */
    @NotBlank
    private String contentHash;

    /** 内容字节数 */
    @NotNull
    private Long size;

    /** 媒体类型 */
    private String mediaType;

    /** 操作类型：UPLOAD / RESTORE / MERGE_INIT */
    @NotBlank
    private String operation;

    /** 提交时声明的基线版本（0 表示首次） */
    @NotNull
    private Long baseVersion;
}
