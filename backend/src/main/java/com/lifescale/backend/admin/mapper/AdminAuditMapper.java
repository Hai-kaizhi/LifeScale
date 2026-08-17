package com.lifescale.backend.admin.mapper;

import com.baomidou.mybatisplus.core.mapper.BaseMapper;
import com.lifescale.backend.admin.entity.AdminAudit;

/**
 * 管理员操作审计 Mapper（R-143 管理员处置可追溯）。
 *
 * 追加写：只 insert + select，不提供 update/delete 单条（业务层保证）。
 */
public interface AdminAuditMapper extends BaseMapper<AdminAudit> {
}
