package com.lifescale.backend.admin.dto.req;

import io.swagger.v3.oas.annotations.media.Schema;
import jakarta.validation.constraints.Size;
import lombok.Data;

/**
 * 中台编辑用户请求（R-141 补齐）。
 *
 * 所有字段选填：仅传入的字段会被更新。首版支持改昵称、手机号、重置密码；
 * 不支持改邮箱（涉及验证态变更，复杂度高）。
 * ⚠️ 毕业条件 6：仅身份账号字段，不含正文/文件。
 */
@Data
@Schema(description = "中台编辑用户请求")
public class AdminUserUpdateRequest {

    @Schema(description = "昵称", example = "张三")
    private String nickname;

    @Schema(description = "手机号", example = "13812345678")
    private String phone;

    @Schema(description = "新密码（选填，留空则不改；8~20字符）", example = "Abcd1234xy")
    @Size(min = 8, max = 20, message = "密码长度需为8~20字符")
    private String newPassword;
}
