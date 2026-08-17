package com.lifescale.backend.sync.entity;

import com.baomidou.mybatisplus.annotation.IdType;
import com.baomidou.mybatisplus.annotation.TableField;
import com.baomidou.mybatisplus.annotation.TableId;
import com.baomidou.mybatisplus.annotation.TableName;
import lombok.Data;

import java.io.Serializable;
import java.time.LocalDateTime;

/**
 * 文件版本（每次 mutation 提交生成不可变内部版本；跨设备切换的版本对用户可见 90 天）。
 *
 * 对应 sync_file_version 表（V5 迁移）。追加写不改不删，不继承 SyncBaseEntity。
 * R-INF-209。
 */
@Data
@TableName("sync_file_version")
public class SyncFileVersion implements Serializable {

    @TableId(type = IdType.AUTO)
    private Long id;

    /** 关联 sync_file_object.object_id */
    private String objectId;

    /** 冗余仓库标识，便于按仓库范围查询 */
    private String vaultId;

    /** 版本号（仓库内单调递增） */
    private Long versionNo;

    /** 内容指纹 FNV-1a 64-bit（16 位 hex） */
    private String contentHash;

    /** 内容字节数。size 是 MySQL 保留字，显式反引号转义。 */
    @TableField("`size`")
    private Long size;

    /** 媒体类型 */
    private String mediaType;

    /** 对象存储键 vaults/{vaultId}/objects/{objectId}/{versionNo} */
    private String objectKey;

    /** 父版本号（快照式回滚链） */
    private Long parentVersion;

    /** 提交设备稳定标识（仅用于版本切换判断，不直接展示） */
    private String sourceDeviceId;

    /** 提交平台 DESKTOP / ANDROID */
    private String sourcePlatform;

    /** 是否为用户可见的跨设备历史版本 */
    private Integer historyVisible;

    /** 版本生成时间（追加写，仅 create） */
    @TableField(value = "gmt_create")
    private LocalDateTime gmtCreate;
}
