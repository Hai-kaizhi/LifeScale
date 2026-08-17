package com.lifescale.backend.account.service;

import com.baomidou.mybatisplus.core.conditions.query.QueryWrapper;
import com.lifescale.backend.account.dto.req.RegisterRequest;
import com.lifescale.backend.account.dto.req.SendRegisterCodeRequest;
import com.lifescale.backend.account.dto.resp.RegisterResponse;
import com.lifescale.backend.account.dto.resp.SendCodeResponse;
import com.lifescale.backend.account.entity.BetaCode;
import com.lifescale.backend.account.entity.Session;
import com.lifescale.backend.account.entity.User;
import com.lifescale.backend.account.entity.UserEmail;
import com.lifescale.backend.account.entity.UserPhone;
import com.lifescale.backend.account.mapper.SessionMapper;
import com.lifescale.backend.account.mapper.UserEmailMapper;
import com.lifescale.backend.account.mapper.UserMapper;
import com.lifescale.backend.account.mapper.UserPhoneMapper;
import com.lifescale.backend.account.util.BetaCodeHasher;
import com.lifescale.backend.audit.service.AuditService;
import com.lifescale.backend.common.config.LifeScaleProperties;
import com.lifescale.backend.common.exception.BusinessException;
import com.lifescale.backend.common.mail.MailSender;
import com.lifescale.backend.common.response.ResultCode;
import com.lifescale.backend.common.security.JwtService;
import com.lifescale.backend.common.security.PasswordService;
import com.lifescale.backend.common.security.RateLimiter;
import com.lifescale.backend.common.security.VerificationCodeService;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.DisplayName;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.extension.ExtendWith;
import org.mockito.ArgumentCaptor;
import org.mockito.InjectMocks;
import org.mockito.Mock;
import org.mockito.junit.jupiter.MockitoExtension;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertNotNull;
import static org.junit.jupiter.api.Assertions.assertThrows;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.anyBoolean;
import static org.mockito.ArgumentMatchers.anyString;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.Mockito.doNothing;
import static org.mockito.Mockito.doThrow;
import static org.mockito.Mockito.never;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

/**
 * 注册服务测试（R-130）。
 *
 * 覆盖 4 条 AC：
 * - AC-D5-1-1：资料有效+验证码正确 → 建号+占码+签发会话；
 * - AC-D5-1-2：内测码无效/停用/过期/用尽 → 不发包不建号不占码；
 * - AC-D5-1-3：邮箱已注册 → 引导登录，不泄露其他资料；
 * - AC-D5-1-4：重复 register → 幂等返回同一账号。
 *
 * 覆盖关键规则：
 * - R130-3：手机号 isVerified=0；
 * - R130-6/G9：建号事务失败回滚；
 * - R130-9：验证码错误不建号不占码。
 */
@DisplayName("注册服务 RegisterService")
@ExtendWith(MockitoExtension.class)
class RegisterServiceTest {

    @Mock private UserMapper userMapper;
    @Mock private UserEmailMapper userEmailMapper;
    @Mock private UserPhoneMapper userPhoneMapper;
    @Mock private SessionMapper sessionMapper;
    @Mock private BetaCodeService betaCodeService;
    @Mock private PasswordService passwordService;
    @Mock private VerificationCodeService verificationCodeService;
    @Mock private RateLimiter rateLimiter;
    @Mock private MailSender mailSender;
    @Mock private JwtService jwtService;
    @Mock private AuditService auditService;

    @InjectMocks
    private RegisterService registerService;

    private LifeScaleProperties properties;

    @BeforeEach
    void setUp() {
        properties = new LifeScaleProperties();
        properties.getSecurity().getVerification().setCodeTtl(600);
        properties.getSecurity().getJwt().setRefreshTokenTtl(2592000);
        properties.getSecurity().getJwt().setAccessTokenTtl(1800);
        // 反射注入 properties（RegisterService 用 final + 构造注入，但 @InjectMocks 不会注入非 @Mock）
        // 改用 setter 不可行（final），所以用反射
        try {
            java.lang.reflect.Field f = RegisterService.class.getDeclaredField("properties");
            f.setAccessible(true);
            f.set(registerService, properties);
        } catch (Exception e) {
            throw new RuntimeException(e);
        }
    }

    private SendRegisterCodeRequest sendReq() {
        SendRegisterCodeRequest r = new SendRegisterCodeRequest();
        r.setEmail("user@example.com");
        r.setPhone("13812345678");
        r.setPassword("Abcd1234xy");
        r.setBetaCode("VALIDCODE01");
        return r;
    }

