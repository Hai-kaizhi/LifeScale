package com.lifescale.backend.sync.config;

import com.lifescale.backend.common.config.LifeScaleProperties;
import com.lifescale.backend.sync.storage.LocalFileSyncObjectStorage;
import com.lifescale.backend.sync.storage.MinioSyncObjectStorage;
import com.lifescale.backend.sync.storage.SyncObjectStorage;
import io.minio.BucketExistsArgs;
import io.minio.MakeBucketArgs;
import io.minio.MinioClient;
import jakarta.annotation.PostConstruct;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.context.annotation.Bean;
import org.springframework.context.annotation.Configuration;

/**
 * 云同步配置（R-INF-209）：对象存储实现（可切换）。
 *
 * 按 lifescale.sync.storage-type 注入实现（v0.4.1 新增可切换能力）：
 * - local（默认）：本地文件系统，对象落 localRoot，后端流式中转，不依赖 MinIO/OSS；
 * - minio：MinIO/OSS，presigned URL 直传 + 流式备用。
 *
 * local 模式下不创建 MinioClient、不执行 ensureBucket（避免开发机无 docker 时启动告警）。
 * minio 模式下沿用 v0.4.0 逻辑：启动时 ensureBucket，不可达只告警不阻断。
 *
 * 凭据从配置注入，不硬编码（devops 规范 §2）。
 */
@Slf4j
@Configuration
@RequiredArgsConstructor
public class SyncConfig {

    private final LifeScaleProperties properties;
    /** minio 模式下惰性创建（避免 local 模式启动时强依赖 MinIO 客户端） */
    private MinioClient minioClient;

    @Bean
    public SyncObjectStorage syncObjectStorage() {
        String type = properties.getSync().getStorageType();
        if ("minio".equalsIgnoreCase(type)) {
            ensureMinioClient();
            return new MinioSyncObjectStorage(minioClient, properties);
        }
        // 默认 local：本地文件系统
        return new LocalFileSyncObjectStorage(properties.getSync().getLocalRoot());
    }

    /**
     * minio 模式下确保默认桶存在（private，禁 public-read）。
     *
     * MinIO 不可达时只告警，不抛异常——应用仍可启动，
     * sync 接口在首次访问时按 STORAGE_UNAVAILABLE 降级。
     */
    @PostConstruct
    public void ensureBucket() {
        if (!"minio".equalsIgnoreCase(properties.getSync().getStorageType())) {
            log.info("sync 对象存储模式: local（本地磁盘，根目录={}）", properties.getSync().getLocalRoot());
            return;
        }
        ensureMinioClient();
        String bucket = properties.getSync().getBucket();
        try {
            boolean exists = minioClient.bucketExists(BucketExistsArgs.builder().bucket(bucket).build());
            if (!exists) {
                minioClient.makeBucket(MakeBucketArgs.builder().bucket(bucket).build());
                log.info("sync 桶已创建: bucket={}, 默认 private", bucket);
            } else {
                log.info("sync 桶已就绪: bucket={}", bucket);
            }
        } catch (Exception e) {
            // 不阻断启动：本地优先架构下应用核心功能不依赖对象存储
            log.warn("sync 桶初始化失败（对象存储可能未启动）: bucket={}, err={}", bucket, e.getMessage());
        }
    }

    /**
     * minio 模式下惰性创建 MinIO 客户端（local 模式不创建，避免无意义依赖）。
     */
    private void ensureMinioClient() {
        if (minioClient != null) {
            return;
        }
        LifeScaleProperties.Sync sync = properties.getSync();
        minioClient = MinioClient.builder()
                .endpoint(sync.getEndpoint())
                .credentials(sync.getAccessKey(), sync.getSecretKey())
                .build();
    }
}
