package com.lifescale.backend.account.util;

import java.util.regex.Pattern;

/**
 * 手机号规范化工具（R130-3）。
 *
 * 规范：E.164 保存（+86xxxxxxxxxxx），默认展示 +86；短信归属未验证不影响密码登录。
 */
public final class PhoneNormalizer {

    /**
     * 中国大陆手机号正则（11 位，1 开头）。
     */
    private static final Pattern CN_MOBILE_PATTERN = Pattern.compile("^1[3-9]\\d{9}$");

    private PhoneNormalizer() {
    }

    /**
     * 将输入手机号规范化为 E.164 格式。
     * 支持 11 位裸号、+86 前缀、0086 前缀、86 前缀（中国大陆）。
     *
     * @param raw 原始手机号
     * @return E.164 格式（如 +8613812345678），非法返回 null
     */
    public static String toE164(String raw) {
        if (raw == null) {
            return null;
        }
        String digits = raw.replaceAll("[\\s-]", "");
        String core;
        if (digits.startsWith("+86")) {
            core = digits.substring(3);
        } else if (digits.startsWith("0086")) {
            core = digits.substring(4);
        } else if (digits.startsWith("86") && digits.length() == 13) {
            core = digits.substring(2);
        } else {
            core = digits;
        }
        if (!CN_MOBILE_PATTERN.matcher(core).matches()) {
            return null;
        }
        return "+86" + core;
    }

    /**
     * 默认展示格式（+86 前缀）。
     */
    public static String toDisplay(String e164) {
        return e164;
    }

    public static boolean isValid(String raw) {
        return toE164(raw) != null;
    }
}
