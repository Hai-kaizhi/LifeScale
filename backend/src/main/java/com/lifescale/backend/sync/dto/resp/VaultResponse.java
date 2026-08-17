package com.lifescale.backend.sync.dto.resp;

import lombok.Builder;
import lombok.Data;

import java.io.Serializable;

/**
 * 仓库信息响应（R-INF-209 / R-144）。
 */
@Data
@Builder
public class VaultResponse implements Serializable {

    /** 仓库对外标识 */
    private String vaultId;

    /** 仓库状态：UNINITIALIZED / EMPTY / SYNCED */
    private String status;

    /** 当前已确认游标（未首次同步时为空） */
    private String cursor;

    /** 配额已用（字节） */
    private long quotaUsed;

    /** 配额上限（字节） */
    private long quotaLimit;
}
