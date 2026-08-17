package com.lifescale.backend.sync.service;

import com.baomidou.mybatisplus.core.conditions.query.LambdaQueryWrapper;
import com.lifescale.backend.common.exception.BusinessException;
import com.lifescale.backend.common.response.ResultCode;
import com.lifescale.backend.sync.dto.req.CommitObjectRequest;
import com.lifescale.backend.sync.dto.req.DeleteObjectRequest;
import com.lifescale.backend.sync.entity.SyncConflict;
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

import java.io.ByteArrayInputStream;
import java.nio.charset.StandardCharsets;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertNotNull;
import static org.junit.jupiter.api.Assertions.assertNull;
import static org.junit.jupiter.api.Assertions.assertThrows;
import static org.mockito.ArgumentMatchers.anyString;
import static org.mockito.Mockito.doNothing;
import static org.mockito.Mockito.when;

@SpringBootTest(properties = "spring.profiles.active=dev")
class SyncDeleteEditConflictIntegrationTest {

    @Autowired
    SyncVaultService vaultService;
    @Autowired
    SyncObjectService objectService;
    @Autowired
    SyncConflictService conflictService;
    @Autowired
    SyncFileObjectMapper objectMapper;
    @Autowired
    SyncFileVersionMapper versionMapper;

    @MockBean
    SyncObjectStorage objectStorage;

    @Test
    @DisplayName("DELETE_EDIT：409 后冲突持久，KEEP_EDITED 复活稳定对象并恢复配额")
    void deleteEditConflictPersistsAndRestoresStableObject() {
        long nonce = System.nanoTime();
        SyncVault vault = vaultService.getOrCreateVault(91000L + nonce % 100000L);
        String objectId = "obj_delete_edit_" + nonce;
        String path = "notes/delete-edit-" + nonce + ".txt";

        SyncFileObject object = new SyncFileObject();
        object.setVaultId(vault.getVaultId());
        object.setObjectId(objectId);
        object.setNormalizedPath(path);
        object.setCurrentVersion(1L);
        object.setIsDeleted(0);
        objectMapper.insert(object);

        SyncFileVersion version = new SyncFileVersion();
        version.setVaultId(vault.getVaultId());
        version.setObjectId(objectId);
        version.setVersionNo(1L);
        version.setContentHash("1111111111111111");
        version.setSize(4L);
        version.setMediaType("text/plain");
        version.setObjectKey("vaults/" + vault.getVaultId() + "/objects/" + objectId + "/1");
        version.setSourceDeviceId("device-B");
        version.setSourcePlatform("ANDROID");
        version.setHistoryVisible(0);
        versionMapper.insert(version);

        DeleteObjectRequest delete = new DeleteObjectRequest();
        delete.setMutationId("delete-" + nonce);
        delete.setPath(path);
        objectService.deleteObject(vault, delete, "session-B", "device-B");

        assertNull(objectMapper.selectOne(new LambdaQueryWrapper<SyncFileObject>()
                .eq(SyncFileObject::getObjectId, objectId)));
        assertEquals(1, objectMapper.selectIncludingDeletedByObjectId(vault.getVaultId(), objectId).getIsDeleted());

        byte[] candidate = "edited".getBytes(StandardCharsets.UTF_8);
        doNothing().when(objectStorage).putObject(anyString(), org.mockito.ArgumentMatchers.any(),
                org.mockito.ArgumentMatchers.anyLong());
        when(objectStorage.headObjectSize(anyString())).thenReturn((long) candidate.length);

        CommitObjectRequest request = new CommitObjectRequest();
        request.setMutationId("edit-" + nonce);
        request.setObjectId(objectId);
        request.setPath(path);
        request.setContentHash("2222222222222222");
        request.setSize((long) candidate.length);
        request.setMediaType("text/plain");
        request.setOperation("UPLOAD");
        request.setBaseVersion(1L);

        BusinessException thrown = assertThrows(BusinessException.class,
                () -> objectService.putAndCommit(vault, request, new ByteArrayInputStream(candidate),
                        "session-A", "device-A", "DESKTOP"));
        assertEquals(ResultCode.CONFLICT_DETECTED, thrown.getResultCode());

        SyncConflict conflict = conflictService.listPendingConflicts(vault.getVaultId()).stream()
                .filter(item -> objectId.equals(item.getObjectId()))
                .findFirst()
                .orElseThrow();
        assertEquals(SyncConflictService.TYPE_DELETE_EDIT, conflict.getConflictType());
        assertNotNull(conflict.getCandidateObjectKey());

        var resolved = objectService.resolveConflict(vault, conflict.getId(), "KEEP_EDITED",
                "session-A", "device-A", "DESKTOP");
        assertEquals(objectId, resolved.getObjectId());
        assertEquals(2L, resolved.getVersionNo());

        SyncFileObject restored = objectMapper.selectOne(new LambdaQueryWrapper<SyncFileObject>()
                .eq(SyncFileObject::getObjectId, objectId));
        assertNotNull(restored);
        assertEquals(0, restored.getIsDeleted());
        assertEquals(2L, restored.getCurrentVersion());
        assertEquals((long) candidate.length, vaultService.findByUserId(vault.getUserId()).getQuotaUsed());
    }
}
