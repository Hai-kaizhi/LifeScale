package com.lifescale.backend.admin.controller;

import com.lifescale.backend.admin.dto.resp.AdminActionSummary;
import com.lifescale.backend.admin.dto.resp.AdminAuthEventSummary;
import com.lifescale.backend.admin.service.AdminAuditService;
import com.lifescale.backend.common.response.ApiResult;
import com.lifescale.backend.common.security.AuthenticatedAdmin;
import com.lifescale.backend.common.util.IpUtils;
import io.swagger.v3.oas.annotations.Operation;
import io.swagger.v3.oas.annotations.tags.Tag;
import jakarta.servlet.http.HttpServletRequest;
import lombok.RequiredArgsConstructor;
import org.springframework.format.annotation.DateTimeFormat;
import org.springframework.security.core.annotation.AuthenticationPrincipal;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RequestParam;
import org.springframework.web.bind.annotation.RestController;

import java.time.LocalDateTime;
import java.util.List;

/**
 * 中台会话与认证审计接口（R-143，需 ROLE_ADMIN）。
 *
 * 强制撤销指定会话仅目标失效；审计详情脱敏；管理员处置本身也写审计。
 */
@Tag(name = "中台-安全审计", description = "认证事件查询/强制撤销/管理员操作审计")
@RestController
@RequestMapping("/admin")
@RequiredArgsConstructor
public class AdminAuditController {

    private final AdminAuditService adminAuditService;

    @Operation(summary = "查询认证安全事件", description = "按用户/事件/时间筛选（脱敏，不含密码/验证码/令牌原文）")
    @GetMapping("/audit/events")
    public ApiResult<List<AdminAuthEventSummary>> queryEvents(
            @RequestParam(required = false) Long userId,
            @RequestParam(required = false) String eventType,
            @RequestParam(required = false) @DateTimeFormat(iso = DateTimeFormat.ISO.DATE_TIME) LocalDateTime startTime,
            @RequestParam(required = false) @DateTimeFormat(iso = DateTimeFormat.ISO.DATE_TIME) LocalDateTime endTime) {
        return ApiResult.success(adminAuditService.queryAuthEvents(userId, eventType, startTime, endTime));
    }

    @Operation(summary = "强制撤销会话", description = "仅目标会话失效（对应客户端刷新失败要求重新登录）；幂等")
    @PostMapping("/sessions/{jti}/revoke")
    public ApiResult<Void> forceRevoke(
            @PathVariable String jti,
            @RequestParam String reason,
            @AuthenticationPrincipal AuthenticatedAdmin admin,
            HttpServletRequest httpRequest) {
        adminAuditService.forceRevokeSession(admin.getAdminId(), jti, reason, IpUtils.getClientIp(httpRequest));
        return ApiResult.success();
    }

    @Operation(summary = "查询管理员操作审计", description = "管理员处置可追溯（禁用/停用/强制撤销/生成码等）")
    @GetMapping("/audit/admin-actions")
    public ApiResult<List<AdminActionSummary>> queryAdminActions(
            @RequestParam(required = false) Long adminId,
            @RequestParam(required = false) String action,
            @RequestParam(required = false) @DateTimeFormat(iso = DateTimeFormat.ISO.DATE_TIME) LocalDateTime startTime,
            @RequestParam(required = false) @DateTimeFormat(iso = DateTimeFormat.ISO.DATE_TIME) LocalDateTime endTime) {
        return ApiResult.success(adminAuditService.queryAdminActions(adminId, action, startTime, endTime));
    }
}
