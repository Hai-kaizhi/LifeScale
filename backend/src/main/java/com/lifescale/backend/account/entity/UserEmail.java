package com.lifescale.backend.account.entity;

import com.baomidou.mybatisplus.annotation.TableName;
import lombok.Data;
import lombok.EqualsAndHashCode;

import java.time.LocalDateTime;

/**
 * 用户邮箱。规范化邮箱全局唯一；验证成功后才可建号和登录。
 */
@Data
@EqualsAndHashCode(callSuper = true)
@TableName("user_email")
public class UserEmail extends BaseEntity {

    /** 关联 user.id（应用层维护，无外键） */
    private Long userId;

    /** 规范化邮箱(去空格+小写域名)，全局唯一 */
    private String normalizedEmail;

    /** 展示用原始邮箱 */
    private String displayEmail;

    /** 是否已验证: 0否 1是 */
    private Integer isVerified;

    private LocalDateTime verifiedAt;

    /** 是否主邮箱: 0否 1是 */
    private Integer isPrimary;
}
