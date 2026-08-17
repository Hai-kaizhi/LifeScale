package com.lifescale.backend.account.service;

import com.lifescale.backend.account.dto.req.PasswordChangeRequest;
import com.lifescale.backend.account.entity.User;
import com.lifescale.backend.account.mapper.UserMapper;
import com.lifescale.backend.audit.service.AuditService;
import com.lifescale.backend.common.exception.BusinessException;
import com.lifescale.backend.common.response.ResultCode;
import com.lifescale.backend.common.security.PasswordService;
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
 * 修改密码服务测试（R-136）。
 *
 * 覆盖：
 * - R136-1：原密码错误 → OLD_PASSWORD_WRONG，不改密码（不计入登录失败）；
 * - R136-2：新密码与当前相同 → PASSWORD_SAME_AS_CURRENT；
 * - R136-3：成功后撤销除当前设备外全部会话；
 * - R136-5：新密码强度不足 → INVALID_PARAM。
 */
@DisplayName("修改密码服务 PasswordChangeService")
@ExtendWith(MockitoExtension.class)
class PasswordChangeServiceTest {

    @Mock private UserMapper userMapper;
    @Mock private PasswordService passwordService;
    @Mock private SessionService sessionService;
    @Mock private AuditService auditService;

    @InjectMocks
    private PasswordChangeService passwordChangeService;

    private PasswordChangeRequest req(String oldP, String newP) {
        PasswordChangeRequest r = new PasswordChangeRequest();
        r.setOldPassword(oldP);
        r.setNewPassword(newP);
        return r;
    }

    private User user() {
        User u = new User();
        u.setId(100L);
        u.setPasswordHash("$2a$10$cur");
        return u;
    }

    @Test
    @DisplayName("R136-1：原密码错误 → OLD_PASSWORD_WRONG，不改密码")
    void changeOldPasswordWrong() {
        when(userMapper.selectById(100L)).thenReturn(user());
        when(passwordService.matches("WrongOld12", "$2a$10$cur")).thenReturn(false);

        BusinessException ex = assertThrows(BusinessException.class,
                () -> passwordChangeService.changePassword(100L, "jti-1", req("WrongOld12", "NewPass1234"), "127.0.0.1"));

        assertEquals(ResultCode.OLD_PASSWORD_WRONG, ex.getResultCode());
        verify(userMapper, never()).updatePassword(any(), anyString(), any());
        verify(sessionService, never()).revokeOthersExcept(any(), any(), any(), any());
    }

    @Test
    @DisplayName("R136-2：新密码与当前相同 → PASSWORD_SAME_AS_CURRENT")
    void changeNewSameAsCurrent() {
        when(userMapper.selectById(100L)).thenReturn(user());
        when(passwordService.matches("CurrentPass12", "$2a$10$cur")).thenReturn(true); // 原密码正确
        when(passwordService.matches("CurrentPass12", "$2a$10$cur")).thenReturn(true); // 新=当前

        BusinessException ex = assertThrows(BusinessException.class,
                () -> passwordChangeService.changePassword(100L, "jti-1", req("CurrentPass12", "CurrentPass12"), "127.0.0.1"));

        assertEquals(ResultCode.PASSWORD_SAME_AS_CURRENT, ex.getResultCode());
        verify(userMapper, never()).updatePassword(any(), anyString(), any());
    }

    @Test
    @DisplayName("R136-3：成功 → 更新密码 + 撤销除当前会话外全部会话")
    void changeSuccessRevokesOthers() {
        when(userMapper.selectById(100L)).thenReturn(user());
        when(passwordService.matches("CurrentPass12", "$2a$10$cur")).thenReturn(true);
        when(passwordService.matches("NewPass1234", "$2a$10$cur")).thenReturn(false);
        when(passwordService.encode("NewPass1234")).thenReturn("$2a$10$new");

        passwordChangeService.changePassword(100L, "jti-current", req("CurrentPass12", "NewPass1234"), "127.0.0.1");

        verify(userMapper).updatePassword(eq(100L), eq("$2a$10$new"), any());
        verify(sessionService).revokeOthersExcept(eq(100L), eq("jti-current"), eq("password-change"), eq("127.0.0.1"));
    }

    @Test
    @DisplayName("R136-5：新密码强度不足 → INVALID_PARAM")
    void changeNewPasswordWeak() {
        when(userMapper.selectById(100L)).thenReturn(user());
        when(passwordService.matches("CurrentPass12", "$2a$10$cur")).thenReturn(true);

        BusinessException ex = assertThrows(BusinessException.class,
                () -> passwordChangeService.changePassword(100L, "jti-1", req("CurrentPass12", "weak"), "127.0.0.1"));

        assertEquals(ResultCode.INVALID_PARAM, ex.getResultCode());
        verify(userMapper, never()).updatePassword(any(), anyString(), any());
    }
}
