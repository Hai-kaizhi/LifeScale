package com.lifescale.backend.account.util;

import java.security.SecureRandom;

/**
 * 对外用户码生成器（userCode）。
 *
 * 设计：替代旧的 36 位标准 UUID，生成 8 位纯字母数字短码，作为面向用户展示的不可变标识
 * （参考 QQ 号的友好度，无前缀、无特殊符号）。8 位 × 约 56 个有效字符 ≈ 1.6×10¹³ 组合，
 * 内测阶段容量充足。
 *
 * 字符集：剔除易混淆字符（0/O/o、1/I/i/l/L）后的 Base62 变体，避免人工识别歧义。
 * 与 {@link BetaCodeHasher} 区别：内测码仅大写字母+数字（一次性凭据）；用户码含大小写
 * （长期展示标识，容量更大且更友好）。
 *
 * 防重复：由调用方配合数据库唯一索引（uk_user_code）+ 查重重试保障，本工具类只负责生成。
 */
public final class UserCodeGenerator {

    /** 易混淆字符剔除后的可用字符集（无 0/O/o/1/I/i/l/L） */
    private static final char[] CODE_ALPHABET =
            "23456789ABCDEFGHJKMNPQRSTUVWXYZabcdefghjkmnpqrstuvwxyz".toCharArray();

    /** 用户码长度 */
    private static final int CODE_LENGTH = 8;

    private static final SecureRandom RANDOM = new SecureRandom();

    private UserCodeGenerator() {
    }

    /**
     * 生成 8 位纯字母数字用户码（大小写字母+数字，剔除易混淆字符）。
     */
    public static String generate() {
        StringBuilder sb = new StringBuilder(CODE_LENGTH);
        for (int i = 0; i < CODE_LENGTH; i++) {
            sb.append(CODE_ALPHABET[RANDOM.nextInt(CODE_ALPHABET.length)]);
        }
        return sb.toString();
    }
}
