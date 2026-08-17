package com.lifescale.backend.sync.service;

import com.baomidou.mybatisplus.core.conditions.query.LambdaQueryWrapper;
import com.lifescale.backend.common.exception.BusinessException;
import com.lifescale.backend.common.response.ResultCode;
import com.lifescale.backend.sync.dto.LocalManifestEntry;
import com.lifescale.backend.sync.dto.req.SyncAnalysisRequest;
import com.lifescale.backend.sync.dto.resp.AnalysisResponse;
import com.lifescale.backend.sync.dto.resp.AnalysisSummary;
import com.lifescale.backend.sync.dto.resp.ConflictItem;
import com.lifescale.backend.sync.entity.SyncFileObject;
import com.lifescale.backend.sync.entity.SyncFileVersion;
import com.lifescale.backend.sync.mapper.SyncFileObjectMapper;
import com.lifescale.backend.sync.mapper.SyncFileVersionMapper;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.stereotype.Service;

import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;

/**
 * 首次分析服务（R-144）。
 *
 * 接收本地扫描清单，读取云端 manifest，按路径与内容指纹归并，
 * 返回统计、冲突明细与三选项建议。分析阶段不写任何对象正文（R144-1）。
 *
 * 三选项派生规则（R144-3/4/5）：
 * - 云端为空且本地有文件 → UPLOAD
 * - 本地为空且云端有历史 → RESTORE
 * - 双方均有内容 → MERGE（展示冲突且不静默选边）
 * - 双方均为空 → ALREADY_SYNCED
 */
@Slf4j
@Service
@RequiredArgsConstructor
public class SyncAnalysisService {

    private final SyncFileObjectMapper fileObjectMapper;
    private final SyncFileVersionMapper fileVersionMapper;

    /** 建议路径常量 */
    public static final String PATH_UPLOAD = "UPLOAD";
    public static final String PATH_RESTORE = "RESTORE";
    public static final String PATH_MERGE = "MERGE";
    public static final String PATH_ALREADY_SYNCED = "ALREADY_SYNCED";

    /** 冲突类型常量 */
    public static final String CONFLICT_CONTENT = "CONTENT";
    public static final String CONFLICT_BINARY = "BINARY";

    /**
     * 执行首次分析（R-144）。
     *
     * @param vaultId 仓库标识
     * @param request 本地清单
     * @return 分析结果（统计 + 冲突 + 建议路径 + 三选项可见性）
     */
    public AnalysisResponse analyze(String vaultId, SyncAnalysisRequest request) {
        List<LocalManifestEntry> localEntries = request.getLocalEntries() == null
                ? List.of()
                : request.getLocalEntries();

        // 1. 读取云端当前 manifest（未删除的文件对象 + 其当前版本指纹）
        Map<String, String> remoteManifest = loadRemoteManifest(vaultId);

        // 2. 归并：纯函数计算统计与冲突
        AnalysisResult result = mergeSummarize(localEntries, remoteManifest);

        // 3. 派生建议路径与三选项可见性
        String suggestedPath = deriveSuggestedPath(
                result.summary.getLocalCount(), result.summary.getRemoteCount(), result.summary.getConflict());

        AnalysisResponse.PathOptions options = AnalysisResponse.PathOptions.builder()
                .upload(result.summary.getLocalCount() > 0)
                .restore(result.summary.getRemoteCount() > 0)
                .merge(result.summary.getLocalCount() > 0 && result.summary.getRemoteCount() > 0)
                .build();

        // 双方均为空时三选项全不可选（直接进入已同步）
        if (result.summary.getLocalCount() == 0 && result.summary.getRemoteCount() == 0) {
            options = AnalysisResponse.PathOptions.builder()
                    .upload(false).restore(false).merge(false).build();
        }

        return AnalysisResponse.builder()
                .summary(result.summary)
                .conflicts(result.conflicts)
                .suggestedPath(suggestedPath)
                .options(options)
                .build();
    }

