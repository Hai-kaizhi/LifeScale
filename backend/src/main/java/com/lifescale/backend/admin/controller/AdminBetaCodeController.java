package com.lifescale.backend.admin.controller;

import com.lifescale.backend.admin.dto.req.AdminBetaCodeEditRequest;
import com.lifescale.backend.admin.dto.req.AdminBetaCodeGenerateRequest;
import com.lifescale.backend.admin.dto.resp.AdminBetaCodeSummary;
import com.lifescale.backend.admin.dto.resp.AdminUserSummary;
import com.lifescale.backend.admin.service.AdminBetaCodeService;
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
import org.springframework.web.bind.annotation.*;

import java.util.List;

/**
 * 中台内测码管理接口（生成/查询/编辑/停用/删除/注册用户查询）。
 */
@Tag(name = "中台-内测码管理", description = "生成/查询/编辑/停用/删除/注册用户")
@RestController
@RequestMapping("/admin/beta-codes")
@RequiredArgsConstructor
public class AdminBetaCodeController {

    private final AdminBetaCodeService adminBetaCodeService;
    private final AdminUserService adminUserService;

    @Operation(summary = "生成内测码", description = "批量生成不可预测随机码值")
    @PostMapping
    public ApiResult<List<AdminBetaCodeSummary>> generate(
            @Valid @RequestBody AdminBetaCodeGenerateRequest request,
            @AuthenticationPrincipal AuthenticatedAdmin admin,
            HttpServletRequest httpRequest) {
        return ApiResult.success(adminBetaCodeService.generate(
                admin.getAdminId(), admin.getUsername(), request, IpUtils.getClientIp(httpRequest)));
    }

    @Operation(summary = "查询内测码列表", description = "完整码值展示")
    @GetMapping
    public ApiResult<List<AdminBetaCodeSummary>> list(@RequestParam(required = false) String status) {
        return ApiResult.success(adminBetaCodeService.list(status));
    }

    @Operation(summary = "查询内测码注册用户", description = "按内测码查通过它注册的用户列表（含用户码，毕业条件 6：无正文入口）")
    @GetMapping("/{id}/users")
    public ApiResult<List<AdminUserSummary>> registeredUsers(@PathVariable Long id) {
        return ApiResult.success(adminUserService.listUsersByBetaCodeId(id));
    }

    @Operation(summary = "编辑内测码", description = "修改上限/有效期/备注（不改码值和已用次数）")
    @PutMapping("/{id}")
    public ApiResult<AdminBetaCodeSummary> edit(
            @PathVariable Long id,
            @Valid @RequestBody AdminBetaCodeEditRequest request,
            @AuthenticationPrincipal AuthenticatedAdmin admin,
            HttpServletRequest httpRequest) {
        return ApiResult.success(adminBetaCodeService.edit(
                admin.getAdminId(), id, request, IpUtils.getClientIp(httpRequest)));
    }

    @Operation(summary = "停用内测码", description = "直接停用，不可用于新注册")
    @PostMapping("/{id}/disable")
    public ApiResult<Void> disable(
            @PathVariable Long id,
            @AuthenticationPrincipal AuthenticatedAdmin admin,
            HttpServletRequest httpRequest) {
        adminBetaCodeService.disable(admin.getAdminId(), id, IpUtils.getClientIp(httpRequest));
        return ApiResult.success();
    }

    @Operation(summary = "启用内测码", description = "停用的逆操作，按实际重新评估状态（AVAILABLE/EXPIRED/EXHAUSTED）")
    @PostMapping("/{id}/enable")
    public ApiResult<Void> enable(
            @PathVariable Long id,
            @AuthenticationPrincipal AuthenticatedAdmin admin,
            HttpServletRequest httpRequest) {
        adminBetaCodeService.enable(admin.getAdminId(), id, IpUtils.getClientIp(httpRequest));
        return ApiResult.success();
    }

    @Operation(summary = "删除内测码", description = "逻辑删除")
    @DeleteMapping("/{id}")
    public ApiResult<Void> delete(
            @PathVariable Long id,
            @AuthenticationPrincipal AuthenticatedAdmin admin,
            HttpServletRequest httpRequest) {
        adminBetaCodeService.delete(admin.getAdminId(), id, IpUtils.getClientIp(httpRequest));
        return ApiResult.success();
    }
}
