package com.lifescale.backend.account.dto.req;

import io.swagger.v3.oas.annotations.media.Schema;
import jakarta.validation.constraints.Size;
import lombok.Data;

/**
 * 个人资料更新请求（R-137 昵称/头像）。
 *
 * 修改邮箱走单独的邮箱变更两步流程（email-change-request / email-change-confirm）。
 */
@Data
@Schema(description = "个人资料更新（昵称/头像）")
public class ProfileUpdateRequest {

    @Schema(description = "昵称（1~40 字符）", example = "我的昵称")
    @Size(min = 1, max = 40, message = "昵称需为 1~40 字符")
    private String nickname;

    @Schema(description = "头像 URL（受控图片类型）")
    private String avatarUrl;
}