    /**
     * 加载云端当前 manifest：path → contentHash（仅未删除文件对象的当前版本）。
     */
    private Map<String, String> loadRemoteManifest(String vaultId) {
        List<SyncFileObject> objects = fileObjectMapper.selectList(
                new LambdaQueryWrapper<SyncFileObject>()
                        .eq(SyncFileObject::getVaultId, vaultId)
                        .eq(SyncFileObject::getIsDeleted, 0));
        if (objects.isEmpty()) {
            return Map.of();
        }
        // 批量取当前版本指纹
        Map<String, Long> objCurrentVersion = new HashMap<>();
        for (SyncFileObject o : objects) {
            if (o.getCurrentVersion() != null && o.getCurrentVersion() > 0) {
                objCurrentVersion.put(o.getObjectId(), o.getCurrentVersion());
            }
        }
        Map<String, String> manifest = new HashMap<>();
        for (SyncFileObject o : objects) {
            Long versionNo = objCurrentVersion.get(o.getObjectId());
            if (versionNo == null) {
                continue;
            }
            SyncFileVersion version = fileVersionMapper.selectOne(
                    new LambdaQueryWrapper<SyncFileVersion>()
                            .eq(SyncFileVersion::getObjectId, o.getObjectId())
                            .eq(SyncFileVersion::getVersionNo, versionNo)
                            .last("LIMIT 1"));
            if (version != null) {
                manifest.put(o.getNormalizedPath(), version.getContentHash());
            }
        }
        return manifest;
    }

    /**
     * 归并统计（纯函数，便于单测）。
     *
     * 按 path 归并，同 path 比较 contentHash：
     * - 仅本地有 → localOnly
     * - 仅云端有 → remoteOnly
     * - 同 path 同 hash → same
     * - 同 path 不同 hash → conflict（不静默选边，R144-5）
     */
    static AnalysisResult mergeSummarize(List<LocalManifestEntry> local, Map<String, String> remote) {
        int localOnly = 0;
        int remoteOnly = 0;
        int same = 0;
        int conflict = 0;
        List<ConflictItem> conflicts = new ArrayList<>();

        Map<String, String> localByPath = new HashMap<>();
        for (LocalManifestEntry e : local) {
            localByPath.put(e.getPath(), e.getContentHash());
        }

        // 本地视角：逐条对比云端
        for (LocalManifestEntry e : local) {
            String remoteHash = remote.get(e.getPath());
            if (remoteHash == null) {
                localOnly++;
            } else if (remoteHash.equalsIgnoreCase(e.getContentHash())) {
                same++;
            } else {
                conflict++;
                conflicts.add(ConflictItem.builder()
                        .path(e.getPath())
                        .localHash(e.getContentHash())
                        .remoteHash(remoteHash)
                        .conflictType(classifyConflict(e.getMediaType()))
                        .build());
            }
        }
        // 云端独有：未在本地 path 集合出现的
        for (Map.Entry<String, String> entry : remote.entrySet()) {
            if (!localByPath.containsKey(entry.getKey())) {
                remoteOnly++;
            }
        }

        AnalysisSummary summary = AnalysisSummary.builder()
                .localCount(local.size())
                .remoteCount(remote.size())
                .localOnly(localOnly)
                .remoteOnly(remoteOnly)
                .same(same)
                .conflict(conflict)
                .build();

        return new AnalysisResult(summary, conflicts);
    }

    /**
     * 派生建议路径（R144-3/4/5/8）。
     */
    static String deriveSuggestedPath(int localCount, int remoteCount, int conflictCount) {
        if (localCount == 0 && remoteCount == 0) {
            return PATH_ALREADY_SYNCED;
        }
        if (remoteCount == 0) {
            return PATH_UPLOAD; // 云空且本地有 → 上传本机仓库
        }
        if (localCount == 0) {
            return PATH_RESTORE; // 本地空且云端有 → 从云端恢复
        }
        // 双方均有内容：合并，冲突时仍建议 MERGE 但展示冲突数量（不静默选边）
        return PATH_MERGE;
    }

    /**
     * 冲突类型分类：文本类（markdown/text）→ CONTENT，其余 → BINARY。
     * 本版本不实现三向合并，统一保全双方。
     */
    static String classifyConflict(String mediaType) {
        if (mediaType == null) {
            return CONFLICT_BINARY;
        }
        String lower = mediaType.toLowerCase();
        if (lower.startsWith("text/") || lower.contains("markdown") || lower.contains("json") || lower.contains("xml")) {
            return CONFLICT_CONTENT;
        }
        return CONFLICT_BINARY;
    }

    /** 归并中间结果（summary + conflicts）。 */
    record AnalysisResult(AnalysisSummary summary, List<ConflictItem> conflicts) {
    }
}
