package com.lifescale.backend.sync.service;

import com.baomidou.mybatisplus.core.conditions.query.LambdaQueryWrapper;
import com.lifescale.backend.common.config.LifeScaleProperties;
import com.lifescale.backend.sync.dto.resp.VaultResponse;
import com.lifescale.backend.sync.entity.SyncConflict;
import com.lifescale.backend.sync.entity.SyncFileObject;
import com.lifescale.backend.sync.entity.SyncFileVersion;
import com.lifescale.backend.sync.entity.SyncMutation;
import com.lifescale.backend.sync.entity.SyncTombstone;
import com.lifescale.backend.sync.entity.SyncVault;
import com.lifescale.backend.sync.mapper.SyncConflictMapper;
import com.lifescale.backend.sync.mapper.SyncFileObjectMapper;
import com.lifescale.backend.sync.mapper.SyncFileVersionMapper;
import com.lifescale.backend.sync.mapper.SyncMutationMapper;
import com.lifescale.backend.sync.mapper.SyncTombstoneMapper;
import com.lifescale.backend.sync.mapper.SyncVaultMapper;
import com.lifescale.backend.sync.storage.SyncObjectStorage;
import com.lifescale.backend.sync.util.SyncIdGenerator;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.dao.DuplicateKeyException;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import java.util.List;

/**
 * 同步仓库服务（R-INF-209 / R-144）。
 *
 * 单仓库模型：一个账号一个云端仓库（技术文档 §1.4 关键决策 9）。
 * 首次访问时惰性初始化（状态 UNINITIALIZED，配额 0）。
 */
@Slf4j
@Service
@RequiredArgsConstructor
public class SyncVaultService {

    private final SyncVaultMapper vaultMapper;
    private final LifeScaleProperties properties;
    private final SyncFileObjectMapper fileObjectMapper;
    private final SyncFileVersionMapper fileVersionMapper;
    private final SyncMutationMapper mutationMapper;
    private final SyncTombstoneMapper tombstoneMapper;
    private final SyncConflictMapper conflictMapper;

    /** 仓库状态常量 */
    public static final String STATUS_UNINITIALIZED = "UNINITIALIZED";
    public static final String STATUS_EMPTY = "EMPTY";
    public static final String STATUS_SYNCED = "SYNCED";
    /** 关闭（仅停止，云端数据保留） */
    public static final String STATUS_PAUSED = "PAUSED";
    /** 关闭并清除云端数据（云端清单为空，再次开启走上传） */
    public static final String STATUS_CLEARED = "CLEARED";
    /** 账号注销后的持久清理任务；失败时保留该状态供调度器重试。 */
    public static final String STATUS_DELETION_PENDING = "DELETION_PENDING";

    /**
     * 获取或初始化当前用户的仓库（单仓库，首次自动建）。
     *
     * @param userId 当前用户 ID
     * @return 仓库实体（状态可能为 UNINITIALIZED，由 R-144 首次分析推进）
     */
    public SyncVault getOrCreateVault(Long userId) {
        SyncVault vault = findByUserId(userId);
        if (vault != null) {
            return vault;
        }
        // 首次：惰性初始化（UNINITIALIZED 状态）
        vault = new SyncVault();
        vault.setUserId(userId);
        vault.setVaultId(SyncIdGenerator.nextVaultId());
        vault.setStatus(STATUS_UNINITIALIZED);
        vault.setCursor("");
        vault.setQuotaUsed(0L);
        try {
            vaultMapper.insert(vault);
            log.info("sync 仓库已初始化: userId={}, vaultId={}", userId, vault.getVaultId());
        } catch (DuplicateKeyException e) {
            // 并发初始化兜底：唯一索引 uk_user_id 防重复，回查即可
            vault = findByUserId(userId);
            if (vault == null) {
                throw e;
            }
        }
        return vault;
    }

    public SyncVault findByUserId(Long userId) {
        return vaultMapper.selectOne(
                new LambdaQueryWrapper<SyncVault>().eq(SyncVault::getUserId, userId));
    }

    /**
     * 按用户 ID 批量查询仓库（中台用户管理/运营列表展示配额，R-156）。
     */
    public List<SyncVault> findByUserIds(List<Long> userIds) {
        if (userIds == null || userIds.isEmpty()) {
            return List.of();
        }
        return vaultMapper.selectList(
                new LambdaQueryWrapper<SyncVault>().in(SyncVault::getUserId, userIds));
    }

    public void markDeletionPending(Long userId) {
        SyncVault vault = findByUserId(userId);
        if (vault == null) {
            return;
        }
        vault.setStatus(STATUS_DELETION_PENDING);
        vaultMapper.updateById(vault);
    }

    public List<SyncVault> findDeletionPending(int limit) {
        return vaultMapper.selectList(new LambdaQueryWrapper<SyncVault>()
                .eq(SyncVault::getStatus, STATUS_DELETION_PENDING)
                .orderByAsc(SyncVault::getGmtModified)
                .last("LIMIT " + Math.max(1, limit)));
    }

    /**
     * 推进仓库至已同步状态并记录基线游标（R144-7）。
     */
    public void markSynced(SyncVault vault, String cursor) {
        vault.setStatus(STATUS_SYNCED);
        vault.setCursor(cursor);
        if (vault.getFirstSyncedAt() == null) {
            vault.setFirstSyncedAt(java.time.LocalDateTime.now());
        }
        vaultMapper.updateById(vault);
    }

    /**
     * 关闭云同步（仅停止）：状态 SYNCED→PAUSED，清空游标。
     *
     * 云端数据原样保留，再次开启时可重新分析恢复。
     * 本地文件不受影响（本地优先不变量）。
     */
    public void pauseVault(SyncVault vault) {
        vault.setStatus(STATUS_PAUSED);
        vault.setCursor("");
        vaultMapper.updateById(vault);
        log.info("sync 仓库已暂停（云端保留）: vaultId={}", vault.getVaultId());
    }

