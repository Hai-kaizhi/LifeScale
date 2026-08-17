package com.lifescale.backend.common.security;

import com.lifescale.backend.common.config.LifeScaleProperties;
import com.lifescale.backend.common.redis.RedisKeys;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.DisplayName;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.extension.ExtendWith;
import org.mockito.Mock;
import org.mockito.junit.jupiter.MockitoExtension;
import org.springframework.data.redis.core.StringRedisTemplate;
import org.springframework.data.redis.core.ValueOperations;
import org.springframework.data.redis.core.script.RedisScript;

import java.util.concurrent.TimeUnit;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertTrue;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.anyLong;
import static org.mockito.ArgumentMatchers.anyString;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.Mockito.never;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

/**
 * 多维限频器测试（RINF207-5 / G6）。
 *
 * 覆盖规则：
 * - 同邮箱 60 秒冷却（SET NX）；
 * - 同账号每日上限（Lua 计数）；
 * - 同 IP 每日上限（Lua 计数）；
 * - 冷却触发时拒绝；
 * - 释放冷却。
 */
@DisplayName("多维限频 RateLimiter")
@ExtendWith(MockitoExtension.class)
class RateLimiterTest {

    @Mock
    private StringRedisTemplate redisTemplate;

    @Mock
    private ValueOperations<String, String> valueOps;

    private RateLimiter rateLimiter;

    @BeforeEach
    void setUp() {
        LifeScaleProperties properties = new LifeScaleProperties();
        properties.getSecurity().getRateLimit().setEmailCooldownSeconds(60);
        properties.getSecurity().getRateLimit().setEmailDailyLimit(20);
        properties.getSecurity().getRateLimit().setIpDailyLimit(100);
        rateLimiter = new RateLimiter(redisTemplate, properties);
        rateLimiter.init();
    }

    @Test
    @DisplayName("三维度全部通过：返回 allowed")
    void allDimensionsPassReturnsAllowed() {
        String email = "user@example.com";
        String ip = "127.0.0.1";

        when(redisTemplate.opsForValue()).thenReturn(valueOps);
        when(valueOps.setIfAbsent(eq(RedisKeys.sendCooldown(email)), eq("1"), eq(60L), eq(TimeUnit.SECONDS)))
                .thenReturn(true);
        when(redisTemplate.execute(any(RedisScript.class), any(), anyString(), anyString(), anyString()))
                .thenReturn(1L);  // 每日计数未超限

        RateLimiter.SendLimitResult result = rateLimiter.checkSendLimit(email, ip);

        assertTrue(result.permitted());
    }

    @Test
    @DisplayName("同邮箱 60 秒冷却内：返回 cooldown 拒绝")
    void emailCooldownRejects() {
        String email = "user@example.com";
        when(valueOps.setIfAbsent(eq(RedisKeys.sendCooldown(email)), eq("1"), eq(60L), eq(TimeUnit.SECONDS)))
                .thenReturn(false);

        when(redisTemplate.opsForValue()).thenReturn(valueOps);

        RateLimiter.SendLimitResult result = rateLimiter.checkSendLimit(email, "127.0.0.1");

        assertFalse(result.permitted());
        assertEquals("email-cooldown", result.reason());
        // 冷却触发不应继续检查每日计数
        verify(redisTemplate, never()).execute(any(RedisScript.class), any(), any());
    }

    @Test
    @DisplayName("同账号每日上限触发：返回 account-daily-limit 拒绝")
    void accountDailyLimitRejects() {
        String email = "user@example.com";
        when(redisTemplate.opsForValue()).thenReturn(valueOps);
        when(valueOps.setIfAbsent(anyString(), anyString(), anyLong(), eq(TimeUnit.SECONDS))).thenReturn(true);
        when(redisTemplate.execute(any(RedisScript.class), any(), anyString(), anyString(), anyString()))
                .thenReturn(0L);  // 账号每日超限

        RateLimiter.SendLimitResult result = rateLimiter.checkSendLimit(email, "127.0.0.1");

        assertFalse(result.permitted());
        assertEquals("account-daily-limit", result.reason());
    }

    @Test
    @DisplayName("同 IP 每日上限触发：返回 ip-daily-limit 拒绝")
    void ipDailyLimitRejects() {
        String email = "user@example.com";
        when(redisTemplate.opsForValue()).thenReturn(valueOps);
        when(valueOps.setIfAbsent(anyString(), anyString(), anyLong(), eq(TimeUnit.SECONDS))).thenReturn(true);
        // 第一次 execute（账号维度）返回 1（通过），第二次（IP 维度）返回 0（拒绝）
        when(redisTemplate.execute(any(RedisScript.class), any(), anyString(), anyString(), anyString()))
                .thenReturn(1L, 0L);

        RateLimiter.SendLimitResult result = rateLimiter.checkSendLimit(email, "127.0.0.1");

        assertFalse(result.permitted());
        assertEquals("ip-daily-limit", result.reason());
    }

    @Test
    @DisplayName("releaseCooldown 删除冷却 key")
    void releaseCooldownDeletesKey() {
        String email = "user@example.com";
        rateLimiter.releaseCooldown(email);
        verify(redisTemplate).delete(RedisKeys.sendCooldown(email));
    }

    @Test
    @DisplayName("incrementLoginAttempt 累加并设 TTL")
    void incrementLoginAttemptSetsTtlOnFirst() {
        String email = "user@example.com";
        when(redisTemplate.opsForValue()).thenReturn(valueOps);
        when(valueOps.increment(RedisKeys.loginAttempt(email))).thenReturn(1L);

        long count = rateLimiter.incrementLoginAttempt(email);

        assertEquals(1L, count);
        verify(redisTemplate).expire(eq(RedisKeys.loginAttempt(email)), anyLong(), eq(TimeUnit.SECONDS));
    }

    @Test
    @DisplayName("resetLoginAttempt 删除计数 key")
    void resetLoginAttemptDeletesKey() {
        rateLimiter.resetLoginAttempt("user@example.com");
        verify(redisTemplate).delete(RedisKeys.loginAttempt("user@example.com"));
    }

    @Test
    @DisplayName("getLoginAttempts 无记录返回 0")
    void getLoginAttemptsZeroWhenAbsent() {
        when(redisTemplate.opsForValue()).thenReturn(valueOps);
        when(valueOps.get(RedisKeys.loginAttempt("user@example.com"))).thenReturn(null);

        assertEquals(0L, rateLimiter.getLoginAttempts("user@example.com"));
    }
}
