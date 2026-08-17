package com.lifescale.backend.account.service;

import com.baomidou.mybatisplus.core.conditions.query.QueryWrapper;
import com.lifescale.backend.account.dto.req.RegisterRequest;
import com.lifescale.backend.account.dto.req.SendRegisterCodeRequest;
import com.lifescale.backend.account.dto.resp.RegisterResponse;
import com.lifescale.backend.account.dto.resp.SendCodeResponse;
import com.lifescale.backend.account.dto.resp.UserinfoResponse;
import com.lifescale.backend.account.entity.BetaCode;
import com.lifescale.backend.account.entity.Session;
import com.lifescale.backend.account.entity.User;
import com.lifescale.backend.account.entity.UserEmail;
import com.lifescale.backend.account.entity.UserPhone;
import com.lifescale.backend.account.mapper.SessionMapper;
import com.lifescale.backend.account.mapper.UserEmailMapper;
import com.lifescale.backend.account.mapper.UserMapper;
import com.lifescale.backend.account.mapper.UserPhoneMapper;
import com.lifescale.backend.account.util.EmailNormalizer;
import com.lifescale.backend.account.util.PasswordPolicy;
import com.lifescale.backend.account.util.PhoneNormalizer;
import com.lifescale.backend.account.util.UserCodeGenerator;
import com.lifescale.backend.audit.service.AuditEventType;
import com.lifescale.backend.audit.service.AuditService;
import com.lifescale.backend.common.config.LifeScaleProperties;
import com.lifescale.backend.common.exception.BusinessException;
import com.lifescale.backend.common.mail.MailSender;
import com.lifescale.backend.common.response.ResultCode;
import com.lifescale.backend.common.security.JwtService;
import com.lifescale.backend.common.security.JwtTokenPayload;
import com.lifescale.backend.common.security.PasswordService;
import com.lifescale.backend.common.security.RateLimiter;
import com.lifescale.backend.common.security.VerificationCodeService;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.time.LocalDateTime;
import java.util.HexFormat;
import java.util.UUID;

/**
 * 邮箱验证注册服务（R-130 邮箱验证注册）。
 *
 * 编排两步注册流程，落地 R130-1~R130-11：
 * - sendRegisterCode：资料校验 → 内测码校验 → 邮箱唯一 → 限频 → 发码（前置终止不产生副作用）；
 * - register：幂等检查 → 内测码校验 → 验证码校验 → 原子建号+占码（同事务）→ 签发会话。
 *
 * 关键安全约束：
 * - R130-9：内测码无效/验证失败/邮件发送失败均不占码不建号；
 * - R130-6/G9：建号与占码同 @Transactional 事务，失败整体回滚；
 * - R130-7/G10：重复提交同一已成功验证凭据幂等返回同一账号；
 * - R130-8/G11：邮箱已注册引导登录，不泄露其他资料。
 */
@Slf4j
@Service
@RequiredArgsConstructor
public class RegisterService {

    private static final String USER_STATUS_ACTIVE = "ACTIVE";
    private static final String SESSION_STATUS_ACTIVE = "ACTIVE";
    private static final String DEFAULT_NICKNAME = "LifeScale用户";

    private final UserMapper userMapper;
    private final UserEmailMapper userEmailMapper;
    private final UserPhoneMapper userPhoneMapper;
    private final SessionMapper sessionMapper;
    private final BetaCodeService betaCodeService;
    private final PasswordService passwordService;
    private final VerificationCodeService verificationCodeService;
    private final RateLimiter rateLimiter;
    private final MailSender mailSender;
    private final JwtService jwtService;
    private final AuditService auditService;
    private final LifeScaleProperties properties;

