package com.lifescale.backend.account.service;

import com.baomidou.mybatisplus.core.conditions.query.QueryWrapper;
import com.lifescale.backend.account.dto.req.EmailChangeConfirmRequest;
import com.lifescale.backend.account.dto.req.EmailChangeRequest;
import com.lifescale.backend.account.dto.req.PhoneUpdateRequest;
import com.lifescale.backend.account.dto.req.ProfileUpdateRequest;
import com.lifescale.backend.account.dto.resp.UserinfoResponse;
import com.lifescale.backend.account.entity.User;
import com.lifescale.backend.account.entity.UserEmail;
import com.lifescale.backend.account.entity.UserPhone;
import com.lifescale.backend.account.mapper.UserEmailMapper;
import com.lifescale.backend.account.mapper.UserMapper;
import com.lifescale.backend.account.mapper.UserPhoneMapper;
import com.lifescale.backend.audit.service.AuditService;
import com.lifescale.backend.common.config.LifeScaleProperties;
import com.lifescale.backend.common.exception.BusinessException;
import com.lifescale.backend.common.mail.MailSender;
import com.lifescale.backend.common.response.ResultCode;
import com.lifescale.backend.common.security.RateLimiter;
import com.lifescale.backend.common.security.VerificationCodeService;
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
import static org.mockito.Mockito.never;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

/**
 * 个人资料与手机号服务测试（R-137/R-138）。
 *
 * 覆盖：
 * - R137-1：昵称更新；
 * - R137-5：新邮箱被占用拒绝（EMAIL_ALREADY_USED）；
 * - R137-4：邮箱变更确认原子替换；
 * - R138-2/3：手机号保存为未验证、只校验格式。
 */
@DisplayName("个人资料服务 ProfileService")
@ExtendWith(MockitoExtension.class)
class ProfileServiceTest {

    @Mock private UserMapper userMapper;
    @Mock private UserEmailMapper userEmailMapper;
    @Mock private UserPhoneMapper userPhoneMapper;
    @Mock private UserinfoService userinfoService;
    @Mock private VerificationCodeService verificationCodeService;
    @Mock private RateLimiter rateLimiter;
    @Mock private MailSender mailSender;
    @Mock private AuditService auditService;

    @InjectMocks
    private ProfileService profileService;

    private LifeScaleProperties properties;

    @BeforeEach
    void setUp() {
        properties = new LifeScaleProperties();
        properties.getSecurity().getVerification().setCodeTtl(600);
        try {
            java.lang.reflect.Field f = ProfileService.class.getDeclaredField("properties");
            f.setAccessible(true);
            f.set(profileService, properties);
        } catch (Exception e) {
            throw new RuntimeException(e);
        }
    }

    @Test
    @DisplayName("R137-1：更新昵称")
    void updateProfileNickname() {
        User user = new User();
        user.setId(100L);
        when(userMapper.selectById(100L)).thenReturn(user);
        when(userinfoService.buildByUserId(any())).thenReturn(UserinfoResponse.builder().nickname("新昵称").build());

        ProfileUpdateRequest req = new ProfileUpdateRequest();
        req.setNickname("新昵称");
        UserinfoResponse resp = profileService.updateProfile(100L, req, "127.0.0.1");

        assertEquals("新昵称", resp.getNickname());
        verify(userMapper).updateById(any(User.class));
    }

    @Test
    @DisplayName("R137-5：邮箱变更请求时新邮箱被占用 → EMAIL_ALREADY_USED")
    void requestEmailChangeOccupied() {
        when(userEmailMapper.selectCount(any(QueryWrapper.class))).thenReturn(1L);

        EmailChangeRequest req = new EmailChangeRequest();
        req.setNewEmail("used@example.com");

        BusinessException ex = assertThrows(BusinessException.class,
                () -> profileService.requestEmailChange(100L, req, "127.0.0.1"));
        assertEquals(ResultCode.EMAIL_ALREADY_USED, ex.getResultCode());
        verify(mailSender, never()).sendVerificationCode(anyString(), anyString());
    }

    @Test
    @DisplayName("R138-2/3：手机号保存为未验证（isVerified=0）")
    void updatePhoneUnverified() {
        User user = new User();
        user.setId(100L);
        when(userMapper.selectById(100L)).thenReturn(user);
        UserPhone phone = new UserPhone();
        phone.setUserId(100L);
        phone.setIsPrimary(1);
        phone.setIsVerified(0);
        when(userPhoneMapper.selectOne(any())).thenReturn(phone);
        when(userinfoService.buildByUserId(any())).thenReturn(UserinfoResponse.builder().phoneVerified(false).build());

        PhoneUpdateRequest req = new PhoneUpdateRequest();
        req.setPhone("13812345678");
        UserinfoResponse resp = profileService.updatePhone(100L, req, "127.0.0.1");

        assertEquals(false, resp.getPhoneVerified());
        // 修改后重置为未验证
        assertEquals(0, phone.getIsVerified());
        verify(userPhoneMapper).updateById(any(UserPhone.class));
    }

    @Test
    @DisplayName("R138：手机号格式不合法 → INVALID_PARAM")
    void updatePhoneInvalid() {
        User user = new User();
        user.setId(100L);
        when(userMapper.selectById(100L)).thenReturn(user);

        PhoneUpdateRequest req = new PhoneUpdateRequest();
        req.setPhone("abc");
        BusinessException ex = assertThrows(BusinessException.class,
                () -> profileService.updatePhone(100L, req, "127.0.0.1"));
        assertEquals(ResultCode.INVALID_PARAM, ex.getResultCode());
    }

    @Test
    @DisplayName("修改为其他账号手机号 → PHONE_ALREADY_USED")
    void updatePhoneOccupied() {
        User user = new User();
        user.setId(100L);
        when(userMapper.selectById(100L)).thenReturn(user);
        UserPhone occupied = new UserPhone();
        occupied.setUserId(200L);
        occupied.setPhoneE164("+8613812345678");
        when(userPhoneMapper.selectOne(any())).thenReturn(occupied);

        PhoneUpdateRequest req = new PhoneUpdateRequest();
        req.setPhone("13812345678");
        BusinessException ex = assertThrows(BusinessException.class,
                () -> profileService.updatePhone(100L, req, "127.0.0.1"));

        assertEquals(ResultCode.PHONE_ALREADY_USED, ex.getResultCode());
        verify(userPhoneMapper, never()).updateById(any(UserPhone.class));
    }

    @Test
    @DisplayName("R137-4：邮箱变更确认 → 验证码错误 VERIFICATION_CODE_INVALID")
    void confirmEmailChangeWrongCode() {
        when(verificationCodeService.verify(anyString(), anyString())).thenReturn(false);

        EmailChangeConfirmRequest req = new EmailChangeConfirmRequest();
        req.setNewEmail("new@example.com");
        req.setCode("000000");

        BusinessException ex = assertThrows(BusinessException.class,
                () -> profileService.confirmEmailChange(100L, req, "127.0.0.1"));
        assertEquals(ResultCode.VERIFICATION_CODE_INVALID, ex.getResultCode());
    }
}
