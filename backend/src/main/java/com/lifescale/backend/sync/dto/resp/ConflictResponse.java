package com.lifescale.backend.sync.dto.resp;

import lombok.Builder;
import lombok.Data;

import java.io.Serializable;
import java.time.LocalDateTime;
import java.util.List;

/**
 * 同步冲突列表响应（v0.4.1 新增，R-148/R-149/R-150）。
 *
 * 待裁决冲突（PENDING），供冲突中心展示。客户端据此下载基线/本地/远端三方版本进行裁决。
 */
@Data
@Builder
public class ConflictResponse implements Serializable {

    private List<ConflictEntry> conflicts;

    @Data
    @Builder
    public static class ConflictEntry implements Serializable {
        private Long id;
        private String path;
        /** 冲突类型：CONTENT / BINARY / DELETE_EDIT / PATH */
        private String conflictType;
        private Long baselineVersion;
        private Long localVersion;
        private Long remoteVersion;
        /** 关联对象身份（供下载三方版本用） */
        private String objectId;
        /** 当前客户端允许展示的动作 */
        private List<String> allowedActions;
        private LocalDateTime gmtCreate;
    }
}
