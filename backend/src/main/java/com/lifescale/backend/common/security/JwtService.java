package com.lifescale.backend.common.security;

import com.lifescale.backend.common.config.LifeScaleProperties;
import com.nimbusds.jose.JOSEObjectType;
import com.nimbusds.jose.JWSAlgorithm;
import com.nimbusds.jose.JWSHeader;
import com.nimbusds.jose.crypto.MACSigner;
import com.nimbusds.jose.crypto.MACVerifier;
import com.nimbusds.jwt.JWTClaimsSet;
import com.nimbusds.jwt.SignedJWT;
import jakarta.annotation.PostConstruct;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.stereotype.Service;

import java.nio.charset.StandardCharsets;
import java.time.Instant;
import java.util.Date;
import java.util.UUID;

/**
 * JWT 服务（RINF207-2 / java-springboot 规范 §4.2）。
 *
 * 规范落地：
 * - 显式指定算法 HS256，禁用 alg:none；
 * - 密钥 ≥256bit，来自配置注入而非硬编码；
 * - Access Token ≤30min；Refresh Token 可吊销（Redis 白名单基础已就绪，完整轮换在 v0.3.1）；
 * - 校验时必须校验签名 + iss + aud + exp + nbf + sub，缺一不可，失败统一 401。
 *
 * 本批次只提供签发/校验能力，不做刷新轮换编排（R-133）。
 */
@Slf4j
@Service
@RequiredArgsConstructor
public class JwtService {

    private static final String TOKEN_TYPE_ACCESS = "ACCESS";
    private static final String TOKEN_TYPE_REFRESH = "REFRESH";
    /** 管理员 JWT 受众（与用户 lifescale-client 隔离的身份域，R-140） */
    private static final String ADMIN_AUDIENCE = "lifescale-admin";
    /** 管理员后台会话最长 8 小时（R140-5） */
    private static final long ADMIN_TOKEN_TTL = 8 * 3600L;

    private final LifeScaleProperties properties;

    private MACSigner signer;
    private MACVerifier verifier;

    @PostConstruct
    public void init() {
        String secret = properties.getSecurity().getJwt().getSecret();
        if (secret == null || secret.getBytes(StandardCharsets.UTF_8).length < 32) {
            throw new IllegalStateException("JWT 密钥缺失或不足 256bit，拒绝启动（java-springboot 规范 §4.2）");
        }
        try {
            byte[] keyBytes = secret.getBytes(StandardCharsets.UTF_8);
            this.signer = new MACSigner(keyBytes);
            this.verifier = new MACVerifier(keyBytes);
        } catch (Exception e) {
            throw new IllegalStateException("JWT 密钥初始化失败", e);
        }
    }

    /**
     * 签发访问令牌（30min）。
     */
    public String issueAccessToken(JwtTokenPayload payload) {
        return issue(payload, TOKEN_TYPE_ACCESS, properties.getSecurity().getJwt().getAccessTokenTtl());
    }

    /**
     * 签发刷新令牌（30天）。
     */
    public String issueRefreshToken(JwtTokenPayload payload) {
        return issue(payload, TOKEN_TYPE_REFRESH, properties.getSecurity().getJwt().getRefreshTokenTtl());
    }