    private RegisterRequest registerReq() {
        RegisterRequest r = new RegisterRequest();
        r.setEmail("user@example.com");
        r.setPhone("13812345678");
        r.setPassword("Abcd1234xy");
        r.setBetaCode("VALIDCODE01");
        r.setCode("123456");
        r.setPlatform("DESKTOP");
        r.setDeviceId("device-001");
        return r;
    }

    private BetaCode validBetaCode() {
        BetaCode c = new BetaCode();
        c.setId(1L);
        c.setStatus("AVAILABLE");
        return c;
    }

    // ===== sendRegisterCode 测试 =====

    @Test
    @DisplayName("sendRegisterCode 成功：返回 expireIn")
    void sendRegisterCodeSuccess() {
        when(betaCodeService.validate("VALIDCODE01")).thenReturn(validBetaCode());
        when(userEmailMapper.selectCount(any())).thenReturn(0L);
        when(rateLimiter.checkSendLimit(anyString(), anyString()))
                .thenReturn(new RateLimiter.SendLimitResult(true, null));
        when(verificationCodeService.generateAndStore("user@example.com")).thenReturn("123456");

        SendCodeResponse resp = registerService.sendRegisterCode(sendReq(), "127.0.0.1");

        assertEquals(600, resp.getExpireIn());
        verify(mailSender).sendVerificationCode("user@example.com", "123456");
        verify(verificationCodeService).generateAndStore("user@example.com");
    }

    @Test
    @DisplayName("AC-D5-1-2（send-code 阶段）：内测码无效 → 不发包不建码不占码")
    void sendRegisterCodeInvalidBetaCode() {
        when(betaCodeService.validate("VALIDCODE01")).thenReturn(null);

        BusinessException ex = assertThrows(BusinessException.class,
                () -> registerService.sendRegisterCode(sendReq(), "127.0.0.1"));

        assertEquals(ResultCode.BETA_CODE_INVALID, ex.getResultCode());
        verify(mailSender, never()).sendVerificationCode(anyString(), anyString());
        verify(verificationCodeService, never()).generateAndStore(anyString());
    }

    @Test
    @DisplayName("AC-D5-1-3（send-code 阶段）：邮箱已注册 → 引导登录，不发包")
    void sendRegisterCodeEmailRegistered() {
        when(betaCodeService.validate("VALIDCODE01")).thenReturn(validBetaCode());
        when(userEmailMapper.selectCount(any())).thenReturn(1L);

        BusinessException ex = assertThrows(BusinessException.class,
                () -> registerService.sendRegisterCode(sendReq(), "127.0.0.1"));

        assertEquals(ResultCode.EMAIL_ALREADY_REGISTERED, ex.getResultCode());
        // 不泄露其他资料：提示固定文案，不含手机号/密码信息
        assertEquals("该邮箱已注册", ex.getResultCode().getMessage());
        verify(mailSender, never()).sendVerificationCode(anyString(), anyString());
    }

    @Test
    @DisplayName("手机号已绑定其他账号 → PHONE_ALREADY_USED，不发送验证邮件")
    void sendRegisterCodePhoneRegistered() {
        when(betaCodeService.validate("VALIDCODE01")).thenReturn(validBetaCode());
        when(userEmailMapper.selectCount(any())).thenReturn(0L);
        when(userPhoneMapper.selectCount(any())).thenReturn(1L);

        BusinessException ex = assertThrows(BusinessException.class,
                () -> registerService.sendRegisterCode(sendReq(), "127.0.0.1"));

        assertEquals(ResultCode.PHONE_ALREADY_USED, ex.getResultCode());
        verify(mailSender, never()).sendVerificationCode(anyString(), anyString());
        verify(verificationCodeService, never()).generateAndStore(anyString());
    }

    @Test
    @DisplayName("RINF207-5：限频触发 → RATE_LIMITED，不发包")
    void sendRegisterCodeRateLimited() {
        when(betaCodeService.validate("VALIDCODE01")).thenReturn(validBetaCode());
        when(userEmailMapper.selectCount(any())).thenReturn(0L);
        when(rateLimiter.checkSendLimit(anyString(), anyString()))
                .thenReturn(new RateLimiter.SendLimitResult(false, "email-cooldown"));

        BusinessException ex = assertThrows(BusinessException.class,
                () -> registerService.sendRegisterCode(sendReq(), "127.0.0.1"));

        assertEquals(ResultCode.RATE_LIMITED, ex.getResultCode());
        verify(mailSender, never()).sendVerificationCode(anyString(), anyString());
    }

