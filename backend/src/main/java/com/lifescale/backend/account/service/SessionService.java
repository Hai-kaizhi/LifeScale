package com.lifescale.backend.account.service;

import com.lifescale.backend.account.entity.Session;
import com.lifescale.backend.account.entity.User;
import com.lifescale.backend.account.entity.UserEmail;
import com.lifescale.backend.account.entity.UserPhone;
import com.lifescale.backend.account.mapper.SessionMapper;
import com.lifescale.backend.account.mapper.UserPhoneMapper;
import com.lifescale.backend.account.util.HashUtils;
import com.lifescale.backend.audit.service.AuditEventType;
import com.lifescale.backend.audit.service.AuditService;
import com.lifescale.backend.common.config.LifeScaleProperties;
import com.lifescale.backend.common.exception.BusinessException;
import com.lifescale.backend.common.response.ResultCode;
import com.lifescale.backend.common.security.JwtService;
import com.lifescale.backend.common.security.JwtTokenPayload;
import com.baomidou.mybatisplus.core.conditions.query.QueryWrapper;
import lombok.AllArgsConstructor;
import lombok.Getter;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import java.time.LocalDateTime;
import java.util.UUID;

/**
 * 会话生命周期服务（R-133 刷新轮换/重放检测、R-134 退出、R-135/R-136 撤销其他会话）。
 *
 * 集中管理会话签发、刷新轮换、重放检测、撤销，避免登录/刷新/退出/密码变更各自重复实现。
 *
 * 关键规则：
 * - R133-2 滚动轮换：刷新成功即作废旧令牌、签发新令牌，链上始终只有一个有效刷新令牌；
 * - R133-3 重放检测：已被轮换的旧令牌再次使用 → 撤销整条会话链 + 要求重新登录（写审计）；
 * - R133-4 并发单胜：靠条件 CAS ACTIVE→ROTATED 保证并发轮换仅一个成功；
 * - R134-4 / R135-7 幂等：撤销已失效会话按成功处理。
 */
@Slf4j
@Service
@RequiredArgsConstructor
public class SessionService {

    public static final String STATUS_ACTIVE = "ACTIVE";
    public static final String STATUS_ROTATED = "ROTATED";
    public static final String STATUS_REVOKED = "REVOKED";
    public static final String STATUS_EXPIRED = "EXPIRED";
    public static final String STATUS_LOCKED = "LOCKED";
    public static final String STATUS_DISABLED = "DISABLED";

    private final SessionMapper sessionMapper;
    private final UserPhoneMapper userPhoneMapper;
    private final JwtService jwtService;
    private final AuditService auditService;
    private final LifeScaleProperties properties;

    /**
     * 签发新会话（登录/注册/刷新成功后调用）。
     *
     * @param user     用户
     * @param platform 平台
     * @param deviceId 设备标识
     * @return 签发结果（含明文 access/refresh token + 新 jti + 新 session 行）
     */
    public IssuedSession issue(User user, String platform, String deviceId, String clientIp) {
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

        Session session = new Session();
        session.setUserId(user.getId());
        session.setJti(jti);
        session.setRefreshTokenHash(HashUtils.sha256Hex(refreshToken));
        session.setDeviceId(deviceId);
        session.setPlatform(platform);
        session.setClientIp(clientIp);
        session.setStatus(STATUS_ACTIVE);
        session.setGmtActive(LocalDateTime.now());
        session.setGmtExpire(LocalDateTime.now().plusSeconds(properties.getSecurity().getJwt().getRefreshTokenTtl()));
        sessionMapper.insert(session);

        return new IssuedSession(jti, accessToken, refreshToken,
                properties.getSecurity().getJwt().getRefreshTokenTtl());
    }

    /**
     * 刷新会话（带用户上下文）：滚动轮换 + 重放检测（R-133）。
     *
     * 处理矩阵：
     * - session 不存在/已过期 → 要求重新登录（401）；
     * - session.status=REVOKED → 要求重新登录；
     * - session.status=ROTATED → 旧令牌重放，撤销整条会话链 + 写审计 + 401（AC-D5-2-3）；
     * - session.status=ACTIVE 且 tokenHash 匹配 → CAS ACTIVE→ROTATED，签发新链（并发单胜 R133-4）。
     *
     * @param user         用户（RefreshService 在调用前先按 session.userId 查出完整 user，并校验账号状态）
     * @param refreshToken 客户端提交的刷新令牌明文
     * @return 新签发的会话
     */
    @Transactional(rollbackFor = Exception.class)
    public IssuedSession refresh(User user, String refreshToken, String clientIp) {
        return refresh(user, refreshToken, null, null, clientIp);
    }

