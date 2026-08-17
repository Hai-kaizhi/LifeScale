package com.lifescale.backend.account.util;

import org.junit.jupiter.api.DisplayName;
import org.junit.jupiter.api.Test;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertNotEquals;
import static org.junit.jupiter.api.Assertions.assertNotNull;
import static org.junit.jupiter.api.Assertions.assertTrue;

/**
 * 内测码哈希工具测试（R-131）。
 */
@DisplayName("内测码哈希 BetaCodeHasher")
class BetaCodeHasherTest {

    @Test
    @DisplayName("hash 返回 64 字符 hex（SHA-256）")
    void hashReturnsSha256Hex() {
        String hash = BetaCodeHasher.hash("LS2026ABCD");
        assertNotNull(hash);
        assertEquals(64, hash.length(), "SHA-256 hex 应为 64 字符");
        assertTrue(hash.matches("[0-9a-f]{64}"), "应为小写 hex");
    }

    @Test
    @DisplayName("同一明文哈希一致")
    void sameInputSameHash() {
        String h1 = BetaCodeHasher.hash("LS2026ABCD");
        String h2 = BetaCodeHasher.hash("LS2026ABCD");
        assertEquals(h1, h2);
    }

    @Test
    @DisplayName("不同明文哈希不同")
    void differentInputDifferentHash() {
        String h1 = BetaCodeHasher.hash("LS2026ABCD");
        String h2 = BetaCodeHasher.hash("LS2026ABCE");
        assertNotEquals(h1, h2);
    }

    @Test
    @DisplayName("matches 校验正确")
    void matchesCorrect() {
        String hash = BetaCodeHasher.hash("TESTCODE123");
        assertTrue(BetaCodeHasher.matches("TESTCODE123", hash));
    }

    @Test
    @DisplayName("matches 错误返回 false")
    void matchesWrong() {
        String hash = BetaCodeHasher.hash("TESTCODE123");
        assertFalse(BetaCodeHasher.matches("WRONG", hash));
    }

    @Test
    @DisplayName("matches null 安全返回 false")
    void matchesNullSafe() {
        assertFalse(BetaCodeHasher.matches(null, "abc"));
        assertFalse(BetaCodeHasher.matches("abc", null));
        assertFalse(BetaCodeHasher.matches(null, null));
    }

    @Test
    @DisplayName("hash null 返回 null")
    void hashNullReturnsNull() {
        assertEquals(null, BetaCodeHasher.hash(null));
    }

    @Test
    @DisplayName("generate 生成指定长度且字符集正确（无易混淆字符）")
    void generateCorrectFormat() {
        String code = BetaCodeHasher.generate(10);
        assertNotNull(code);
        assertEquals(10, code.length());
        // 字符集应为 23456789ABCDEFGHJKMNPQRSTUVWXYZ（无 0/O/1/I/L）
        assertTrue(code.matches("[23456789ABCDEFGHJKMNPQRSTUVWXYZ]+"),
                "内测码字符集应剔除易混淆字符 0/O/1/I/L");
    }

    @Test
    @DisplayName("generate 多次生成结果不同（随机性）")
    void generateRandomness() {
        String c1 = BetaCodeHasher.generate(10);
        String c2 = BetaCodeHasher.generate(10);
        assertNotEquals(c1, c2, "两次生成应不同");
    }

    @Test
    @DisplayName("generate 长度非法抛异常")
    void generateInvalidLength() {
        org.junit.jupiter.api.Assertions.assertThrows(IllegalArgumentException.class,
                () -> BetaCodeHasher.generate(0));
        org.junit.jupiter.api.Assertions.assertThrows(IllegalArgumentException.class,
                () -> BetaCodeHasher.generate(-1));
    }
}
