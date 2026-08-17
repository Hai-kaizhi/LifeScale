package com.lifescale.backend.sync.dto.resp;

import lombok.Builder;
import lombok.Data;

import java.io.Serializable;

/**
 * 短时授权 URL 响应（R-INF-209 上传/下载）。
 *
 * 签发前已校验用户/仓库/会话（object-storage 规范 §上传下载）。
 * 客户端持此 URL 直传/直取对象存储，无需透传业务凭据。
 */
@Data
@Builder
public class PresignedUrlResponse implements Serializable {

    /** 短时授权 URL */
    private String url;

    /** HTTP 方法（PUT 上传 / GET 下载） */
    private String method;

    /** 对象存储键 */
    private String objectKey;

    /** URL 有效期（秒） */
    private long expireSeconds;
}
