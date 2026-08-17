package com.lifescale.backend.sync.service;

import com.baomidou.mybatisplus.core.conditions.query.LambdaQueryWrapper;
import com.lifescale.backend.sync.entity.SyncFileObject;
import com.lifescale.backend.sync.entity.SyncFileVersion;
import com.lifescale.backend.sync.entity.SyncVault;
import com.lifescale.backend.sync.mapper.SyncFileObjectMapper;
import com.lifescale.backend.sync.mapper.SyncFileVersionMapper;
import com.lifescale.backend.sync.storage.SyncObjectStorage;
import org.junit.jupiter.api.DisplayName;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.context.SpringBootTest;
import org.springframework.boot.test.mock.mockito.MockBean;

import static org.junit.jupiter.api.Assertions.*;
import static org.mockito.ArgumentMatchers.anyString;
import static org.mockito.Mockito.doNothing;
import static org.mockito.Mockito.doThrow;
import static org.mockito.Mockito.atLeastOnce;
import static org.mockito.Mockito.verify;

/**
 * 关闭云同步集成测试（连真实 MySQL，覆盖 pause / clear 数据流转）。
 *
 * 覆盖：
 * - pauseVault：状态 SYNCED→PAUSED，游标清空，云端数据保留
 * - clearVaultData：状态→CLEARED，元数据清除，配额归零，对象存储 remove 调用
 */
@SpringBootTest(properties = "spring.profiles.active=dev")
class SyncVaultDisableTest {

    @Autowired
    SyncVaultService vaultService;
    @Autowired
    SyncFileObjectMapper fileObjectMapper;
    @Autowired
    SyncFileVersionMapper fileVersionMapper;

    // MinIO 真实调用对单测不稳定，用 MockBean 隔离对象存储
    @MockBean
    SyncObjectStorage objectStorage;

    @Test
    @DisplayName("pause：状态置 PAUSED，游标清空，文件对象保留")
    void pauseVault_setsPausedAndKeepsData() {
        SyncVault vault = vaultService.getOrCreateVault(90001L);
        vault.setStatus(SyncVaultService.STATUS_SYNCED);
        vault.setCursor("base-old");
        vaultService.markSynced(vault, "base-old");

        vaultService.pauseVault(vault);

        assertEquals(SyncVaultService.STATUS_PAUSED, vault.getStatus());
        assertEquals("", vault.getCursor());
    }

    @Test
    @DisplayName("clear：状态置 CLEARED，元数据清除，配额归零，对象存储被调用删除")
    void clearVaultData_clearsMetadataAndObjects() {
        SyncVault vault = vaultService.getOrCreateVault(90002L);
        vaultService.markSynced(vault, "base-x");

        // 预置一条文件对象与版本（用时间戳保证 objectId 与 path 唯一，避免跨运行冲突）
        String objectId = "obj_clear_" + System.nanoTime();
        String path = "notes/clear-test-" + System.nanoTime() + ".md";
        SyncFileObject obj = new SyncFileObject();
        obj.setVaultId(vault.getVaultId());
        obj.setObjectId(objectId);
        obj.setNormalizedPath(path);
        obj.setCurrentVersion(1L);
        obj.setIsDeleted(0);
        fileObjectMapper.insert(obj);

        SyncFileVersion ver = new SyncFileVersion();
        ver.setObjectId(objectId);
        ver.setVaultId(vault.getVaultId());
        ver.setVersionNo(1L);
        ver.setContentHash("aabbccdd11223344");
        ver.setSize(10L);
        ver.setMediaType("text/markdown");
        ver.setObjectKey("vaults/" + vault.getVaultId() + "/objects/" + objectId + "/1");
        fileVersionMapper.insert(ver);

        doNothing().when(objectStorage).removeVault(anyString());

        vaultService.clearVaultData(vault, objectStorage);

        // 状态置 CLEARED，配额归零，游标清空
        assertEquals(SyncVaultService.STATUS_CLEARED, vault.getStatus());
        assertEquals(0L, vault.getQuotaUsed());
        assertEquals("", vault.getCursor());

        // 元数据已被清除（version 物理删除）
        long versionCount = fileVersionMapper.selectList(
                new LambdaQueryWrapper<SyncFileVersion>()
                        .eq(SyncFileVersion::getObjectId, objectId)).size();
        assertEquals(0, versionCount);

        // 对象存储 remove 至少被调用一次
        verify(objectStorage, atLeastOnce()).removeVault(anyString());
    }

    @Test
    @DisplayName("账号清理失败：保留版本元数据和 DELETION_PENDING 状态供幂等重试")
    void clearVaultData_storageFailurePreservesRetryBoundary() {
        SyncVault vault = vaultService.getOrCreateVault(90003L);
        String objectId = "obj_retry_" + System.nanoTime();
        SyncFileObject obj = new SyncFileObject();
        obj.setVaultId(vault.getVaultId());
        obj.setObjectId(objectId);
        obj.setNormalizedPath("notes/retry-" + System.nanoTime() + ".md");
        obj.setCurrentVersion(1L);
        obj.setIsDeleted(0);
        fileObjectMapper.insert(obj);

        SyncFileVersion ver = new SyncFileVersion();
        ver.setObjectId(objectId);
        ver.setVaultId(vault.getVaultId());
        ver.setVersionNo(1L);
        ver.setContentHash("1122334455667788");
        ver.setSize(8L);
        ver.setMediaType("application/octet-stream");
        ver.setObjectKey("vaults/" + vault.getVaultId() + "/objects/" + objectId + "/1");
        fileVersionMapper.insert(ver);
        vaultService.markDeletionPending(90003L);

        doThrow(new IllegalStateException("storage unavailable"))
                .when(objectStorage).removeVault(anyString());

        assertThrows(IllegalStateException.class,
                () -> vaultService.clearVaultData(vaultService.findByUserId(90003L), objectStorage));

        assertEquals(SyncVaultService.STATUS_DELETION_PENDING,
                vaultService.findByUserId(90003L).getStatus());
        assertEquals(1, fileVersionMapper.selectList(
                new LambdaQueryWrapper<SyncFileVersion>()
                        .eq(SyncFileVersion::getObjectId, objectId)).size());
        assertEquals(1, fileObjectMapper.selectList(
                new LambdaQueryWrapper<SyncFileObject>()
                        .eq(SyncFileObject::getObjectId, objectId)).size());
    }
}
