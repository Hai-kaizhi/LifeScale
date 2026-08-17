package com.lifescale.backend.admin.service;

import com.lifescale.backend.account.entity.User;
import com.lifescale.backend.account.mapper.UserEmailMapper;
import com.lifescale.backend.account.mapper.UserMapper;
import com.lifescale.backend.account.mapper.UserPhoneMapper;
import com.lifescale.backend.account.service.SessionService;
import com.lifescale.backend.admin.dto.resp.AdminUserSummary;
import com.lifescale.backend.common.exception.BusinessException;
import com.lifescale.backend.common.response.ResultCode;
import com.lifescale.backend.sync.service.SyncVaultService;
import com.lifescale.backend.sync.service.SyncDeviceStateService;
import com.lifescale.backend.sync.entity.SyncDeviceState;
import org.junit.jupiter.api.DisplayName;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.extension.ExtendWith;
import org.mockito.InjectMocks;
import org.mockito.Mock;
import org.mockito.junit.jupiter.MockitoExtension;

import java.util.List;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertThrows;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.anyInt;
import static org.mockito.ArgumentMatchers.anyLong;
import static org.mockito.ArgumentMatchers.anyString;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.Mockito.never;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

/**
 * 中台用户管理服务测试（R-141）。
 *
 * 覆盖：
 * - R141-3：禁用立即撤销会话（CAS ACTIVE→DISABLED，调 sessionService.revokeOthersExcept）；
 * - R141-4：启用（CAS DISABLED→ACTIVE，不恢复旧会话）；
 * - R141-6：并发版本校验（CAS 返回 0 → CONFLICT_STATE）；
 * - R141-2：查询返回摘要（无正文入口字段）。
 */
@DisplayName("中台用户管理 AdminUserService")
@ExtendWith(MockitoExtension.class)
class AdminUserServiceTest {

    @Mock private UserMapper userMapper;
    @Mock private UserEmailMapper userEmailMapper;
    @Mock private UserPhoneMapper userPhoneMapper;
    @Mock private SessionService sessionService;
    @Mock private AdminAuditRecorder adminAuditRecorder;
    @Mock private SyncVaultService vaultService;
    @Mock private SyncDeviceStateService deviceStateService;

    @InjectMocks
    private AdminUserService adminUserService;

    private User activeUser() {
        User u = new User();
        u.setId(100L);
        u.setUserCode("uuid-100");
        u.setStatus("ACTIVE");
        u.setNickname("用户");
        return u;
    }

    @Test
    @DisplayName("R141-3：禁用 → CAS ACTIVE→DISABLED + 撤销该用户全部会话")
    void disableUserRevokesSessions() {
        when(userMapper.selectById(100L)).thenReturn(activeUser());
        when(userMapper.casUpdateStatus(eq(100L), eq("DISABLED"), eq("ACTIVE"), anyInt())).thenReturn(1);

        adminUserService.disableUser(1L, 100L, "违规", "127.0.0.1");

        verify(userMapper).casUpdateStatus(eq(100L), eq("DISABLED"), eq("ACTIVE"), eq(0));
        verify(sessionService).revokeOthersExcept(eq(100L), anyString(), anyString(), anyString());
    }

    @Test
    @DisplayName("R141-6：并发状态已变 → CAS 返回 0 → CONFLICT_STATE")
    void disableConcurrentConflict() {
        when(userMapper.selectById(100L)).thenReturn(activeUser());
        when(userMapper.casUpdateStatus(anyLong(), anyString(), anyString(), anyInt())).thenReturn(0);

        BusinessException ex = assertThrows(BusinessException.class,
                () -> adminUserService.disableUser(1L, 100L, "违规", "127.0.0.1"));
        assertEquals(ResultCode.CONFLICT_STATE, ex.getResultCode());
        verify(sessionService, never()).revokeOthersExcept(anyLong(), anyString(), anyString(), anyString());
    }

    @Test
    @DisplayName("R141-4：启用 → CAS DISABLED→ACTIVE")
    void enableUser() {
        User disabled = activeUser();
        disabled.setStatus("DISABLED");
        when(userMapper.selectById(100L)).thenReturn(disabled);
        when(userMapper.casUpdateStatus(eq(100L), eq("ACTIVE"), eq("DISABLED"), anyInt())).thenReturn(1);

        adminUserService.enableUser(1L, 100L, "申诉", "127.0.0.1");

        verify(userMapper).casUpdateStatus(eq(100L), eq("ACTIVE"), eq("DISABLED"), eq(1));
    }

    @Test
    @DisplayName("R141-5：解锁 LOCKED 账号")
    void unlockUser() {
        User locked = activeUser();
        locked.setStatus("LOCKED");
        when(userMapper.selectById(100L)).thenReturn(locked);
        when(userMapper.unlockUser(100L)).thenReturn(1);

        adminUserService.unlockUser(1L, 100L, "误锁", "127.0.0.1");

        verify(userMapper).unlockUser(100L);
    }

    @Test
    @DisplayName("用户不存在 → USER_NOT_FOUND")
    void userNotFound() {
        when(userMapper.selectById(999L)).thenReturn(null);
        BusinessException ex = assertThrows(BusinessException.class,
                () -> adminUserService.disableUser(1L, 999L, "x", "127.0.0.1"));
        assertEquals(ResultCode.USER_NOT_FOUND, ex.getResultCode());
    }

    @Test
    @DisplayName("R141-2：查询返回摘要（按用户码）")
    void searchByUserCode() {
        when(userMapper.selectOne(any())).thenReturn(activeUser());

        List<AdminUserSummary> result = adminUserService.searchUsers("uuid-100", null, null);
        assertEquals(1, result.size());
        assertEquals("uuid-100", result.get(0).getUserCode());
    }

    @Test
    @DisplayName("详情按需返回设备开关，不把设备明细塞入列表")
    void detailIncludesSyncDevices() {
        when(userMapper.selectById(100L)).thenReturn(activeUser());
        when(vaultService.findByUserId(100L)).thenReturn(null);
        when(vaultService.accountState(null)).thenReturn("NEVER_ENABLED");
        when(vaultService.effectiveQuotaLimitOrDefault(null)).thenReturn(1024L);
        SyncDeviceState desktop = new SyncDeviceState();
        desktop.setDeviceId("desktop-1");
        desktop.setPlatform("DESKTOP");
        desktop.setEnabled(true);
        SyncDeviceState phone = new SyncDeviceState();
        phone.setDeviceId("phone-1");
        phone.setPlatform("ANDROID");
        phone.setEnabled(false);
        when(deviceStateService.findByUserId(100L)).thenReturn(List.of(desktop, phone));

        var detail = adminUserService.getUserDetail(100L);

        assertEquals(2, detail.getSyncDevices().size());
        assertEquals(1L, detail.getUser().getSyncEnabledDeviceCount());
        assertEquals("desktop-1", detail.getSyncDevices().get(0).getDeviceId());
    }
}
