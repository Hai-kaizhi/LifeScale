package com.lifescale.backend.admin.dto.resp;

import lombok.Builder;
import lombok.Data;

import java.util.List;

/** 按需加载的中台用户详情：基本信息、云端状态和设备开关。 */
@Data
@Builder
public class AdminUserDetail {
    private AdminUserSummary user;
    private List<AdminSyncDeviceSummary> syncDevices;
}
