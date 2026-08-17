package com.lifescale.backend.account.service;

import com.lifescale.backend.account.dto.req.LoginRequest;
import com.lifescale.backend.account.dto.resp.LoginResponse;
import com.lifescale.backend.account.entity.User;
import com.lifescale.backend.account.entity.UserEmail;
import com.lifescale.backend.account.entity.UserPhone;
import com.lifescale.backend.account.mapper.UserEmailMapper;
import com.lifescale.backend.account.mapper.UserMapper;
import com.lifescale.backend.account.mapper.UserPhoneMapper;
import com.lifescale.backend.audit.service.AuditService;
import com.lifescale.backend.common.exception.BusinessException;
import com.lifescale.backend.common.response.ResultCode;
import com.lifescale.backend.common.security.PasswordService;
import com.lifescale.backend.common.security.RateLimiter;
import com.baomidou.mybatisplus.core.conditions.query.QueryWrapper;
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
import static org.mockito.Mockito.never;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

/**
 * 登录服务测试（R-132）。
 *
 * 覆盖规则：
 * - R132-2：已验证邮箱或主手机号均可配合密码登录；
 * - R132-3：账号不存在/邮箱未验证/密码错误统一提示"账号或密码错误"（UNAUTHORIZED），不泄露账号存在性；
 * - R132-4：连续失败触发锁定（incrementLoginFailAndLock 调用）；
 * - R132-5：禁用账号拒绝（ACCOUNT_DISABLED）；
 * - AC-D5-2-1：正常登录签发独立会话并返回账号资料；
 * - R132-6：成功登录清零失败计数。
 */
@DisplayName("登录服务 LoginService")
@ExtendWith(MockitoExtension.class)
class LoginServiceTest {

    @Mock private UserMapper userMapper;
    @Mock private UserEmailMapper userEmailMapper;
    @Mock private UserPhoneMapper userPhoneMapper;
    @Mock private PasswordService passwordService;
    @Mock private RateLimiter rateLimiter;
    @Mock private SessionService sessionService;
    @Mock private UserinfoService userinfoService;
    @Mock private AuditService auditService;

    @InjectMocks
    private LoginService loginService;

    private LoginRequest loginReq(String identifier, String password) {
        LoginRequest r = new LoginRequest();
        r.setIdentifier(identifier);
        r.setPassword(password);
        r.setPlatform("DESKTOP");
        r.setDeviceId("device-001");
        return r;
    }

    private UserEmail verifiedEmail(Long userId) {
        UserEmail e = new UserEmail();
        e.setUserId(userId);
        e.setIsVerified(1);
        e.setDisplayEmail("user@example.com");
        return e;
    }

    private User activeUser(Long id) {
        User u = new User();
        u.setId(id);
        u.setUserCode("uuid-" + id);
        u.setStatus("ACTIVE");
        u.setPasswordHash("$2a$10$hashed");
        u.setLoginFailCount(0);
        return u;
    }

    private UserPhone primaryPhone(Long userId) {
        UserPhone phone = new UserPhone();
        phone.setUserId(userId);
        phone.setPhoneE164("+8613812345678");
        phone.setDisplayPhone("+8613812345678");
        phone.setIsPrimary(1);
        phone.setIsVerified(0);
        return phone;
    }

    @Test
    @DisplayName("AC-D5-2-1：正确邮箱密码 → 签发会话并返回资料")
    void loginSuccess() {
        when(userEmailMapper.selectOne(any(QueryWrapper.class))).thenReturn(verifiedEmail(100L));
        when(userMapper.selectById(100L)).thenReturn(activeUser(100L));
        when(passwordService.matches("Abcd1234xy", "$2a$10$hashed")).thenReturn(true);
        SessionService.IssuedSession issued = new SessionService.IssuedSession(
                "jti-1", "access-token", "refresh-token", 2592000L);
        when(sessionService.issue(any(User.class), eq("DESKTOP"), eq("device-001"), anyString())).thenReturn(issued);
        when(userMapper.selectById(100L)).thenReturn(activeUser(100L));

        LoginResponse resp = loginService.login(loginReq("user@example.com", "Abcd1234xy"), "127.0.0.1");

        assertEquals("access-token", resp.getAccessToken());
        assertEquals("refresh-token", resp.getRefreshToken());
        assertEquals("Bearer", resp.getTokenType());
        // R132-6：成功清零失败计数
        verify(userMapper).resetLoginFailAndUnlock(100L);
        verify(rateLimiter).resetLoginAttempt("email:user@example.com");
    }

