package com.lifescale.backend.account.controller;

import com.lifescale.backend.account.dto.req.LoginRequest;
import com.lifescale.backend.account.dto.req.RefreshRequest;
import com.lifescale.backend.account.dto.req.RegisterRequest;
import com.lifescale.backend.account.dto.req.SendRegisterCodeRequest;
import com.lifescale.backend.account.dto.resp.LoginResponse;
import com.lifescale.backend.account.dto.resp.RefreshResponse;
import com.lifescale.backend.account.dto.resp.RegisterResponse;
import com.lifescale.backend.account.dto.resp.SendCodeResponse;
import com.lifescale.backend.account.service.LoginService;
import com.lifescale.backend.account.service.RefreshService;
import com.lifescale.backend.account.service.RegisterService;
import com.lifescale.backend.account.service.SessionService;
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
 * 账号域认证接口（注册 R-130 / 登录 R-132 / 刷新 R-133 / 退出 R-134）。
 *
 * 接口契约（java-springboot 规范 §5）：
 * - POST /auth/register/send-code：发送注册验证码；
 * - POST /auth/register：邮箱验证注册；
 * - POST /auth/login：邮箱或手机号 + 密码登录（成功 200，失败 401）；
 * - POST /auth/refresh：访问令牌滚动刷新（重放撤销整链，AC-D5-2-3）；
 * - POST /auth/logout：退出当前会话（需登录）。
 *
 * Controller 只做参数校验与转发，业务逻辑在对应 Service（java-springboot 规范 §1）。
 */
@Tag(name = "账号-认证", description = "注册/登录/刷新/退出")
@RestController
@RequestMapping("/auth")
@RequiredArgsConstructor
public class AuthController {

    private final RegisterService registerService;
    private final LoginService loginService;
    private final RefreshService refreshService;
    private final SessionService sessionService;

    @Operation(summary = "发送注册验证码", description = "校验资料/内测码/邮箱唯一/限频后发送一次性邮箱验证码（10分钟有效）")
    @PostMapping("/register/send-code")
    public ApiResult<SendCodeResponse> sendRegisterCode(
            @Valid @RequestBody SendRegisterCodeRequest request,
            HttpServletRequest httpRequest) {
        return ApiResult.success(registerService.sendRegisterCode(request, IpUtils.getClientIp(httpRequest)));
    }

    @Operation(summary = "邮箱验证注册", description = "校验验证码后原子建号+占用内测码+签发会话；重复提交同一凭据幂等返回同一账号")
    @PostMapping("/register")
    public ApiResult<RegisterResponse> register(
            @Valid @RequestBody RegisterRequest request,
            HttpServletRequest httpRequest) {
        return ApiResult.success(registerService.register(request, IpUtils.getClientIp(httpRequest)));
    }

    @Operation(summary = "邮箱或手机号密码登录", description = "已验证邮箱和已绑定手机号均可登录；失败统一提示不泄露账号存在性；连续5次失败锁定15分钟")
    @PostMapping("/login")
    public ApiResult<LoginResponse> login(
            @Valid @RequestBody LoginRequest request,
            HttpServletRequest httpRequest) {
        return ApiResult.success(loginService.login(request, IpUtils.getClientIp(httpRequest)));
    }

    @Operation(summary = "访问令牌刷新", description = "刷新令牌滚动轮换；旧刷新令牌重放撤销同一会话链并要求重新登录（AC-D5-2-3）")
    @PostMapping("/refresh")
    public ApiResult<RefreshResponse> refresh(
            @Valid @RequestBody RefreshRequest request,
            HttpServletRequest httpRequest) {
        return ApiResult.success(refreshService.refresh(
                request.getRefreshToken(), request.getPlatform(), request.getDeviceId(),
                IpUtils.getClientIp(httpRequest)));
    }

    @Operation(summary = "退出当前会话", description = "撤销当前设备会话，本地仓库仍可用；不影响其他设备会话；已失效会话幂等成功")
    @PostMapping("/logout")
    public ApiResult<Void> logout(
            @AuthenticationPrincipal AuthenticatedUser user,
            HttpServletRequest httpRequest) {
        sessionService.revokeCurrent(user.getJti(), IpUtils.getClientIp(httpRequest), user.getUserId());
        return ApiResult.success();
    }
}