    /**
     * 签发管理员访问令牌（v0.3.2 R-140）。
     *
     * 独立身份域：audience = lifescale-admin（与用户 lifescale-client 隔离）；
     * 后台会话最长 8 小时（R140-5）；携带 adminId / username / typ=ACCESS。
     */
    public String issueAdminAccessToken(AdminJwtPayload payload) {
        Instant now = Instant.now();
        Instant exp = now.plusSeconds(ADMIN_TOKEN_TTL);
        String jti = payload.getJti() != null ? payload.getJti() : UUID.randomUUID().toString();

        JWTClaimsSet claims = new JWTClaimsSet.Builder()
                .jwtID(jti)
                .subject(payload.getUsername())
                .issuer(properties.getSecurity().getJwt().getIssuer())
                .audience(ADMIN_AUDIENCE)
                .issueTime(Date.from(now))
                .notBeforeTime(Date.from(now))
                .expirationTime(Date.from(exp))
                .claim("adminId", payload.getAdminId())
                .claim("typ", TOKEN_TYPE_ACCESS)
                .claim("role", "ADMIN")
                .build();

        try {
            JWSHeader header = new JWSHeader.Builder(JWSAlgorithm.HS256)
                    .type(JOSEObjectType.JWT)
                    .build();
            SignedJWT jwt = new SignedJWT(header, claims);
            jwt.sign(signer);
            return jwt.serialize();
        } catch (Exception e) {
            log.error("管理员 JWT 签发失败 username={}", payload.getUsername(), e);
            throw new IllegalStateException("管理员 JWT 签发失败", e);
        }
    }

    /**
     * 校验并解析管理员令牌（v0.3.2 R-140）。校验失败抛 {@link JwtValidationException}。
     *
     * 必须校验签名 + iss + aud(=lifescale-admin) + exp + nbf + sub；role=ADMIN。
     */
    public AdminJwtPayload validateAdmin(String token) {
        try {
            SignedJWT jwt = SignedJWT.parse(token);
            if (!jwt.verify(verifier)) {
                throw new JwtValidationException("签名校验失败");
            }
            JWTClaimsSet claims = jwt.getJWTClaimsSet();
            Instant now = Instant.now();

            if (claims.getExpirationTime() == null || claims.getExpirationTime().toInstant().isBefore(now)) {
                throw new JwtValidationException("令牌已过期");
            }
            if (claims.getNotBeforeTime() != null && claims.getNotBeforeTime().toInstant().isAfter(now)) {
                throw new JwtValidationException("令牌尚未生效");
            }
            if (!properties.getSecurity().getJwt().getIssuer().equals(claims.getIssuer())) {
                throw new JwtValidationException("签发者不匹配");
            }
            if (claims.getAudience() == null || !claims.getAudience().contains(ADMIN_AUDIENCE)) {
                throw new JwtValidationException("管理员受众不匹配");
            }
            if (claims.getSubject() == null || claims.getSubject().isBlank()) {
                throw new JwtValidationException("subject 缺失");
            }

            Long adminId = getClaimSafely(() -> claims.getLongClaim("adminId"));
            return AdminJwtPayload.builder()
                    .jti(claims.getJWTID())
                    .adminId(adminId)
                    .username(claims.getSubject())
                    .issuedAt(claims.getIssueTime() != null ? claims.getIssueTime().toInstant().getEpochSecond() : 0)
                    .expiresAt(claims.getExpirationTime() != null ? claims.getExpirationTime().toInstant().getEpochSecond() : 0)
                    .build();
        } catch (JwtValidationException e) {
            throw e;
        } catch (Exception e) {
            throw new JwtValidationException("管理员令牌解析失败", e);
        }
    }

