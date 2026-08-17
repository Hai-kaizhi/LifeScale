package com.lifescale.backend.common.security;

import com.lifescale.backend.common.config.LifeScaleProperties;
import com.lifescale.backend.common.redis.RedisKeys;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.data.redis.core.StringRedisTemplate;
import org.springframework.data.redis.core.script.DefaultRedisScript;
import org.springframework.core.io.ClassPathResource;
import org.springframework.scripting.support.ResourceScriptSource;
import org.springframework.stereotype.Component;

import jakarta.annotation.PostConstruct;
import java.time.LocalDate;
import java.time.format.DateTimeFormatter;
import java.util.concurrent.TimeUnit;

/**
 * 多维限频器（RINF207-5 / G6）。
 *
 * 维度：
 * - 同邮箱 60 秒内 ≤1 条（发送冷却）；
 * - 同账号每日上限；
 * - 同 IP 每日上限。
 *
 * 实现：
 * - 冷却用独立 key + SET NX EX（原子）；
 * - 每日计数用 Lua 脚本原子 INCR+EXPIRE，避免并发竞态（redis 规范 §3）。
 */
@Slf4j
@Component
@RequiredArgsConstructor
public class RateLimiter {

    private static final DateTimeFormatter DAY_FMT = DateTimeFormatter.ofPattern("yyyyMMdd");

    private final StringRedisTemplate redisTemplate;
    private final LifeScaleProperties properties;

    private DefaultRedisScript<Long> rateLimitScript;

    @PostConstruct
    public void init() {
        rateLimitScript = new DefaultRedisScript<>();
        rateLimitScript.setScriptSource(new ResourceScriptSource(new ClassPathResource("redis/rate_limit.lua")));
        rateLimitScript.setResultType(Long.class);
    }

    /**
     * 校验发送验证码的限频（三维度全部通过才放行）。
     *
     * @param email 规范化邮箱
     * @param ip    客户端 IP
     * @return true 放行；false 触发限频
     */
    public SendLimitResult checkSendLimit(String email, String ip) {
        // 1. 同邮箱 60 秒冷却
        String cooldownKey = RedisKeys.sendCooldown(email);
        Boolean acquired = redisTemplate.opsForValue().setIfAbsent(
                cooldownKey, "1",
                properties.getSecurity().getRateLimit().getEmailCooldownSeconds(),
                TimeUnit.SECONDS
        );
        if (!Boolean.TRUE.equals(acquired)) {
            return SendLimitResult.cooldown();
        }

        String dayKey = LocalDate.now().format(DAY_FMT);

        // 2. 同账号每日上限
        Long emailDaily = tryIncrement(
                RedisKeys.dailySendLimit(email, dayKey),
                properties.getSecurity().getRateLimit().getEmailDailyLimit(),
                RedisKeys.TTL_DAILY
        );
        if (emailDaily == null || emailDaily == 0L) {
            return SendLimitResult.dailyAccountLimit();
        }

        // 3. 同 IP 每日上限
        Long ipDaily = tryIncrement(
                RedisKeys.ipDailySendLimit(ip, dayKey),
                properties.getSecurity().getRateLimit().getIpDailyLimit(),
                RedisKeys.TTL_DAILY
        );
        if (ipDaily == null || ipDaily == 0L) {
            return SendLimitResult.dailyIpLimit();
        }

        return SendLimitResult.pass();
    }

    /**
     * 释放冷却（发送失败时回退冷却，允许重试）。
     */
    public void releaseCooldown(String email) {
        redisTemplate.delete(RedisKeys.sendCooldown(email));
    }

    /**
     * 登录失败计数累加（用于失败锁定，R-132 登录时使用）。
     */
    public long incrementLoginAttempt(String email) {
        String key = RedisKeys.loginAttempt(email);
        Long count = redisTemplate.opsForValue().increment(key);
        if (count != null && count == 1L) {
            redisTemplate.expire(key, RedisKeys.TTL_ATTEMPT, TimeUnit.SECONDS);
        }
        return count == null ? 0 : count;
    }

    /**
     * 清空登录失败计数（登录成功时）。
     */
    public void resetLoginAttempt(String email) {
        redisTemplate.delete(RedisKeys.loginAttempt(email));
    }

    public long getLoginAttempts(String email) {
        String val = redisTemplate.opsForValue().get(RedisKeys.loginAttempt(email));
        return val == null ? 0 : Long.parseLong(val);
    }

    /**
     * Lua 原子计数：返回 1=允许，0=拒绝。
     */
    private Long tryIncrement(String key, int limit, long ttl) {
        return redisTemplate.execute(
                rateLimitScript,
                null,
                key,
                String.valueOf(limit),
                String.valueOf(ttl)
        );
    }

    /**
     * 限频校验结果。
     *
     * @param permitted 是否放行
     * @param reason    拒绝原因（放行时为 null）
     */
    public record SendLimitResult(boolean permitted, String reason) {
        public static SendLimitResult pass() {
            return new SendLimitResult(true, null);
        }

        public static SendLimitResult cooldown() {
            return new SendLimitResult(false, "email-cooldown");
        }

        public static SendLimitResult dailyAccountLimit() {
            return new SendLimitResult(false, "account-daily-limit");
        }

        public static SendLimitResult dailyIpLimit() {
            return new SendLimitResult(false, "ip-daily-limit");
        }
    }
}
