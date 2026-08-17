package com.lifescale.backend.admin.service;

import com.lifescale.backend.account.entity.Session;
import com.lifescale.backend.account.mapper.SessionMapper;
import com.lifescale.backend.account.service.SessionService;
import com.lifescale.backend.admin.dto.resp.AdminAuthEventSummary;
import com.lifescale.backend.admin.entity.AdminAudit;
import com.lifescale.backend.admin.mapper.AdminAuditMapper;
import com.lifescale.backend.audit.entity.AuthEvent;
import com.lifescale.backend.audit.mapper.AuthEventMapper;
import org.junit.jupiter.api.DisplayName;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.extension.ExtendWith;
import org.mockito.InjectMocks;
import org.mockito.Mock;
import org.mockito.junit.jupiter.MockitoExtension;

import java.time.LocalDateTime;
import java.util.List;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.anyString;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.Mockito.never;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

/**
 * 中台审计服务测试（R-143）。
 *
 * 覆盖：
 * - R143-1：查询认证事件（按用户/事件/时间筛选）；
 * - R143-2：强制撤销仅目标失效（revokeSession 幂等）；
 * - R143-4：脱敏（auth_event 邮箱已脱敏写入，查询直接返回）。
 */
@DisplayName("中台审计服务 AdminAuditService")
@ExtendWith(MockitoExtension.class)
class AdminAuditServiceTest {

    @Mock private AuthEventMapper authEventMapper;
    @Mock private AdminAuditMapper adminAuditMapper;
    @Mock private SessionMapper sessionMapper;
    @Mock private SessionService sessionService;
    @Mock private AdminAuditRecorder adminAuditRecorder;

    @InjectMocks
    private AdminAuditService adminAuditService;

    @Test
    @DisplayName("R143-1：查询认证事件")
    void queryAuthEvents() {
        AuthEvent e = new AuthEvent();
        e.setId(1L);
        e.setEventType("LOGIN");
        e.setUserId(100L);
        e.setEmail("u***@example.com"); // 已脱敏
        e.setClientIp("127.0.0.1");
        e.setResult("FAILURE");
        e.setDetail("password-wrong");
        e.setGmtCreate(LocalDateTime.now());
        when(authEventMapper.selectList(any())).thenReturn(List.of(e));

        List<AdminAuthEventSummary> result = adminAuditService.queryAuthEvents(100L, "LOGIN", null, null);
        assertEquals(1, result.size());
        assertEquals("LOGIN", result.get(0).getEventType());
        assertEquals("u***@example.com", result.get(0).getEmail()); // 脱敏值原样返回
    }

    @Test
    @DisplayName("R143-2：强制撤销目标会话（revokeSession 幂等）")
    void forceRevokeSession() {
        Session s = new Session();
        s.setJti("jti-1");
        s.setUserId(100L);
        s.setStatus("ACTIVE");
        when(sessionMapper.selectByJti("jti-1")).thenReturn(s);
        when(sessionMapper.revokeSession(eq("jti-1"), any(), anyString())).thenReturn(1);

        adminAuditService.forceRevokeSession(1L, "jti-1", "安全事件", "127.0.0.1");

        verify(sessionMapper).revokeSession(eq("jti-1"), any(), eq("admin-force-revoke"));
        verify(adminAuditRecorder).record(eq(1L), eq("FORCE_REVOKE"), anyString(), anyString(), eq("SUCCESS"), anyString());
    }

    @Test
    @DisplayName("R143-8：强制撤销已失效会话幂等（updated=0 → IDEMPOTENT）")
    void forceRevokeIdempotent() {
        Session s = new Session();
        s.setJti("jti-gone");
        s.setUserId(100L);
        s.setStatus("EXPIRED");
        when(sessionMapper.selectByJti("jti-gone")).thenReturn(s);
        when(sessionMapper.revokeSession(anyString(), any(), anyString())).thenReturn(0);

        adminAuditService.forceRevokeSession(1L, "jti-gone", "x", "127.0.0.1");

        verify(adminAuditRecorder).record(eq(1L), eq("FORCE_REVOKE"), anyString(), anyString(), eq("IDEMPOTENT"), anyString());
    }

    @Test
    @DisplayName("R143-5：查询管理员操作审计")
    void queryAdminActions() {
        AdminAudit a = new AdminAudit();
        a.setId(1L);
        a.setAdminId(1L);
        a.setAction("DISABLE_USER");
        a.setTarget("uuid-100");
        a.setReason("违规");
        a.setResult("SUCCESS");
        when(adminAuditMapper.selectList(any())).thenReturn(List.of(a));

        var result = adminAuditService.queryAdminActions(1L, "DISABLE_USER", null, null);
        assertEquals(1, result.size());
        assertEquals("DISABLE_USER", result.get(0).getAction());
    }
}