    /**
     * 第一步：发送注册验证码（R-130 流程步骤 1-6）。
     *
     * 前置终止原则（R131-2 / R130-9）：任一校验失败均不产生副作用（不发包、不建号、不占码）。
     */
    public SendCodeResponse sendRegisterCode(SendRegisterCodeRequest req, String clientIp) {
        String normalizedEmail = normalizeAndValidateProfile(req.getEmail(), req.getPhone(), req.getPassword());

        // 2. 校验内测码有效性（R131-1/R131-2：无效则前置终止）
        BetaCode betaCode = betaCodeService.validate(req.getBetaCode());
        if (betaCode == null) {
            auditService.record(AuditEventType.EMAIL_SEND, null, normalizedEmail, clientIp, false, "beta-code-invalid");
            throw new BusinessException(ResultCode.BETA_CODE_INVALID);
        }

        // 3. 校验邮箱唯一（R130-8：已注册引导登录，不泄露其他资料）
        if (isEmailRegistered(normalizedEmail)) {
            auditService.record(AuditEventType.EMAIL_SEND, null, normalizedEmail, clientIp, false, "email-registered");
            throw new BusinessException(ResultCode.EMAIL_ALREADY_REGISTERED);
        }
        if (isPhoneRegistered(req.getPhone())) {
            auditService.record(AuditEventType.EMAIL_SEND, null, normalizedEmail, clientIp, false, "phone-registered");
            throw new BusinessException(ResultCode.PHONE_ALREADY_USED);
        }

        // 4. 限频校验（RINF207-5）
        RateLimiter.SendLimitResult limitResult = rateLimiter.checkSendLimit(normalizedEmail, clientIp);
        if (!limitResult.permitted()) {
            auditService.record(AuditEventType.EMAIL_SEND, null, normalizedEmail, clientIp, false, "rate-limited:" + limitResult.reason());
            throw new BusinessException(ResultCode.RATE_LIMITED);
        }

        // 5. 生成验证码（存 Redis 哈希，不落库明文）
        String code = verificationCodeService.generateAndStore(normalizedEmail);

        // 6. 发送邮件（失败回退冷却，不占码不建号）
        try {
            mailSender.sendVerificationCode(req.getEmail(), code);
        } catch (Exception e) {
            rateLimiter.releaseCooldown(normalizedEmail);
            auditService.record(AuditEventType.EMAIL_SEND, null, normalizedEmail, clientIp, false, "send-failed");
            throw new BusinessException(ResultCode.EMAIL_SEND_FAILED);
        }

        auditService.record(AuditEventType.EMAIL_SEND, null, normalizedEmail, clientIp, true, "code-sent");
        return new SendCodeResponse(properties.getSecurity().getVerification().getCodeTtl());
    }

    /**
     * 第二步：邮箱验证注册（R-130 流程步骤 7-10）。
     *
     * ⭐ 原子事务（R130-6/G9）+ 幂等（R130-7/G10）。
     */
    @Transactional(rollbackFor = Exception.class)
    public RegisterResponse register(RegisterRequest req, String clientIp) {
        String normalizedEmail = normalizeAndValidateProfile(req.getEmail(), req.getPhone(), req.getPassword());

        // 1. 幂等前置检查（R130-7/AC-D5-1-4）：邮箱已注册且已验证 → 直接返回同一账号（签发新会话）
        UserEmail existingEmail = userEmailMapper.selectOne(
                new QueryWrapper<UserEmail>().eq("normalized_email", normalizedEmail));
        if (existingEmail != null && Integer.valueOf(1).equals(existingEmail.getIsVerified())) {
            log.info("注册幂等命中(邮箱已验证) userId={} email={}", existingEmail.getUserId(), maskEmail(normalizedEmail));
            User existingUser = userMapper.selectById(existingEmail.getUserId());
            auditService.record(AuditEventType.REGISTER, existingUser.getId(), normalizedEmail, clientIp, true, "idempotent-retry");
            return issueSession(existingUser, existingEmail, req.getPlatform(), req.getDeviceId(), clientIp);
        }
        if (isPhoneRegistered(req.getPhone())) {
            auditService.record(AuditEventType.REGISTER, null, normalizedEmail, clientIp, false, "phone-registered");
            throw new BusinessException(ResultCode.PHONE_ALREADY_USED);
        }

        // 2. 校验内测码有效性（R131-1）
        BetaCode betaCode = betaCodeService.validate(req.getBetaCode());
        if (betaCode == null) {
            auditService.record(AuditEventType.REGISTER, null, normalizedEmail, clientIp, false, "beta-code-invalid");
            throw new BusinessException(ResultCode.BETA_CODE_INVALID);
        }

        // 3. 校验验证码（RINF207-4：一次性 + 失败累加）
        boolean codeOk = verificationCodeService.verify(normalizedEmail, req.getCode());
        if (!codeOk) {
            auditService.record(AuditEventType.REGISTER, null, normalizedEmail, clientIp, false, "code-invalid");
            throw new BusinessException(ResultCode.VERIFICATION_CODE_INVALID);
        }

        // 4. 同一事务内原子建号 + 占码（R130-6/G9）
        User user = createUser(normalizedEmail, req.getEmail(), req.getPhone(), req.getPassword());
        UserEmail userEmail = createUserEmail(user.getId(), normalizedEmail, req.getEmail());
        UserPhone userPhone = createUserPhone(user.getId(), req.getPhone());
        // 占码（条件 UPDATE + 占用记录，失败抛异常触发事务回滚）
        betaCodeService.consume(betaCode, user.getId(), clientIp);

        // 5. 事务成功后：创建会话记录 + 签发令牌（R130-10 建号即进入登录态）
        auditService.record(AuditEventType.REGISTER, user.getId(), normalizedEmail, clientIp, true, "register-success");
        return issueSession(user, userEmail, req.getPlatform(), req.getDeviceId(), clientIp);
    }

