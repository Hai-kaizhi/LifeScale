package com.lifescale.backend.account.util;

import org.junit.jupiter.api.DisplayName;
import org.junit.jupiter.api.Test;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertTrue;

/**
 * 密码强度策略测试（R130-4，v0.3.2 调整为 8~20 字符）。
 */
@DisplayName("密码强度策略 PasswordPolicy")
class PasswordPolicyTest {

    @Test
    @DisplayName("合法密码：字母+数字，8~20 字符")
    void validPassword() {
        assertTrue(PasswordPolicy.isValid("Abcd1234"));
        assertTrue(PasswordPolicy.isValid("abcdefgh1"));
        assertTrue(PasswordPolicy.isValid("A1b2c3d4e5"));
    }

    @Test
    @DisplayName("纯字母不合规：缺数字")
    void onlyLettersInvalid() {
        assertFalse(PasswordPolicy.isValid("abcdefgh"));
    }

    @Test
    @DisplayName("纯数字不合规：缺字母")
    void onlyDigitsInvalid() {
        assertFalse(PasswordPolicy.isValid("12345678"));
    }

    @Test
    @DisplayName("太短不合规：< 8 字符")
    void tooShortInvalid() {
        assertFalse(PasswordPolicy.isValid("Abcd123"));
        assertFalse(PasswordPolicy.isValid("Ab1"));
    }

    @Test
    @DisplayName("太长不合规：> 20 字符")
    void tooLongInvalid() {
        assertFalse(PasswordPolicy.isValid("A1" + "b".repeat(19)));
    }

    @Test
    @DisplayName("null 不合规")
    void nullInvalid() {
        assertFalse(PasswordPolicy.isValid(null));
    }

    @Test
    @DisplayName("含特殊字符+字母+数字合规")
    void specialCharWithLetterAndDigit() {
        assertTrue(PasswordPolicy.isValid("Abcd123!"));
        assertTrue(PasswordPolicy.isValid("P@ssw0rd"));
    }

    @Test
    @DisplayName("边界：正好 8 字符合规")
    void boundaryMin8() {
        assertTrue(PasswordPolicy.isValid("Abcd1234"));
    }

    @Test
    @DisplayName("边界：正好 20 字符合规")
    void boundaryMax20() {
        String pwd = "A1" + "b".repeat(18);
        assertEquals(20, pwd.length());
        assertTrue(PasswordPolicy.isValid(pwd));
    }

    @Test
    @DisplayName("admin 默认密码 admin123456 合规（11 位）")
    void adminDefaultPasswordValid() {
        assertTrue(PasswordPolicy.isValid("admin123456"));
    }
}
