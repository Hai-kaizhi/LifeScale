package com.lifescale.backend.account.service;

import com.lifescale.backend.account.dto.req.PasswordResetConfirmRequest;
import com.lifescale.backend.account.dto.req.PasswordResetRequest;
import com.lifescale.backend.account.dto.resp.PasswordResetSentResponse;
import com.lifescale.backend.account.entity.User;
import com.lifescale.backend.account.entity.UserEmail;
import com.lifescale.backend.account.mapper.UserEmailMapper;
import com.lifescale.backend.account.mapper.UserMapper;
import com.lifescale.backend.audit.service.AuditService;
import com.lifescale.backend.common.config.LifeScaleProperties;
import com.lifescale.backend.common.exception.BusinessException;
import com.lifescale.backend.common.mail.MailSender;
import com.lifescale.backend.common.response.ResultCode;
import com.lifescale.backend.common.security.PasswordResetTokenService;
import com.lifescale.backend.common.security.PasswordService;
import com.lifescale.backend.common.security.RateLimiter;
import com.baomidou.mybatisplus.core.conditions.query.QueryWrapper;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.DisplayName;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.extension.ExtendWith;
import org.mockito.InjectMocks;
import org.mockito.Mock;
import org.mockito.junit.jupiter.MockitoExtension;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertThrows;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.anyString;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.Mockito.doThrow;
import static org.mockito.Mockito.never;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

/**
 * 忘记密码服务测试（R-135）。
 *
 * 覆盖：
 * - AC-D5-3-1：有效令牌 + 合规新密码 → 更新密码 + 撤销其他会话；
 * - AC-D5-3-2：令牌过期/已用 → RESET_TOKEN_INVALID，原密码仍有效；
 * - AC-D5-3-3：并发同一令牌 → 仅一个成功（GETDEL 原子，第二个返回 null）；
 * - R135-3：防账号枚举——邮箱不存在也返回相同"已发送"结果；
 * - R135-5：新密码与当前相同 → PASSWORD_SAME_AS_CURRENT。
 */
@DisplayName("忘记密码服务 PasswordResetService")
@ExtendWith(MockitoExtension.class)
class PasswordResetServiceTest {

    @Mock private UserMapper userMapper;
    @Mock private UserEmailMapper userEmailMapper;
    @Mock private PasswordResetTokenService passwordResetTokenService;
    @Mock private PasswordService passwordService;
    @Mock private RateLimiter rateLimiter;
    @Mock private MailSender mailSender;
    @Mock private SessionService sessionService;
    @Mock private AuditService auditService;

    @InjectMocks
    private PasswordResetService passwordResetService;

    private LifeScaleProperties properties;

    @BeforeEach
    void setUp() {
        properties = new LifeScaleProperties();
        properties.getSecurity().getVerification().setCodeTtl(600);
        try {
            java.lang.reflect.Field f = PasswordResetService.class.getDeclaredField("properties");
            f.setAccessible(true);
            f.set(passwordResetService, properties);
        } catch (Exception e) {
            throw new RuntimeException(e);
        }
    }

    @Test
    @DisplayName("R135-3：邮箱不存在也返回相同'已发送'结果（防账号枚举）")
    void requestResetEmailNotFoundReturnsSameResult() {
        when(userEmailMapper.selectOne(any(QueryWrapper.class))).thenReturn(null);

        PasswordResetRequest req = new PasswordResetRequest();
        req.setEmail("nobody@example.com");
        PasswordResetSentResponse resp = passwordResetService.requestReset(req, "127.0.0.1");

        assertEquals(600, resp.getExpireIn());
        assertEquals("若该邮箱已注册，重置邮件已发送，请查收（10 分钟内有效）。", resp.getMessage());
        // 不发邮件
        verify(mailSender, never()).sendPasswordResetEmail(anyString(), anyString());
        verify(passwordResetTokenService, never()).generateAndStore(anyString());
    }

    @Test
    @DisplayName("请求重置：邮箱存在 → 生成令牌 + 发邮件")
    void requestResetSendsMail() {
        UserEmail email = new UserEmail();
        email.setUserId(100L);
        email.setIsVerified(1);
        when(userEmailMapper.selectOne(any(QueryWrapper.class))).thenReturn(email);
        when(rateLimiter.checkSendLimit(anyString(), anyString()))
                .thenReturn(new RateLimiter.SendLimitResult(true, null));
        when(passwordResetTokenService.generateAndStore("user@example.com")).thenReturn("reset-token-123");

        PasswordResetRequest req = new PasswordResetRequest();
        req.setEmail("user@example.com");
        passwordResetService.requestReset(req, "127.0.0.1");

        verify(mailSender).sendPasswordResetEmail("user@example.com", "reset-token-123");
    }

