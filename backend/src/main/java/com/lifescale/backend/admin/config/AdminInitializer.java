package com.lifescale.backend.admin.config;

import com.baomidou.mybatisplus.core.conditions.query.QueryWrapper;
import com.lifescale.backend.admin.entity.Admin;
import com.lifescale.backend.admin.mapper.AdminMapper;
import com.lifescale.backend.common.security.PasswordService;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.boot.CommandLineRunner;
import org.springframework.stereotype.Component;

import java.time.LocalDateTime;

/**
 * 超级管理员预置（R140-1：管理员账号由部署配置预置）。
 *
 * 启动时若 admin 表不存在配置用户名的记录，则预置超级管理员（bcrypt 哈希存储）。
 * 用户名/密码/邮箱来自 lifescale.admin.bootstrap.* 配置：
 *   - dev：application-dev.yml 默认 admin / admin123456 / admin@lifescale.local
 *   - prod：环境变量 ADMIN_BOOTSTRAP_USERNAME / ADMIN_BOOTSTRAP_PASSWORD / ADMIN_BOOTSTRAP_EMAIL
 * 用户名或密码为空时跳过（生产未配置则不预置任何账号）。
 * 已存在同用户名记录时不覆盖，密码修改走中台。
 */
@Slf4j
@Component
@RequiredArgsConstructor
public class AdminInitializer implements CommandLineRunner {

    private static final String STATUS_ACTIVE = "ACTIVE";

    private final AdminMapper adminMapper;
    private final PasswordService passwordService;

    @Value("${lifescale.admin.bootstrap.username:}")
    private String bootstrapUsername;

    @Value("${lifescale.admin.bootstrap.password:}")
    private String bootstrapPassword;

    @Value("${lifescale.admin.bootstrap.email:}")
    private String bootstrapEmail;

    @Override
    public void run(String... args) {
        if (isBlank(bootstrapUsername) || isBlank(bootstrapPassword)) {
            log.info("未配置管理员预置（lifescale.admin.bootstrap），跳过");
            return;
        }

        Long exists = adminMapper.selectCount(new QueryWrapper<Admin>().eq("username", bootstrapUsername));
        if (exists != null && exists > 0) {
            log.info("超级管理员 {} 已存在，跳过预置", bootstrapUsername);
            return;
        }

        log.info("预置超级管理员 {} ...", bootstrapUsername);
        Admin admin = new Admin();
        admin.setUsername(bootstrapUsername);
        admin.setEmail(isBlank(bootstrapEmail) ? bootstrapUsername + "@lifescale.local" : bootstrapEmail);
        admin.setPasswordHash(passwordService.encode(bootstrapPassword));
        admin.setPasswordModifiedAt(LocalDateTime.now());
        admin.setStatus(STATUS_ACTIVE);
        admin.setLoginFailCount(0);
        adminMapper.insert(admin);

        // 密码不打印日志，明文只存在于部署配置（.env / application-dev.yml）中
        log.info("超级管理员 {} 就绪", bootstrapUsername);
    }

    private boolean isBlank(String value) {
        return value == null || value.trim().isEmpty();
    }
}
