package com.lifescale.backend.account.entity;

import com.baomidou.mybatisplus.annotation.TableName;
import lombok.Data;
import lombok.EqualsAndHashCode;

import java.time.LocalDateTime;

/**
 * 内测码。状态：AVAILABLE / EXHAUSTED / EXPIRED / DISABLED，不可恢复为可用。
 */
@Data
@EqualsAndHashCode(callSuper = true)
@TableName("beta_code")
public class BetaCode extends BaseEntity {

    /** 内测码哈希(存哈希不存原文) */
    private String codeHash;

    /** 状态: AVAILABLE / EXHAUSTED / EXPIRED / DISABLED */
    private String status;

    /** 最大使用次数 */
    private Integer maxUses;

    /** 已使用次数 */
    private Integer usedCount;

    /** 有效期到期时间 */
    private LocalDateTime gmtExpire;

    private LocalDateTime gmtDisabled;

    private String creator;

    private String remark;
}
