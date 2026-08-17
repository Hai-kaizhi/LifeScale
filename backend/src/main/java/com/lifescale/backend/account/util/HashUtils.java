package com.lifescale.backend.account.util;

import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.util.HexFormat;

/**
 * 哈希工具（SHA-256 十六进制）。
 *
 * 统一会话/令牌的哈希计算入口（避免散落在各 Service 里重复实现 SHA-256）。
 * 仅用于可恢复的派生哈希（刷新令牌哈希、重置令牌 key 等），不用于密码存储
 * （密码用 {@link com.lifescale.backend.common.security.PasswordService} 的 bcrypt）。
 */
public final class HashUtils {

    private HashUtils() {
    }

    /**
     * 计算输入字符串的 SHA-256 十六进制哈希。
     */
    public static String sha256Hex(String input) {
        try {
            MessageDigest digest = MessageDigest.getInstance("SHA-256");
            return HexFormat.of().formatHex(digest.digest(input.getBytes(StandardCharsets.UTF_8)));
        } catch (Exception e) {
            throw new IllegalStateException("SHA-256 不可用", e);
        }
    }

    /**
     * 邮箱脱敏（日志/审计用，不记录完整邮箱）。
     */
    public static String maskEmail(String email) {
        if (email == null || email.isBlank()) {
            return "null";
        }
        int at = email.indexOf('@');
        if (at <= 1) {
            return email;
        }
        return email.charAt(0) + "***" + email.substring(at);
    }
}
