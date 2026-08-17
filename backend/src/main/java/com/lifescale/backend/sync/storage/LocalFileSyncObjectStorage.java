package com.lifescale.backend.sync.storage;

import com.lifescale.backend.common.exception.BusinessException;
import com.lifescale.backend.common.response.ResultCode;
import lombok.extern.slf4j.Slf4j;

import java.io.IOException;
import java.io.InputStream;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.Paths;
import java.nio.file.StandardCopyOption;
import java.util.stream.Stream;

/**
 * 本地文件系统对象存储实现（v0.4.1 新增，R-INF-209 可切换存储）。
 *
 * 开发期默认实现：对象正文落本地磁盘（代码区外 runtime-data/sync 目录，可配置），
 * 后端流式中转，不依赖 MinIO/OSS。未来切到 OSS 只需在配置切换实现，业务层零改动。
 *
 * 对象键格式沿用 vaults/{vaultId}/objects/{objectId}/{versionNo}，落盘结构与之对应。
 *
 * 并发与原子性：
 * - 写入用 tmp 文件 + atomic move（Files.move with ATOMIC_MOVE），失败保留 tmp 不污染目标；
 * - 目录创建幂等（createDirectories）。
 *
 * presigned 方法在本实现下抛 UnsupportedOperationException（本地文件系统不支持预签名 URL）。
 */
@Slf4j
public class LocalFileSyncObjectStorage implements SyncObjectStorage {

    /** 对象落盘根目录（配置注入，默认代码区外 runtime-data/sync） */
    private final Path root;

    public LocalFileSyncObjectStorage(String localRoot) {
        this.root = Paths.get(localRoot).toAbsolutePath().normalize();
        try {
            Files.createDirectories(this.root);
        } catch (IOException e) {
            // 不阻断启动：写入时再按 STORAGE_UNAVAILABLE 报错（与 MinIO ensureBucket 一致的不阻断策略）
            log.warn("sync 本地存储根目录创建失败: root={}, err={}", this.root, e.getMessage());
        }
        log.info("sync 本地对象存储就绪: root={}", this.root);
    }

    @Override
    public String presignUpload(String objectKey) {
        throw new UnsupportedOperationException("本地文件存储不支持 presigned URL，请使用流式中转端点");
    }

    @Override
    public String presignDownload(String objectKey) {
        throw new UnsupportedOperationException("本地文件存储不支持 presigned URL，请使用流式中转端点");
    }

    @Override
    public long headObjectSize(String objectKey) {
        Path target = resolveObjectPath(objectKey);
        if (!Files.isRegularFile(target)) {
            return -1L;
        }
        try {
            return Files.size(target);
        } catch (IOException e) {
            log.debug("本地对象 HEAD 失败 objectKey={}, err={}", objectKey, e.getMessage());
            return -1L;
        }
    }

    @Override
    public void removeObject(String objectKey) {
        Path target = resolveObjectPath(objectKey);
        try {
            Files.deleteIfExists(target);
        } catch (IOException e) {
            log.warn("本地对象删除失败 objectKey={}, err={}", objectKey, e.getMessage());
            throw new BusinessException(ResultCode.STORAGE_UNAVAILABLE);
        }
    }

    @Override
    public void putObject(String objectKey, InputStream in, long size) {
        Path target = resolveObjectPath(objectKey);
        try {
            Files.createDirectories(target.getParent());
        } catch (IOException e) {
            log.warn("本地存储目录创建失败 objectKey={}, err={}", objectKey, e.getMessage());
            throw new BusinessException(ResultCode.STORAGE_UNAVAILABLE);
        }
        // 原子写入：先写 tmp 文件，再 ATOMIC_MOVE 到目标。失败保留 tmp 不污染目标。
        Path tmp = target.resolveSibling(target.getFileName() + ".tmp-" + Thread.currentThread().getId());
        try (InputStream src = in) {
            Files.copy(src, tmp, StandardCopyOption.REPLACE_EXISTING);
            try {
                Files.move(tmp, target, StandardCopyOption.ATOMIC_MOVE, StandardCopyOption.REPLACE_EXISTING);
            } catch (IOException atomic) {
                // 文件系统不支持 ATOMIC_MOVE 时回退到普通 move
                Files.move(tmp, target, StandardCopyOption.REPLACE_EXISTING);
            }
        } catch (IOException e) {
            tryDelete(tmp);
            log.warn("本地对象写入失败 objectKey={}, err={}", objectKey, e.getMessage());
            throw new BusinessException(ResultCode.STORAGE_UNAVAILABLE);
        }
    }

    @Override
    public InputStream getObject(String objectKey) {
        Path target = resolveObjectPath(objectKey);
        if (!Files.isRegularFile(target)) {
            throw new BusinessException(ResultCode.RESOURCE_NOT_FOUND, "对象不存在或已失效");
        }
        try {
            return Files.newInputStream(target);
        } catch (IOException e) {
            log.warn("本地对象读取失败 objectKey={}, err={}", objectKey, e.getMessage());
            throw new BusinessException(ResultCode.STORAGE_UNAVAILABLE);
        }
    }

    /**
     * 清空某个 vault 的全部对象（clearVaultData 调用）。
     */
    @Override
    public void removeVault(String vaultId) {
        Path vaultDir = resolveObjectPath("vaults/" + vaultId);
        if (!Files.isDirectory(vaultDir)) {
            return;
        }
        try (Stream<Path> walk = Files.walk(vaultDir)) {
            for (Path path : walk.sorted(java.util.Comparator.reverseOrder()).toList()) {
                Files.deleteIfExists(path);
            }
        } catch (IOException e) {
            log.warn("本地存储清理 vault 失败 vaultId={}, err={}", vaultId, e.getMessage());
            throw new BusinessException(ResultCode.STORAGE_UNAVAILABLE);
        }
    }

    /**
     * 将对象键解析为本地磁盘绝对路径，并校验仍在 root 之下（防止路径穿越）。
     */
    private Path resolveObjectPath(String objectKey) {
        Path resolved = root.resolve(objectKey).toAbsolutePath().normalize();
        if (!resolved.startsWith(root)) {
            throw new BusinessException(ResultCode.INVALID_PARAM, "对象键不合法");
        }
        return resolved;
    }

    private void tryDelete(Path p) {
        try { Files.deleteIfExists(p); } catch (IOException ignored) { }
    }
}
