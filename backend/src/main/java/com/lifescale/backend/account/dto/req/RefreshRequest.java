package com.lifescale.backend.account.dto.req;

import io.swagger.v3.oas.annotations.media.Schema;
import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.Size;
import lombok.Data;

/**
 * 访问令牌刷新请求（R-133）。
 *
 * 客户端以刷新令牌请求滚动轮换；旧令牌再次使用会被识别为重放并撤销整条会话链。
 */
@Data
@Schema(description = "令牌刷新请求")
public class RefreshRequest {

    @Schema(description = "刷新令牌", requiredMode = Schema.RequiredMode.REQUIRED)
    @NotBlank(message = "刷新令牌不能为空")
    private String refreshToken;

    @Schema(description = "客户端平台（DESKTOP/ANDROID/WEB），用于补齐旧会话元数据")
    @Size(max = 30, message = "客户端平台长度不能超过30字符")
    private String platform;

    @Schema(description = "安装级设备标识，用于补齐旧会话元数据")
    @Size(max = 128, message = "设备标识长度不能超过128字符")
    private String deviceId;
}
