package com.lifescale.backend.admin.controller;

import com.lifescale.backend.admin.dto.req.AdminUserCreateRequest;
import com.lifescale.backend.admin.dto.req.AdminUserUpdateRequest;
import com.lifescale.backend.admin.dto.resp.AdminUserSummary;
import com.lifescale.backend.admin.dto.resp.AdminUserDetail;
import com.lifescale.backend.admin.service.AdminUserService;
import com.lifescale.backend.common.response.ApiResult;
import com.lifescale.backend.common.security.AuthenticatedAdmin;
import com.lifescale.backend.common.util.IpUtils;
import io.swagger.v3.oas.annotations.Operation;
import io.swagger.v3.oas.annotations.tags.Tag;
import jakarta.servlet.http.HttpServletRequest;
import jakarta.validation.Valid;
import lombok.RequiredArgsConstructor;
import org.springframework.security.core.annotation.AuthenticationPrincipal;
import org.springframework.web.bind.annotation.DeleteMapping;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.PutMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RequestParam;
import org.springframework.web.bind.annotation.RestController;

import java.util.List;

/**
 * 中台用户管理接口（R-141，需 ROLE_ADMIN）。
 *
 * ⚠️ 毕业条件 6：用户摘要不含正文/文件列表/内容搜索入口字段。
 */
@Tag(name = "中台-用户管理", description = "查询/创建/编辑/删除/禁用/启用/解锁")
@RestController
@RequestMapping("/admin/users")
@RequiredArgsConstructor
public class AdminUserController {

    private final AdminUserService adminUserService;

    @Operation(summary = "查询用户", description = "按用户码/邮箱/手机号查询（至少一项）；返回用户摘要（无正文入口，毕业条件 6）")
    @GetMapping
    public ApiResult<List<AdminUserSummary>> search(
            @RequestParam(required = false) String userCode,
            @RequestParam(required = false) String email,
            @RequestParam(required = false) String phone) {
        return ApiResult.success(adminUserService.searchUsers(userCode, email, phone));
    }

    @Operation(summary = "查看用户详情", description = "返回基本信息、云端状态与设备级同步开关，不含文件正文")
    @GetMapping("/{id}")
    public ApiResult<AdminUserDetail> detail(@PathVariable Long id) {
        return ApiResult.success(adminUserService.getUserDetail(id));
    }

    @Operation(summary = "创建用户", description = "中台手动建号（跳过验证码/内测码，直接可用）；仅身份账号字段（毕业条件 6）")
    @PostMapping
    public ApiResult<AdminUserSummary> create(
            @Valid @RequestBody AdminUserCreateRequest request,
            @AuthenticationPrincipal AuthenticatedAdmin admin,
            HttpServletRequest httpRequest) {
        return ApiResult.success(adminUserService.createUser(
                admin.getAdminId(), request, IpUtils.getClientIp(httpRequest)));
    }

    @Operation(summary = "编辑用户", description = "改昵称/手机号/重置密码（不改邮箱）；仅身份账号字段（毕业条件 6）")
    @PutMapping("/{id}")
    public ApiResult<AdminUserSummary> update(
            @PathVariable Long id,
            @Valid @RequestBody AdminUserUpdateRequest request,
            @AuthenticationPrincipal AuthenticatedAdmin admin,
            HttpServletRequest httpRequest) {
        return ApiResult.success(adminUserService.updateUser(
                admin.getAdminId(), id, request, IpUtils.getClientIp(httpRequest)));
    }

    @Operation(summary = "删除用户", description = "逻辑删除（is_deleted=1）+ 撤销全部会话；本地文件不受影响（毕业条件 6）")
    @DeleteMapping("/{id}")
    public ApiResult<Void> delete(
            @PathVariable Long id,
            @RequestParam String reason,
            @AuthenticationPrincipal AuthenticatedAdmin admin,
            HttpServletRequest httpRequest) {
        adminUserService.deleteUser(admin.getAdminId(), id, reason, IpUtils.getClientIp(httpRequest));
        return ApiResult.success();
    }

    @Operation(summary = "禁用用户", description = "立即撤销该用户全部刷新会话（双客户端刷新失效）、阻止新登录；本地文件不受影响")
    @PostMapping("/{id}/disable")
    public ApiResult<Void> disable(
            @PathVariable Long id,
            @RequestParam String reason,
            @AuthenticationPrincipal AuthenticatedAdmin admin,
            HttpServletRequest httpRequest) {
        adminUserService.disableUser(admin.getAdminId(), id, reason, IpUtils.getClientIp(httpRequest));
        return ApiResult.success();
    }

    @Operation(summary = "启用用户", description = "恢复登录能力；旧会话不自动恢复")
    @PostMapping("/{id}/enable")
    public ApiResult<Void> enable(
            @PathVariable Long id,
            @RequestParam String reason,
            @AuthenticationPrincipal AuthenticatedAdmin admin,
            HttpServletRequest httpRequest) {
        adminUserService.enableUser(admin.getAdminId(), id, reason, IpUtils.getClientIp(httpRequest));
        return ApiResult.success();
    }

    @Operation(summary = "解锁用户", description = "解除临时锁定（连续登录失败导致的 LOCKED）")
    @PostMapping("/{id}/unlock")
    public ApiResult<Void> unlock(
            @PathVariable Long id,
            @RequestParam String reason,
            @AuthenticationPrincipal AuthenticatedAdmin admin,
            HttpServletRequest httpRequest) {
        adminUserService.unlockUser(admin.getAdminId(), id, reason, IpUtils.getClientIp(httpRequest));
        return ApiResult.success();
    }
}
