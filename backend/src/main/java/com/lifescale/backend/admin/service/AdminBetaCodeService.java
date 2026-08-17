package com.lifescale.backend.admin.service;

import com.baomidou.mybatisplus.core.conditions.query.QueryWrapper;
import com.lifescale.backend.account.entity.BetaCode;
import com.lifescale.backend.account.mapper.BetaCodeMapper;
import com.lifescale.backend.account.service.BetaCodeService;
import com.lifescale.backend.account.util.BetaCodeHasher;
import com.lifescale.backend.admin.dto.req.AdminBetaCodeEditRequest;
import com.lifescale.backend.admin.dto.req.AdminBetaCodeGenerateRequest;
import com.lifescale.backend.admin.dto.resp.AdminBetaCodeSummary;
import com.lifescale.backend.common.exception.BusinessException;
import com.lifescale.backend.common.response.ResultCode;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.stereotype.Service;

import java.time.LocalDateTime;
import java.util.ArrayList;
import java.util.List;

/**
 * 中台内测码管理（生成/查询/编辑/停用/删除）。
 */
@Slf4j
@Service
@RequiredArgsConstructor
public class AdminBetaCodeService {

    private static final String STATUS_DISABLED = "DISABLED";
    private static final String STATUS_AVAILABLE = "AVAILABLE";
    private static final String STATUS_EXPIRED = "EXPIRED";
    private static final String STATUS_EXHAUSTED = "EXHAUSTED";

    private final BetaCodeService betaCodeService;
    private final BetaCodeMapper betaCodeMapper;
    private final AdminAuditRecorder adminAuditRecorder;

    /**
     * 批量生成内测码，返回完整码值。
     *
     * 明文码值存入 remark 字段（中台管理用途，列表直接展示完整码值，不做掩码）。
     */
    public List<AdminBetaCodeSummary> generate(Long adminId, String adminUsername,
                                               AdminBetaCodeGenerateRequest req, String clientIp) {
        if (req.getMaxUses() == null || req.getMaxUses() < 1) {
            throw new BusinessException(ResultCode.INVALID_PARAM, "使用上限必须大于 0");
        }

        List<AdminBetaCodeSummary> results = new ArrayList<>();
        int success = 0;
        int failure = 0;
        for (int i = 0; i < req.getCount(); i++) {
            try {
                BetaCode created = betaCodeService.createBetaCode(
                        req.getMaxUses(), req.getExpireAt(), adminUsername, req.getRemark());
                // createBetaCode 把明文回填到 remark
                String plain = created.getRemark();
                // 把用户备注和明文码值都存入 remark（格式：备注 | 码值），便于列表展示
                String remarkWithCode = req.getRemark() != null ? req.getRemark() + " | " + plain : plain;
                created.setRemark(remarkWithCode);
                betaCodeMapper.updateById(created);

                results.add(toSummary(created, plain));
                success++;
            } catch (Exception e) {
                log.warn("内测码生成失败 index={} admin={}", i, adminUsername, e);
                failure++;
            }
        }
        adminAuditRecorder.record(adminId, "GENERATE_BETA_CODE", null,
                "count=" + req.getCount() + " maxUses=" + req.getMaxUses() + " success=" + success + " failure=" + failure,
                failure > 0 ? "PARTIAL" : "SUCCESS", clientIp);
        return results;
    }

    /**
     * 查询内测码列表（完整码值，不做掩码）。
     */
    public List<AdminBetaCodeSummary> list(String status) {
        QueryWrapper<BetaCode> qw = new QueryWrapper<>();
        if (status != null && !status.isBlank()) {
            qw.eq("status", status);
        }
        qw.orderByDesc("gmt_create");
        List<BetaCode> codes = betaCodeMapper.selectList(qw);
        List<AdminBetaCodeSummary> result = new ArrayList<>();
        for (BetaCode c : codes) {
            result.add(toSummary(c, extractPlainCode(c)));
        }
        return result;
    }

    /**
     * 编辑内测码（修改上限/有效期/备注，不改码值和已用次数）。
     */
    public AdminBetaCodeSummary edit(Long adminId, Long betaCodeId, AdminBetaCodeEditRequest req, String clientIp) {
        BetaCode code = betaCodeMapper.selectById(betaCodeId);
        if (code == null) {
            throw new BusinessException(ResultCode.BETA_CODE_NOT_FOUND);
        }
        if (req.getMaxUses() != null && req.getMaxUses() >= 1) {
            code.setMaxUses(req.getMaxUses());
        }
        if (req.getExpireAt() != null) {
            code.setGmtExpire(req.getExpireAt());
        }
        if (req.getRemark() != null) {
            String plain = extractPlainCode(code);
            code.setRemark(req.getRemark() != null && !req.getRemark().isBlank()
                    ? req.getRemark() + " | " + plain : plain);
        }
        betaCodeMapper.updateById(code);
        adminAuditRecorder.record(adminId, "EDIT_BETA_CODE", String.valueOf(betaCodeId), "编辑内测码", "SUCCESS", clientIp);
        return toSummary(code, extractPlainCode(code));
    }