    /**
     * 关闭云同步并软清除云端数据。
     *
     * 删除该 vault 的全部元数据（file_object/version/mutation/tombstone/conflict）
     * + 调对象存储清理对应对象，使云端清单变空；状态置 CLEARED，配额归零，游标清空。
     *
     * 账号注销会先把仓库标为 DELETION_PENDING，再由异步任务调用本方法；如果对象存储
     * 删除失败，本方法保留全部元数据并抛错，调度器可根据持久状态幂等重试。
     */
    @Transactional(rollbackFor = Exception.class)
    public void clearVaultData(SyncVault vault, SyncObjectStorage objectStorage) {
        String vaultId = vault.getVaultId();
        // 1. 清除完整 vault 前缀，包括没有元数据引用的孤儿候选。失败时不删除元数据。
        List<SyncFileVersion> versions = fileVersionMapper.selectList(
                new LambdaQueryWrapper<SyncFileVersion>().eq(SyncFileVersion::getVaultId, vaultId));
        objectStorage.removeVault(vaultId);
        // 2. 删除元数据记录。逻辑删除表（file_object/conflict）走 is_deleted=1，
        //    追加写表（version/mutation/tombstone）物理删除。
        fileObjectMapper.delete(new LambdaQueryWrapper<SyncFileObject>()
                .eq(SyncFileObject::getVaultId, vaultId));
        fileVersionMapper.delete(new LambdaQueryWrapper<SyncFileVersion>()
                .eq(SyncFileVersion::getVaultId, vaultId));
        mutationMapper.delete(new LambdaQueryWrapper<SyncMutation>()
                .eq(SyncMutation::getVaultId, vaultId));
        tombstoneMapper.delete(new LambdaQueryWrapper<SyncTombstone>()
                .eq(SyncTombstone::getVaultId, vaultId));
        conflictMapper.delete(new LambdaQueryWrapper<SyncConflict>()
                .eq(SyncConflict::getVaultId, vaultId));
        // 3. 状态置 CLEARED，配额归零，游标清空
        vault.setStatus(STATUS_CLEARED);
        vault.setCursor("");
        vault.setQuotaUsed(0L);
        vaultMapper.updateById(vault);
        log.info("sync 仓库已清除云端数据: vaultId={}, 清理版本数={}", vaultId, versions.size());
    }

    /**
     * 累加配额占用（对象保存成功后调用）。
     *
     * @return 累加后是否仍在配额内（false 表示超限）
     */
    public boolean addQuota(SyncVault vault, long bytes) {
        return adjustQuota(vault, bytes);
    }

    /**
     * 按当前文件大小差额调整配额。历史版本、冲突候选和 tombstone 不调用本方法。
     * 负差额用于覆盖小文件或删除；结果最低为 0。
     */
    public boolean adjustQuota(SyncVault vault, long deltaBytes) {
        long limit = effectiveQuotaLimit(vault);
        long used = Math.max(0L, (vault.getQuotaUsed() == null ? 0 : vault.getQuotaUsed()) + deltaBytes);
        if (used > limit) {
            return false;
        }
        vault.setQuotaUsed(used);
        vaultMapper.updateById(vault);
        return true;
    }

    /**
     * 配额上限（优先用管理员 override，无 override 用全局默认）。
     */
    public long getQuotaLimit() {
        return properties.getSync().getQuotaBytes();
    }

    /**
     * 某仓库的有效配额上限（override 优先，R-156）。
     */
    public long effectiveQuotaLimit(SyncVault vault) {
        return vault.getQuotaOverride() != null ? vault.getQuotaOverride() : properties.getSync().getQuotaBytes();
    }

    /** 未创建仓库的账号同样拥有默认配额；配额资格不代表用户已开启同步。 */
    public long effectiveQuotaLimitOrDefault(SyncVault vaultOrNull) {
        return vaultOrNull == null ? properties.getSync().getQuotaBytes() : effectiveQuotaLimit(vaultOrNull);
    }

    /** 面向产品展示的账号级云端状态，不包含任何单设备开关语义。 */
    public String accountState(SyncVault vault) {
        if (vault == null || (vault.getFirstSyncedAt() == null
                && STATUS_UNINITIALIZED.equals(vault.getStatus()))) {
            return "NEVER_ENABLED";
        }
        if (STATUS_DELETION_PENDING.equals(vault.getStatus())) return "DELETION_PENDING";
        if (STATUS_CLEARED.equals(vault.getStatus())) return "CLEARED";
        return "CLOUD_READY";
    }

    public boolean cloudInitialized(SyncVault vault) {
        return vault != null
                && vault.getFirstSyncedAt() != null
                && !STATUS_CLEARED.equals(vault.getStatus())
                && !STATUS_DELETION_PENDING.equals(vault.getStatus());
    }

    /**
     * 设置管理员配额覆盖（R-156，调整后客户端下次同步生效）。
     */
    @Transactional(rollbackFor = Exception.class)
    public void setQuotaOverride(SyncVault vault, Long overrideBytes) {
        vault.setQuotaOverride(overrideBytes);
        vaultMapper.updateById(vault);
    }

    /**
     * 转为对外响应 VO。
     */
    public VaultResponse toResponse(SyncVault vault) {
        return VaultResponse.builder()
                .vaultId(vault.getVaultId())
                .status(vault.getStatus())
                .cursor(vault.getCursor() == null ? "" : vault.getCursor())
                .quotaUsed(vault.getQuotaUsed() == null ? 0L : vault.getQuotaUsed())
                .quotaLimit(effectiveQuotaLimit(vault))
                .build();
    }
}
