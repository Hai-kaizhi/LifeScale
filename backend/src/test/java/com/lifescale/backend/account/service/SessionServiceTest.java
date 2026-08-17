package com.lifescale.backend.account.service;

import com.lifescale.backend.account.entity.Session;
import com.lifescale.backend.account.entity.User;
import com.lifescale.backend.account.mapper.SessionMapper;
import com.lifescale.backend.account.mapper.UserPhoneMapper;
import com.lifescale.backend.account.util.HashUtils;
import com.lifescale.backend.audit.service.AuditService;
import com.lifescale.backend.common.config.LifeScaleProperties;
import com.lifescale.backend.common.exception.BusinessException;
import com.lifescale.backend.common.response.ResultCode;
import com.lifescale.backend.common.security.JwtService;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.DisplayName;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.extension.ExtendWith;
import org.mockito.InjectMocks;
import org.mockito.Mock;
import org.mockito.ArgumentMatchers;
import org.mockito.ArgumentCaptor;
import org.mockito.junit.jupiter.MockitoExtension;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertThrows;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.anyLong;
import static org.mockito.ArgumentMatchers.anyString;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.Mockito.never;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

import java.time.LocalDateTime;

/**
 * 会话服务测试（R-133 刷新轮换/重放检测 + R-134 退出）。
 *
 * 覆盖：
 * - AC-D5-2-3：旧刷新令牌重放 → 撤销整条会话链 + 401；
 * - R133-4：并发轮换单胜（CAS 返回 0 → 拒绝）；
 * - R133-2：ACTIVE 令牌正常轮换签发新令牌；
 * - R134-1/R134-4：退出撤销当前会话幂等成功。
 */
@DisplayName("会话服务 SessionService")
@ExtendWith(MockitoExtension.class)
class SessionServiceTest {

    @Mock private SessionMapper sessionMapper;
    @Mock private UserPhoneMapper userPhoneMapper;
    @Mock private JwtService jwtService;
    @Mock private AuditService auditService;

    @InjectMocks
    private SessionService sessionService;

    private LifeScaleProperties properties;

    @BeforeEach
    void setUp() {
        properties = new LifeScaleProperties();
        properties.getSecurity().getJwt().setRefreshTokenTtl(2592000);
        properties.getSecurity().getJwt().setAccessTokenTtl(1800);
        try {
            java.lang.reflect.Field f = SessionService.class.getDeclaredField("properties");
            f.setAccessible(true);
            f.set(sessionService, properties);
        } catch (Exception e) {
            throw new RuntimeException(e);
        }
    }

    private Session session(String status, String refreshToken) {
        Session s = new Session();
        s.setId(1L);
        s.setUserId(100L);
        s.setJti("jti-old");
        s.setRefreshTokenHash(HashUtils.sha256Hex(refreshToken));
        s.setStatus(status);
        s.setPlatform("DESKTOP");
        s.setDeviceId("device-001");
        return s;
    }

    private User user() {
        User u = new User();
        u.setId(100L);
        u.setUserCode("uuid-100");
        u.setStatus("ACTIVE");
        return u;
    }

    @Test
    @DisplayName("R133-2：ACTIVE 令牌正常轮换 → CAS 成功 + 签发新令牌")
    void refreshActiveRotates() {
        String token = "valid-refresh-token";
        when(sessionMapper.selectByRefreshTokenHash(HashUtils.sha256Hex(token))).thenReturn(session("ACTIVE", token));
        when(sessionMapper.casRotateSession(1L, "ACTIVE")).thenReturn(1);
        when(jwtService.issueAccessToken(any())).thenReturn("new-access");
        when(jwtService.issueRefreshToken(any())).thenReturn("new-refresh");

        SessionService.IssuedSession issued = sessionService.refresh(user(), token, "127.0.0.1");

        assertEquals("new-access", issued.getAccessToken());
        assertEquals("new-refresh", issued.getRefreshToken());
        verify(sessionMapper).casRotateSession(1L, "ACTIVE");
        verify(sessionMapper, never()).revokeSession(anyString(), any(LocalDateTime.class), anyString());
    }

    @Test
    @DisplayName("旧会话缺少设备信息时由刷新请求补齐")
    void refreshBackfillsMissingDeviceMetadata() {
        String token = "legacy-refresh-token";
        Session legacy = session("ACTIVE", token);
        legacy.setPlatform(null);
        legacy.setDeviceId(null);
        when(sessionMapper.selectByRefreshTokenHash(HashUtils.sha256Hex(token))).thenReturn(legacy);
        when(sessionMapper.casRotateSession(1L, "ACTIVE")).thenReturn(1);
        when(jwtService.issueAccessToken(any())).thenReturn("new-access");
        when(jwtService.issueRefreshToken(any())).thenReturn("new-refresh");

        sessionService.refresh(user(), token, " DESKTOP ", " install-device-1 ", "127.0.0.1");

        ArgumentCaptor<Session> inserted = ArgumentCaptor.forClass(Session.class);
        verify(sessionMapper).insert(inserted.capture());
        assertEquals("DESKTOP", inserted.getValue().getPlatform());
        assertEquals("install-device-1", inserted.getValue().getDeviceId());
    }

