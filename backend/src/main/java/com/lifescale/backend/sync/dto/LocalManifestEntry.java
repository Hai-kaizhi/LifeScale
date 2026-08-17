package com.lifescale.backend.sync.dto;

import jakarta.validation.constraints.NotBlank;
import lombok.Data;

import java.io.Serializable;

/**
 * 本地清单条目（客户端扫描活动仓库后提交）。
 *
 * 与桌面 Rust FileFingerprint / 移动 Fnv1a64Sink 产出的 manifest 结构对齐。
 * 跨端契约：contentHash 为 FNV-1a 64-bit（16 位 hex），双端逐字节一致。
 */
@Data
public class LocalManifestEntry implements Serializable {

    /** 仓库内规范化相对路径（如 我的记录/每日卡片/2026-08-09.md） */
    @NotBlank
    private String path;

    /** 内容指纹 FNV-1a 64-bit（16 位 hex） */
    @NotBlank
    private String contentHash;

    /** 内容字节数 */
    private long size;

    /** 媒体类型（如 text/markdown、image/png） */
    private String mediaType;

    /** 是否删除条目（首次分析场景恒为 false） */
    private boolean deleted;
}
