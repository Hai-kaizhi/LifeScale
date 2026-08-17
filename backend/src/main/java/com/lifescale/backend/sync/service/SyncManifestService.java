package com.lifescale.backend.sync.service;

import com.baomidou.mybatisplus.core.conditions.query.LambdaQueryWrapper;
import com.lifescale.backend.sync.dto.resp.ManifestResponse;
import com.lifescale.backend.sync.entity.SyncFileObject;
import com.lifescale.backend.sync.entity.SyncFileVersion;
import com.lifescale.backend.sync.mapper.SyncFileObjectMapper;
import com.lifescale.backend.sync.mapper.SyncFileVersionMapper;
import lombok.RequiredArgsConstructor;
import org.springframework.stereotype.Service;

import java.util.ArrayList;
import java.util.List;

/** 构造仓库当前态清单；不暴露历史版本或对象存储键。 */
@Service
@RequiredArgsConstructor
public class SyncManifestService {
    private final SyncFileObjectMapper objectMapper;
    private final SyncFileVersionMapper versionMapper;
    private final SyncDirService dirService;
    private final SyncChangeService changeService;

    public ManifestResponse build(String vaultId) {
        List<SyncFileObject> objects = objectMapper.selectList(
                new LambdaQueryWrapper<SyncFileObject>()
                        .eq(SyncFileObject::getVaultId, vaultId)
                        .eq(SyncFileObject::getIsDeleted, 0)
                        .orderByAsc(SyncFileObject::getNormalizedPath));
        List<ManifestResponse.FileEntry> files = new ArrayList<>(objects.size());
        for (SyncFileObject object : objects) {
            SyncFileVersion version = versionMapper.selectOne(
                    new LambdaQueryWrapper<SyncFileVersion>()
                            .eq(SyncFileVersion::getObjectId, object.getObjectId())
                            .eq(SyncFileVersion::getVersionNo, object.getCurrentVersion())
                            .last("LIMIT 1"));
            if (version == null) {
                continue;
            }
            files.add(ManifestResponse.FileEntry.builder()
                    .objectId(object.getObjectId())
                    .versionNo(version.getVersionNo())
                    .path(object.getNormalizedPath())
                    .contentHash(version.getContentHash())
                    .size(version.getSize() == null ? 0 : version.getSize())
                    .mediaType(version.getMediaType())
                    .sourceDeviceId(version.getSourceDeviceId())
                    .updatedAt(object.getGmtModified())
                    .build());
        }
        List<String> directories = dirService.listActiveDirs(vaultId).stream()
                .map(d -> d.getPath())
                // 与客户端 is_syncable_relative 对齐：过滤内部/隐藏路径段
                // （.lifescale 等运行时目录、隐藏目录）。历史残留的脏目录
                // （测试/旧版本上传）不再暴露给客户端，避免云端清单与
                // 本地知识库对不上。
                .filter(SyncManifestService::isVisibleDirPath)
                .sorted()
                .toList();
        return ManifestResponse.builder()
                .headRev(changeService.headRev(vaultId))
                .files(files)
                .directories(directories)
                .build();
    }

    /** 目录路径是否对客户端可见：任何路径段不得以 `.` 开头（含 .lifescale/.obsidian/隐藏目录）。 */
    static boolean isVisibleDirPath(String path) {
        if (path == null || path.isEmpty()) {
            return false;
        }
        for (String segment : path.split("/")) {
            if (segment.startsWith(".")) {
                return false;
            }
        }
        return true;
    }
}
