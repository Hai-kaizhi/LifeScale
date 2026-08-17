package com.lifescale.backend.admin.service;

import com.lifescale.backend.account.entity.BetaCode;
import com.lifescale.backend.account.mapper.BetaCodeMapper;
import com.lifescale.backend.account.service.BetaCodeService;
import com.lifescale.backend.admin.dto.req.AdminBetaCodeEditRequest;
import com.lifescale.backend.admin.dto.req.AdminBetaCodeGenerateRequest;
import com.lifescale.backend.admin.dto.resp.AdminBetaCodeSummary;
import com.lifescale.backend.common.exception.BusinessException;
import com.lifescale.backend.common.response.ResultCode;
import org.junit.jupiter.api.DisplayName;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.extension.ExtendWith;
import org.mockito.InjectMocks;
import org.mockito.Mock;
import org.mockito.junit.jupiter.MockitoExtension;

import java.time.LocalDateTime;
import java.util.List;

import static org.junit.jupiter.api.Assertions.*;
import static org.mockito.ArgumentMatchers.*;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

/**
 * 中台内测码管理服务测试（生成/编辑/停用/删除）。
 */
@DisplayName("中台内测码管理 AdminBetaCodeService")
@ExtendWith(MockitoExtension.class)
class AdminBetaCodeServiceTest {

    @Mock private BetaCodeService betaCodeService;
    @Mock private BetaCodeMapper betaCodeMapper;
    @Mock private AdminAuditRecorder adminAuditRecorder;

    @InjectMocks
    private AdminBetaCodeService adminBetaCodeService;

    @Test
    @DisplayName("生成 1 个内测码 → 返回完整码值（masked=false），creator 为管理员用户名")
    void generateSingle() {
        AdminBetaCodeGenerateRequest req = new AdminBetaCodeGenerateRequest();
        req.setCount(1);
        req.setMaxUses(1);
        BetaCode created = new BetaCode();
        created.setId(1L);
        created.setStatus("AVAILABLE");
        created.setMaxUses(1);
        created.setCodeHash("hash1");
        created.setCreator("admin");
        created.setRemark("PLAINCODE1");
        created.setGmtCreate(LocalDateTime.now());
        when(betaCodeService.createBetaCode(anyInt(), any(), eq("admin"), any())).thenReturn(created);

        List<AdminBetaCodeSummary> result = adminBetaCodeService.generate(1L, "admin", req, "127.0.0.1");

        assertEquals(1, result.size());
        assertEquals("PLAINCODE1", result.get(0).getCode());
        assertFalse(result.get(0).getMasked());
        assertEquals("admin", result.get(0).getCreator());
    }

    @Test
    @DisplayName("零次上限拒绝")
    void generateZeroMaxUsesRejected() {
        AdminBetaCodeGenerateRequest req = new AdminBetaCodeGenerateRequest();
        req.setCount(1);
        req.setMaxUses(0);

        BusinessException ex = assertThrows(BusinessException.class,
                () -> adminBetaCodeService.generate(1L, "admin", req, "127.0.0.1"));
        assertEquals(ResultCode.INVALID_PARAM, ex.getResultCode());
    }

    @Test
    @DisplayName("停用 → status=DISABLED（不需要原因）")
    void disableBetaCode() {
        BetaCode code = new BetaCode();
        code.setId(5L);
        code.setStatus("AVAILABLE");
        when(betaCodeMapper.selectById(5L)).thenReturn(code);

        adminBetaCodeService.disable(1L, 5L, "127.0.0.1");

        assertEquals("DISABLED", code.getStatus());
        assertNotNull(code.getGmtDisabled());
        verify(betaCodeMapper).updateById(code);
    }

    @Test
    @DisplayName("编辑内测码 → 修改上限/有效期，不改码值和已用次数")
    void editBetaCode() {
        BetaCode code = new BetaCode();
        code.setId(5L);
        code.setStatus("AVAILABLE");
        code.setMaxUses(1);
        code.setUsedCount(0);
        code.setRemark("备注 | ABC123");
        when(betaCodeMapper.selectById(5L)).thenReturn(code);

        AdminBetaCodeEditRequest editReq = new AdminBetaCodeEditRequest();
        editReq.setMaxUses(10);
        editReq.setExpireAt(LocalDateTime.of(2026, 12, 31, 23, 59, 59));
        editReq.setRemark("新备注");

        AdminBetaCodeSummary result = adminBetaCodeService.edit(1L, 5L, editReq, "127.0.0.1");

        assertEquals(10, code.getMaxUses());
        assertEquals(0, code.getUsedCount()); // 已用次数不变
        assertEquals("ABC123", result.getCode()); // 码值不变
        verify(betaCodeMapper).updateById(code);
    }

    @Test
    @DisplayName("删除内测码 → 调用 deleteById")
    void deleteBetaCode() {
        BetaCode code = new BetaCode();
        code.setId(5L);
        when(betaCodeMapper.selectById(5L)).thenReturn(code);

        adminBetaCodeService.delete(1L, 5L, "127.0.0.1");

        verify(betaCodeMapper).deleteById(5L);
    }

    @Test
    @DisplayName("停用不存在码 → BETA_CODE_NOT_FOUND")
    void disableNotFound() {
        when(betaCodeMapper.selectById(99L)).thenReturn(null);
        BusinessException ex = assertThrows(BusinessException.class,
                () -> adminBetaCodeService.disable(1L, 99L, "127.0.0.1"));
        assertEquals(ResultCode.BETA_CODE_NOT_FOUND, ex.getResultCode());
    }

    @Test
    @DisplayName("列表查询 → 完整码值展示（不做掩码）")
    void listReturnsFullCode() {
        BetaCode c = new BetaCode();
        c.setId(1L);
        c.setCodeHash("abcd1234efgh");
        c.setStatus("AVAILABLE");
        c.setMaxUses(1);
        c.setUsedCount(0);
        c.setCreator("admin");
        c.setRemark("测试备注 | REALCODE123");
        when(betaCodeMapper.selectList(any())).thenReturn(List.of(c));

        List<AdminBetaCodeSummary> result = adminBetaCodeService.list(null);
        assertEquals(1, result.size());
        assertEquals("REALCODE123", result.get(0).getCode());
        assertFalse(result.get(0).getMasked());
    }
}
