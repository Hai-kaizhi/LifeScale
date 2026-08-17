package com.lifescale.backend.sync.service;

import com.baomidou.mybatisplus.core.conditions.query.LambdaQueryWrapper;
import com.lifescale.backend.common.exception.BusinessException;
import com.lifescale.backend.common.response.ResultCode;
import com.lifescale.backend.sync.entity.SyncFileObject;
import com.lifescale.backend.sync.entity.SyncFileVersion;
import com.lifescale.backend.sync.entity.SyncMutation;
import com.lifescale.backend.sync.entity.SyncVault;
import com.lifescale.backend.sync.mapper.SyncFileObjectMapper;
import com.lifescale.backend.sync.mapper.SyncFileVersionMapper;
import com.lifescale.backend.sync.mapper.SyncMutationMapper;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.dao.DuplicateKeyException;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import java.time.LocalDateTime;
import java.util.ArrayList;
import java.util.List;
import java.util.Objects;

/** 设备切换可见历史与快照式回滚。 */
@Slf4j
@Service
@RequiredArgsConstructor
public class SyncVersionService {

    public static final long VERSION_RETAIN_DAYS = 90L;

    private final SyncFileVersionMapper fileVersionMapper;
    private final SyncFileObjectMapper fileObjectMapper;
    private final SyncMutationMapper mutationMapper;
    private final SyncChangeService changeService;
    private final SyncVaultService vaultService;

    /** 当前版本固定首行，其余只返回 90 天内由设备来源切换形成的可见历史。 */
    public List<SyncFileVersion> listVersions(String vaultId, String objectId) {
        SyncFileObject object = requireObject(vaultId, objectId);
        SyncFileVersion current = findVersion(vaultId, objectId, object.getCurrentVersion());
        List<SyncFileVersion> result = new ArrayList<>();
        if (current != null) {
            result.add(current);
        }
        List<SyncFileVersion> histories = fileVersionMapper.selectList(
                new LambdaQueryWrapper<SyncFileVersion>()
                        .eq(SyncFileVersion::getVaultId, vaultId)
                        .eq(SyncFileVersion::getObjectId, objectId)
                        .eq(SyncFileVersion::getHistoryVisible, 1)
                        .ge(SyncFileVersion::getGmtCreate, LocalDateTime.now().minusDays(VERSION_RETAIN_DAYS))
                        .ne(SyncFileVersion::getVersionNo, object.getCurrentVersion())
                        .orderByDesc(SyncFileVersion::getGmtCreate));
        result.addAll(histories);
        return result;
    }

    public SyncFileVersion rollback(SyncVault vault, String objectId, long targetVersionNo,
                                    String mutationId, String sessionJti) {
        return rollback(vault, objectId, targetVersionNo, mutationId, sessionJti, sessionJti, "UNKNOWN");
    }

    /**
     * 回滚生成一个新的当前版本，历史条目从不改写。是否归档回滚前当前内容仍按设备来源切换判断。
     */
    @Transactional(rollbackFor = Exception.class)
    public SyncFileVersion rollback(SyncVault vault, String objectId, long targetVersionNo,
                                    String mutationId, String sessionJti, String deviceId, String platform) {
        SyncMutation duplicate = mutationMapper.selectOne(new LambdaQueryWrapper<SyncMutation>()
                .eq(SyncMutation::getMutationId, mutationId).last("LIMIT 1"));
        if (duplicate != null && duplicate.getObjectId() != null) {
            SyncFileVersion existing = findVersion(vault.getVaultId(), duplicate.getObjectId(),
                    duplicate.getBaseVersion());
            if (existing != null) {
                return existing;
            }
        }

        SyncFileObject object = requireObject(vault.getVaultId(), objectId);
        SyncFileVersion target = findVersion(vault.getVaultId(), objectId, targetVersionNo);
        if (target == null || (target.getGmtCreate() != null
                && target.getGmtCreate().isBefore(LocalDateTime.now().minusDays(VERSION_RETAIN_DAYS))
                && !Objects.equals(targetVersionNo, object.getCurrentVersion()))) {
            throw new BusinessException(ResultCode.RESOURCE_NOT_FOUND, "目标版本不存在或已超出 90 天窗口");
        }
        SyncFileVersion current = findVersion(vault.getVaultId(), objectId, object.getCurrentVersion());
        long oldSize = current == null || current.getSize() == null ? 0L : current.getSize();
        long targetSize = target.getSize() == null ? 0L : target.getSize();
        if (!vaultService.adjustQuota(vault, targetSize - oldSize)) {
            throw new BusinessException(ResultCode.QUOTA_EXCEEDED);
        }

        if (current != null && SyncHistoryPolicy.shouldArchive(
                current.getSourceDeviceId(), deviceId, false)) {
            current.setHistoryVisible(1);
            fileVersionMapper.updateById(current);
        }

        long newVersionNo = (object.getCurrentVersion() == null ? 0L : object.getCurrentVersion()) + 1;
        SyncFileVersion rolled = new SyncFileVersion();
        rolled.setObjectId(objectId);
        rolled.setVaultId(vault.getVaultId());
        rolled.setVersionNo(newVersionNo);
        rolled.setContentHash(target.getContentHash());
        rolled.setSize(target.getSize());
        rolled.setMediaType(target.getMediaType());
        // 正文不可变，可安全复用；下载必须通过版本记录中的 objectKey 定位。
        rolled.setObjectKey(target.getObjectKey());
        rolled.setParentVersion(targetVersionNo);
        rolled.setSourceDeviceId(deviceId);
        rolled.setSourcePlatform(platform);
        rolled.setHistoryVisible(0);
        fileVersionMapper.insert(rolled);

        object.setCurrentVersion(newVersionNo);
        object.setIsDeleted(0);
        fileObjectMapper.updateById(object);

        SyncMutation mutation = new SyncMutation();
        mutation.setMutationId(mutationId);
        mutation.setVaultId(vault.getVaultId());
        mutation.setObjectId(objectId);
        mutation.setOperation("ROLLBACK");
        mutation.setBaseVersion(newVersionNo);
        mutation.setSessionJti(sessionJti);
        mutation.setResult(SyncObjectService.RESULT_APPLIED);
        try {
            mutationMapper.insert(mutation);
        } catch (DuplicateKeyException ignored) {
            // 并发重试由 mutationId 收敛。
        }

        changeService.recordUpsert(vault, objectId, object.getNormalizedPath(), newVersionNo,
                target.getContentHash(), targetSize, deviceId);
        log.info("sync 历史回滚: vaultId={}, objectId={}, target={}, newVersion={}",
                vault.getVaultId(), objectId, targetVersionNo, newVersionNo);
        return rolled;
    }

    private SyncFileObject requireObject(String vaultId, String objectId) {
        SyncFileObject object = fileObjectMapper.selectOne(new LambdaQueryWrapper<SyncFileObject>()
                .eq(SyncFileObject::getVaultId, vaultId)
                .eq(SyncFileObject::getObjectId, objectId)
                .last("LIMIT 1"));
        if (object == null) {
            throw new BusinessException(ResultCode.RESOURCE_NOT_FOUND, "文件对象不存在");
        }
        return object;
    }

    private SyncFileVersion findVersion(String vaultId, String objectId, Long versionNo) {
        if (versionNo == null) {
            return null;
        }
        return fileVersionMapper.selectOne(new LambdaQueryWrapper<SyncFileVersion>()
                .eq(SyncFileVersion::getVaultId, vaultId)
                .eq(SyncFileVersion::getObjectId, objectId)
                .eq(SyncFileVersion::getVersionNo, versionNo)
                .last("LIMIT 1"));
    }
}
