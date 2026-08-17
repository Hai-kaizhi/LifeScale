package com.lifescale.backend.sync.mapper;

import com.baomidou.mybatisplus.core.mapper.BaseMapper;
import com.lifescale.backend.sync.entity.SyncMutation;

/**
 * 变更提交记录 Mapper（R-INF-209 幂等去重）。
 */
public interface SyncMutationMapper extends BaseMapper<SyncMutation> {
}
