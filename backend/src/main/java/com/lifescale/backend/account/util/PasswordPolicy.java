package com.lifescale.backend.account.util;

import java.util.regex.Pattern;

/**
 * 密码强度策略（R130-4）。
 *
 * 规则（承接账号模块 §3，v0.3.2 调整为 8~20 字符）：
 * - 8~20 字符（长度边界由 @Size 注解先校验，此处补内容校验）；
 * - 至少包含字母和数字。
 *
 * 注意：此处只校验格式，不做哈希；哈希由 PasswordService（bcrypt）负责。
 */
public final class PasswordPolicy {

    /** 至少含一个字母 */
    private static final Pattern HAS_LETTER = Pattern.compile(".*[A-Za-z].*");

    /** 至少含一个数字 */
    private static final Pattern HAS_DIGIT = Pattern.compile(".*\\d.*");

    /** 密码最小长度 */
    public static final int MIN_LENGTH = 8;

    /** 密码最大长度 */
    public static final int MAX_LENGTH = 20;

    private PasswordPolicy() {
    }

    /**
     * 校验密码强度是否符合策略（8~20 字符且至少含字母和数字）。
     *
     * @return true 合规；false 不合规
     */
    public static boolean isValid(String password) {
        if (password == null || password.length() < MIN_LENGTH || password.length() > MAX_LENGTH) {
            return false;
        }
        return HAS_LETTER.matcher(password).matches() && HAS_DIGIT.matcher(password).matches();
    }
}
