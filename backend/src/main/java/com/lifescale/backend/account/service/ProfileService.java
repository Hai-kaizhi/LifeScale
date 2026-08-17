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
import com.lifescale.backend.account.util.EmailNormalizer;
import com.lifescale.backend.account.util.PhoneNormalizer;
import com.lifescale.backend.audit.service.AuditEventType;
import com.lifescale.backend.audit.service.AuditService;
import com.lifescale.backend.common.config.LifeScaleProperties;
import com.lifescale.backend.common.exception.BusinessException;
import com.lifescale.backend.common.mail.MailSender;
import com.lifescale.backend.common.response.ResultCode;
import com.lifescale.backend.common.security.RateLimiter;
import com.lifescale.backend.common.security.VerificationCodeService;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

/**
 * 个人资料与手机号状态服务（R-137 个人资料与邮箱修改 + R-138 手机号资料）。
 *
 * 规则落地：
 * - R137-1/2：昵称 1-40 字符、头像受控类型；
 * - R137-3/4/5/6：改邮箱两步验证（复用 R-130 通道）、新邮箱成登录标识旧邮箱失效、占用拒绝原邮箱有效、会话资料刷新不强制退出；
 * - R138-1~6：E.164 规范、短信未验证但可密码登录、全局唯一、三端一致（单一真相）、写审计。
 */
@Slf4j
@Service
@RequiredArgsConstructor
public class ProfileService {

    private final UserMapper userMapper;
    private final UserEmailMapper userEmailMapper;
    private final UserPhoneMapper userPhoneMapper;
    private final UserinfoService userinfoService;
    private final VerificationCodeService verificationCodeService;
    private final RateLimiter rateLimiter;
    private final MailSender mailSender;
    private final AuditService auditService;
    private final LifeScaleProperties properties;

    /**
     * 更新昵称/头像（R-137）。
     */
    public UserinfoResponse updateProfile(Long userId, ProfileUpdateRequest req, String clientIp) {
        User user = loadUser(userId);
        if (req.getNickname() != null) {
            user.setNickname(req.getNickname());
        }
        if (req.getAvatarUrl() != null) {
            user.setAvatarUrl(req.getAvatarUrl());
        }
        userMapper.updateById(user);
        auditService.record(AuditEventType.REGISTER, userId, null, clientIp, true, "profile-update");
        return userinfoService.buildByUserId(userMapper.selectById(userId));
    }

    /**
     * 邮箱变更第一步：发送新邮箱验证码（R-137）。
     */
    public long requestEmailChange(Long userId, EmailChangeRequest req, String clientIp) {
        String normalizedNew = EmailNormalizer.normalize(req.getNewEmail());
        if (!EmailNormalizer.isValid(req.getNewEmail())) {
            throw new BusinessException(ResultCode.INVALID_PARAM, "邮箱格式不正确");
        }
        // 新邮箱唯一性校验
        Long count = userEmailMapper.selectCount(
                new QueryWrapper<UserEmail>().eq("normalized_email", normalizedNew));
        if (count != null && count > 0) {
            throw new BusinessException(ResultCode.EMAIL_ALREADY_USED);
        }
        // 限频
        RateLimiter.SendLimitResult limit = rateLimiter.checkSendLimit(normalizedNew, clientIp);
        if (!limit.permitted()) {
            throw new BusinessException(ResultCode.RATE_LIMITED);
        }
        // 生成验证码并发送（复用 R-130 通道）
        String code = verificationCodeService.generateAndStore(normalizedNew);
        try {
            mailSender.sendVerificationCode(req.getNewEmail(), code);
        } catch (Exception e) {
            rateLimiter.releaseCooldown(normalizedNew);
            throw new BusinessException(ResultCode.EMAIL_SEND_FAILED);
        }
        auditService.record(AuditEventType.EMAIL_SEND, userId, normalizedNew, clientIp, true, "email-change-code-sent");
        return properties.getSecurity().getVerification().getCodeTtl();
    }

    /**
     * 邮箱变更第二步：凭验证码原子替换邮箱（R-137）。
     */
    @Transactional(rollbackFor = Exception.class)
    public UserinfoResponse confirmEmailChange(Long userId, EmailChangeConfirmRequest req, String clientIp) {
        String normalizedNew = EmailNormalizer.normalize(req.getNewEmail());
        // 验证码校验（一次性）
        boolean ok = verificationCodeService.verify(normalizedNew, req.getCode());
        if (!ok) {
            throw new BusinessException(ResultCode.VERIFICATION_CODE_INVALID);
        }
        // 再次校验唯一性（并发期间可能被占用）
        Long count = userEmailMapper.selectCount(
                new QueryWrapper<UserEmail>().eq("normalized_email", normalizedNew));
        if (count != null && count > 0) {
            throw new BusinessException(ResultCode.EMAIL_ALREADY_USED);
        }
        // 原子替换：旧主邮箱 is_primary=0、normalized_email 改为新邮箱（保留同一行，避免登录标识分裂）
        UserEmail primary = userEmailMapper.selectOne(
                new QueryWrapper<UserEmail>().eq("user_id", userId).eq("is_primary", 1));
        if (primary == null) {
            throw new BusinessException(ResultCode.RESOURCE_NOT_FOUND, "用户邮箱记录缺失");
        }
        primary.setNormalizedEmail(normalizedNew);
        primary.setDisplayEmail(req.getNewEmail().trim());
        primary.setVerifiedAt(java.time.LocalDateTime.now());
        userEmailMapper.updateById(primary);

        User user = userMapper.selectById(userId);
        auditService.record(AuditEventType.REGISTER, userId, normalizedNew, clientIp, true, "email-change-success");
        return userinfoService.buildByUserId(user);
    }

    /** 更新手机号：保存为未完成短信验证，但立即可作为密码登录标识。 */
    public UserinfoResponse updatePhone(Long userId, PhoneUpdateRequest req, String clientIp) {
        User user = loadUser(userId);
        if (!PhoneNormalizer.isValid(req.getPhone())) {
            throw new BusinessException(ResultCode.INVALID_PARAM, "手机号格式不正确");
        }
        String e164 = PhoneNormalizer.toE164(req.getPhone());
        UserPhone occupied = userPhoneMapper.selectOne(
                new QueryWrapper<UserPhone>().eq("phone_e164", e164));
        if (occupied != null && !userId.equals(occupied.getUserId())) {
            throw new BusinessException(ResultCode.PHONE_ALREADY_USED);
        }
        UserPhone phone = userPhoneMapper.selectOne(
                new QueryWrapper<UserPhone>().eq("user_id", userId).eq("is_primary", 1));
        if (phone == null) {
            phone = new UserPhone();
            phone.setUserId(userId);
            phone.setPhoneE164(e164);
            phone.setDisplayPhone(PhoneNormalizer.toDisplay(e164));
            phone.setIsVerified(0); // R138-2：首版始终未验证
            phone.setIsPrimary(1);
            userPhoneMapper.insert(phone);
        } else {
            phone.setPhoneE164(e164);
            phone.setDisplayPhone(PhoneNormalizer.toDisplay(e164));
            phone.setIsVerified(0); // 修改后重置为未验证
            userPhoneMapper.updateById(phone);
        }
        auditService.record(AuditEventType.REGISTER, userId, null, clientIp, true, "phone-update");
        return userinfoService.buildByUserId(userMapper.selectById(userId));
    }

    private User loadUser(Long userId) {
        User user = userMapper.selectById(userId);
        if (user == null) {
            throw new BusinessException(ResultCode.UNAUTHORIZED);
        }
        return user;
    }
}
