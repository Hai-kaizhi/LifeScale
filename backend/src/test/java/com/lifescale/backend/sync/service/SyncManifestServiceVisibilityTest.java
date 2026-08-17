package com.lifescale.backend.sync.service;

import org.junit.jupiter.api.DisplayName;
import org.junit.jupiter.api.Test;

import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertTrue;

class SyncManifestServiceVisibilityTest {

    @Test
    @DisplayName("manifest 目录过滤：隐藏/内部路径不暴露，用户目录保留")
    void filtersInternalAndHiddenDirs() {
        // 内部/隐藏目录必须过滤（与客户端 is_syncable_relative 对齐）
        assertFalse(SyncManifestService.isVisibleDirPath(".lifescale/"));
        assertFalse(SyncManifestService.isVisibleDirPath(".obsidian/"));
        assertFalse(SyncManifestService.isVisibleDirPath("notes/.hidden/"));
        assertFalse(SyncManifestService.isVisibleDirPath(".lifescale/trash/"));
        assertFalse(SyncManifestService.isVisibleDirPath(""));
        assertFalse(SyncManifestService.isVisibleDirPath(null));

        // 用户真实目录保留
        assertTrue(SyncManifestService.isVisibleDirPath("我的记录/月报/"));
        assertTrue(SyncManifestService.isVisibleDirPath("我的记录/每日卡片/2026/07/"));
        assertTrue(SyncManifestService.isVisibleDirPath("测试文件夹/"));
        assertTrue(SyncManifestService.isVisibleDirPath("notes/"));
    }
}
