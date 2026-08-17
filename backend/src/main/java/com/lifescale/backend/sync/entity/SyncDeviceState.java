package com.lifescale.backend.sync.entity;

import com.baomidou.mybatisplus.annotation.TableField;
import com.baomidou.mybatisplus.annotation.TableName;
import lombok.Data;
import lombok.EqualsAndHashCode;

import java.time.LocalDateTime;

/** 某个账号在某台稳定设备上的云同步开关。 */
@Data
@EqualsAndHashCode(callSuper = true)
@TableName("sync_device_state")
public class SyncDeviceState extends SyncBaseEntity {
    private Long userId;
    private String deviceId;
    private String platform;
    private Boolean enabled;
    private LocalDateTime enabledAt;
    private LocalDateTime disabledAt;
    @TableField("last_seen_at")
    private LocalDateTime lastSeenAt;
}