    /**
     * 滚动刷新并在旧会话缺少元数据时使用当前客户端信息补齐。
     */
    @Transactional(rollbackFor = Exception.class)
    public IssuedSession refresh(User user, String refreshToken, String platform,
                                 String deviceId, String clientIp) {
        String tokenHash = HashUtils.sha256Hex(refreshToken);
        Session session = sessionMapper.selectByRefreshTokenHash(tokenHash);

        if (session == null || STATUS_EXPIRED.equals(session.getStatus())) {
            auditService.record(AuditEventType.REFRESH, user.getId(), null, clientIp, false, "token-not-found-or-expired");
            throw new BusinessException(ResultCode.UNAUTHORIZED);
        }

        String status = session.getStatus();

        if (STATUS_ROTATED.equals(status)) {
            log.warn("检测到刷新令牌重放，撤销会话链 userId={} jti={}", session.getUserId(), session.getJti());
            sessionMapper.revokeSession(session.getJti(), LocalDateTime.now(), "refresh-replay-detected");
            auditService.record(AuditEventType.REFRESH, session.getUserId(), null, clientIp, false, "replay-detected");
            throw new BusinessException(ResultCode.UNAUTHORIZED);
        }

        if (STATUS_REVOKED.equals(status)) {
            auditService.record(AuditEventType.REFRESH, session.getUserId(), null, clientIp, false, "session-revoked");
            throw new BusinessException(ResultCode.UNAUTHORIZED);
        }

        // CAS ACTIVE→ROTATED 并发单胜
        int rotated = sessionMapper.casRotateSession(session.getId(), STATUS_ACTIVE);
        if (rotated == 0) {
            log.warn("刷新并发竞争失败（单胜者），拒绝 userId={} jti={}", session.getUserId(), session.getJti());
            sessionMapper.revokeSession(session.getJti(), LocalDateTime.now(), "refresh-concurrent-race");
            auditService.record(AuditEventType.REFRESH, session.getUserId(), null, clientIp, false, "concurrent-race");
            throw new BusinessException(ResultCode.UNAUTHORIZED);
        }

        // 已有身份优先；旧客户端留下空字段时允许当前安装补齐。
        String effectivePlatform = hasText(session.getPlatform()) ? session.getPlatform() : trimToNull(platform);
        String effectiveDeviceId = hasText(session.getDeviceId()) ? session.getDeviceId() : trimToNull(deviceId);
        IssuedSession issued = issue(user, effectivePlatform, effectiveDeviceId, clientIp);
        auditService.record(AuditEventType.REFRESH, user.getId(), null, clientIp, true, "rotated jti=" + issued.getJti());
        return issued;
    }

    private static boolean hasText(String value) {
        return value != null && !value.isBlank();
    }

    private static String trimToNull(String value) {
        if (!hasText(value)) {
            return null;
        }
        return value.trim();
    }

    /**
     * 退出：撤销当前会话（R-134）。幂等成功（已失效会话不报错，R134-4）。
     */
    public void revokeCurrent(String jti, String clientIp, Long userId) {
        int updated = sessionMapper.revokeSession(jti, LocalDateTime.now(), "logout");
        if (updated > 0) {
            auditService.record(AuditEventType.REVOKE, userId, null, clientIp, true, "logout jti=" + jti);
        }
        // 已失效会话：幂等成功，不报错
    }

    /**
     * 撤销某用户除指定会话外的全部会话（R135-6 / R136-3 密码变更撤销其他设备会话）。
     */
    public int revokeOthersExcept(Long userId, String exceptJti, String reason, String clientIp) {
        int updated = sessionMapper.revokeOthersExcept(userId, exceptJti, LocalDateTime.now(), reason);
        if (updated > 0) {
            auditService.record(AuditEventType.REVOKE, userId, null, clientIp, true, reason + " count=" + updated);
        }
        return updated;
    }

    /**
     * 签发的会话结果（明文令牌 + 元数据）。
     */
    @Getter
    @AllArgsConstructor
    public static class IssuedSession {
        private final String jti;
        private final String accessToken;
        private final String refreshToken;
        private final long refreshTokenTtl;
    }

    /**
     * 查用户主邮箱（构建用户资料用，复用 RegisterService 的逻辑）。
     */
    public UserPhone loadPrimaryPhone(Long userId) {
        return userPhoneMapper.selectOne(
                new QueryWrapper<UserPhone>().eq("user_id", userId).eq("is_primary", 1));
    }
}
