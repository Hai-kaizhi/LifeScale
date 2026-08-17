package com.lifescale.backend.account.entity;

import com.baomidou.mybatisplus.annotation.TableName;
import lombok.Data;
import lombok.EqualsAndHashCode;

/**
 * 内测码占用记录。占用与建号同事务原子完成。
 * uk(beta_code_id, user_id) 防重复占用。
 */
@Data
@EqualsAndHashCode(callSuper = true)
@TableName("beta_code_use")
public class BetaCodeUse extends BaseEntity {

    private Long betaCodeId;

    private Long userId;

    private String clientIp;
}
