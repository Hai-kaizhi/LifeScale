package com.lifescale.backend.account.service;

import com.baomidou.mybatisplus.core.conditions.query.QueryWrapper;
import com.lifescale.backend.account.dto.resp.SessionItem;
import com.lifescale.backend.account.entity.Session;
import com.lifescale.backend.account.mapper.SessionMapper;
import com.lifescale.backend.audit.service.AuditService;
import com.lifescale.backend.common.exception.BusinessException;
import com.lifescale.backend.common.response.ResultCode;
import org.junit.jupiter.api.DisplayName;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.extension.ExtendWith;
import org.mockito.InjectMocks;
import org.mockito.Mock;
import org.mockito.junit.jupiter.MockitoExtension;

import java.util.List;
import java.time.LocalDateTime;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertThrows;
import static org.junit.jupiter.api.Assertions.assertTrue;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.anyString;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.times;
import static org.mockito.Mockito.when;

/**
 * 用户会话列表与多端撤销服务测试（R-139）。
 *
 * 覆盖：
 * - R139-1/2：列表要素 + 当前会话标记；
 * - R139-3/5：撤销指定会话（仅目标失效）；
 * - R139-6：撤销不属于当前用户的会话拒绝。
 */
@DisplayName("用户会话管理 UserSessionService")
@ExtendWith(MockitoExtension.class)
class UserSessionServiceTest {

    @Mock private SessionMapper sessionMapper;
    @Mock private AuditService auditService;

    @InjectMocks
    private UserSessionService userSessionService;

    @Test
    @DisplayName("R139-1/2：列表 + 当前会话标记")
    void listSessionsMarksCurrent() {
        LocalDateTime now = LocalDateTime.now();
        Session current = new Session();
        current.setJti("jti-current");
        current.setUserId(100L);
        current.setPlatform("DESKTOP");
        current.setStatus("ACTIVE");
        current.setGmtActive(now.minusMinutes(2));
        current.setGmtExpire(now.plusDays(1));
        Session other = new Session();
        other.setJti("jti-other");
        other.setUserId(100L);
        other.setPlatform("ANDROID");
        other.setStatus("ACTIVE");
        other.setGmtActive(now.minusMinutes(1));
        other.setGmtExpire(now.plusDays(1));
        Session rotated = new Session();
        rotated.setJti("jti-rotated");
        rotated.setStatus("ROTATED");
        rotated.setGmtActive(now);
        Session expired = new Session();
        expired.setJti("jti-expired");
        expired.setStatus("ACTIVE");
        expired.setGmtActive(now.minusDays(1));
        expired.setGmtExpire(now.minusMinutes(1));
        when(sessionMapper.selectList(any())).thenReturn(List.of(expired, other, rotated, current));

        List<SessionItem> result = userSessionService.listSessions(100L, "jti-current");

        assertEquals(3, result.size());
        assertEquals("jti-current", result.get(0).getJti());
        assertEquals("jti-other", result.get(1).getJti());
        assertEquals("EXPIRED", result.get(2).getStatus());
        assertFalse(result.stream().anyMatch(i -> "jti-rotated".equals(i.getJti())));
    }

    @Test
    @DisplayName("R139-5：撤销指定会话（属于当前用户）")
    void revokeSessionSuccess() {
        Session target = new Session();
        target.setJti("jti-other");
        target.setUserId(100L);
        when(sessionMapper.selectByJti("jti-other")).thenReturn(target);
        when(sessionMapper.revokeSession(eq("jti-other"), any(), anyString())).thenReturn(1);

        userSessionService.revokeSession(100L, "jti-other", "127.0.0.1");

        verify(sessionMapper).revokeSession(eq("jti-other"), any(), anyString());
    }

    @Test
    @DisplayName("R139-5：重复撤销指定会话仍成功")
    void revokeSessionIsIdempotent() {
        Session target = new Session();
        target.setJti("jti-revoked");
        target.setUserId(100L);
        target.setStatus("REVOKED");
        when(sessionMapper.selectByJti("jti-revoked")).thenReturn(target);
        when(sessionMapper.revokeSession(eq("jti-revoked"), any(), anyString())).thenReturn(0);

        userSessionService.revokeSession(100L, "jti-revoked", "127.0.0.1");

        verify(sessionMapper).revokeSession(eq("jti-revoked"), any(), anyString());
    }

    @Test
    @DisplayName("R139-6：撤销不属于当前用户的会话 → RESOURCE_NOT_FOUND")
    void revokeSessionNotOwned() {
        Session target = new Session();
        target.setJti("jti-other");
        target.setUserId(999L); // 属于其他用户
        when(sessionMapper.selectByJti("jti-other")).thenReturn(target);

        BusinessException ex = assertThrows(BusinessException.class,
                () -> userSessionService.revokeSession(100L, "jti-other", "127.0.0.1"));
        assertEquals(ResultCode.RESOURCE_NOT_FOUND, ex.getResultCode());
    }

    @Test
    @DisplayName("R139：撤销全部其他会话")
    void revokeOtherSessions() {
        when(sessionMapper.revokeActiveOthersExcept(
                eq(100L), eq("jti-current"), any(), anyString())).thenReturn(2, 0);

        int first = userSessionService.revokeOtherSessions(100L, "jti-current", "127.0.0.1");
        int repeated = userSessionService.revokeOtherSessions(100L, "jti-current", "127.0.0.1");

        assertEquals(2, first);
        assertEquals(0, repeated);
        verify(sessionMapper, times(2)).revokeActiveOthersExcept(
                eq(100L), eq("jti-current"), any(), anyString());
    }
}
