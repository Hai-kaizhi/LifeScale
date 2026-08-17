package com.lifescale.backend.account.entity;

import com.baomidou.mybatisplus.annotation.TableName;
import lombok.Data;
import lombok.EqualsAndHashCode;

import java.time.LocalDateTime;

/**
 * 用户手机号。E.164 规范保存；短信归属未验证时仍可作为密码登录别名。
 */
@Data
@EqualsAndHashCode(callSuper = true)
@TableName("user_phone")
public class UserPhone extends BaseEntity {

    private Long userId;

    /** E.164 规范手机号，全局唯一 */
    private String phoneE164;

    /** 展示用手机号(默认+86) */
    private String displayPhone;

    /** 是否已验证: 首版始终 0 */
    private Integer isVerified;

    private LocalDateTime verifiedAt;

    private Integer isPrimary;
}