    /**
     * 停用内测码（直接停用，不需要原因）。
     */
    public void disable(Long adminId, Long betaCodeId, String clientIp) {
        BetaCode code = betaCodeMapper.selectById(betaCodeId);
        if (code == null) {
            throw new BusinessException(ResultCode.BETA_CODE_NOT_FOUND);
        }
        if (!STATUS_DISABLED.equals(code.getStatus())) {
            code.setStatus(STATUS_DISABLED);
            code.setGmtDisabled(LocalDateTime.now());
            betaCodeMapper.updateById(code);
        }
        adminAuditRecorder.record(adminId, "DISABLE_BETA_CODE", String.valueOf(betaCodeId), "停用", "SUCCESS", clientIp);
    }

    /**
     * 启用内测码（停用的逆操作）。
     *
     * 仅对 DISABLED 状态有效；启用后按实际重新评估目标状态（而非无脑设回 AVAILABLE）：
     * - 已过期（gmtExpire &lt; now）→ EXPIRED
     * - 已用尽（usedCount &ge; maxUses）→ EXHAUSTED
     * - 否则 → AVAILABLE
     * 并清空 gmtDisabled。
     *
     * 安全性：即便设为 AVAILABLE，注册时 BetaCodeService.isValid 仍会兜底拦截已过期/已用尽的码，
     * 不会出现假可用；这里精确评估只是让状态字段如实反映客观事实。
     */
    public void enable(Long adminId, Long betaCodeId, String clientIp) {
        BetaCode code = betaCodeMapper.selectById(betaCodeId);
        if (code == null) {
            throw new BusinessException(ResultCode.BETA_CODE_NOT_FOUND);
        }
        if (!STATUS_DISABLED.equals(code.getStatus())) {
            throw new BusinessException(ResultCode.CONFLICT_STATE, "当前状态无需启用");
        }
        String targetStatus = evaluateActiveStatus(code);
        code.setStatus(targetStatus);
        code.setGmtDisabled(null);
        betaCodeMapper.updateById(code);
        adminAuditRecorder.record(adminId, "ENABLE_BETA_CODE", String.valueOf(betaCodeId),
                "启用→" + targetStatus, "SUCCESS", clientIp);
    }

    /**
     * 按过期/用尽情况评估启用后的真实状态（与 BetaCodeService.isValid 的后三条件对齐）。
     */
    private String evaluateActiveStatus(BetaCode code) {
        if (code.getGmtExpire() != null && code.getGmtExpire().isBefore(LocalDateTime.now())) {
            return STATUS_EXPIRED;
        }
        if (code.getUsedCount() != null && code.getMaxUses() != null
                && code.getUsedCount() >= code.getMaxUses()) {
            return STATUS_EXHAUSTED;
        }
        return STATUS_AVAILABLE;
    }

    /**
     * 删除内测码（逻辑删除）。
     */
    public void delete(Long adminId, Long betaCodeId, String clientIp) {
        BetaCode code = betaCodeMapper.selectById(betaCodeId);
        if (code == null) {
            throw new BusinessException(ResultCode.BETA_CODE_NOT_FOUND);
        }
        betaCodeMapper.deleteById(betaCodeId);
        adminAuditRecorder.record(adminId, "DELETE_BETA_CODE", String.valueOf(betaCodeId), "删除", "SUCCESS", clientIp);
    }

    /**
     * 从 remark 字段提取明文码值（格式：备注 | 码值，或纯码值）。
     */
    private String extractPlainCode(BetaCode c) {
        if (c.getRemark() == null || c.getRemark().isBlank()) {
            return c.getCodeHash(); // 兜底：无明文时显示哈希
        }
        String remark = c.getRemark();
        int sep = remark.lastIndexOf(" | ");
        if (sep >= 0 && sep + 3 < remark.length()) {
            return remark.substring(sep + 3);
        }
        return remark;
    }

    /**
     * 提取备注（不含码值）。
     */
    private String extractRemark(BetaCode c) {
        if (c.getRemark() == null) return null;
        int sep = c.getRemark().lastIndexOf(" | ");
        if (sep >= 0) {
            return c.getRemark().substring(0, sep);
        }
        return null;
    }

    private AdminBetaCodeSummary toSummary(BetaCode c, String plainCode) {
        return AdminBetaCodeSummary.builder()
                .id(c.getId())
                .code(plainCode)
                .masked(false)
                .status(c.getStatus())
                .maxUses(c.getMaxUses())
                .usedCount(c.getUsedCount())
                .gmtExpire(c.getGmtExpire())
                .gmtDisabled(c.getGmtDisabled())
                .creator(c.getCreator())
                .remark(extractRemark(c))
                .gmtCreate(c.getGmtCreate())
                .build();
    }
}
