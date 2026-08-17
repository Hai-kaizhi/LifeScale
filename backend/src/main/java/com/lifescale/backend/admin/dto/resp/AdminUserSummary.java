package com.lifescale.backend.admin.dto.resp;

import io.swagger.v3.oas.annotations.media.Schema;
import lombok.AllArgsConstructor;
import lombok.Builder;
import lombok.Data;

/**
 * 中台用户摘要（R-141）。⚠️ 毕业条件 6：不含正文/文件列表/内容搜索入口字段。
 *
 * 只展示必要身份与状态：用户码 / 邮箱 / 手机号状态 / 昵称 / 账号状态 / 创建时间。
 */
@Data
@Builder
@AllArgsConstructor
@Schema(description = "中台用户摘要（无正文入口）")
public class AdminUserSummary {

    @Schema(description = "用户 ID（内部主键）")
    private Long id;

    @Schema(description = "用户码（8位字母数字，不可变对外标识）")
    private String userCode;

    @Schema(description = "展示邮箱")
    private String email;

    @Schema(description = "展示手机号")
    private String phone;

    @Schema(description = "手机号是否已验证（首版始终 false）")
    private Boolean phoneVerified;

    @Schema(description = "昵称")
    private String nickname;

    @Schema(description = "账号状态 ACTIVE/LOCKED/DISABLED")
    private String status;

    @Schema(description = "创建时间（epoch 毫秒）")
    private Long gmtCreate;

    @Schema(description = "状态版本号（用于并发校验）")
    private Integer statusVersion;

    // ===== 云同步账号状态与配额（账号状态和设备开关分离）=====

    @Schema(description = "账号云端状态 NEVER_ENABLED/CLOUD_READY/CLEARED/DELETION_PENDING")
    private String syncAccountState;

    @Schema(description = "当前已开启云同步的设备数")
    private Long syncEnabledDeviceCount;

    @Schema(description = "云同步仓库 ID（未开启同步为 null）")
    private String vaultId;

    @Schema(description = "云同步仓库状态（未开启同步为 null）")
    private String vaultStatus;

    @Schema(description = "已用配额（字节，只计当前版本；未建立仓库为 0）")
    private Long quotaUsed;

    @Schema(description = "有效配额上限（override 优先，否则全局默认；是否开启同步均有值）")
    private Long quotaLimit;

    @Schema(description = "管理员覆盖配额（字节，null=用全局默认）")
    private Long quotaOverride;
}
