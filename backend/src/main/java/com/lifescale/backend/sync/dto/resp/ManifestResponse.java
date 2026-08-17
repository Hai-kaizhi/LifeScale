package com.lifescale.backend.sync.dto.resp;

import lombok.Builder;
import lombok.Data;

import java.io.Serializable;
import java.time.LocalDateTime;
import java.util.List;

/** 当前仓库完整清单。用于新设备恢复、本地同步基线修复和首次合并。 */
@Data
@Builder
public class ManifestResponse implements Serializable {
    private long headRev;
    private List<FileEntry> files;
    private List<String> directories;

    @Data
    @Builder
    public static class FileEntry implements Serializable {
        private String objectId;
        private long versionNo;
        private String path;
        private String contentHash;
        private long size;
        private String mediaType;
        private String sourceDeviceId;
        /** 云端对象最后修改时间（每次提交新版本自动更新），供客户端展示 */
        private LocalDateTime updatedAt;
    }
}
