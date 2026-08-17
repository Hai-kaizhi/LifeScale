package com.lifescale.backend.sync.dto.req;

import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.NotNull;
import lombok.Data;

import java.io.Serializable;

/**
 * 签发上传授权请求（R-INF-209）。
 *
 * 客户端持有对象正文与指纹，请求短时 PUT 授权以直传对象存储。
 */
@Data
public class UploadUrlRequest implements Serializable {

    /** 对象稳定身份（obj_ 前缀短码） */
    @NotBlank
    private String objectId;

    /** 仓库内规范化相对路径 */
    @NotBlank
    private String path;

    /** 内容指纹 FNV-1a 64-bit（提交元数据时校验一致） */
    @NotBlank
    private String contentHash;

    /** 内容字节数 */
    @NotNull
    private Long size;

    /** 媒体类型 */
    private String mediaType;
}
