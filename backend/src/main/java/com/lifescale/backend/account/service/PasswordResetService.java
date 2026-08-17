package com.lifescale.backend.account.service;

import com.baomidou.mybatisplus.core.conditions.query.QueryWrapper;
import com.lifescale.backend.account.dto.req.PasswordResetConfirmRequest;
import com.lifescale.backend.account.dto.req.PasswordResetRequest;
import com.lifescale.backend.account.dto.resp.PasswordResetSentResponse;
import com.lifescale.backend.account.entity.User;
import com.lifescale.backend.account.entity.UserEmail;
import com.lifescale.backend.account.mapper.UserEmailMapper;
import com.lifescale.backend.account.mapper.UserMapper;
import com.lifescale.backend.account.util.EmailNormalizer;
import com.lifescale.backend.account.util.PasswordPolicy;
import com.lifescale.backend.audit.service.AuditEventType;
import com.lifescale.backend.audit.service.AuditService;
import com.lifescale.backend.common.config.LifeScaleProperties;
import com.lifescale.backend.common.exception.BusinessException;
import com.lifescale.backend.common.mail.MailSender;
import com.lifescale.backend.common.response.ResultCode;
import com.lifescale.backend.common.security.PasswordResetTokenService;
import com.lifescale.backend.common.security.PasswordService;
import com.lifescale.backend.common.security.RateLimiter;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

/**
 * 忘记密码服务（R-135 邮箱重置）。
 *
 * 规则落地：
 * - R135-1：重置令牌一次性 + 10 分钟有效（GETDEL 原子保证单次）；
 * - R135-2：只存令牌哈希与状态（Redis 哈希，不落库明文）；
 * - R135-3：防账号枚举——无论邮箱是否存在/已验证，请求页均返回相同"已发送"结果；
 * - R135-4：发送多维限频；
 * - R135-5：新密码不能与当前密码相同；
 * - R135-6：成功后撤销除当前设备外全部会话；
 * - R135-7：并发提交同一令牌仅一个成功（GETDEL 原子单胜）。
 */
@Slf4j
@Service
@RequiredArgsConstructor
public class PasswordResetService {

    private static final String RESET_SENT_MESSAGE = "若该邮箱已注册，重置邮件已发送，请查收（10 分钟内有效）。";

    private final UserMapper userMapper;
    private final UserEmailMapper userEmailMapper;
    private final PasswordResetTokenService passwordResetTokenService;
    private final PasswordService passwordService;
    private final RateLimiter rateLimiter;
    private final MailSender mailSender;
    private final SessionService sessionService;
    private final AuditService auditService;
    private final LifeScaleProperties properties;

    /**
     * 第一步：请求重置邮件（R-135）。
     *
     * 防账号枚举：无论邮箱是否存在/已验证/是否被限频，对外均返回相同成功结果。
     */
    public PasswordResetSentResponse requestReset(PasswordResetRequest req, String clientIp) {
        String normalizedEmail = EmailNormalizer.normalize(req.getEmail());

        // 防枚举统一结果
        PasswordResetSentResponse sameResult = PasswordResetSentResponse.builder()
                .expireIn(properties.getSecurity().getVerification().getCodeTtl())
                .message(RESET_SENT_MESSAGE)
                .build();

        // 查邮箱是否存在且已验证；不存在/未验证也返回相同结果（R135-3）
        UserEmail userEmail = userEmailMapper.selectOne(
                new QueryWrapper<UserEmail>().eq("normalized_email", normalizedEmail));
        if (userEmail == null || !Integer.valueOf(1).equals(userEmail.getIsVerified())) {
            auditService.record(AuditEventType.RESET, null, normalizedEmail, clientIp, false, "email-not-found-or-unverified");
            return sameResult;
        }

        // R135-4：限频校验；超限也返回相同结果（保持防枚举一致性）
        RateLimiter.SendLimitResult limit = rateLimiter.checkSendLimit(normalizedEmail, clientIp);
        if (!limit.permitted()) {
            auditService.record(AuditEventType.RESET, userEmail.getUserId(), normalizedEmail, clientIp, false, "rate-limited:" + limit.reason());
            return sameResult;
        }

        // 生成一次性重置令牌（Redis 哈希，10 分钟有效）
        String resetToken = passwordResetTokenService.generateAndStore(normalizedEmail);

        // 发送重置邮件；发送失败释放冷却但对外仍返回相同结果（防枚举）
        try {
            mailSender.sendPasswordResetEmail(req.getEmail(), resetToken);
        } catch (Exception e) {
            rateLimiter.releaseCooldown(normalizedEmail);
            auditService.record(AuditEventType.RESET, userEmail.getUserId(), normalizedEmail, clientIp, false, "send-failed");
            return sameResult;
        }

        auditService.record(AuditEventType.RESET, userEmail.getUserId(), normalizedEmail, clientIp, true, "reset-mail-sent");
        return sameResult;
    }

    /**
     * 第二步：凭重置令牌设置新密码（R-135）。
     *
     * 令牌无效/过期/已被并发消费 → RESET_TOKEN_INVALID；新密码与当前相同 → PASSWORD_SAME_AS_CURRENT；
     * 成功后撤销除当前设备外全部会话（重置场景无"当前设备"，撤销全部）。
     */
    @Transactional(rollbackFor = Exception.class)
    public void confirmPasswordReset(PasswordResetConfirmRequest req, String clientIp) {
        // 令牌校验（GETDEL 原子单胜，R135-7）
        String normalizedEmail = passwordResetTokenService.verifyAndConsume(req.getResetToken());
        if (normalizedEmail == null) {
            auditService.record(AuditEventType.RESET, null, null, clientIp, false, "token-invalid-or-used");
            throw new BusinessException(ResultCode.RESET_TOKEN_INVALID);
        }

        // R135-5：新密码强度 + 不与当前相同
        if (!PasswordPolicy.isValid(req.getNewPassword())) {
            throw new BusinessException(ResultCode.INVALID_PARAM, "密码需 8-20 字符且含字母和数字");
        }

        UserEmail userEmail = userEmailMapper.selectOne(
                new QueryWrapper<UserEmail>().eq("normalized_email", normalizedEmail));
        if (userEmail == null) {
            auditService.record(AuditEventType.RESET, null, normalizedEmail, clientIp, false, "email-missing-after-token");
            throw new BusinessException(ResultCode.RESET_TOKEN_INVALID);
        }
        User user = userMapper.selectById(userEmail.getUserId());
        if (user == null) {
            throw new BusinessException(ResultCode.RESET_TOKEN_INVALID);
        }

        // R135-5：新密码不能与当前密码相同
        if (passwordService.matches(req.getNewPassword(), user.getPasswordHash())) {
            throw new BusinessException(ResultCode.PASSWORD_SAME_AS_CURRENT);
        }

        // 更新密码哈希
        userMapper.updatePassword(user.getId(), passwordService.encode(req.getNewPassword()), java.time.LocalDateTime.now());

        // R135-6：撤销该用户全部会话（重置场景下用户未登录，撤销全部设备会话）
        // exceptJti 传 null 不适用（revokeOthersExcept 用 jti<>? 过滤），这里用一个不可能的值以撤销全部
        sessionService.revokeOthersExcept(user.getId(), "__none__", "password-reset", clientIp);

        auditService.record(AuditEventType.RESET, user.getId(), normalizedEmail, clientIp, true, "password-reset-success");
    }
}
