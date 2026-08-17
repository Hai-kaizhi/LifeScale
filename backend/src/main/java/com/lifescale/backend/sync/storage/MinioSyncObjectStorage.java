package com.lifescale.backend.sync.storage;

import com.lifescale.backend.common.config.LifeScaleProperties;
import com.lifescale.backend.common.exception.BusinessException;
import com.lifescale.backend.common.response.ResultCode;
import io.minio.GetPresignedObjectUrlArgs;
import io.minio.GetObjectArgs;
import io.minio.MinioClient;
import io.minio.PutObjectArgs;
import io.minio.StatObjectArgs;
import io.minio.StatObjectResponse;
import io.minio.RemoveObjectArgs;
import io.minio.ListObjectsArgs;
import io.minio.Result;
import io.minio.http.Method;
import io.minio.messages.Item;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;

import java.io.InputStream;
import java.util.concurrent.TimeUnit;

/**
 * MinIO 对象存储实现（R-INF-209）。
 *
 * - 对象存储启用服务端静态加密（由 MinIO 服务端 SSE 配置保障，应用侧不持密钥）；
 * - presigned URL 短时授权，签发前由业务层校验用户/仓库/会话；
 * - HEAD 校验用于提交元数据时确认对象已落盘且完整性可读。
 */
@Slf4j
@RequiredArgsConstructor
public class MinioSyncObjectStorage implements SyncObjectStorage {

    private final MinioClient minioClient;
    private final LifeScaleProperties properties;

    @Override
    public String presignUpload(String objectKey) {
        return presign(objectKey, Method.PUT);
    }

    @Override
    public String presignDownload(String objectKey) {
        return presign(objectKey, Method.GET);
    }

    @Override
    public long headObjectSize(String objectKey) {
        try {
            StatObjectResponse resp = minioClient.statObject(
                    StatObjectArgs.builder()
                            .bucket(properties.getSync().getBucket())
                            .object(objectKey)
                            .build());
            return resp.size();
        } catch (Exception e) {
            // 对象不存在或存储不可达：返回 -1，调用方按缺失处理
            log.debug("对象 HEAD 失败 objectKey={}, err={}", objectKey, e.getMessage());
            return -1L;
        }
    }

    @Override
    public void removeObject(String objectKey) {
        try {
            minioClient.removeObject(
                    RemoveObjectArgs.builder()
                            .bucket(properties.getSync().getBucket())
                            .object(objectKey)
                            .build());
        } catch (Exception e) {
            log.warn("对象删除失败 objectKey={}, err={}", objectKey, e.getMessage());
            throw new BusinessException(ResultCode.STORAGE_UNAVAILABLE);
        }
    }

    @Override
    public void removeVault(String vaultId) {
        String prefix = "vaults/" + vaultId + "/";
        try {
            Iterable<Result<Item>> objects = minioClient.listObjects(ListObjectsArgs.builder()
                    .bucket(properties.getSync().getBucket())
                    .prefix(prefix)
                    .recursive(true)
                    .build());
            for (Result<Item> result : objects) {
                removeObject(result.get().objectName());
            }
        } catch (BusinessException e) {
            throw e;
        } catch (Exception e) {
            log.warn("对象存储清理 vault 失败 vaultId={}, err={}", vaultId, e.getMessage());
            throw new BusinessException(ResultCode.STORAGE_UNAVAILABLE);
        }
    }

    private String presign(String objectKey, Method method) {
        try {
            return minioClient.getPresignedObjectUrl(
                    GetPresignedObjectUrlArgs.builder()
                            .method(method)
                            .bucket(properties.getSync().getBucket())
                            .object(objectKey)
                            .expiry((int) properties.getSync().getPresignTtl(), TimeUnit.SECONDS)
                            .build());
        } catch (Exception e) {
            log.warn("presign 失败 objectKey={}, method={}, err={}", objectKey, method, e.getMessage());
            throw new BusinessException(ResultCode.STORAGE_UNAVAILABLE);
        }
    }

    @Override
    public void putObject(String objectKey, InputStream in, long size) {
        // MinIO 实现提供流式中转备用路径（与 presigned 直传并存），用于后端中转场景。
        try {
            minioClient.putObject(
                    PutObjectArgs.builder()
                            .bucket(properties.getSync().getBucket())
                            .object(objectKey)
                            .stream(in, size > 0 ? size : -1, 10 * 1024 * 1024)
                            .build());
        } catch (Exception e) {
            log.warn("对象存储写入失败 objectKey={}, err={}", objectKey, e.getMessage());
            throw new BusinessException(ResultCode.STORAGE_UNAVAILABLE);
        }
    }

    @Override
    public InputStream getObject(String objectKey) {
        try {
            return minioClient.getObject(
                    GetObjectArgs.builder()
                            .bucket(properties.getSync().getBucket())
                            .object(objectKey)
                            .build());
        } catch (Exception e) {
            log.warn("对象存储读取失败 objectKey={}, err={}", objectKey, e.getMessage());
            throw new BusinessException(ResultCode.STORAGE_UNAVAILABLE);
        }
    }
}
