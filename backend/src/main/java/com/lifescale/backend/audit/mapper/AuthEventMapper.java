package com.lifescale.backend.audit.mapper;

import com.baomidou.mybatisplus.core.mapper.BaseMapper;
import com.lifescale.backend.audit.entity.AuthEvent;

/**
 * 认证事件审计 Mapper。
 *
 * 审计表只追加写、不逻辑删除，故不参与全局逻辑删除（auth_event 无 is_deleted 字段）。
 */
public interface AuthEventMapper extends BaseMapper<AuthEvent> {
}
