package com.lifescale.backend.sync.service;

import com.baomidou.mybatisplus.core.conditions.query.LambdaQueryWrapper;
import com.lifescale.backend.common.exception.BusinessException;
import com.lifescale.backend.common.response.ResultCode;
import com.lifescale.backend.sync.entity.SyncConflict;
import com.lifescale.backend.sync.entity.SyncVault;
import com.lifescale.backend.sync.mapper.SyncConflictMapper;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Propagation;
import org.springframework.transaction.annotation.Transactional;

import java.util.List;

/**
 * 同步冲突服务（v0.4.1 新增，R-148/R-149/R-150）。
 *
 * - 记录冲突：并发修改时（baseVersion 与服务端当前版本不一致）写一条 PENDING 冲突，保全双方版本。
 * - 列表/裁决：列出待裁决冲突；用户裁决后标记 RESOLVED，并按裁决结果推进版本。
 *
 * 冲突保全优先：不静默覆盖任何一方。文本重叠进比较裁决；二进制/未知类型保留双方副本（客户端落地）；
 * 删改冲突保留编辑；重命名撞目标保留双方。
 */
@Slf4j
@Service
@RequiredArgsConstructor
public class SyncConflictService {

    public static final String STATUS_PENDING = "PENDING";
    public static final String STATUS_RESOLVED = "RESOLVED";

    public static final String TYPE_CONTENT = "CONTENT";
    public static final String TYPE_BINARY = "BINARY";
    public static final String TYPE_DELETE_EDIT = "DELETE_EDIT";
    public static final String TYPE_PATH = "PATH";

    private final SyncConflictMapper conflictMapper;
    /** mutationId 对冲突候选同样幂等，网络重试不得生成多条冲突。 */
    public SyncConflict findByMutation(String mutationId) {
        if (mutationId == null || mutationId.isBlank()) {
            return null;
        }
        return conflictMapper.selectOne(new LambdaQueryWrapper<SyncConflict>()
                .eq(SyncConflict::getMutationId, mutationId)
                .last("LIMIT 1"));
    }

    /**
     * 记录一个并发修改冲突（baseVersion 不匹配时调用）。
     *
     * @param vault            仓库
     * @param objectId         对象身份
     * @param path             冲突路径
     * @param conflictType     冲突类型（CONTENT/BINARY/DELETE_EDIT/PATH）
     * @param baselineVersion  共同基线版本
     * @param localVersion     本地侧声明版本
     * @param remoteVersion    服务端当前版本
     */
    @Transactional(propagation = Propagation.REQUIRES_NEW, rollbackFor = Exception.class)
    public SyncConflict recordConflict(SyncVault vault, String objectId, String path, String conflictType,
                                       Long baselineVersion, Long localVersion, Long remoteVersion) {
        return recordCandidate(vault, objectId, path, conflictType, baselineVersion, localVersion,
                remoteVersion, null, null, null, null, null, null, null);
    }

    /** 记录已安全落盘的冲突候选；mutationId 保证重试不重复创建。 */
    @Transactional(propagation = Propagation.REQUIRES_NEW, rollbackFor = Exception.class)
    public SyncConflict recordCandidate(SyncVault vault, String objectId, String path, String conflictType,
                                        Long baselineVersion, Long localVersion, Long remoteVersion,
                                        String candidateObjectKey, String candidateHash, Long candidateSize,
                                        String candidateMediaType, String candidateDeviceId,
                                        String candidatePlatform, String mutationId) {
        if (mutationId != null) {
            SyncConflict byMutation = findByMutation(mutationId);
            if (byMutation != null) {
                return byMutation;
            }
        }
        // 同路径已有 PENDING 冲突则不重复记录（避免冲突刷屏）
        SyncConflict existing = conflictMapper.selectOne(
                new LambdaQueryWrapper<SyncConflict>()
                        .eq(SyncConflict::getVaultId, vault.getVaultId())
                        .eq(SyncConflict::getPath, path)
                        .eq(SyncConflict::getResolveStatus, STATUS_PENDING)
                        .last("LIMIT 1"));
        if (existing != null) {
            return existing;
        }
        SyncConflict conflict = new SyncConflict();
        conflict.setVaultId(vault.getVaultId());
        conflict.setObjectId(objectId);
        conflict.setPath(path);
        conflict.setConflictType(conflictType);
        conflict.setBaselineVersion(baselineVersion);
        conflict.setLocalVersion(localVersion);
        conflict.setRemoteVersion(remoteVersion);
        conflict.setCandidateObjectKey(candidateObjectKey);
        conflict.setCandidateContentHash(candidateHash);
        conflict.setCandidateSize(candidateSize);
        conflict.setCandidateMediaType(candidateMediaType);
        conflict.setCandidateDeviceId(candidateDeviceId);
        conflict.setCandidatePlatform(candidatePlatform);
        conflict.setMutationId(mutationId);
        conflict.setResolveStatus(STATUS_PENDING);
        conflictMapper.insert(conflict);
        log.info("sync 冲突记录: vaultId={}, path={}, type={}, baseline={}, local={}, remote={}",
                vault.getVaultId(), path, conflictType, baselineVersion, localVersion, remoteVersion);
        return conflict;
    }

