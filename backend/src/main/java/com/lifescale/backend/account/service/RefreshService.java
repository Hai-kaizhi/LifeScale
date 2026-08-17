package com.lifescale.backend.account.service;

import com.lifescale.backend.account.dto.resp.RefreshResponse;
import com.lifescale.backend.account.entity.Session;
import com.lifescale.backend.account.entity.User;
import com.lifescale.backend.account.mapper.SessionMapper;
import com.lifescale.backend.account.mapper.UserMapper;
import com.lifescale.backend.account.util.HashUtils;
import com.lifescale.backend.audit.service.AuditEventType;
import com.lifescale.backend.audit.service.AuditService;
import com.lifescale.backend.common.exception.BusinessException;
import com.lifescale.backend.common.response.ResultCode;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.stereotype.Service;

/**
 * 访问令牌刷新服务（R-133 滚动轮换 + 重放检测）。
 *
 * 职责：
 * - 先按刷新令牌哈希定位会话行（提前取 userId，便于账号状态校验）；
 * - 校验账号状态（R133-5：禁用账号拒绝刷新，关联 v0.3.3 R-141）；
 * - 委托 {@link SessionService#refresh} 执行滚动轮换 + 重放检测（R133-2/3/4）；
 * - 写审计（R133-7）。
 *
 * 本地能力解耦（R133-8）：刷新失败时前端降级，本地仓库仍可用，由前端层处理。
 */
@Slf4j
@Service
@RequiredArgsConstructor
public class RefreshService {

    private final SessionMapper sessionMapper;
    private final UserMapper userMapper;
    private final SessionService sessionService;
    private final AuditService auditService;

    /**
     * 滚动刷新：校验账号状态后委托会话轮换/重放检测。
     */
    public RefreshResponse refresh(String refreshToken, String platform, String deviceId, String clientIp) {
        String tokenHash = HashUtils.sha256Hex(refreshToken);
        Session session = sessionMapper.selectByRefreshTokenHash(tokenHash);

        if (session == null) {
            auditService.record(AuditEventType.REFRESH, null, null, clientIp, false, "token-not-found");
            throw new BusinessException(ResultCode.UNAUTHORIZED);
        }

        User user = userMapper.selectById(session.getUserId());
        if (user == null) {
            auditService.record(AuditEventType.REFRESH, session.getUserId(), null, clientIp, false, "user-missing");
            throw new BusinessException(ResultCode.UNAUTHORIZED);
        }

        // R133-5：账号被禁用 → 拒绝刷新并撤销该用户刷新会话（关联 v0.3.3 R-141）
        if (SessionService.STATUS_DISABLED.equals(user.getStatus())) {
            sessionService.revokeOthersExcept(user.getId(), session.getJti(), "account-disabled", clientIp);
            sessionService.revokeCurrent(session.getJti(), clientIp, user.getId());
            auditService.record(AuditEventType.REFRESH, user.getId(), null, clientIp, false, "account-disabled");
            throw new BusinessException(ResultCode.ACCOUNT_DISABLED);
        }

        // 委托会话轮换（含重放检测、并发单胜）
        SessionService.IssuedSession issued = sessionService.refresh(
                user, refreshToken, platform, deviceId, clientIp);

        return RefreshResponse.builder()
                .accessToken(issued.getAccessToken())
                .refreshToken(issued.getRefreshToken())
                .refreshTokenTtl(issued.getRefreshTokenTtl())
                .tokenType("Bearer")
                .build();
    }
}
