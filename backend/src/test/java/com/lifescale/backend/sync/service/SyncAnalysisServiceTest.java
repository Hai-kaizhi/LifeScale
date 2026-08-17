package com.lifescale.backend.sync.service;

import com.lifescale.backend.sync.dto.LocalManifestEntry;
import com.lifescale.backend.sync.dto.resp.AnalysisSummary;
import com.lifescale.backend.sync.dto.resp.ConflictItem;
import org.junit.jupiter.api.DisplayName;
import org.junit.jupiter.api.Test;

import java.util.HashMap;
import java.util.List;
import java.util.Map;

import static org.junit.jupiter.api.Assertions.*;

/**
 * 首次分析归并逻辑单元测试（R-144，覆盖 R144-3/4/5/8）。
 *
 * 直接测试纯函数 mergeSummarize / deriveSuggestedPath，无需 Spring 上下文。
 * 覆盖 AC-D8-1-1（云空上传）、AC-D8-1-2（本地空恢复）、AC-D8-1-3（双方冲突不静默选边）。
 */
class SyncAnalysisServiceTest {

    private LocalManifestEntry entry(String path, String hash) {
        LocalManifestEntry e = new LocalManifestEntry();
        e.setPath(path);
        e.setContentHash(hash);
        e.setSize(100);
        e.setMediaType("text/markdown");
        e.setDeleted(false);
        return e;
    }

    @Test
    @DisplayName("R144-3 云端为空且本地有文件：建议 UPLOAD，全部 localOnly")
    void cloudEmptyLocalHasFiles_suggestsUpload() {
        List<LocalManifestEntry> local = List.of(
                entry("我的记录/每日卡片/2026-08-09.md", "aaaa1111bbbb2222"),
                entry("notes/insight.md", "deadbeefdeadbeef"));
        Map<String, String> remote = Map.of();

        SyncAnalysisService.AnalysisResult result =
                SyncAnalysisService.mergeSummarize(local, remote);

        AnalysisSummary s = result.summary();
        assertEquals(2, s.getLocalCount());
        assertEquals(0, s.getRemoteCount());
        assertEquals(2, s.getLocalOnly());
        assertEquals(0, s.getRemoteOnly());
        assertEquals(0, s.getSame());
        assertEquals(0, s.getConflict());

        String path = SyncAnalysisService.deriveSuggestedPath(s.getLocalCount(), s.getRemoteCount(), s.getConflict());
        assertEquals(SyncAnalysisService.PATH_UPLOAD, path);
    }

    @Test
    @DisplayName("R144-4 本地为空且云端有历史：建议 RESTORE，全部 remoteOnly")
    void localEmptyCloudHasHistory_suggestsRestore() {
        Map<String, String> remote = new HashMap<>();
        remote.put("我的记录/每日卡片/2026-08-08.md", "abc12345abc12345");
        remote.put("notes/old.md", "ffffffffffffffff");

        SyncAnalysisService.AnalysisResult result =
                SyncAnalysisService.mergeSummarize(List.of(), remote);

        AnalysisSummary s = result.summary();
        assertEquals(0, s.getLocalCount());
        assertEquals(2, s.getRemoteCount());
        assertEquals(0, s.getLocalOnly());
        assertEquals(2, s.getRemoteOnly());

        String path = SyncAnalysisService.deriveSuggestedPath(s.getLocalCount(), s.getRemoteCount(), s.getConflict());
        assertEquals(SyncAnalysisService.PATH_RESTORE, path);
    }

    @Test
    @DisplayName("R144-5 双方均有内容且同路径不同指纹：计入 conflict 且不静默选边")
    void bothSidesWithConflictingHash_countsAsConflict() {
        List<LocalManifestEntry> local = List.of(
                entry("notes/shared.md", "1111111111111111"));
        Map<String, String> remote = new HashMap<>();
        remote.put("notes/shared.md", "2222222222222222");

        SyncAnalysisService.AnalysisResult result =
                SyncAnalysisService.mergeSummarize(local, remote);

        AnalysisSummary s = result.summary();
        assertEquals(1, s.getConflict());
        assertEquals(0, s.getSame());
        assertEquals(1, result.conflicts().size());
        ConflictItem conflict = result.conflicts().get(0);
        assertEquals("notes/shared.md", conflict.getPath());
        assertEquals("1111111111111111", conflict.getLocalHash());
        assertEquals("2222222222222222", conflict.getRemoteHash());

        String path = SyncAnalysisService.deriveSuggestedPath(s.getLocalCount(), s.getRemoteCount(), s.getConflict());
        assertEquals(SyncAnalysisService.PATH_MERGE, path);
    }

    @Test
    @DisplayName("R144-5 双方相同指纹：计入 same，不计 conflict")
    void sameHash_countsAsSameNotConflict() {
        List<LocalManifestEntry> local = List.of(
                entry("notes/same.md", "cafecafecafecafe"));
        Map<String, String> remote = new HashMap<>();
        remote.put("notes/same.md", "cafecafecafecafe");

        SyncAnalysisService.AnalysisResult result =
                SyncAnalysisService.mergeSummarize(local, remote);

        AnalysisSummary s = result.summary();
        assertEquals(1, s.getSame());
        assertEquals(0, s.getConflict());
        assertTrue(result.conflicts().isEmpty());
    }

    @Test
    @DisplayName("R144-8 双方均为空：建议 ALREADY_SYNCED")
    void bothEmpty_alreadySynced() {
        String path = SyncAnalysisService.deriveSuggestedPath(0, 0, 0);
        assertEquals(SyncAnalysisService.PATH_ALREADY_SYNCED, path);
    }

    @Test
    @DisplayName("混合场景：localOnly + remoteOnly + same + conflict 同时存在，各自计数正确")
    void mixedScenario_allCategoriesCounted() {
        List<LocalManifestEntry> local = List.of(
                entry("a.md", "aaa1"),          // localOnly
                entry("b.md", "bbb1"),          // same
                entry("c.md", "ccc1"));         // conflict
        Map<String, String> remote = new HashMap<>();
        remote.put("b.md", "bbb1");            // same
        remote.put("c.md", "ccc2");            // conflict
        remote.put("d.md", "ddd1");            // remoteOnly

        SyncAnalysisService.AnalysisResult result =
                SyncAnalysisService.mergeSummarize(local, remote);

        AnalysisSummary s = result.summary();
        assertEquals(3, s.getLocalCount());
        assertEquals(3, s.getRemoteCount());
        assertEquals(1, s.getLocalOnly());
        assertEquals(1, s.getRemoteOnly());
        assertEquals(1, s.getSame());
        assertEquals(1, s.getConflict());
    }
}
