package com.lifescale.backend.sync.dto.resp;

import lombok.Builder;
import lombok.Data;

/** 只读同步状态：明确区分账号云端生命周期与当前设备开关。 */
@Data
@Builder
public class SyncStatusResponse {
    private String accountState;
    private boolean cloudInitialized;
    private boolean currentDeviceEnabled;
    private long enabledDeviceCount;
    private String vaultId;
    private String vaultStatus;
    private long quotaUsed;
    private long quotaLimit;
}
