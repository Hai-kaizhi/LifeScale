package com.lifescale.backend.sync.service;

import com.baomidou.mybatisplus.core.conditions.query.LambdaQueryWrapper;
import com.lifescale.backend.common.exception.BusinessException;
import com.lifescale.backend.common.response.ResultCode;
import com.lifescale.backend.sync.dto.req.CommitObjectRequest;
import com.lifescale.backend.sync.dto.req.DeleteObjectRequest;
import com.lifescale.backend.sync.dto.req.MoveObjectRequest;
import com.lifescale.backend.sync.dto.req.UploadUrlRequest;
import com.lifescale.backend.sync.dto.resp.CommitObjectResponse;
import com.lifescale.backend.sync.dto.resp.ConflictResolutionResponse;
import com.lifescale.backend.sync.dto.resp.MoveObjectResponse;
import com.lifescale.backend.sync.dto.resp.PresignedUrlResponse;
import com.lifescale.backend.sync.entity.SyncConflict;
import com.lifescale.backend.sync.entity.SyncFileObject;
import com.lifescale.backend.sync.entity.SyncFileVersion;
import com.lifescale.backend.sync.entity.SyncMutation;
import com.lifescale.backend.sync.entity.SyncTombstone;
import com.lifescale.backend.sync.entity.SyncVault;
import com.lifescale.backend.sync.mapper.SyncFileObjectMapper;
import com.lifescale.backend.sync.mapper.SyncFileVersionMapper;
import com.lifescale.backend.sync.mapper.SyncMutationMapper;
import com.lifescale.backend.sync.mapper.SyncTombstoneMapper;
import com.lifescale.backend.sync.storage.SyncObjectStorage;
import com.lifescale.backend.sync.util.PathNormalizer;
import com.lifescale.backend.sync.util.SyncIdGenerator;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.dao.DuplicateKeyException;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import java.io.InputStream;
import java.nio.charset.StandardCharsets;
import java.time.LocalDateTime;
import java.time.format.DateTimeFormatter;
import java.util.Locale;
import java.util.Objects;
import java.util.UUID;

/**
 * 同步对象写入内核。
 *
 * <p>稳定 objectId、客户端基线、设备来源、候选正文和配额差额都在这一层原子收口；
 * Controller 与客户端均不得绕过本服务直接推进当前版本。</p>
 */
@Slf4j
@Service
@RequiredArgsConstructor
public class SyncObjectService {

    public static final String RESULT_APPLIED = "APPLIED";
    public static final String RESULT_DUPLICATED = "DUPLICATED";

    private static final String ACTION_OVERWRITE = "OVERWRITE";
    private static final String ACTION_SAVE_AS = "SAVE_AS";
    private static final String ACTION_KEEP_EDITED = "KEEP_EDITED";
    private static final String ACTION_ACCEPT_DELETE = "ACCEPT_DELETE";

    private final SyncObjectStorage objectStorage;
    private final SyncFileObjectMapper fileObjectMapper;
    private final SyncFileVersionMapper fileVersionMapper;
    private final SyncMutationMapper mutationMapper;
    private final SyncTombstoneMapper tombstoneMapper;
    private final SyncVaultService vaultService;
    private final SyncChangeService changeService;
    private final SyncConflictService conflictService;

    public PresignedUrlResponse presignUpload(SyncVault vault, UploadUrlRequest req) {
        SyncFileObject existing = findByObjectId(vault.getVaultId(), req.getObjectId());
        long versionNo = existing == null || existing.getCurrentVersion() == null
                ? 1L : existing.getCurrentVersion() + 1;
        String objectKey = buildObjectKey(vault.getVaultId(), req.getObjectId(), versionNo);
        return PresignedUrlResponse.builder()
                .url(objectStorage.presignUpload(objectKey))
                .method("PUT")
                .objectKey(objectKey)
                .expireSeconds(900)
                .build();
    }

    public PresignedUrlResponse presignDownload(String vaultId, String objectId, long versionNo) {
        SyncFileVersion version = requireVersion(vaultId, objectId, versionNo);
        return PresignedUrlResponse.builder()
                .url(objectStorage.presignDownload(version.getObjectKey()))
                .method("GET")
                .objectKey(version.getObjectKey())
                .expireSeconds(900)
                .build();
    }

    public InputStream openContent(String vaultId, String objectId, long versionNo) {
        return objectStorage.getObject(requireVersion(vaultId, objectId, versionNo).getObjectKey());
    }

    public long contentLength(String vaultId, String objectId, long versionNo) {
        SyncFileVersion version = requireVersion(vaultId, objectId, versionNo);
        return version.getSize() == null ? objectStorage.headObjectSize(version.getObjectKey()) : version.getSize();
    }

