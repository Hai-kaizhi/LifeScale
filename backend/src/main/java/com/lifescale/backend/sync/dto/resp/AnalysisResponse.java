package com.lifescale.backend.sync.dto.resp;

import lombok.Builder;
import lombok.Data;

import java.io.Serializable;
import java.util.List;

/**
 * 首次分析响应（R-144）。
 *
 * 三选项建议由归并结果派生：
 * - 云端为空 → UPLOAD（上传本机仓库）
 * - 本地为空 → RESTORE（从云端恢复）
 * - 双方均有内容 → MERGE（合并双方内容）
 * 双方均为空 → 已同步（无需选择）。
 */
@Data
@Builder
public class AnalysisResponse implements Serializable {

    /** 归并统计 */
    private AnalysisSummary summary;

    /** 冲突明细（仅双方有内容时填充） */
    private List<ConflictItem> conflicts;

    /** 建议的处理路径：UPLOAD / RESTORE / MERGE / ALREADY_SYNCED */
    private String suggestedPath;

    /** 三选项各自是否可选（供 UI 高亮推荐项） */
    private PathOptions options;

    /**
     * 三选项可见性。
     * 例：云端为空时 upload=true、restore=false、merge=false。
     */
    @Data
    @Builder
    public static class PathOptions implements Serializable {
        private boolean upload;
        private boolean restore;
        private boolean merge;
    }
}
