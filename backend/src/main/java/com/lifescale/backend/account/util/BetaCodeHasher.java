package com.lifescale.backend.account.util;

import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.security.SecureRandom;
import java.util.HexFormat;

/**
 * 内测码哈希工具（R-131）。
 *
 * 设计：内测码是运营生成的一次性有限凭据，不是用户密码，无需慢哈希；
 * 用 SHA-256 摘要存储，可按 WHERE code_hash=? 直接定位记录（bcrypt 因随机盐无法做到）。
 * 安全性由 maxUses / 有效期 / 状态机 / 发送限频保证。
 */
public final class BetaCodeHasher {

    /** 易混淆字符剔除后的可用字符集（无 0/O/1/I/L） */
    private static final char[] CODE_ALPHABET =
            "23456789ABCDEFGHJKMNPQRSTUVWXYZ".toCharArray();

    private static final SecureRandom RANDOM = new SecureRandom();

    private BetaCodeHasher() {
    }

    /**
     * 对原始内测码做 SHA-256 摘要，返回小写 hex 字符串。
     */
    public static String hash(String rawCode) {
        if (rawCode == null) {
            return null;
        }
        try {
            MessageDigest digest = MessageDigest.getInstance("SHA-256");
            byte[] bytes = digest.digest(rawCode.getBytes(StandardCharsets.UTF_8));
            return HexFormat.of().formatHex(bytes);
        } catch (Exception e) {
            throw new IllegalStateException("SHA-256 不可用", e);
        }
    }

    /**
     * 校验原始内测码与存储哈希是否匹配。
     */
    public static boolean matches(String rawCode, String storedHash) {
        if (rawCode == null || storedHash == null) {
            return false;
        }
        return storedHash.equals(hash(rawCode));
    }

    /**
     * 生成指定长度的随机内测码（大写字母+数字，剔除易混淆字符）。
     */
    public static String generate(int length) {
        if (length <= 0) {
            throw new IllegalArgumentException("内测码长度必须为正");
        }
        StringBuilder sb = new StringBuilder(length);
        for (int i = 0; i < length; i++) {
            sb.append(CODE_ALPHABET[RANDOM.nextInt(CODE_ALPHABET.length)]);
        }
        return sb.toString();
    }
}