    /** 兼容旧调用；新入口必须传入由会话解析的设备身份。 */
    public CommitObjectResponse commitObject(SyncVault vault, CommitObjectRequest req, String sessionJti) {
        return commitObject(vault, req, sessionJti, sessionJti, "UNKNOWN");
    }

    @Transactional(rollbackFor = Exception.class)
    public CommitObjectResponse commitObject(SyncVault vault, CommitObjectRequest req, String sessionJti,
                                             String deviceId, String platform) {
        SyncMutation duplicate = findMutation(req.getMutationId());
        if (duplicate != null) {
            return buildDuplicatedResponse(duplicate);
        }
        String path = requirePath(req.getPath());
        SyncFileObject existing = findByPath(vault.getVaultId(), path);
        long versionNo = nextVersionNo(existing);
        String objectId = existing == null ? normalizedObjectId(req.getObjectId()) : existing.getObjectId();
        String objectKey = buildObjectKey(vault.getVaultId(), objectId, versionNo);
        long actualSize = objectStorage.headObjectSize(objectKey);
        if (actualSize < 0) {
            throw new BusinessException(ResultCode.RESOURCE_NOT_FOUND, "对象未上传或已失效，请重新上传");
        }
        validateSize(req.getSize(), actualSize, objectKey);
        return finalizeCommit(vault, req, existing, path, objectId, versionNo, objectKey, actualSize,
                sessionJti, deviceId, platform, false);
    }

    @Transactional(rollbackFor = Exception.class)
    public void commitBaseline(SyncVault vault, String path, String mutationId, String sessionJti) {
        if (findMutation(mutationId) == null) {
            SyncMutation mutation = new SyncMutation();
            mutation.setMutationId(mutationId);
            mutation.setVaultId(vault.getVaultId());
            mutation.setOperation(path);
            mutation.setBaseVersion(0L);
            mutation.setSessionJti(sessionJti);
            mutation.setResult(RESULT_APPLIED);
            try {
                mutationMapper.insert(mutation);
            } catch (DuplicateKeyException ignored) {
                // 并发基线提交仍为同一幂等结果。
            }
        }
        String cursor = String.valueOf(changeService.headRev(vault.getVaultId()));
        vaultService.markSynced(vault, cursor);
        log.info("sync 基线已建立: vaultId={}, path={}, cursor={}", vault.getVaultId(), path, cursor);
    }

    /** 兼容旧调用；新入口必须传入由会话解析的设备身份。 */
    public CommitObjectResponse putAndCommit(SyncVault vault, CommitObjectRequest req,
                                             InputStream content, String sessionJti) {
        return putAndCommit(vault, req, content, sessionJti, sessionJti, "UNKNOWN");
    }

