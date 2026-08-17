package com.lifescale.backend.sync.service;

import com.baomidou.mybatisplus.core.conditions.query.LambdaQueryWrapper;
import com.lifescale.backend.common.config.LifeScaleProperties;
import com.lifescale.backend.sync.entity.SyncRevision;
import com.lifescale.backend.sync.entity.SyncVault;
import com.lifescale.backend.sync.mapper.SyncRevisionMapper;
import com.lifescale.backend.sync.mapper.SyncVaultMapper;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.dao.DuplicateKeyException;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import java.util.List;

/**
 * 同步变更序列服务（v0.4.1 新增，R-145/R-147 增量同步核心）。
 *
 * 采用业界 revision/changeset 模型（类 Dropbox/Notion）：
 * - revision 与 mutationId 解耦：mutationId 是客户端去重键，revision 是仓库级状态序列号；
 * - 每次产生可观察状态变更（UPSERT 版本 / DELETE tombstone）分配一个仓库级单调递增 rev；
 * - 客户端持游标 = 最后确认的 rev，GET /sync/changes?cursor=N 拉取 rev>N 的 changeset；
 * - 客户端全部应用成功后推进本地游标。
 *
 * rev 单调性：通过 uk(vault_id, rev) 唯一索引兜底，分配时取当前最大 rev+1，并发冲突重试。
 */
@Slf4j
@Service
@RequiredArgsConstructor
public class SyncChangeService {

    public static final String KIND_UPSERT = "UPSERT";
    public static final String KIND_DELETE = "DELETE";
    public static final String KIND_MOVE = "MOVE";
    /** 目录条目变更（空目录同步，V9） */
    public static final String KIND_DIR_UPSERT = "DIR_UPSERT";
    public static final String KIND_DIR_DELETE = "DIR_DELETE";

    private static final int MAX_ALLOC_RETRY = 5;

    private final SyncRevisionMapper revisionMapper;
    private final SyncVaultMapper vaultMapper;
    private final LifeScaleProperties properties;

    /**
     * 记录一个 UPSERT 变更（新增/修改版本）并返回分配的 rev。
     *
     * 调用方应在版本元数据写入同一事务内调用，保证"版本可见 ⇔ revision 可拉取"原子。
     */
    @Transactional(rollbackFor = Exception.class)
    public long recordUpsert(SyncVault vault, String objectId, String path,
                             long versionNo, String contentHash, long size) {
        return recordUpsert(vault, objectId, path, versionNo, contentHash, size, null);
    }

    @Transactional(rollbackFor = Exception.class)
    public long recordUpsert(SyncVault vault, String objectId, String path,
                             long versionNo, String contentHash, long size, String sourceDeviceId) {
        return allocAndInsert(vault, KIND_UPSERT, objectId, path, versionNo, contentHash,
                size, sourceDeviceId, null);
    }

    /**
     * 记录一个 DELETE 变更（tombstone）并返回分配的 rev。
     */
    @Transactional(rollbackFor = Exception.class)
    public long recordDelete(SyncVault vault, String objectId, String path) {
        return recordDelete(vault, objectId, path, null);
    }

    @Transactional(rollbackFor = Exception.class)
    public long recordDelete(SyncVault vault, String objectId, String path, String sourceDeviceId) {
        return allocAndInsert(vault, KIND_DELETE, objectId, path, null, null, 0L,
                sourceDeviceId, null);
    }

    /** 记录稳定对象的移动/重命名。 */
    @Transactional(rollbackFor = Exception.class)
    public long recordMove(SyncVault vault, String objectId, String previousPath, String path,
                           long versionNo, String contentHash, long size, String sourceDeviceId) {
        return allocAndInsert(vault, KIND_MOVE, objectId, path, versionNo, contentHash, size,
                sourceDeviceId, previousPath);
    }

    /**
     * 记录一个目录条目变更（空目录同步，V9）并返回分配的 rev。
     * path 为目录路径（以 / 结尾）。
     */
    @Transactional(rollbackFor = Exception.class)
    public long recordDir(SyncVault vault, String path, boolean deleted) {
        String kind = deleted ? KIND_DIR_DELETE : KIND_DIR_UPSERT;
        return allocAndInsert(vault, kind, null, path, null, null, 0L, null, null);
    }

