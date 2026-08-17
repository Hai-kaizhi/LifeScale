package com.lifescale.backend.account.util;

import org.junit.jupiter.api.DisplayName;
import org.junit.jupiter.api.Test;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertTrue;

/**
 * 邮箱规范化测试（R130-1）。
 *
 * 覆盖规则：
 * - 去首尾空格；
 * - 域名小写；
 * - 格式校验。
 */
@DisplayName("邮箱规范化 EmailNormalizer")
class EmailNormalizerTest {

    @Test
    @DisplayName("去首尾空格 + 域名小写（local part 大小写保留）")
    void normalizeTrimsAndLowercasesDomain() {
        assertEquals("User@example.com", EmailNormalizer.normalize(" User@Example.COM "));
        assertEquals("abc@x.org", EmailNormalizer.normalize("abc@X.ORG"));
        assertEquals("Abc.Test+1@x.org", EmailNormalizer.normalize("Abc.Test+1@X.ORG"));
    }

    @Test
    @DisplayName("local part 大小写保留")
    void localPartCasePreserved() {
        assertEquals("John.Doe@example.com", EmailNormalizer.normalize("John.Doe@Example.com"));
    }

    @Test
    @DisplayName("null 输入返回 null")
    void nullReturnsNull() {
        assertEquals(null, EmailNormalizer.normalize(null));
    }

    @Test
    @DisplayName("合法邮箱格式校验通过")
    void validEmailFormat() {
        assertTrue(EmailNormalizer.isValid("user@example.com"));
        assertTrue(EmailNormalizer.isValid("a.b+c@sub.example.org"));
    }

    @Test
    @DisplayName("非法邮箱格式校验失败")
    void invalidEmailFormat() {
        assertFalse(EmailNormalizer.isValid("not-an-email"));
        assertFalse(EmailNormalizer.isValid("user@"));
        assertFalse(EmailNormalizer.isValid("@example.com"));
        assertFalse(EmailNormalizer.isValid("user@.com"));
        assertFalse(EmailNormalizer.isValid(null));
    }
}
