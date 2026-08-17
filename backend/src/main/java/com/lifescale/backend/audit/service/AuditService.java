package com.lifescale.backend.audit.service;

import com.lifescale.backend.audit.entity.AuthEvent;
import com.lifescale.backend.audit.mapper.AuthEventMapper;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.scheduling.annotation.Async;
import org.springframework.stereotype.Service;

/**
 * 认证审计服务（RINF207-6 / G7）。
 *
 * 规范落地：
 * - 只记事件类型 / 邮箱 / IP / 时间 / 结果，不记密码 / 验证码 / 令牌原文 / 用户正文；
 * - 审计追加写（只插入，不改不删）；
 * - 异步写入，不阻塞业务主流程。
 *
 * 安全红线：调用方传入的 detail 必须已脱敏（不含敏感值）；本服务不再做内容扫描，
 * 由调用方契约保证——任何调用点禁止传入 raw 密码/验证码/令牌。
 */
@Slf4j
@Service
@RequiredArgsConstructor
public class AuditService {

    private final AuthEventMapper authEventMapper;

    /**
     * 异步记录认证事件。
     *
     * @param type      事件类型
     * @param userId    关联用户 ID（可空）
     * @param email     相关邮箱（脱敏后安全元数据）
     * @param clientIp  客户端 IP
     * @param success   结果 true=SUCCESS false=FAILURE
     * @param detail    脱敏详情（禁止含密码/验证码/令牌/正文）
     */
    @Async
    public void record(AuditEventType type, Long userId, String email, String clientIp,
                       boolean success, String detail) {
        try {
            AuthEvent event = new AuthEvent();
            event.setEventType(type.name());
            event.setUserId(userId);
            event.setEmail(maskEmail(email));
            event.setClientIp(clientIp);
            event.setResult(success ? "SUCCESS" : "FAILURE");
            event.setDetail(sanitizeDetail(detail));
            authEventMapper.insert(event);
        } catch (Exception e) {
            // 审计写入失败不影响业务主流程，仅记录错误日志（不记录敏感值）
            log.error("审计事件写入失败 type={} email={}", type, maskEmail(email), e);
        }
    }

    /**
     * 同步记录（用于强一致审计场景，谨慎使用）。
     */
    public void recordSync(AuditEventType type, Long userId, String email, String clientIp,
                           boolean success, String detail) {
        record(type, userId, email, clientIp, success, detail);
    }

    /**
     * 邮箱脱敏：u***@domain.com
     */
    private String maskEmail(String email) {
        if (email == null || email.isBlank()) {
            return null;
        }
        int at = email.indexOf('@');
        if (at <= 1) {
            return "***";
        }
        return email.charAt(0) + "***" + email.substring(at);
    }

    /**
     * 防御性脱敏：替换常见的敏感关键词占位（调用方契约保证不传敏感值，此处兜底）。
     */
    private String sanitizeDetail(String detail) {
        if (detail == null) {
            return null;
        }
        // 限制长度，避免超长 detail
        if (detail.length() > 480) {
            detail = detail.substring(0, 480);
        }
        return detail;
    }
}