    @Transactional(rollbackFor = Exception.class)
    public CommitObjectResponse putAndCommit(SyncVault vault, CommitObjectRequest req, InputStream content,
                                             String sessionJti, String deviceId, String platform) {
        SyncMutation duplicate = findMutation(req.getMutationId());
        if (duplicate != null) {
            return buildDuplicatedResponse(duplicate);
        }
        SyncConflict duplicateConflict = conflictService.findByMutation(req.getMutationId());
        if (duplicateConflict != null) {
            throw new BusinessException(ResultCode.CONFLICT_DETECTED);
        }

        String path = requirePath(req.getPath());
        String requestedObjectId = normalizedObjectId(req.getObjectId());
        SyncFileObject byStableId = fileObjectMapper.selectIncludingDeletedByObjectId(
                vault.getVaultId(), requestedObjectId);
        SyncFileObject existing = byStableId == null ? findByPath(vault.getVaultId(), path) : byStableId;
        long versionNo = nextVersionNo(existing);
        String stableObjectId = existing == null ? requestedObjectId : existing.getObjectId();

        boolean objectMismatch = existing != null && (!existing.getObjectId().equals(requestedObjectId)
                || (!Integer.valueOf(1).equals(existing.getIsDeleted())
                && !Objects.equals(existing.getNormalizedPath(), path)));
        boolean deletedRemotely = existing != null && Integer.valueOf(1).equals(existing.getIsDeleted());
        boolean missingBaseline = existing != null && !deletedRemotely
                && (req.getBaseVersion() == null || req.getBaseVersion() <= 0);
        boolean staleBaseline = existing != null && !deletedRemotely && req.getBaseVersion() != null
                && req.getBaseVersion() > 0 && !req.getBaseVersion().equals(existing.getCurrentVersion());

        SyncFileVersion current = currentVersion(existing);
        if (!objectMismatch && !deletedRemotely && current != null
                && Objects.equals(current.getContentHash(), req.getContentHash())) {
            recordMutation(vault.getVaultId(), stableObjectId, req, sessionJti, RESULT_APPLIED,
                    existing.getCurrentVersion());
            return CommitObjectResponse.builder()
                    .objectId(stableObjectId)
                    .versionNo(existing.getCurrentVersion())
                    .contentHash(current.getContentHash())
                    .result(RESULT_APPLIED)
                    .build();
        }

        if (objectMismatch || deletedRemotely || missingBaseline || staleBaseline) {
            String candidateKey = buildConflictKey(vault.getVaultId(), req.getMutationId());
            objectStorage.putObject(candidateKey, content, req.getSize() == null ? -1 : req.getSize());
            long actualSize = objectStorage.headObjectSize(candidateKey);
            validateSize(req.getSize(), actualSize, candidateKey);
            String type = objectMismatch ? SyncConflictService.TYPE_PATH
                    : deletedRemotely ? SyncConflictService.TYPE_DELETE_EDIT
                    : isTextMediaType(req.getMediaType()) ? SyncConflictService.TYPE_CONTENT
                    : SyncConflictService.TYPE_BINARY;
            conflictService.recordCandidate(vault, stableObjectId, path, type,
                    req.getBaseVersion(), req.getBaseVersion(), existing.getCurrentVersion(),
                    candidateKey, req.getContentHash(), actualSize, mediaType(req.getMediaType()),
                    deviceId, platform, req.getMutationId());
            throw new BusinessException(ResultCode.CONFLICT_DETECTED,
                    missingBaseline ? "客户端缺少当前基线，请升级后处理文件冲突" : "文件冲突");
        }

        String objectKey = buildObjectKey(vault.getVaultId(), stableObjectId, versionNo);
        objectStorage.putObject(objectKey, content, req.getSize() == null ? -1 : req.getSize());
        long actualSize = objectStorage.headObjectSize(objectKey);
        validateSize(req.getSize(), actualSize, objectKey);
        try {
            return finalizeCommit(vault, req, existing, path, stableObjectId, versionNo, objectKey,
                    actualSize, sessionJti, deviceId, platform, false);
        } catch (RuntimeException ex) {
            objectStorage.removeObject(objectKey);
            throw ex;
        }
    }

