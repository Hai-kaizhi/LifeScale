package com.lifescale.backend.admin.controller;

import com.lifescale.backend.admin.dto.resp.AdminVaultQuota;
import com.lifescale.backend.audit.service.AuditEventType;
import com.lifescale.backend.audit.service.AuditService;
import com.lifescale.backend.common.response.ApiResult;
import com.lifescale.backend.common.security.AuthenticatedAdmin;
import com.lifescale.backend.common.util.IpUtils;
import com.lifescale.backend.sync.entity.SyncVault;
import com.lifescale.backend.sync.service.SyncVaultService;
import io.swagger.v3.oas.annotations.Operation;
import io.swagger.v3.oas.annotations.tags.Tag;
import jakarta.servlet.http.HttpServletRequest;
import jakarta.validation.constraints.Min;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.security.core.annotation.AuthenticationPrincipal;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PutMapping;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RequestParam;
import org.springframework.web.bind.annotation.RestController;

/**
 * 中台用户云同步配额接口（v0.4.1 R-156，需 ROLE_ADMIN）。
 *
 * - 配额配置：按 userId 设置/清除 per-vault 配额覆盖，调整后客户端下次同步生效（R-156）。
 * 本接口不提供用户仓库正文、运营概览、冻结或人工重试能力。
 */
@Slf4j
@Tag(name = "中台-用户同步配额", description = "用户详情中的同步配额配置（无正文浏览）")
@RestController
@RequestMapping("/admin/sync")
@RequiredArgsConstructor
public class AdminSyncController {

    private final SyncVaultService vaultService;
    private final AuditService auditService;

    @Operation(summary = "查看账号云同步仓库配额", description = "按 userId 查询仓库状态与配额用量（无正文入口）")
    @GetMapping("/quota/{userId}")
    public ApiResult<AdminVaultQuota> getQuota(
            @PathVariable Long userId,
            @AuthenticationPrincipal AuthenticatedAdmin admin,
            HttpServletRequest httpRequest) {
        SyncVault vault = vaultService.findByUserId(userId);
        return ApiResult.success(toQuotaView(userId, vault));
    }

    @Operation(summary = "设置账号配额覆盖", description = "按 userId 设置 per-vault 配额（字节）；quotaBytes=null 清除覆盖用全局默认。调整后客户端下次同步生效")
    @PutMapping("/quota/{userId}")
    public ApiResult<AdminVaultQuota> setQuota(
            @PathVariable Long userId,
            @RequestParam(required = false) @Min(0) Long quotaBytes,
            @AuthenticationPrincipal AuthenticatedAdmin admin,
            HttpServletRequest httpRequest) {
        // 配额是账号权益，可在用户尚未开启同步前预配置；创建 UNINITIALIZED 仓库
        // 不等价于用户开启同步，管理端展示由 accountState/设备数判断。
        SyncVault vault = vaultService.getOrCreateVault(userId);
        long before = vaultService.effectiveQuotaLimit(vault);
        vaultService.setQuotaOverride(vault, quotaBytes);
        long after = vaultService.effectiveQuotaLimit(vault);
        auditService.record(AuditEventType.SYNC_QUOTA_CONFIG, userId, null,
                IpUtils.getClientIp(httpRequest), true,
                "adminId=" + admin.getAdminId() + " before=" + before + " after=" + after);
        log.info("admin 配额配置: adminId={}, userId={}, before={}, after={}",
                admin.getAdminId(), userId, before, after);
        return ApiResult.success(toQuotaView(userId, vault));
    }

    private AdminVaultQuota toQuotaView(Long userId, SyncVault vault) {
        return AdminVaultQuota.builder()
                .userId(userId)
                .vaultId(vault == null ? null : vault.getVaultId())
                .status(vaultService.accountState(vault))
                .quotaUsed(vault == null || vault.getQuotaUsed() == null ? 0L : vault.getQuotaUsed())
                .quotaOverride(vault == null ? null : vault.getQuotaOverride())
                .quotaLimit(vaultService.effectiveQuotaLimitOrDefault(vault))
                .cursor(vault == null || vault.getCursor() == null ? "" : vault.getCursor())
                .build();
    }

}
