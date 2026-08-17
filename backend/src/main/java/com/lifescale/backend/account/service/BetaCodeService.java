package com.lifescale.backend.account.service;

import com.baomidou.mybatisplus.core.conditions.query.QueryWrapper;
import com.lifescale.backend.account.entity.BetaCode;
import com.lifescale.backend.account.entity.BetaCodeUse;
import com.lifescale.backend.account.mapper.BetaCodeMapper;
import com.lifescale.backend.account.mapper.BetaCodeUseMapper;
import com.lifescale.backend.account.util.BetaCodeHasher;
import com.lifescale.backend.common.response.ResultCode;
import com.lifescale.backend.common.exception.BusinessException;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.stereotype.Service;

import java.time.LocalDateTime;

/**
 * 内测码服务（R-131 内测码校验与原子占用）。
 *
 * 业务规则落地：
 * - R131-1：校验有效性（存在/未停用/未过期/未用尽 四条件同时满足）；
 * - R131-2：无效码不产生任何副作用（调用方负责不发包不建号）；
 * - R131-3：占用与建号同事务原子完成（consume 需在 @Transactional 内）；
 * - R131-4：并发占用兜底（条件 UPDATE affectedRows=0 即失败）；
 * - R131-6：过期/用尽码不可用且不可恢复；
 * - R131-7：占用记录可定位关联用户。
 */
@Slf4j
@Service
@RequiredArgsConstructor
public class BetaCodeService {

    private static final String STATUS_AVAILABLE = "AVAILABLE";

    private final BetaCodeMapper betaCodeMapper;
    private final BetaCodeUseMapper betaCodeUseMapper;

    /**
     * 校验内测码有效性（R131-1）。
     *
     * 用 SHA-256 哈希按 WHERE code_hash=? 直接定位记录，再校验状态/过期/用尽四条件。
     *
     * @param rawCode 用户输入的内测码明文
     * @return 有效的内测码实体；无效返回 null（调用方抛 BETA_CODE_INVALID，统一提示防探测）
     */
    public BetaCode validate(String rawCode) {
        if (rawCode == null || rawCode.isBlank()) {
            return null;
        }
        String codeHash = BetaCodeHasher.hash(rawCode);
        BetaCode betaCode = betaCodeMapper.selectOne(
                new QueryWrapper<BetaCode>().eq("code_hash", codeHash));
        if (betaCode == null) {
            return null;
        }
        return isValid(betaCode) ? betaCode : null;
    }

    /**
     * 原子占用内测码（R131-3 / R131-4）。
     *
     * 必须在调用方的 @Transactional 事务内调用（与建号同事务原子完成）。
     * 用条件 UPDATE 保证并发单胜者；uk_beta_code_user 兜底防同用户重复占用。
     *
     * @param betaCode 已校验有效的内测码实体
     * @param userId   占用关联的新用户 ID
     * @param clientIp 占用时客户端 IP（写占用记录，审计用）
     * @throws BusinessException 占用失败（并发单胜者失败/码已被该用户占用），调用方事务回滚
     */
    public void consume(BetaCode betaCode, Long userId, String clientIp) {
        // 1. 条件 UPDATE 原子自增 used_count（并发单胜者兜底）
        int affected = betaCodeMapper.incrementUsedCount(betaCode.getId());
        if (affected == 0) {
            // 并发占用失败或码已失效（R131-4）
            log.warn("内测码占用失败(并发或失效) betaCodeId={} userId={}", betaCode.getId(), userId);
            throw new BusinessException(ResultCode.BETA_CODE_INVALID);
        }

        // 2. 写占用记录（uk_beta_code_user 防同用户重复占用）
        BetaCodeUse useRecord = new BetaCodeUse();
        useRecord.setBetaCodeId(betaCode.getId());
        useRecord.setUserId(userId);
        useRecord.setClientIp(clientIp);
        try {
            betaCodeUseMapper.insert(useRecord);
        } catch (Exception e) {
            // 唯一键冲突说明该用户已占用过此码（重复提交兜底）
            log.warn("内测码占用记录写入失败(可能重复占用) betaCodeId={} userId={}", betaCode.getId(), userId);
            throw new BusinessException(ResultCode.BETA_CODE_INVALID);
        }

        log.info("内测码占用成功 betaCodeId={} userId={}", betaCode.getId(), userId);
    }

    /**
     * 创建内测码（供 dev 预置 + 未来中台/v0.3.3 R-142 复用）。
     *
     * @param maxUses  最大使用次数
     * @param expireAt 过期时间（null 表示不过期）
     * @param creator  创建者
     * @param remark   备注
     * @return 已创建的内测码实体（含明文，调用方负责不落库明文）
     */
    public BetaCode createBetaCode(int maxUses, LocalDateTime expireAt, String creator, String remark) {
        String rawCode = BetaCodeHasher.generate(10);
        BetaCode betaCode = new BetaCode();
        betaCode.setCodeHash(BetaCodeHasher.hash(rawCode));
        betaCode.setStatus(STATUS_AVAILABLE);
        betaCode.setMaxUses(maxUses);
        betaCode.setUsedCount(0);
        betaCode.setGmtExpire(expireAt);
        betaCode.setCreator(creator);
        betaCode.setRemark(remark);
        betaCodeMapper.insert(betaCode);
        // 明文回填到 remark 之外的临时字段不安全；这里返回实体后由调用方单独持有明文
        // 为便于 dev 预置打印明文，在 remark 后附明文标记（仅 dev 预置使用，生产中台不传明文）
        betaCode.setRemark(rawCode);
        return betaCode;
    }

    /**
     * 四条件有效性判断（R131-1）：状态=AVAILABLE + 未过期 + 未用尽。
     */
    private boolean isValid(BetaCode betaCode) {
        if (!STATUS_AVAILABLE.equals(betaCode.getStatus())) {
            return false;
        }
        if (betaCode.getUsedCount() != null && betaCode.getMaxUses() != null
                && betaCode.getUsedCount() >= betaCode.getMaxUses()) {
            return false;
        }
        if (betaCode.getGmtExpire() != null && betaCode.getGmtExpire().isBefore(LocalDateTime.now())) {
            return false;
        }
        return true;
    }
}