    public SyncConflict getPending(String vaultId, Long conflictId) {
        SyncConflict conflict = conflictMapper.selectById(conflictId);
        if (conflict == null || !vaultId.equals(conflict.getVaultId())
                || !STATUS_PENDING.equals(conflict.getResolveStatus())) {
            throw new BusinessException(ResultCode.RESOURCE_NOT_FOUND, "冲突不存在或已处理");
        }
        return conflict;
    }

    /**
     * 列出仓库待裁决冲突（PENDING）。
     */
    public List<SyncConflict> listPendingConflicts(String vaultId) {
        return conflictMapper.selectList(
                new LambdaQueryWrapper<SyncConflict>()
                        .eq(SyncConflict::getVaultId, vaultId)
                        .eq(SyncConflict::getResolveStatus, STATUS_PENDING)
                        .orderByDesc(SyncConflict::getGmtCreate));
    }

    /**
     * 裁决冲突（R-148~R-150）。
     *
     * @param conflictId     冲突 ID
     * @param objectId       对象身份
     * @param resolvedContentHash 裁决后正文指纹（采用本地/云端/逐块选择后的最终内容指纹）
     * @param resolvedVersion 裁决结果版本号（客户端上传裁决正文后的服务端版本）
     *
     * 裁决流程：客户端上传裁决后的正文（走 putAndCommit）→ 调本方法标记冲突 RESOLVED。
     */
    @Transactional(rollbackFor = Exception.class)
    public void resolveConflict(String vaultId, Long conflictId) {
        SyncConflict conflict = getPending(vaultId, conflictId);
        conflict.setResolveStatus(STATUS_RESOLVED);
        conflictMapper.updateById(conflict);
        log.info("sync 冲突已裁决: vaultId={}, conflictId={}, path={}", vaultId, conflictId, conflict.getPath());
    }

    @Transactional(rollbackFor = Exception.class)
    public void markResolved(SyncConflict conflict, String resolvedPath) {
        conflict.setResolvedPath(resolvedPath);
        conflict.setResolveStatus(STATUS_RESOLVED);
        conflictMapper.updateById(conflict);
    }

    @Transactional(propagation = Propagation.REQUIRES_NEW, rollbackFor = Exception.class)
    public void setCandidatePreviousPath(SyncConflict conflict, String previousPath) {
        conflict.setCandidatePreviousPath(previousPath);
        conflictMapper.updateById(conflict);
    }

    /**
     * 判断指定路径是否仍有未决冲突（供 putAndCommit 决策是否允许直接覆盖）。
     */
    public boolean hasPendingConflict(String vaultId, String path) {
        Long count = conflictMapper.selectCount(
                new LambdaQueryWrapper<SyncConflict>()
                        .eq(SyncConflict::getVaultId, vaultId)
                        .eq(SyncConflict::getPath, path)
                        .eq(SyncConflict::getResolveStatus, STATUS_PENDING));
        return count != null && count > 0;
    }
}
