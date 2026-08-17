package com.lifescale.backend.common.config;

import lombok.Data;
import org.springframework.boot.context.properties.ConfigurationProperties;
import org.springframework.context.annotation.Configuration;

/**
 * LifeScale 业务配置绑定（lifescale.* 前缀）。
 *
 * 敏感值（JWT 密钥、邮箱授权码等）全部通过环境变量注入，禁止硬编码（devops 规范 §2）。
 */
@Data
@Configuration
@ConfigurationProperties(prefix = "lifescale")
public class LifeScaleProperties {

    private Security security = new Security();

    private Mail mail = new Mail();

    private Audit audit = new Audit();

    private Sync sync = new Sync();

    @Data
    public static class Security {
        private Jwt jwt = new Jwt();
        private Verification verification = new Verification();
        private RateLimit rateLimit = new RateLimit();

        @Data
        public static class Jwt {
            /** HS256 密钥（≥256bit，配置注入） */
            private String secret;
            /** 访问令牌有效期（秒） */
            private long accessTokenTtl = 1800;
            /** 刷新令牌有效期（秒） */
            private long refreshTokenTtl = 2592000;
            private String issuer = "lifescale";
            private String audience = "lifescale-client";
        }

        @Data
        public static class Verification {
            /** 验证码有效期（秒） */
            private long codeTtl = 600;
            /** 失败次数上限（达上限作废） */
            private int maxFailAttempts = 5;
            /** 验证码长度 */
            private int codeLength = 6;
        }

        @Data
        public static class RateLimit {
            /** 同邮箱发送冷却（秒） */
            private long emailCooldownSeconds = 60;
            /** 同账号每日发送上限 */
            private int emailDailyLimit = 20;
            /** 同 IP 每日发送上限 */
            private int ipDailyLimit = 100;
        }
    }

    @Data
    public static class Mail {
        private String from = "lifescale@example.com";
        /** 未配置 SMTP host 时降级控制台打印 */
        private boolean consoleFallback = true;
    }

    @Data
    public static class Audit {
        /** 认证审计保留天数 */
        private int retainDays = 180;
    }

    /**
     * 云同步配置（R-INF-209 对象存储接入）。
     *
     * 凭据走环境变量注入，禁止硬编码（devops 规范 §2）。
     * 开发环境 MinIO 由 infra-compose 提供（19000 端口）。
     */
    @Data
    public static class Sync {
        /**
         * 对象存储实现类型（v0.4.1 新增）：
         * - local：本地文件系统（开发期默认，对象落 localRoot，后端流式中转，不依赖 MinIO/OSS）；
         * - minio：MinIO/OSS（presigned URL 直传 + 流式备用）。
         * 未来切到 OSS 只需新增实现并在此切换。
         */
        private String storageType = "local";
        /** 本地存储根目录（仅 storageType=local 生效，默认代码区外 runtime-data/sync） */
        private String localRoot = "../runtime-data/sync";
        /** MinIO/S3 端点（dev: http://localhost:19000） */
        private String endpoint = "http://localhost:19000";
        /** 专用最小权限身份 accessKey（不使用根账号） */
        private String accessKey = "lifescale_minio";
        /** 专用身份 secretKey */
        private String secretKey = "lifescale_minio_pwd_dev_only";
        /** 默认桶（按环境隔离，生产正式/测试分离） */
        private String bucket = "lifescale-sync-dev";
        /** presigned URL 有效期（秒） */
        private long presignTtl = 900;
        /** 单账号内容配额上限（字节，默认 2GB） */
        private long quotaBytes = 2L * 1024 * 1024 * 1024;
        /** 增量同步每次返回的 changeset 条数上限 */
        private int changesetLimit = 500;
        /** 90 天历史清理开关；发布初期保持关闭，客户端稳定同步后再启用。 */
        private boolean cleanupEnabled = false;
    }
}
