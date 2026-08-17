package com.lifescale.backend.admin.service;

import com.baomidou.mybatisplus.core.conditions.query.QueryWrapper;
import com.lifescale.backend.admin.dto.req.AdminLoginRequest;
import com.lifescale.backend.admin.dto.resp.AdminLoginResponse;
import com.lifescale.backend.admin.entity.Admin;
import com.lifescale.backend.admin.mapper.AdminMapper;
import com.lifescale.backend.audit.service.AuditService;
import com.lifescale.backend.common.exception.BusinessException;
import com.lifescale.backend.common.response.ResultCode;
import com.lifescale.backend.common.security.AdminJwtPayload;
import com.lifescale.backend.common.security.JwtService;
import com.lifescale.backend.common.security.PasswordService;
import org.junit.jupiter.api.DisplayName;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.extension.ExtendWith;
import org.mockito.InjectMocks;
import org.mockito.Mock;
import org.mockito.junit.jupiter.MockitoExtension;

import java.time.LocalDateTime;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertThrows;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.anyInt;
import static org.mockito.ArgumentMatchers.anyLong;
import static org.mockito.ArgumentMatchers.anyString;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.Mockito.doNothing;
import static org.mockito.Mockito.never;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

/**
 * 管理员登录服务测试（账号密码一步登录）。
 */
@DisplayName("管理员登录服务 AdminLoginService")
@ExtendWith(MockitoExtension.class)
class AdminLoginServiceTest {

    @Mock private AdminMapper adminMapper;
    @Mock private PasswordService passwordService;
    @Mock private JwtService jwtService;
    @Mock private AuditService auditService;

    @InjectMocks
    private AdminLoginService adminLoginService;

    private Admin activeAdmin() {
        Admin a = new Admin();
        a.setId(1L);
        a.setUsername("admin");
        a.setEmail("admin@lifescale.local");
        a.setPasswordHash("$2a$10$hashed");
        a.setStatus("ACTIVE");
        a.setLoginFailCount(0);
        return a;
    }

    @Test
    @DisplayName("账号密码正确 → 签发管理员令牌")
    void loginSuccess() {
        when(adminMapper.selectOne(any(QueryWrapper.class))).thenReturn(activeAdmin());
        when(passwordService.matches("admin123456", "$2a$10$hashed")).thenReturn(true);
        when(jwtService.issueAdminAccessToken(any(AdminJwtPayload.class))).thenReturn("admin-access-token");

        AdminLoginRequest req = new AdminLoginRequest();
        req.setUsername("admin");
        req.setPassword("admin123456");

        AdminLoginResponse resp = adminLoginService.login(req, "127.0.0.1");

        assertEquals("admin-access-token", resp.getAccessToken());
        assertEquals("Bearer", resp.getTokenType());
        assertEquals("admin", resp.getUsername());
        verify(adminMapper).resetLoginFailAndUnlock(1L);
    }

    @Test
    @DisplayName("账号不存在 → ADMIN_LOGIN_FAILED，不泄露存在性")
    void loginAdminNotFound() {
        when(adminMapper.selectOne(any(QueryWrapper.class))).thenReturn(null);

        AdminLoginRequest req = new AdminLoginRequest();
        req.setUsername("ghost");
        req.setPassword("admin123456");

        BusinessException ex = assertThrows(BusinessException.class,
                () -> adminLoginService.login(req, "127.0.0.1"));
        assertEquals(ResultCode.ADMIN_LOGIN_FAILED, ex.getResultCode());
    }

    @Test
    @DisplayName("密码错误 → ADMIN_LOGIN_FAILED + 失败计数")
    void loginWrongPassword() {
        when(adminMapper.selectOne(any(QueryWrapper.class))).thenReturn(activeAdmin());
        when(passwordService.matches("wrong", "$2a$10$hashed")).thenReturn(false);

        AdminLoginRequest req = new AdminLoginRequest();
        req.setUsername("admin");
        req.setPassword("wrong");

        BusinessException ex = assertThrows(BusinessException.class,
                () -> adminLoginService.login(req, "127.0.0.1"));
        assertEquals(ResultCode.ADMIN_LOGIN_FAILED, ex.getResultCode());
        verify(adminMapper).incrementLoginFailAndLock(eq(1L), anyInt(), any(LocalDateTime.class));
    }

    @Test
    @DisplayName("账号锁定 → ADMIN_LOCKED")
    void loginLocked() {
        Admin locked = activeAdmin();
        locked.setLockUntil(LocalDateTime.now().plusMinutes(20));
        when(adminMapper.selectOne(any(QueryWrapper.class))).thenReturn(locked);

        AdminLoginRequest req = new AdminLoginRequest();
        req.setUsername("admin");
        req.setPassword("admin123456");

        BusinessException ex = assertThrows(BusinessException.class,
                () -> adminLoginService.login(req, "127.0.0.1"));
        assertEquals(ResultCode.ADMIN_LOCKED, ex.getResultCode());
    }
}
