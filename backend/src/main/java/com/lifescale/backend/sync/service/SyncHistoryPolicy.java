package com.lifescale.backend.sync.service;

import java.util.Objects;

/** 用户可见历史只在来源设备切换或显式覆盖裁决时形成。 */
public final class SyncHistoryPolicy {
    private SyncHistoryPolicy() {}

    public static boolean shouldArchive(String currentSourceDeviceId, String nextSourceDeviceId,
                                        boolean forceArchive) {
        return forceArchive || !Objects.equals(currentSourceDeviceId, nextSourceDeviceId);
    }
}