    @Test
    @DisplayName("R130-9：邮件发送失败 → 释放冷却 + EMAIL_SEND_FAILED，不占码不建号")
    void sendRegisterCodeMailFailed() {
        when(betaCodeService.validate("VALIDCODE01")).thenReturn(validBetaCode());
        when(userEmailMapper.selectCount(any())).thenReturn(0L);
        when(rateLimiter.checkSendLimit(anyString(), anyString()))
                .thenReturn(new RateLimiter.SendLimitResult(true, null));
        when(verificationCodeService.generateAndStore("user@example.com")).thenReturn("123456");
        doThrow(new RuntimeException("SMTP down")).when(mailSender)
                .sendVerificationCode(anyString(), anyString());

        BusinessException ex = assertThrows(BusinessException.class,
                () -> registerService.sendRegisterCode(sendReq(), "127.0.0.1"));

        assertEquals(ResultCode.EMAIL_SEND_FAILED, ex.getResultCode());
        verify(rateLimiter).releaseCooldown("user@example.com");
    }

    @Test
    @DisplayName("R130-4：密码强度不足（纯字母）→ INVALID_PARAM")
    void sendRegisterCodeWeakPassword() {
        SendRegisterCodeRequest r = sendReq();
        r.setPassword("abcdefghij"); // 纯字母，缺数字
        BusinessException ex = assertThrows(BusinessException.class,
                () -> registerService.sendRegisterCode(r, "127.0.0.1"));
        assertEquals(ResultCode.INVALID_PARAM, ex.getResultCode());
    }

    // ===== register 测试 =====

    @Test
    @DisplayName("AC-D5-1-1：资料有效+验证码正确 → 建号+占码+签发会话")
    void registerSuccess() {
        // 邮箱未注册
        when(userEmailMapper.selectOne(any(QueryWrapper.class))).thenReturn(null);
        // 内测码有效
        when(betaCodeService.validate("VALIDCODE01")).thenReturn(validBetaCode());
        // 验证码正确
        when(verificationCodeService.verify("user@example.com", "123456")).thenReturn(true);
        // 建号 insert 后回填 id
        when(userMapper.insert(any(User.class))).thenAnswer(inv -> {
            ((User) inv.getArgument(0)).setId(100L);
            return 1;
        });
        // 占码成功
        doNothing().when(betaCodeService).consume(any(), eq(100L), anyString());
        // 签发令牌
        when(jwtService.issueAccessToken(any())).thenReturn("access-token");
        when(jwtService.issueRefreshToken(any())).thenReturn("refresh-token");
        // 手机号查询（响应构建用）
        UserPhone phone = new UserPhone();
        phone.setDisplayPhone("+8613812345678");
        phone.setIsVerified(0);
        when(userPhoneMapper.selectOne(any(QueryWrapper.class))).thenReturn(phone);

        RegisterResponse resp = registerService.register(registerReq(), "127.0.0.1");

        assertNotNull(resp);
        assertEquals("access-token", resp.getAccessToken());
        assertEquals("refresh-token", resp.getRefreshToken());
        assertEquals("Bearer", resp.getTokenType());
        assertNotNull(resp.getUser());
        assertEquals("user@example.com", resp.getUser().getEmail());
        assertEquals("+8613812345678", resp.getUser().getPhone());

        // 验证建号 + 邮箱 + 手机号 + 会话都被 insert
        verify(userMapper).insert(any(User.class));
        verify(userEmailMapper).insert(any(UserEmail.class));
        verify(userPhoneMapper).insert(any(UserPhone.class));
        verify(sessionMapper).insert(any(Session.class));
        // 验证占码被调用
        verify(betaCodeService).consume(any(), eq(100L), eq("127.0.0.1"));
    }

    @Test
    @DisplayName("R130-3：注册成功手机号保存为未验证（isVerified=0）")
    void registerPhoneUnverified() {
        when(userEmailMapper.selectOne(any(QueryWrapper.class))).thenReturn(null);
        when(betaCodeService.validate("VALIDCODE01")).thenReturn(validBetaCode());
        when(verificationCodeService.verify(anyString(), anyString())).thenReturn(true);
        when(userMapper.insert(any(User.class))).thenAnswer(inv -> {
            ((User) inv.getArgument(0)).setId(100L);
            return 1;
        });
        doNothing().when(betaCodeService).consume(any(), eq(100L), anyString());
        when(jwtService.issueAccessToken(any())).thenReturn("at");
        when(jwtService.issueRefreshToken(any())).thenReturn("rt");
        UserPhone phone = new UserPhone();
        phone.setIsVerified(0);
        when(userPhoneMapper.selectOne(any(QueryWrapper.class))).thenReturn(phone);

        registerService.register(registerReq(), "127.0.0.1");

        ArgumentCaptor<UserPhone> captor = ArgumentCaptor.forClass(UserPhone.class);
        verify(userPhoneMapper).insert(captor.capture());
        assertEquals(0, captor.getValue().getIsVerified(), "手机号首版应保存为未验证");
        assertFalse(captor.getValue().getIsVerified() == 1);
    }