    @Test
    @DisplayName("AC-D5-2-3：旧令牌重放（ROTATED）→ 撤销整条会话链 + 401")
    void refreshReplayDetectedRevokesChain() {
        String token = "old-rotated-token";
        when(sessionMapper.selectByRefreshTokenHash(HashUtils.sha256Hex(token))).thenReturn(session("ROTATED", token));

        BusinessException ex = assertThrows(BusinessException.class,
                () -> sessionService.refresh(user(), token, "127.0.0.1"));

        assertEquals(ResultCode.UNAUTHORIZED, ex.getResultCode());
        // 撤销整条会话链被调用（重放检测）
        verify(sessionMapper).revokeSession(eq("jti-old"), any(LocalDateTime.class), eq("refresh-replay-detected"));
        verify(auditService).record(any(), eq(100L), eq(null), anyString(), eq(false), eq("replay-detected"));
        // 未签发新令牌
        verify(jwtService, never()).issueAccessToken(any());
    }

    @Test
    @DisplayName("R133-4：并发竞争失败（CAS 返回 0）→ 拒绝 + 撤销该会话")
    void refreshConcurrentRaceRejected() {
        String token = "valid-refresh-token";
        when(sessionMapper.selectByRefreshTokenHash(HashUtils.sha256Hex(token))).thenReturn(session("ACTIVE", token));
        when(sessionMapper.casRotateSession(1L, "ACTIVE")).thenReturn(0); // 并发单胜者，本请求落败

        BusinessException ex = assertThrows(BusinessException.class,
                () -> sessionService.refresh(user(), token, "127.0.0.1"));

        assertEquals(ResultCode.UNAUTHORIZED, ex.getResultCode());
        verify(sessionMapper).revokeSession(eq("jti-old"), any(LocalDateTime.class), eq("refresh-concurrent-race"));
    }

    @Test
    @DisplayName("已撤销会话刷新 → 401（要求重新登录）")
    void refreshRevokedRejected() {
        String token = "revoked-token";
        when(sessionMapper.selectByRefreshTokenHash(HashUtils.sha256Hex(token))).thenReturn(session("REVOKED", token));

        BusinessException ex = assertThrows(BusinessException.class,
                () -> sessionService.refresh(user(), token, "127.0.0.1"));
        assertEquals(ResultCode.UNAUTHORIZED, ex.getResultCode());
    }

    @Test
    @DisplayName("令牌不存在 → 401")
    void refreshTokenNotFound() {
        String token = "ghost-token";
        when(sessionMapper.selectByRefreshTokenHash(anyString())).thenReturn(null);

        BusinessException ex = assertThrows(BusinessException.class,
                () -> sessionService.refresh(user(), token, "127.0.0.1"));
        assertEquals(ResultCode.UNAUTHORIZED, ex.getResultCode());
    }

    @Test
    @DisplayName("R134-1：退出撤销当前会话")
    void revokeCurrentOnLogout() {
        when(sessionMapper.revokeSession(eq("jti-1"), any(LocalDateTime.class), eq("logout"))).thenReturn(1);

        sessionService.revokeCurrent("jti-1", "127.0.0.1", 100L);

        verify(sessionMapper).revokeSession(eq("jti-1"), any(LocalDateTime.class), eq("logout"));
        verify(auditService).record(any(), eq(100L), eq(null), eq("127.0.0.1"), eq(true), anyString());
    }

    @Test
    @DisplayName("R134-4：退出已失效会话 → 幂等成功（不报错）")
    void revokeCurrentIdempotent() {
        when(sessionMapper.revokeSession(anyString(), any(LocalDateTime.class), anyString())).thenReturn(0); // 已失效

        // 不抛异常即幂等成功
        sessionService.revokeCurrent("jti-gone", "127.0.0.1", 100L);
        verify(auditService, never()).record(any(), any(), any(), any(), eq(true), anyString());
    }

    @Test
    @DisplayName("R135-6：撤销其他设备会话（密码变更）")
    void revokeOthersExcept() {
        when(sessionMapper.revokeOthersExcept(any(), anyString(), ArgumentMatchers.<LocalDateTime>any(), anyString())).thenReturn(2);

        int n = sessionService.revokeOthersExcept(100L, "jti-current", "password-change", "127.0.0.1");

        assertEquals(2, n);
        verify(sessionMapper).revokeOthersExcept(eq(100L), eq("jti-current"), ArgumentMatchers.<LocalDateTime>any(), eq("password-change"));
    }
}
