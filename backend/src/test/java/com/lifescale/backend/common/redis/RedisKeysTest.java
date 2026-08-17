package com.lifescale.backend.common.redis;

import org.junit.jupiter.api.DisplayName;
import org.junit.jupiter.api.Test;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertTrue;

/**
 * Redis key 模板测试（redis 规范 §1）。
 *
 * 覆盖规则：
 * - key 模板 lifescale:<biz>:<type>:<id>；
 * - 全小写、无空格无中文；
 * - TTL 值符合规范（验证码 10min、冷却 60s）。
 */
@DisplayName("Redis key 模板 RedisKeys")
class RedisKeysTest {

    @Test
    @DisplayName("验证码 key 格式：lifescale:auth:code:{email}")
    void verificationCodeKeyFormat() {
        String key = RedisKeys.verificationCode("user@example.com");
        assertEquals("lifescale:auth:code:user@example.com", key);
    }

    @Test
    @DisplayName("发信冷却 key 格式：lifescale:auth:cooldown:{email}")
    void sendCooldownKeyFormat() {
        assertEquals("lifescale:auth:cooldown:user@example.com", RedisKeys.sendCooldown("user@example.com"));
    }

    @Test
    @DisplayName("登录失败计数 key 格式：lifescale:auth:attempt:{email}")
    void loginAttemptKeyFormat() {
        assertEquals("lifescale:auth:attempt:user@example.com", RedisKeys.loginAttempt("user@example.com"));
    }

    @Test
    @DisplayName("会话 key 格式：lifescale:session:{jti}")
    void sessionKeyFormat() {
        assertEquals("lifescale:session:abc-123", RedisKeys.session("abc-123"));
    }

    @Test
    @DisplayName("每日计数 key 含日期分段")
    void dailyKeyContainsDate() {
        String key = RedisKeys.dailySendLimit("user@example.com", "20260807");
        assertTrue(key.contains("20260807"));
        assertTrue(key.startsWith("lifescale:auth:daily:"));
    }

    @Test
    @DisplayName("IP 每日计数 key 含 IP 与日期")
    void ipDailyKeyContainsIpAndDate() {
        String key = RedisKeys.ipDailySendLimit("127.0.0.1", "20260807");
        assertTrue(key.contains("127.0.0.1"));
        assertTrue(key.contains("20260807"));
        assertTrue(key.startsWith("lifescale:auth:ip:daily:"));
    }

    @Test
    @DisplayName("TTL 值符合规范：验证码 600s、冷却 60s")
    void ttlValuesMatchSpec() {
        assertEquals(600L, RedisKeys.TTL_CODE, "验证码 TTL 应为 600s（10分钟）");
        assertEquals(60L, RedisKeys.TTL_COOLDOWN, "冷却 TTL 应为 60s");
        assertEquals(900L, RedisKeys.TTL_ATTEMPT, "失败计数 TTL 应为 900s（15分钟）");
    }

    @Test
    @DisplayName("所有 key 以项目前缀 lifescale: 开头")
    void allKeysStartWithPrefix() {
        assertTrue(RedisKeys.verificationCode("a@b.com").startsWith("lifescale:"));
        assertTrue(RedisKeys.sendCooldown("a@b.com").startsWith("lifescale:"));
        assertTrue(RedisKeys.loginAttempt("a@b.com").startsWith("lifescale:"));
        assertTrue(RedisKeys.session("jti").startsWith("lifescale:"));
    }
}
