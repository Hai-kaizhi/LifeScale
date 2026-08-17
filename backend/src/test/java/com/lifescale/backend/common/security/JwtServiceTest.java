package com.lifescale.backend.common.security;

import com.lifescale.backend.common.config.LifeScaleProperties;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.DisplayName;
import org.junit.jupiter.api.Test;

import java.util.UUID;

import static org.junit.jupiter.api.Assertions.assertDoesNotThrow;
import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertNotEquals;
import static org.junit.jupiter.api.Assertions.assertNotNull;
import static org.junit.jupiter.api.Assertions.assertThrows;
import static org.junit.jupiter.api.Assertions.assertTrue;

/**
 * JWT 服务测试（RINF207-2 / java-springboot 规范 §4.2）。
 *
 * 覆盖规则：
 * - HS256 算法，禁用 alg:none；
 * - 密钥 ≥256bit；
 * - 校验签名 + iss + aud + exp + nbf + sub，缺一不可，失败抛异常；
 * - access token TTL ≤30min。
 */
@DisplayName("JWT 服务 JwtService")
class JwtServiceTest {

    private static final String VALID_SECRET = "lifescale-test-jwt-secret-key-must-be-at-least-256-bits-long-for-hs256";

    private JwtService jwtService;

    @BeforeEach
    void setUp() {
        LifeScaleProperties properties = new LifeScaleProperties();
        properties.getSecurity().getJwt().setSecret(VALID_SECRET);
        properties.getSecurity().getJwt().setAccessTokenTtl(1800);
        properties.getSecurity().getJwt().setRefreshTokenTtl(2592000);
        properties.getSecurity().getJwt().setIssuer("lifescale");
        properties.getSecurity().getJwt().setAudience("lifescale-client");
        jwtService = new JwtService(properties);
        jwtService.init();
    }

    private JwtTokenPayload samplePayload() {
        return JwtTokenPayload.builder()
                .subject(UUID.randomUUID().toString())
                .userId(1L)
                .platform("DESKTOP")
                .deviceId("device-001")
                .build();
    }

    @Test
    @DisplayName("签发并校验 access token：成功解析回 payload")
    void issueAndValidateAccessToken() {
        JwtTokenPayload payload = samplePayload();
        String token = jwtService.issueAccessToken(payload);

        JwtTokenPayload parsed = assertDoesNotThrow(() -> jwtService.validate(token));
        assertEquals(payload.getSubject(), parsed.getSubject());
        assertEquals(payload.getUserId(), parsed.getUserId());
        assertEquals(payload.getPlatform(), parsed.getPlatform());
        assertEquals("ACCESS", parsed.getTokenType());
        assertNotNull(parsed.getJti());
    }

    @Test
    @DisplayName("签发并校验 refresh token：类型为 REFRESH")
    void issueRefreshTokenType() {
        String token = jwtService.issueRefreshToken(samplePayload());
        JwtTokenPayload parsed = jwtService.validate(token);
        assertEquals("REFRESH", parsed.getTokenType());
    }

    @Test
    @DisplayName("篡改签名：校验失败抛 JwtValidationException")
    void tamperedSignatureRejected() {
        String token = jwtService.issueAccessToken(samplePayload());
        // 篡改最后一段（签名）
        String tampered = token.substring(0, token.length() - 4) + "AAAA";
        assertThrows(JwtService.JwtValidationException.class, () -> jwtService.validate(tampered));
    }

    @Test
    @DisplayName("过期 token：校验失败")
    void expiredTokenRejected() {
        LifeScaleProperties properties = new LifeScaleProperties();
        properties.getSecurity().getJwt().setSecret(VALID_SECRET);
        properties.getSecurity().getJwt().setAccessTokenTtl(-10); // 已过期
        properties.getSecurity().getJwt().setIssuer("lifescale");
        properties.getSecurity().getJwt().setAudience("lifescale-client");
        JwtService expiredService = new JwtService(properties);
        expiredService.init();

        String token = expiredService.issueAccessToken(samplePayload());
        assertThrows(JwtService.JwtValidationException.class, () -> jwtService.validate(token));
    }

    @Test
    @DisplayName("iss 不匹配：校验失败")
    void wrongIssuerRejected() {
        LifeScaleProperties properties = new LifeScaleProperties();
        properties.getSecurity().getJwt().setSecret(VALID_SECRET);
        properties.getSecurity().getJwt().setIssuer("wrong-issuer");
        properties.getSecurity().getJwt().setAudience("lifescale-client");
        JwtService otherIssuer = new JwtService(properties);
        otherIssuer.init();

        String token = otherIssuer.issueAccessToken(samplePayload());
        assertThrows(JwtService.JwtValidationException.class, () -> jwtService.validate(token));
    }

    @Test
    @DisplayName("aud 不匹配：校验失败")
    void wrongAudienceRejected() {
        LifeScaleProperties properties = new LifeScaleProperties();
        properties.getSecurity().getJwt().setSecret(VALID_SECRET);
        properties.getSecurity().getJwt().setIssuer("lifescale");
        properties.getSecurity().getJwt().setAudience("wrong-audience");
        JwtService otherAud = new JwtService(properties);
        otherAud.init();

        String token = otherAud.issueAccessToken(samplePayload());
        assertThrows(JwtService.JwtValidationException.class, () -> jwtService.validate(token));
    }

    @Test
    @DisplayName("密钥不足 256bit：拒绝启动")
    void shortSecretRejectsStartup() {
        LifeScaleProperties properties = new LifeScaleProperties();
        properties.getSecurity().getJwt().setSecret("too-short");
        JwtService service = new JwtService(properties);
        assertThrows(IllegalStateException.class, service::init);
    }

    @Test
    @DisplayName("access token TTL ≤30 分钟")
    void accessTokenTtlNotExceeds30Min() {
        // 1800s = 30min，满足 ≤30min
        LifeScaleProperties properties = new LifeScaleProperties();
        properties.getSecurity().getJwt().setSecret(VALID_SECRET);
        assertTrue(properties.getSecurity().getJwt().getAccessTokenTtl() <= 1800);
    }

    @Test
    @DisplayName("无效 token 字符串：校验失败")
    void invalidTokenStringRejected() {
        assertThrows(JwtService.JwtValidationException.class, () -> jwtService.validate("not.a.valid.jwt"));
        assertThrows(JwtService.JwtValidationException.class, () -> jwtService.validate("garbage"));
    }

    @Test
    @DisplayName("每次签发生成唯一 jti")
    void eachIssueGeneratesUniqueJti() {
        JwtTokenPayload payload = samplePayload();
        String t1 = jwtService.issueAccessToken(payload);
        String t2 = jwtService.issueAccessToken(payload);

        JwtTokenPayload p1 = jwtService.validate(t1);
        JwtTokenPayload p2 = jwtService.validate(t2);
        assertNotEquals(p1.getJti(), p2.getJti());
    }
}
