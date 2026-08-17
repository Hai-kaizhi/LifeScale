package com.lifescale.backend.sync.entity;

import com.baomidou.mybatisplus.annotation.FieldFill;
import com.baomidou.mybatisplus.annotation.IdType;
import com.baomidou.mybatisplus.annotation.TableField;
import com.baomidou.mybatisplus.annotation.TableId;
import com.baomidou.mybatisplus.annotation.TableLogic;
import lombok.Data;

import java.io.Serializable;
import java.time.LocalDateTime;

/**
 * 同步域实体基类（mysql 规范：必备 id / gmt_create / gmt_modified / is_deleted）。
 *
 * 与账号域 BaseEntity 同构，但独立于账号域，避免跨域基类耦合。
 * 版本表（sync_file_version）与变更记录表（sync_mutation）为追加写不改不删，
 * 不需要 is_deleted/gmt_modified，故不继承本类。
 */
@Data
public abstract class SyncBaseEntity implements Serializable {

    @TableId(type = IdType.AUTO)
    private Long id;

    @TableLogic
    @TableField(value = "is_deleted")
    private Integer isDeleted;

    @TableField(fill = FieldFill.INSERT)
    private LocalDateTime gmtCreate;

    @TableField(fill = FieldFill.INSERT_UPDATE)
    private LocalDateTime gmtModified;
}
