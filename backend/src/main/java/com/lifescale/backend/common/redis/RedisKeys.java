package com.lifescale.backend.common.redis;

/**
 * Redis key 模板与常量（redis 规范 §1）。
 *
 * 命名模板：{@code lifescale:<biz>:<type>:<id>}，全小写、无空格无中文。
 * 所有 key 必须设 TTL（redis 规范 §2）。
 */
public final class RedisKeys {

    /** 项目前缀 */
    public static final String PREFIX = "lifescale";

    /** 业务：认证 */
    public static final String BIZ_AUTH = "auth";
    /** 业务：会话 */
    public static final String BIZ_SESSION = "session";
    /** 业务：云同步（v0.4.0） */
    public static final String BIZ_SYNC = "sync";

    // ===== 类型 =====
    /** 验证码(哈希存储,TTL 600s) */
    public static final String TYPE_CODE = "code";
    /** 发信冷却(TTL 60s) */
    public static final String TYPE_COOLDOWN = "cooldown";
    /** 登录失败计数(TTL 5~60min) */
    public static final String TYPE_ATTEMPT = "attempt";
    /** IP 失败计数/限频 */
    public static final String TYPE_FAIL_IP = "fail:ip";
    /** 同账号每日发送计数 */
    public static final String TYPE_DAILY = "daily";
    /** 同 IP 每日发送计数 */
    public static final String TYPE_IP_DAILY = "ip:daily";

    /** 会话/refresh 白名单（jti→状态） */
    public static final String TYPE_SESSION = "";

    /** 密码重置令牌(哈希存储, TTL 600s) - R-135 */
    public static final String TYPE_RESET = "reset";

    /** 云同步幂等窗口（mutationId 已应用标记） */
    public static final String TYPE_SYNC_IDEMPOTENT = "idempotent";

    // ===== TTL（秒） =====
    /** 验证码 10 分钟 */
    public static final long TTL_CODE = 600L;
    /** 发信冷却 60 秒 */
    public static final long TTL_COOLDOWN = 60L;
    /** 登录失败计数 15 分钟 */
    public static final long TTL_ATTEMPT = 900L;
    /** 每日计数 25 小时（避免跨日边界抖动） */
    public static final long TTL_DAILY = 25 * 3600L;
    /** 密码重置令牌 10 分钟（R-135） */
    public static final long TTL_RESET = 600L;
    /** 同步幂等窗口 24 小时（覆盖重试周期，DB 唯一索引是最终防线） */
    public static final long TTL_SYNC_IDEMPOTENT = 24 * 3600L;

    private RedisKeys() {
    }

    /** 验证码 key：lifescale:auth:code:{email} */
    public static String verificationCode(String email) {
        return PREFIX + ":" + BIZ_AUTH + ":" + TYPE_CODE + ":" + email;
    }

    /** 发信冷却 key：lifescale:auth:cooldown:{email} */
    public static String sendCooldown(String email) {
        return PREFIX + ":" + BIZ_AUTH + ":" + TYPE_COOLDOWN + ":" + email;
    }

    /** 登录失败计数 key：lifescale:auth:attempt:{email} */
    public static String loginAttempt(String email) {
        return PREFIX + ":" + BIZ_AUTH + ":" + TYPE_ATTEMPT + ":" + email;
    }

    /** 同账号每日发送计数 key：lifescale:auth:daily:{email}:{yyyymmdd} */
    public static String dailySendLimit(String email, String dayKey) {
        return PREFIX + ":" + BIZ_AUTH + ":" + TYPE_DAILY + ":" + email + ":" + dayKey;
    }

    /** 同 IP 每日发送计数 key：lifescale:auth:ip:daily:{ip}:{yyyymmdd} */
    public static String ipDailySendLimit(String ip, String dayKey) {
        return PREFIX + ":" + BIZ_AUTH + ":" + TYPE_IP_DAILY + ":" + ip + ":" + dayKey;
    }

    /** 会话白名单 key：lifescale:session:{jti} */
    public static String session(String jti) {
        return PREFIX + ":" + BIZ_SESSION + ":" + jti;
    }

    /** 密码重置令牌 key：lifescale:auth:reset:{emailHash}（R-135，按规范化邮箱派生稳定 key） */
    public static String passwordResetToken(String emailHash) {
        return PREFIX + ":" + BIZ_AUTH + ":" + TYPE_RESET + ":" + emailHash;
    }

    /** 同步幂等标记 key：lifescale:sync:idempotent:{mutationId}（R-INF-209，重复提交去重） */
    public static String syncIdempotent(String mutationId) {
        return PREFIX + ":" + BIZ_SYNC + ":" + TYPE_SYNC_IDEMPOTENT + ":" + mutationId;
    }
}
