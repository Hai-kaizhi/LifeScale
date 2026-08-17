package com.lifescale.backend.admin.dto.req;

import io.swagger.v3.oas.annotations.media.Schema;
import jakarta.validation.constraints.Email;
import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.Size;
import lombok.Data;

/**
 * 中台创建用户请求（R-141 补齐）。
 *
 * 中台建号跳过验证码/内测码（管理员手动建号，直接可用），其余资料与客户端注册一致。
 * ⚠️ 毕业条件 6：仅身份账号字段，不含正文/文件。
 */
@Data
@Schema(description = "中台创建用户请求")
public class AdminUserCreateRequest {

    @Schema(description = "邮箱", requiredMode = Schema.RequiredMode.REQUIRED, example = "user@example.com")
    @NotBlank(message = "邮箱不能为空")
    @Email(message = "邮箱格式不正确")
    private String email;

    @Schema(description = "手机号", requiredMode = Schema.RequiredMode.REQUIRED, example = "13812345678")
    @NotBlank(message = "手机号不能为空")
    private String phone;

    @Schema(description = "密码（8~20字符，至少含字母和数字）", requiredMode = Schema.RequiredMode.REQUIRED, example = "Abcd1234xy")
    @NotBlank(message = "密码不能为空")
    @Size(min = 8, max = 20, message = "密码长度需为8~20字符")
    private String password;

    @Schema(description = "昵称（选填，留空则默认）", example = "张三")
    private String nickname;
}