    // ===== 内部方法 =====

    /**
     * 资料规范化与校验（R130-1/R130-4）。
     *
     * @return 规范化后的邮箱
     */
    private String normalizeAndValidateProfile(String email, String phone, String password) {
        if (!EmailNormalizer.isValid(email)) {
            throw new BusinessException(ResultCode.INVALID_PARAM, "邮箱格式不正确");
        }
        if (!PhoneNormalizer.isValid(phone)) {
            throw new BusinessException(ResultCode.INVALID_PARAM, "手机号格式不正确");
        }
        if (!PasswordPolicy.isValid(password)) {
            throw new BusinessException(ResultCode.INVALID_PARAM, "密码需 8-20 字符且含字母和数字");
        }
        return EmailNormalizer.normalize(email);
    }

    private boolean isEmailRegistered(String normalizedEmail) {
        Long count = userEmailMapper.selectCount(
                new QueryWrapper<UserEmail>().eq("normalized_email", normalizedEmail));
        return count != null && count > 0;
    }

    private boolean isPhoneRegistered(String rawPhone) {
        Long count = userPhoneMapper.selectCount(
                new QueryWrapper<UserPhone>().eq("phone_e164", PhoneNormalizer.toE164(rawPhone)));
        return count != null && count > 0;
    }

    private User createUser(String normalizedEmail, String displayEmail, String phone, String password) {
        User user = new User();
        user.setUserCode(generateUniqueUserCode());
        user.setStatus(USER_STATUS_ACTIVE);
        user.setNickname(DEFAULT_NICKNAME);
        user.setPasswordHash(passwordService.encode(password));
        user.setPasswordModifiedAt(LocalDateTime.now());
        user.setLoginFailCount(0);
        userMapper.insert(user);
        return user;
    }

    /**
     * 生成不重复的对外用户码（8 位纯字母数字）。
     *
     * 先生成再查重，配合数据库 uk_user_code 唯一索引兜底；极端冲突时重试，最多 5 次。
     * SecureRandom 本身线程安全，并发下冲突概率极低（约 1/10¹³）。
     */
    private String generateUniqueUserCode() {
        for (int i = 0; i < 5; i++) {
            String code = UserCodeGenerator.generate();
            Long count = userMapper.selectCount(new QueryWrapper<User>().eq("user_code", code));
            if (count == null || count == 0) {
                return code;
            }
            log.warn("用户码冲突，重试 code={} attempt={}", code, i + 1);
        }
        throw new BusinessException(ResultCode.INTERNAL_ERROR, "用户码生成失败，请重试");
    }