    /**
     * 原子执行冲突动作。候选正文已在冲突登记时安全落盘，取消不会调用此接口。
     */
    @Transactional(rollbackFor = Exception.class)
    public ConflictResolutionResponse resolveConflict(SyncVault vault, Long conflictId, String requestedAction,
                                                       String sessionJti, String deviceId, String platform) {
        SyncConflict conflict = conflictService.getPending(vault.getVaultId(), conflictId);
        String action = requestedAction == null ? "" : requestedAction.toUpperCase(Locale.ROOT);
        if (ACTION_ACCEPT_DELETE.equals(action)) {
            conflictService.markResolved(conflict, conflict.getPath());
            return resolution(conflict, action, conflict.getObjectId(), conflict.getPath(),
                    conflict.getRemoteVersion(), null);
        }
        if (!(ACTION_OVERWRITE.equals(action) || ACTION_SAVE_AS.equals(action)
                || ACTION_KEEP_EDITED.equals(action))) {
            throw new BusinessException(ResultCode.INVALID_PARAM, "不支持的冲突处理动作");
        }
        if (conflict.getCandidateObjectKey() == null || conflict.getCandidateSize() == null) {
            throw new BusinessException(ResultCode.RESOURCE_NOT_FOUND, "冲突候选内容不存在，请重新同步");
        }

        if (SyncConflictService.TYPE_PATH.equals(conflict.getConflictType())) {
            if (!ACTION_SAVE_AS.equals(action)) {
                throw new BusinessException(ResultCode.INVALID_PARAM, "路径冲突只能使用安全路径保全");
            }
            SyncFileObject moving = findByObjectId(vault.getVaultId(), conflict.getObjectId());
            if (moving == null) {
                throw new BusinessException(ResultCode.RESOURCE_NOT_FOUND, "待移动文件不存在");
            }
            String previousPath = conflict.getCandidatePreviousPath() == null
                    ? moving.getNormalizedPath() : conflict.getCandidatePreviousPath();
            String safePath = nextConflictCopyPath(vault.getVaultId(), conflict.getPath(),
                    conflict.getCandidatePlatform(), conflict.getGmtCreate());
            moving.setNormalizedPath(safePath);
            fileObjectMapper.updateById(moving);
            recordResolutionMutation(vault.getVaultId(), moving.getObjectId(), conflict, action,
                    sessionJti, moving.getCurrentVersion());
            changeService.recordMove(vault, moving.getObjectId(), previousPath, safePath,
                    moving.getCurrentVersion(), conflict.getCandidateContentHash(),
                    conflict.getCandidateSize(), deviceId);
            conflictService.markResolved(conflict, safePath);
            return resolution(conflict, action, moving.getObjectId(), safePath,
                    moving.getCurrentVersion(), conflict.getCandidateContentHash());
        }

        if (ACTION_SAVE_AS.equals(action)) {
            String copyPath = nextConflictCopyPath(vault.getVaultId(), conflict.getPath(),
                    conflict.getCandidatePlatform(), conflict.getGmtCreate());
            String copyObjectId = SyncIdGenerator.nextObjectId();
            if (!vaultService.adjustQuota(vault, conflict.getCandidateSize())) {
                throw new BusinessException(ResultCode.QUOTA_EXCEEDED);
            }
            SyncFileObject copy = upsertFileObject(vault.getVaultId(), copyObjectId, copyPath, 1L);
            insertVersion(vault.getVaultId(), copy.getObjectId(), 1L, conflict.getCandidateContentHash(),
                    conflict.getCandidateSize(), conflict.getCandidateMediaType(), conflict.getCandidateObjectKey(),
                    deviceId, platform, null);
            recordResolutionMutation(vault.getVaultId(), copyObjectId, conflict, action, sessionJti, 1L);
            changeService.recordUpsert(vault, copyObjectId, copyPath, 1L,
                    conflict.getCandidateContentHash(), conflict.getCandidateSize(), deviceId);
            conflictService.markResolved(conflict, copyPath);
            return resolution(conflict, action, copyObjectId, copyPath, 1L,
                    conflict.getCandidateContentHash());
        }

        SyncFileObject object = fileObjectMapper.selectIncludingDeletedByObjectId(
                vault.getVaultId(), conflict.getObjectId());
        if (object == null) {
            object = findByPath(vault.getVaultId(), conflict.getPath());
        }
        boolean wasDeleted = object != null && Integer.valueOf(1).equals(object.getIsDeleted());
        long oldSize = wasDeleted ? 0L : sizeOfCurrent(object);
        Long parentVersion = object == null ? null : object.getCurrentVersion();
        long nextVersion = nextVersionNo(object);
        if (!vaultService.adjustQuota(vault, conflict.getCandidateSize() - oldSize)) {
            throw new BusinessException(ResultCode.QUOTA_EXCEEDED);
        }
        // 覆盖裁决无条件把远端当前内容暴露为历史，即使候选设备恰好相同。
        markCurrentVisible(object, true, deviceId);
        String resolvedPath = conflict.getPath();
        SyncFileObject occupied = findByPath(vault.getVaultId(), resolvedPath);
        if (wasDeleted && occupied != null && !Objects.equals(occupied.getObjectId(), conflict.getObjectId())) {
            resolvedPath = nextConflictCopyPath(vault.getVaultId(), resolvedPath,
                    conflict.getCandidatePlatform(), conflict.getGmtCreate());
        }
        object = upsertFileObject(vault.getVaultId(), conflict.getObjectId(), resolvedPath, nextVersion);
        insertVersion(vault.getVaultId(), object.getObjectId(), nextVersion,
                conflict.getCandidateContentHash(), conflict.getCandidateSize(), conflict.getCandidateMediaType(),
                conflict.getCandidateObjectKey(), deviceId, platform, parentVersion);
        recordResolutionMutation(vault.getVaultId(), object.getObjectId(), conflict, action, sessionJti, nextVersion);
        changeService.recordUpsert(vault, object.getObjectId(), object.getNormalizedPath(), nextVersion,
                conflict.getCandidateContentHash(), conflict.getCandidateSize(), deviceId);
        conflictService.markResolved(conflict, object.getNormalizedPath());
        return resolution(conflict, action, object.getObjectId(), object.getNormalizedPath(), nextVersion,
                conflict.getCandidateContentHash());
    }

    public void deleteObject(SyncVault vault, DeleteObjectRequest req, String sessionJti) {
        deleteObject(vault, req, sessionJti, sessionJti);
    }

