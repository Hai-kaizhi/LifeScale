package com.lifescale.backend.sync.storage;

import com.lifescale.backend.common.exception.BusinessException;
import com.lifescale.backend.common.response.ResultCode;

import java.io.InputStream;

/**
 * 对象存储抽象（R-INF-209）。
 *
 * 业务层依赖此接口，实现可切换：
 * - {@link MinioSyncObjectStorage}：MinIO/OSS，走 presigned URL 直传（v0.4.0 原实现）；
 * - {@link LocalFileSyncObjectStorage}：本地磁盘，走后端流式中转（v0.4.1 新增，开发期默认）。
 *
 * 单测可注入 mock 实现，不依赖真实对象存储服务（object-storage 规范）。
 *
 * 全部对象按 vault 归属隔离，对象键格式 vaults/{vaultId}/objects/{objectId}/{versionNo}，
 * 不含邮箱/手机号/真实文件名（object-storage 规范 §Bucket对象键）。
 *
 * 两种工作模式：
 * - presigned 模式（presignUpload/presignDownload/headObjectSize）：客户端直传对象存储，后端不经手正文；
 * - 流式中转模式（putObject/getObject）：正文经后端落盘，适用于不支持预签名 URL 的本地文件存储。
 *   流式方法在 presigned-only 实现（如 OSS）中可抛 {@link UnsupportedOperationException}，
 *   presigned 方法在流式-only 实现（如 LocalFileSyncObjectStorage）中同样抛该异常。
 */
public interface SyncObjectStorage {

    /**
     * 签发上传授权 URL（短时 PUT）。仅 presigned 模式实现支持。
     *
     * @param objectKey 对象存储键
     * @return presigned PUT URL
     * @throws UnsupportedOperationException 流式中转模式（如本地磁盘）不支持 presigned
     */
    String presignUpload(String objectKey);

    /**
     * 签发下载授权 URL（短时 GET）。仅 presigned 模式实现支持。
     *
     * @param objectKey 对象存储键
     * @return presigned GET URL
     * @throws UnsupportedOperationException 流式中转模式（如本地磁盘）不支持 presigned
     */
    String presignDownload(String objectKey);

    /**
     * 校验对象是否已存在且完整性可读（HEAD 检查）。
     *
     * presigned 模式下用于提交元数据时确认对象已落盘。
     *
     * @param objectKey 对象存储键
     * @return 对象存在且可读时返回内容字节数，否则 -1
     */
    long headObjectSize(String objectKey);

    /**
     * 删除对象（仅清除/清理场景，用户可见历史保留 90 天）。
     *
     * @param objectKey 对象存储键
     */
    void removeObject(String objectKey);

    /** 幂等删除某个仓库前缀下的全部对象，包括无元数据引用的孤儿候选。 */
    void removeVault(String vaultId);

    /**
     * 流式存储对象正文（v0.4.1 新增，R-145）。流式中转模式实现。
     *
     * 调用方负责在事务外（或事务提交前）完成对象落盘，落盘成功后由 commit 写入元数据；
     * 元数据写入失败时调用方应回滚并移除已落盘对象（保证"对象不对外可见"语义）。
     *
     * @param objectKey 对象存储键
     * @param in       对象正文输入流（方法内消费完毕后关闭）
     * @param size     声明字节数（用于校验与配额，-1 表示未知）
     * @throws BusinessException 存储不可达或 IO 异常时按 {@link ResultCode#STORAGE_UNAVAILABLE} 抛出
     */
    void putObject(String objectKey, InputStream in, long size);

    /**
     * 流式读取对象正文（v0.4.1 新增，R-147）。流式中转模式实现。
     *
     * 返回的输入流由调用方负责关闭。对象不存在时抛 {@link BusinessException}（RESOURCE_NOT_FOUND）。
     *
     * @param objectKey 对象存储键
     * @return 对象正文输入流
     */
    InputStream getObject(String objectKey);
}
