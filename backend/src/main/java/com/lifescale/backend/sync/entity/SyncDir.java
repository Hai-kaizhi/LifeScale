package com.lifescale.backend.sync.entity;

import com.baomidou.mybatisplus.annotation.IdType;
import com.baomidou.mybatisplus.annotation.TableField;
import com.baomidou.mybatisplus.annotation.TableId;
import com.baomidou.mybatisplus.annotation.TableName;
import lombok.Data;

import java.io.Serializable;
import java.time.LocalDateTime;

/**
 * 同步空目录条目（v0.4.1 新增，完全同步：移动端与桌面端知识库目录一致）。
 *
 * 对应 sync_dir 表（V9 迁移）。
 * 仅同步空目录（无子文件/子目录）；含子内容的目录由文件路径隐含，不单独条目。
 * path 以 "/" 结尾（与 sync_file_object.normalized_path 区分）。
 */
@Data
@TableName("sync_dir")
public class SyncDir implements Serializable {

    @TableId(type = IdType.AUTO)
    private Long id;

    /** 关联 sync_vault.vault_id */
    private String vaultId;

    /** 仓库内目录相对路径（以 / 结尾，限 512） */
    private String path;

    /** 是否删除：0否 1是 */
    private Integer isDeleted;

    @TableField(value = "gmt_create")
    private LocalDateTime gmtCreate;

    @TableField(value = "gmt_modified")
    private LocalDateTime gmtModified;
}
