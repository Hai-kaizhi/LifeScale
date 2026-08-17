package com.lifescale.backend.audit.entity;

import com.baomidou.mybatisplus.annotation.FieldFill;
import com.baomidou.mybatisplus.annotation.IdType;
import com.baomidou.mybatisplus.annotation.TableField;
import com.baomidou.mybatisplus.annotation.TableId;
import com.baomidou.mybatisplus.annotation.TableName;
import lombok.Data;

import java.io.Serializable;
import java.time.LocalDateTime;

/**
 * 认证事件审计（追加写）。
 *
 * 只记事件类型 / 邮箱 / IP / 时间 / 结果，不记密码 / 验证码 / 令牌原文 / 用户正文（G7）。
 */
@Data
@TableName("auth_event")
public class AuthEvent implements Serializable {

    @TableId(type = IdType.AUTO)
    private Long id;

    private String eventType;

    private Long userId;

    private String email;

    private String clientIp;

    private String result;

    private String detail;

    @TableField(fill = FieldFill.INSERT)
    private LocalDateTime gmtCreate;
}
