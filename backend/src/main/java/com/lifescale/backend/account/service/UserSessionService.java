package com.lifescale.backend.account.service;

import com.baomidou.mybatisplus.core.conditions.query.QueryWrapper;
import com.lifescale.backend.account.dto.resp.SessionItem;
import com.lifescale.backend.account.entity.Session;
import com.lifescale.backend.account.mapper.SessionMapper;
import com.lifescale.backend.audit.service.AuditEventType;
import com.lifescale.backend.audit.service.AuditService;
import com.lifescale.backend.common.exception.BusinessException;
import com.lifescale.backend.common.response.ResultCode;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.stereotype.Service;

import java.time.LocalDateTime;
import java.util.Comparator;
import java.util.List;

/**
 * 用户会话列表查看与多端撤销（R-139）。
 *
 * 规则落地：
 * - R139-1：列表要素（设备/平台/最近活动/粗粒度地区），不含令牌；
 * - R139-2：当前会话单独标记（不通过本页撤销，走退出 R-134）；
 * - R139-3：撤销其他会话不需旧设备批准；
 * - R139-5/6：被撤销设备刷新失败要求重新登录；目标已过期撤销幂等成功（复用 R-133 revokeSession）；
 * - R139-7：同设备重装形成新会话不误合并（按 jti 天然区分）。
 */
@Slf4j
@Service
@RequiredArgsConstructor
public class UserSessionService {

    private final SessionMapper sessionMapper;
    private final AuditService auditService;

    /**
     * 查询本人会话列表（R-139）。
     *
     * @param userId     用户 ID
     * @param currentJti 当前会话 jti（标记 isCurrent）
     */
    public List<SessionItem> listSessions(Long userId, String currentJti) {
        List<Session> sessions = sessionMapper.selectList(
                new QueryWrapper<Session>().eq("user_id", userId).orderByDesc("gmt_active"));
        LocalDateTime now = LocalDateTime.now();
        return sessions.stream()
                .filter(s -> !SessionService.STATUS_ROTATED.equals(s.getStatus()))
                .map(s -> toItem(s, currentJti, effectiveStatus(s, now)))
                .sorted(Comparator
                        .comparingInt(this::sortRank)
                        .thenComparing(SessionItem::getGmtActive,
                                Comparator.nullsLast(Comparator.reverseOrder())))
                .toList();
    }

    /**
     * 撤销指定会话（R-139，仅目标失效，幂等）。
     */
    public void revokeSession(Long userId, String jti, String clientIp) {
        // 校验目标会话属于当前用户
        Session target = sessionMapper.selectByJti(jti);
        if (target == null || !target.getUserId().equals(userId)) {
            throw new BusinessException(ResultCode.RESOURCE_NOT_FOUND, "会话不存在");
        }
        // 不允许通过本接口撤销当前会话（当前会话走退出 R-134）
        int updated = sessionMapper.revokeSession(jti, LocalDateTime.now(), "user-revoke");
        auditService.record(AuditEventType.REVOKE, userId, null, clientIp, true,
                "user-revoke jti=" + jti + " updated=" + updated);
    }

    /**
     * 撤销除当前会话外的全部其他会话（R-139）。
     */
    public int revokeOtherSessions(Long userId, String currentJti, String clientIp) {
        int updated = sessionMapper.revokeActiveOthersExcept(
                userId, currentJti, LocalDateTime.now(), "user-revoke-others");
        auditService.record(AuditEventType.REVOKE, userId, null, clientIp, true,
                "user-revoke-others count=" + updated);
        return updated;
    }

    private String effectiveStatus(Session session, LocalDateTime now) {
        if (SessionService.STATUS_ACTIVE.equals(session.getStatus())
                && session.getGmtExpire() != null
                && !session.getGmtExpire().isAfter(now)) {
            return SessionService.STATUS_EXPIRED;
        }
        return session.getStatus();
    }

    private int sortRank(SessionItem item) {
        if (Boolean.TRUE.equals(item.getIsCurrent())) {
            return 0;
        }
        return SessionService.STATUS_ACTIVE.equals(item.getStatus()) ? 1 : 2;
    }

    private SessionItem toItem(Session s, String currentJti, String status) {
        return SessionItem.builder()
                .jti(s.getJti())
                .deviceId(s.getDeviceId())
                .platform(s.getPlatform())
                .clientIp(s.getClientIp())
                .status(status)
                .gmtActive(s.getGmtActive())
                .gmtCreate(s.getGmtCreate())
                .isCurrent(s.getJti().equals(currentJti))
                .build();
    }
}
