package com.lifescale.backend.account.mapper;

import com.baomidou.mybatisplus.core.mapper.BaseMapper;
import com.lifescale.backend.account.entity.BetaCode;
import org.apache.ibatis.annotations.Param;
import org.apache.ibatis.annotations.Update;

public interface BetaCodeMapper extends BaseMapper<BetaCode> {

    /**
     * 原子占用内测码（R131-3 / R131-4）。
     *
     * 用条件 UPDATE 保证并发安全（无 @Version 乐观锁，靠 SQL 条件兜底）：
     * 仅当 status=AVAILABLE 且 used_count &lt; max_uses 且未过期时，used_count 才 +1。
     *
     * @param id 内测码主键
     * @return 受影响行数：1=占用成功；0=并发失败或码已失效（不可用）
     */
    @Update("UPDATE beta_code SET used_count = used_count + 1, gmt_modified = NOW() " +
            "WHERE id = #{id} AND is_deleted = 0 AND status = 'AVAILABLE' " +
            "AND used_count < max_uses " +
            "AND (gmt_expire IS NULL OR gmt_expire > NOW())")
    int incrementUsedCount(@Param("id") Long id);
}
