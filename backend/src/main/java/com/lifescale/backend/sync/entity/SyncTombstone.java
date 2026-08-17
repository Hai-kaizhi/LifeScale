package com.lifescale.backend.sync.entity;

import com.baomidou.mybatisplus.annotation.IdType;
import com.baomidou.mybatisplus.annotation.TableField;
import com.baomidou.mybatisplus.annotation.TableId;
import com.baomidou.mybatisplus.annotation.TableName;
import lombok.Data;

import java.io.Serializable;
import java.time.LocalDateTime;

/**
 * 删除标记（tombstone，保留 30 天窗口）。
 *
 * 对应 sync_tombstone 表（V5 迁移）。R-INF-209。本版本建表就绪，
 * tombstone 清理任务留后续小版本。
 */
@Data
@TableName("sync_tombstone")
public class SyncTombstone implements Serializable {

    @TableId(type = IdType.AUTO)
    private Long id;

    /** 关联 sync_file_object.object_id */
    private String objectId;

    /** 冗余仓库标识 */
    private String vaultId;

    /** 删除时的服务端版本号 */
    private Long deletedVersion;

    /** 删除时原相对路径 */
    private String originalPath;

    /** 保留截止时间（30 天） */
    private LocalDateTime expireAt;

    @TableField(value = "gmt_create")
    private LocalDateTime gmtCreate;
}
