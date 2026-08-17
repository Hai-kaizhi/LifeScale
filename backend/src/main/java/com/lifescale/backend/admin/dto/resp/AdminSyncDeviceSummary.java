package com.lifescale.backend.admin.dto.resp;

import lombok.Builder;
import lombok.Data;

/** 中台用户详情中的同步设备设置，不包含文件或正文信息。 */
@Data
@Builder
public class AdminSyncDeviceSummary {
    private String deviceId;
    private String platform;
    private boolean enabled;
    private Long enabledAt;
    private Long disabledAt;
    private Long lastSeenAt;
}