    /** 原子移动/重命名；路径占用时保全移动源并登记 PATH 冲突。 */
    @Transactional(rollbackFor = Exception.class)
    public MoveObjectResponse moveObject(SyncVault vault, String objectId, MoveObjectRequest req,
                                         String sessionJti, String deviceId, String platform) {
        SyncMutation duplicate = findMutation(req.getMutationId());
        if (duplicate != null) {
            SyncFileObject current = findByObjectId(vault.getVaultId(), objectId);
            return MoveObjectResponse.builder()
                    .objectId(objectId)
                    .previousPath(req.getPreviousPath())
                    .path(current == null ? req.getPath() : current.getNormalizedPath())
                    .versionNo(duplicate.getBaseVersion())
                    .result(RESULT_DUPLICATED)
                    .build();
        }
        String previousPath = requirePath(req.getPreviousPath());
        String newPath = requirePath(req.getPath());
        SyncFileObject moving = findByObjectId(vault.getVaultId(), objectId);
        if (moving == null || Integer.valueOf(1).equals(moving.getIsDeleted())) {
            throw new BusinessException(ResultCode.RESOURCE_NOT_FOUND, "待移动文件不存在");
        }
        if (!Objects.equals(moving.getNormalizedPath(), previousPath)) {
            throw new BusinessException(ResultCode.CONFLICT_DETECTED, "文件路径基线已变化，请先拉取远端变更");
        }
        if (!Objects.equals(moving.getCurrentVersion(), req.getBaseVersion())) {
            throw new BusinessException(ResultCode.CONFLICT_DETECTED, "文件版本基线已变化，请先拉取远端变更");
        }
        if (previousPath.equals(newPath)) {
            recordMoveMutation(vault.getVaultId(), objectId, req, sessionJti);
            return MoveObjectResponse.builder().objectId(objectId).previousPath(previousPath).path(newPath)
                    .versionNo(moving.getCurrentVersion()).result(RESULT_APPLIED).build();
        }
        SyncFileObject occupied = findByPath(vault.getVaultId(), newPath);
        if (occupied != null && !Integer.valueOf(1).equals(occupied.getIsDeleted())
                && !Objects.equals(occupied.getObjectId(), objectId)) {
            SyncFileVersion source = currentVersion(moving);
            SyncConflict conflict = conflictService.recordCandidate(vault, objectId, newPath,
                    SyncConflictService.TYPE_PATH, req.getBaseVersion(), moving.getCurrentVersion(),
                    occupied.getCurrentVersion(), source == null ? null : source.getObjectKey(),
                    source == null ? null : source.getContentHash(), source == null ? 0L : source.getSize(),
                    source == null ? null : source.getMediaType(), deviceId, platform, req.getMutationId());
            conflictService.setCandidatePreviousPath(conflict, previousPath);
            throw new BusinessException(ResultCode.CONFLICT_DETECTED, "目标路径已被占用");
        }
        moving.setNormalizedPath(newPath);
        fileObjectMapper.updateById(moving);
        recordMoveMutation(vault.getVaultId(), objectId, req, sessionJti);
        SyncFileVersion current = currentVersion(moving);
        changeService.recordMove(vault, objectId, previousPath, newPath, moving.getCurrentVersion(),
                current == null ? null : current.getContentHash(), current == null ? 0L : current.getSize(), deviceId);
        return MoveObjectResponse.builder()
                .objectId(objectId)
                .previousPath(previousPath)
                .path(newPath)
                .versionNo(moving.getCurrentVersion())
                .result(RESULT_APPLIED)
                .build();
    }

    @Transactional(rollbackFor = Exception.class)
    public void deleteObject(SyncVault vault, DeleteObjectRequest req, String sessionJti, String deviceId) {
        if (findMutation(req.getMutationId()) != null) {
            return;
        }
        String path = requirePath(req.getPath());
        SyncFileObject object = findByPath(vault.getVaultId(), path);
        if (object == null || Integer.valueOf(1).equals(object.getIsDeleted())) {
            recordDeleteMutation(vault.getVaultId(), object == null ? null : object.getObjectId(), req, sessionJti);
            return;
        }
        SyncTombstone tombstone = tombstoneMapper.selectOne(new LambdaQueryWrapper<SyncTombstone>()
                .eq(SyncTombstone::getObjectId, object.getObjectId()).last("LIMIT 1"));
        if (tombstone == null) {
            tombstone = new SyncTombstone();
            tombstone.setObjectId(object.getObjectId());
            tombstone.setVaultId(vault.getVaultId());
            tombstone.setDeletedVersion(object.getCurrentVersion() == null ? 0 : object.getCurrentVersion());
            tombstone.setOriginalPath(path);
            tombstone.setExpireAt(LocalDateTime.now().plusDays(90));
            tombstoneMapper.insert(tombstone);
        }
        long currentSize = sizeOfCurrent(object);
        fileObjectMapper.deleteById(object.getId());
        object.setIsDeleted(1);
        vaultService.adjustQuota(vault, -currentSize);
        recordDeleteMutation(vault.getVaultId(), object.getObjectId(), req, sessionJti);
        changeService.recordDelete(vault, object.getObjectId(), path, deviceId);
    }

