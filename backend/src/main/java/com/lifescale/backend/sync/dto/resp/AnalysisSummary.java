package com.lifescale.backend.sync.dto.resp;

import lombok.Builder;
import lombok.Data;

import java.io.Serializable;

/**
 * 首次分析归并统计（R-144）。
 *
 * 按路径与内容指纹归并后的分类计数，供 UI 展示冲突数量（AC-D8-1-3）。
 */
@Data
@Builder
public class AnalysisSummary implements Serializable {

    /** 本地文件总数 */
    private int localCount;

    /** 云端文件总数 */
    private int remoteCount;

    /** 仅本地有（待上传） */
    private int localOnly;

    /** 仅云端有（待下载） */
    private int remoteOnly;

    /** 双方相同（跳过） */
    private int same;

    /** 冲突（同路径不同指纹，保全双方不静默选边） */
    private int conflict;
}
