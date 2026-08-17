package com.lifescale.backend.account.controller;

import com.lifescale.backend.account.dto.req.EmailChangeConfirmRequest;
import com.lifescale.backend.account.dto.req.EmailChangeRequest;
import com.lifescale.backend.account.dto.req.PhoneUpdateRequest;
import com.lifescale.backend.account.dto.req.ProfileUpdateRequest;
import com.lifescale.backend.account.dto.resp.SessionItem;
import com.lifescale.backend.account.dto.resp.UserinfoResponse;
import com.lifescale.backend.account.entity.User;
import com.lifescale.backend.account.mapper.UserMapper;
import com.lifescale.backend.account.service.AccountDeletionService;
import com.lifescale.backend.account.service.ProfileService;
import com.lifescale.backend.account.service.SessionService;
import com.lifescale.backend.account.service.UserSessionService;
import com.lifescale.backend.account.service.UserinfoService;
import com.lifescale.backend.common.exception.BusinessException;
import com.lifescale.backend.common.response.ApiResult;
import com.lifescale.backend.common.response.ResultCode;
import com.lifescale.backend.common.security.AuthenticatedUser;
import com.lifescale.backend.common.util.IpUtils;
import io.swagger.v3.oas.annotations.Operation;
import io.swagger.v3.oas.annotations.tags.Tag;
import jakarta.servlet.http.HttpServletRequest;
import jakarta.validation.Valid;
import lombok.RequiredArgsConstructor;
import org.springframework.security.core.annotation.AuthenticationPrincipal;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RestController;

import java.util.List;

/**
 * 用户资料与会话管理接口（R-137/R-138/R-139，需 ROLE_USER）。
 *
 * /users/me：当前账号资料；/users/me/profile：昵称/头像；/users/me/email-change：邮箱变更两步；
 * /users/me/phone：手机号；/users/me/sessions：会话列表与撤销。
 */
@Tag(name = "账号-资料与会话", description = "个人资料/手机号/会话管理")
@RestController
@RequestMapping("/users/me")
@RequiredArgsConstructor
public class UserController {

    private final ProfileService profileService;
    private final UserSessionService userSessionService;
    private final UserMapper userMapper;
    private final UserinfoService userinfoService;
    private final AccountDeletionService accountDeletionService;
    private final SessionService sessionService;

    @Operation(summary = "获取当前用户资料", description = "返回当前登录账号资料；手机号验证状态不影响密码登录")
    @GetMapping
    public ApiResult<UserinfoResponse> me(@AuthenticationPrincipal AuthenticatedUser user) {
        User entity = userMapper.selectById(user.getUserId());
        if (entity == null) {
            throw new BusinessException(ResultCode.UNAUTHORIZED);
        }
        return ApiResult.success(userinfoService.buildByUserId(entity));
    }

    @Operation(summary = "更新昵称/头像（R-137）")
    @PostMapping("/profile")
    public ApiResult<UserinfoResponse> updateProfile(
            @Valid @RequestBody ProfileUpdateRequest request,
            @AuthenticationPrincipal AuthenticatedUser user,
            HttpServletRequest httpRequest) {
        return ApiResult.success(profileService.updateProfile(user.getUserId(), request, IpUtils.getClientIp(httpRequest)));
    }

    @Operation(summary = "邮箱变更第一步（R-137）", description = "发送新邮箱验证码（复用 R-130 通道）")
    @PostMapping("/email-change/request")
    public ApiResult<Long> requestEmailChange(
            @Valid @RequestBody EmailChangeRequest request,
            @AuthenticationPrincipal AuthenticatedUser user,
            HttpServletRequest httpRequest) {
        return ApiResult.success(profileService.requestEmailChange(user.getUserId(), request, IpUtils.getClientIp(httpRequest)));
    }

    @Operation(summary = "邮箱变更第二步（R-137）", description = "凭验证码原子替换邮箱；新邮箱成登录标识，旧邮箱不能再登录")
    @PostMapping("/email-change/confirm")
    public ApiResult<UserinfoResponse> confirmEmailChange(
            @Valid @RequestBody EmailChangeConfirmRequest request,
            @AuthenticationPrincipal AuthenticatedUser user,
            HttpServletRequest httpRequest) {
        return ApiResult.success(profileService.confirmEmailChange(user.getUserId(), request, IpUtils.getClientIp(httpRequest)));
    }

    @Operation(summary = "更新手机号（R-138）", description = "按 E.164 保存并保持全局唯一；短信未验证不影响密码登录")
    @PostMapping("/phone")
    public ApiResult<UserinfoResponse> updatePhone(
            @Valid @RequestBody PhoneUpdateRequest request,
            @AuthenticationPrincipal AuthenticatedUser user,
            HttpServletRequest httpRequest) {
        return ApiResult.success(profileService.updatePhone(user.getUserId(), request, IpUtils.getClientIp(httpRequest)));
    }

    @Operation(summary = "会话列表（R-139）", description = "查看本人当前及其他登录会话；当前会话单独标记")
    @GetMapping("/sessions")
    public ApiResult<List<SessionItem>> listSessions(@AuthenticationPrincipal AuthenticatedUser user) {
        return ApiResult.success(userSessionService.listSessions(user.getUserId(), user.getJti()));
    }

    @Operation(summary = "撤销指定会话（R-139）", description = "仅目标失效（被撤销设备刷新失败要求重新登录）；幂等")
    @PostMapping("/sessions/{jti}/revoke")
    public ApiResult<Void> revokeSession(
            @PathVariable String jti,
            @AuthenticationPrincipal AuthenticatedUser user,
            HttpServletRequest httpRequest) {
        userSessionService.revokeSession(user.getUserId(), jti, IpUtils.getClientIp(httpRequest));
        return ApiResult.success();
    }

    @Operation(summary = "撤销全部其他会话（R-139）", description = "撤销除当前会话外全部其他设备会话")
    @PostMapping("/sessions/revoke-others")
    public ApiResult<Integer> revokeOtherSessions(
            @AuthenticationPrincipal AuthenticatedUser user,
            HttpServletRequest httpRequest) {
        return ApiResult.success(userSessionService.revokeOtherSessions(user.getUserId(), user.getJti(), IpUtils.getClientIp(httpRequest)));
    }

    @Operation(summary = "注销账号并清除云端数据（R-154）",
            description = "撤销全部设备会话 + 异步清除云端仓库数据；本地文件保留。二次确认由前端承接。")
    @PostMapping("/delete")
    public ApiResult<Void> deleteAccount(
            @AuthenticationPrincipal AuthenticatedUser user,
            HttpServletRequest httpRequest) {
        String clientIp = IpUtils.getClientIp(httpRequest);
        // 1. 撤销其他全部会话 + 异步清除云端数据
        accountDeletionService.requestDeletion(user.getUserId(), user.getJti(), clientIp);
        // 2. 撤销当前会话（要求重新登录；本机文件不受影响）
        sessionService.revokeCurrent(user.getJti(), clientIp, user.getUserId());
        return ApiResult.success();
    }
}
