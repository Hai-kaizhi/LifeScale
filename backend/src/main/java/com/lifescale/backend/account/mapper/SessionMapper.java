package com.lifescale.backend.account.mapper;

import com.baomidou.mybatisplus.core.mapper.BaseMapper;
import com.lifescale.backend.account.entity.Session;
import org.apache.ibatis.annotations.Param;
import org.apache.ibatis.annotations.Select;
import org.apache.ibatis.annotations.Update;

import java.time.LocalDateTime;

/**
 * 会话 Mapper（v0.3.1 扩展）。
 *
 * 新增会话链生命周期查询（R-133 刷新轮换/重放检测、R-134 退出、R-135/R-136 撤销其他会话）：
 * - {@link #selectByRefreshTokenHash}：凭刷新令牌哈希定位会话行；
 * - {@link #casRotateSession}：条件 CAS ACTIVE→ROTATED，并发轮换单胜者（R133-4）；
 * - {@link #revokeSession}：撤销指定 jti 的会话（重放检测/退出/强制撤销）；
 * - {@link #revokeOthersExcept}：撤销某用户除指定会话外的全部会话（密码变更，R135-6/R136-3）。
 *
 * 所有更新都通过条件 UPDATE（status 期望值）实现并发安全，避免覆盖更新。
 */
public interface SessionMapper extends BaseMapper<Session> {

    /**
     * 凭刷新令牌哈希查会话（R-133 重放检测入口）。
     * 注意：uk_jti 唯一，refreshTokenHash 在轮换链上也唯一（每次签发新令牌即作废旧令牌哈希）。
     */
    @Select("SELECT * FROM session WHERE refresh_token_hash = #{refreshTokenHash} AND is_deleted = 0 LIMIT 1")
    Session selectByRefreshTokenHash(@Param("refreshTokenHash") String refreshTokenHash);

    /**
     * 凭 jti 查会话（鉴权/退出用）。
     */
    @Select("SELECT * FROM session WHERE jti = #{jti} AND is_deleted = 0 LIMIT 1")
    Session selectByJti(@Param("jti") String jti);

    /**
     * 条件 CAS 轮换会话：仅当当前状态=期望状态时改为 ROTATED，返回影响行数。
     * 用于 R-133 滚动轮换——并发轮换同一 ACTIVE 令牌时只有一个请求返回 1（单胜者）。
     */
    @Update("UPDATE session SET status = 'ROTATED', gmt_modified = NOW() " +
            "WHERE id = #{id} AND status = #{expectedStatus} AND is_deleted = 0")
    int casRotateSession(@Param("id") Long id, @Param("expectedStatus") String expectedStatus);

    /**
     * 撤销指定会话（设置 status=REVOKED + 撤销时间 + 原因）。
     * 幂等：已 REVOKED/EXPIRED 的行不会再次匹配（R134-4 / R135-7 边界幂等）。
     */
    @Update("UPDATE session SET status = 'REVOKED', gmt_revoked = #{revokeTime}, " +
            "revoke_reason = #{reason}, gmt_modified = NOW() " +
            "WHERE jti = #{jti} AND status IN ('ACTIVE','ROTATED') AND is_deleted = 0")
    int revokeSession(@Param("jti") String jti, @Param("revokeTime") LocalDateTime revokeTime,
                      @Param("reason") String reason);

    /**
     * 撤销某用户除指定会话外的全部活跃/轮换会话（R135-6 / R136-3 密码变更撤销其他设备会话）。
     */
    @Update("UPDATE session SET status = 'REVOKED', gmt_revoked = #{revokeTime}, " +
            "revoke_reason = #{reason}, gmt_modified = NOW() " +
            "WHERE user_id = #{userId} AND jti <> #{exceptJti} " +
            "AND status IN ('ACTIVE','ROTATED') AND is_deleted = 0")
    int revokeOthersExcept(@Param("userId") Long userId, @Param("exceptJti") String exceptJti,
                           @Param("revokeTime") LocalDateTime revokeTime, @Param("reason") String reason);

    /**
     * 设备管理页撤销其他仍有效的会话。历史、已过期及令牌轮换记录保持原状态。
     */
    @Update("UPDATE session SET status = 'REVOKED', gmt_revoked = #{revokeTime}, " +
            "revoke_reason = #{reason}, gmt_modified = NOW() " +
            "WHERE user_id = #{userId} AND jti <> #{exceptJti} " +
            "AND status = 'ACTIVE' AND (gmt_expire IS NULL OR gmt_expire > #{revokeTime}) " +
            "AND is_deleted = 0")
    int revokeActiveOthersExcept(@Param("userId") Long userId, @Param("exceptJti") String exceptJti,
                                 @Param("revokeTime") LocalDateTime revokeTime,
                                 @Param("reason") String reason);

    /** 最多按给定时间窗口更新一次最近活动时间，避免账号请求造成高频写入。 */
    @Update("UPDATE session SET gmt_active = #{activeTime}, gmt_modified = NOW() " +
            "WHERE jti = #{jti} AND status = 'ACTIVE' AND is_deleted = 0 " +
            "AND (gmt_active IS NULL OR gmt_active < #{cutoff})")
    int touchActive(@Param("jti") String jti, @Param("activeTime") LocalDateTime activeTime,
                    @Param("cutoff") LocalDateTime cutoff);
}
