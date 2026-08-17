package com.lifescale.backend.sync.util;

import java.security.SecureRandom;

/**
 * 同步域标识生成器（R-INF-209）。
 *
 * 生成仓库标识（vlt_）与对象稳定身份（obj_），与账号域 UserCodeGenerator 同构：
 * 剔除易混淆字符的 Base62 变体，防重复由数据库唯一索引保障。
 */
public final class SyncIdGenerator {

    private static final char[] ALPHABET =
            "23456789ABCDEFGHJKMNPQRSTUVWXYZabcdefghjkmnpqrstuvwxyz".toCharArray();

    private static final int LENGTH = 12;

    private static final SecureRandom RANDOM = new SecureRandom();

    /** 仓库标识前缀 */
    private static final String VAULT_PREFIX = "vlt_";

    /** 对象身份前缀 */
    private static final String OBJECT_PREFIX = "obj_";

    private SyncIdGenerator() {
    }

    /** 生成仓库对外标识：vlt_xxxxxxxxxxxx */
    public static String nextVaultId() {
        return VAULT_PREFIX + randomBody();
    }

    /** 生成对象稳定身份：obj_xxxxxxxxxxxx */
    public static String nextObjectId() {
        return OBJECT_PREFIX + randomBody();
    }

    private static String randomBody() {
        StringBuilder sb = new StringBuilder(LENGTH);
        for (int i = 0; i < LENGTH; i++) {
            sb.append(ALPHABET[RANDOM.nextInt(ALPHABET.length)]);
        }
        return sb.toString();
    }
}
