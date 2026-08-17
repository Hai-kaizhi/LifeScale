package com.lifescale.backend.admin.service;

import com.baomidou.mybatisplus.core.conditions.query.QueryWrapper;
import com.lifescale.backend.admin.dto.req.AdminLoginRequest;
import com.lifescale.backend.admin.dto.resp.AdminLoginResponse;
import com.lifescale.backend.admin.entity.Admin;
import com.lifescale.backend.admin.mapper.AdminMapper;
import com.lifescale.backend.audit.service.AuditEventType;
import com.lifescale.backend.audit.service.AuditService;
import com.lifescale.backend.common.exception.BusinessException;
import com.lifescale.backend.common.response.ResultCode;
import com.lifescale.backend.common.security.AdminJwtPayload;
import com.lifescale.backend.common.security.JwtService;
import com.lifescale.backend.common.security.PasswordService;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.stereotype.Service;

import java.time.LocalDateTime;
import java.util.UUID;

/**
 * 超级管理员登录服务（账号密码一步登录）。
 *
 * 规则落地：
 * - 管理员账号由部署配置预置（AdminInitializer），不提供公开注册/找回；
 * - 身份域隔离（admin JWT audience=lifescale-admin）；
 * - 连续 5 次失败锁定 30 分钟；
 * - 后台会话最长 8 小时；
 * - 失败提示不暴露账号存在性（统一"账号或密码错误"）；
 * - 登录写审计。
 */
@Slf4j
@Service
@RequiredArgsConstructor
public class AdminLoginService {

    private static final int ADMIN_FAIL_LOCK_THRESHOLD = 5;
    private static final int ADMIN_LOCK_MINUTES = 30;
    private static final String STATUS_ACTIVE = "ACTIVE";

    private final AdminMapper adminMapper;
    private final PasswordService passwordService;
    private final JwtService jwtService;
    private final AuditService auditService;

    /**
     * 账号密码登录，成功直接签发管理员访问令牌。
     */
    public AdminLoginResponse login(AdminLoginRequest req, String clientIp) {
        Admin admin = adminMapper.selectOne(new QueryWrapper<Admin>().eq("username", req.getUsername()));

        // 锁定校验
        if (admin != null && isLocked(admin)) {
            auditService.record(AuditEventType.LOGIN, null, admin.getEmail(), clientIp, false, "admin-locked");
            throw new BusinessException(ResultCode.ADMIN_LOCKED);
        }

        // 账号不存在 / 密码错误 → 统一提示
        if (admin == null || !STATUS_ACTIVE.equals(admin.getStatus())
                || !passwordService.matches(req.getPassword(), admin.getPasswordHash())) {
            if (admin != null) {
                recordFailure(admin, clientIp);
            }
            throw new BusinessException(ResultCode.ADMIN_LOGIN_FAILED);
        }

        // 成功：清零失败计数 + 签发管理员令牌
        adminMapper.resetLoginFailAndUnlock(admin.getId());

        AdminJwtPayload payload = AdminJwtPayload.builder()
                .jti(UUID.randomUUID().toString())
                .adminId(admin.getId())
                .username(admin.getUsername())
                .build();
        String accessToken = jwtService.issueAdminAccessToken(payload);

        auditService.record(AuditEventType.LOGIN, null, admin.getEmail(), clientIp, true, "admin-login-success");

        return AdminLoginResponse.builder()
                .accessToken(accessToken)
                .tokenType("Bearer")
                .expiresIn(8 * 3600L)
                .username(admin.getUsername())
                .build();
    }

    private void recordFailure(Admin admin, String clientIp) {
        adminMapper.incrementLoginFailAndLock(admin.getId(), ADMIN_FAIL_LOCK_THRESHOLD,
                LocalDateTime.now().plusMinutes(ADMIN_LOCK_MINUTES));
        Admin latest = adminMapper.selectById(admin.getId());
        if (latest != null && isLocked(latest)) {
            auditService.record(AuditEventType.LOCK, null, admin.getEmail(), clientIp, true,
                    "admin-fail-reached-" + ADMIN_FAIL_LOCK_THRESHOLD);
        }
        auditService.record(AuditEventType.LOGIN, null, admin.getEmail(), clientIp, false, "admin-credential-wrong");
    }

    private boolean isLocked(Admin admin) {
        return admin.getLockUntil() != null && admin.getLockUntil().isAfter(LocalDateTime.now());
    }
}
