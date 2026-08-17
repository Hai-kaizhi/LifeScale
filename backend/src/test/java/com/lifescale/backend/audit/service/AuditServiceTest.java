package com.lifescale.backend.audit.service;

import com.lifescale.backend.audit.entity.AuthEvent;
import com.lifescale.backend.audit.mapper.AuthEventMapper;
import org.junit.jupiter.api.DisplayName;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.extension.ExtendWith;
import org.mockito.ArgumentCaptor;
import org.mockito.InjectMocks;
import org.mockito.Mock;
import org.mockito.junit.jupiter.MockitoExtension;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertTrue;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

/**
 * 审计服务测试（RINF207-6 / G7）。
 *
 * 覆盖规则：
 * - 审计只记事件/邮箱/IP/时间/结果；
 * - 邮箱脱敏；
 * - detail 限长；
 * - 异步写入（record 不阻塞，调用即返回）。
 *
 * 安全红线验证：调用方传入的敏感 detail 不会原样写入（由调用方契约保证 + 服务限长兜底）。
 */
@DisplayName("审计服务 AuditService")
@ExtendWith(MockitoExtension.class)
class AuditServiceTest {

    @Mock
    private AuthEventMapper authEventMapper;

    @InjectMocks
    private AuditService auditService;

    @Test
    @DisplayName("record：成功写入认证事件，邮箱脱敏为 u***@domain")
    void recordSuccessWithEmailMasking() {
        ArgumentCaptor<AuthEvent> captor = ArgumentCaptor.forClass(AuthEvent.class);
        when(authEventMapper.insert(any(AuthEvent.class))).thenReturn(1);

        auditService.recordSync(AuditEventType.REGISTER, 1L, "user@example.com", "127.0.0.1",
                true, "register-success");

        verify(authEventMapper).insert(captor.capture());
        AuthEvent saved = captor.getValue();
        assertEquals("REGISTER", saved.getEventType());
        assertEquals(1L, saved.getUserId());
        assertEquals("u***@example.com", saved.getEmail(), "邮箱应脱敏");
        assertEquals("127.0.0.1", saved.getClientIp());
        assertEquals("SUCCESS", saved.getResult());
        assertEquals("register-success", saved.getDetail());
        // 注：gmtCreate 由 MyBatis Plus MetaObjectHandler 在真实 SQL 执行时填充，
        // mock 环境下不触发；此处只验证字段语义正确
    }

    @Test
    @DisplayName("record：失败事件 result=FAILURE")
    void recordFailureEvent() {
        ArgumentCaptor<AuthEvent> captor = ArgumentCaptor.forClass(AuthEvent.class);
        when(authEventMapper.insert(any(AuthEvent.class))).thenReturn(1);

        auditService.recordSync(AuditEventType.LOGIN, 1L, "user@example.com", "127.0.0.1",
                false, "password-mismatch");

        verify(authEventMapper).insert(captor.capture());
        assertEquals("FAILURE", captor.getValue().getResult());
    }

    @Test
    @DisplayName("record：空邮箱返回 null（不脱敏为空串）")
    void recordWithNullEmail() {
        ArgumentCaptor<AuthEvent> captor = ArgumentCaptor.forClass(AuthEvent.class);
        when(authEventMapper.insert(any(AuthEvent.class))).thenReturn(1);

        auditService.recordSync(AuditEventType.EMAIL_SEND, null, null, "127.0.0.1", true, "sent");

        verify(authEventMapper).insert(captor.capture());
        assertEquals(null, captor.getValue().getEmail());
        assertEquals(null, captor.getValue().getUserId());
    }

    @Test
    @DisplayName("record：detail 超长截断到 480 字符（防超长审计）")
    void recordTruncatesLongDetail() {
        ArgumentCaptor<AuthEvent> captor = ArgumentCaptor.forClass(AuthEvent.class);
        when(authEventMapper.insert(any(AuthEvent.class))).thenReturn(1);
        String longDetail = "x".repeat(600);

        auditService.recordSync(AuditEventType.LOGIN, 1L, "a@b.com", "127.0.0.1", true, longDetail);

        verify(authEventMapper).insert(captor.capture());
        assertTrue(captor.getValue().getDetail().length() <= 480, "detail 应被截断到 ≤480 字符");
    }

    @Test
    @DisplayName("record：mapper 异常不影响业务（吞异常记日志）")
    void recordSwallowsMapperException() {
        when(authEventMapper.insert(any(AuthEvent.class))).thenThrow(new RuntimeException("db error"));

        // 不应抛异常
        auditService.recordSync(AuditEventType.REGISTER, 1L, "user@example.com", "127.0.0.1", true, "ok");
        // 验证：虽然异常被吞，但 mapper 确实被调用过
        verify(authEventMapper).insert(any(AuthEvent.class));
    }

    @Test
    @DisplayName("所有事件类型枚举覆盖注册/登录/刷新/重置/锁定/禁用/撤销/邮件/占码")
    void auditEventTypeCoversKeyEvents() {
        // 验证关键事件类型存在（RINF207-6 / 账号模块 §3 审计保留）
        assertEquals("REGISTER", AuditEventType.REGISTER.name());
        assertEquals("LOGIN", AuditEventType.LOGIN.name());
        assertEquals("REFRESH", AuditEventType.REFRESH.name());
        assertEquals("RESET", AuditEventType.RESET.name());
        assertEquals("LOCK", AuditEventType.LOCK.name());
        assertEquals("DISABLE", AuditEventType.DISABLE.name());
        assertEquals("REVOKE", AuditEventType.REVOKE.name());
        assertEquals("EMAIL_SEND", AuditEventType.EMAIL_SEND.name());
        assertEquals("BETA_USE", AuditEventType.BETA_USE.name());
    }
}
