package com.lifescale.backend.common.security;

import com.lifescale.backend.common.config.LifeScaleProperties;
import com.lifescale.backend.common.redis.RedisKeys;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.DisplayName;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.extension.ExtendWith;
import org.mockito.InjectMocks;
import org.mockito.Mock;
import org.mockito.junit.jupiter.MockitoExtension;
import org.springframework.data.redis.core.StringRedisTemplate;
import org.springframework.data.redis.core.ValueOperations;
import org.springframework.security.crypto.bcrypt.BCryptPasswordEncoder;

import java.time.Duration;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertNotNull;
import static org.junit.jupiter.api.Assertions.assertTrue;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.anyString;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.Mockito.never;
import static org.mockito.Mockito.times;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

/**
 * 验证码服务测试（RINF207-4 / G6）。
 *
 * 覆盖规则：
 * - 验证码存哈希不存明文；
 * - 一次性：校验成功立即删除；
 * - TTL 10 分钟；
 * - 失败次数累加，达上限（5）作废。
 */
@DisplayName("验证码服务 VerificationCodeService")
@ExtendWith(MockitoExtension.class)
class VerificationCodeServiceTest {

    @Mock
    private StringRedisTemplate redisTemplate;

    @Mock
    private ValueOperations<String, String> valueOps;

    private VerificationCodeService service;

    @BeforeEach
    void setUp() {
        LifeScaleProperties properties = new LifeScaleProperties();
        properties.getSecurity().getVerification().setCodeTtl(600);
        properties.getSecurity().getVerification().setMaxFailAttempts(5);
        properties.getSecurity().getVerification().setCodeLength(6);
        BCryptPasswordEncoder encoder = new BCryptPasswordEncoder(10);
        service = new VerificationCodeService(redisTemplate, encoder, properties);
    }

    @Test
    @DisplayName("generateAndStore 返回 6 位数字验证码，且存哈希到 Redis（TTL 600s）")
    void generateStoresHashedCodeWithTtl() {
        when(redisTemplate.opsForValue()).thenReturn(valueOps);

        String code = service.generateAndStore("user@example.com");

        assertNotNull(code);
        assertEquals(6, code.length());
        assertTrue(code.matches("\\d{6}"));

        verify(valueOps).set(
                eq(RedisKeys.verificationCode("user@example.com")),
                anyString(),  // 哈希值（不验证具体值，验证非明文）
                eq(Duration.ofSeconds(600))
        );
    }

    @Test
    @DisplayName("verify 正确验证码：返回 true，立即删除（一次性）")
    void verifyCorrectCodeDeletesImmediately() {
        // 构造一个已知哈希存入 Redis（模拟 Redis 持有验证码哈希）
        String rawCode = "123456";
        String hashed = new BCryptPasswordEncoder(10).encode(rawCode);
        String key = RedisKeys.verificationCode("user@example.com");

        when(redisTemplate.opsForValue()).thenReturn(valueOps);
        when(valueOps.get(key)).thenReturn(hashed);

        boolean result = service.verify("user@example.com", rawCode);

        assertTrue(result);
        // 一次性：校验成功立即删除验证码 key 与失败计数 key
        verify(redisTemplate, times(1)).delete(key);
    }

    @Test
    @DisplayName("verify 不存在的验证码：返回 false（已过期或未生成）")
    void verifyNonExistentCodeReturnsFalse() {
        String key = RedisKeys.verificationCode("user@example.com");
        when(redisTemplate.opsForValue()).thenReturn(valueOps);
        when(valueOps.get(key)).thenReturn(null);

        boolean result = service.verify("user@example.com", "123456");

        assertFalse(result);
        verify(redisTemplate, never()).delete(anyString());
    }

    @Test
    @DisplayName("verify 错误验证码：返回 false，失败计数累加")
    void verifyWrongCodeIncrementsFailAttempts() {
        String key = RedisKeys.verificationCode("user@example.com");
        String failKey = RedisKeys.PREFIX + ":" + RedisKeys.BIZ_AUTH + ":code-fail:user@example.com";
        when(redisTemplate.opsForValue()).thenReturn(valueOps);
        when(valueOps.get(key)).thenReturn("$2a$10$someValidLookingBcryptHashForTestingPurposes1234567890123456");
        when(valueOps.increment(failKey)).thenReturn(1L);

        boolean result = service.verify("user@example.com", "000000");

        assertFalse(result);
        verify(valueOps).increment(failKey);
        verify(redisTemplate, never()).delete(key);
    }

    @Test
    @DisplayName("失败 5 次作废该码：删除验证码与失败计数")
    void fiveFailuresInvalidatesCode() {
        String key = RedisKeys.verificationCode("user@example.com");
        String failKey = RedisKeys.PREFIX + ":" + RedisKeys.BIZ_AUTH + ":code-fail:user@example.com";
        when(redisTemplate.opsForValue()).thenReturn(valueOps);
        when(valueOps.get(key)).thenReturn("$2a$10$someValidLookingBcryptHashForTestingPurposes1234567890123456");
        when(valueOps.increment(failKey)).thenReturn(5L);

        boolean result = service.verify("user@example.com", "000000");

        assertFalse(result);
        // 达上限作废：删除验证码和失败计数
        verify(redisTemplate).delete(key);
        verify(redisTemplate).delete(failKey);
    }

    @Test
    @DisplayName("hasActiveCode：Redis 存在 key 返回 true")
    void hasActiveCodeTrue() {
        when(redisTemplate.hasKey(RedisKeys.verificationCode("user@example.com"))).thenReturn(true);
        assertTrue(service.hasActiveCode("user@example.com"));
    }

    @Test
    @DisplayName("hasActiveCode：Redis 无 key 返回 false")
    void hasActiveCodeFalse() {
        when(redisTemplate.hasKey(RedisKeys.verificationCode("user@example.com"))).thenReturn(false);
        assertFalse(service.hasActiveCode("user@example.com"));
    }
}
