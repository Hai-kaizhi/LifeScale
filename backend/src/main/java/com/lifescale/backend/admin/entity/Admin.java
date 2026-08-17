package com.lifescale.backend.admin.entity;

import com.baomidou.mybatisplus.annotation.TableName;
import com.lifescale.backend.account.entity.BaseEntity;
import lombok.Data;
import lombok.EqualsAndHashCode;

import java.time.LocalDateTime;

/**
 * 超级管理员（admin 表）。状态：ACTIVE / DISABLED。
 *
 * 与普通用户使用隔离身份域（独立 JWT audience、独立登录入口）。
 * 管理员账号由部署配置预置（AdminInitializer），不通过用户注册产生。
 */
@Data
@EqualsAndHashCode(callSuper = true)
@TableName("admin")
public class Admin extends BaseEntity {

    /** 登录用户名，唯一 */
    private String username;

    /** 邮箱（中台二次验证码用），唯一 */
    private String email;

    /** 密码哈希(bcrypt) */
    private String passwordHash;

    /** 密码修改时间 */
    private LocalDateTime passwordModifiedAt;

    /** 状态: ACTIVE / DISABLED */
    private String status;

    /** 连续登录失败次数 */
    private Integer loginFailCount;

    /** 锁定到期时间(临时锁定，5 次失败锁 30 分钟) */
    private LocalDateTime lockUntil;

    /** 二次邮箱验证码哈希(一次性) */
    private String twoFactorCodeHash;

    /** 二次验证码过期时间 */
    private LocalDateTime twoFactorCodeExpireAt;
}
