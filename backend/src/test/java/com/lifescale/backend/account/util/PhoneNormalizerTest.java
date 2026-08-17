package com.lifescale.backend.account.util;

import org.junit.jupiter.api.DisplayName;
import org.junit.jupiter.api.Test;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertNull;
import static org.junit.jupiter.api.Assertions.assertTrue;

/**
 * 手机号规范化测试（R130-3）。
 *
 * 覆盖规则：
 * - E.164 保存（+86xxxxxxxxxxx）；
 * - 支持 11 位裸号、+86/0086/86 前缀；
 * - 默认展示 +86；
 * - 验证状态由业务层维护；此处只负责登录和资料场景共用的格式规范化。
 */
@DisplayName("手机号规范化 PhoneNormalizer")
class PhoneNormalizerTest {

    @Test
    @DisplayName("11 位裸号 → +8613xxxxxxxxx")
    void normalizeBareNumber() {
        assertEquals("+8613812345678", PhoneNormalizer.toE164("13812345678"));
    }

    @Test
    @DisplayName("+86 前缀 → E.164")
    void normalizeWithPlus86() {
        assertEquals("+8613812345678", PhoneNormalizer.toE164("+8613812345678"));
    }

    @Test
    @DisplayName("0086 前缀 → E.164")
    void normalizeWith0086() {
        assertEquals("+8613812345678", PhoneNormalizer.toE164("008613812345678"));
    }

    @Test
    @DisplayName("86 前缀(13位) → E.164")
    void normalizeWith86Prefix() {
        assertEquals("+8613812345678", PhoneNormalizer.toE164("8613812345678"));
    }

    @Test
    @DisplayName("带空格/连字符 → 去除后 E.164")
    void normalizeWithSpacesAndDashes() {
        assertEquals("+8613812345678", PhoneNormalizer.toE164("138-1234-5678"));
        assertEquals("+8613812345678", PhoneNormalizer.toE164("138 1234 5678"));
    }

    @Test
    @DisplayName("非法手机号 → null")
    void invalidPhoneReturnsNull() {
        assertNull(PhoneNormalizer.toE164("12345"));
        assertNull(PhoneNormalizer.toE164("01234567890"));
        assertNull(PhoneNormalizer.toE164("not-a-phone"));
        assertNull(PhoneNormalizer.toE164(null));
    }

    @Test
    @DisplayName("isValid 正确判断")
    void isValidCheck() {
        assertTrue(PhoneNormalizer.isValid("13812345678"));
        assertTrue(PhoneNormalizer.isValid("+8613812345678"));
        assertFalse(PhoneNormalizer.isValid("12345"));
        assertFalse(PhoneNormalizer.isValid(null));
    }
}
