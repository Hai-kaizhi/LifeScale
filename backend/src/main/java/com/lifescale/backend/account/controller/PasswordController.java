package com.lifescale.backend.account.controller;

import com.lifescale.backend.account.dto.req.PasswordChangeRequest;
import com.lifescale.backend.account.dto.req.PasswordResetConfirmRequest;
import com.lifescale.backend.account.dto.req.PasswordResetRequest;
import com.lifescale.backend.account.dto.resp.PasswordResetSentResponse;
import com.lifescale.backend.account.service.PasswordChangeService;
import com.lifescale.backend.account.service.PasswordResetService;
import com.lifescale.backend.common.response.ApiResult;
import com.lifescale.backend.common.security.AuthenticatedUser;
import com.lifescale.backend.common.util.IpUtils;
import io.swagger.v3.oas.annotations.Operation;
import io.swagger.v3.oas.annotations.tags.Tag;
import jakarta.servlet.http.HttpServletRequest;
import jakarta.validation.Valid;
import lombok.RequiredArgsConstructor;
import org.springframework.security.core.annotation.AuthenticationPrincipal;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RestController;

/**
 * 账号域密码接口（忘记密码 R-135 / 修改密码 R-136）。
 *
 * 接口契约：
 * - POST /auth/password/reset/request：未登录用户请求重置邮件（公开，防账号枚举）；
 * - POST /auth/password/reset：凭一次性重置令牌设置新密码（公开，用重置令牌而非访问令牌）；
 * - POST /auth/password/change：已登录用户校验原密码修改密码（需登录）。
 */
@Tag(name = "账号-密码", description = "忘记密码/修改密码")
@RestController
@RequestMapping("/auth/password")
@RequiredArgsConstructor
public class PasswordController {

    private final PasswordResetService passwordResetService;
    private final PasswordChangeService passwordChangeService;

    @Operation(summary = "请求密码重置邮件", description = "无论邮箱是否存在均返回相同结果（防账号枚举）；10分钟内有效")
    @PostMapping("/reset/request")
    public ApiResult<PasswordResetSentResponse> requestReset(
            @Valid @RequestBody PasswordResetRequest request,
            HttpServletRequest httpRequest) {
        return ApiResult.success(passwordResetService.requestReset(request, IpUtils.getClientIp(httpRequest)));
    }

    @Operation(summary = "确认密码重置", description = "凭一次性重置令牌设置新密码；令牌过期/已用拒绝且原密码仍有效；并发同一令牌仅一个成功；成功后撤销其他设备会话")
    @PostMapping("/reset")
    public ApiResult<Void> confirmPasswordReset(
            @Valid @RequestBody PasswordResetConfirmRequest request,
            HttpServletRequest httpRequest) {
        passwordResetService.confirmPasswordReset(request, IpUtils.getClientIp(httpRequest));
        return ApiResult.success();
    }

    @Operation(summary = "修改密码", description = "校验原密码后修改密码；新密码不能与当前相同；成功后撤销除当前设备外全部会话；原密码错误不改密码")
    @PostMapping("/change")
    public ApiResult<Void> changePassword(
            @Valid @RequestBody PasswordChangeRequest request,
            @AuthenticationPrincipal AuthenticatedUser user,
            HttpServletRequest httpRequest) {
        passwordChangeService.changePassword(user.getUserId(), user.getJti(), request, IpUtils.getClientIp(httpRequest));
        return ApiResult.success();
    }
}
