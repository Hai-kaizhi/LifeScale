package com.lifescale.backend.sync.service;

import com.baomidou.mybatisplus.core.conditions.query.LambdaQueryWrapper;
import com.baomidou.mybatisplus.core.conditions.query.QueryWrapper;
import com.lifescale.backend.common.config.LifeScaleProperties;
import com.lifescale.backend.sync.entity.SyncConflict;
import com.lifescale.backend.sync.entity.SyncFileObject;
import com.lifescale.backend.sync.entity.SyncFileVersion;
import com.lifescale.backend.sync.entity.SyncTombstone;
import com.lifescale.backend.sync.mapper.SyncConflictMapper;
import com.lifescale.backend.sync.mapper.SyncFileObjectMapper;
import com.lifescale.backend.sync.mapper.SyncFileVersionMapper;
import com.lifescale.backend.sync.mapper.SyncTombstoneMapper;
import com.lifescale.backend.sync.storage.SyncObjectStorage;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.scheduling.annotation.Scheduled;
import org.springframework.stereotype.Service;

import java.time.LocalDateTime;
import java.util.HashSet;
import java.util.List;
import java.util.Set;

/** 清理超过 90 天且不再被当前版本、冲突、回滚链或 tombstone 引用的版本。 */
@Slf4j
@Service
@RequiredArgsConstructor
public class SyncVersionCleanupService {

    private final LifeScaleProperties properties;
    private final SyncFileVersionMapper versionMapper;
    private final SyncFileObjectMapper objectMapper;
    private final SyncConflictMapper conflictMapper;
    private final SyncTombstoneMapper tombstoneMapper;
    private final SyncObjectStorage objectStorage;

    @Scheduled(cron = "0 20 3 * * *")
    public void scheduledCleanup() {
        if (!properties.getSync().isCleanupEnabled()) {
            return;
        }
        CleanupResult result = cleanupBefore(LocalDateTime.now().minusDays(90));
        log.info("sync 版本清理完成: count={}, bytes={}", result.count(), result.bytes());
    }

    public CleanupResult cleanupBefore(LocalDateTime cutoff) {
        List<SyncFileVersion> candidates = versionMapper.selectList(
                new LambdaQueryWrapper<SyncFileVersion>().lt(SyncFileVersion::getGmtCreate, cutoff));
        if (candidates.isEmpty()) {
            return new CleanupResult(0, 0L);
        }
        Set<String> protectedKeys = protectedVersionKeys(candidates);
        int count = 0;
        long bytes = 0L;
        for (SyncFileVersion version : candidates) {
            if (protectedKeys.contains(key(version.getObjectId(), version.getVersionNo()))) {
                continue;
            }
            try {
                objectStorage.removeObject(version.getObjectKey());
                versionMapper.deleteById(version.getId());
                count++;
                bytes += version.getSize() == null ? 0L : version.getSize();
            } catch (RuntimeException ex) {
                log.warn("sync 版本清理失败，将在下次重试: objectId={}, versionNo={}, err={}",
                        version.getObjectId(), version.getVersionNo(), ex.getMessage());
            }
        }
        return new CleanupResult(count, bytes);
    }

    private Set<String> protectedVersionKeys(List<SyncFileVersion> candidates) {
        Set<String> keys = new HashSet<>();
        List<SyncFileObject> objects = objectMapper.selectList(
                new QueryWrapper<SyncFileObject>().select("object_id", "current_version"));
        for (SyncFileObject object : objects) {
            keys.add(key(object.getObjectId(), object.getCurrentVersion()));
        }
        List<SyncTombstone> tombstones = tombstoneMapper.selectList(
                new QueryWrapper<SyncTombstone>().select("object_id", "deleted_version"));
        for (SyncTombstone tombstone : tombstones) {
            keys.add(key(tombstone.getObjectId(), tombstone.getDeletedVersion()));
        }
        List<SyncConflict> conflicts = conflictMapper.selectList(
                new QueryWrapper<SyncConflict>().eq("resolve_status", "PENDING"));
        for (SyncConflict conflict : conflicts) {
            keys.add(key(conflict.getObjectId(), conflict.getBaselineVersion()));
            keys.add(key(conflict.getObjectId(), conflict.getLocalVersion()));
            keys.add(key(conflict.getObjectId(), conflict.getRemoteVersion()));
        }
        List<SyncFileVersion> versionLinks = versionMapper.selectList(
                new QueryWrapper<SyncFileVersion>()
                        .isNotNull("parent_version")
                        .select("object_id", "parent_version"));
        for (SyncFileVersion version : versionLinks) {
            if (version.getParentVersion() != null) {
                keys.add(key(version.getObjectId(), version.getParentVersion()));
            }
        }
        return keys;
    }

    private String key(String objectId, Long versionNo) {
        return objectId + ":" + (versionNo == null ? 0L : versionNo);
    }

    public record CleanupResult(int count, long bytes) {}
}
