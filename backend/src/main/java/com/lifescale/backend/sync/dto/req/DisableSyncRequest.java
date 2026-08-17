package com.lifescale.backend.sync.dto.req;

import jakarta.validation.constraints.NotNull;
import lombok.Data;

import java.io.Serializable;

/**
 * 关闭云同步请求（R-144 关闭闭环）。
 *
 * clearCloud=false：仅停止同步，云端数据保留，再次开启可恢复；
 * clearCloud=true：停止同步并软清除云端数据（不可恢复）。
 */
@Data
public class DisableSyncRequest implements Serializable {

    /** 是否同时清除云端数据 */
    @NotNull
    private Boolean clearCloud;
}
