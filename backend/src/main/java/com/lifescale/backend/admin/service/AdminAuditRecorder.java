package com.lifescale.backend.admin.service;

import com.lifescale.backend.admin.entity.AdminAudit;
import com.lifescale.backend.admin.mapper.AdminAuditMapper;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.scheduling.annotation.Async;
import org.springframework.stereotype.Service;

import java.time.LocalDateTime;

/**
 * 管理员操作审计写入服务（R-143 管理员处置可追溯）。
 *
 * 写入 admin_audit 表（追加写，不记录敏感值）。与管理员认证事件（写 auth_event，由 AuditService 负责）分离。
 * 调用方传入的 reason/target 必须已脱敏（不含密码/验证码/令牌原文/用户正文）。
 */
@Slf4j
@Service
@RequiredArgsConstructor
public class AdminAuditRecorder {

    private final AdminAuditMapper adminAuditMapper;

    /**
     * 异步记录管理员操作。
     *
     * @param adminId  操作管理员 ID
     * @param action   操作类型（如 DISABLE_USER / ENABLE_USER / UNLOCK_USER / DISABLE_BETA_CODE / FORCE_REVOKE / GENERATE_BETA_CODE / QUERY_AUDIT）
     * @param target   操作目标（用户码 userCode / 内测码 ID / 会话 jti 等，可空）
     * @param reason   操作原因（必填，已脱敏）
     * @param result   处置结果 SUCCESS / FAILURE
     * @param clientIp 客户端 IP
     */
    @Async
    public void record(Long adminId, String action, String target, String reason, String result, String clientIp) {
        try {
            AdminAudit audit = new AdminAudit();
            audit.setAdminId(adminId);
            audit.setAction(action);
            audit.setTarget(target);
            audit.setReason(reason != null && reason.length() > 300 ? reason.substring(0, 300) : reason);
            audit.setResult(result != null ? result : "SUCCESS");
            audit.setClientIp(clientIp);
            audit.setGmtCreate(LocalDateTime.now());
            adminAuditMapper.insert(audit);
        } catch (Exception e) {
            // 审计写入失败不影响业务主流程
            log.error("管理员审计写入失败 adminId={} action={}", adminId, action, e);
        }
    }
}
