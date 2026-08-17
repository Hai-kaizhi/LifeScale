package com.lifescale.backend.admin.mapper;

import com.baomidou.mybatisplus.core.mapper.BaseMapper;
import com.lifescale.backend.admin.entity.Admin;
import org.apache.ibatis.annotations.Param;
import org.apache.ibatis.annotations.Select;
import org.apache.ibatis.annotations.Update;

import java.time.LocalDateTime;

/**
 * 管理员 Mapper（R-140 登录失败锁定 / 二次验证码 / 状态管理）。
 *
 * 条件 UPDATE 保证并发安全（CAS），避免覆盖更新。
 */
public interface AdminMapper extends BaseMapper<Admin> {

    /**
     * 登录失败：失败计数+1；达阈值时置 status=ACTIVE 不变（管理员锁定用 lock_until 表达，不改 status）+ lock_until。
     * 设计说明：管理员"锁定"通过 lock_until 表达（锁定期内拒绝登录），status 仅表达 ACTIVE/DISABLED，
     * 区别于用户端 LOCKED 状态——这样启用/禁用与临时锁定解耦。
     */
    @Update("UPDATE admin SET login_fail_count = login_fail_count + 1, " +
            "lock_until = CASE WHEN login_fail_count + 1 >= #{lockThreshold} THEN #{lockUntil} ELSE lock_until END, " +
            "gmt_modified = NOW() " +
            "WHERE id = #{adminId} AND is_deleted = 0")
    int incrementLoginFailAndLock(@Param("adminId") Long adminId, @Param("lockThreshold") int lockThreshold,
                                  @Param("lockUntil") LocalDateTime lockUntil);

    /**
     * 登录成功：清零失败计数与锁定（R140-4）。
     */
    @Update("UPDATE admin SET login_fail_count = 0, lock_until = NULL, gmt_modified = NOW() " +
            "WHERE id = #{adminId} AND is_deleted = 0")
    int resetLoginFailAndUnlock(@Param("adminId") Long adminId);

    /**
     * 更新二次验证码（哈希 + 过期时间）。
     */
    @Update("UPDATE admin SET two_factor_code_hash = #{codeHash}, two_factor_code_expire_at = #{expireAt}, " +
            "gmt_modified = NOW() WHERE id = #{adminId} AND is_deleted = 0")
    int updateTwoFactorCode(@Param("adminId") Long adminId, @Param("codeHash") String codeHash,
                            @Param("expireAt") LocalDateTime expireAt);

    /**
     * 清除二次验证码（验证成功/失败达上限后作废）。
     */
    @Update("UPDATE admin SET two_factor_code_hash = NULL, two_factor_code_expire_at = NULL, " +
            "gmt_modified = NOW() WHERE id = #{adminId} AND is_deleted = 0")
    int clearTwoFactorCode(@Param("adminId") Long adminId);

    /**
     * 更新密码哈希 + 修改时间（管理员改密，预留）。
     */
    @Update("UPDATE admin SET password_hash = #{passwordHash}, password_modified_at = #{modifiedAt}, " +
            "gmt_modified = NOW() WHERE id = #{adminId} AND is_deleted = 0")
    int updatePassword(@Param("adminId") Long adminId, @Param("passwordHash") String passwordHash,
                       @Param("modifiedAt") LocalDateTime modifiedAt);

    /**
     * 统计当前有效（ACTIVE）超级管理员数量（R141-8 最后超管保护）。
     */
    @Select("SELECT COUNT(*) FROM admin WHERE status = 'ACTIVE' AND is_deleted = 0")
    int countActiveAdmins();
}