    private UserEmail createUserEmail(Long userId, String normalizedEmail, String displayEmail) {
        UserEmail userEmail = new UserEmail();
        userEmail.setUserId(userId);
        userEmail.setNormalizedEmail(normalizedEmail);
        userEmail.setDisplayEmail(displayEmail.trim());
        userEmail.setIsVerified(1);
        userEmail.setVerifiedAt(LocalDateTime.now());
        userEmail.setIsPrimary(1);
        userEmailMapper.insert(userEmail);
        return userEmail;
    }

    /**
     * 创建手机号记录：短信归属暂未验证，但号码立即可作为密码登录别名。
     */
    private UserPhone createUserPhone(Long userId, String rawPhone) {
        UserPhone userPhone = new UserPhone();
        userPhone.setUserId(userId);
        userPhone.setPhoneE164(PhoneNormalizer.toE164(rawPhone));
        userPhone.setDisplayPhone(PhoneNormalizer.toDisplay(PhoneNormalizer.toE164(rawPhone)));
        userPhone.setIsVerified(0);
        userPhone.setIsPrimary(1);
        userPhoneMapper.insert(userPhone);
        return userPhone;
    }

    /**
     * 创建会话记录 + 签发访问/刷新令牌（R130-10）。
     *
     * @param user     用户
     * @param email    用户邮箱（取展示值用于响应）
     * @param platform 客户端平台
     * @param deviceId 设备标识
     */
    private RegisterResponse issueSession(User user, UserEmail email, String platform, String deviceId, String clientIp) {
        String jti = UUID.randomUUID().toString();

        JwtTokenPayload payload = JwtTokenPayload.builder()
                .jti(jti)
                .subject(user.getUserCode())
                .userId(user.getId())
                .platform(platform)
                .deviceId(deviceId)
                .build();

        String accessToken = jwtService.issueAccessToken(payload);
        String refreshToken = jwtService.issueRefreshToken(payload);

        // 会话记录：refreshToken 存哈希不存原文
        Session session = new Session();
        session.setUserId(user.getId());
        session.setJti(jti);
        session.setRefreshTokenHash(sha256Hex(refreshToken));
        session.setDeviceId(deviceId);
        session.setPlatform(platform);
        session.setClientIp(clientIp);
        session.setStatus(SESSION_STATUS_ACTIVE);
        session.setGmtActive(LocalDateTime.now());
        session.setGmtExpire(LocalDateTime.now().plusSeconds(properties.getSecurity().getJwt().getRefreshTokenTtl()));
        sessionMapper.insert(session);

        return RegisterResponse.builder()
                .accessToken(accessToken)
                .refreshToken(refreshToken)
                .refreshTokenTtl(properties.getSecurity().getJwt().getRefreshTokenTtl())
                .tokenType("Bearer")
                .user(buildUserinfo(user, email))
                .build();
    }

    private UserinfoResponse buildUserinfo(User user, UserEmail email) {
        // 查手机号（首版未验证，需要展示）
        UserPhone phone = userPhoneMapper.selectOne(
                new QueryWrapper<UserPhone>().eq("user_id", user.getId()).eq("is_primary", 1));
        return UserinfoResponse.builder()
                .userCode(user.getUserCode())
                .email(email.getDisplayEmail())
                .phone(phone != null ? phone.getDisplayPhone() : null)
                .phoneVerified(phone != null && Integer.valueOf(1).equals(phone.getIsVerified()))
                .nickname(user.getNickname())
                .status(user.getStatus())
                .build();
    }

    private static String sha256Hex(String input) {
        try {
            MessageDigest digest = MessageDigest.getInstance("SHA-256");
            return HexFormat.of().formatHex(digest.digest(input.getBytes(StandardCharsets.UTF_8)));
        } catch (Exception e) {
            throw new IllegalStateException("SHA-256 不可用", e);
        }
    }

    private static String maskEmail(String email) {
        if (email == null) {
            return "null";
        }
        int at = email.indexOf('@');
        if (at <= 1) {
            return email;
        }
        return email.charAt(0) + "***" + email.substring(at);
    }
}