    public long currentVersionNo(String vaultId, String objectId) {
        SyncFileObject object = findByObjectId(vaultId, objectId);
        return object == null || object.getCurrentVersion() == null ? 0L : object.getCurrentVersion();
    }

    public SyncFileObject findByObjectId(String vaultId, String objectId) {
        return fileObjectMapper.selectOne(new LambdaQueryWrapper<SyncFileObject>()
                .eq(SyncFileObject::getVaultId, vaultId)
                .eq(SyncFileObject::getObjectId, objectId)
                .last("LIMIT 1"));
    }

    private CommitObjectResponse finalizeCommit(SyncVault vault, CommitObjectRequest req,
                                                SyncFileObject existing, String path, String objectId,
                                                long versionNo, String objectKey, long actualSize,
                                                String sessionJti, String deviceId, String platform,
                                                boolean forceHistory) {
        if (existing != null && !Objects.equals(existing.getObjectId(), objectId)) {
            throw new BusinessException(ResultCode.CONFLICT_DETECTED, "目标路径已被占用");
        }
        if (existing != null && (req.getBaseVersion() == null || req.getBaseVersion() <= 0
                || !Objects.equals(req.getBaseVersion(), existing.getCurrentVersion()))) {
            throw new BusinessException(ResultCode.CONFLICT_DETECTED, "客户端基线过期，禁止覆盖当前文件");
        }
        long oldSize = sizeOfCurrent(existing);
        if (!vaultService.adjustQuota(vault, actualSize - oldSize)) {
            throw new BusinessException(ResultCode.QUOTA_EXCEEDED);
        }
        Long parentVersion = existing == null ? null : existing.getCurrentVersion();
        markCurrentVisible(existing, forceHistory, deviceId);
        SyncFileObject object = upsertFileObject(vault.getVaultId(), objectId, path, versionNo);
        insertVersion(vault.getVaultId(), object.getObjectId(), versionNo, req.getContentHash(), actualSize,
                req.getMediaType(), objectKey, deviceId, platform, parentVersion);
        recordMutation(vault.getVaultId(), object.getObjectId(), req, sessionJti, RESULT_APPLIED, versionNo);
        changeService.recordUpsert(vault, object.getObjectId(), path, versionNo,
                req.getContentHash(), actualSize, deviceId);
        return CommitObjectResponse.builder()
                .objectId(object.getObjectId())
                .versionNo(versionNo)
                .contentHash(req.getContentHash())
                .result(RESULT_APPLIED)
                .build();
    }

    private void markCurrentVisible(SyncFileObject object, boolean force, String nextDeviceId) {
        SyncFileVersion current = currentVersion(object);
        if (current == null) {
            return;
        }
        if (SyncHistoryPolicy.shouldArchive(current.getSourceDeviceId(), nextDeviceId, force)) {
            current.setHistoryVisible(1);
            fileVersionMapper.updateById(current);
        }
    }

    private SyncFileVersion insertVersion(String vaultId, String objectId, long versionNo, String hash,
                                          long size, String requestedMediaType, String objectKey,
                                          String deviceId, String platform, Long parentVersion) {
        SyncFileVersion version = new SyncFileVersion();
        version.setObjectId(objectId);
        version.setVaultId(vaultId);
        version.setVersionNo(versionNo);
        version.setContentHash(hash);
        version.setSize(size);
        version.setMediaType(mediaType(requestedMediaType));
        version.setObjectKey(objectKey);
        version.setSourceDeviceId(deviceId);
        version.setSourcePlatform(platform);
        version.setHistoryVisible(0);
        version.setParentVersion(parentVersion);
        fileVersionMapper.insert(version);
        return version;
    }

    private SyncFileVersion currentVersion(SyncFileObject object) {
        if (object == null || object.getCurrentVersion() == null || object.getCurrentVersion() <= 0) {
            return null;
        }
        return fileVersionMapper.selectOne(new LambdaQueryWrapper<SyncFileVersion>()
                .eq(SyncFileVersion::getObjectId, object.getObjectId())
                .eq(SyncFileVersion::getVersionNo, object.getCurrentVersion())
                .last("LIMIT 1"));
    }

