package com.lifescale.backend.account.config;

import com.baomidou.mybatisplus.core.conditions.query.QueryWrapper;
import com.lifescale.backend.account.entity.BetaCode;
import com.lifescale.backend.account.mapper.BetaCodeMapper;
import com.lifescale.backend.account.service.BetaCodeService;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.boot.CommandLineRunner;
import org.springframework.context.annotation.Profile;
import org.springframework.stereotype.Component;

import java.time.LocalDateTime;

/**
 * dev 环境内测码预置（R131-8：本版本以预置/CLI 方式提供可用码）。
 *
 * 仅 dev profile 启用；启动时若 beta_code 表无 AVAILABLE 记录，则预置若干测试用内测码，
 * 明文打印到日志方便手工测试注册流程。生产环境不预置（中台生成管理在 v0.3.3 R-142）。
 */
@Slf4j
@Component
@Profile("dev")
@RequiredArgsConstructor
public class BetaCodeInitializer implements CommandLineRunner {

    private static final String STATUS_AVAILABLE = "AVAILABLE";

    private final BetaCodeMapper betaCodeMapper;
    private final BetaCodeService betaCodeService;

    @Override
    public void run(String... args) {
        Long availableCount = betaCodeMapper.selectCount(
                new QueryWrapper<BetaCode>().eq("status", STATUS_AVAILABLE));
        if (availableCount != null && availableCount > 0) {
            log.info("[dev] 已存在 {} 个 AVAILABLE 内测码，跳过预置", availableCount);
            return;
        }

        log.info("[dev] 预置测试用内测码（仅 dev，明文不入库，仅打印日志）...");

        // 1. 多次使用码（maxUses=10，无过期）
        BetaCode multi = betaCodeService.createBetaCode(10, null, "dev-initializer", "多次使用测试码");

        // 2. 单次使用码（maxUses=1，无过期）
        BetaCode single = betaCodeService.createBetaCode(1, null, "dev-initializer", "单次使用测试码");

        // 3. 已过期码（用于测试 AC-D5-1-2 无效码场景）
        BetaCode expired = betaCodeService.createBetaCode(10, LocalDateTime.now().minusDays(1),
                "dev-initializer", "已过期测试码");

        log.info("==================================================");
        log.info("[dev] 预置内测码就绪（明文仅此打印，DB 只存哈希）：");
        log.info("[dev] 多次使用(maxUses=10): {}", multi.getRemark());
        log.info("[dev] 单次使用(maxUses=1) : {}", single.getRemark());
        log.info("[dev] 已过期(测试无效)   : {}", expired.getRemark());
        log.info("==================================================");
    }
}