    @Test
    @DisplayName("手机号 + 密码可登录，未完成短信验证不影响密码登录")
    void loginPhoneSuccess() {
        when(userPhoneMapper.selectOne(any(QueryWrapper.class))).thenReturn(primaryPhone(100L));
        when(userMapper.selectById(100L)).thenReturn(activeUser(100L));
        when(passwordService.matches("Abcd1234xy", "$2a$10$hashed")).thenReturn(true);
        when(sessionService.issue(any(User.class), eq("DESKTOP"), eq("device-001"), anyString()))
                .thenReturn(new SessionService.IssuedSession("jti-2", "phone-access", "phone-refresh", 2592000L));

        LoginResponse resp = loginService.login(loginReq("13812345678", "Abcd1234xy"), "127.0.0.1");

        assertEquals("phone-access", resp.getAccessToken());
        verify(rateLimiter).resetLoginAttempt("phone:+8613812345678");
        verify(userEmailMapper, never()).selectOne(any());
    }

    @Test
    @DisplayName("R132-3：账号不存在 → 统一提示账号或密码错误，不泄露账号存在性")
    void loginEmailNotFound() {
        when(userEmailMapper.selectOne(any(QueryWrapper.class))).thenReturn(null);

        BusinessException ex = assertThrows(BusinessException.class,
                () -> loginService.login(loginReq("nobody@example.com", "Abcd1234xy"), "127.0.0.1"));

        assertEquals(ResultCode.UNAUTHORIZED, ex.getResultCode());
        assertEquals("账号或密码错误", ex.getMessage());
        verify(passwordService, never()).matches(anyString(), anyString());
    }

    @Test
    @DisplayName("R132-3：邮箱未验证 → 统一提示账号或密码错误")
    void loginEmailUnverified() {
        UserEmail unverified = verifiedEmail(100L);
        unverified.setIsVerified(0);
        when(userEmailMapper.selectOne(any(QueryWrapper.class))).thenReturn(unverified);

        BusinessException ex = assertThrows(BusinessException.class,
                () -> loginService.login(loginReq("user@example.com", "Abcd1234xy"), "127.0.0.1"));

        assertEquals(ResultCode.UNAUTHORIZED, ex.getResultCode());
    }

    @Test
    @DisplayName("R132-3：密码错误 → 统一提示账号或密码错误 + 累加失败计数")
    void loginWrongPassword() {
        when(userEmailMapper.selectOne(any(QueryWrapper.class))).thenReturn(verifiedEmail(100L));
        when(userMapper.selectById(100L)).thenReturn(activeUser(100L));
        when(passwordService.matches("WrongPass12", "$2a$10$hashed")).thenReturn(false);

        BusinessException ex = assertThrows(BusinessException.class,
                () -> loginService.login(loginReq("user@example.com", "WrongPass12"), "127.0.0.1"));

        assertEquals(ResultCode.UNAUTHORIZED, ex.getResultCode());
        // 失败计数累加被调用
        verify(rateLimiter).incrementLoginAttempt("email:user@example.com");
        verify(userMapper).incrementLoginFailAndLock(eq(100L), eq(5), any());
    }

    @Test
    @DisplayName("R132-5：账号被禁用 → ACCOUNT_DISABLED")
    void loginAccountDisabled() {
        when(userEmailMapper.selectOne(any(QueryWrapper.class))).thenReturn(verifiedEmail(100L));
        User disabled = activeUser(100L);
        disabled.setStatus("DISABLED");
        when(userMapper.selectById(100L)).thenReturn(disabled);

        BusinessException ex = assertThrows(BusinessException.class,
                () -> loginService.login(loginReq("user@example.com", "Abcd1234xy"), "127.0.0.1"));

        assertEquals(ResultCode.ACCOUNT_DISABLED, ex.getResultCode());
        verify(passwordService, never()).matches(anyString(), anyString());
    }

    @Test
    @DisplayName("R132-4：账号临时锁定 → LOGIN_LOCKED")
    void loginAccountLocked() {
        when(userEmailMapper.selectOne(any(QueryWrapper.class))).thenReturn(verifiedEmail(100L));
        User locked = activeUser(100L);
        locked.setStatus("LOCKED");
        when(userMapper.selectById(100L)).thenReturn(locked);

        BusinessException ex = assertThrows(BusinessException.class,
                () -> loginService.login(loginReq("user@example.com", "Abcd1234xy"), "127.0.0.1"));

        assertEquals(ResultCode.LOGIN_LOCKED, ex.getResultCode());
    }

    @Test
    @DisplayName("非法登录标识 → INVALID_PARAM")
    void invalidIdentifierRejected() {
        BusinessException ex = assertThrows(BusinessException.class,
                () -> loginService.login(loginReq("not-an-account", "Abcd1234xy"), "127.0.0.1"));
        assertEquals(ResultCode.INVALID_PARAM, ex.getResultCode());
        verify(passwordService, never()).matches(anyString(), anyString());
    }
}