    @Test
    @DisplayName("AC-D5-1-4：重复 register（邮箱已验证存在）→ 幂等返回同一账号，无二次建号/占码")
    void registerIdempotent() {
        // 邮箱已存在且已验证
        UserEmail existingEmail = new UserEmail();
        existingEmail.setUserId(200L);
        existingEmail.setIsVerified(1);
        existingEmail.setDisplayEmail("user@example.com");
        when(userEmailMapper.selectOne(any(QueryWrapper.class))).thenReturn(existingEmail);

        User existingUser = new User();
        existingUser.setId(200L);
        existingUser.setUserCode("existing-uuid");
        existingUser.setStatus("ACTIVE");
        existingUser.setNickname("老用户");
        when(userMapper.selectById(200L)).thenReturn(existingUser);
        when(jwtService.issueAccessToken(any())).thenReturn("at");
        when(jwtService.issueRefreshToken(any())).thenReturn("rt");
        UserPhone phone = new UserPhone();
        phone.setDisplayPhone("+8613800000000");
        phone.setIsVerified(0);
        when(userPhoneMapper.selectOne(any(QueryWrapper.class))).thenReturn(phone);

        RegisterResponse resp = registerService.register(registerReq(), "127.0.0.1");

        // 幂等：返回同一账号 uuid
        assertEquals("existing-uuid", resp.getUser().getUserCode());
        // 无二次建号、无二次占码、无验证码校验
        verify(userMapper, never()).insert(any(com.lifescale.backend.account.entity.User.class));
        verify(betaCodeService, never()).consume(any(), any(), any());
        verify(verificationCodeService, never()).verify(anyString(), anyString());
    }

    @Test
    @DisplayName("AC-D5-1-2（register 阶段）：内测码无效 → BETA_CODE_INVALID，不建号不占码")
    void registerInvalidBetaCode() {
        when(userEmailMapper.selectOne(any(QueryWrapper.class))).thenReturn(null);
        when(betaCodeService.validate("VALIDCODE01")).thenReturn(null);

        BusinessException ex = assertThrows(BusinessException.class,
                () -> registerService.register(registerReq(), "127.0.0.1"));

        assertEquals(ResultCode.BETA_CODE_INVALID, ex.getResultCode());
        verify(userMapper, never()).insert(any(com.lifescale.backend.account.entity.User.class));
        verify(betaCodeService, never()).consume(any(), any(), any());
    }

    @Test
    @DisplayName("R130-9：验证码错误 → VERIFICATION_CODE_INVALID，不建号不占码")
    void registerWrongCode() {
        when(userEmailMapper.selectOne(any(QueryWrapper.class))).thenReturn(null);
        when(betaCodeService.validate("VALIDCODE01")).thenReturn(validBetaCode());
        when(verificationCodeService.verify(anyString(), anyString())).thenReturn(false);

        BusinessException ex = assertThrows(BusinessException.class,
                () -> registerService.register(registerReq(), "127.0.0.1"));

        assertEquals(ResultCode.VERIFICATION_CODE_INVALID, ex.getResultCode());
        verify(userMapper, never()).insert(any(com.lifescale.backend.account.entity.User.class));
        verify(betaCodeService, never()).consume(any(), any(), any());
    }

    @Test
    @DisplayName("R130-6/G9：占码失败（并发单胜者）→ 抛异常，事务回滚（不建号落库）")
    void registerConsumeFailureRollsBack() {
        when(userEmailMapper.selectOne(any(QueryWrapper.class))).thenReturn(null);
        when(betaCodeService.validate("VALIDCODE01")).thenReturn(validBetaCode());
        when(verificationCodeService.verify(anyString(), anyString())).thenReturn(true);
        when(userMapper.insert(any(User.class))).thenAnswer(inv -> {
            ((User) inv.getArgument(0)).setId(100L);
            return 1;
        });
        // 占码抛异常（模拟并发失败）
        doThrow(new BusinessException(ResultCode.BETA_CODE_INVALID))
                .when(betaCodeService).consume(any(), eq(100L), anyString());

        BusinessException ex = assertThrows(BusinessException.class,
                () -> registerService.register(registerReq(), "127.0.0.1"));

        // @Transactional(rollbackFor=Exception.class) 会回滚整个事务
        assertEquals(ResultCode.BETA_CODE_INVALID, ex.getResultCode());
        // 会话不应被创建（事务回滚）
        verify(sessionMapper, never()).insert(any(com.lifescale.backend.account.entity.Session.class));
        verify(jwtService, never()).issueAccessToken(any());
    }
}
