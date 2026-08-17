package com.lifescale.backend.common.security;

import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.DisplayName;
import org.junit.jupiter.api.Test;
import org.springframework.security.crypto.bcrypt.BCryptPasswordEncoder;

import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertNotEquals;
import static org.junit.jupiter.api.Assertions.assertTrue;

/**
 * 密码服务测试（RINF207-1 / G5）。
 *
 * 覆盖规则：
 * - bcrypt 抗暴力破解哈希；
 * - 每密码独立随机盐（同一明文两次哈希结果不同）；
 * - 登录校验比对哈希；
 * - 禁止明文存储（哈希结果 ≠ 明文）。
 */
@DisplayName("密码服务 PasswordService")
class PasswordServiceTest {

    private PasswordService passwordService;

    @BeforeEach
    void setUp() {
        BCryptPasswordEncoder encoder = new BCryptPasswordEncoder(10);
        passwordService = new PasswordService(encoder);
    }

    @Test
    @DisplayName("encode 生成 bcrypt 哈希，与明文不同")
    void encodeProducesHashDifferentFromRaw() {
        String raw = "Abcd1234xy";
        String hashed = passwordService.encode(raw);

        assertNotEquals(raw, hashed);
        assertTrue(hashed.startsWith("$2a$") || hashed.startsWith("$2b$"));
    }

    @Test
    @DisplayName("matches 正确密码返回 true")
    void matchesCorrectPassword() {
        String raw = "Abcd1234xy";
        String hashed = passwordService.encode(raw);

        assertTrue(passwordService.matches(raw, hashed));
    }

    @Test
    @DisplayName("matches 错误密码返回 false")
    void matchesWrongPassword() {
        String hashed = passwordService.encode("Abcd1234xy");

        assertFalse(passwordService.matches("wrong-password", hashed));
    }

    @Test
    @DisplayName("每密码独立随机盐：同一明文两次哈希结果不同")
    void samePasswordProducesDifferentHash() {
        String raw = "Abcd1234xy";
        String hash1 = passwordService.encode(raw);
        String hash2 = passwordService.encode(raw);

        assertNotEquals(hash1, hash2, "bcrypt 应使用独立随机盐，同一明文两次哈希必须不同");
        // 但两个哈希都能匹配同一明文
        assertTrue(passwordService.matches(raw, hash1));
        assertTrue(passwordService.matches(raw, hash2));
    }

    @Test
    @DisplayName("matches 空值返回 false，不抛异常")
    void matchesNullReturnsFalse() {
        assertFalse(passwordService.matches(null, "$2a$10$xxx"));
        assertFalse(passwordService.matches("abc", null));
        assertFalse(passwordService.matches(null, null));
    }

    @Test
    @DisplayName("work factor 10：哈希验证耗时合理（间接验证强度）")
    void bcryptWorkFactor10() {
        // BCryptPasswordEncoder(10) 标识符验证
        String hashed = passwordService.encode("test");
        // $2a$10$ 中的 10 即 work factor
        assertTrue(hashed.startsWith("$2a$10$") || hashed.startsWith("$2b$10$"),
                "work factor 应为 10");
    }
}