    /**
     * 查询仓库当前最新 rev（无变更时返回 0）。
     */
    public long headRev(String vaultId) {
        SyncRevision latest = revisionMapper.selectOne(
                new LambdaQueryWrapper<SyncRevision>()
                        .eq(SyncRevision::getVaultId, vaultId)
                        .orderByDesc(SyncRevision::getRev)
                        .last("LIMIT 1"));
        return latest == null ? 0L : latest.getRev();
    }

    /**
     * 拉取增量 changeset：返回 rev>sinceRev 的全部变更，按 rev 升序（客户端按序应用）。
     *
     * @param vaultId  仓库 ID
     * @param sinceRev 客户端最后已确认的 rev（首次拉取传 0）
     * @return 变更列表（按 rev 升序），limit 由 lifescale.sync.changeset-limit 控制
     */
    public List<SyncRevision> listChanges(String vaultId, long sinceRev) {
        int limit = properties.getSync().getChangesetLimit();
        return revisionMapper.selectList(
                new LambdaQueryWrapper<SyncRevision>()
                        .eq(SyncRevision::getVaultId, vaultId)
                        .gt(SyncRevision::getRev, sinceRev)
                        .orderByAsc(SyncRevision::getRev)
                        .last("LIMIT " + limit));
    }

    /**
     * 推进服务端确认位（可选）：记录客户端已确认到的 rev，用于服务端观测。
     *
     * 本地优先架构下，游标真相在客户端；服务端 vault.cursor 仅作观测/恢复辅助。
     */
    public void advanceServerCursor(SyncVault vault, long confirmedRev) {
        // 仅当新游标大于既有（按数字比较）才推进，避免回退
        long current = parseCursor(vault.getCursor());
        if (confirmedRev > current) {
            vault.setCursor(String.valueOf(confirmedRev));
            vaultMapper.updateById(vault);
        }
    }

    /**
     * 解析 vault.cursor 为 long（兼容历史占位串 base-xxx 与空串，解析失败返回 0）。
     */
    public static long parseCursor(String cursor) {
        if (cursor == null || cursor.isEmpty()) {
            return 0L;
        }
        try {
            return Long.parseLong(cursor.trim());
        } catch (NumberFormatException e) {
            // 历史占位游标（base-xxx）视为 0，客户端将从头拉取增量
            return 0L;
        }
    }

    /**
     * 分配仓库级单调 rev 并写入 revision 记录。
     *
     * rev = 当前仓库最大 rev + 1；并发分配时由 uk(vault_id, rev) 兜底，
     * 冲突时重新取最大值重试（乐观分配，最多 MAX_ALLOC_RETRY 次）。
     */
    private long allocAndInsert(SyncVault vault, String kind, String objectId, String path,
                                Long versionNo, String contentHash, long size,
                                String sourceDeviceId, String previousPath) {
        for (int attempt = 0; attempt < MAX_ALLOC_RETRY; attempt++) {
            long nextRev = headRev(vault.getVaultId()) + 1;
            SyncRevision rev = new SyncRevision();
            rev.setVaultId(vault.getVaultId());
            rev.setRev(nextRev);
            rev.setObjectId(objectId);
            rev.setKind(kind);
            rev.setVersionNo(versionNo);
            rev.setPath(path);
            rev.setContentHash(contentHash);
            rev.setSize(size);
            rev.setSourceDeviceId(sourceDeviceId);
            rev.setPreviousPath(previousPath);
            try {
                revisionMapper.insert(rev);
                return nextRev;
            } catch (DuplicateKeyException e) {
                // 并发分配同 rev：重试取新的最大值
                log.debug("revision 并发冲突重试: vaultId={}, attempt={}, rev={}",
                        vault.getVaultId(), attempt, nextRev);
            }
        }
        throw new IllegalStateException("revision 分配失败（并发冲突超限）: vaultId=" + vault.getVaultId());
    }
}
