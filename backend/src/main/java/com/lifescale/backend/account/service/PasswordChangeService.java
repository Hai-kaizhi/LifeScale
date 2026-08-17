package com.lifescale.backend.account.service;

import com.lifescale.backend.account.dto.req.PasswordChangeRequest;
import com.lifescale.backend.account.entity.User;
import com.lifescale.backend.account.mapper.UserMapper;
import com.lifescale.backend.account.util.PasswordPolicy;
import com.lifescale.backend.audit.service.AuditEventType;
import com.lifescale.backend.audit.service.AuditService;
import com.lifescale.backend.common.exception.BusinessException;
import com.lifescale.backend.common.response.ResultCode;
import com.lifescale.backend.common.security.PasswordService;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import java.time.LocalDateTime;

/**
 * 修改密码服务（R-136 校验原密码）。
 *
 * 规则落地：
 * - R136-1：必须先校验原密码，错误则拒绝不改密码（不计入登录失败计数）；
 * - R136-2：新密码不能与当前密码相同；
 * - R136-3：成功后撤销除当前设备外全部会话，当前会话保留；
 * - R136-5：新密码遵循强度规则；
 * - R136-6：修改写审计。
 */
@Slf4j
@Service
@RequiredArgsConstructor
public class PasswordChangeService {

    private final UserMapper userMapper;
    private final PasswordService passwordService;
    private final SessionService sessionService;
    private final AuditService auditService;

    /**
     * 修改密码。
     *
     * @param userId      当前登录用户 ID（由 JWT 鉴权过滤器解析）
     * @param currentJti  当前会话 jti（撤销其他会话时保留当前）
     */
    @Transactional(rollbackFor = Exception.class)
    public void changePassword(Long userId, String currentJti, PasswordChangeRequest req, String clientIp) {
        User user = userMapper.selectById(userId);
        if (user == null) {
            throw new BusinessException(ResultCode.UNAUTHORIZED);
        }

        // R136-1：校验原密码；错误不改变密码、不计入登录失败计数
        if (!passwordService.matches(req.getOldPassword(), user.getPasswordHash())) {
            auditService.record(AuditEventType.RESET, user.getId(), null, clientIp, false, "old-password-wrong");
            throw new BusinessException(ResultCode.OLD_PASSWORD_WRONG);
        }

        // R136-5：新密码强度
        if (!PasswordPolicy.isValid(req.getNewPassword())) {
            throw new BusinessException(ResultCode.INVALID_PARAM, "密码需 8-20 字符且含字母和数字");
        }

        // R136-2：新密码不能与当前密码相同
        if (passwordService.matches(req.getNewPassword(), user.getPasswordHash())) {
            throw new BusinessException(ResultCode.PASSWORD_SAME_AS_CURRENT);
        }

        // 更新密码
        userMapper.updatePassword(user.getId(), passwordService.encode(req.getNewPassword()), LocalDateTime.now());

        // R136-3：撤销除当前会话外全部会话
        sessionService.revokeOthersExcept(user.getId(), currentJti, "password-change", clientIp);

        auditService.record(AuditEventType.RESET, user.getId(), null, clientIp, true, "password-change-success");
    }
}