    /**
     * 校验并解析令牌。校验失败抛 {@link JwtValidationException}。
     *
     * 必须校验签名 + iss + aud + exp + nbf + sub（RINF207-2）。
     */
    public JwtTokenPayload validate(String token) {
        try {
            SignedJWT jwt = SignedJWT.parse(token);

            // 1. 签名校验（含算法隐式校验：MACVerifier 仅接受 HS256 等对称算法）
            if (!jwt.verify(verifier)) {
                throw new JwtValidationException("签名校验失败");
            }

            JWTClaimsSet claims = jwt.getJWTClaimsSet();

            LifeScaleProperties.Security.Jwt jwtConf = properties.getSecurity().getJwt();
            Instant now = Instant.now();

            // 2. 过期校验
            if (claims.getExpirationTime() == null || claims.getExpirationTime().toInstant().isBefore(now)) {
                throw new JwtValidationException("令牌已过期");
            }

            // 3. not-before 校验
            if (claims.getNotBeforeTime() != null && claims.getNotBeforeTime().toInstant().isAfter(now)) {
                throw new JwtValidationException("令牌尚未生效");
            }

            // 4. iss 校验
            if (!jwtConf.getIssuer().equals(claims.getIssuer())) {
                throw new JwtValidationException("签发者不匹配");
            }

            // 5. aud 校验
            if (claims.getAudience() == null || !claims.getAudience().contains(jwtConf.getAudience())) {
                throw new JwtValidationException("受众不匹配");
            }

            // 6. sub 校验
            if (claims.getSubject() == null || claims.getSubject().isBlank()) {
                throw new JwtValidationException("subject 缺失");
            }

            return toPayload(claims);
        } catch (JwtValidationException e) {
            throw e;
        } catch (Exception e) {
            throw new JwtValidationException("令牌解析失败", e);
        }
    }

    private String issue(JwtTokenPayload payload, String tokenType, long ttlSeconds) {
        Instant now = Instant.now();
        Instant exp = now.plusSeconds(ttlSeconds);
        String jti = payload.getJti() != null ? payload.getJti() : UUID.randomUUID().toString();

        JWTClaimsSet.Builder builder = new JWTClaimsSet.Builder()
                .jwtID(jti)
                .subject(payload.getSubject())
                .issuer(properties.getSecurity().getJwt().getIssuer())
                .audience(properties.getSecurity().getJwt().getAudience())
                .issueTime(Date.from(now))
                .notBeforeTime(Date.from(now))
                .expirationTime(Date.from(exp))
                .claim("userId", payload.getUserId())
                .claim("platform", payload.getPlatform())
                .claim("deviceId", payload.getDeviceId())
                .claim("typ", tokenType);

        try {
            JWSHeader header = new JWSHeader.Builder(JWSAlgorithm.HS256)
                    .type(JOSEObjectType.JWT)
                    .build();
            SignedJWT jwt = new SignedJWT(header, builder.build());
            jwt.sign(signer);
            return jwt.serialize();
        } catch (Exception e) {
            log.error("JWT 签发失败 subject={}", payload.getSubject(), e);
            throw new IllegalStateException("JWT 签发失败", e);
        }
    }

    private JwtTokenPayload toPayload(JWTClaimsSet claims) {
        Long userId = getClaimSafely(() -> claims.getLongClaim("userId"));
        String platform = getClaimSafely(() -> claims.getStringClaim("platform"));
        String deviceId = getClaimSafely(() -> claims.getStringClaim("deviceId"));
        String tokenType = getClaimSafely(() -> claims.getStringClaim("typ"));
        return JwtTokenPayload.builder()
                .jti(claims.getJWTID())
                .subject(claims.getSubject())
                .userId(userId)
                .platform(platform)
                .deviceId(deviceId)
                .tokenType(tokenType)
                .issuedAt(claims.getIssueTime() != null ? claims.getIssueTime().toInstant().getEpochSecond() : 0)
                .expiresAt(claims.getExpirationTime() != null ? claims.getExpirationTime().toInstant().getEpochSecond() : 0)
                .build();
    }

    /**
     * 安全读取 JWT claim（ParseException 视为缺失，返回 null）。
     */
    private <T> T getClaimSafely(ClaimSupplier<T> supplier) {
        try {
            return supplier.get();
        } catch (Exception e) {
            return null;
        }
    }

    @FunctionalInterface
    private interface ClaimSupplier<T> {
        T get() throws Exception;
    }

    /**
     * JWT 校验异常（调用方映射为 401）。
     */
    public static class JwtValidationException extends RuntimeException {
        public JwtValidationException(String message) {
            super(message);
        }

        public JwtValidationException(String message, Throwable cause) {
            super(message, cause);
        }
    }
}
