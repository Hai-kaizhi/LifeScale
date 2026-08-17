package com.lifescale.backend.common.security;

import lombok.RequiredArgsConstructor;
import org.springframework.security.crypto.password.PasswordEncoder;
import org.springframework.stereotype.Service;

/**
 * 密码服务（RINF207-1 / G5）。
 *
 * - bcrypt 抗暴力破解哈希，work factor 10（由 SecurityConfig 注册）；
 * - 每密码独立随机盐（bcrypt 内置）；
 * - 登录校验比对哈希；错误信息统一脱敏（由调用方处理，不在此区分）。
 */
@Service
@RequiredArgsConstructor
public class PasswordService {

    private final PasswordEncoder passwordEncoder;

    /**
     * 对原始密码做哈希（注册/修改密码时）。
     */
    public String encode(String rawPassword) {
        return passwordEncoder.encode(rawPassword);
    }

    /**
     * 校验原始密码与哈希是否匹配（登录时）。
     */
    public boolean matches(String rawPassword, String encodedPassword) {
        if (rawPassword == null || encodedPassword == null) {
            return false;
        }
        return passwordEncoder.matches(rawPassword, encodedPassword);
    }

    /**
     * 密码重哈希升级判断（work factor 提升后，可在登录时静默升级）。
     */
    public boolean needsUpgrade(String encodedPassword) {
        return passwordEncoder.upgradeEncoding(encodedPassword);
    }
}
