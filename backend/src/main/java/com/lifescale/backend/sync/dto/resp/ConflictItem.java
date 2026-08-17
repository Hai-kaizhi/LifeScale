package com.lifescale.backend.sync.dto.resp;

import lombok.Builder;
import lombok.Data;

import java.io.Serializable;

/**
 * 首次分析冲突明细条目（R-144）。
 *
 * 仅在双方有内容且存在同路径不同指纹时填充，供 UI 展示冲突清单。
 */
@Data
@Builder
public class ConflictItem implements Serializable {

    /** 冲突路径 */
    private String path;

    /** 本地内容指纹 */
    private String localHash;

    /** 云端内容指纹 */
    private String remoteHash;

    /** 冲突类型：CONTENT / BINARY / DELETE_EDIT / PATH */
    private String conflictType;
}
