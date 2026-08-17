package com.lifescale.backend.sync.service;

import com.baomidou.mybatisplus.core.conditions.Wrapper;
import com.lifescale.backend.common.config.LifeScaleProperties;
import com.lifescale.backend.sync.entity.SyncConflict;
import com.lifescale.backend.sync.entity.SyncFileObject;
import com.lifescale.backend.sync.entity.SyncFileVersion;
import com.lifescale.backend.sync.mapper.SyncConflictMapper;
import com.lifescale.backend.sync.mapper.SyncFileObjectMapper;
import com.lifescale.backend.sync.mapper.SyncFileVersionMapper;
import com.lifescale.backend.sync.mapper.SyncTombstoneMapper;
import com.lifescale.backend.sync.storage.SyncObjectStorage;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.extension.ExtendWith;
import org.mockito.Mock;
import org.mockito.junit.jupiter.MockitoExtension;

import java.time.LocalDateTime;
import java.util.List;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.Mockito.never;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

@ExtendWith(MockitoExtension.class)
class SyncVersionCleanupServiceTest {

    @Mock private SyncFileVersionMapper versionMapper;
    @Mock private SyncFileObjectMapper objectMapper;
    @Mock private SyncConflictMapper conflictMapper;
    @Mock private SyncTombstoneMapper tombstoneMapper;
    @Mock private SyncObjectStorage objectStorage;
    private SyncVersionCleanupService service;

    @BeforeEach
    void setUp() {
        service = new SyncVersionCleanupService(new LifeScaleProperties(), versionMapper, objectMapper,
                conflictMapper, tombstoneMapper, objectStorage);
        when(tombstoneMapper.selectList(any(Wrapper.class))).thenReturn(List.of());
    }

    @Test
    void removesExpiredIntermediateButNeverCurrentVersion() {
        SyncFileVersion old = version(1L, 1L, "objects/1", 10L);
        SyncFileVersion current = version(2L, 2L, "objects/2", 20L);
        when(versionMapper.selectList(any(Wrapper.class)))
                .thenReturn(List.of(old, current), List.of());
        when(objectMapper.selectList(any(Wrapper.class))).thenReturn(List.of(object("obj", 2L)));
        when(conflictMapper.selectList(any(Wrapper.class))).thenReturn(List.of());

        SyncVersionCleanupService.CleanupResult result = service.cleanupBefore(LocalDateTime.now());

        assertEquals(1, result.count());
        assertEquals(10L, result.bytes());
        verify(objectStorage).removeObject("objects/1");
        verify(versionMapper).deleteById(1L);
        verify(versionMapper, never()).deleteById(2L);
    }

    @Test
    void pendingConflictProtectsReferencedRemoteVersion() {
        SyncFileVersion old = version(1L, 1L, "objects/1", 10L);
        when(versionMapper.selectList(any(Wrapper.class)))
                .thenReturn(List.of(old), List.of());
        when(objectMapper.selectList(any(Wrapper.class))).thenReturn(List.of(object("obj", 2L)));
        SyncConflict conflict = new SyncConflict();
        conflict.setObjectId("obj");
        conflict.setRemoteVersion(1L);
        conflict.setResolveStatus("PENDING");
        when(conflictMapper.selectList(any(Wrapper.class))).thenReturn(List.of(conflict));

        SyncVersionCleanupService.CleanupResult result = service.cleanupBefore(LocalDateTime.now());

        assertEquals(0, result.count());
        verify(objectStorage, never()).removeObject(any());
    }

    private SyncFileVersion version(Long id, Long versionNo, String key, Long size) {
        SyncFileVersion version = new SyncFileVersion();
        version.setId(id);
        version.setObjectId("obj");
        version.setVersionNo(versionNo);
        version.setObjectKey(key);
        version.setSize(size);
        return version;
    }

    private SyncFileObject object(String objectId, Long currentVersion) {
        SyncFileObject object = new SyncFileObject();
        object.setObjectId(objectId);
        object.setCurrentVersion(currentVersion);
        return object;
    }
}