    @Test
    @DisplayName("AC-D5-3-1：有效令牌 + 合规新密码 → 更新密码 + 撤销其他会话")
    void confirmResetSuccess() {
        when(passwordResetTokenService.verifyAndConsume("valid-token")).thenReturn("user@example.com");
        UserEmail email = new UserEmail();
        email.setUserId(100L);
        email.setIsVerified(1);
        when(userEmailMapper.selectOne(any(QueryWrapper.class))).thenReturn(email);
        User user = new User();
        user.setId(100L);
        user.setPasswordHash("$2a$10$old");
        when(userMapper.selectById(100L)).thenReturn(user);
        when(passwordService.matches("NewPass1234", "$2a$10$old")).thenReturn(false);
        when(passwordService.encode("NewPass1234")).thenReturn("$2a$10$new");

        PasswordResetConfirmRequest req = new PasswordResetConfirmRequest();
        req.setResetToken("valid-token");
        req.setNewPassword("NewPass1234");
        passwordResetService.confirmPasswordReset(req, "127.0.0.1");

        verify(userMapper).updatePassword(eq(100L), eq("$2a$10$new"), any());
        verify(sessionService).revokeOthersExcept(eq(100L), anyString(), eq("password-reset"), anyString());
    }

    @Test
    @DisplayName("AC-D5-3-2：令牌无效/过期/已用 → RESET_TOKEN_INVALID，不改密码")
    void confirmResetTokenInvalid() {
        when(passwordResetTokenService.verifyAndConsume("stale-token")).thenReturn(null);

        PasswordResetConfirmRequest req = new PasswordResetConfirmRequest();
        req.setResetToken("stale-token");
        req.setNewPassword("NewPass1234");

        BusinessException ex = assertThrows(BusinessException.class,
                () -> passwordResetService.confirmPasswordReset(req, "127.0.0.1"));

        assertEquals(ResultCode.RESET_TOKEN_INVALID, ex.getResultCode());
        verify(userMapper, never()).updatePassword(any(), anyString(), any());
    }

    @Test
    @DisplayName("AC-D5-3-3：并发同一令牌 → 第二个请求令牌已被消费（GETDEL 返回 null）→ RESET_TOKEN_INVALID")
    void confirmResetConcurrentSingleWinner() {
        // 第一个请求已 GETDEL 消费令牌，第二个请求拿到 null
        when(passwordResetTokenService.verifyAndConsume("same-token")).thenReturn(null);

        PasswordResetConfirmRequest req = new PasswordResetConfirmRequest();
        req.setResetToken("same-token");
        req.setNewPassword("NewPass1234");

        BusinessException ex = assertThrows(BusinessException.class,
                () -> passwordResetService.confirmPasswordReset(req, "127.0.0.1"));
        assertEquals(ResultCode.RESET_TOKEN_INVALID, ex.getResultCode());
    }

    @Test
    @DisplayName("R135-5：新密码与当前相同 → PASSWORD_SAME_AS_CURRENT")
    void confirmResetNewPasswordSameAsCurrent() {
        when(passwordResetTokenService.verifyAndConsume("valid-token")).thenReturn("user@example.com");
        UserEmail email = new UserEmail();
        email.setUserId(100L);
        email.setIsVerified(1);
        when(userEmailMapper.selectOne(any(QueryWrapper.class))).thenReturn(email);
        User user = new User();
        user.setId(100L);
        user.setPasswordHash("$2a$10$cur");
        when(userMapper.selectById(100L)).thenReturn(user);
        when(passwordService.matches("CurrentPass12", "$2a$10$cur")).thenReturn(true); // 与当前相同

        PasswordResetConfirmRequest req = new PasswordResetConfirmRequest();
        req.setResetToken("valid-token");
        req.setNewPassword("CurrentPass12");

        BusinessException ex = assertThrows(BusinessException.class,
                () -> passwordResetService.confirmPasswordReset(req, "127.0.0.1"));
        assertEquals(ResultCode.PASSWORD_SAME_AS_CURRENT, ex.getResultCode());
        verify(userMapper, never()).updatePassword(any(), anyString(), any());
    }

    @Test
    @DisplayName("R135-4：限频触发 → 仍返回相同'已发送'结果（保持防枚举）")
    void requestResetRateLimitedReturnsSameResult() {
        UserEmail email = new UserEmail();
        email.setUserId(100L);
        email.setIsVerified(1);
        when(userEmailMapper.selectOne(any(QueryWrapper.class))).thenReturn(email);
        when(rateLimiter.checkSendLimit(anyString(), anyString()))
                .thenReturn(new RateLimiter.SendLimitResult(false, "email-cooldown"));

        PasswordResetRequest req = new PasswordResetRequest();
        req.setEmail("user@example.com");
        PasswordResetSentResponse resp = passwordResetService.requestReset(req, "127.0.0.1");

        assertEquals("若该邮箱已注册，重置邮件已发送，请查收（10 分钟内有效）。", resp.getMessage());
        verify(mailSender, never()).sendPasswordResetEmail(anyString(), anyString());
    }
}
