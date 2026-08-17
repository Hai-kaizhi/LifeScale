package com.lifescale.backend.account.service;

import com.baomidou.mybatisplus.core.conditions.query.QueryWrapper;
import com.lifescale.backend.account.dto.req.LoginRequest;
import com.lifescale.backend.account.dto.resp.LoginResponse;
import com.lifescale.backend.account.dto.resp.UserinfoResponse;
import com.lifescale.backend.account.entity.User;
import com.lifescale.backend.account.entity.UserEmail;
import com.lifescale.backend.account.entity.UserPhone;
import com.lifescale.backend.account.mapper.UserEmailMapper;
import com.lifescale.backend.account.mapper.UserMapper;
import com.lifescale.backend.account.mapper.UserPhoneMapper;
import com.lifescale.backend.account.util.EmailNormalizer;
import com.lifescale.backend.account.util.PhoneNormalizer;
import com.lifescale.backend.audit.service.AuditEventType;
import com.lifescale.backend.audit.service.AuditService;
import com.lifescale.backend.common.exception.BusinessException;
import com.lifescale.backend.common.response.ResultCode;
import com.lifescale.backend.common.security.PasswordService;
import com.lifescale.backend.common.security.RateLimiter;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.stereotype.Service;

import java.time.LocalDateTime;

/**
 * 邮箱或手机号 + 密码登录服务（R-132）。
 *
 * 规则落地：
 * - 已验证邮箱与已绑定手机号都可作为密码登录标识；
 * - 手机号的 phoneVerified 只表示短信归属验证状态，不影响密码登录；
 * - 账号不存在/邮箱未验证/密码错误统一提示"账号或密码错误"，不泄露账号存在性；
 * - R132-4：连续 5 次失败锁定 15 分钟（lockUntil + status=LOCKED）；
 * - R132-5：禁用账号登录被拒并提示"账号已禁用"；锁定账号提示剩余时间；
 * - R132-6：成功登录清零失败计数；
 * - R132-7：桌面/Android 独立签发会话不互挤；
 * - R132-10：登录写审计；
 * - R132-11：本地能力与账号解耦（前端层，后端只返回失败码）。
 */
@Slf4j
@Service
@RequiredArgsConstructor
public class LoginService {

    /** 连续登录失败锁定阈值（账号模块 §3：5 次锁定 15 分钟） */
    private static final int LOGIN_FAIL_LOCK_THRESHOLD = 5;
    private static final int LOCK_MINUTES = 15;

    private final UserMapper userMapper;
    private final UserEmailMapper userEmailMapper;
    private final UserPhoneMapper userPhoneMapper;
    private final PasswordService passwordService;
    private final RateLimiter rateLimiter;
    private final SessionService sessionService;
    private final UserinfoService userinfoService;
    private final AuditService auditService;

