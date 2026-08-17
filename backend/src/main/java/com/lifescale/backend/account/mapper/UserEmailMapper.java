package com.lifescale.backend.account.mapper;

import com.baomidou.mybatisplus.core.mapper.BaseMapper;
import com.lifescale.backend.account.entity.UserEmail;
import org.apache.ibatis.annotations.Param;
import org.apache.ibatis.annotations.Select;

public interface UserEmailMapper extends BaseMapper<UserEmail> {

    /**
     * 查询用户主邮箱（含已逻辑删除的，绕过 @TableLogic）。
     * 供中台审计场景：内测码详情需展示已删除用户注册时的原始邮箱（display_email 未被改）。
     */
    @Select("SELECT * FROM user_email WHERE user_id = #{userId} AND is_primary = 1 ORDER BY is_deleted ASC LIMIT 1")
    UserEmail selectPrimaryIncludeDeleted(@Param("userId") Long userId);
}