    private SyncFileVersion requireVersion(String vaultId, String objectId, long versionNo) {
        SyncFileVersion version = fileVersionMapper.selectOne(new LambdaQueryWrapper<SyncFileVersion>()
                .eq(SyncFileVersion::getVaultId, vaultId)
                .eq(SyncFileVersion::getObjectId, objectId)
                .eq(SyncFileVersion::getVersionNo, versionNo)
                .last("LIMIT 1"));
        if (version == null) {
            throw new BusinessException(ResultCode.RESOURCE_NOT_FOUND, "文件版本不存在");
        }
        return version;
    }

    private long sizeOfCurrent(SyncFileObject object) {
        SyncFileVersion current = currentVersion(object);
        return current == null || current.getSize() == null ? 0L : current.getSize();
    }

    private SyncFileObject findByPath(String vaultId, String path) {
        return fileObjectMapper.selectOne(new LambdaQueryWrapper<SyncFileObject>()
                .eq(SyncFileObject::getVaultId, vaultId)
                .eq(SyncFileObject::getNormalizedPath, path)
                .last("LIMIT 1"));
    }

    private SyncFileObject upsertFileObject(String vaultId, String objectId, String path, long versionNo) {
        SyncFileObject existing = findByPath(vaultId, path);
        if (existing != null) {
            existing.setCurrentVersion(versionNo);
            existing.setIsDeleted(0);
            // 关键：实体携带的旧 gmtModified 会被 updateById 写回，导致
            // MySQL 的 ON UPDATE CURRENT_TIMESTAMP 因值未变化而不触发，
            // gmt_modified 永远停留在创建时间。置 null 让该字段不进 SET，
            // 由数据库自动刷新为当前时间（manifest updatedAt 依赖它）。
            existing.setGmtModified(null);
            fileObjectMapper.updateById(existing);
            return existing;
        }
        existing = fileObjectMapper.selectIncludingDeletedByObjectId(vaultId, normalizedObjectId(objectId));
        if (existing != null) {
            existing.setNormalizedPath(path);
            existing.setCurrentVersion(versionNo);
            existing.setIsDeleted(0);
            if (fileObjectMapper.revive(vaultId, existing.getObjectId(), path, versionNo) != 1) {
                throw new BusinessException(ResultCode.CONFLICT_STATE, "恢复已删除文件失败，请重试");
            }
            return existing;
        }
        SyncFileObject object = new SyncFileObject();
        object.setVaultId(vaultId);
        object.setObjectId(normalizedObjectId(objectId));
        object.setNormalizedPath(path);
        object.setCurrentVersion(versionNo);
        object.setIsDeleted(0);
        fileObjectMapper.insert(object);
        return object;
    }

    private void recordMutation(String vaultId, String objectId, CommitObjectRequest req,
                                String sessionJti, String result, long appliedVersion) {
        SyncMutation mutation = new SyncMutation();
        mutation.setMutationId(req.getMutationId());
        mutation.setVaultId(vaultId);
        mutation.setObjectId(objectId);
        mutation.setOperation(req.getOperation());
        // 保存服务端最终版本，重复 mutationId 才能返回稳定结果。
        mutation.setBaseVersion(appliedVersion);
        mutation.setSessionJti(sessionJti);
        mutation.setResult(result);
        mutationMapper.insert(mutation);
    }

    private void recordResolutionMutation(String vaultId, String objectId, SyncConflict conflict,
                                          String action, String sessionJti, long appliedVersion) {
        String mutationId = "resolve:" + conflict.getId() + ":" + action;
        if (findMutation(mutationId) != null) {
            return;
        }
        SyncMutation mutation = new SyncMutation();
        mutation.setMutationId(mutationId);
        mutation.setVaultId(vaultId);
        mutation.setObjectId(objectId);
        mutation.setOperation(action);
        mutation.setBaseVersion(appliedVersion);
        mutation.setSessionJti(sessionJti);
        mutation.setResult(RESULT_APPLIED);
        mutationMapper.insert(mutation);
    }

    private void recordDeleteMutation(String vaultId, String objectId, DeleteObjectRequest req, String sessionJti) {
        SyncMutation mutation = new SyncMutation();
        mutation.setMutationId(req.getMutationId());
        mutation.setVaultId(vaultId);
        mutation.setObjectId(objectId);
        mutation.setOperation("DELETE");
        mutation.setBaseVersion(0L);
        mutation.setSessionJti(sessionJti);
        mutation.setResult(RESULT_APPLIED);
        try {
            mutationMapper.insert(mutation);
        } catch (DuplicateKeyException ignored) {
            // 并发删除幂等。
        }
    }

