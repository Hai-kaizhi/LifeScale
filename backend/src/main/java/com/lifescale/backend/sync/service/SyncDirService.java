package com.lifescale.backend.sync.service;

import com.baomidou.mybatisplus.core.conditions.query.LambdaQueryWrapper;
import com.lifescale.backend.sync.entity.SyncDir;
import com.lifescale.backend.sync.entity.SyncVault;
import com.lifescale.backend.sync.mapper.SyncDirMapper;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import java.util.List;

/**
 * 同步空目录条目服务（v0.4.1 新增，V9：移动端与桌面端知识库完全同步）。
 *
 * 空目录（无子文件/子目录）作为独立条目同步：
 * - 记录/删除目录条目，并写入 revision（kind=DIR_UPSERT / DIR_DELETE），
 *   与其他变更共用同一游标序列；
 * - 仅同步空目录；含子内容的目录由文件路径隐含，不单独条目。
 */
@Slf4j
@Service
@RequiredArgsConstructor
public class SyncDirService {

    private final SyncDirMapper dirMapper;
    private final SyncChangeService changeService;

    /**
     * 记录一个空目录条目（UPSERT，V9）。
     *
     * @param dirPath 仓库内目录相对路径（以 / 结尾）
     */
    @Transactional(rollbackFor = Exception.class)
    public void recordDir(SyncVault vault, String dirPath) {
        String normalized = normalizeDirPath(dirPath);
        SyncDir existing = dirMapper.selectOne(
                new LambdaQueryWrapper<SyncDir>()
                        .eq(SyncDir::getVaultId, vault.getVaultId())
                        .eq(SyncDir::getPath, normalized)
                        .last("LIMIT 1"));
        if (existing == null) {
            SyncDir dir = new SyncDir();
            dir.setVaultId(vault.getVaultId());
            dir.setPath(normalized);
            dir.setIsDeleted(0);
            dirMapper.insert(dir);
        } else if (existing.getIsDeleted() != null && existing.getIsDeleted() == 1) {
            existing.setIsDeleted(0);
            dirMapper.updateById(existing);
        } else {
            // 已存在且未删除：无需重复记录 revision（避免刷屏）
            return;
        }
        changeService.recordDir(vault, normalized, false);
        log.info("sync 目录条目记录: vaultId={}, dir={}", vault.getVaultId(), normalized);
    }

    /**
     * 标记一个空目录条目删除（V9）。
     */
    @Transactional(rollbackFor = Exception.class)
    public void removeDir(SyncVault vault, String dirPath) {
        String normalized = normalizeDirPath(dirPath);
        SyncDir existing = dirMapper.selectOne(
                new LambdaQueryWrapper<SyncDir>()
                        .eq(SyncDir::getVaultId, vault.getVaultId())
                        .eq(SyncDir::getPath, normalized)
                        .last("LIMIT 1"));
        if (existing == null || (existing.getIsDeleted() != null && existing.getIsDeleted() == 1)) {
            // 不存在或已删除：幂等，不重复记录
            return;
        }
        existing.setIsDeleted(1);
        dirMapper.updateById(existing);
        changeService.recordDir(vault, normalized, true);
        log.info("sync 目录条目删除: vaultId={}, dir={}", vault.getVaultId(), normalized);
    }

    /**
     * 列出仓库全部未删除的空目录条目。
     */
    public List<SyncDir> listActiveDirs(String vaultId) {
        return dirMapper.selectList(
                new LambdaQueryWrapper<SyncDir>()
                        .eq(SyncDir::getVaultId, vaultId)
                        .eq(SyncDir::getIsDeleted, 0)
                        .orderByAsc(SyncDir::getPath));
    }

    /**
     * 规范化目录路径：确保以 / 结尾（空串返回 ""）。
     */
    public static String normalizeDirPath(String path) {
        if (path == null || path.isEmpty()) {
            return "";
        }
        String normalized = path.replace('\\', '/');
        if (!normalized.endsWith("/")) {
            normalized = normalized + "/";
        }
        return normalized;
    }
}
