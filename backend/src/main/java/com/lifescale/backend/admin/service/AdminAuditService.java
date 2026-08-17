package com.lifescale.backend.admin.service;

import com.baomidou.mybatisplus.core.conditions.query.QueryWrapper;
import com.lifescale.backend.account.entity.Session;
import com.lifescale.backend.account.mapper.SessionMapper;
import com.lifescale.backend.account.service.SessionService;
import com.lifescale.backend.admin.dto.resp.AdminActionSummary;
import com.lifescale.backend.admin.dto.resp.AdminAuthEventSummary;
import com.lifescale.backend.admin.entity.AdminAudit;
import com.lifescale.backend.admin.mapper.AdminAuditMapper;
import com.lifescale.backend.audit.entity.AuthEvent;
import com.lifescale.backend.audit.mapper.AuthEventMapper;
import com.lifescale.backend.common.exception.BusinessException;
import com.lifescale.backend.common.response.ResultCode;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.stereotype.Service;

import java.time.LocalDateTime;
import java.util.List;
import java.util.stream.Collectors;

/**
 * 中台会话与认证审计（R-143 查询/强制撤销/管理员操作审计）。
 *
 * 规则落地：
 * - R143-1：按用户/事件类型/时间筛选查询认证安全事件（auth_event）；
 * - R143-2：强制撤销指定会话仅目标失效（复用 R-133 撤销能力，幂等）；
 * - R143-4：脱敏（auth_event 邮箱已脱敏写入，查询不补充敏感值）；
 * - R143-5：管理员查看/处置本身已由 AdminAuditRecorder 写入 admin_audit；
 * - R143-7：查询超时由前端层提示缩小时间范围（本服务返回结果）；
 * - R143-8：强制撤销已失效会话幂等成功（revokeSession 仅匹配 ACTIVE/ROTATED）。
 */
@Slf4j
@Service
@RequiredArgsConstructor
public class AdminAuditService {

    private final AuthEventMapper authEventMapper;
    private final AdminAuditMapper adminAuditMapper;
    private final SessionMapper sessionMapper;
    private final SessionService sessionService;
    private final AdminAuditRecorder adminAuditRecorder;

    /**
     * 查询认证安全事件（R143-1）。
     */
    public List<AdminAuthEventSummary> queryAuthEvents(Long userId, String eventType,
                                                       LocalDateTime startTime, LocalDateTime endTime) {
        QueryWrapper<AuthEvent> qw = new QueryWrapper<>();
        if (userId != null) {
            qw.eq("user_id", userId);
        }
        if (eventType != null && !eventType.isBlank()) {
            qw.eq("event_type", eventType);
        }
        if (startTime != null) {
            qw.ge("gmt_create", startTime);
        }
        if (endTime != null) {
            qw.le("gmt_create", endTime);
        }
        qw.orderByDesc("gmt_create").last("LIMIT 500");
        List<AuthEvent> events = authEventMapper.selectList(qw);
        return events.stream().map(this::toSummary).collect(Collectors.toList());
    }

    /**
     * 强制撤销指定会话（R143-2，仅目标失效，幂等）。
     */
    public void forceRevokeSession(Long adminId, String jti, String reason, String clientIp) {
        Session session = sessionMapper.selectByJti(jti);
        // revokeSession 幂等：仅匹配 ACTIVE/ROTATED；已失效返回 0 不报错
        int updated = sessionMapper.revokeSession(jti, LocalDateTime.now(), "admin-force-revoke");
        String target = session != null ? session.getUserId() + "/" + jti : jti;
        adminAuditRecorder.record(adminId, "FORCE_REVOKE", target, reason,
                updated > 0 ? "SUCCESS" : "IDEMPOTENT", clientIp);
    }

    /**
     * 查询管理员操作审计（R143-5，可追溯管理员处置链）。
     */
    public List<AdminActionSummary> queryAdminActions(Long adminId, String action,
                                                      LocalDateTime startTime, LocalDateTime endTime) {
        QueryWrapper<AdminAudit> qw = new QueryWrapper<>();
        if (adminId != null) {
            qw.eq("admin_id", adminId);
        }
        if (action != null && !action.isBlank()) {
            qw.eq("action", action);
        }
        if (startTime != null) {
            qw.ge("gmt_create", startTime);
        }
        if (endTime != null) {
            qw.le("gmt_create", endTime);
        }
        qw.orderByDesc("gmt_create").last("LIMIT 500");
        List<AdminAudit> audits = adminAuditMapper.selectList(qw);
        return audits.stream().map(this::toActionSummary).collect(Collectors.toList());
    }

    private AdminAuthEventSummary toSummary(AuthEvent e) {
        return AdminAuthEventSummary.builder()
                .id(e.getId())
                .eventType(e.getEventType())
                .userId(e.getUserId())
                .email(e.getEmail()) // auth_event 写入时已脱敏（AuditService.maskEmail）
                .clientIp(e.getClientIp())
                .result(e.getResult())
                .detail(e.getDetail())
                .gmtCreate(e.getGmtCreate())
                .build();
    }

    private AdminActionSummary toActionSummary(AdminAudit a) {
        return AdminActionSummary.builder()
                .id(a.getId())
                .adminId(a.getAdminId())
                .action(a.getAction())
                .target(a.getTarget())
                .reason(a.getReason())
                .result(a.getResult())
                .clientIp(a.getClientIp())
                .gmtCreate(a.getGmtCreate())
                .build();
    }
}