    private void recordMoveMutation(String vaultId, String objectId, MoveObjectRequest req, String sessionJti) {
        SyncMutation mutation = new SyncMutation();
        mutation.setMutationId(req.getMutationId());
        mutation.setVaultId(vaultId);
        mutation.setObjectId(objectId);
        mutation.setOperation("MOVE");
        mutation.setBaseVersion(req.getBaseVersion());
        mutation.setSessionJti(sessionJti);
        mutation.setResult(RESULT_APPLIED);
        mutationMapper.insert(mutation);
    }

    private SyncMutation findMutation(String mutationId) {
        return mutationMapper.selectOne(new LambdaQueryWrapper<SyncMutation>()
                .eq(SyncMutation::getMutationId, mutationId).last("LIMIT 1"));
    }

    private CommitObjectResponse buildDuplicatedResponse(SyncMutation mutation) {
        return CommitObjectResponse.builder()
                .objectId(mutation.getObjectId())
                .versionNo(mutation.getBaseVersion() == null ? 0L : mutation.getBaseVersion())
                .result(RESULT_DUPLICATED)
                .build();
    }

    private ConflictResolutionResponse resolution(SyncConflict conflict, String action, String objectId,
                                                  String path, Long versionNo, String hash) {
        return ConflictResolutionResponse.builder()
                .conflictId(conflict.getId())
                .action(action)
                .objectId(objectId)
                .path(path)
                .versionNo(versionNo)
                .contentHash(hash)
                .build();
    }

    private String nextConflictCopyPath(String vaultId, String originalPath, String device,
                                        LocalDateTime conflictTime) {
        int slash = originalPath.lastIndexOf('/');
        String dir = slash >= 0 ? originalPath.substring(0, slash + 1) : "";
        String fileName = slash >= 0 ? originalPath.substring(slash + 1) : originalPath;
        int dot = fileName.lastIndexOf('.');
        String stem = dot > 0 ? fileName.substring(0, dot) : fileName;
        String extension = dot > 0 ? fileName.substring(dot) : "";
        String deviceLabel = device == null || device.isBlank() ? "未知设备"
                : device.replaceAll("[^\\p{L}\\p{N}_-]", "-");
        LocalDateTime time = conflictTime == null ? LocalDateTime.now() : conflictTime;
        String suffix = "（冲突副本-" + deviceLabel + "-"
                + time.format(DateTimeFormatter.ofPattern("yyyyMMdd-HHmmss")) + "）";
        String candidate = dir + stem + suffix + extension;
        int index = 2;
        while (isActivePath(vaultId, candidate)) {
            candidate = dir + stem + suffix + "-" + index++ + extension;
        }
        return candidate;
    }

    private boolean isActivePath(String vaultId, String path) {
        SyncFileObject object = findByPath(vaultId, path);
        return object != null && !Integer.valueOf(1).equals(object.getIsDeleted());
    }

    private void validateSize(Long expectedSize, long actualSize, String objectKey) {
        if (actualSize < 0) {
            objectStorage.removeObject(objectKey);
            throw new BusinessException(ResultCode.STORAGE_UNAVAILABLE);
        }
        if (expectedSize != null && expectedSize != actualSize) {
            objectStorage.removeObject(objectKey);
            throw new BusinessException(ResultCode.CONTENT_HASH_MISMATCH);
        }
    }

    private String requirePath(String rawPath) {
        String path = PathNormalizer.normalize(rawPath);
        if (path.isEmpty()) {
            throw new BusinessException(ResultCode.INVALID_PARAM, "文件路径不合法");
        }
        return path;
    }

    private String normalizedObjectId(String objectId) {
        return objectId == null || objectId.isBlank() ? SyncIdGenerator.nextObjectId() : objectId;
    }

    private long nextVersionNo(SyncFileObject object) {
        return object == null || object.getCurrentVersion() == null ? 1L : object.getCurrentVersion() + 1;
    }

    private String mediaType(String requested) {
        return requested == null || requested.isBlank() ? "application/octet-stream" : requested;
    }

    private boolean isTextMediaType(String mediaType) {
        if (mediaType == null) return false;
        return mediaType.startsWith("text/") || "application/json".equals(mediaType)
                || "application/xml".equals(mediaType) || "application/javascript".equals(mediaType)
                || mediaType.endsWith("markdown") || mediaType.endsWith("+json");
    }

    private String buildObjectKey(String vaultId, String objectId, long versionNo) {
        return "vaults/" + vaultId + "/objects/" + objectId + "/" + Math.max(1L, versionNo);
    }

    private String buildConflictKey(String vaultId, String mutationId) {
        UUID stableId = UUID.nameUUIDFromBytes(mutationId.getBytes(StandardCharsets.UTF_8));
        return "vaults/" + vaultId + "/conflicts/" + stableId;
    }
}
