package com.lifescale.backend.account.util;

import java.util.regex.Pattern;

/**
 * 邮箱规范化工具（R130-1）。
 *
 * 规范：去首尾空格 + 域名小写，全局唯一存储（user_email.normalized_email）。
 */
public final class EmailNormalizer {

    /**
     * 简易邮箱格式正则（覆盖绝大多数场景；严格 RFC 校验在业务层按需补充）。
     */
    private static final Pattern EMAIL_PATTERN =
            Pattern.compile("^[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\\.[A-Za-z]{2,}$");

    private EmailNormalizer() {
    }

    /**
     * 规范化邮箱：去首尾空格 + 域名小写。
     */
    public static String normalize(String raw) {
        if (raw == null) {
            return null;
        }
        String trimmed = raw.trim();
        int at = trimmed.indexOf('@');
        if (at < 0) {
            return trimmed;
        }
        String local = trimmed.substring(0, at);
        String domain = trimmed.substring(at).toLowerCase();
        return local + domain;
    }

    /**
     * 邮箱格式校验。
     */
    public static boolean isValid(String email) {
        return email != null && EMAIL_PATTERN.matcher(email).matches();
    }
}
