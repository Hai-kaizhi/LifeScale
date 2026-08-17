package com.lifescale.backend.common.security;

import com.lifescale.backend.common.redis.RedisKeys;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.data.redis.core.StringRedisTemplate;
import org.springframework.stereotype.Service;

import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.security.SecureRandom;
import java.time.Duration;
import java.util.HexFormat;

/**
 * 密码重置令牌服务（R-135 忘记密码）。
 *
 * 规范落地（redis 规范 §3 / 账号模块 §3）：
 * - 重置令牌 32 字节随机值（不可预测），转十六进制字符串返回给调用方；
 * - Redis 只存令牌哈希（SHA-256）映射到规范化邮箱，TTL 10 分钟；
 * - 一次性：校验成功立即删除；并发提交靠 GETDEL 原子取值保证单胜者（AC-D5-3-3）；
 * - 不落库明文令牌；日志不记录令牌原文。
 */
@Slf4j
@Service
@RequiredArgsConstructor
public class PasswordResetTokenService {

    private static final SecureRandom RANDOM = new SecureRandom();
    private static final int TOKEN_BYTES = 32;

    private final StringRedisTemplate redisTemplate;

    /**
     * 生成一次性密码重置令牌并存 Redis（哈希）。
     *
     * @param normalizedEmail 规范化后的邮箱（作为令牌关联的账号，供后续重置时查用户）
     * @return 明文令牌（仅供发送邮件，不记录日志）
     */
    public String generateAndStore(String normalizedEmail) {
        String token = generateToken();
        String tokenHash = sha256Hex(token);
        // value 存规范化邮箱：重置时凭令牌哈希反查账号
        redisTemplate.opsForValue().set(
                RedisKeys.passwordResetToken(tokenHash),
                normalizedEmail,
                Duration.ofSeconds(RedisKeys.TTL_RESET)
        );
        return token;
    }

    /**
     * 校验并消费重置令牌（一次性，GETDEL 原子保证并发单胜者）。
     *
     * @param inputToken 调用方提交的令牌明文
     * @return 令牌关联的规范化邮箱；令牌无效/过期/已被并发消费返回 null
     */
    public String verifyAndConsume(String inputToken) {
        if (inputToken == null || inputToken.isBlank()) {
            return null;
        }
        String tokenHash = sha256Hex(inputToken);
        String key = RedisKeys.passwordResetToken(tokenHash);
        // GETDEL：原子读取并删除，保证并发同一令牌只有一个请求拿到值（AC-D5-3-3 单胜者）
        String email = redisTemplate.opsForValue().getAndDelete(key);
        return email;
    }

    private String generateToken() {
        byte[] bytes = new byte[TOKEN_BYTES];
        RANDOM.nextBytes(bytes);
        return HexFormat.of().formatHex(bytes);
    }

    static String sha256Hex(String input) {
        try {
            MessageDigest digest = MessageDigest.getInstance("SHA-256");
            return HexFormat.of().formatHex(digest.digest(input.getBytes(StandardCharsets.UTF_8)));
        } catch (Exception e) {
            throw new IllegalStateException("SHA-256 不可用", e);
        }
    }
}
