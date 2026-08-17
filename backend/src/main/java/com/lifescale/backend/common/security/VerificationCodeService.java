package com.lifescale.backend.common.security;

import com.lifescale.backend.common.config.LifeScaleProperties;
import com.lifescale.backend.common.redis.RedisKeys;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.data.redis.core.StringRedisTemplate;
import org.springframework.security.crypto.password.PasswordEncoder;
import org.springframework.stereotype.Service;

import java.security.SecureRandom;
import java.time.Duration;

/**
 * 邮箱验证码服务（RINF207-4 / RINF207-5 / G6）。
 *
 * 规范落地（redis 规范 §3）：
 * - 验证码存哈希不存明文：SET lifescale:auth:code:{email} <hashedCode> EX 600；
 * - 校验成功立即删除（一次性）；
 * - 校验失败次数累加，达上限（5）作废要求重取；
 * - TTL 10 分钟。
 */
@Slf4j
@Service
@RequiredArgsConstructor
public class VerificationCodeService {

    private static final SecureRandom RANDOM = new SecureRandom();

    private final StringRedisTemplate redisTemplate;
    private final PasswordEncoder passwordEncoder;
    private final LifeScaleProperties properties;

    /**
     * 生成 6 位数字验证码并哈希存 Redis，返回明文（仅供发送，不落库）。
     *
     * @param email 规范化后的邮箱
     * @return 明文验证码（调用方应只用于发邮件/控制台打印，不记录日志）
     */
    public String generateAndStore(String email) {
        String code = generateCode(properties.getSecurity().getVerification().getCodeLength());
        String hashed = passwordEncoder.encode(code);
        redisTemplate.opsForValue().set(
                RedisKeys.verificationCode(email),
                hashed,
                Duration.ofSeconds(properties.getSecurity().getVerification().getCodeTtl())
        );
        return code;
    }

    /**
     * 校验验证码。
     *
     * @return true 校验成功（已删除，一次性）；false 校验失败（失败次数累加，达上限作废）
     */
    public boolean verify(String email, String inputCode) {
        String key = RedisKeys.verificationCode(email);
        String hashed = redisTemplate.opsForValue().get(key);
        if (hashed == null) {
            // 验证码不存在或已过期
            return false;
        }

        if (!passwordEncoder.matches(inputCode, hashed)) {
            // 校验失败：累加失败次数
            int attempts = incrementFailAttempts(email);
            if (attempts >= properties.getSecurity().getVerification().getMaxFailAttempts()) {
                // 达上限作废该码
                redisTemplate.delete(key);
                redisTemplate.delete(failAttemptKey(email));
                log.warn("验证码失败次数达上限，作废 email={}", maskEmail(email));
            }
            return false;
        }

        // 校验成功：立即删除（一次性）+ 清空失败计数
        redisTemplate.delete(key);
        redisTemplate.delete(failAttemptKey(email));
        return true;
    }

    /**
     * 失败次数（用于审计/调试）。
     */
    public int getFailAttempts(String email) {
        String val = redisTemplate.opsForValue().get(failAttemptKey(email));
        return val == null ? 0 : Integer.parseInt(val);
    }

    /**
     * 判断当前邮箱是否已生成有效验证码（用于"是否已有未过期验证码"判断）。
     */
    public boolean hasActiveCode(String email) {
        Boolean exists = redisTemplate.hasKey(RedisKeys.verificationCode(email));
        return Boolean.TRUE.equals(exists);
    }

    private int incrementFailAttempts(String email) {
        String key = failAttemptKey(email);
        Long count = redisTemplate.opsForValue().increment(key);
        if (count != null && count == 1L) {
            redisTemplate.expire(key, Duration.ofSeconds(RedisKeys.TTL_ATTEMPT));
        }
        return count == null ? 0 : count.intValue();
    }

    private String failAttemptKey(String email) {
        return RedisKeys.PREFIX + ":" + RedisKeys.BIZ_AUTH + ":code-fail:" + email;
    }

    private String generateCode(int length) {
        StringBuilder sb = new StringBuilder(length);
        for (int i = 0; i < length; i++) {
            sb.append(RANDOM.nextInt(10));
        }
        return sb.toString();
    }

    /**
     * 邮箱脱敏（日志/审计不记完整邮箱，按需使用）。
     */
    private String maskEmail(String email) {
        if (email == null) {
            return "null";
        }
        int at = email.indexOf('@');
        if (at <= 1) {
            return email;
        }
        return email.charAt(0) + "***" + email.substring(at);
    }
}
