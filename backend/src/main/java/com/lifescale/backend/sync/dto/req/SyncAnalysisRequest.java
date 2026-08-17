package com.lifescale.backend.sync.dto.req;

import com.lifescale.backend.sync.dto.LocalManifestEntry;
import jakarta.validation.Valid;
import jakarta.validation.constraints.NotNull;
import lombok.Data;

import java.io.Serializable;
import java.util.List;

/**
 * 首次分析请求（R-144）。
 *
 * 客户端开启同步并同意数据处理说明后，提交本地扫描清单。
 * 服务端读取云端 manifest 并归并，返回统计与建议路径。
 * 分析阶段不写任何对象正文（R144-1）。
 */
@Data
public class SyncAnalysisRequest implements Serializable {

    /** 本地活动仓库扫描清单 */
    @NotNull
    @Valid
    private List<LocalManifestEntry> localEntries;
}
