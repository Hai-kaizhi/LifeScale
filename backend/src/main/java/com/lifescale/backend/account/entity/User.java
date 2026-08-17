package com.lifescale.backend.account.entity;

import com.baomidou.mybatisplus.annotation.TableName;
import lombok.Data;
import lombok.EqualsAndHashCode;

import java.time.LocalDateTime;

/**
 * 用户主表。userCode 不可变（对外用户码）；状态：ACTIVE / LOCKED / DISABLED。
 */
@Data
@EqualsAndHashCode(callSuper = true)
@TableName("user")
public class User extends BaseEntity {

    /** 对外不可变用户码（8 位纯字母数字短码，非数据库主键 id） */
    private String userCode;

    /** 账号状态: ACTIVE / LOCKED / DISABLED */
    private String status;

    private String nickname;

    private String avatarUrl;

    /** 密码哈希(bcrypt)，不存明文 */
    private String passwordHash;

    private LocalDateTime passwordModifiedAt;

    /** 连续登录失败次数 */
    private Integer loginFailCount;

    /** 锁定到期时间(临时锁定) */
    private LocalDateTime lockUntil;
}
