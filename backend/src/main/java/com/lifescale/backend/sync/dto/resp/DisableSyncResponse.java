package com.lifescale.backend.sync.dto.resp;

import lombok.Builder;
import lombok.Data;

import java.io.Serializable;

/**
 * 关闭云同步响应（R-144 关闭闭环）。
 */
@Data
@Builder
public class DisableSyncResponse implements Serializable {

    /** 关闭后的仓库状态：PAUSED / CLEARED */
    private String status;

    /** 是否清除了云端数据 */
    private boolean cleared;
}
