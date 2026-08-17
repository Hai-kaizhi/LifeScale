package com.lifescale.backend.sync.dto.resp;

import lombok.Builder;
import lombok.Data;

import java.io.Serializable;
import java.time.LocalDateTime;
import java.util.List;

/**
 * 文件版本历史响应（v0.4.1 新增，R-153）。
 *
 * 当前版本 + 最近 90 天跨设备可见历史，按时间倒序展示。
 * 历史版本不计入用户配额（口径与 R-INF-209 一致）。
 */
@Data
@Builder
public class VersionHistoryResponse implements Serializable {

    /** 对象稳定身份 */
    private String objectId;

    /** 当前版本号 */
    private long currentVersion;

    /** 版本列表（按版本号倒序） */
    private List<VersionEntry> versions;

    @Data
    @Builder
    public static class VersionEntry implements Serializable {
        /** 版本号（仓库内单调递增） */
        private long versionNo;
        /** 内容指纹 FNV-1a 64-bit */
        private String contentHash;
        /** 内容字节数 */
        private long size;
        /** 媒体类型 */
        private String mediaType;
        /** 父版本号（快照式回滚链；非回滚为 null） */
        private Long parentVersion;
        /** 版本生成时间 */
        private LocalDateTime gmtCreate;
        /** 是否为当前版本（当前版本始终位于首行） */
        private boolean current;
    }
}
