package com.lifescale.backend.account.mapper;

import com.baomidou.mybatisplus.core.mapper.BaseMapper;
import com.lifescale.backend.account.entity.User;
import org.apache.ibatis.annotations.Param;
import org.apache.ibatis.annotations.Select;
import org.apache.ibatis.annotations.Update;

import java.time.LocalDateTime;

/**
 * 用户 Mapper（v0.3.1 扩展）。
 *
 * 新增登录失败锁定 / 成功重置的条件 UPDATE（R-132 登录）：
 * - {@link #incrementLoginFailAndLock}：失败计数+1，达阈值则置锁定状态（CAS 防并发覆盖）；
 * - {@link #resetLoginFailAndUnlock}：登录成功清零失败计数并恢复正常状态。
 */
public interface UserMapper extends BaseMapper<User> {

    /**
     * 登录失败：失败计数+1；当达到 {@code lockThreshold} 时置 status=LOCKED + lockUntil。
     * 只在失败次数达到阈值的那一次写入锁定字段（避免每次失败都改 lockUntil）。
     * 新失败计数通过 {@code loginFailCount + 1} 表达式由数据库计算（CAS 自增，并发安全）。
     */
    @Update("UPDATE user SET login_fail_count = login_fail_count + 1, " +
            "status = CASE WHEN login_fail_count + 1 >= #{lockThreshold} THEN 'LOCKED' ELSE status END, " +
            "lock_until = CASE WHEN login_fail_count + 1 >= #{lockThreshold} THEN #{lockUntil} ELSE lock_until END, " +
            "gmt_modified = NOW() " +
            "WHERE id = #{userId} AND is_deleted = 0")
    int incrementLoginFailAndLock(@Param("userId") Long userId, @Param("lockThreshold") int lockThreshold,
                                  @Param("lockUntil") LocalDateTime lockUntil);

    /**
     * 登录成功：清零失败计数，恢复正常状态，清空 lockUntil（R132-6）。
     */
    @Update("UPDATE user SET login_fail_count = 0, status = 'ACTIVE', lock_until = NULL, " +
            "gmt_modified = NOW() WHERE id = #{userId} AND is_deleted = 0")
    int resetLoginFailAndUnlock(@Param("userId") Long userId);

    /**
     * 更新密码哈希 + 密码修改时间（R-135 / R-136）。
     */
    @Update("UPDATE user SET password_hash = #{passwordHash}, password_modified_at = #{modifiedAt}, " +
            "gmt_modified = NOW() WHERE id = #{userId} AND is_deleted = 0")
    int updatePassword(@Param("userId") Long userId, @Param("passwordHash") String passwordHash,
                       @Param("modifiedAt") LocalDateTime modifiedAt);

    /**
     * 条件 CAS 状态变更（R-141 版本校验防并发覆盖）。
     *
     * 仅当当前状态=期望状态时改为新状态，返回影响行数；0 表示状态已被并发改变（提示刷新）。
     * 同时清零失败计数与锁定（启用/解锁场景）。
     *
     * @param newStatus     目标状态（ACTIVE / DISABLED）
     * @param expectedStatus 期望的当前状态（乐观锁）
     * @param clearLock      是否清零 login_fail_count 与 lock_until（启用/解锁时 true，禁用时 false）
     */
    @Update("UPDATE user SET status = #{newStatus}, " +
            "login_fail_count = CASE WHEN #{clearLock} = 1 THEN 0 ELSE login_fail_count END, " +
            "lock_until = CASE WHEN #{clearLock} = 1 THEN NULL ELSE lock_until END, " +
            "gmt_modified = NOW() " +
            "WHERE id = #{userId} AND status = #{expectedStatus} AND is_deleted = 0")
    int casUpdateStatus(@Param("userId") Long userId, @Param("newStatus") String newStatus,
                        @Param("expectedStatus") String expectedStatus, @Param("clearLock") int clearLock);

    /**
     * 无条件状态变更（解锁临时锁定账号；不依赖期望状态，因为 LOCKED→ACTIVE 是确定性转换）。
     * 仅当当前状态=LOCKED 时解锁为 ACTIVE。
     */
    @Update("UPDATE user SET status = 'ACTIVE', login_fail_count = 0, lock_until = NULL, " +
            "gmt_modified = NOW() WHERE id = #{userId} AND status = 'LOCKED' AND is_deleted = 0")
    int unlockUser(@Param("userId") Long userId);

    /**
     * 按主键查询用户（含已逻辑删除的，绕过 @TableLogic）。
     *
     * 供中台审计场景使用：如内测码详情需展示"曾经注册过但已删除"的用户。
     * 关联关系（beta_code_use.user_id）不随用户删除而丢失，只是常规查询被 is_deleted 过滤。
     */
    @Select("SELECT * FROM user WHERE id = #{userId}")
    User selectByIdIncludeDeleted(@Param("userId") Long userId);
}
