package com.lifescale.backend.admin.controller;

import com.lifescale.backend.admin.dto.req.AdminLoginRequest;
import com.lifescale.backend.admin.dto.resp.AdminLoginResponse;
import com.lifescale.backend.admin.service.AdminLoginService;
import com.lifescale.backend.common.response.ApiResult;
import com.lifescale.backend.common.util.IpUtils;
import io.swagger.v3.oas.annotations.Operation;
import io.swagger.v3.oas.annotations.tags.Tag;
import jakarta.servlet.http.HttpServletRequest;
import jakarta.validation.Valid;
import lombok.RequiredArgsConstructor;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RestController;

/**
 * 中台管理员登录接口（公开路径）。
 *
 * 账号密码一步登录，成功签发管理员访问令牌（audience=lifescale-admin，8h 有效）。
 */
@Tag(name = "中台-管理员登录", description = "账号密码登录")
@RestController
@RequestMapping("/admin/auth")
@RequiredArgsConstructor
public class AdminAuthController {

    private final AdminLoginService adminLoginService;

    @Operation(summary = "管理员登录", description = "账号密码校验后签发管理员访问令牌；失败统一提示不泄露账号存在性")
    @PostMapping("/login")
    public ApiResult<AdminLoginResponse> login(
            @Valid @RequestBody AdminLoginRequest request,
            HttpServletRequest httpRequest) {
        return ApiResult.success(adminLoginService.login(request, IpUtils.getClientIp(httpRequest)));
    }
}