    /**
     * 邮箱或手机号密码登录，成功签发独立会话。
     */
    public LoginResponse login(LoginRequest req, String clientIp) {
        ResolvedIdentity identity = resolveIdentity(req.getIdentifier());
        if (identity.userId() == null) {
            recordFailure(null, identity.rateKey(), identity.auditEmail(), clientIp,
                    identity.method() + "-not-found-or-unverified");
            throw unauthorized();
        }

        User user = userMapper.selectById(identity.userId());
        if (user == null) {
            recordFailure(null, identity.rateKey(), identity.auditEmail(), clientIp, "user-missing");
            throw unauthorized();
        }

        // R132-5：账号状态前置校验
        if (SessionService.STATUS_DISABLED.equals(user.getStatus())) {
            auditService.record(AuditEventType.LOGIN, user.getId(), identity.auditEmail(), clientIp, false,
                    identity.method() + "-account-disabled");
            throw new BusinessException(ResultCode.ACCOUNT_DISABLED);
        }
        // 临时锁定
        if (SessionService.STATUS_LOCKED.equals(user.getStatus()) || isWithinLock(user)) {
            auditService.record(AuditEventType.LOGIN, user.getId(), identity.auditEmail(), clientIp, false,
                    identity.method() + "-account-locked");
            throw new BusinessException(ResultCode.LOGIN_LOCKED);
        }

        // 密码校验
        boolean passwordOk = passwordService.matches(req.getPassword(), user.getPasswordHash());
        if (!passwordOk) {
            recordFailure(user.getId(), identity.rateKey(), identity.auditEmail(), clientIp,
                    identity.method() + "-password-wrong");
            throw unauthorized();
        }

        // R132-6：成功登录清零失败计数并恢复状态
        userMapper.resetLoginFailAndUnlock(user.getId());
        rateLimiter.resetLoginAttempt(identity.rateKey());

        // R132-7/R132-8：签发独立会话（双端不互挤）
        SessionService.IssuedSession issued = sessionService.issue(user, req.getPlatform(), req.getDeviceId(), clientIp);
        auditService.record(AuditEventType.LOGIN, user.getId(), identity.auditEmail(), clientIp, true,
                "login-success method=" + identity.method() + " jti=" + issued.getJti());

        // 重新查用户（状态可能因 resetLoginFailAndUnlock 改变），构建资料
        User refreshed = userMapper.selectById(user.getId());
        UserinfoResponse userinfo = userinfoService.buildByUserId(refreshed);

        return LoginResponse.builder()
                .accessToken(issued.getAccessToken())
                .refreshToken(issued.getRefreshToken())
                .refreshTokenTtl(issued.getRefreshTokenTtl())
                .tokenType("Bearer")
                .user(userinfo)
                .build();
    }

    /**
     * 记录一次登录失败：DB 失败计数+1，达阈值锁定；同时累加 Redis 计数。
     */
    private void recordFailure(Long userId, String rateKey, String auditEmail, String clientIp, String detail) {
        rateLimiter.incrementLoginAttempt(rateKey);
        if (userId != null) {
            // CAS 自增；达到阈值的那一次会写入 lockUntil + status=LOCKED
            userMapper.incrementLoginFailAndLock(userId, LOGIN_FAIL_LOCK_THRESHOLD,
                    LocalDateTime.now().plusMinutes(LOCK_MINUTES));
            // 检查是否触发了锁定，写 LOCK 审计
            User latest = userMapper.selectById(userId);
            if (latest != null && SessionService.STATUS_LOCKED.equals(latest.getStatus())) {
                auditService.record(AuditEventType.LOCK, userId, auditEmail, clientIp, true,
                        "login-fail-reached-" + LOGIN_FAIL_LOCK_THRESHOLD);
            }
        }
        auditService.record(AuditEventType.LOGIN, userId, auditEmail, clientIp, false, detail);
    }

    private boolean isWithinLock(User user) {
        return user.getLockUntil() != null && user.getLockUntil().isAfter(LocalDateTime.now());
    }

    private ResolvedIdentity resolveIdentity(String raw) {
        String value = raw == null ? "" : raw.trim();
        if (EmailNormalizer.isValid(value)) {
            String normalizedEmail = EmailNormalizer.normalize(value);
            UserEmail email = userEmailMapper.selectOne(
                    new QueryWrapper<UserEmail>().eq("normalized_email", normalizedEmail));
            Long userId = email != null && Integer.valueOf(1).equals(email.getIsVerified())
                    ? email.getUserId()
                    : null;
            return new ResolvedIdentity(userId, "email:" + normalizedEmail, normalizedEmail, "email");
        }
        if (PhoneNormalizer.isValid(value)) {
            String e164 = PhoneNormalizer.toE164(value);
            UserPhone phone = userPhoneMapper.selectOne(
                    new QueryWrapper<UserPhone>().eq("phone_e164", e164).eq("is_primary", 1));
            return new ResolvedIdentity(phone == null ? null : phone.getUserId(), "phone:" + e164, null, "phone");
        }
        throw new BusinessException(ResultCode.INVALID_PARAM, "请输入正确的邮箱或手机号");
    }

    private BusinessException unauthorized() {
        return new BusinessException(ResultCode.UNAUTHORIZED, "账号或密码错误");
    }

    private record ResolvedIdentity(Long userId, String rateKey, String auditEmail, String method) {
    }
}
