package com.lifescale.backend.common.security;

import com.lifescale.backend.account.mapper.SessionMapper;
import com.lifescale.backend.account.entity.Session;
import jakarta.servlet.FilterChain;
import jakarta.servlet.ServletException;
import jakarta.servlet.http.HttpServletRequest;
import jakarta.servlet.http.HttpServletResponse;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.security.authentication.UsernamePasswordAuthenticationToken;
import org.springframework.security.core.authority.SimpleGrantedAuthority;
import org.springframework.security.core.context.SecurityContextHolder;
import org.springframework.stereotype.Component;
import org.springframework.web.filter.OncePerRequestFilter;

import java.io.IOException;
import java.time.LocalDateTime;
import java.util.List;

/**
 * JWT 鉴权过滤器（v0.3.1 用户 + v0.3.2 管理员）。
 *
 * 职责：
 * - 解析 `Authorization: Bearer <access-token>`；
 * - 先尝试用户令牌校验（audience=lifescale-client，typ=ACCESS）→ ROLE_USER + AuthenticatedUser；
 * - 用户校验失败则尝试管理员令牌校验（audience=lifescale-admin，typ=ACCESS）→ ROLE_ADMIN + AuthenticatedAdmin；
 * - 校验通过填充 SecurityContext；失败不抛异常，由 SecurityConfig 的后续规则产生 401/403。
 *
 * 公开路径在 SecurityConfig 中 permitAll，不依赖本过滤器鉴权。
 */
@Slf4j
@Component
@RequiredArgsConstructor
public class JwtAuthFilter extends OncePerRequestFilter {

    private static final String BEARER_PREFIX = "Bearer ";
    private static final String TOKEN_TYPE_ACCESS = "ACCESS";

    private final JwtService jwtService;
    private final SessionMapper sessionMapper;

    @Override
    protected void doFilterInternal(HttpServletRequest request, HttpServletResponse response,
                                    FilterChain filterChain) throws ServletException, IOException {
        String header = request.getHeader("Authorization");
        if (header != null && header.startsWith(BEARER_PREFIX)) {
            String token = header.substring(BEARER_PREFIX.length()).trim();
            // 先尝试用户令牌
            if (!tryAuthenticateUser(token, request)) {
                // 用户令牌不匹配（audience 不符等），尝试管理员令牌
                tryAuthenticateAdmin(token, request);
            }
        }
        filterChain.doFilter(request, response);
    }

    /**
     * 尝试用用户令牌校验填充上下文。成功返回 true。
     */
    private boolean tryAuthenticateUser(String token, HttpServletRequest request) {
        try {
            JwtTokenPayload payload = jwtService.validate(token);
            if (TOKEN_TYPE_ACCESS.equals(payload.getTokenType())) {
                if (!isActiveSession(payload)) {
                    log.debug("用户会话已失效 uri={} jti={}", request.getRequestURI(), payload.getJti());
                    return false;
                }
                AuthenticatedUser principal = new AuthenticatedUser(
                        payload.getUserId(), payload.getSubject(), payload.getJti(),
                        payload.getPlatform(), payload.getDeviceId());
                UsernamePasswordAuthenticationToken auth = new UsernamePasswordAuthenticationToken(
                        principal, null,
                        List.of(new SimpleGrantedAuthority("ROLE_USER")));
                SecurityContextHolder.getContext().setAuthentication(auth);
                touchSessionActivity(payload.getJti());
                return true;
            }
        } catch (JwtService.JwtValidationException e) {
            // 用户令牌校验失败：可能是管理员令牌（audience 不匹配），交给管理员分支
            log.debug("用户 JWT 校验失败 uri={} reason={}", request.getRequestURI(), e.getMessage());
        }
        return false;
    }

    /** access token 也必须绑定仍为 ACTIVE 且未过期的服务端会话，保证撤销立即生效。 */
    private boolean isActiveSession(JwtTokenPayload payload) {
        try {
            Session session = sessionMapper.selectByJti(payload.getJti());
            return session != null
                    && payload.getUserId().equals(session.getUserId())
                    && "ACTIVE".equals(session.getStatus())
                    && (session.getGmtExpire() == null || session.getGmtExpire().isAfter(LocalDateTime.now()));
        } catch (RuntimeException e) {
            log.warn("会话状态校验失败，拒绝本次访问 jti={} reason={}", payload.getJti(), e.getMessage());
            return false;
        }
    }

    private void touchSessionActivity(String jti) {
        try {
            LocalDateTime now = LocalDateTime.now();
            sessionMapper.touchActive(jti, now, now.minusMinutes(5));
        } catch (RuntimeException e) {
            // 活动时间是辅助元数据，更新失败不能阻断正常鉴权请求。
            log.debug("会话活动时间更新失败 jti={} reason={}", jti, e.getMessage());
        }
    }

    /**
     * 尝试用管理员令牌校验填充上下文。
     */
    private void tryAuthenticateAdmin(String token, HttpServletRequest request) {
        try {
            AdminJwtPayload payload = jwtService.validateAdmin(token);
            AuthenticatedAdmin principal = new AuthenticatedAdmin(payload.getAdminId(), payload.getUsername());
            UsernamePasswordAuthenticationToken auth = new UsernamePasswordAuthenticationToken(
                    principal, null,
                    List.of(new SimpleGrantedAuthority("ROLE_ADMIN")));
            SecurityContextHolder.getContext().setAuthentication(auth);
        } catch (JwtService.JwtValidationException e) {
            // 管理员令牌也失败：清上下文，由 SecurityConfig 规则产生 401
            log.debug("管理员 JWT 校验失败 uri={} reason={}", request.getRequestURI(), e.getMessage());
            SecurityContextHolder.clearContext();
        }
    }
}
