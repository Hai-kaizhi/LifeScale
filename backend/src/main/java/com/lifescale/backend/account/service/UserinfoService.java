package com.lifescale.backend.account.service;

import com.baomidou.mybatisplus.core.conditions.query.QueryWrapper;
import com.lifescale.backend.account.dto.resp.UserinfoResponse;
import com.lifescale.backend.account.entity.User;
import com.lifescale.backend.account.entity.UserEmail;
import com.lifescale.backend.account.entity.UserPhone;
import com.lifescale.backend.account.mapper.UserEmailMapper;
import com.lifescale.backend.account.mapper.UserPhoneMapper;
import lombok.RequiredArgsConstructor;
import org.springframework.stereotype.Service;

/**
 * 用户资料构建服务（v0.3.1 抽取共享）。
 *
 * 供登录 / /users/me / 刷新后等场景统一构建对外用户资料（不含密码哈希等敏感字段）。
 * 手机号在短信能力上线前保持未验证状态，但可作为手机号 + 密码登录标识。
 */
@Service
@RequiredArgsConstructor
public class UserinfoService {

    private final UserEmailMapper userEmailMapper;
    private final UserPhoneMapper userPhoneMapper;

    /**
     * 按 userId 构建用户资料（查主邮箱 + 主手机号）。
     */
    public UserinfoResponse buildByUserId(User user) {
        UserEmail email = userEmailMapper.selectOne(
                new QueryWrapper<UserEmail>().eq("user_id", user.getId()).eq("is_primary", 1));
        UserPhone phone = userPhoneMapper.selectOne(
                new QueryWrapper<UserPhone>().eq("user_id", user.getId()).eq("is_primary", 1));
        return UserinfoResponse.builder()
                .userCode(user.getUserCode())
                .email(email != null ? email.getDisplayEmail() : null)
                .phone(phone != null ? phone.getDisplayPhone() : null)
                .phoneVerified(phone != null && Integer.valueOf(1).equals(phone.getIsVerified()))
                .nickname(user.getNickname())
                .status(user.getStatus())
                .build();
    }
}
